import Foundation
import SwiftAnthropic

final class OAuthHTTPClient: AnthropicHTTPClient {
    init(tokenProvider: @escaping @Sendable () async throws -> String) { super.init(mode: .oauth(tokenProvider)) }
}
final class EagerStreamingHTTPClient: AnthropicHTTPClient {
    init(customUserAgent: String? = nil) { super.init(mode: .key(customUserAgent)) }
}
final class DualAuthHTTPClient: AnthropicHTTPClient {
    init(customUserAgent: String? = nil) { super.init(mode: .manual(customUserAgent)) }
}

/// The pinned SDK keeps HTTPRequest fields internal. Its public URLSession
/// adapter materializes them; one scoped interceptor then applies our contract.
class AnthropicHTTPClient: HTTPClient {
    fileprivate enum Mode: Sendable {
        case key(String?), manual(String?), oauth(@Sendable () async throws -> String)
    }
    private let mode: Mode
    fileprivate init(mode: Mode) { self.mode = mode }

    func data(for request: HTTPRequest) async throws -> (Data, HTTPResponse) {
        let call = AnthropicHTTPCall(mode: mode, options: RequestBodyPatcher.currentOptions)
        defer { call.finish(cancel: false) }
        let (data, response) = try await withTaskCancellationHandler {
            try Task.checkCancellation()
            return try await call.adapter.data(for: request)
        } onCancel: { call.finish(cancel: true) }
        if let target = call.refusedRedirect { throw ProviderRedirectRefused(target: target) }
        let status = call.status
        if status >= 400 { throw AnthropicHTTPFailure(status: status, body: data, streaming: false) }
        return (data, response)
    }
    func bytes(for request: HTTPRequest) async throws -> (HTTPByteStream, HTTPResponse) {
        let call = AnthropicHTTPCall(mode: mode, options: RequestBodyPatcher.currentOptions)
        do {
            let (bytes, response) = try await withTaskCancellationHandler {
                try Task.checkCancellation()
                return try await call.adapter.bytes(for: request)
            } onCancel: { call.finish(cancel: true) }
            guard case .lines(let lines) = bytes else { throw URLError(.cannotParseResponse) }
            if let target = call.refusedRedirect { call.finish(cancel: true); throw ProviderRedirectRefused(target: target) }
            let status = call.status
            if status >= 400 {
                // The SDK gives up on a failed stream at its headers; wait for the
                // body here so the error carries it. The call's protocol collects
                // it by bytes, up to the limit; Stop ends the wait and the request.
                let body = await withTaskCancellationHandler {
                    await call.failedBody()
                } onCancel: { call.finish(cancel: true) }
                call.finish(cancel: true)
                try Task.checkCancellation()
                throw AnthropicHTTPFailure(status: status, body: body, streaming: true)
            }
            // The SDK adapter's producer does not install a termination handler.
            // Invalidating its private session releases that producer on Stop.
            let stream = AsyncThrowingStream<String, Error> { continuation in
                let task = Task {
                    defer { call.finish(cancel: false) }
                    do {
                        for try await line in lines {
                            try Task.checkCancellation()
                            continuation.yield(line)
                        }
                        continuation.finish()
                    } catch { continuation.finish(throwing: error) }
                }
                continuation.onTermination = { termination in
                    if case .cancelled = termination { call.finish(cancel: true) }
                    task.cancel()
                }
            }
            return (.lines(stream), response)
        } catch {
            call.finish(cancel: true)
            throw error
        }
    }
}

/// A response with status 400 or more, with its own body. It stands for the
/// error the SDK would have thrown (`description` is that error's), so the
/// error policy classifies it the same way and reads the body from it.
struct AnthropicHTTPFailure: Error, CustomStringConvertible {
    static let bodyLimit = 64 * 1024
    let status: Int
    let body: String
    let sdkError: APIError

    init(status: Int, body: Data, streaming: Bool) {
        self.status = status
        self.body = String(decoding: body.prefix(Self.bodyLimit), as: UTF8.self)
        // The SDK's own text: the status, then, for a whole body in its
        // documented error shape, the message run on without a space.
        var text = "status code \(status)"
        if !streaming, let object = try? JSONSerialization.jsonObject(with: body) as? [String: Any],
           object["type"] is String, let error = object["error"] as? [String: Any],
           error["type"] is String, let message = error["message"] as? String {
            text += message
        }
        sdkError = .responseUnsuccessful(description: text)
    }

    var description: String { String(describing: sdkError) }
}

private struct AnthropicHTTPContext: Sendable {
    let mode: AnthropicHTTPClient.Mode
    let options: RequestBodyPatcher.Options
    let outcome: AnthropicHTTPOutcome
}

