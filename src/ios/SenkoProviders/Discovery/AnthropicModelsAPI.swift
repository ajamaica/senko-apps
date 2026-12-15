import Foundation

enum AnthropicModelsAPI {
    static func fetchModels(apiKey: String, baseURL: String? = nil, appendV1Suffix: Bool = true,
                            forceRefresh: Bool = false, userAgent: String? = nil) async throws -> [LLMModel] {
        try await fetchModels(apiKey: apiKey, baseURL: baseURL, appendV1Suffix: appendV1Suffix,
                              forceRefresh: forceRefresh, userAgent: userAgent, dependencies: .live(.anthropic))
    }

    static func fetchModels(apiKey: String, baseURL: String? = nil, appendV1Suffix: Bool = true,
                            forceRefresh: Bool = false, userAgent: String? = nil,
                            dependencies: ModelDiscoveryDependencies) async throws -> [LLMModel] {
        try await fetch(credential: apiKey, baseURL: baseURL, appendV1: appendV1Suffix,
                        force: forceRefresh, headers: headers(key: apiKey, bearer: nil, userAgent: userAgent), dependencies: dependencies)
    }

    static func fetchModels(bearerToken: String, baseURL: String? = nil, appendV1Suffix: Bool = true,
                            forceRefresh: Bool = false, userAgent: String? = nil) async throws -> [LLMModel] {
        try await fetchModels(bearerToken: bearerToken, baseURL: baseURL, appendV1Suffix: appendV1Suffix,
                              forceRefresh: forceRefresh, userAgent: userAgent, dependencies: .live(.anthropic))
    }

    static func fetchModels(bearerToken: String, baseURL: String? = nil, appendV1Suffix: Bool = true,
                            forceRefresh: Bool = false, userAgent: String? = nil,
                            dependencies: ModelDiscoveryDependencies) async throws -> [LLMModel] {
        try await fetch(credential: bearerToken, baseURL: baseURL, appendV1: appendV1Suffix,
                        force: forceRefresh, headers: headers(key: bearerToken, bearer: bearerToken, userAgent: userAgent), dependencies: dependencies)
    }

    static func fetchModels(oauthToken: String, baseURL: String? = nil, appendV1Suffix: Bool = true,
                            forceRefresh: Bool = false) async throws -> [LLMModel] {
        try await fetchModels(oauthToken: oauthToken, baseURL: baseURL, appendV1Suffix: appendV1Suffix,
                              forceRefresh: forceRefresh, dependencies: .live(.anthropic))
    }

    static func fetchModels(oauthToken: String, baseURL: String? = nil, appendV1Suffix: Bool = true,
                            forceRefresh: Bool = false, dependencies: ModelDiscoveryDependencies) async throws -> [LLMModel] {
        var fields = headers(key: nil, bearer: oauthToken, userAgent: nil)
        fields["anthropic-beta"] = "oauth-2025-04-20"
        return try await fetch(credential: oauthToken, baseURL: baseURL, appendV1: appendV1Suffix,
                               force: forceRefresh, headers: fields, dependencies: dependencies)
    }

    private static func headers(key: String?, bearer: String?, userAgent: String?) -> [String: String] {
        var fields = ["anthropic-version": "2023-06-01"]
        fields["x-api-key"] = key
        fields["Authorization"] = bearer.map { "Bearer \($0)" }
        fields["User-Agent"] = userAgent
        return fields
    }

    private static func fetch(credential: String, baseURL: String?, appendV1: Bool, force: Bool,
                              headers: [String: String], dependencies: ModelDiscoveryDependencies) async throws -> [LLMModel] {
        try await LiveModelDiscovery.fetch(provider: .anthropic, credential: credential, forceRefresh: force,
                                            dependencies: dependencies) {
            let raw = baseURL ?? "https://api.anthropic.com"
            guard var base = URLComponents(string: ModelDiscoveryEndpoint.base(raw, appendV1: appendV1)) else {
                throw LLMError.providerError(message: "Invalid base URL: \(raw)")
            }
            var requests: [URLRequest] = []
            for _ in 0..<4 {
                let endpoint = URLBuilding.join(base.string ?? raw, appendV1 ? "/v1/models?limit=512" : "/models?limit=512")
                guard let url = URL(string: endpoint) else { throw LLMError.providerError(message: "Invalid base URL: \(raw)") }
                requests.append(LiveModelDiscovery.request(url: url, headers: headers))
                guard !base.path.isEmpty && base.path != "/" else { break }
                base.path = base.path.split(separator: "/").dropLast().map(String.init).joined(separator: "/")
                if !base.path.isEmpty { base.path = "/" + base.path }
            }
            return requests
        }
    }
}
