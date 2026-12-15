import Foundation

@MainActor enum LLMProviderFactory {
    enum FactoryError: Error { case noInstance, noCredentials, voiceOnlyProvider }

    static func makeProvider(for entry: ModelEntry) async throws -> any LLMProvider {
        if entry.providerInstanceId == SenkoManaged.instanceID { return makeManagedProvider(model: entry.model) }
        guard let instance = ProviderConfigStore.shared.instance(for: entry.providerInstanceId) else { throw FactoryError.noInstance }
        switch instance.providerType {
        case .anthropic: return makeAnthropicProvider(instance: instance, model: entry.model)
        case .gemini: return await makeGeminiProvider(instance: instance, model: entry.model)
        case .openAI: return makeOpenAIProvider(instance: instance, model: entry.model)
        case .openAIResponses: return makeOpenAIResponsesProvider(instance: instance, model: entry.model)
        case .openRouter: return makeOpenRouterProvider(instance: instance, model: entry.model)
        case .xAI: return makeXAIProvider(instance: instance, model: entry.model)
        case .kimiCode: return makeKimiProvider(instance: instance, model: entry.model)
        case .antigravity: return RetiredGoogleProvider(model: entry.model)
        case .apple: return AppleAgentProvider(model: entry.model)
        case .unsupported: throw FactoryError.voiceOnlyProvider
        }
    }

    static func applyAzure(_ provider: OpenAIProvider, instance: ProviderInstance) -> OpenAIProvider {
        provider.isAzure = instance.azureMode
        return provider
    }
    static func applyCustomUserAgent(_ provider: OpenAIProvider, instance: ProviderInstance) -> OpenAIProvider {
        guard !provider.isOAuth else { return provider }
        if instance.supportsCustomUserAgent, let value = instance.effectiveCustomUserAgent {
            provider.extraHeaders["User-Agent"] = value
        } else if provider.extraHeaders["User-Agent"] == nil {
            provider.extraHeaders["User-Agent"] = SenkoUserAgent.default
        }
        return provider
    }

    static func makeAnthropicProvider(instance: ProviderInstance, model: LLMModel) -> AnthropicProvider {
        let base = instance.effectiveCustomBaseURL
        let userAgent = instance.supportsCustomUserAgent ? instance.effectiveCustomUserAgent : nil
        if instance.credentialType == .oauth {
            if let manual = manualToken(instance) {
                return AnthropicProvider(manualToken: manual, model: model, basePath: base,
                    appendV1Suffix: instance.appendV1Suffix, customUserAgent: userAgent)
            }
            return AnthropicProvider(oauthTokenProvider: { try await ClaudeOAuthManager.shared.validAccessToken(instanceId: instance.id) },
                model: model, basePath: base, appendV1Suffix: instance.appendV1Suffix)
        }
        return AnthropicProvider(apiKey: key(instance), model: model, basePath: base,
            appendV1Suffix: instance.appendV1Suffix, customUserAgent: userAgent ?? SenkoUserAgent.default)
    }

    static func makeGeminiProvider(instance: ProviderInstance, model: LLMModel) async -> GeminiProvider {
        if instance.credentialType == .oauth, manualToken(instance) == nil {
            let manager = GeminiOAuthManager.shared
            if manager.gcpProjectID(instanceId: instance.id) == nil { await manager.discoverProjectIfNeeded(instanceId: instance.id) }
            let provider = GeminiProvider(oauthTokenProvider: { try await manager.validAccessToken(instanceId: instance.id) },
                model: model, customBasePath: instance.effectiveCustomBaseURL)
            provider.gcpProjectID = manager.gcpProjectID(instanceId: instance.id)
            return provider
        }
        return GeminiProvider(apiKey: manualToken(instance) ?? key(instance), model: model, customBasePath: instance.effectiveCustomBaseURL)
    }

    static func makeManagedProvider(model: LLMModel) -> OpenAIProvider {
        let provider = OpenAIProvider(apiKey: "", model: model, customBaseURL: SenkoManaged.baseURL?.absoluteString)
        provider.managedMaxOutputTokens = SenkoManaged.outputTokenLimit
        provider.managedTokenProvider = { try await SenkoSessionStore.shared.accessToken() }
        return provider
    }

