import Foundation

/// Projects each turn once, then applies Chat Completions' precedence rules:
/// tool results replace the turn; tool calls keep text but suppress images.
/// Transport ID deduplication and reply adjacency remain a separate final pass.
struct OpenAIChatHistoryEncoder {
    let supportsImages: Bool
    let includeReasoning: Bool
    let injectReasoningPlaceholder: Bool
    let forbidReasoningField: Bool
    let encryptedReasoningMarker: String
    let maximumIDLength: Int

    private struct Call {
        let id: String
        let name: String
        let input: [String: Any]
    }
    private struct Reply {
        let id: String
        let text: String
        let image: Data?
        let mime: String?
    }
    private enum Content {
        case text(String)
        case image(Data, mime: String, path: String?)
    }
    private struct Projection {
        var replies: [Reply] = []
        var calls: [Call] = []
        var text: [String] = []
        var content: [Content] = []
        var hasEcho = false

        init(_ parts: [AgentContentPart]) {
            for part in parts {
                switch part {
                case .text(let value):
                    text.append(value)
                    content.append(.text(value))
                    hasEcho = hasEcho || !value.isEmpty
                case .toolUse(let id, let name, let input):
                    calls.append(Call(id: id, name: name, input: input))
                    hasEcho = true
                case .toolResult(let id, _, let text, _, let image, let mime, _, _):
                    replies.append(Reply(id: id, text: text, image: image, mime: mime))
                case .imageData(let data, let mime, let path):
                    content.append(.image(data, mime: mime, path: path))
                    hasEcho = true
                }
            }
        }
    }

    func encode(_ messages: [AgentMessage], imagePlaceholder: (String?) -> String) -> [[String: Any]] {
        messages.flatMap { message -> [[String: Any]] in
            let parts = Projection(message.parts)
            if !parts.replies.isEmpty { return parts.replies.flatMap(replyItems) }
            guard message.role != .assistant || parts.hasEcho else { return [] }

            var item: [String: Any] = ["role": message.role.rawValue]
            if let reasoning = reasoningText(message) { item["reasoning_content"] = reasoning }
            if !parts.calls.isEmpty {
                item["tool_calls"] = parts.calls.map(callFields)
                if !parts.text.isEmpty { item["content"] = parts.text.joined() }
            } else {
                let content: [[String: Any]] = parts.content.map { part in
                    switch part {
                    case .text(let text): return ["type": "text", "text": text]
                    case .image(let data, let mime, let path):
                        if supportsImages { return imageFields(data, mime: mime) }
                        return ["type": "text", "text": imagePlaceholder(path)]
                    }
                }
                if content.count == 1, let text = content[0]["text"] as? String {
                    item["content"] = text
                } else if !content.isEmpty {
                    item["content"] = content
                }
            }
            return [item]
        }
    }

    private func reasoningText(_ message: AgentMessage) -> String? {
        guard message.role == .assistant, !forbidReasoningField else { return nil }
        if let captured = message.reasoningContent {
            return captured.hasPrefix(encryptedReasoningMarker) ? "" : captured
        }
        return includeReasoning && injectReasoningPlaceholder ? "" : nil
    }

    private func replyItems(_ reply: Reply) -> [[String: Any]] {
        let output: [String: Any] = ["role": "tool", "tool_call_id": capped(reply.id), "content": reply.text]
        guard supportsImages, let image = reply.image else { return [output] }
        return [output, ["role": "user", "content": [imageFields(image, mime: reply.mime ?? "image/jpeg")]]]
    }

    private func callFields(_ call: Call) -> [String: Any] {
        // Foundation can raise Objective-C exceptions for non-JSON values;
        // validate first so the existing empty-object fallback remains safe.
        let arguments: String
        if JSONSerialization.isValidJSONObject(call.input),
           let data = try? JSONSerialization.data(withJSONObject: call.input),
           let text = String(data: data, encoding: .utf8) {
            arguments = text
        } else {
            arguments = "{}"
        }
        return ["id": capped(call.id), "type": "function", "function": ["name": call.name, "arguments": arguments]]
    }

    private func capped(_ id: String) -> String { String(id.prefix(maximumIDLength)) }

    private func imageFields(_ data: Data, mime: String) -> [String: Any] {
        ["type": "image_url", "image_url": ["url": "data:\(mime);base64,\(data.base64EncodedString())"]]
    }
}
