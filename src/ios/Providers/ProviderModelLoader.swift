import Foundation

/// Coordinates authentication, API selection and catalog fallback. IO stays at
/// the edge so every route can be exercised without credentials or a network.
@MainActor
struct ProviderModelLoader {
    struct Options: Equatable {
        var baseURL: String?
        var appendV1: Bool
        var forceRefresh: Bool
        var userAgent: String?
    }
    enum Authentication: Equatable {
        case key(String), manual(String), managed(String)
        var token: String {
            switch self { case .key(let value), .manual(let value), .managed(let value): return value }
        }
        var isManaged: Bool { if case .managed = self { return true }; return false }
    }
    enum Request: Equatable {
        case openAI(String, Options)
        case anthropic(Authentication, Options)
        case geminiKey(String, baseURL: String?, forceRefresh: Bool)
        case geminiOAuth(String, project: String, baseURL: String?)
        case antigravity(String, project: String, forceRefresh: Bool)
        case openRouter(String, forceRefresh: Bool)
    }
    struct Dependencies {
        var apiKey: (String) -> String?
        var manualToken: (String) -> String?
        var accessToken: (ProviderType, String) async throws -> String
        var projectID: (ProviderType, String) -> String?
        var fetch: (Request) async throws -> [LLMModel]
        var apple: () -> [LLMModel]
        var codex: () -> [LLMModel]
        var builtIn: (ProviderType) -> [LLMModel]
        var enrich: ([LLMModel]) -> [LLMModel]
        var catalog: (String) -> [LLMModel]
        var log: (String) -> Void
    }
    struct FetchResult {
        let models: [LLMModel]
        let source: String
        let warnings: [String]
    }
    let dependencies: Dependencies

    func fetch(_ instance: ProviderInstance, forceRefresh: Bool = false) async throws -> [LLMModel] {
        let type = instance.providerType
        switch (type, instance.credentialType) {
        case (.apple, _): return dependencies.apple()
        case (.unsupported, _): return []
        case (.antigravity, .apiKey), (.openAIResponses, .oauth):
            return dependencies.enrich(dependencies.builtIn(type))
        default: break
        }

        // Only these providers accept the manually entered OAuth-token field.
        let manualEligible: Set<ProviderType> = [.anthropic, .gemini, .openAI, .openRouter, .xAI]
        let authentication: Authentication
        if instance.credentialType == .oauth, manualEligible.contains(type),
           let token = dependencies.manualToken(instance.id) {
            authentication = .manual(token)
        } else if type == .openAI && instance.credentialType == .oauth {
            return dependencies.codex()
        } else if instance.credentialType == .apiKey || type == .openRouter {
            guard let key = dependencies.apiKey(instance.id) else { throw ModelRefreshError.noCredential }
            authentication = .key(key)
        } else {
            authentication = .managed(try await dependencies.accessToken(type, instance.id))
        }

        var options = Options(baseURL: instance.effectiveCustomBaseURL, appendV1: instance.appendV1Suffix,
            forceRefresh: forceRefresh, userAgent: instance.supportsCustomUserAgent ? instance.effectiveCustomUserAgent : nil)
        if authentication.isManaged { options.userAgent = nil }
        let token = authentication.token
        let request: Request
        switch type {
        case .anthropic:
            request = .anthropic(authentication, options)
        case .gemini:
            if authentication.isManaged {
                request = .geminiOAuth(token, project: dependencies.projectID(type, instance.id) ?? "", baseURL: options.baseURL)
            } else {
                request = .geminiKey(token, baseURL: options.baseURL, forceRefresh: forceRefresh)
            }
        case .antigravity:
            request = .antigravity(token, project: dependencies.projectID(type, instance.id) ?? "", forceRefresh: forceRefresh)
        case .openRouter:
            request = .openRouter(token, forceRefresh: forceRefresh)
        case .xAI, .kimiCode, .openAI, .openAIResponses:
            if options.baseURL == nil && (type == .xAI || type == .kimiCode) {
                options.baseURL = type == .xAI ? "https://api.x.ai/v1" : "https://api.kimi.com/coding"
                options.appendV1 = type == .kimiCode
            }
            request = .openAI(token, options)
        case .apple, .unsupported:
            return [] // Resolved before authentication.
        }
        return try await dependencies.fetch(request)
    }

    /// An explicit custom URL is official only when its host is one of the
    /// supported official hosts. Names in paths, queries or userinfo do not count.
    static func isThirdParty(_ instance: ProviderInstance) -> Bool {
        guard let base = instance.effectiveCustomBaseURL else { return false }
        guard let host = URLComponents(string: base)?.host?.lowercased() else { return true }
        return !["api.openai.com", "chatgpt.com", "openrouter.ai"].contains(host)
    }

