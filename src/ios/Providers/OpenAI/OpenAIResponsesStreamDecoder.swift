import Foundation

/// Responses API events have their own item identities and completion semantics.
/// Each decoder owns one response stream, including its reasoning replay state.
struct OpenAIResponsesStreamDecoder {
    enum Diagnostic {
        case reasoningItem(String)
        case emptyArguments(raw: String, name: String, id: String)
        case failed(code: String, message: String)
        case incomplete(String)
        case completed(status: String?, stopReason: String?, serviceTier: String?, hasTools: Bool,
                       reasoningItems: Int, reasoningTokens: Int)
        case refusal
    }
    private struct FunctionCall {
        let callID: String
        let name: String
        var arguments = ""
        func combinedID(_ itemID: String) -> String { callID + "|" + itemID }
    }
    private struct ReasoningText {
        var current: String?
        var order: [String] = []
        var values: [String: String] = [:]

        mutating func announced(_ id: String) {
            current = id
            guard !id.isEmpty else { return }
            if values[id] == nil { order.append(id) }
            values[id] = ""
        }
        mutating func append(_ text: String, itemID: String?) {
            guard let id = itemID ?? current else { return }
            if values[id] == nil { order.append(id) }
            values[id, default: ""] += text
        }
        mutating func finished(_ id: String) {
            if current == id { current = nil }
        }
        var aggregate: String {
            order.compactMap { values[$0] }.filter { !$0.isEmpty }.joined(separator: "\n\n")
        }
    }

    let thinkingEnabled: Bool
    let modelID: String
    let providerKind: String
    private(set) var isFinished = false
    private var textStarted = false
    private var hasTools = false
    private var calls: [String: FunctionCall] = [:]
    private var reasoning = ReasoningText()

    init(thinkingEnabled: Bool, modelID: String, providerKind: String) {
        self.thinkingEnabled = thinkingEnabled
        self.modelID = modelID
        self.providerKind = providerKind
    }

    mutating func consume(_ line: String, emit: (AgentStreamEvent) -> Void,
                          report: (Diagnostic) -> Void = { _ in }) throws {
        guard !isFinished, line.hasPrefix("data:") else { return }
        let afterColon = line.dropFirst(5)
        let payload = String(afterColon.first == " " ? afterColon.dropFirst() : afterColon)
        if payload == "[DONE]" { isFinished = true; return }
        guard let event = Self.object(payload) else { return }
        switch event["type"] as? String {
        case "response.reasoning_text.delta", "response.reasoning_summary_text.delta":
            if let text = event["delta"] as? String, !text.isEmpty {
                reasoning.append(text, itemID: event["item_id"] as? String)
                if thinkingEnabled { emit(.thinkingDelta(text)) }
            }
        case "response.output_text.delta":
            // A text event opens a block even when its delta is absent or empty.
            if !textStarted { emit(.contentBlockStart(.text)); textStarted = true }
            if let text = event["delta"] as? String { emit(.textDelta(text)) }
        case "response.function_call_arguments.delta":
            if let id = event["item_id"] as? String, let fragment = event["delta"] as? String,
               var call = calls[id] {
                call.arguments += fragment
                calls[id] = call
                emit(.toolInputDelta(name: call.name, accumulated: call.arguments, id: call.combinedID(id)))
            }
        case "response.output_item.added":
            if let item = event["item"] as? [String: Any] { added(item, emit: emit, report: report) }
        case "response.output_item.done":
            if let item = event["item"] as? [String: Any] { finished(item, emit: emit, report: report) }
        case "response.failed":
            let response = event["response"] as? [String: Any]
            let failure = response?["error"] as? [String: Any]
            let code = failure?["code"] as? String ?? "unknown"
            let message = failure?["message"] as? String ?? "response.failed with no error detail"
            report(.failed(code: code, message: message))
            let detail = "[\(code)] \(message)"
            if ["server_error", "rate_limit_exceeded"].contains(code) { throw LLMError.transientError(message: detail) }
            throw LLMError.providerError(message: detail)
        case "response.incomplete":
            let response = event["response"] as? [String: Any]
            let details = response?["incomplete_details"] as? [String: Any]
            let reason = details?["reason"] as? String ?? "unknown"
            report(.incomplete(reason))
            let advice = reason == "max_output_tokens"
                ? " — output hit max_output_tokens; raise the model's Max Output Tokens or shorten the request." : ""
            throw LLMError.providerError(message: "Response ended incomplete (reason: \(reason))" + advice)
        case "response.completed":
            completed(event["response"] as? [String: Any], emit: emit, report: report)
        default:
            break
        }
    }

