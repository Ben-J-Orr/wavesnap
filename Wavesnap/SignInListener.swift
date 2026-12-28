import Foundation
import Network

/// Waits on this Mac for the browser to come back from signing in. It answers only this Mac
/// (127.0.0.1), only while a sign-in is under way, and only to the sign-in that was started.
final class SignInListener: @unchecked Sendable {
    static let port: UInt16 = 47823

    private let queue = DispatchQueue(label: "local.wavesnap.sign-in")
    private let state: String
    private let port: UInt16
    private var listener: NWListener?
    private var waiting: CheckedContinuation<String, Error>?
    private var result: Result<String, Error>?

    init(state: String, port: UInt16 = SignInListener.port) {
        self.state = state
        self.port = port
    }

    /// Starts listening. Returns once the browser could be answered, so it is opened after this.
    /// The sign-in before this one may only just have let go of the port, so it tries for a moment.
    func start() async throws {
        for _ in 0..<8 {
            do { return try await listen() } catch CloudError.signInBusy { try await Task.sleep(for: .milliseconds(250)) }
        }
        try await listen()
    }

    private func listen() async throws {
        let parameters = NWParameters.tcp
        parameters.allowLocalEndpointReuse = true
        parameters.requiredLocalEndpoint = .hostPort(host: .ipv4(.loopback), port: NWEndpoint.Port(rawValue: port)!)
        guard let listener = try? NWListener(using: parameters) else { throw CloudError.signInBusy }
        try await withCheckedThrowingContinuation { (ready: CheckedContinuation<Void, Error>) in
            let once = Once()
            listener.stateUpdateHandler = { state in
                switch state {
                case .ready:
                    if once.first() { ready.resume() }
                case .failed, .cancelled, .waiting:
                    guard once.first() else { return }
                    listener.cancel()
                    ready.resume(throwing: CloudError.signInBusy)
                default: break
                }
            }
            listener.newConnectionHandler = { [weak self] in self?.answer($0) }
            queue.async {
                self.listener = listener
                listener.start(queue: self.queue)
            }
        }
    }

    /// True the first time it is asked. Only used on `queue`.
    private final class Once: @unchecked Sendable {
        private var used = false
        func first() -> Bool {
            defer { used = true }
            return !used
        }
    }

    /// The code the browser brings back.
    func code() async throws -> String {
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { waiting in
                queue.async {
                    if let result = self.result { waiting.resume(with: result) } else { self.waiting = waiting }
                }
            }
        } onCancel: {
            stop()
        }
    }

    func stop() {
        queue.async { self.finish(.failure(CloudError.cancelled)) }
    }

    private func finish(_ result: Result<String, Error>) {
        guard self.result == nil else { return }
        self.result = result
        waiting?.resume(with: result)
        waiting = nil
        // A moment for the browser to be sent its page.
        queue.asyncAfter(deadline: .now() + 0.5) { [listener] in listener?.cancel() }
        listener = nil
    }

    private func answer(_ connection: NWConnection) {
        connection.start(queue: queue)
        connection.receive(minimumIncompleteLength: 1, maximumLength: 16384) { [weak self] data, _, _, _ in
            guard let self, let data else { return connection.cancel() }
            let reply = Self.read(String(decoding: data, as: UTF8.self), state: self.state)
            let page = switch reply {
            case .success: Self.page("Wavesnap is connected", "You can close this page and go back to Wavesnap.")
            case .failure: Self.page("Wavesnap didn't connect", "Go back to Wavesnap and try again.")
            case nil: "HTTP/1.1 404 Not Found\r\nContent-Length: 0\r\nConnection: close\r\n\r\n"
            }
            connection.send(content: Data(page.utf8), completion: .contentProcessed { _ in connection.cancel() })
            if let reply { self.finish(reply.mapError { $0 }) }
        }
    }

    /// The code in the browser's request; nil for anything that isn't an answer to this sign-in.
    static func read(_ request: String, state: String) -> Result<String, CloudError>? {
        let line = request.prefix { $0 != "\r\n" && $0 != "\n" && $0 != "\r" }.split(separator: " ")
        guard line.count >= 2, line[0] == "GET", let parts = URLComponents(string: String(line[1])), parts.path == "/" else { return nil }
        func value(_ name: String) -> String? { parts.queryItems?.first { $0.name == name }?.value }
        guard value("state") == state else { return nil }
        if let code = value("code"), !code.isEmpty { return .success(code) }
        return .failure(.signInRefused)
    }

    private static func page(_ title: String, _ detail: String) -> String {
        let body = """
        <!doctype html><html lang="en"><meta charset="utf-8"><title>\(title)</title>
        <style>body{margin:0;min-height:100vh;display:grid;place-content:center;text-align:center;\
        background:#14121c;color:#fff;font:17px/1.5 -apple-system,sans-serif}h1{font-size:28px;margin:0 0 6px}p{margin:0;opacity:.8}</style>
        <h1>\(title)</h1><p>\(detail)</p></html>
        """
        return "HTTP/1.1 200 OK\r\nContent-Type: text/html; charset=utf-8\r\nContent-Length: \(body.utf8.count)\r\nCache-Control: no-store\r\nConnection: close\r\n\r\n\(body)"
    }
}
