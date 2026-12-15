import Foundation

enum GeminiModelsAPI {
    static func fetchModels(apiKey: String, customBaseURL: String? = nil, forceRefresh: Bool = false) async throws -> [LLMModel] {
        try await fetchModels(apiKey: apiKey, customBaseURL: customBaseURL, forceRefresh: forceRefresh, dependencies: .live(.gemini))
    }

    static func fetchModels(apiKey: String, customBaseURL: String? = nil, forceRefresh: Bool = false,
                            dependencies: ModelDiscoveryDependencies) async throws -> [LLMModel] {
        try await fetch(credential: apiKey, oauth: false, baseURL: customBaseURL, force: forceRefresh, dependencies: dependencies)
    }

    static func fetchModels(oauthToken: String, customBaseURL: String? = nil, forceRefresh: Bool = false) async throws -> [LLMModel] {
        try await fetchModels(oauthToken: oauthToken, customBaseURL: customBaseURL, forceRefresh: forceRefresh, dependencies: .live(.gemini))
    }

    static func fetchModels(oauthToken: String, customBaseURL: String? = nil, forceRefresh: Bool = false,
                            dependencies: ModelDiscoveryDependencies) async throws -> [LLMModel] {
        try await fetch(credential: oauthToken, oauth: true, baseURL: customBaseURL, force: forceRefresh, dependencies: dependencies)
    }

    static func fetchModels(oauthToken: String, gcpProjectID: String, customBaseURL: String? = nil) async throws -> [LLMModel] {
        try await fetchModels(oauthToken: oauthToken, gcpProjectID: gcpProjectID, customBaseURL: customBaseURL, dependencies: .live(.gemini))
    }

    static func fetchModels(oauthToken: String, gcpProjectID: String, customBaseURL: String? = nil,
                            dependencies: ModelDiscoveryDependencies) async throws -> [LLMModel] {
        guard let customBaseURL else { return LLMModel.allGemini }
        return try await fetchModels(oauthToken: oauthToken, customBaseURL: customBaseURL, dependencies: dependencies)
    }

    private static func fetch(credential: String, oauth: Bool, baseURL: String?, force: Bool,
                              dependencies: ModelDiscoveryDependencies) async throws -> [LLMModel] {
        try await LiveModelDiscovery.fetch(provider: .gemini, credential: credential, forceRefresh: force,
            dependencies: dependencies, fallback: oauth ? .enrichedBuiltIns(LLMModel.allGemini) : .throwLastError) {
                let raw = baseURL ?? "https://generativelanguage.googleapis.com/v1beta"
                var base = raw
                while base.hasSuffix("/") { base.removeLast() }
                let endpoint = base.hasSuffix("/models") ? base : URLBuilding.join(base, "/models")
                guard let url = URLComponents(string: endpoint)?.url else { throw LLMError.providerError(message: "Invalid Gemini base URL: \(raw)") }
                return [LiveModelDiscovery.request(url: url, headers: oauth ? ["Authorization": "Bearer \(credential)"]
                                                                             : [GeminiWireFormat.apiKeyHeader: credential])]
            }
    }
}