/// The status of one call's response, written by the protocol that received it
/// (the SDK keeps `HTTPResponse.statusCode` internal), and the body of a failed
/// one, collected by bytes up to `AnthropicHTTPFailure.bodyLimit`.
private final class AnthropicHTTPOutcome: @unchecked Sendable {
    private let lock = NSLock()
    private var value = 0
    private var refused: String?
    private var body = Data()
    private var ended = false
    private var waiters: [CheckedContinuation<Data, Never>] = []

    var status: Int {
        get { lock.withLock { value } }
        set { lock.withLock { value = newValue } }
    }
    /// The host of a redirect the provider rule refused.
    var refusedRedirect: String? {
        get { lock.withLock { refused } }
        set { lock.withLock { refused = newValue } }
    }

    /// Keeps bytes of a failed body; reaching the limit ends it.
    func append(_ data: Data) {
        let full = lock.withLock { () -> Bool in
            guard !ended else { return false }
            body.append(data.prefix(AnthropicHTTPFailure.bodyLimit - body.count))
            return body.count >= AnthropicHTTPFailure.bodyLimit
        }
        if full { end() }
    }

    /// The response is over (finished, failed or stopped).
    func end() {
        let (resumed, result) = lock.withLock { () -> ([CheckedContinuation<Data, Never>], Data) in
            guard !ended else { return ([], body) }
            ended = true
            defer { waiters = [] }
            return (waiters, body)
        }
        resumed.forEach { $0.resume(returning: result) }
    }

    /// The failed body, once the response is over or the limit reached.
    func failedBody() async -> Data {
        await withCheckedContinuation { continuation in
            let ready = lock.withLock { () -> Data? in
                if ended { return body }
                waiters.append(continuation)
                return nil
            }
            if let ready { continuation.resume(returning: ready) }
        }
    }
}

/// A scope is registered before the SDK sees the request and removed on every
/// exit, including cancellation before URLProtocol starts. No mutable options
/// are shared between calls, even when one client serves several conversations.
private final class AnthropicHTTPCall: @unchecked Sendable {
    static let header = "X-Senko-Anthropic-Call"
    private static let registryLock = NSLock()
    private static var contexts: [String: AnthropicHTTPContext] = [:]
    private let id: String
    private let session: URLSession
    private let outcome = AnthropicHTTPOutcome()
    let adapter: URLSessionHTTPClientAdapter
    /// The status of the response, once one has arrived (0 before).
    var status: Int { outcome.status }
    var refusedRedirect: String? { outcome.refusedRedirect }
    /// The body of a failed response, by bytes and bounded; returns once it is complete.
    func failedBody() async -> Data { await outcome.failedBody() }
    private let lock = NSLock()
    private var finished = false

    init(mode: AnthropicHTTPClient.Mode, options: RequestBodyPatcher.Options) {
        let id = UUID().uuidString
        self.id = id
        let outcome = self.outcome
        Self.registryLock.withLock { Self.contexts[id] = .init(mode: mode, options: options, outcome: outcome) }
        let configuration = URLSessionConfiguration.default
        configuration.timeoutIntervalForRequest = 600
        configuration.protocolClasses = [AnthropicRequestProtocol.self]
        configuration.httpAdditionalHeaders = [Self.header: id]
        session = URLSession(configuration: configuration)
        adapter = URLSessionHTTPClientAdapter(urlSession: session)
    }
    static func context(for request: URLRequest) -> AnthropicHTTPContext? {
        guard let id = request.value(forHTTPHeaderField: header) else { return nil }
        return registryLock.withLock { contexts[id] }
    }
    func finish(cancel: Bool) {
        let shouldFinish = lock.withLock { () -> Bool in
            guard !finished else { return false }
            finished = true
            return true
        }
        guard shouldFinish else { return }
        Self.registryLock.withLock { Self.contexts.removeValue(forKey: id) }
        if cancel { session.invalidateAndCancel() } else { session.finishTasksAndInvalidate() }
    }
    deinit { finish(cancel: true) }
}

private final class AnthropicRequestProtocol: URLProtocol, URLSessionDataDelegate, @unchecked Sendable {
    private let lock = NSLock()
    private var stopped = false
    private var preparation: Task<Void, Never>?
    private var session: URLSession?
    private var network: URLSessionDataTask?
    private var capture: AnthropicHTTPCapture?
    private var status = 0
    private var outcome: AnthropicHTTPOutcome?
    private var tracesAgent = false

