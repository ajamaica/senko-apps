import Foundation

/// One Chat Completions stream's state. Transport and error mapping stay with
/// the caller; decoding emits the app's real events in wire-processing order.
struct OpenAIChatStreamDecoder {
    enum Diagnostic {
        case providerError(String)
        case finish(reason: String, hasTools: Bool, textStarted: Bool, reasoningCount: Int)
        case emptyArguments(raw: String, name: String, id: String)
        case refusal
        case emptyStream(lines: Int, dataLines: Int, preview: String)
    }
    private struct Tool {
        let id: String
        let name: String
        var arguments = ""
    }
    let thinkingEnabled: Bool
    let interleavedField: String?
    private(set) var isFinished = false
    private var textStarted = false
    private var hasTools = false
    private var tools: [Int: Tool] = [:]
    private var reasoning = ""
    private var sawReasoningField = false
    private var prefix = ThinkPrefixDecoder()
    private var yieldedContent = false
    private var lineCount = 0
    private var dataCount = 0
    private var previews: [String] = []

    init(thinkingEnabled: Bool, interleavedField: String?) {
        self.thinkingEnabled = thinkingEnabled
        self.interleavedField = interleavedField
    }

    mutating func consume(_ line: String, emit: (AgentStreamEvent) -> Void,
                          report: (Diagnostic) -> Void = { _ in }) throws {
        guard !isFinished else { return }
        lineCount += 1
        if previews.count < 8 { previews.append(line.count > 240 ? String(line.prefix(240)) + "…" : line) }
        guard line.hasPrefix("data:") else { return }
        let afterColon = line.dropFirst(5)
        let payload = String(afterColon.first == " " ? afterColon.dropFirst() : afterColon)
        dataCount += 1
        if payload == "[DONE]" {
            let tail = prefix.finishTurn()
            publish(tail, emit: emit)
            publishReasoning(emit)
            emit(.done(stopReason: hasTools ? .toolUse : .endTurn))
            isFinished = true
            return
        }
        guard let event = Self.object(payload) else { return }
        if let error = event["error"] as? [String: Any] {
            let message = error["message"] as? String ?? "Unknown streaming error"
            report(.providerError(message))
            throw LLMError.providerError(message: "[\(error["code"] as? Int ?? -1)] \(message)")
        }
        if let usage = event["usage"] as? [String: Any] { emit(.usage(Self.usage(usage))) }
        guard let choice = (event["choices"] as? [[String: Any]])?.first else { return }
        let delta = choice["delta"] as? [String: Any] ?? [:]

        var fields = ["reasoning_content", "reasoning"]
        if thinkingEnabled, let field = interleavedField, field != "reasoning_content" {
            fields.append(field) // Includes the existing duplicate when field == "reasoning".
        }
        for field in fields {
            if let value = delta[field] as? String {
                sawReasoningField = true
                reasoning += value
                if thinkingEnabled, !value.isEmpty { emit(.thinkingDelta(value)) }
            }
        }
        if let text = delta["content"] as? String, !text.isEmpty {
            let parsed = prefix.consume(text)
            publish(parsed, emit: emit)
        }
        if let fragments = delta["tool_calls"] as? [[String: Any]] {
            let boundary = prefix.resolveAtToolBoundary()
            publish(boundary, emit: emit)
            for fragment in fragments { acceptTool(fragment, emit: emit) }
        }
        if let reason = choice["finish_reason"] as? String, !reason.isEmpty {
            complete(reason: reason, emit: emit, report: report)
        }
    }

    /// EOF does not synthesize finish events or flush incomplete content. The
    /// stream consumer owns detection of incomplete or empty provider responses.
    func reportEnd(_ report: (Diagnostic) -> Void) {
        if !yieldedContent && !sawReasoningField {
            report(.emptyStream(lines: lineCount, dataLines: dataCount, preview: previews.joined(separator: " | ")))
        }
    }

