import Foundation

/// Request-scoped conversion from agent history to Responses input items.
/// Projection keeps provider/model isolation and part order separate from the
/// wire schema, so adding an item cannot accidentally change another item's shape.
struct OpenAIResponsesHistoryEncoder {
    let modelID: String
    let providerKind: String
    let supportsImages: Bool

    private struct CallIdentity {
        let call: String
        let capturedItem: String?

        init(_ combined: String) {
            let components = combined.split(separator: "|", maxSplits: 1, omittingEmptySubsequences: false)
            call = String((components.first ?? "").prefix(64))
            capturedItem = components.count == 2 ? String(components[1].prefix(64)) : nil
        }

        var reusableItem: String? {
            capturedItem.flatMap { $0.hasPrefix("fc_") ? $0 : nil }
        }
        var replayItem: String { reusableItem ?? "fc_syn_" + call.suffix(24) }
    }

    private enum Item {
        case text(role: String, String)
        case image(role: String, Data, mime: String)
        case reasoning(id: String, encrypted: String?, summary: [String])
        case call(CallIdentity, name: String, arguments: [String: Any])
        case output(callID: String, String)

        func wire(reportInvalidItemID: (String) -> Void) -> [String: Any] {
            switch self {
            case .text(let role, let text):
                return ["role": role, "content": text]
            case .image(let role, let data, let mime):
                return ["role": role, "content": [[
                    "type": "input_image", "image_url": "data:\(mime);base64,\(data.base64EncodedString())",
                ]]]
            case .reasoning(let id, let encrypted, let summary):
                var fields: [String: Any] = [
                    "type": "reasoning", "id": id,
                    "summary": summary.map { ["type": "summary_text", "text": $0] },
                ]
                if let encrypted, !encrypted.isEmpty { fields["encrypted_content"] = encrypted }
                return fields
            case .call(let identity, let name, let arguments):
                // Invalid Foundation values can raise an Objective-C exception,
                // which try? cannot catch. Keep the existing {} fallback safe.
                let json: String
                if JSONSerialization.isValidJSONObject(arguments),
                   let data = try? JSONSerialization.data(withJSONObject: arguments),
                   let text = String(data: data, encoding: .utf8) {
                    json = text
                } else {
                    json = "{}"
                }
                if identity.reusableItem == nil, let invalid = identity.capturedItem {
                    reportInvalidItemID(invalid)
                }
                return [
                    "type": "function_call", "id": identity.replayItem,
                    "call_id": identity.call, "name": name, "arguments": json,
                ]
            case .output(let callID, let text):
                return ["type": "function_call_output", "call_id": callID, "output": text]
            }
        }
    }

    func encode(_ messages: [AgentMessage],
                reportInvalidItemID: (String) -> Void = { _ in }) -> [[String: Any]] {
        messages.flatMap { message in
            projectedItems(message).map { $0.wire(reportInvalidItemID: reportInvalidItemID) }
        }
    }

    private func projectedItems(_ message: AgentMessage) -> [Item] {
        var items: [Item] = []
        if message.role == .assistant, let echo = message.reasoningEcho,
           echo.providerKind == providerKind, echo.modelId == modelID {
            items += echo.items.map { item in
                switch item {
                case .openaiReasoning(let id, let encrypted, let summary):
                    return .reasoning(id: id, encrypted: encrypted, summary: summary)
                }
            }
        }
        let role = message.role.rawValue
        for part in message.parts {
            switch part {
            case .text(let text):
                items.append(.text(role: role, text))
            case .toolUse(let id, let name, let arguments):
                items.append(.call(CallIdentity(id), name: name, arguments: arguments))
            case .toolResult(let id, _, let text, _, let image, let mime, _, _):
                items.append(.output(callID: CallIdentity(id).call, text))
                if supportsImages, let image {
                    items.append(.image(role: "user", image, mime: mime ?? "image/jpeg"))
                }
            case .imageData(let data, let mime, _):
                if supportsImages { items.append(.image(role: role, data, mime: mime)) }
            }
        }
        return items
    }
}
