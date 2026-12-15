import Foundation

enum OpenRouterModelsAPI {
    static func fetchModels(apiKey: String, forceRefresh: Bool = false) async throws -> [LLMModel] {
        let services = ModelDiscoveryDependencies.live(.openRouter)
        return try await fetchModels(apiKey: apiKey, forceRefresh: forceRefresh, dependencies: services)
    }

    static func fetchModels(apiKey: String, forceRefresh: Bool = false,
                            dependencies: ModelDiscoveryDependencies) async throws -> [LLMModel] {
        try await LiveModelDiscovery.fetch(provider: .openRouter, credential: apiKey,
                                           forceRefresh: forceRefresh, dependencies: dependencies) {
            var request = URLRequest(url: URL(string: "https://openrouter.ai/api/v1/models")!)
            request.setValue("Bearer " + apiKey, forHTTPHeaderField: "Authorization")
            request.setValue("https://senko.computer", forHTTPHeaderField: "HTTP-Referer")
            request.setValue("Senko App", forHTTPHeaderField: "X-Title")
            return [request]
        }
    }

    static func normalizeModality(_ value: String) -> String {
        LiveModelDiscovery.normalizeModality(value)
    }
}
