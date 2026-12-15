import Foundation

struct ModelDiscoveryDependencies {
    var transport: (URLRequest) async throws -> (Data, URLResponse)
    var cache: ModelDiscoveryCache
    var enrich: ([LLMModel]) -> [LLMModel]

    static func live(_ provider: LiveModelDiscovery.Provider) -> Self {
        live(cacheDirectory: provider.cacheDirectory)
    }

    static func live(cacheDirectory: String) -> Self {
        let directory = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent(cacheDirectory, isDirectory: true)
        return Self(transport: { try await URLSession.shared.data(for: $0, delegate: ProviderRedirectPolicy.shared) },
                    cache: .disk(directory: directory), enrich: ModelsDevAPI.enrichModels)
    }
}

/// The common cache → attempts → decode → enrich → save lifecycle. Policies
/// describe the few provider differences without hiding fallback in transport.
enum LiveModelDiscovery {
    enum Provider {
        case anthropic, gemini, antigravity, openRouter

        var name: String {
            switch self {
            case .anthropic: return "Anthropic"
            case .gemini: return "Gemini"
            case .antigravity: return "Antigravity"
            case .openRouter: return "OpenRouter"
            }
        }

        var cacheDirectory: String {
            let prefix = self == .anthropic ? "" : name.lowercased() + "-"
            return "com.usesenko.app.\(prefix)models-cache"
        }
    }

    enum Fallback {
        case throwLastError
        case enrichedBuiltIns([LLMModel])
        case cacheThenBuiltIns([LLMModel])
    }

    static func fetch(
        provider: Provider, credential: String, forceRefresh: Bool,
        dependencies: ModelDiscoveryDependencies,
        fallback: Fallback = .throwLastError,
        requests: () throws -> [URLRequest]
    ) async throws -> [LLMModel] {
        if !forceRefresh, let cached = dependencies.cache.load(credential) { return cached }
        // URL validation deliberately precedes fallback (notably Gemini OAuth).
        let attempts = try requests()
        var lastError: Error?
        for request in attempts {
            do {
                let (data, response) = try await dependencies.transport(request)
                try validate(data, response: response, provider: provider)
                let json = try JSONSerialization.jsonObject(with: data) as? [String: Any] ?? [:]
                guard let raw = try decode(json, provider: provider) else { continue }
                let models = dependencies.enrich(raw)
                if provider == .antigravity && models.isEmpty { continue }
                dependencies.cache.save(models, credential)
                return models
            } catch {
                // Preserve retries/fallback for every error, including cancellation.
                lastError = error
            }
        }
        switch fallback {
        case .throwLastError:
            throw lastError ?? LLMError.providerError(message: "Failed to fetch models")
        case .enrichedBuiltIns(let models):
            return dependencies.enrich(models)
        case .cacheThenBuiltIns(let models):
            return dependencies.cache.load(credential) ?? models
        }
    }

    static func request(url: URL, headers: [String: String] = [:], body: Data? = nil) -> URLRequest {
        var request = URLRequest(url: url)
        request.httpMethod = body == nil ? "GET" : "POST"
        for (key, value) in headers { request.setValue(value, forHTTPHeaderField: key) }
        request.httpBody = body
        return request
    }

    private static func validate(_ data: Data, response: URLResponse, provider: Provider) throws {
        if let refusal = ProviderRedirectPolicy.refusal(response) { throw refusal }
        let status = (response as? HTTPURLResponse)?.statusCode ?? (provider == .anthropic ? 0 : -1)
        guard !(200..<300).contains(status) else { return }
        // The documented message of the provider's error shape, capped and
        // masked, or the status alone; never the body.
        let body = String(decoding: data.prefix(ProviderErrorText.readLimit), as: UTF8.self)
        let shape: ProviderErrorText.Shape = switch provider {
        case .anthropic: .anthropic
        case .gemini, .antigravity: .google
        case .openRouter: .openAI
        }
        let detail = ProviderErrorText.detail(fromBody: body, shape: shape)
        if provider == .anthropic {
            throw LLMError.providerError(message: "Failed to fetch models (\(status))\(detail)")
        }
        if status == 401 || status == 403 {
            throw LLMError.invalidAPIKey(detail: "\(provider.name) HTTP \(status)\(detail)")
        }
        let suffix = provider == .antigravity ? "" : detail
        throw LLMError.providerError(message: "Failed to fetch \(provider.name) models (HTTP \(status))\(suffix)")
    }

