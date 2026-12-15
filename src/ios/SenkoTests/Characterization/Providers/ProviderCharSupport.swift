import Foundation
import ObjectiveC
import XCTest
@testable import Senko

/// HTTP plumbing for the provider characterization suites.
///
/// Every request the app makes while a stub is active is captured (URL,
/// method, headers, body bytes) and answered from a scripted response, so the
/// suites can pin the wire format of each provider without a network. Sessions
/// the providers build themselves are reached by adding the stub to every
/// `URLSessionConfiguration.default` / `.ephemeral` the process creates, and
/// `URLSession.shared` is reached through `URLProtocol.registerClass`. The stub
/// only answers while a test has activated it, so other suites are untouched.
///
/// Requests the app starts on its own schedule (see `isBackgroundTraffic`) are
/// failed offline without being captured or consuming a scripted reply: they are
/// not part of the wire under test, and whether one lands inside a test depends
/// on simulator state, not on the code being characterized.
final class CharHTTPStub: URLProtocol {
    struct Captured {
        let url: String
        let method: String
        let headers: [String: String]
        let body: Data
        let at: Date
        let timeout: TimeInterval

        var json: [String: Any]? { CharJSON.object(body) }
        var bodyText: String { String(decoding: body, as: UTF8.self) }

        /// Header lookup that ignores case, as HTTP does.
        func header(_ name: String) -> String? {
            headers.first { $0.key.caseInsensitiveCompare(name) == .orderedSame }?.value
        }
    }

    enum Reply {
        /// A complete response, delivered in `chunks` (each its own `didLoad`).
        case http(status: Int, headers: [String: String], chunks: [Data], gap: TimeInterval)
        /// Fail before any response arrives.
        case fail(URLError.Code)
        /// Send headers and the given chunks, then fail mid-body.
        case failAfter(status: Int, headers: [String: String], chunks: [Data], code: URLError.Code)
        /// Send headers and chunks, then never finish (until the client stops).
        case hang(status: Int, headers: [String: String], chunks: [Data])
        /// Answer with a redirect to `to`, the request's headers carried over, as a
        /// plain HTTP loader proposes; the session's delegate decides whether to follow.
        case redirect(status: Int, to: URL)

        static func json(_ status: Int, _ body: String, headers: [String: String] = [:]) -> Reply {
            var h = ["Content-Type": "application/json"]
            h.merge(headers) { _, new in new }
            return .http(status: status, headers: h, chunks: [Data(body.utf8)], gap: 0)
        }

        /// An SSE body, one chunk per element.
        static func sse(_ events: [String], status: Int = 200, gap: TimeInterval = 0) -> Reply {
            .http(status: status, headers: ["Content-Type": "text/event-stream"],
                  chunks: events.map { Data($0.utf8) }, gap: gap)
        }
    }

    private static let lock = NSLock()
    nonisolated(unsafe) private static var _active = false
    nonisolated(unsafe) private static var _captured: [Captured] = []
    nonisolated(unsafe) private static var _responder: ((Captured, Int) -> Reply)?
    nonisolated(unsafe) private static var _stopped = 0
    nonisolated(unsafe) private static var installed = false

    static var captured: [Captured] { lock.withLock { _captured } }
    static var stopCount: Int { lock.withLock { _stopped } }

    /// Activate the stub. `responder` receives each request and its 0-based index.
    static func activate(_ responder: @escaping (Captured, Int) -> Reply) {
        installOnce()
        lock.withLock {
            _captured = []
            _stopped = 0
            _responder = responder
            _active = true
        }
    }

    static func activate(_ replies: [Reply]) {
        activate { _, i in replies[min(i, replies.count - 1)] }
    }

    static func deactivate() {
        lock.withLock {
            _active = false
            _responder = nil
        }
    }

