import Foundation

enum OpenAIModelsAPI {
    static func fetchModels(apiKey: String, baseURL: String? = nil, appendV1Suffix: Bool = true,
                            forceRefresh: Bool = false, userAgent: String? = nil) async throws -> [LLMModel] {
        try await fetchModels(apiKey: apiKey, baseURL: baseURL, appendV1Suffix: appendV1Suffix,
                              forceRefresh: forceRefresh, userAgent: userAgent,
                              dependencies: .live(cacheDirectory: "com.usesenko.app.openai-models-cache"))
    }

    static func fetchModels(apiKey: String, baseURL: String? = nil, appendV1Suffix: Bool = true,
                            forceRefresh: Bool = false, userAgent: String? = nil,
                            dependencies: ModelDiscoveryDependencies) async throws -> [LLMModel] {
        if !forceRefresh, let cached = dependencies.cache.load(apiKey) { return cached }
        let raw = baseURL ?? "https://api.openai.com"
        let base = ModelDiscoveryEndpoint.base(raw, appendV1: appendV1Suffix)
        guard let url = ModelDiscoveryEndpoint.models(base, appendV1: appendV1Suffix) else {
            throw LLMError.providerError(message: "Invalid base URL: \(raw)")
        }
        var headers = ["Authorization": "Bearer \(apiKey)"]
        headers["User-Agent"] = userAgent
        let (data, response) = try await dependencies.transport(LiveModelDiscovery.request(url: url, headers: headers))
        let status = (response as? HTTPURLResponse)?.statusCode ?? -1
        guard (200..<300).contains(status) else {
            let detail = ProviderErrorText.detail(fromBody: String(decoding: data.prefix(ProviderErrorText.readLimit), as: UTF8.self),
                                                  shape: .openAI)
            if status == 401 || status == 403 { throw LLMError.invalidAPIKey(detail: "OpenAI HTTP \(status)\(detail)") }
            throw LLMError.providerError(message: "Failed to fetch OpenAI models (HTTP \(status))\(detail)")
        }
        let json = try JSONSerialization.jsonObject(with: data) as? [String: Any]
        guard let rows = json?["data"] as? [[String: Any]] else {
            throw LLMError.decodingError(underlying: NSError(domain: "OpenAIModelsAPI", code: -1,
                userInfo: [NSLocalizedDescriptionKey: "Missing data array in response"]))
        }
        let models: [LLMModel] = rows.compactMap { row in
            guard let id = row["id"] as? String, baseURL != nil || officialChatModel(id) else { return nil }
            let architecture = row["architecture"] as? [String: Any]
            let inputs = row["input_modalities"] as? [String] ?? architecture?["input_modalities"] as? [String]
            let outputs = row["output_modalities"] as? [String] ?? architecture?["output_modalities"] as? [String]
            var modality: ModelModality = inputs == nil && outputs == nil ? .textOnly : []
            let inputFlags: [String: ModelModality] = ["text": .textInput, "image": .imageInput, "pdf": .pdfInput, "audio": .audioInput, "video": .videoInput]
            let outputFlags: [String: ModelModality] = ["text": .textOutput, "transcription": .textOutput, "image": .imageOutput, "audio": .audioOutput, "speech": .audioOutput, "video": .videoOutput]
            for input in inputs ?? [] { modality.formUnion(inputFlags[normalizeModality(input)] ?? []) }
            for output in outputs ?? [] { modality.formUnion(outputFlags[normalizeModality(output)] ?? []) }
            return LLMModel(id: id, displayName: row["name"] as? String ?? modelDisplayName(from: id),
                            provider: "OpenAI", modalityOverride: modality,
                            contextWindow: reportedContextWindow(row), maxOutputTokens: reportedMaxOutputTokens(row))
        }
        // The server's own limits describe the running instance; the catalog's
        // describe the model family, so the server's win.
        let enriched = zip(dependencies.enrich(models), models).map { enriched, server in
            var model = enriched
            if let value = server.contextWindow { model.contextWindow = value }
            if let value = server.maxOutputTokens { model.maxOutputTokens = value }
            return model
        }
        dependencies.cache.save(enriched, apiKey)
        return enriched
    }

    /// The context size the server reports for a model, in the spellings
    /// OpenAI-compatible servers use: OpenRouter-style `context_length`,
    /// `context_window`, vLLM's `max_model_len`, and llama.cpp's `meta.n_ctx`
    /// (the loaded size) or `meta.n_ctx_train`. Nil when none is above 0.
    /// Without it an unknown id falls back to a 128K window, and a 32K server
    /// refuses the request as "prompt + max tokens exceeds the context".
    static func reportedContextWindow(_ row: [String: Any]) -> Int? {
        let meta = row["meta"] as? [String: Any]
        return [row["context_length"], row["context_window"], row["max_model_len"], meta?["n_ctx"], meta?["n_ctx_train"]]
            .compactMap { $0 as? Int }.first { $0 > 0 }
    }

    /// `top_provider.max_completion_tokens` (OpenRouter-style) or a top-level `max_completion_tokens`.
    static func reportedMaxOutputTokens(_ row: [String: Any]) -> Int? {
        [(row["top_provider"] as? [String: Any])?["max_completion_tokens"], row["max_completion_tokens"]]
            .compactMap { $0 as? Int }.first { $0 > 0 }
    }

    private static func officialChatModel(_ id: String) -> Bool {
        ["gpt-", "o1", "o3", "o4-", "codex-", "chatgpt-"].contains(where: id.hasPrefix)
            && !["-instruct", "-realtime", "-audio", "-transcribe", "-tts", "-embedding"].contains(where: id.hasSuffix)
            && !id.contains(":ft-")
    }

    static func normalizeModality(_ raw: String) -> String { LiveModelDiscovery.normalizeModality(raw) }
    static func fetchModelsOAuth() -> [LLMModel] { fetchModelsOAuth(enrich: ModelsDevAPI.enrichModels) }
    static func fetchModelsOAuth(enrich: ([LLMModel]) -> [LLMModel]) -> [LLMModel] { enrich(LLMModel.allOpenAICodexOAuth) }
}
