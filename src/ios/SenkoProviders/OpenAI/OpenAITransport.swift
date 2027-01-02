import Foundation

extension OpenAIProvider {
    static let mediaSession: URLSession = {
        let configuration = URLSessionConfiguration.default
        configuration.timeoutIntervalForRequest = 600
        let session = URLSession(configuration: configuration, delegate: ProviderRedirectPolicy.shared, delegateQueue: nil)
        LLMSessionRegistry.shared.register(session)
        return session
    }()

    func sendMessage(messages: [LLMMessage], systemPrompt: String?, maxTokens: Int, temperature: Double?) async throws -> LLMResponse {
        if isCodexBackend || isManaged {
            let stream = try await streamMessage(messages: messages, systemPrompt: systemPrompt, maxTokens: maxTokens, temperature: temperature)
            var text = "", stop: String?, usage: LLMUsage?
            for try await chunk in stream {
                switch chunk {
                case .started: break
                case .text(let value): text += value
                case .usage(let value): usage = value
                case .finished(let value): stop = value
                }
            }
            return LLMResponse(text: text, stopReason: stop, usage: usage)
        }
        let token = try await credential()
        let chat = usesChatCompletionsAPI
        // Modeled requests honor custom paths except when Azure supplies its deployment route.
        let url = try endpoint(chat ? "chat/completions" : "responses", override: true)
        let body = try jsonData(plainBody(messages: messages, system: systemPrompt, maxTokens: maxTokens, stream: false))
        let request = request(url: url, token: token, body: body, timeout: 60)
        let record = OpenAIRequestRecord(request)
        defer { record.finish() }
        let data = try await perform(request, session: .shared, record: record)
        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw LLMError.providerError(message: AppLocalized("The provider returned an unreadable response."))
        }
        let result = chat ? OpenAIResultDecoder.chat(json) : OpenAIResultDecoder.responses(json)
        record.receipt(result.usage)
        return result
    }

    func streamMessage(messages: [LLMMessage], systemPrompt: String?, maxTokens: Int, temperature: Double?) async throws -> AsyncThrowingStream<LLMStreamChunk, Error> {
        let body = plainBody(messages: messages, system: systemPrompt, maxTokens: maxTokens, stream: true)
        let chat = usesChatCompletionsAPI
        let (lines, _) = try await openLines(body: body, responses: !chat, modeled: true)
        return AsyncThrowingStream { continuation in
            let task = Task {
                continuation.yield(.started)
                do {
                    for try await line in lines {
                        guard line.hasPrefix("data:") else { continue }
                        let payload = line.dropFirst(5).trimmingCharacters(in: .whitespaces)
                        if payload == "[DONE]" { continuation.yield(.finished(stopReason: nil)); break }
                        guard let json = try? JSONSerialization.jsonObject(with: Data(payload.utf8)) as? [String: Any] else { continue }
                        if chat {
                            let choices = json["choices"] as? [[String: Any]]
                            if let delta = choices?.first?["delta"] as? [String: Any], let text = delta["content"] as? String {
                                continuation.yield(.text(text))
                            }
                            if let usage = json["usage"] as? [String: Any] { continuation.yield(.usage(OpenAIResultDecoder.usage(usage, format: .chat))) }
                        } else {
                            if let text = parseResponsesAPITextDelta(json) { continuation.yield(.text(text)) }
                            if let usage = parseResponsesAPIUsage(json) { continuation.yield(.usage(usage)) }
                        }
                    }
                    continuation.finish()
                } catch { continuation.finish(throwing: mapError(error)) }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    func streamRaw(body: [String: Any], isResponsesAPI: Bool) async throws -> (AsyncThrowingStream<String, Error>, Int) {
        try await openLines(body: body, responses: isResponsesAPI, modeled: false)
    }

    private func openLines(body: [String: Any], responses: Bool, modeled: Bool) async throws -> (AsyncThrowingStream<String, Error>, Int) {
        var token = try await credential()
        let url = isCodexBackend ? URL(string: "https://chatgpt.com/backend-api/codex/responses")!
            : try endpoint(responses ? "responses" : "chat/completions", override: modeled)
        if isManaged {
            guard let base = SenkoManaged.baseURL,
                  url.absoluteString == URLBuilding.join(base.absoluteString, "v1", "chat/completions") else {
                throw SenkoAccountError.unavailable
            }
        }
        let fields = managedRequestBody(body)
        let data = try jsonData(fields)
        // Every round of a run goes through the same session, so the rounds after
        // the first reuse its connection instead of opening a new one each time.
        let session = isManaged ? SenkoManagedStreams.shared.streamSession() : OpenAIStreamSessions.shared.session()
        let lifetime = OpenAIStreamLifetime()
        do {
            var refreshed = false
            while true {
                let request = request(url: url, token: token, body: data, codex: isCodexBackend,
                    cacheKey: modeled ? nil : fields["prompt_cache_key"] as? String)
                let record = OpenAIRequestRecord(request)
                var streamOwnsRecord = false
                defer { if !streamOwnsRecord { record.finish() } }
                // A dropped connection is not retried here: the service may already
                // have started, and paid for, the reply.
                let (bytes, answer) = try await session.bytes(for: request)
                lifetime.attach(bytes.task)
                guard let response = answer as? HTTPURLResponse else {
                    throw LLMError.providerError(message: AppLocalized("The provider returned an unreadable response."))
                }
                record.response(response)
                if let refusal = ProviderRedirectPolicy.refusal(response) { record.finish(); throw refusal }
                if !(200..<300).contains(response.statusCode) {
                    var errorBody = ""
                    for try await line in bytes.lines {
                        errorBody += line + "\n"
                        if errorBody.utf8.count >= ProviderErrorText.readLimit { break }
                    }
                    record.append(errorBody); record.finish()
                    if isManaged && response.statusCode == 401 {
                        if !refreshed {
                            refreshed = true
                            token = try await SenkoSessionStore.shared.accessToken(forceRefresh: true)
                            continue
                        }
                        await SenkoSessionStore.shared.signOut()
                        throw SenkoAccountError.signInRequired
                    }
                    throw mapHTTPError(statusCode: response.statusCode, body: errorBody)
                }
                let stream = AsyncThrowingStream<String, Error> { continuation in
                    let task = Task {
                        defer { record.finish(); lifetime.finish() }
                        do {
                            for try await line in bytes.lines {
                                try Task.checkCancellation()
                                record.append(line + "\n")
                                continuation.yield(line)
                            }
                            continuation.finish()
                        } catch { continuation.finish(throwing: error) }
                    }
                    continuation.onTermination = { termination in
                        if case .cancelled = termination { lifetime.finish() }
                        task.cancel()
                    }
                }
                streamOwnsRecord = true
                return (stream, response.statusCode)
            }
        } catch {
            lifetime.finish()
            throw error
        }
    }

    func exchange(_ request: URLRequest, session: URLSession = OpenAIProvider.mediaSession, record suppliedRecord: OpenAIRequestRecord? = nil) async throws -> (Data, HTTPURLResponse) {
        let record = suppliedRecord ?? OpenAIRequestRecord(request)
        defer { if suppliedRecord == nil { record.finish() } }
        // Also for the shared session the plain send uses: no cross-host redirect.
        let (data, response) = try await session.data(for: request, delegate: ProviderRedirectPolicy.shared)
        if let refusal = ProviderRedirectPolicy.refusal(response) { throw refusal }
        guard let response = response as? HTTPURLResponse else {
            throw LLMError.providerError(message: AppLocalized("The provider returned an unreadable response."))
        }
        record.response(response); record.append(data)
        return (data, response)
    }

    func perform(_ request: URLRequest, session: URLSession = OpenAIProvider.mediaSession, record: OpenAIRequestRecord? = nil) async throws -> Data {
        let (data, response) = try await exchange(request, session: session, record: record)
        if !(200..<300).contains(response.statusCode) {
            let body = String(decoding: data, as: UTF8.self)
            throw mapHTTPError(statusCode: response.statusCode, body: body)
        }
        return data
    }

    func mapError(_ error: Error) -> LLMError {
        if let error = error as? LLMError { return error }
        let ns = error as NSError
        if error is CancellationError || (ns.domain == NSURLErrorDomain && ns.code == NSURLErrorCancelled) { return .cancelled }
        if ns.domain == NSURLErrorDomain { return .networkError(underlying: error) }
        return .providerError(message: error.localizedDescription)
    }

    func mapHTTPError(statusCode: Int, body: String) -> LLMError {
        let error = ((try? JSONSerialization.jsonObject(with: Data(body.utf8))) as? [String: Any])?["error"] as? [String: Any]
        if isManaged {
            SenkoAllowanceNotice.report(status: statusCode, body: Data(body.utf8))
            switch statusCode {
            case 402: return .providerError(message: AppLocalized("A Senko subscription is required to use this service."))
            case 401: return .providerError(message: AppLocalized("Reconnect your Senko account to continue."))
            case 403: return .providerError(message: AppLocalized("Your Senko account does not have access to this service."))
            case 429:
                switch error?["code"] as? String {
                case "quota_exceeded": return .providerError(message: AppLocalized("This request exceeds your remaining Senko allowance."))
                case "service_quota_exceeded": return .providerError(message: AppLocalized("Senko has reached its shared daily capacity. Try again later."))
                case "too_many_requests": return .providerError(message: AppLocalized("Wait for your other requests to finish, then try again."))
                default: return .providerError(message: AppLocalized("Senko is limiting requests right now. Try again shortly."))
                }
            default: break
            }
        }
        // The documented message, capped and masked, or the status alone.
        let message = ProviderErrorText.message(fromBody: body, shape: .openAI)
        let detail = message.map { ": " + $0 } ?? ""
        // Whether the request did not fit is read from the raw body (bounded),
        // whatever is shown: a server may say so outside the shown field.
        let raw = String(body.prefix(ProviderErrorText.readLimit)).lowercased()
        let saysTooLarge = LLMError.contextRejections.contains { raw.contains($0) }
        switch statusCode {
        case 401, 403: return .invalidAPIKey(detail: "HTTP \(statusCode)\(detail)")
        case 429: return .rateLimited
        case 500, 502, 503, 504, 529: return .transientError(message: "HTTP \(statusCode)\(detail)")
        default:
            let shown = message.map { "[\(statusCode)] \($0)" } ?? "HTTP \(statusCode)"
            let error = LLMError.providerError(message: shown)
            return saysTooLarge && !error.isContextTooLarge ? .contextTooLarge(shown) : error
        }
    }
}

/// Ends a stream's request exactly once, including for a consumer that cancels
/// while a read is suspended. The session is shared, so only the request stops.
private final class OpenAIStreamLifetime: @unchecked Sendable {
    private let lock = NSLock()
    private var task: URLSessionTask?
    private var finished = false
    func attach(_ task: URLSessionTask) {
        lock.lock()
        let late = finished
        if !late { self.task = task }
        lock.unlock()
        if late { task.cancel() }
    }
    func finish() {
        lock.lock()
        let task = finished ? nil : self.task
        finished = true; self.task = nil
        lock.unlock()
        // Cancelling a request that already completed does nothing.
        task?.cancel()
    }
}

/// The session streamed requests share. Kept for the life of the app so that a
/// run's later rounds, and the next message, reuse an open connection.
final class OpenAIStreamSessions: @unchecked Sendable {
    static let shared = OpenAIStreamSessions()
    private let lock = NSLock()
    private var current: URLSession?
    func session() -> URLSession {
        lock.lock()
        defer { lock.unlock() }
        if let current { return current }
        let configuration = URLSessionConfiguration.default
        configuration.timeoutIntervalForRequest = 600
        // A reply is read once, as it streams. Without this the system also wrote each one to its
        // cache on disk, where nothing ever reads it back.
        configuration.urlCache = nil
        let session = URLSession(configuration: configuration, delegate: ProviderRedirectPolicy.shared, delegateQueue: nil)
        LLMSessionRegistry.shared.register(session)
        current = session
        return session
    }
    /// The next request builds a new session. Requests in flight keep theirs.
    func reset() {
        lock.lock()
        current = nil
        lock.unlock()
    }
}

final class OpenAIRequestRecord {
    private let start = Date()
    private let logger = AppLogger(category: "OpenAI")
    private var status: Int?
    private var ended = false
    #if DEBUG
    private let entry: CapturedAPIRequest?
    private var usage: CapturedUsage?
    private var responseBytes = 0
    #endif
    init(_ request: URLRequest) {
        logger.info("Request \(request.httpMethod ?? "POST") \(request.url?.host ?? "")\(request.url?.path ?? "")")
        #if DEBUG
        let store = LastAPIRequestBody.shared
        if store.isPaused { entry = nil } else {
            let body = request.httpBody ?? Data()
            let limit = LastAPIRequestBody.requestBodyLimit
            var preview = String(decoding: body.prefix(limit - 64), as: UTF8.self)
            if body.count > limit - 64 { preview += "\n… [truncated: \(body.count) bytes in total]" }
            entry = store.set(preview, provider: "OpenAI")
        }
        if let entry {
            LastAPIRequestBody.shared.setRequestMeta(url: request.url, method: request.httpMethod, headers: request.allHTTPHeaderFields, on: entry)
        }
        #endif
    }
    func response(_ response: HTTPURLResponse) {
        status = response.statusCode
        #if DEBUG
        if let entry { LastAPIRequestBody.shared.setHTTPResponse(statusCode: response.statusCode, headers: response.allHeaderFields, on: entry) }
        #endif
    }
    func append(_ data: Data) {
        #if DEBUG
        guard entry != nil, !LastAPIRequestBody.shared.isPaused else { return }
        // Media bodies can be many megabytes. Bound bytes before decoding, and
        // never parse their JSON a second time merely to look for usage.
        let limit = LastAPIRequestBody.responseBodyLimit
        let preview = String(decoding: data.prefix(limit), as: UTF8.self)
        append(preview, captureUsage: false)
        #endif
    }
    func append(_ text: String, captureUsage: Bool = true) {
        #if DEBUG
        guard let entry, !LastAPIRequestBody.shared.isPaused else { return }
        let limit = LastAPIRequestBody.responseBodyLimit
        let room = limit - responseBytes
        if room > 0 {
            let preview = LastAPIRequestBody.prefix(text, maxBytes: room)
            responseBytes += preview.utf8.count
            LastAPIRequestBody.shared.appendResponseBody(preview, on: entry)
        }
        guard captureUsage, text.utf8.count <= limit, text.contains("\"usage\"") else { return }
        let payload = text.hasPrefix("data:") ? String(text.dropFirst(5)).trimmingCharacters(in: .whitespacesAndNewlines) : text
        if let json = try? JSONSerialization.jsonObject(with: Data(payload.utf8)) as? [String: Any] {
            let receipt = OpenAIResultDecoder.responseUsage(json) ?? (json["usage"] as? [String: Any]).map {
                OpenAIResultDecoder.usage($0, format: $0["input_tokens"] != nil ? .responses : .chat)
            }
            self.receipt(receipt)
        }
        #endif
    }
    func receipt(_ receipt: LLMUsage?) {
        #if DEBUG
        guard entry != nil, !LastAPIRequestBody.shared.isPaused, let receipt else { return }
        usage = CapturedUsage(inputTokens: receipt.inputTokens, outputTokens: receipt.outputTokens,
            cacheCreationTokens: receipt.cacheCreationInputTokens ?? 0, cacheReadTokens: receipt.cacheReadInputTokens ?? 0)
        #endif
    }
    func finish() {
        guard !ended else { return }
        ended = true
        let duration = Int(Date().timeIntervalSince(start) * 1000)
        logger.info("Request finished status=\(status.map(String.init) ?? "unavailable") durationMs=\(duration)")
        #if DEBUG
        if let entry { LastAPIRequestBody.shared.update(usage: usage, durationMs: duration, on: entry) }
        #endif
    }
}
