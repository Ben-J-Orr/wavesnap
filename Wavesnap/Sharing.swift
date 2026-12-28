import CryptoKit
import Foundation
import Observation
import Security

/// A picture that can be opened by anyone who has its link.
struct SharedLink: Codable, Equatable, Identifiable {
    let id: UUID
    /// The screenshot in the history it was made from. The link goes on working after that is gone.
    let entry: UUID?
    let service: CloudService
    /// How the service names the uploaded copy.
    let file: String
    var url: URL
    let date: Date
    /// Tells whether the picture has changed since.
    let fingerprint: String
    /// The account it was uploaded to. Missing for links made before this was kept.
    var account: String?
}

/// Where the sign-ins are kept: the Mac's keychain in the app, memory in the checks.
protocol SignInStore: AnyObject {
    /// Nil when there is no sign-in. Throws when there may be one that can't be got at just now.
    func read(_ service: CloudService) throws -> String?
    @discardableResult
    func write(_ value: String?, for service: CloudService) -> Bool
}

final class KeychainStore: SignInStore {
    private func query(_ service: CloudService) -> [CFString: Any] {
        [kSecClass: kSecClassGenericPassword, kSecAttrService: "Wavesnap sharing", kSecAttrAccount: service.name]
    }

    func read(_ service: CloudService) throws -> String? {
        var found: CFTypeRef?
        let query = query(service).merging([kSecReturnData: true, kSecMatchLimit: kSecMatchLimitOne]) { $1 }
        let status = SecItemCopyMatching(query as CFDictionary, &found)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = found as? Data else { throw CloudError.keychain }
        return String(decoding: data, as: UTF8.self)
    }

    func write(_ value: String?, for service: CloudService) -> Bool {
        SecItemDelete(query(service) as CFDictionary)
        guard let value else { return true }
        let item = query(service).merging([kSecValueData: Data(value.utf8)]) { $1 }
        return SecItemAdd(item as CFDictionary, nil) == errSecSuccess
    }
}

final class MemoryStore: SignInStore {
    private var values: [CloudService: String] = [:]
    func read(_ service: CloudService) -> String? { values[service] }
    func write(_ value: String?, for service: CloudService) -> Bool {
        values[service] = value
        return true
    }
}

/// Sharing pictures as links: which accounts are connected, and which links are out there.
/// Nothing is sent anywhere until a link is asked for.
@Observable @MainActor
final class Sharing {
    /// The connected accounts, by email address.
    private(set) var accounts: [CloudService: String]
    /// Every link still working, newest first.
    private(set) var links: [SharedLink]
    /// The service whose sign-in page is open in the browser.
    private(set) var signingIn: CloudService?

    @ObservationIgnored private let clients: [CloudService: CloudClient]
    @ObservationIgnored private let store: SignInStore
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let file: URL
    @ObservationIgnored private let openPage: (URL) -> Void
    @ObservationIgnored private let port: UInt16
    @ObservationIgnored private var access: [CloudService: CloudClient.Tokens] = [:]
    @ObservationIgnored private var listener: SignInListener?

    private static let accountsKey = "sharingAccounts"
    private static let lastKey = "sharingLast"

    init(clients: [CloudClient], store: SignInStore, defaults: UserDefaults, file: URL,
         port: UInt16 = SignInListener.port, openPage: @escaping (URL) -> Void) {
        self.clients = Dictionary(clients.map { ($0.service, $0) }) { first, _ in first }
        self.store = store
        self.defaults = defaults
        self.file = file
        self.port = port
        self.openPage = openPage
        let named = defaults.dictionary(forKey: Self.accountsKey) as? [String: String] ?? [:]
        accounts = Dictionary(uniqueKeysWithValues: named.compactMap { key, name in
            CloudService(rawValue: key).map { ($0, name) }
        })
        links = (try? Data(contentsOf: file)).flatMap { try? JSONDecoder().decode([SharedLink].self, from: $0) } ?? []
    }

    /// The services this build has a key for.
    var services: [CloudService] { CloudService.allCases.filter { clients[$0] != nil } }

    /// What the Share menu offers: the connected accounts with the one used last first, or, while
    /// none is connected, every service that could be.
    var offered: [CloudService] {
        let connected = services.filter { accounts[$0] != nil }
        guard !connected.isEmpty else { return services }
        let last = defaults.string(forKey: Self.lastKey).flatMap(CloudService.init)
        return connected.filter { $0 == last } + connected.filter { $0 != last }
    }

    func isConnected(_ service: CloudService) -> Bool { accounts[service] != nil }

    // MARK: Accounts

