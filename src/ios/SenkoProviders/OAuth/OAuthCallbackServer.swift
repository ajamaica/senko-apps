import Foundation
import Darwin

/// What the browser handed back on the loopback redirect.
struct OAuthCallbackResult: Equatable, Sendable {
    let code: String
    let state: String?
}

/// A one-shot RFC 8252 loopback receiver for OAuth redirects.
///
/// Provider sign-ins and MCP authorization bind it on their registered
/// redirect port, open the authorize page, then await `waitForCallback`. The
/// listener accepts on a private serial queue through a dispatch read source,
/// so it never blocks a thread in `accept` and `stop()` cannot deadlock.
///
/// Outcomes, in the order they can happen:
/// - a request to the callback path with a non-empty `code` answers 200,
///   stops the listener and delivers the code and state;
/// - a callback without a code answers 400 and fails the waiter with the
///   provider's `error` value, but keeps listening so a retry can still land;
/// - `OPTIONS` answers a CORS preflight (some providers post from the page);
/// - any other path answers 404;
/// - the wait times out, or `stop()` cancels it.
final class OAuthCallbackServer: @unchecked Sendable {
    let port: UInt16
    let callbackPath: String
    let optionsCORSAllowedHosts: Set<String>

    private let queue = DispatchQueue(label: "com.usesenko.oauth.loopback")
    private let lock = NSLock()
    private var listener: Int32 = -1
    private var source: DispatchSourceRead?
    private var stopped = false
    private var waiter: CheckedContinuation<OAuthCallbackResult, Error>?
    /// An outcome that arrived before anyone waited; handed to the next waiter.
    private var early: Result<OAuthCallbackResult, Error>?
    private var waitGeneration = 0
    /// Test hook: runs after a callback's outcome is recorded and before the
    /// HTTP reply is written, the window in which Safari can be dismissed.
    var beforeResponse: (() -> Void)?

    init(port: UInt16, callbackPath: String = "/callback", optionsCORSAllowedHosts: some Sequence<String> = [String]()) {
        self.port = port
        self.callbackPath = callbackPath
        self.optionsCORSAllowedHosts = Set(optionsCORSAllowedHosts.map { $0.lowercased() })
    }

    deinit { closeListener() }

    // MARK: Lifecycle

    /// Binds and starts listening. Calling it again while listening does nothing.
    func start() throws {
        guard lock.withLock({ source == nil }) else { return }
        let fd = socket(AF_INET, SOCK_STREAM, IPPROTO_TCP)
        guard fd >= 0 else { throw Self.failure("Could not open the sign-in callback socket (errno \(errno)).") }
        var on: Int32 = 1
        let size = socklen_t(MemoryLayout<Int32>.size)
        setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &on, size)
        setsockopt(fd, SOL_SOCKET, SO_REUSEPORT, &on, size)

        var address = sockaddr_in()
        address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = port.bigEndian
        address.sin_addr = in_addr(s_addr: INADDR_ANY.bigEndian)
        let bound = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        guard bound == 0 else {
            let code = errno
            close(fd)
            throw Self.failure("Could not use port \(port) for the sign-in callback (errno \(code)).")
        }
        guard listen(fd, 1) == 0 else {
            let code = errno
            close(fd)
            throw Self.failure("Could not listen for the sign-in callback (errno \(code)).")
        }
        _ = fcntl(fd, F_SETFL, fcntl(fd, F_GETFL) | O_NONBLOCK)

