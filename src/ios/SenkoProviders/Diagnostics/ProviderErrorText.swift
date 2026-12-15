import Foundation

/// What a failed provider response may show: its status and, when the body is
/// the provider's documented error shape, that shape's message, capped and
/// masked (`SecretRedaction.errorText`). Never the body itself: a proxy's page
/// or an echo can hold the user's prompt, a key or an internal address.
enum ProviderErrorText {
    /// A shown message is at most this long.
    static let messageLimit = 300
    /// At most this much of a failed body is read.
    static let readLimit = 64 * 1024

    enum Shape {
        /// Google (Gemini, Cloud Code): `{"error":{"code","message","status"}}`,
        /// also as the one element of an array, as a stream sends it.
        case google
        /// OpenAI and compatible servers: `{"error":{"message","type","code"}}`;
        /// also `{"error":"<message>"}` (Ollama and others), a top-level
        /// `"message"` (older vLLM: `{"object":"error","message"}`) and a
        /// top-level `"detail"` string (proxy frameworks).
        case openAI
        /// Anthropic: `{"type":"error","error":{"type","message"}}`.
        case anthropic
        /// An OAuth token endpoint (RFC 6749 §5.2): `{"error","error_description"}`,
        /// shown as `error: description`.
        case oauth
    }

    /// The first complete JSON object or array in the first `readLimit`
    /// characters of `body`: text before it (a proxy's prefix, brackets that
    /// are not JSON) and after it (a second record, a cut tail) is skipped.
    /// Every opening bracket in the window is tried in turn; the work is
    /// bounded by a fixed multiple of the window.
    static func firstJSONValue(in body: String) -> Any? {
        let units = Array(body.utf16.prefix(readLimit))
        var budget = 8 * readLimit
        var start = 0
        while start < units.count, budget > 0 {
            guard let open = units[start...].firstIndex(where: { $0 == 0x7B || $0 == 0x5B }) else { return nil }
            var depth = 0
            var inString = false
            var index = open
            var end: Int?
            while index < units.count, budget > 0 {
                budget -= 1
                let unit = units[index]
                if inString {
                    if unit == 0x5C { index += 2; continue }
                    if unit == 0x22 { inString = false }
                } else if unit == 0x22 {
                    inString = true
                } else if unit == 0x7B || unit == 0x5B {
                    depth += 1
                } else if unit == 0x7D || unit == 0x5D {
                    depth -= 1
                    if depth == 0 { end = index + 1; break }
                }
                index += 1
            }
            guard let end else { start = open + 1; continue }
            let data = Data(String(decoding: units[open..<end], as: UTF16.self).utf8)
            if let value = try? JSONSerialization.jsonObject(with: data) { return value }
            start = open + 1
        }
        return nil
    }

    /// A provider's message as it may be shown: masked, at most `messageLimit` characters.
    static func masked(_ message: String) -> String {
        SecretRedaction.errorText(message, cap: messageLimit)
    }

    /// The documented message of `body`, trimmed, masked and capped; nil when
    /// the body is not that shape or the message is empty.
    static func message(fromBody body: String, shape: Shape) -> String? {
        guard let parsed = firstJSONValue(in: body) else { return nil }
        let raw: String?
        let object = parsed as? [String: Any]
        switch shape {
        case .google:
            let first = object ?? ((parsed as? [Any])?.first as? [String: Any])
            raw = (first?["error"] as? [String: Any])?["message"] as? String
        case .openAI:
            raw = (object?["error"] as? [String: Any])?["message"] as? String ?? object?["error"] as? String
                ?? object?["message"] as? String ?? object?["detail"] as? String
        case .anthropic:
            raw = (object?["error"] as? [String: Any])?["message"] as? String
        case .oauth:
            guard let code = object?["error"] as? String else { return nil }
            let description = (object?["error_description"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            raw = description.isEmpty ? code : code + ": " + description
        }
        guard let trimmed = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else { return nil }
        return masked(trimmed)
    }

    /// `: <message>` when the body has one, else nothing (the status stands alone).
    static func detail(fromBody body: String, shape: Shape) -> String {
        message(fromBody: body, shape: shape).map { ": " + $0 } ?? ""
    }
}
