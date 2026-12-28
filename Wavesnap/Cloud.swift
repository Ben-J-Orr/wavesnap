import CryptoKit
import Foundation

/// The places a picture can be put so that a link to it opens for anyone.
///
/// Each needs an app key: the name Wavesnap is registered under there. Keys are not in the source;
/// `build.sh` copies them from a private file into the app's Info.plist. A build without one simply
/// doesn't offer that service.
enum CloudService: String, CaseIterable, Codable, Identifiable {
    case dropbox, googleDrive

    var id: String { rawValue }

    var name: String {
        switch self {
        case .dropbox: "Dropbox"
        case .googleDrive: "Google Drive"
        }
    }

    /// The address on this Mac the browser comes back to after signing in. Dropbox accepts only an
    /// address registered with the app key, so this is the one the README asks for.
    var redirect: String {
        switch self {
        case .dropbox: "http://localhost:\(SignInListener.port)/"
        case .googleDrive: "http://127.0.0.1:\(SignInListener.port)/"
        }
    }
}

/// What went wrong, in words that say what to do about it.
enum CloudError: Error, Equatable {
    case offline
    case signedOut
    case cancelled
    case signInRefused
    case signInBusy
    case full
    case noPublicLinks
    case alreadyShared
    /// The link was made from another account, named here.
    case otherAccount(String)
    case keychain
    case failed(Int)

    func message(for service: CloudService) -> String {
        switch self {
        case .offline: "Couldn't reach \(service.name). Check your internet connection and try again."
        case .signedOut: "\(service.name) has signed Wavesnap out. Connect it again in Settings."
        case .cancelled: "Sign-in cancelled"
        case .signInRefused: "\(service.name) didn't connect. Try again, and choose Allow in your browser."
        case .signInBusy: "Another app is in the way of signing in. Restart your Mac and try again."
        case .full: "Your \(service.name) is full. Free up some space and try again."
        case .noPublicLinks: "This \(service.name) account doesn't allow links that anyone can open."
        case .alreadyShared: "That picture already has a link."
        case .otherAccount(let name): "It was shared from \(name). Connect that account in Settings, then stop it."
        case .keychain: "Couldn't get your \(service.name) sign-in from the Mac's keychain. Unlock it and try again."
        case .failed(let status): "\(service.name) couldn't do that (error \(status)). Try again in a minute."
        }
    }
}

/// A one-time secret that proves the app finishing a sign-in is the app that started it (PKCE). It
/// is why no password or app secret has to be kept in Wavesnap.
struct SignInProof {
    let verifier: String
    let state: String

    init(verifier: String = Self.random(), state: String = Self.random()) {
        self.verifier = verifier
        self.state = state
    }

    var challenge: String { Data(SHA256.hash(data: Data(verifier.utf8))).base64URL }

    private static func random() -> String {
        var generator = SystemRandomNumberGenerator()
        return Data((0..<48).map { _ in UInt8.random(in: .min ... .max, using: &generator) }).base64URL
    }
}

extension Data {
    var base64URL: String {
        base64EncodedString().replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
    }
}

/// Talks to one service: signing in, uploading a picture and making its link, and taking it down.
struct CloudClient: Sendable {
    struct Hosts: Sendable {
        var dropboxPage = "https://www.dropbox.com"
        var dropboxAPI = "https://api.dropboxapi.com"
        var dropboxContent = "https://content.dropboxapi.com"
        var googlePage = "https://accounts.google.com"
        var googleToken = "https://oauth2.googleapis.com"
        var googleAPI = "https://www.googleapis.com"
    }

    struct Tokens: Equatable {
        let access: String
        let expires: Date
        /// Only given the first time; it is what keeps Wavesnap signed in.
        let refresh: String?
    }

    struct Upload: Equatable {
        /// How the service names the file, for taking it down again.
        let file: String
        let link: URL
    }