    /// Opens the service's sign-in page in the browser and waits for it to come back.
    func connect(_ service: CloudService) async throws {
        guard let client = clients[service] else { return }
        cancelSignIn()
        let proof = SignInProof()
        let listener = SignInListener(state: proof.state, port: port)
        try await listener.start()
        self.listener = listener
        signingIn = service
        defer {
            if self.listener === listener {
                self.listener = nil
                signingIn = nil
            }
        }
        // A sign-in page left open for good shouldn't leave this Mac listening.
        let limit = Task {
            try await Task.sleep(for: .seconds(600))
            listener.stop()
        }
        defer { limit.cancel() }
        openPage(client.signInPage(proof))
        let tokens = try await client.tokens(code: try await listener.code(), proof: proof)
        guard let refresh = tokens.refresh else { throw CloudError.signInRefused }
        let name = try await client.account(access: tokens.access)
        guard store.write(refresh, for: service) else { throw CloudError.keychain }
        access[service] = tokens
        setAccount(name, for: service)
    }

    func cancelSignIn() {
        listener?.stop()
        listener = nil
        signingIn = nil
    }

    /// Forgets the account. Links already shared go on working.
    func disconnect(_ service: CloudService) async {
        if let client = clients[service], let refresh = try? store.read(service), let token = try? await token(for: service) {
            try? await client.signOut(access: token, refresh: refresh)
        }
        forget(service)
    }

    private func forget(_ service: CloudService) {
        store.write(nil, for: service)
        access[service] = nil
        setAccount(nil, for: service)
    }

    private func setAccount(_ name: String?, for service: CloudService) {
        accounts[service] = name
        defaults.set(Dictionary(uniqueKeysWithValues: accounts.map { ($0.key.rawValue, $0.value) }), forKey: Self.accountsKey)
    }

    /// A pass for one hour or so, renewed when it is nearly over.
    private func token(for service: CloudService) async throws -> String {
        if let current = access[service], current.expires.timeIntervalSinceNow > 60 { return current.access }
        guard let client = clients[service], let refresh = try store.read(service) else { throw CloudError.signedOut }
        let fresh = try await client.tokens(refresh: refresh)
        access[service] = fresh
        if let changed = fresh.refresh { store.write(changed, for: service) }
        return fresh.access
    }

    /// Does something with the service, and notices when it has signed Wavesnap out.
    private func using<T>(_ service: CloudService, _ work: (CloudClient, String) async throws -> T) async throws -> T {
        guard let client = clients[service] else { throw CloudError.signedOut }
        do {
            do {
                return try await work(client, try await token(for: service))
            } catch CloudError.signedOut where access[service] != nil {
                // The pass may only have run out early: get a new one and try once more.
                access[service] = nil
                return try await work(client, try await token(for: service))
            }
        } catch CloudError.signedOut {
            forget(service)
            throw CloudError.signedOut
        }
    }

    // MARK: Links

    func isShared(_ entry: UUID?) -> Bool { entry != nil && links.contains { $0.entry == entry } }

    /// A link to the picture. One that was shared before and hasn't changed keeps its link.
    func link(to png: Data, named name: String, entry: UUID?, on service: CloudService) async throws -> URL {
        let fingerprint = SHA256.hash(data: png).map { String(format: "%02x", $0) }.joined()
        if let known = links.first(where: { $0.service == service && $0.fingerprint == fingerprint && isOurs($0) }) {
            do {
                let url = try await using(service) { try await $0.renewed(known.url, to: known.file, access: $1) }
                // Deleted on the service's side since: it is uploaded again.
                if url == nil { links.removeAll { $0.id == known.id } }
                if let url, let index = links.firstIndex(where: { $0.id == known.id }) { links[index].url = url }
                if url != known.url { saveLinks() }
                if let url { return url }
            } catch CloudError.offline {
                return known.url
            }
        }
        let upload = try await using(service) { try await $0.upload(png, named: name, access: $1) }
        links.insert(SharedLink(id: UUID(), entry: entry, service: service, file: upload.file, url: upload.link,
                                date: Date(), fingerprint: fingerprint, account: accounts[service]), at: 0)
        saveLinks()
        defaults.set(service.rawValue, forKey: Self.lastKey)
        return upload.link
    }

    /// Whether the account connected now is the one the link was made with. Another account can't see
    /// the picture, and would say that it has gone.
    private func isOurs(_ link: SharedLink) -> Bool {
        guard let maker = link.account, let now = accounts[link.service] else { return true }
        return maker == now
    }

    /// Takes down every link made from a screenshot.
    func stopSharing(_ entry: UUID) async throws { try await stop(links.filter { $0.entry == entry }) }

    func stopSharingAll() async throws { try await stop(links) }

    private func stop(_ gone: [SharedLink]) async throws {
        var problem: Error?
        for link in gone {
            do {
                if let maker = link.account, !isOurs(link) { throw CloudError.otherAccount(maker) }
                try await using(link.service) { try await $0.remove(link.file, access: $1) }
                links.removeAll { $0.id == link.id }
                saveLinks()
            } catch {
                // The others may still come down.
                problem = problem ?? StopFailure(service: link.service, cause: error as? CloudError ?? .offline)
            }
        }
        if let problem { throw problem }
    }

    struct StopFailure: Error {
        let service: CloudService
        let cause: CloudError
    }

    private func saveLinks() {
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? JSONEncoder().encode(links).write(to: file, options: .atomic)
    }
}