    private mutating func added(_ item: [String: Any], emit: (AgentStreamEvent) -> Void, report: (Diagnostic) -> Void) {
        switch item["type"] as? String {
        case "reasoning":
            let id = item["id"] as? String ?? ""
            reasoning.announced(id)
            report(.reasoningItem(id))
        case "function_call":
            guard let id = item["id"] as? String, let callID = item["call_id"] as? String,
                  let name = item["name"] as? String else { return }
            let call = FunctionCall(callID: callID, name: name)
            calls[id] = call
            textStarted = false
            hasTools = true
            emit(.contentBlockStart(.toolUse(id: call.combinedID(id), name: name)))
        default: break
        }
    }
    private mutating func finished(_ item: [String: Any], emit: (AgentStreamEvent) -> Void, report: (Diagnostic) -> Void) {
        switch item["type"] as? String {
        case "reasoning":
            reasoning.finished(item["id"] as? String ?? "")
        case "function_call":
            guard let id = item["id"] as? String, let call = calls[id] else { return }
            let args = ToolArgumentsJSON.object(call.arguments) ?? [:], combinedID = call.combinedID(id)
            if args.isEmpty { report(.emptyArguments(raw: call.arguments, name: call.name, id: combinedID)) }
            emit(.toolCallComplete(id: combinedID, name: call.name, args: args, metadata: nil))
            calls.removeValue(forKey: id)
        default: break
        }
    }
    private func completed(_ response: [String: Any]?, emit: (AgentStreamEvent) -> Void, report: (Diagnostic) -> Void) {
        let status = response?["status"] as? String
        let stop = response?["stop_reason"] as? String
            ?? (response?["incomplete_details"] as? [String: Any])?["reason"] as? String
        let output = response?["output"] as? [[String: Any]] ?? []
        let items = output.filter { $0["type"] as? String == "reasoning" }
        let usage = response?["usage"] as? [String: Any]
        let tokens = (usage?["output_tokens_details"] as? [String: Any])?["reasoning_tokens"] as? Int ?? 0
        report(.completed(status: status, stopReason: stop, serviceTier: response?["service_tier"] as? String,
                          hasTools: hasTools, reasoningItems: items.count, reasoningTokens: tokens))
        let text = reasoning.aggregate
        if !text.isEmpty { emit(.reasoningContent(text)) }
        let replay: [ReasoningEcho.Item] = items.compactMap { item in
            guard let id = item["id"] as? String else { return nil }
            let encrypted = item["encrypted_content"] as? String
            let summary = (item["summary"] as? [[String: Any]] ?? []).compactMap { $0["text"] as? String }
            guard encrypted != nil || !summary.isEmpty else { return nil }
            return .openaiReasoning(id: id, encryptedContent: encrypted, summary: summary)
        }
        if !replay.isEmpty { emit(.reasoningEcho(ReasoningEcho(providerKind: providerKind, modelId: modelID, items: replay))) }
        if let usage { emit(.usage(Self.usage(usage))) }
        let reason: AgentStopReason
        if hasTools { reason = .toolUse }
        else if status == "incomplete", stop == "content_filter" { report(.refusal); reason = .refusal }
        else { reason = status == "incomplete" ? .maxTokens : .endTurn }
        emit(.done(stopReason: reason))
        // More events, including usage/completion repeats, may precede [DONE].
    }
    private static func object(_ text: String) -> [String: Any]? {
        (try? JSONSerialization.jsonObject(with: Data(text.utf8))) as? [String: Any]
    }
    private static func usage(_ value: [String: Any]) -> LLMUsage {
        let total = value["input_tokens"] as? Int ?? 0
        let cached = (value["input_tokens_details"] as? [String: Any])?["cached_tokens"] as? Int
        var fresh = total
        if let cached {
            let difference = total.subtractingReportingOverflow(cached)
            if !difference.overflow && difference.partialValue >= 0 { fresh = difference.partialValue }
        }
        return LLMUsage(inputTokens: fresh, outputTokens: value["output_tokens"] as? Int ?? 0,
                        cacheCreationInputTokens: nil, cacheReadInputTokens: cached)
    }
}

/// The real provider's async adapter: EOF adds no synthetic events, failures go
/// through its error mapper, and consumer termination cancels the source read.
enum OpenAIResponsesStream {
    static func events(from lines: AsyncThrowingStream<String, Error>, thinkingEnabled: Bool,
                       modelID: String, providerKind: String,
                       report: @escaping (OpenAIResponsesStreamDecoder.Diagnostic) -> Void,
                       mapError: @escaping (Error) -> Error) -> AsyncThrowingStream<AgentStreamEvent, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                var decoder = OpenAIResponsesStreamDecoder(thinkingEnabled: thinkingEnabled,
                                                           modelID: modelID, providerKind: providerKind)
                do {
                    for try await line in lines {
                        try decoder.consume(line, emit: { continuation.yield($0) }, report: report)
                        if decoder.isFinished { break }
                    }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: mapError(error))
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }
}
