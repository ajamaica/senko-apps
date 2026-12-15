import Foundation

/// Decodes non-agent completions and their streaming usage receipts. Agent
/// streams have separate event and cache-creation semantics.
enum OpenAIResultDecoder {
    enum Format { case chat, responses }

    static func chat(_ payload: [String: Any]) -> LLMResponse {
        let choice = (payload["choices"] as? [[String: Any]])?.first
        let message = choice?["message"] as? [String: Any] ?? [:]
        let blocks = message["content"] as? [[String: Any]] ?? []
        let text = message["content"] as? String
            ?? blocks.filter { $0["type"] as? String == "text" }.compactMap { $0["text"] as? String }.joined()
        let contentImages = blocks.filter { $0["type"] as? String == "image_url" }
        let extraImages = message["images"] as? [[String: Any]] ?? []
        var response = LLMResponse(
            text: text, stopReason: choice?["finish_reason"] as? String,
            usage: (payload["usage"] as? [String: Any]).map { usage($0, format: .chat) }
        )
        response.mediaAttachments = (contentImages + extraImages).compactMap(imageAttachment)
        return response
    }

    static func responses(_ payload: [String: Any]) -> LLMResponse {
        let items = payload["output"] as? [[String: Any]] ?? []
        let text = items.flatMap { $0["content"] as? [[String: Any]] ?? [] }
            .compactMap { $0["text"] as? String }.joined()
        return LLMResponse(
            text: text, stopReason: payload["status"] as? String,
            usage: (payload["usage"] as? [String: Any]).map { usage($0, format: .responses) }
        )
    }

    static func responseTextDelta(_ event: [String: Any]) -> String? {
        event["type"] as? String == "response.output_text.delta" ? event["delta"] as? String : nil
    }

    static func responseUsage(_ event: [String: Any]) -> LLMUsage? {
        guard event["type"] as? String == "response.completed",
              let response = event["response"] as? [String: Any],
              let fields = response["usage"] as? [String: Any] else { return nil }
        return usage(fields, format: .responses)
    }

    static func usage(_ fields: [String: Any], format: Format) -> LLMUsage {
        let inputKey: String, outputKey: String, detailsKey: String
        let alternateCache: Int?
        switch format {
        case .chat:
            (inputKey, outputKey, detailsKey) = ("prompt_tokens", "completion_tokens", "prompt_tokens_details")
            alternateCache = fields["prompt_cache_hit_tokens"] as? Int
        case .responses:
            (inputKey, outputKey, detailsKey) = ("input_tokens", "output_tokens", "input_tokens_details")
            alternateCache = nil
        }
        let cached = (fields[detailsKey] as? [String: Any])?["cached_tokens"] as? Int ?? alternateCache
        let total = fields[inputKey] as? Int ?? 0
        var fresh = total
        if let cached {
            let difference = total.subtractingReportingOverflow(cached)
            if !difference.overflow, difference.partialValue >= 0 { fresh = difference.partialValue }
        }
        return LLMUsage(inputTokens: fresh, outputTokens: fields[outputKey] as? Int ?? 0,
                        cacheCreationInputTokens: nil, cacheReadInputTokens: cached)
    }

    private static func imageAttachment(_ fields: [String: Any]) -> LLMMediaAttachment? {
        guard let image = fields["image_url"] as? [String: Any],
              let url = image["url"] as? String, url.hasPrefix("data:") else { return nil }
        let body = url.dropFirst(5)
        // Keep the existing accepted data-URL forms: delimiters are required,
        // but neither the MIME nor the literal base64 marker is validated.
        guard let mimeEnd = body.firstIndex(of: ";"), let separator = body.firstIndex(of: ","),
              let data = Data(base64Encoded: String(body[body.index(after: separator)...])) else { return nil }
        return LLMMediaAttachment(type: .image, mimeType: String(body[..<mimeEnd]), data: data)
    }
}