        let readable = DispatchSource.makeReadSource(fileDescriptor: fd, queue: queue)
        readable.setEventHandler { [weak self] in self?.acceptPending(on: fd) }
        readable.setCancelHandler { close(fd) }
        lock.withLock {
            listener = fd
            source = readable
            stopped = false
        }
        readable.resume()
    }

    /// Waits for the redirect. A second call replaces nothing: it gets any
    /// outcome that arrived before it, or the next one.
    func waitForCallback(timeout: TimeInterval) async throws -> OAuthCallbackResult {
        try await withCheckedThrowingContinuation { continuation in
            let generation: Int? = lock.withLock {
                if let early {
                    self.early = nil
                    continuation.resume(with: early)
                    return nil
                }
                if stopped && source == nil && listener < 0 {
                    continuation.resume(throwing: Self.failure("The sign-in callback server is not running."))
                    return nil
                }
                waiter = continuation
                waitGeneration += 1
                return waitGeneration
            }
            guard let generation else { return }
            queue.asyncAfter(deadline: .now() + Self.clampedTimeout(timeout)) { [weak self] in
                self?.expire(generation: generation)
            }
        }
    }

    /// Closes the listener first, then fails a still-pending waiter with
    /// "cancelled". A callback that already succeeded keeps its result.
    func stop() {
        closeListener()
        let pending: CheckedContinuation<OAuthCallbackResult, Error>? = lock.withLock {
            stopped = true
            defer { waiter = nil }
            return waiter
        }
        pending?.resume(throwing: Self.failure("The sign-in was cancelled."))
    }

    // MARK: Connection handling

    private func acceptPending(on fd: Int32) {
        while true {
            let client = accept(fd, nil, nil)
            guard client >= 0 else { return }
            handle(client)
        }
    }

    private func handle(_ client: Int32) {
        defer { close(client) }
        var on: Int32 = 1
        setsockopt(client, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
        // Accepted sockets inherit O_NONBLOCK; read with a short timeout instead.
        _ = fcntl(client, F_SETFL, fcntl(client, F_GETFL) & ~O_NONBLOCK)
        var timeout = timeval(tv_sec: 5, tv_usec: 0)
        setsockopt(client, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))

        var buffer = [UInt8](repeating: 0, count: 4096)
        let count = read(client, &buffer, buffer.count)
        guard count > 0 else { return }
        let request = LoopbackRequest(String(decoding: buffer[0..<count], as: UTF8.self))
        respond(to: request, on: client)
    }

    private func respond(to request: LoopbackRequest, on client: Int32) {
        if request.method == "OPTIONS" {
            let origin = request.headers["origin"].flatMap { value -> String? in
                guard let host = URL(string: value)?.host?.lowercased(),
                      optionsCORSAllowedHosts.contains(host) else { return nil }
                return value
            }
            send(client, status: "204 No Content", headers: [
                ("Access-Control-Allow-Origin", origin ?? "null"),
                ("Access-Control-Allow-Methods", "GET, OPTIONS"),
                ("Access-Control-Allow-Headers", "*"),
                ("Access-Control-Max-Age", "600"),
            ])
            return
        }
        guard request.path.hasPrefix(callbackPath) else {
            send(client, status: "404 Not Found", html: Self.page(title: "Not found", message: "This address is only used to finish signing in to Senko."))
            return
        }
        let query = request.query
        // The outcome is recorded before the browser gets its reply. Showing
        // the page is what lets the user dismiss Safari, and that dismissal can
        // call stop(); by then the waiter already has its result, so a
        // finished sign-in is never reported as cancelled.
        guard let code = query["code"], !code.isEmpty else {
            let reason = query["error"].map { "The provider reported: \($0)." } ?? "No authorization code was returned."
            deliver(.failure(Self.failure("Sign-in failed. \(reason)")), stop: false)
            beforeResponse?()
            send(client, status: "400 Bad Request", html: Self.page(title: "Sign-in failed", message: "The provider did not return an authorization code. Return to Senko and try again."))
            return
        }
        deliver(.success(OAuthCallbackResult(code: code, state: query["state"])), stop: true)
        beforeResponse?()
        send(client, status: "200 OK", html: Self.page(title: "Signed in", message: "You can close this page and return to Senko."))
    }

    private func deliver(_ outcome: Result<OAuthCallbackResult, Error>, stop: Bool) {
        let pending: CheckedContinuation<OAuthCallbackResult, Error>? = lock.withLock {
            if stop { stopped = true }
            guard let waiter else {
                early = outcome
                return nil
            }
            self.waiter = nil
            return waiter
        }
        if stop { closeListener() }
        pending?.resume(with: outcome)
    }

    private func expire(generation: Int) {
        let pending: CheckedContinuation<OAuthCallbackResult, Error>? = lock.withLock {
            guard !stopped, waitGeneration == generation, let waiter else { return nil }
            stopped = true
            self.waiter = nil
            return waiter
        }
        guard let pending else { return }
        closeListener()
        pending.resume(throwing: Self.failure("OAuth callback timeout: the sign-in did not finish in time."))
    }

    private func closeListener() {
        let active: DispatchSourceRead? = lock.withLock {
            defer { source = nil; listener = -1 }
            return source
        }
        active?.cancel()
    }

    // MARK: Responses

    private func send(_ client: Int32, status: String, headers: [(String, String)] = [], html: String? = nil) {
        let body = Data((html ?? "").utf8)
        var head = "HTTP/1.1 \(status)\r\n"
        if html != nil { head += "Content-Type: text/html; charset=utf-8\r\n" }
        for (name, value) in headers { head += "\(name): \(value)\r\n" }
        head += "Content-Length: \(body.count)\r\nConnection: close\r\n\r\n"
        let bytes = Data(head.utf8) + body
        bytes.withUnsafeBytes { raw in
            var offset = 0
            while offset < raw.count {
                let written = write(client, raw.baseAddress! + offset, raw.count - offset)
                guard written > 0 else { return }
                offset += written
            }
        }
    }

    private static func page(title: String, message: String) -> String {
        """
        <!doctype html><html><head><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1">\
        <title>Senko</title></head><body style="font-family:-apple-system,system-ui,sans-serif;text-align:center;padding:48px 16px">\
        <h1 style="font-size:22px">\(title)</h1><p>\(message)</p></body></html>
        """
    }

    /// A finite, non-negative wait of at most a day; NaN or infinite values
    /// would otherwise overflow the dispatch deadline.
    static func clampedTimeout(_ timeout: TimeInterval) -> TimeInterval {
        guard timeout.isFinite else { return timeout.isNaN ? 0 : 86_400 }
        return min(max(timeout, 0), 86_400)
    }

    private static func failure(_ message: String) -> LLMError { .providerError(message: message) }
}

/// The parts of a loopback HTTP request the server routes on.
struct LoopbackRequest: Equatable {
    var method = ""
    var path = ""
    var query: [String: String] = [:]
    /// Header names are lowercased.
    var headers: [String: String] = [:]

    init(_ raw: String) {
        let lines = raw.components(separatedBy: "\r\n")
        let parts = (lines.first ?? "").split(separator: " ", omittingEmptySubsequences: true)
        guard parts.count >= 2 else { return }
        method = parts[0].uppercased()
        let target = String(parts[1])
        let components = URLComponents(string: target)
        path = components?.path ?? target.components(separatedBy: "?")[0]
        for item in components?.queryItems ?? [] where query[item.name] == nil {
            query[item.name] = item.value ?? ""
        }
        for line in lines.dropFirst() {
            guard !line.isEmpty else { break }
            guard let colon = line.firstIndex(of: ":") else { continue }
            let name = line[..<colon].trimmingCharacters(in: .whitespaces).lowercased()
            headers[name] = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
        }
    }
}
