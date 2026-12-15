import Foundation
import SwiftAnthropic

/// Decodes one response without synthesizing a completion at EOF. A partial
/// tool remains incomplete, so callers cannot execute truncated model output.
enum AnthropicAgentStream {
    static func events(_ source: AsyncThrowingStream<MessageStreamResponse, Error>, thinking: Bool,
                       provider: AnthropicProvider) -> AsyncThrowingStream<AgentStreamEvent, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                var reasoning = ""
                var inThinking = false
                var tool: (id: String, name: String)?
                var input = ""
                var lastInput: ContinuousClock.Instant?
                let clock = ContinuousClock()
                do {
                    for try await event in source {
                        try Task.checkCancellation()
                        provider.logStreamEvent(event)
                        switch event.type {
                        case "message_start":
                            if let usage = event.message?.usage { continuation.yield(.usage(AnthropicProvider.usage(usage))) }
                        case "content_block_start":
                            switch event.contentBlock?.type {
                            case "thinking": inThinking = true
                            case "text": inThinking = false; continuation.yield(.contentBlockStart(.text))
                            case "tool_use":
                                inThinking = false
                                let id = event.contentBlock?.id ?? UUID().uuidString
                                let name = event.contentBlock?.name ?? "unknown"
                                tool = (id, name); input = ""; lastInput = nil
                                continuation.yield(.contentBlockStart(.toolUse(id: id, name: name)))
                            default: break
                            }
                        case "content_block_delta":
                            if inThinking {
                                if let text = event.delta?.thinking ?? event.delta?.text, !text.isEmpty {
                                    reasoning += text
                                    if thinking { continuation.yield(.thinkingDelta(text)) }
                                }
                            } else if let text = event.delta?.text { continuation.yield(.textDelta(text)) }
                            else if event.delta?.type == "input_json_delta", let partial = event.delta?.partialJson {
                                input += partial
                                if let tool, lastInput == nil || lastInput!.duration(to: clock.now) >= .milliseconds(80) {
                                    lastInput = clock.now
                                    continuation.yield(.toolInputDelta(name: tool.name, accumulated: input, id: tool.id))
                                }
                            }
                        case "content_block_stop":
                            if let complete = tool {
                                let fields = ToolArgumentsJSON.object(input)
                                if fields == nil {
                                    AppLogger(category: "AnthropicAgent").warning("Tool arguments were not a JSON object")
                                    // Previews are throttled, so the newest one can miss the tail.
                                    // Send the full raw input so the repair pass sees all of it.
                                    if !input.isEmpty { continuation.yield(.toolInputDelta(name: complete.name, accumulated: input, id: complete.id)) }
                                }
                                continuation.yield(.toolCallComplete(id: complete.id, name: complete.name, args: fields ?? [:], metadata: nil))
                                tool = nil
                            }
                        case "message_delta":
                            if let usage = event.usage { continuation.yield(.usage(AnthropicProvider.usage(usage))) }
                            if let reason = event.delta?.stopReason {
                                if !reasoning.isEmpty { continuation.yield(.reasoningContent(reasoning)) }
                                let stop: AgentStopReason
                                switch reason {
                                case "tool_use": stop = .toolUse
                                case "max_tokens": stop = .maxTokens
                                case "refusal": stop = .refusal
                                default: stop = .endTurn
                                }
                                continuation.yield(.done(stopReason: stop))
                            }
                        default: break
                        }
                    }
                    continuation.finish()
                } catch { continuation.finish(throwing: provider.mapError(error)) }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }
}