    static func makeOpenAIProvider(instance: ProviderInstance, model: LLMModel) -> OpenAIProvider {
        if instance.id == SenkoManaged.instanceID { return makeManagedProvider(model: model) }
        if instance.credentialType == .oauth, manualToken(instance) == nil {
            let provider = OpenAIProvider(oauthTokenProvider: { try await CodexOAuthManager.shared.validAccessToken(instanceId: instance.id) }, model: model)
            provider.codexAccountId = CodexOAuthManager.shared.accountId(instanceId: instance.id)
            return provider
        }
        let provider = OpenAIProvider(apiKey: manualToken(instance) ?? key(instance), model: model,
            customBaseURL: instance.effectiveCustomBaseURL, appendV1Suffix: instance.appendV1Suffix)
        if instance.effectiveCustomBaseURL?.lowercased().contains("mistral.ai") == true {
            provider.useOpenRouterCompat = true
            provider.isMistral = true
        }
        provider.providerInstanceId = instance.id
        _ = applyCustomUserAgent(provider, instance: instance)
        if instance.credentialType == .apiKey { _ = applyAzure(provider, instance: instance) }
        return provider
    }

    static func makeOpenAIResponsesProvider(instance: ProviderInstance, model: LLMModel) -> OpenAIProvider {
        let provider: OpenAIProvider
        if instance.credentialType == .oauth, manualToken(instance) == nil {
            provider = OpenAIProvider(oauthTokenProvider: { try await CodexOAuthManager.shared.validAccessToken(instanceId: instance.id) }, model: model)
            provider.customBaseURL = instance.effectiveCustomBaseURL
            provider.appendV1Suffix = instance.appendV1Suffix
            provider.codexAccountId = CodexOAuthManager.shared.accountId(instanceId: instance.id)
        } else {
            provider = OpenAIProvider(apiKey: manualToken(instance) ?? key(instance), model: model,
                customBaseURL: instance.effectiveCustomBaseURL, appendV1Suffix: instance.appendV1Suffix)
            _ = applyCustomUserAgent(provider, instance: instance)
            if instance.credentialType == .apiKey { _ = applyAzure(provider, instance: instance) }
        }
        provider.forceResponsesAPI = true
        return provider
    }

    static func makeOpenRouterProvider(instance: ProviderInstance, model: LLMModel) -> OpenAIProvider {
        let base = instance.effectiveCustomBaseURL
        let provider = OpenAIProvider(apiKey: manualToken(instance) ?? key(instance), model: model,
            customBaseURL: base ?? "https://openrouter.ai/api", appendV1Suffix: base == nil)
        provider.extraHeaders = ["HTTP-Referer": "https://senko.computer", "X-Title": "Senko App"]
        provider.useOpenRouterCompat = true
        return applyCustomUserAgent(provider, instance: instance)
    }

    static func makeXAIProvider(instance: ProviderInstance, model: LLMModel) -> OpenAIProvider {
        let base = instance.effectiveCustomBaseURL
        let provider: OpenAIProvider
        if instance.credentialType == .oauth, manualToken(instance) == nil {
            provider = OpenAIProvider(oauthTokenProvider: { try await XAIOAuthManager.shared.validAccessToken(instanceId: instance.id) }, model: model)
            provider.customBaseURL = base ?? "https://api.x.ai/v1"
            provider.appendV1Suffix = base == nil ? false : instance.appendV1Suffix
        } else {
            provider = OpenAIProvider(apiKey: manualToken(instance) ?? key(instance), model: model,
                customBaseURL: base ?? "https://api.x.ai/v1", appendV1Suffix: base == nil ? false : instance.appendV1Suffix)
        }
        return applyCustomUserAgent(provider, instance: instance)
    }

    static func makeKimiProvider(instance: ProviderInstance, model: LLMModel) -> OpenAIProvider {
        let base = instance.effectiveCustomBaseURL
        let provider: OpenAIProvider
        if instance.credentialType == .oauth {
            provider = OpenAIProvider(oauthTokenProvider: { try await KimiOAuthManager.shared.validAccessToken(instanceId: instance.id) }, model: model)
            provider.customBaseURL = base ?? "https://api.kimi.com/coding"
            provider.appendV1Suffix = base == nil ? true : instance.appendV1Suffix
        } else {
            provider = OpenAIProvider(apiKey: key(instance), model: model,
                customBaseURL: base ?? "https://api.kimi.com/coding", appendV1Suffix: base == nil ? true : instance.appendV1Suffix)
        }
        return applyCustomUserAgent(provider, instance: instance)
    }

    private static func key(_ instance: ProviderInstance) -> String {
        ProviderKeychainHelper.loadAPIKey(instanceId: instance.id) ?? ""
    }
    private static func manualToken(_ instance: ProviderInstance) -> String? {
        guard instance.credentialType == .oauth,
              let token = ProviderKeychainHelper.loadOAuthString(instanceId: instance.id, account: "manual-oauth-token"),
              !token.isEmpty else { return nil }
        return token
    }
}