    func fetchWithFallback(_ instance: ProviderInstance, forceRefresh: Bool = false) async throws -> FetchResult {
        var warnings: [String] = []
        let thirdParty = Self.isThirdParty(instance)
        func warn(_ message: String, includeLabel: Bool = true) {
            warnings.append(message)
            dependencies.log(includeLabel ? "\(message) for \(instance.label)" : message)
        }
        do {
            let models = try await fetch(instance, forceRefresh: forceRefresh)
            if !models.isEmpty { return FetchResult(models: models, source: "api", warnings: []) }
            warn("API returned empty model list")
        } catch let error as ModelRefreshError {
            throw error
        } catch {
            warn("API fetch failed: \(error.localizedDescription)")
            if thirdParty {
                dependencies.log("Third-party endpoint unreachable, preserving existing models for \(instance.label)")
                throw ModelRefreshError.modelsDevNoMatch(warnings: warnings)
            }
        }

        // Empty API responses may still match a custom catalog. An unreachable
        // third-party API exits above and never acquires an unrelated model list.
        if let base = Self.catalogBase(instance) {
            dependencies.log("models.dev fallback: matching baseURL=\(base) for \(instance.label)")
            let models = dependencies.catalog(base)
            if !models.isEmpty {
                dependencies.log("models.dev fallback returned \(models.count) models for \(instance.label)")
                return FetchResult(models: models, source: "models.dev", warnings: warnings)
            }
            warn("models.dev: no match for baseURL \(base)", includeLabel: false)
            if thirdParty { dependencies.log("Third-party endpoint, skipping built-in fallback for \(instance.label)") }
        } else {
            warn("No base URL resolved, cannot try models.dev")
        }
        guard !thirdParty else { throw ModelRefreshError.modelsDevNoMatch(warnings: warnings) }
        let models = dependencies.enrich(dependencies.builtIn(instance.providerType))
        guard !models.isEmpty else { throw ModelRefreshError.modelsDevNoMatch(warnings: warnings) }
        dependencies.log("Using \(models.count) built-in models for \(instance.label)")
        return FetchResult(models: models, source: "built-in", warnings: warnings)
    }

    private static func catalogBase(_ instance: ProviderInstance) -> String? {
        if let base = instance.effectiveCustomBaseURL { return base }
        let defaults: [ProviderType: String] = [
            .anthropic: "https://api.anthropic.com", .openAI: "https://api.openai.com",
            .openAIResponses: "https://api.openai.com", .xAI: "https://api.x.ai",
            .kimiCode: "https://api.kimi.com/coding", .gemini: "https://generativelanguage.googleapis.com",
            .openRouter: "https://openrouter.ai/api"
        ]
        return defaults[instance.providerType]
    }
}

extension ProviderModelLoader {
    static var live: Self {
        Self(dependencies: Dependencies(
            apiKey: { ProviderKeychainHelper.loadAPIKey(instanceId: $0) },
            manualToken: { ProviderKeychainHelper.loadOAuthString(instanceId: $0, account: "manual-oauth-token") },
            accessToken: { type, id in
                switch type {
                case .anthropic: return try await ClaudeOAuthManager.shared.validAccessToken(instanceId: id)
                case .gemini: return try await GeminiOAuthManager.shared.validAccessToken(instanceId: id)
                case .antigravity: return try await AntigravityOAuthManager.shared.validAccessToken(instanceId: id)
                case .xAI: return try await XAIOAuthManager.shared.validAccessToken(instanceId: id)
                case .kimiCode: return try await KimiOAuthManager.shared.validAccessToken(instanceId: id)
                default: throw ModelRefreshError.noCredential
                }
            },
            projectID: { type, id in
                switch type {
                case .gemini: return GeminiOAuthManager.shared.gcpProjectID(instanceId: id)
                case .antigravity: return AntigravityOAuthManager.shared.projectID(instanceId: id)
                default: return nil
                }
            }, fetch: { request in
                switch request {
                case .openAI(let token, let options):
                    return try await OpenAIModelsAPI.fetchModels(apiKey: token, baseURL: options.baseURL, appendV1Suffix: options.appendV1, forceRefresh: options.forceRefresh, userAgent: options.userAgent)
                case .anthropic(let auth, let options):
                    switch auth {
                    case .key(let token):
                        return try await AnthropicModelsAPI.fetchModels(apiKey: token, baseURL: options.baseURL, appendV1Suffix: options.appendV1, forceRefresh: options.forceRefresh, userAgent: options.userAgent)
                    case .manual(let token):
                        return try await AnthropicModelsAPI.fetchModels(bearerToken: token, baseURL: options.baseURL, appendV1Suffix: options.appendV1, forceRefresh: options.forceRefresh, userAgent: options.userAgent)
                    case .managed(let token):
                        return try await AnthropicModelsAPI.fetchModels(oauthToken: token, baseURL: options.baseURL, appendV1Suffix: options.appendV1, forceRefresh: options.forceRefresh)
                    }
                case .geminiKey(let token, let base, let force):
                    return try await GeminiModelsAPI.fetchModels(apiKey: token, customBaseURL: base, forceRefresh: force)
                case .geminiOAuth(let token, let project, let base):
                    return try await GeminiModelsAPI.fetchModels(oauthToken: token, gcpProjectID: project, customBaseURL: base)
                case .antigravity(let token, let project, let force):
                    return try await AntigravityModelsAPI.fetchModels(oauthToken: token, projectID: project, forceRefresh: force)
                case .openRouter(let token, let force):
                    return try await OpenRouterModelsAPI.fetchModels(apiKey: token, forceRefresh: force)
                }
            }, apple: { AppleAI.models }, codex: { OpenAIModelsAPI.fetchModelsOAuth() },
            builtIn: { $0.builtInModels }, enrich: ModelsDevAPI.enrichModels,
            catalog: ModelsDevAPI.fetchModels(forBaseURL:), log: { AppLogger(category: "ProviderConfigStore").info($0) }))
    }
}