    override class func canInit(with request: URLRequest) -> Bool { request.value(forHTTPHeaderField: AnthropicHTTPCall.header) != nil }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let context = AnthropicHTTPCall.context(for: request) else {
            client?.urlProtocol(self, didFailWithError: URLError(.cancelled)); return
        }
        if case .oauth = context.mode { tracesAgent = true }
        outcome = context.outcome
        let task = Task { [self] in
            do {
                let outgoing = (request as NSURLRequest).mutableCopy() as! NSMutableURLRequest
                RequestBodyPatcher.apply(to: outgoing, options: context.options)
                for name in [AnthropicHTTPCall.header, "X-Senko-OAuth-UUID", "X-Senko-Patch-UUID"] {
                    outgoing.setValue(nil, forHTTPHeaderField: name)
                }
                switch context.mode {
                case .key(let userAgent):
                    if let userAgent { outgoing.setValue(userAgent, forHTTPHeaderField: "User-Agent") }
                case .manual(let userAgent):
                    if let userAgent { outgoing.setValue(userAgent, forHTTPHeaderField: "User-Agent") }
                    if let key = outgoing.value(forHTTPHeaderField: "x-api-key") { outgoing.setValue("Bearer " + key, forHTTPHeaderField: "Authorization") }
                case .oauth(let tokenProvider):
                    let token = try await tokenProvider()
                    outgoing.setValue(nil, forHTTPHeaderField: "x-api-key")
                    outgoing.setValue("Bearer " + token, forHTTPHeaderField: "Authorization")
                    Self.fingerprint(outgoing)
                }
                try Task.checkCancellation()
                // Commit session creation and resume under the same lock as Stop.
                // A token lookup that finishes after cancellation cannot send.
                lock.withLock {
                    guard !stopped else { return }
                    let session = URLSession(configuration: .default, delegate: self, delegateQueue: nil)
                    self.session = session
                    capture = AnthropicHTTPCapture(outgoing as URLRequest)
                    let task = session.dataTask(with: outgoing as URLRequest)
                    network = task
                    task.resume()
                }
            } catch {
                if !lock.withLock({ stopped }) { client?.urlProtocol(self, didFailWithError: error) }
                context.outcome.end()
            }
        }
        lock.withLock {
            if stopped { task.cancel() } else { preparation = task }
        }
    }
    override func stopLoading() {
        outcome?.end()
        lock.withLock {
            stopped = true
            preparation?.cancel()
            network?.cancel()
            session?.invalidateAndCancel()
            capture?.finish()
        }
    }
    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
                    completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
        guard !lock.withLock({ stopped }) else { completionHandler(.cancel); return }
        if let http = response as? HTTPURLResponse {
            status = http.statusCode
            outcome?.status = http.statusCode
            outcome?.refusedRedirect = ProviderRedirectPolicy.refusedTarget(http)
            capture?.response(http)
            #if DEBUG
            if tracesAgent { AgentRequestTrace.shared.setHTTPResponse(status: http.statusCode, body: nil) }
            #endif
        }
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        completionHandler(.allow)
    }
    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        guard !lock.withLock({ stopped }) else { return }
        capture?.append(data)
        if status >= 400 { outcome?.append(data) }
        #if DEBUG
        if status >= 400, tracesAgent, let body = String(data: data, encoding: .utf8) {
            AgentRequestTrace.shared.setHTTPResponse(status: status, body: String(body.prefix(64 * 1024)))
            AgentRequestTrace.shared.finish(error: "HTTP \(status): " + body.prefix(1024))
        }
        #endif
        // Preserve compatibility with relays that append OpenAI's terminator.
        // Like the characterized transport, this filter is local to a chunk.
        if let text = String(data: data, encoding: .utf8), text.contains("data: [DONE]") {
            let remaining = text.replacingOccurrences(of: "data: [DONE]", with: "")
            if !remaining.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                client?.urlProtocol(self, didLoad: Data(remaining.utf8))
            }
        } else { client?.urlProtocol(self, didLoad: data) }
    }
    /// The shared provider rule: no credential header leaves for another host.
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        ProviderRedirectPolicy.shared.urlSession(session, task: task, willPerformHTTPRedirection: response,
                                                 newRequest: request, completionHandler: completionHandler)
    }
    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        outcome?.end()
        capture?.finish()
        session.finishTasksAndInvalidate()
        guard !lock.withLock({ stopped }) else { return }
        if let error { client?.urlProtocol(self, didFailWithError: error) }
        else { client?.urlProtocolDidFinishLoading(self) }
    }
    private static func fingerprint(_ request: NSMutableURLRequest) {
        for beta in ["claude-code-20250219", "oauth-2025-04-20", "interleaved-thinking-2025-05-14",
                     "prompt-caching-scope-2026-01-05", "effort-2025-11-24", "context-management-2025-06-27",
                     "extended-cache-ttl-2025-04-11"] { RequestBodyPatcher.appendBeta(beta, to: request) }
        let headers = ["User-Agent": "claude-cli/2.1.195 (external, cli)", "X-Stainless-Lang": "js",
            "X-Stainless-Package-Version": "0.106.0", "X-Stainless-OS": "Linux", "X-Stainless-Arch": "arm64",
            "X-Stainless-Runtime": "node", "X-Stainless-Runtime-Version": "v24.18.0", "X-Stainless-Retry-Count": "0",
            "X-Stainless-Timeout": "600", "X-App": "cli", "Anthropic-Dangerous-Direct-Browser-Access": "true"]
        for (name, value) in headers { request.setValue(value, forHTTPHeaderField: name) }
    }
}