    private static func installOnce() {
        lock.withLock {
            guard !installed else { return }
            installed = true
            URLProtocol.registerClass(CharHTTPStub.self)
            for (original, replacement) in [
                (#selector(getter: URLSessionConfiguration.default), #selector(URLSessionConfiguration.char_stubbedDefault)),
                (#selector(getter: URLSessionConfiguration.ephemeral), #selector(URLSessionConfiguration.char_stubbedEphemeral)),
            ] {
                if let a = class_getClassMethod(URLSessionConfiguration.self, original),
                   let b = class_getClassMethod(URLSessionConfiguration.self, replacement) {
                    method_exchangeImplementations(a, b)
                }
            }
            // Sessions kept from before the swap would not see the stub.
            OpenAIStreamSessions.shared.reset()
            SenkoManagedStreams.shared.cancelAll()
        }
    }

    // MARK: URLProtocol

    override class func canInit(with request: URLRequest) -> Bool {
        lock.withLock { _active }
    }

    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    /// The models.dev catalog refresh. `ModelsDevStore` schedules it on the first
    /// catalog read in a process whose on-disk cache is missing or older than
    /// 48 h, so on a fresh simulator it can fire mid-test (for example during a
    /// retry backoff) and show up as an extra captured request.
    static func isBackgroundTraffic(_ request: URLRequest) -> Bool {
        request.url?.host == "models.dev"
    }

    private var cancelled = false
    private let stateLock = NSLock()

    override func startLoading() {
        if Self.isBackgroundTraffic(request) {
            client?.urlProtocol(self, didFailWithError: URLError(.notConnectedToInternet))
            return
        }
        var body = request.httpBody ?? Data()
        if body.isEmpty, let stream = request.httpBodyStream {
            stream.open()
            var buffer = [UInt8](repeating: 0, count: 64 * 1024)
            while stream.hasBytesAvailable {
                let n = stream.read(&buffer, maxLength: buffer.count)
                if n <= 0 { break }
                body.append(buffer, count: n)
            }
            stream.close()
        }
        let captured = Captured(url: request.url?.absoluteString ?? "",
                                method: request.httpMethod ?? "GET",
                                headers: request.allHTTPHeaderFields ?? [:],
                                body: body, at: Date(), timeout: request.timeoutInterval)
        let (reply, ok): (Reply?, Bool) = Self.lock.withLock {
            guard Self._active, let responder = Self._responder else { return (nil, false) }
            let index = Self._captured.count
            Self._captured.append(captured)
            return (responder(captured, index), true)
        }
        guard ok, let reply else {
            client?.urlProtocol(self, didFailWithError: URLError(.notConnectedToInternet))
            return
        }
        let url = request.url!
        DispatchQueue.global().async { [weak self] in
            guard let self else { return }
            switch reply {
            case .fail(let code):
                self.client?.urlProtocol(self, didFailWithError: URLError(code))
            case .http(let status, let headers, let chunks, let gap):
                self.respond(url: url, status: status, headers: headers)
                for chunk in chunks {
                    if self.isCancelled { return }
                    if gap > 0 { Thread.sleep(forTimeInterval: gap) }
                    self.client?.urlProtocol(self, didLoad: chunk)
                }
                if !self.isCancelled { self.client?.urlProtocolDidFinishLoading(self) }
            case .failAfter(let status, let headers, let chunks, let code):
                self.respond(url: url, status: status, headers: headers)
                for chunk in chunks { self.client?.urlProtocol(self, didLoad: chunk) }
                Thread.sleep(forTimeInterval: 0.05)
                self.client?.urlProtocol(self, didFailWithError: URLError(code))
            case .hang(let status, let headers, let chunks):
                self.respond(url: url, status: status, headers: headers)
                for chunk in chunks { self.client?.urlProtocol(self, didLoad: chunk) }
            case .redirect(let status, let target):
                let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: "HTTP/1.1",
                                               headerFields: ["Location": target.absoluteString])!
                var next = self.request
                next.url = target
                self.client?.urlProtocol(self, wasRedirectedTo: next, redirectResponse: response)
                // Refused redirects end here with the redirect response itself.
                self.client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
                self.client?.urlProtocolDidFinishLoading(self)
            }
        }
    }

    private var isCancelled: Bool { stateLock.withLock { cancelled } }

    private func respond(url: URL, status: Int, headers: [String: String]) {
        let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: "HTTP/1.1", headerFields: headers)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
    }

