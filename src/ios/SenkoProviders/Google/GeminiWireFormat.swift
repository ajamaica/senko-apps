import Foundation

enum GeminiWireFormat {
    /// The header the Gemini API reads an API key from. The key never goes in
    /// the address (`?key=`): addresses end up in proxy logs, crash reports and
    /// request captures.
    static let apiKeyHeader = "x-goog-api-key"

    static func nonEmptyText(_ value: String?) -> String {
        guard let value, !value.isEmpty else { return " " }
        return value
    }
    static func textPart(_ value: String?) -> [String: Any] { ["text": nonEmptyText(value)] }
    static func functionResponseResult(_ value: String?) -> [String: Any] { ["result": nonEmptyText(value)] }
}

enum GeminiStreamEvent {
    case textDelta(String)
    case thinkingDelta(String)
    case functionCall(name: String, args: [String: Any], thoughtSignature: String?)
    case finishReason(String)
    case usage(LLMUsage)
    case done
}

enum GeminiConversation {
    static func functionCallPart(name: String, args: [String: Any], thoughtSignature: String? = nil) -> [String: Any] {
        var part: [String: Any] = ["functionCall": ["name": name, "args": args]]
        if let thoughtSignature { part["thoughtSignature"] = thoughtSignature }
        return part
    }
    static func functionResponsePart(name: String, response: [String: Any]) -> [String: Any] {
        ["functionResponse": ["name": name, "response": response]]
    }

}
