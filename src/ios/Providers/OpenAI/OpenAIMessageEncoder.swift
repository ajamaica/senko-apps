import Foundation

/// The plain-message APIs share attachment ordering and audio fields, but use
/// different text/image envelopes. Keep those differences at the wire boundary.
enum OpenAIMessageEncoder {
    enum Format {
        case chatCompletions
        case responses

        fileprivate func image(_ attachment: LLMMessage.ImageAttachment) -> [String: Any] {
            let url = "data:\(attachment.mimeType);base64,\(attachment.data.base64EncodedString())"
            switch self {
            case .chatCompletions:
                return ["type": "image_url", "image_url": ["url": url]]
            case .responses:
                return ["type": "input_image", "image_url": url]
            }
        }

        fileprivate var textType: String {
            switch self {
            case .chatCompletions: return "text"
            case .responses: return "input_text"
            }
        }
    }

    static func encode(_ message: LLMMessage, format: Format) -> [String: Any] {
        var result: [String: Any] = ["role": message.role.rawValue, "content": message.content]
        if message.images.isEmpty && message.audios.isEmpty { return result }

        var parts = message.images.map(format.image)
        parts.reserveCapacity(message.images.count + message.audios.count + 1)
        parts += message.audios.map {
            // Audio is already encoded by the caller; preserve its string verbatim.
            ["type": "input_audio", "input_audio": ["data": $0.base64Data, "format": $0.format]]
        }
        if !message.content.isEmpty {
            parts.append(["type": format.textType, "text": message.content])
        }
        result["content"] = parts
        return result
    }
}
