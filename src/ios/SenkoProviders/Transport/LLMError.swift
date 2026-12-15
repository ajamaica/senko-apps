import Foundation

enum LLMError: Error, LocalizedError {
    case invalidAPIKey(detail: String = "")
    case networkError(underlying: Error)
    case providerError(message: String)
    case transientError(message: String)
    case decodingError(underlying: Error)
    case rateLimited
    case cancelled
    case unknown(underlying: Error?)

    var errorDescription: String? {
        switch self {
        case .invalidAPIKey(let detail): detail.isEmpty ? "Invalid API key" : "Invalid API key: " + detail
        case .networkError(let underlying): "Network error: " + underlying.localizedDescription
        case .providerError(let message): "Provider error: " + message
        case .transientError(let message): "Service temporarily unavailable: " + message
        case .decodingError(let underlying): "Decoding error: " + underlying.localizedDescription
        case .rateLimited: "Rate limited — please try again later"
        case .cancelled: "Request was cancelled"
        case .unknown(let underlying): "Unknown error: " + (underlying?.localizedDescription ?? "no details")
        }
    }

    var isRetryable: Bool {
        switch self {
        case .networkError, .transientError: true
        default: false
        }
    }

    /// The request does not fit the model's context window. The chat answers
    /// it with a compaction and a retry, so it is neither retried as it is
    /// nor handed to the group's next model.
    ///
    /// The Senko gateway says `context_too_large`; providers reached directly
    /// word it their own way (`contextRejections`). Those used to count as
    /// ordinary provider errors, so a local server's "prompt + max tokens
    /// exceeds the context" ended the turn, and every later send with it,
    /// where a compaction would have carried on.
    var isContextTooLarge: Bool {
        guard case .providerError(let message) = self else { return false }
        let lowered = message.lowercased()
        return Self.contextRejections.contains { lowered.contains($0) }
    }

    /// How a too-large request is refused, in lower case: the Senko gateway
    /// (code and sentence), OpenAI and compatible servers, llama.cpp,
    /// Anthropic, Gemini and Ollama. Rate limits worded in tokens ("request
    /// too large … tokens per min") are deliberately not here.
    static let contextRejections = [
        "context_too_large",
        "compact this conversation to continue in the same chat.",
        "context_length_exceeded",
        "maximum context length",
        "max context length",
        "exceeds the context",
        "exceed the context",
        "exceeds the available context size",
        "exceed_context_size",
        "exceed context limit",
        "prompt is too long",
        "exceeds the maximum number of tokens",
    ]

    /// A too-large refusal from a provider that has no wording of its own
    /// (the on-device models, which Senko measures itself).
    static func contextTooLarge(_ message: String) -> LLMError {
        .providerError(message: "[context_too_large] " + message)
    }

    var isFallbackable: Bool {
        switch self {
        case .invalidAPIKey, .rateLimited: true
        case .providerError: !isContextTooLarge
        default: false
        }
    }

    var fallbackReason: String {
        switch self {
        case .invalidAPIKey: "Invalid API key"
        case .rateLimited: "Rate limited"
        case .providerError(let message): "Provider error: " + message.prefix(60)
        default: "Error"
        }
    }
}
