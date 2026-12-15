import Foundation

enum AntigravityModelsAPI {
    static func fetchModels(oauthToken: String, projectID: String, forceRefresh: Bool = false) async throws -> [LLMModel] {
        try await fetchModels(oauthToken: oauthToken, projectID: projectID, forceRefresh: forceRefresh, dependencies: .live(.antigravity))
    }

    static func fetchModels(oauthToken: String, projectID: String, forceRefresh: Bool = false,
                            dependencies: ModelDiscoveryDependencies,
                            baseURLs: [String] = AntigravityOAuthManager.cloudCodeBaseURLs) async throws -> [LLMModel] {
        try await LiveModelDiscovery.fetch(provider: .antigravity, credential: oauthToken,
            forceRefresh: forceRefresh, dependencies: dependencies, fallback: .cacheThenBuiltIns(LLMModel.allAntigravity)) {
                try baseURLs.map { base in
                    guard let url = URL(string: URLBuilding.join(base, "v1internal:fetchAvailableModels")) else {
                        throw LLMError.providerError(message: "Invalid Antigravity base URL: \(base)")
                    }
                    return LiveModelDiscovery.request(url: url, headers: [
                        "Authorization": "Bearer \(oauthToken)", "Content-Type": "application/json",
                        "User-Agent": "antigravity/1.107.0 darwin/arm64", "X-Client-Name": "antigravity",
                        "X-Client-Version": "1.107.0", "x-goog-api-client": "gl-node/18.18.2 fire/0.8.6 grpc/1.10.x",
                        "Accept": "application/json"
                    ], body: Data("{}".utf8))
                }
            }
    }

    static func fetchModelsBuiltIn() -> [LLMModel] { LLMModel.allAntigravity }
}