    let service: CloudService
    let key: String
    /// Google gives desktop apps a "secret" that it doesn't treat as one. Dropbox needs none.
    var secret: String?
    var hosts = Hosts()
    var session = URLSession.shared

    // MARK: Signing in

    func signInPage(_ proof: SignInProof) -> URL {
        var items = ["client_id": key, "response_type": "code", "redirect_uri": service.redirect,
                     "state": proof.state, "code_challenge": proof.challenge, "code_challenge_method": "S256"]
        let page: String
        switch service {
        case .dropbox:
            page = hosts.dropboxPage + "/oauth2/authorize"
            items["token_access_type"] = "offline"
            items["scope"] = "account_info.read files.content.write sharing.write"
        case .googleDrive:
            page = hosts.googlePage + "/o/oauth2/v2/auth"
            items["access_type"] = "offline"
            items["prompt"] = "consent"
            // Only files Wavesnap itself makes; it can't see anything else in the Drive.
            items["scope"] = "https://www.googleapis.com/auth/drive.file"
        }
        return URL(string: page + "?" + Self.form(items))!
    }

    func tokens(code: String, proof: SignInProof) async throws -> Tokens {
        try await tokens(["grant_type": "authorization_code", "code": code, "code_verifier": proof.verifier,
                          "redirect_uri": service.redirect])
    }

    func tokens(refresh: String) async throws -> Tokens {
        try await tokens(["grant_type": "refresh_token", "refresh_token": refresh])
    }

    private func tokens(_ values: [String: String]) async throws -> Tokens {
        var values = values
        values["client_id"] = key
        if service == .googleDrive, let secret { values["client_secret"] = secret }
        let address = service == .dropbox ? hosts.dropboxAPI + "/oauth2/token" : hosts.googleToken + "/token"
        var request = Self.post(address)
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.httpBody = Data(Self.form(values).utf8)
        let reply = try await send(request)
        guard let access = reply["access_token"] as? String else { throw CloudError.failed(200) }
        let life = (reply["expires_in"] as? NSNumber)?.doubleValue ?? 3600
        return Tokens(access: access, expires: Date(timeIntervalSinceNow: life), refresh: reply["refresh_token"] as? String)
    }

    /// The email address of the account, to show which one is connected.
    func account(access: String) async throws -> String {
        switch service {
        case .dropbox:
            var request = Self.post(hosts.dropboxAPI + "/2/users/get_current_account", access: access)
            request.httpBody = nil
            return try await send(request)["email"] as? String ?? service.name
        case .googleDrive:
            let request = Self.request("GET", hosts.googleAPI + "/drive/v3/about?fields=user(emailAddress)", access: access)
            let user = try await send(request)["user"] as? [String: Any]
            return user?["emailAddress"] as? String ?? service.name
        }
    }

    /// Tells the service to forget Wavesnap.
    func signOut(access: String, refresh: String) async throws {
        switch service {
        case .dropbox:
            _ = try await send(Self.post(hosts.dropboxAPI + "/2/auth/token/revoke", access: access))
        case .googleDrive:
            var request = Self.post(hosts.googleToken + "/revoke")
            request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
            request.httpBody = Data(Self.form(["token": refresh]).utf8)
            _ = try await send(request)
        }
    }

    // MARK: Pictures

    /// Uploads a picture and gives back a link that opens for anyone. If the link can't be made the
    /// picture is taken down again, so nothing is left behind.
    func upload(_ png: Data, named name: String, access: String) async throws -> Upload {
        let file = try await store(png, named: name, access: access)
        do {
            return Upload(file: file, link: try await publicLink(to: file, access: access))
        } catch {
            try? await remove(file, access: access)
            throw error
        }
    }

