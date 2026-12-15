import Foundation

/// Anthropic's error classification and display policy, independent of the SDK and body storage.
enum AnthropicErrorPolicy {
    private enum Classification {
        case authentication, rateLimited, transient, provider

        init(description: String) {
            // These are deliberately substring checks, including "rate" inside unrelated words.
            if description.contains("authentication") || description.contains("401") {
                self = .authentication
            } else if description.contains("429") || description.lowercased().contains("rate") {
                self = .rateLimited
            } else if ["500", "502", "503", "504", "529"].contains(where: description.contains) {
                self = .transient
            } else {
                self = .provider
            }
        }
    }

    private static let responsePattern = try! NSRegularExpression(
        pattern: #"responseUnsuccessful\(description:\s*"(.+?)"\)"#,
        options: [.dotMatchesLineSeparators]
    )
    private static let statusPattern = try! NSRegularExpression(pattern: #"^status code (\d+)"#)

    static func map(_ error: Error, takeBody: () -> String?) -> LLMError {
        // Cancellation and transport failures have no response body to read.
        if error is CancellationError { return .cancelled }
        if let refused = error as? ProviderRedirectRefused { return .providerError(message: refused.errorDescription ?? "") }
        let nsError = error as NSError
        if nsError.domain == NSURLErrorDomain {
            return nsError.code == NSURLErrorCancelled ? .cancelled : .networkError(underlying: error)
        }

        // The body of the failed response this error belongs to; read once.
        let body = takeBody()
        let description = String(describing: error)
        let classification = Classification(description: description)
        let message = message(fromBody: body) ?? message(fromSDKDescription: description)
        // A context rejection quotes token counts ("prompt is too long: 214290
        // tokens > 200000 maximum"), and the substring checks above read a
        // count holding 429 or 503 as a rate limit or an outage. It is neither:
        // the chat answers it with a compaction (`LLMError.isContextTooLarge`).
        let rejection = LLMError.providerError(message: message)
        if rejection.isContextTooLarge { return rejection }
        if case .rateLimited = classification { return .rateLimited }

        switch classification {
        case .authentication: return .invalidAPIKey(detail: message)
        case .transient: return .transientError(message: message)
        case .provider: return .providerError(message: message)
        case .rateLimited: return .rateLimited
        }
    }

    /// Only Anthropic's documented error shape (`{"error":{"type","message"}}`)
    /// is shown, its message capped and masked; any other body is not shown.
    static func message(fromBody body: String?) -> String? {
        guard let body, let object = ProviderErrorText.firstJSONValue(in: body) as? [String: Any],
              let error = object["error"] as? [String: Any], let message = error["message"] as? String else {
            return nil
        }
        let type = String((error["type"] as? String ?? "error").prefix(64))
        return "[\(type)] \(ProviderErrorText.masked(message))"
    }

    static func message(fromSDKDescription description: String) -> String {
        let whole = NSRange(description.startIndex..., in: description)
        guard let found = responsePattern.firstMatch(in: description, range: whole),
              let captured = Range(found.range(at: 1), in: description) else {
            return ProviderErrorText.masked(description)
        }
        let inner = String(description[captured])
        guard let match = statusPattern.firstMatch(in: inner, range: NSRange(inner.startIndex..., in: inner)),
              let codeRange = Range(match.range(at: 1), in: inner),
              let prefixRange = Range(match.range, in: inner) else {
            return ProviderErrorText.masked(inner)
        }
        let code = String(inner[codeRange])
        // Regex offsets count UTF-16, not Characters. Use the actual String boundary so
        // astral Unicode digits do not discard message characters (or index past the end).
        let message = String(inner[prefixRange.upperBound...]).trimmingCharacters(in: .whitespaces)
        return message.isEmpty ? "HTTP \(code)" : "[\(code)] \(ProviderErrorText.masked(message))"
    }
}