    /// nil means the Antigravity response had no recognized collection; an empty
    /// array is distinct and still passes through enrichment before retry policy.
    private static func decode(_ json: [String: Any], provider: Provider) throws -> [LLMModel]? {
        if provider == .antigravity, let dictionary = json["models"] as? [String: Any] {
            return dictionary.map { id, value in
                LLMModel(id: id, displayName: (value as? [String: Any])?["displayName"] as? String ?? id,
                         provider: provider.name)
            }.sorted { $0.id < $1.id }
        }
        let key = [Provider.anthropic, .openRouter].contains(provider) ? "data" : "models"
        // Whole-array cast is intentional: a mixed collection is malformed.
        guard let rows = json[key] as? [[String: Any]] else {
            if provider == .antigravity { return nil }
            let domain = provider == .anthropic ? "ModelsAPI" : provider.name + "ModelsAPI"
            let message = provider == .anthropic ? "Missing data array" : "Missing \(key) array in response"
            throw LLMError.decodingError(underlying: NSError(domain: domain, code: -1,
                userInfo: [NSLocalizedDescriptionKey: message]))
        }
        return rows.compactMap { row in
            let rawID: String?
            let nameKey: String
            switch provider {
            case .anthropic: rawID = row["id"] as? String; nameKey = "display_name"
            case .openRouter: rawID = row["id"] as? String; nameKey = "name"
            case .gemini: rawID = row["name"] as? String; nameKey = "displayName"
            case .antigravity: rawID = row["name"] as? String ?? row["modelId"] as? String; nameKey = "displayName"
            }
            guard let rawID else { return nil }
            if provider == .gemini {
                guard let methods = row["supportedGenerationMethods"] as? [String],
                      methods.contains("generateContent") else { return nil }
            }
            let stripPrefix = [Provider.gemini, .antigravity].contains(provider)
            let id = stripPrefix ? rawID.replacingOccurrences(of: "models/", with: "") : rawID
            let name = row[nameKey] as? String ?? (stripPrefix ? id : modelDisplayName(from: id))
            var model = LLMModel(id: id, displayName: name, provider: provider == .gemini ? "Google" : provider.name)
            if provider == .openRouter {
                var modality: ModelModality = [.textInput, .textOutput]
                if let architecture = row["architecture"] as? [String: Any] {
                    for (key, mappings) in [
                        ("input_modalities", [("image", ModelModality.imageInput), ("pdf", .pdfInput), ("audio", .audioInput), ("video", .videoInput)]),
                        ("output_modalities", [("image", ModelModality.imageOutput), ("audio", .audioOutput), ("video", .videoOutput)])
                    ] {
                        if let values = architecture[key] as? [String] {
                            let names = Set(values.map(normalizeModality))
                            for (name, flag) in mappings where names.contains(name) { modality.insert(flag) }
                        }
                    }
                }
                model.modalityOverride = modality == [.textInput, .textOutput] ? nil : modality
                model.contextWindow = row["context_length"] as? Int
                model.maxOutputTokens = (row["top_provider"] as? [String: Any])?["max_completion_tokens"] as? Int
                model.supportsReasoning = (row["supported_parameters"] as? [String]).map { $0.contains("reasoning") }
            }
            return model
        }
    }

    static func normalizeModality(_ raw: String) -> String {
        var value = raw.lowercased()
        if value.hasSuffix("_input") { value = String(value.dropLast("_input".count)) }
        if value.hasSuffix("_output") { value = String(value.dropLast("_output".count)) }
        return value
    }
}
