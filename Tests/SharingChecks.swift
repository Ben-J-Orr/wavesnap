// Checks for sharing links, against a pretend Dropbox and Google Drive inside this program.
// Nothing here goes on the internet.

import Foundation

/// Answers the app's requests the way Dropbox and Google do, and remembers what it was asked.
final class PretendCloud: URLProtocol {
    struct Asked { let method: String, url: URL, headers: [String: String], body: Data
        var text: String { String(decoding: body, as: UTF8.self) } }

    nonisolated(unsafe) static var asked: [Asked] = []
    /// Replies that stand in for the usual ones, by the end of the path. Each is used once.
    nonisolated(unsafe) static var instead: [(path: String, status: Int, body: String)] = []
    nonisolated(unsafe) static var offline = false
    nonisolated(unsafe) static var files: [String: String] = [:]        // file: whose
    static let lock = NSLock()

    static var session: URLSession {
        let setup = URLSessionConfiguration.ephemeral
        setup.protocolClasses = [PretendCloud.self]
        return URLSession(configuration: setup)
    }

    static func reset() { lock.withLock { asked = []; instead = []; offline = false; files = [:] } }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        var body = request.httpBody ?? Data()
        if let stream = request.httpBodyStream {
            stream.open()
            var buffer = [UInt8](repeating: 0, count: 65536)
            while case let count = stream.read(&buffer, maxLength: buffer.count), count > 0 { body += buffer[..<count] }
        }
        let asked = Asked(method: request.httpMethod ?? "", url: request.url!, headers: request.allHTTPHeaderFields ?? [:], body: body)
        let reply: (Int, String)? = Self.lock.withLock {
            Self.asked.append(asked)
            if Self.offline { return nil }
            if let index = Self.instead.firstIndex(where: { asked.url.path.hasSuffix($0.path) }) {
                let one = Self.instead.remove(at: index)
                return (one.status, one.body)
            }
            return Self.usual(asked)
        }
        guard let reply else { client?.urlProtocol(self, didFailWithError: URLError(.notConnectedToInternet)); return }
        client?.urlProtocol(self, didReceive: HTTPURLResponse(url: asked.url, statusCode: reply.0, httpVersion: nil, headerFields: nil)!,
                            cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(reply.1.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }

    /// A code or pass ends in the name of the person it belongs to: "refresh-ann".
    private static func usual(_ asked: Asked) -> (Int, String) {
        let path = asked.url.path
        let who = asked.headers["Authorization"]?.split(separator: "-").last.map(String.init) ?? ""
        if path.hasSuffix("/token") {
            let values = URLComponents(string: "?" + asked.text)?.queryItems ?? []
            let given = values.first { ["code", "refresh_token"].contains($0.name) }?.value?.split(separator: "-").last ?? "nobody"
            let first = values.contains { $0.name == "code" }
            return (200, #"{"access_token":"pass-\#(given)","expires_in":14400\#(first ? #","refresh_token":"refresh-\#(given)""# : "")}"#)
        }
        if path.hasSuffix("/revoke") { return (200, "null") }
        if who.isEmpty { return (401, #"{"error_summary":"invalid_access_token/"}"#) }
        if path.hasSuffix("/get_current_account") { return (200, #"{"email":"\#(who)@example.com"}"#) }
        if path.hasSuffix("/about") { return (200, #"{"user":{"emailAddress":"\#(who)@example.com"}}"#) }
        if path.hasSuffix("/2/files/upload") || path.hasSuffix("/upload/drive/v3/files") {
            let id = "id:\(files.count + 1)\(who)"
            files[id] = who
            return (200, #"{"id":"\#(id)"}"#)
        }
        if path.hasSuffix("/create_shared_link_with_settings") {
            return (200, #"{"url":"https://www.dropbox.com/scl/fi/abc/shot.png?rlkey=k1&dl=0","link_permissions":{"resolved_visibility":{".tag":"public"}}}"#)
        }
        if path.hasSuffix("/delete_v2") {
            let id = (try? JSONSerialization.jsonObject(with: asked.body) as? [String: String])?["path"] ?? ""
            return files.removeValue(forKey: id) == nil ? (409, #"{"error_summary":"path_lookup/not_found/"}"#) : (200, "{}")
        }
        if path.hasSuffix("/drive/v3/files") { return asked.method == "GET" ? (200, #"{"files":[]}"#) : (200, #"{"id":"folder1"}"#) }
        if path.hasSuffix("/permissions") || path.hasSuffix("/anyoneWithLink") { return (200, #"{"id":"anyoneWithLink"}"#) }
        if path.contains("/drive/v3/files/") {
            if asked.method == "PATCH" { files[asked.url.lastPathComponent] = nil }
            return (200, #"{"webViewLink":"https://drive.google.com/file/d/xyz/view?usp=drivesdk"}"#)
        }
        return (404, "{}")
    }
}

/// Runs waiting work from the checks, which are written one after another. The main thread keeps
/// turning meanwhile, because the sharing code answers on it.
func finish(_ work: @escaping @MainActor () async -> Void) {
    var done = false
    Task { @MainActor in
        await work()
        done = true
    }
    let limit = Date(timeIntervalSinceNow: 20)
    while !done, Date() < limit { RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.005)) }
    check(done, "the sharing checks finish")
}

/// `check` for something that has to be waited for.
private func verify(_ holds: Bool, _ name: String) { check(holds, name) }

func runSharingChecks() {
    section("Sharing")
    checkSignInDetails()
    finish { await checkSharing() }
    finish { await checkListener() }
    PretendCloud.reset()
}

private func checkSignInDetails() {
    // The worked example in the standard for this (RFC 7636, appendix B).
    let proof = SignInProof(verifier: "dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk", state: "s1")
    check(proof.challenge == "E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw-cM", "the sign-in proof matches the standard's example")
    let one = SignInProof(), two = SignInProof()
    check(one.verifier.count == 64 && one.verifier != two.verifier && one.state != two.state && one.verifier != one.state,
          "every sign-in has secrets of its own")

    for service in CloudService.allCases {
        let client = CloudClient(service: service, key: "my key", secret: "hush")
        let page = client.signInPage(proof), text = page.absoluteString
        let items = URLComponents(url: page, resolvingAgainstBaseURL: false)?.queryItems ?? []
        check(items.contains(URLQueryItem(name: "client_id", value: "my key"))
              && items.contains(URLQueryItem(name: "redirect_uri", value: service.redirect))
              && items.contains(URLQueryItem(name: "code_challenge_method", value: "S256")), "\(service.name)'s sign-in page is asked for properly")
        check(page.scheme == "https" && !text.contains(proof.verifier) && !text.contains("hush"),
              "\(service.name)'s sign-in page isn't told any secret")
    }
    let scope = CloudClient(service: .googleDrive, key: "k").signInPage(proof).absoluteString
    check(scope.contains("drive.file") && !scope.contains("auth%2Fdrive&"), "Google is only asked for Wavesnap's own files")

    check(CloudClient.pictureLink("https://www.dropbox.com/scl/fi/abc/a.png?rlkey=k1&st=x&dl=0")?.absoluteString
          == "https://www.dropbox.com/scl/fi/abc/a.png?rlkey=k1&st=x&raw=1", "a Dropbox link opens the picture itself")
    check(CloudClient.asciiJSON(["path": "/Café 📷.png"]) == #"{"path":"/Caf\u00e9 \ud83d\udcf7.png"}"#, "names with accents fit in a header")
    check(CloudClient.form(["a": "1&2=3 +/"]) == "a=1%262%3D3%20%2B%2F", "form values can't run into each other")

    func read(_ line: String) -> Result<String, CloudError>? { SignInListener.read(line + "\r\nHost: localhost\r\n\r\n", state: "s1") }
    check(read("GET /?code=c1&state=s1 HTTP/1.1") == .success("c1"), "the browser's answer is read")
    check(read("GET /?error=access_denied&state=s1 HTTP/1.1") == .failure(.signInRefused), "saying no in the browser is noticed")
    check(read("GET /?code=c1&state=other HTTP/1.1") == nil && read("GET /?code=c1 HTTP/1.1") == nil, "an answer to another sign-in is ignored")
    check(read("GET /favicon.ico HTTP/1.1") == nil && read("POST /?code=c1&state=s1 HTTP/1.1") == nil && read("") == nil,
          "anything else the browser asks for is ignored")
}

@MainActor
private func checkSharing() async {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("wavesnap-sharing-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: folder) }
    var suites: [String] = []
    defer { suites.forEach(forgetDefaults) }
    var stores: [String: MemoryStore] = [:]

    /// One person's copy of Wavesnap. Their browser signs in as them and comes straight back.
    func copy(of person: String, services: [CloudService] = [.dropbox], port: UInt16 = 47931) -> Sharing {
        let suite = "wavesnap-sharing-\(person)"
        if !suites.contains(suite) { suites.append(suite) }
        let store = stores[person] ?? MemoryStore()
        stores[person] = store
        return Sharing(clients: services.map { CloudClient(service: $0, key: "app", session: PretendCloud.session) },
                       store: store, defaults: UserDefaults(suiteName: suite)!, file: folder.appendingPathComponent("\(person).json"),
                       port: port) { page in
            let state = URLComponents(url: page, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "state" }?.value ?? ""
            let back = URL(string: "http://127.0.0.1:\(port)/?code=code-\(person)&state=\(state)")!
            Task { _ = try? await URLSession.shared.data(from: back) }
        }
    }
    func problem(_ work: () async throws -> Void) async -> CloudError? {
        do { try await work() } catch { return error as? CloudError ?? (error as? Sharing.StopFailure)?.cause }
        return nil
    }
    let picture = Data("picture one".utf8), other = Data("picture two".utf8), entry = UUID()

    // Signing in, each person to their own account.
    let ann = copy(of: "ann"), bob = copy(of: "bob", port: 47932)
    check(ann.offered == [.dropbox] && !ann.isConnected(.dropbox) && PretendCloud.asked.isEmpty, "nothing is sent before a link is asked for")
    verify(await problem { _ = try await ann.link(to: picture, named: "a.png", entry: entry, on: .dropbox) } == .signedOut
          && PretendCloud.asked.isEmpty, "a picture isn't sent without an account")
    verify(await problem { try await ann.connect(.dropbox); try await bob.connect(.dropbox) } == nil, "signing in works")
    check(ann.accounts[.dropbox] == "ann@example.com" && bob.accounts[.dropbox] == "bob@example.com" && ann.signingIn == nil,
          "everyone connects an account of their own")
    let exchange = PretendCloud.asked.first { $0.url.path.hasSuffix("/token") }
    check(exchange?.text.contains("code_verifier=") == true && exchange?.text.contains("secret") == false, "Dropbox gets the proof and no app secret")

    // A link.
    var link: URL?
    verify(await problem { link = try await ann.link(to: picture, named: "a.png", entry: entry, on: .dropbox) } == nil
          && link?.absoluteString.hasSuffix("raw=1") == true, "a picture gets a link")
    let sent = PretendCloud.asked.last { $0.url.path.hasSuffix("/upload") }
    check(sent?.body == picture && sent?.headers["Authorization"] == "Bearer pass-ann" && PretendCloud.files.values.allSatisfy { $0 == "ann" },
          "the picture goes to the account of whoever shared it")
    check(ann.isShared(entry) && !bob.isShared(entry) && !ann.isShared(nil), "the screenshot is marked as shared")
    func uploads() -> Int { PretendCloud.asked.filter { $0.url.path.hasSuffix("/upload") }.count }
    let before = uploads()
    _ = try? await ann.link(to: picture, named: "b.png", entry: entry, on: .dropbox)
    check(uploads() == before && ann.links.count == 1, "sharing the same picture again gives the same link without sending it again")
    let there = #"{"error_summary":"shared_link_already_exists/metadata/.."}"#, goneNow = #"{"error_summary":"path/not_found/"}"#
    PretendCloud.instead = [("/create_shared_link_with_settings", 409, there)]
    let same = try? await ann.link(to: picture, named: "b.png", entry: entry, on: .dropbox)
    check(uploads() == before && same == link, "a link Dropbox says is there already is used again")
    PretendCloud.files = [:]
    PretendCloud.instead = [("/create_shared_link_with_settings", 409, goneNow)]
    let anew = try? await ann.link(to: picture, named: "b.png", entry: entry, on: .dropbox)
    check(uploads() == before + 1 && anew != nil && ann.links.count == 1, "a picture deleted on Dropbox's side is uploaded again instead of giving a dead link")
    PretendCloud.offline = true
    let away = try? await ann.link(to: picture, named: "b.png", entry: entry, on: .dropbox)
    check(away == ann.links.first?.url, "without internet the link known still comes back")
    PretendCloud.offline = false
    _ = try? await ann.link(to: other, named: "a.png", entry: entry, on: .dropbox)
    check(ann.links.count == 2, "a changed picture gets a link of its own")

    // Opening the app again.
    let again = copy(of: "ann")
    check(again.accounts == ann.accounts && again.links == ann.links, "the account and the links are remembered")
    verify(await problem { _ = try await again.link(to: Data("three".utf8), named: "c.png", entry: nil, on: .dropbox) } == nil,
          "it stays signed in after opening again")
    let kept = (UserDefaults(suiteName: "wavesnap-sharing-ann")?.dictionaryRepresentation().description ?? "")
        + ((try? String(contentsOf: folder.appendingPathComponent("ann.json"), encoding: .utf8)) ?? "")
    check(!kept.contains("refresh-ann") && !kept.contains("pass-ann"), "the sign-in itself is only in the keychain")

    // Stopping.
    verify(await problem { try await again.stopSharing(entry) } == nil && !again.isShared(entry) && again.links.count == 1
          && PretendCloud.files.count == 1, "stopping takes down every link of that screenshot, and only those")
    PretendCloud.offline = true
    verify(await problem { try await again.stopSharingAll() } == .offline && again.links.count == 1, "a link that couldn't be stopped stays in the list")
    PretendCloud.offline = false
    PretendCloud.files = [:]
    verify(await problem { try await again.stopSharingAll() } == nil && again.links.isEmpty, "a picture already gone from Dropbox counts as stopped")

    // Things going wrong.
    let fresh = Data("four".utf8)
    func share() async -> CloudError? { await problem { _ = try await again.link(to: fresh, named: "d.png", entry: entry, on: .dropbox) } }
    PretendCloud.instead = [("/upload", 409, #"{"error_summary":"path/insufficient_space/.."}"#)]
    verify(await share() == .full, "a full Dropbox is said to be full")
    PretendCloud.instead = [("/create_shared_link_with_settings", 200,
                             #"{"url":"https://www.dropbox.com/x?dl=0","link_permissions":{"resolved_visibility":{".tag":"team_only"}}}"#)]
    verify(await share() == .noPublicLinks && PretendCloud.files.isEmpty && again.links.isEmpty,
          "a link only a team could open is refused, and the picture taken down again")
    PretendCloud.offline = true
    verify(await share() == .offline && again.isConnected(.dropbox), "being offline doesn't sign anyone out")
    PretendCloud.offline = false
    PretendCloud.instead = [("/upload", 401, #"{"error_summary":"expired_access_token/"}"#)]
    verify(await share() == nil, "a pass that ran out early is renewed without asking")
    PretendCloud.instead = [("/upload", 401, "{}"), ("/token", 400, #"{"error":"invalid_grant"}"#)]
    let five = Data("five".utf8)
    verify(await problem { _ = try await again.link(to: five, named: "e.png", entry: nil, on: .dropbox) } == .signedOut
          && !again.isConnected(.dropbox) && stores["ann"]?.read(.dropbox) == nil, "removing Wavesnap on Dropbox's side disconnects it here")

    // Two accounts, one after the other.
    PretendCloud.reset()
    stores["eve"] = MemoryStore()
    let eve = copy(of: "eve", port: 47934)
    verify(await problem { try await eve.connect(.dropbox); _ = try await eve.link(to: picture, named: "a.png", entry: entry, on: .dropbox) } == nil,
           "a link is made with one account")
    UserDefaults(suiteName: "wavesnap-sharing-eve")!.set(["dropbox": "second@example.com"], forKey: "sharingAccounts")
    let second = copy(of: "eve", port: 47934)
    let sentSoFar = PretendCloud.asked.count
    verify(await problem { try await second.stopSharingAll() } == .otherAccount("eve@example.com") && second.links.count == 1
           && PretendCloud.asked.count == sentSoFar && PretendCloud.files.count == 1, "another account doesn't claim to have stopped a link it can't see")
    verify(await problem { _ = try await second.link(to: picture, named: "a.png", entry: entry, on: .dropbox) } == nil && second.links.count == 2
           && second.links.first?.account == "second@example.com", "and the same picture gets a link of its own there")
    let old = #"[{"id":"\#(UUID())","service":"dropbox","file":"id:1","url":"https://www.dropbox.com/x","date":0,"fingerprint":"f"}]"#
    check((try? JSONDecoder().decode([SharedLink].self, from: Data(old.utf8)))?.first?.account == nil
          && (try? JSONDecoder().decode([SharedLink].self, from: Data(old.utf8)))?.count == 1, "links from before accounts were kept still load")

    // A keychain that won't open.
    final class LockedStore: SignInStore {
        var wrote = false
        func read(_ service: CloudService) throws -> String? { throw CloudError.keychain }
        func write(_ value: String?, for service: CloudService) -> Bool { wrote = true; return false }
    }
    let locked = LockedStore()
    UserDefaults(suiteName: "wavesnap-sharing-eve")!.set(["dropbox": "eve@example.com"], forKey: "sharingAccounts")
    let shut = Sharing(clients: [CloudClient(service: .dropbox, key: "app", session: PretendCloud.session)], store: locked,
                       defaults: UserDefaults(suiteName: "wavesnap-sharing-eve")!, file: folder.appendingPathComponent("shut.json"), port: 47935) { _ in }
    verify(await problem { _ = try await shut.link(to: picture, named: "a.png", entry: nil, on: .dropbox) } == .keychain
           && shut.isConnected(.dropbox) && !locked.wrote, "a locked keychain doesn't sign anyone out")

    // Disconnecting.
    await bob.disconnect(.dropbox)
    check(!bob.isConnected(.dropbox) && stores["bob"]?.read(.dropbox) == nil
          && PretendCloud.asked.last?.url.path == "/2/auth/token/revoke", "disconnecting signs out on both sides")

    // Google Drive.
    PretendCloud.reset()
    let cat = copy(of: "cat", services: [.dropbox, .googleDrive], port: 47933)
    check(cat.offered == [.dropbox, .googleDrive], "both services are offered to begin with")
    verify(await problem { try await cat.connect(.googleDrive) } == nil && cat.offered == [.googleDrive], "once one is connected, only that is offered")
    verify(await problem { link = try await cat.link(to: picture, named: "a.png", entry: entry, on: .googleDrive) } == nil
          && link?.host == "drive.google.com", "Google Drive gives a link")
    let allowed = PretendCloud.asked.first { $0.url.path.hasSuffix("/permissions") }
    check(allowed?.text == #"{"role":"reader","type":"anyone"}"#, "anyone can look at it and nobody can change it")
    verify(await problem { try await cat.stopSharing(entry) } == nil && PretendCloud.files.isEmpty
          && PretendCloud.asked.contains { $0.method == "DELETE" && $0.url.path.hasSuffix("/anyoneWithLink") }, "stopping takes the link away first, then the file")
    verify(await problem { try await cat.connect(.dropbox); _ = try await cat.link(to: picture, named: "a.png", entry: entry, on: .googleDrive) } == nil
          && cat.offered == [.googleDrive, .dropbox], "the account used last comes first")
    check(copy(of: "dan", services: []).offered.isEmpty, "a copy built without keys offers no links")
}

@MainActor
private func checkListener() async {
    func get(_ query: String, port: UInt16) async -> Int? {
        let reply = try? await URLSession.shared.data(from: URL(string: "http://localhost:\(port)/\(query)")!)
        return (reply?.1 as? HTTPURLResponse)?.statusCode
    }
    let listener = SignInListener(state: "right", port: 47941)
    verify((try? await listener.start()) != nil, "it can wait for the browser")
    let wrong = await get("?code=stolen&state=wrong", port: 47941), icon = await get("favicon.ico", port: 47941)
    check(wrong == 404 && icon == 404, "a stranger's answer is turned away while it goes on waiting")
    let right = await get("?code=mine&state=right", port: 47941)
    let code = try? await listener.code()
    check(right == 200 && code == "mine", "the browser is answered at \"localhost\" and the code arrives")
    try? await Task.sleep(for: .milliseconds(900))
    let after = await get("?code=mine&state=right", port: 47941)
    check(after == nil, "it stops listening once signed in")

    let holder = SignInListener(state: "x", port: 47943), next = SignInListener(state: "y", port: 47943)
    try? await holder.start()
    holder.stop()
    verify((try? await next.start()) != nil, "signing in again straight after cancelling works")
    let other = SignInListener(state: "z", port: 47943)
    var busy = false
    do { try await other.start() } catch { busy = error as? CloudError == .signInBusy }
    check(busy, "a port something else is using is noticed")
    next.stop()

    let dropped = SignInListener(state: "x", port: 47942)
    try? await dropped.start()
    dropped.stop()
    var cancelled = false
    do { _ = try await dropped.code() } catch { cancelled = error as? CloudError == .cancelled }
    check(cancelled, "cancelling ends the wait")
}
