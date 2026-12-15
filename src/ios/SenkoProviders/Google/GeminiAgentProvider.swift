import Foundation

final class GeminiAgentProvider: AgentProvider, ToolCallMetadataRecording {
    let provider: GeminiProvider
    var name: String { provider.name }
    var model: LLMModel { provider.model }
    let defaultMaxTokens = 16384
    private var metadata: [String: ToolCallMetadata] = [:]

    init(provider: GeminiProvider) { self.provider = provider }
    func recordToolCallMetadata(id: String, metadata: ToolCallMetadata?) {
        if let metadata { self.metadata[id] = metadata }
    }
    func restoreToolCallMetadata(_ restored: [String: ToolCallMetadata]) {
        metadata.merge(restored) { _, new in new }
    }

    func streamAgentMessageClamped(messages: [AgentMessage], systemPrompt: String?, tools: [AgentToolDefinition],
                                   maxTokens: Int, thinkingLevel: ThinkingLevel) async throws -> AsyncThrowingStream<AgentStreamEvent, Error> {
        let stream: AsyncThrowingStream<GeminiStreamEvent, Error>
        do {
            stream = try await provider.streamWithTools(contents: contents(messages), systemPrompt: systemPrompt,
                maxTokens: maxTokens, tools: AgentToolJSONEncoder.encode(tools, format: .gemini), thinkingLevel: thinkingLevel)
        } catch { throw provider.mapError(error) }
        return AsyncThrowingStream { continuation in
            let task = Task {
                var inText = false
                var hasCall = false
                do {
                    for try await event in stream {
                        switch event {
                        case .textDelta(let text):
                            if !inText { continuation.yield(.contentBlockStart(.text)); inText = true }
                            continuation.yield(.textDelta(text))
                        case .thinkingDelta(let text): continuation.yield(.thinkingDelta(text))
                        case .functionCall(let name, let args, let signature):
                            hasCall = true; inText = false
                            let id = UUID().uuidString
                            continuation.yield(.contentBlockStart(.toolUse(id: id, name: name)))
                            continuation.yield(.toolCallComplete(id: id, name: name, args: args,
                                metadata: signature.map { ToolCallMetadata(thoughtSignature: $0) }))
                        case .usage(let usage): continuation.yield(.usage(usage))
                        case .finishReason(let reason):
                            continuation.yield(.done(stopReason: hasCall ? .toolUse : (reason == "max_tokens" ? .maxTokens : .endTurn)))
                        case .done: continuation.yield(.done(stopReason: hasCall ? .toolUse : .endTurn))
                        }
                    }
                    continuation.finish()
                } catch { continuation.finish(throwing: self.provider.mapError(error)) }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    func contents(_ messages: [AgentMessage]) -> [[String: Any]] {
        var names: [String: String] = [:]
        var unsigned: Set<String> = []
        for message in messages {
            for part in message.parts {
                if case .toolUse(let id, let name, _) = part {
                    names[id] = name
                    if model.id.lowercased().contains("gemini-3"), metadata[id]?.thoughtSignature == nil { unsigned.insert(id) }
                }
            }
        }
        let encoded: [[String: Any]] = messages.map { message in
            var parts: [[String: Any]] = []
            for part in message.parts {
                switch part {
                case .text(let text):
                    if !text.isEmpty { parts.append(GeminiWireFormat.textPart(text)) }
                case .imageData(let data, let mime, _): parts.append(image(data, mime: mime))
                case .toolUse(let id, let name, let input):
                    if unsigned.contains(id) {
                        let data = try? JSONSerialization.data(withJSONObject: input, options: [.sortedKeys])
                        let json = data.flatMap { String(data: $0, encoding: .utf8) } ?? "{}"
                        parts.append(GeminiWireFormat.textPart("[Called \(name) with: \(json)]"))
                    } else {
                        parts.append(GeminiConversation.functionCallPart(name: name, args: input, thoughtSignature: metadata[id]?.thoughtSignature))
                    }
                case .toolResult(let id, let name, let content, _, let data, let mime, _, _):
                    let toolName = name.isEmpty ? (names[id] ?? "unknown") : name
                    if unsigned.contains(id) {
                        let summary = content.count > 500 ? String(content.prefix(500)) + "..." : content
                        parts.append(GeminiWireFormat.textPart("[Result of \(toolName): \(summary)]"))
                    } else {
                        parts.append(GeminiConversation.functionResponsePart(name: toolName, response: GeminiWireFormat.functionResponseResult(content)))
                    }
                    if let data { parts.append(image(data, mime: mime ?? "image/jpeg")) }
                }
            }
            if parts.isEmpty { parts.append(GeminiWireFormat.textPart("(empty)")) }
            return ["role": message.role == .user ? "user" : "model", "parts": parts]
        }
        // The editor note after a tool-result turn joins that turn, so the
        // function responses and the note go out as one user content.
        var out: [[String: Any]] = []
        for (message, content) in zip(messages, encoded) {
            if EditorContextNote.isNoteOnly(message), let last = out.last, last["role"] as? String == "user",
               let previous = last["parts"] as? [[String: Any]], let note = content["parts"] as? [[String: Any]] {
                out[out.count - 1]["parts"] = previous + note
            } else {
                out.append(content)
            }
        }
        return out
    }

    private func image(_ data: Data, mime: String) -> [String: Any] {
        ["inlineData": ["mimeType": mime, "data": data.base64EncodedString()]]
    }
}