    private mutating func publish(_ part: (thinking: String, visible: String), emit: (AgentStreamEvent) -> Void) {
        if !part.thinking.isEmpty {
            reasoning += part.thinking
            if thinkingEnabled { emit(.thinkingDelta(part.thinking)) }
        }
        if !part.visible.isEmpty {
            if !textStarted { emit(.contentBlockStart(.text)); textStarted = true }
            emit(.textDelta(part.visible))
            yieldedContent = true
        }
    }
    private func publishReasoning(_ emit: (AgentStreamEvent) -> Void) {
        if sawReasoningField || !reasoning.isEmpty { emit(.reasoningContent(reasoning)) }
    }
    private mutating func acceptTool(_ fragment: [String: Any], emit: (AgentStreamEvent) -> Void) {
        guard let index = fragment["index"] as? Int else { return }
        let function = fragment["function"] as? [String: Any] ?? [:]
        if let id = fragment["id"] as? String, !id.isEmpty,
           let name = function["name"] as? String, !name.isEmpty {
            tools[index] = Tool(id: id, name: name)
            textStarted = false
            hasTools = true
            yieldedContent = true
            emit(.contentBlockStart(.toolUse(id: id, name: name)))
        }
        if let fragment = function["arguments"] as? String, var tool = tools[index] {
            tool.arguments += fragment
            tools[index] = tool
            emit(.toolInputDelta(name: tool.name, accumulated: tool.arguments, id: tool.id))
        }
    }
    private mutating func complete(reason: String, emit: (AgentStreamEvent) -> Void, report: (Diagnostic) -> Void) {
        let tail = prefix.finishTurn()
        publish(tail, emit: emit)
        report(.finish(reason: reason, hasTools: hasTools, textStarted: textStarted, reasoningCount: reasoning.count))
        for index in tools.keys.sorted() {
            let tool = tools[index]!
            let args = ToolArgumentsJSON.object(tool.arguments) ?? [:]
            if args.isEmpty { report(.emptyArguments(raw: tool.arguments, name: tool.name, id: tool.id)) }
            emit(.toolCallComplete(id: tool.id, name: tool.name, args: args, metadata: nil))
        }
        tools.removeAll(keepingCapacity: true)
        publishReasoning(emit)
        let stop: AgentStopReason
        switch reason {
        case "tool_calls": stop = .toolUse
        case "length": stop = .maxTokens
        case "content_filter": report(.refusal); stop = .refusal
        default: stop = hasTools ? .toolUse : .endTurn
        }
        emit(.done(stopReason: stop))
        // finish_reason can precede usage and [DONE]; it does not close the transport.
    }
    private static func object(_ json: String) -> [String: Any]? {
        (try? JSONSerialization.jsonObject(with: Data(json.utf8))) as? [String: Any]
    }
    private static func usage(_ fields: [String: Any]) -> LLMUsage {
        let details = fields["prompt_tokens_details"] as? [String: Any]
        let cached = details?["cached_tokens"] as? Int ?? fields["prompt_cache_hit_tokens"] as? Int
        let prompt = fields["prompt_tokens"] as? Int ?? 0
        var fresh = prompt
        if let cached {
            let subtraction = prompt.subtractingReportingOverflow(cached)
            if !subtraction.overflow && subtraction.partialValue >= 0 { fresh = subtraction.partialValue }
        }
        return LLMUsage(inputTokens: fresh, outputTokens: fields["completion_tokens"] as? Int ?? 0,
                        cacheCreationInputTokens: details?["cache_creation_input_tokens"] as? Int,
                        cacheReadInputTokens: cached)
    }
}

/// The adapter used by the provider and by transport tests. Consumer termination
/// cancels the decoding task, including its pending read from the source stream.
enum OpenAIChatStream {
    static func events(from lines: AsyncThrowingStream<String, Error>, thinkingEnabled: Bool,
                       interleavedField: String?, report: @escaping (OpenAIChatStreamDecoder.Diagnostic) -> Void,
                       mapError: @escaping (Error) -> Error) -> AsyncThrowingStream<AgentStreamEvent, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                var decoder = OpenAIChatStreamDecoder(thinkingEnabled: thinkingEnabled, interleavedField: interleavedField)
                do {
                    for try await line in lines {
                        try decoder.consume(line, emit: { continuation.yield($0) }, report: report)
                        if decoder.isFinished { break }
                    }
                    decoder.reportEnd(report)
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: mapError(error))
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }
}