    private func store(_ png: Data, named name: String, access: String) async throws -> String {
        switch service {
        case .dropbox:
            var request = Self.post(hosts.dropboxContent + "/2/files/upload", access: access)
            // The path is inside Wavesnap's own folder, Apps/Wavesnap.
            request.setValue(Self.asciiJSON(["path": "/" + name, "mode": "add", "autorename": true, "mute": true]),
                             forHTTPHeaderField: "Dropbox-API-Arg")
            request.setValue("application/octet-stream", forHTTPHeaderField: "Content-Type")
            request.httpBody = png
            guard let id = try await send(request)["id"] as? String else { throw CloudError.failed(200) }
            return id
        case .googleDrive:
            let folder = try await googleFolder(access: access)
            let edge = "wavesnap-\(UUID().uuidString)"
            var request = Self.post(hosts.googleAPI + "/upload/drive/v3/files?uploadType=multipart&fields=id", access: access)
            request.setValue("multipart/related; boundary=\(edge)", forHTTPHeaderField: "Content-Type")
            var body = Data("--\(edge)\r\nContent-Type: application/json; charset=UTF-8\r\n\r\n".utf8)
            body += Self.json(["name": name, "parents": [folder]])
            body += Data("\r\n--\(edge)\r\nContent-Type: \(Pixels.mime(of: png))\r\n\r\n".utf8) + png + Data("\r\n--\(edge)--\r\n".utf8)
            request.httpBody = body
            guard let id = try await send(request)["id"] as? String else { throw CloudError.failed(200) }
            return id
        }
    }

    private func publicLink(to file: String, access: String) async throws -> URL {
        switch service {
        case .dropbox:
            var request = Self.post(hosts.dropboxAPI + "/2/sharing/create_shared_link_with_settings", access: access)
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = Self.json(["path": file, "settings": ["audience": "public", "access": "viewer"]])
            let reply = try await send(request)
            // A work account may quietly keep the link to its own people.
            let rules = reply["link_permissions"] as? [String: Any]
            for name in ["resolved_visibility", "effective_audience"] {
                if let who = (rules?[name] as? [String: Any])?[".tag"] as? String, who != "public" {
                    throw CloudError.noPublicLinks
                }
            }
            guard let link = (reply["url"] as? String).flatMap(Self.pictureLink) else { throw CloudError.failed(200) }
            return link
        case .googleDrive:
            let page = hosts.googleAPI + "/drive/v3/files/\(file)"
            var request = Self.post(page + "/permissions?fields=id", access: access)
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = Self.json(["type": "anyone", "role": "reader"])
            do {
                _ = try await send(request)
            } catch CloudError.failed(403) {
                throw CloudError.noPublicLinks
            }
            let reply = try await send(Self.request("GET", page + "?fields=webViewLink", access: access))
            guard let link = (reply["webViewLink"] as? String).flatMap(URL.init) else { throw CloudError.failed(200) }
            return link
        }
    }

    /// The link to a picture uploaded before, made again if only the link was taken away. Nil when
    /// the picture itself has gone.
    func renewed(_ known: URL, to file: String, access: String) async throws -> URL? {
        do {
            if service == .googleDrive {
                let page = hosts.googleAPI + "/drive/v3/files/\(file)?fields=trashed"
                if try await send(Self.request("GET", page, access: access))["trashed"] as? Bool == true { return nil }
            }
            return try await publicLink(to: file, access: access)
        } catch CloudError.alreadyShared {
            return known
        } catch CloudError.failed(404) {
            return nil
        }
    }

    /// Takes a picture down: its link stops working. Both services keep it in their own bin for a
    /// while. One that has already gone counts as taken down.
    func remove(_ file: String, access: String) async throws {
        do {
            switch service {
            case .dropbox:
                var request = Self.post(hosts.dropboxAPI + "/2/files/delete_v2", access: access)
                request.setValue("application/json", forHTTPHeaderField: "Content-Type")
                request.httpBody = Self.json(["path": file])
                _ = try await send(request)
            case .googleDrive:
                let page = hosts.googleAPI + "/drive/v3/files/\(file)"
                // First the link, because a file in Google's bin can still be opened by it.
                do {
                    _ = try await send(Self.request("DELETE", page + "/permissions/anyoneWithLink", access: access))
                } catch CloudError.failed(404) {}
                var request = Self.request("PATCH", page + "?fields=id", access: access)
                request.setValue("application/json", forHTTPHeaderField: "Content-Type")
                request.httpBody = Self.json(["trashed": true])
                _ = try await send(request)
            }
        } catch CloudError.failed(404) {}
    }