    override func stopLoading() {
        stateLock.withLock { cancelled = true }
        Self.lock.withLock { Self._stopped += 1 }
    }
}

extension URLSessionConfiguration {
    // After the swap these names point at the original getters.
    @objc dynamic class func char_stubbedDefault() -> URLSessionConfiguration {
        let config = char_stubbedDefault()
        config.protocolClasses = [CharHTTPStub.self] + (config.protocolClasses ?? [])
        return config
    }

    @objc dynamic class func char_stubbedEphemeral() -> URLSessionConfiguration {
        let config = char_stubbedEphemeral()
        config.protocolClasses = [CharHTTPStub.self] + (config.protocolClasses ?? [])
        return config
    }
}

/// Canonical text for JSON comparisons: sorted keys, unescaped slashes.
enum CharWire {
    static func canonical(_ object: Any) -> String {
        guard JSONSerialization.isValidJSONObject(object),
              let data = try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys, .withoutEscapingSlashes])
        else { return "<invalid JSON object>" }
        return String(decoding: data, as: UTF8.self)
    }

    static func canonical(data: Data) -> String {
        guard let object = try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed]) else {
            return "<not JSON: \(String(decoding: data, as: UTF8.self))>"
        }
        if object is [Any] || object is [String: Any] { return canonical(object) }
        return String(decoding: data, as: UTF8.self)
    }

    /// A form-encoded body with its fields sorted (the app builds them from a dictionary).
    static func sortedForm(_ body: String) -> String {
        body.split(separator: "&").map(String.init).sorted().joined(separator: "&")
    }

    /// Replaces random UUIDs (minted per call) with a stable marker.
    static func redactUUIDs(_ text: String) -> String {
        text.replacingOccurrences(of: #"[0-9A-Fa-f]{8}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{12}"#,
                                  with: "<uuid>", options: .regularExpression)
    }

    /// Headers as sorted `name: value` lines, names lower-cased.
    static func headerLines(_ headers: [String: String], dropping: Set<String> = []) -> [String] {
        headers.map { ($0.key.lowercased(), $0.value) }
            .filter { !dropping.contains($0.0) }
            .sorted { $0.0 < $1.0 }
            .map { "\($0.0): \($0.1)" }
    }
}

/// Golden comparisons. On mismatch the actual text is also written under
/// `<repo>/build/char-goldens/` so a deliberate change can be reviewed in full.
enum CharGolden {
    static func dump(_ name: String, _ actual: String, file: StaticString = #filePath) {
        let repo = URL(fileURLWithPath: "\(file)")
            .deletingLastPathComponent() // file
            .deletingLastPathComponent() // Providers
            .deletingLastPathComponent() // Characterization
            .deletingLastPathComponent() // SenkoTests
            .deletingLastPathComponent() // ios
            .deletingLastPathComponent() // src
        let dir = repo.appendingPathComponent("build/char-goldens", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try? Data(actual.utf8).write(to: dir.appendingPathComponent("\(name).txt"))
    }

    static func assertEqual(_ actual: String, _ expected: String, _ name: String,
                            file: StaticString = #filePath, line: UInt = #line) {
        if actual != expected { dump(name, actual) }
        XCTAssertEqual(actual, expected, name, file: file, line: line)
    }

    static func assertJSON(_ actual: Data, _ expected: String, _ name: String,
                           file: StaticString = #filePath, line: UInt = #line) {
        assertEqual(CharWire.canonical(data: actual), expected, name, file: file, line: line)
    }
}

/// Collects a stream into a list, with a deadline so a hung stream fails the test.
enum CharStream {
    private final class Box<T>: @unchecked Sendable {
        var items: [T] = []
        var error: Error?
        let stream: AsyncThrowingStream<T, Error>
        init(_ stream: AsyncThrowingStream<T, Error>) { self.stream = stream }
    }