    /// Pictures go in a folder called Wavesnap, made the first time.
    private func googleFolder(access: String) async throws -> String {
        let kind = "application/vnd.google-apps.folder"
        let query = Self.form(["q": "name = 'Wavesnap' and mimeType = '\(kind)' and trashed = false", "fields": "files(id)"])
        let found = try await send(Self.request("GET", hosts.googleAPI + "/drive/v3/files?" + query, access: access))
        if let id = (found["files"] as? [[String: Any]])?.first?["id"] as? String { return id }
        var request = Self.post(hosts.googleAPI + "/drive/v3/files?fields=id", access: access)
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = Self.json(["name": "Wavesnap", "mimeType": kind])
        guard let id = try await send(request)["id"] as? String else { throw CloudError.failed(200) }
        return id
    }

    /// Dropbox's link opens a page about the file; with `raw=1` it opens the picture itself.
    static func pictureLink(_ link: String) -> URL? {
        guard var parts = URLComponents(string: link) else { return nil }
        parts.queryItems = (parts.queryItems ?? []).filter { !["dl", "raw"].contains($0.name) }
            + [URLQueryItem(name: "raw", value: "1")]
        return parts.url
    }

    // MARK: Requests

    private static func request(_ method: String, _ address: String, access: String? = nil) -> URLRequest {
        var request = URLRequest(url: URL(string: address)!, timeoutInterval: 60)
        request.httpMethod = method
        if let access { request.setValue("Bearer \(access)", forHTTPHeaderField: "Authorization") }
        return request
    }

    private static func post(_ address: String, access: String? = nil) -> URLRequest {
        request("POST", address, access: access)
    }

    private func send(_ request: URLRequest) async throws -> [String: Any] {
        let data: Data, response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch let error as URLError where error.code == .cancelled {
            throw CancellationError()
        } catch is URLError {
            throw CloudError.offline
        }
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        let reply = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
        guard !(200..<300).contains(status) else { return reply }
        throw Self.problem(status, String(decoding: data.prefix(4000), as: UTF8.self))
    }

    /// Both services put a short code for what went wrong in the reply.
    static func problem(_ status: Int, _ body: String) -> CloudError {
        func says(_ words: String...) -> Bool { words.contains { body.contains($0) } }
        if says("insufficient_space", "storageQuotaExceeded") { return .full }
        if says("shared_link_already_exists") { return .alreadyShared }
        if says("email_not_verified", "publishOutNotPermitted", "settings_error") { return .noPublicLinks }
        if status == 401 || says("invalid_grant", "missing_scope", "insufficientPermissions") { return .signedOut }
        if says("not_found") { return .failed(404) }
        return .failed(status)
    }

    private static func json(_ value: [String: Any]) -> Data {
        (try? JSONSerialization.data(withJSONObject: value, options: [.sortedKeys, .withoutEscapingSlashes])) ?? Data()
    }

    /// Dropbox takes its instructions in a header, where only plain letters are allowed.
    static func asciiJSON(_ value: [String: Any]) -> String {
        String(decoding: json(value), as: UTF8.self).utf16.map {
            $0 < 127 ? String(UnicodeScalar(UInt8($0))) : String(format: "\\u%04x", $0)
        }.joined()
    }

    static func form(_ values: [String: String]) -> String {
        let plain = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
        return values.sorted { $0.key < $1.key }.map { name, value in
            "\(name)=\(value.addingPercentEncoding(withAllowedCharacters: plain) ?? "")"
        }.joined(separator: "&")
    }
}