    static func collect<T>(_ stream: AsyncThrowingStream<T, Error>, timeout: TimeInterval = 10)
        async -> (items: [T], error: Error?)
    {
        let box = Box(stream)
        let task = Task {
            do {
                for try await item in box.stream { box.items.append(item) }
            } catch {
                box.error = error
            }
        }
        let watchdog = Task {
            try? await Task.sleep(nanoseconds: UInt64(timeout * 1_000_000_000))
            if !Task.isCancelled { task.cancel() }
        }
        await task.value
        watchdog.cancel()
        return (box.items, box.error)
    }
}

/// One-line descriptions of shared stream events, for exact sequence goldens.
enum CharEvents {
    static func describe(_ event: AgentStreamEvent) -> String {
        switch event {
        case .contentBlockStart(.text): return "blockStart(text)"
        case .contentBlockStart(.toolUse(let id, let name)): return "blockStart(toolUse \(id) \(name))"
        case .textDelta(let t): return "text(\(t))"
        case .toolInputDelta(let name, let acc, _): return "toolInput(\(name) \(acc))"
        case .toolCallComplete(let id, let name, let args, let meta):
            let sig = meta?.thoughtSignature.map { " sig=\($0)" } ?? ""
            return "toolCall(\(id) \(name) \(CharWire.canonical(args))\(sig))"
        case .usage(let u): return "usage(\(usage(u)))"
        case .thinkingDelta(let t): return "thinking(\(t))"
        case .reasoningContent(let t): return "reasoning(\(t))"
        case .reasoningEcho(let echo): return "reasoningEcho(\(echo.providerKind) \(echo.modelId) \(echo.items.count))"
        case .done(let reason): return "done(\(reason))"
        }
    }

    static func describe(_ chunk: LLMStreamChunk) -> String {
        switch chunk {
        case .started: return "started"
        case .text(let t): return "text(\(t))"
        case .usage(let u): return "usage(\(usage(u)))"
        case .finished(let r): return "finished(\(r ?? "nil"))"
        }
    }

    static func usage(_ u: LLMUsage) -> String {
        "in=\(u.inputTokens) out=\(u.outputTokens) cw=\(u.cacheCreationInputTokens.map(String.init) ?? "nil") cr=\(u.cacheReadInputTokens.map(String.init) ?? "nil")"
    }

    /// `LLMError` as a stable one-liner (case plus payload).
    static func error(_ error: Error?) -> String {
        guard let error else { return "nil" }
        if let e = error as? LLMError {
            switch e {
            case .invalidAPIKey(let d): return "invalidAPIKey(\(d))"
            case .networkError(let u): return "networkError(\(code(u)))"
            case .providerError(let m): return "providerError(\(m))"
            case .transientError(let m): return "transientError(\(m))"
            case .decodingError: return "decodingError"
            case .rateLimited: return "rateLimited"
            case .cancelled: return "cancelled"
            case .unknown(let u): return "unknown(\(u.map(code) ?? "nil"))"
            }
        }
        // The app target's LLMError may not cast to the test target's copy; read
        // the case and payload reflectively so both describe the same way.
        if String(reflecting: type(of: error)).hasSuffix("LLMError") {
            let mirror = Mirror(reflecting: error)
            guard let child = mirror.children.first, let label = child.label else { return "\(error)" }
            let payload = Mirror(reflecting: child.value).children.first?.value ?? child.value
            switch label {
            case "networkError", "decodingError":
                return "\(label)(\((payload as? Error).map(code) ?? "\(payload)"))"
            case "unknown":
                return "unknown(\((payload as? Error).map(code) ?? "nil"))"
            default:
                return "\(label)(\(payload))"
            }
        }
        return "raw(\(code(error)))"
    }

    private static func code(_ error: Error) -> String {
        if let u = error as? URLError { return "URLError \(u.code.rawValue)" }
        let ns = error as NSError
        return "\(ns.domain) \(ns.code)"
    }
}
