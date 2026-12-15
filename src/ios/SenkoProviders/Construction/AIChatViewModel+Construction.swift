import Foundation

extension AIChatViewModel {
    func makeAgentProvider(for entry: ModelEntry) async -> AgentProvider {
        #if DEBUG
        if let agentProviderOverride { return agentProviderOverride(entry) }
        #endif
        let provider = await Self.makeAgentProvider(for: entry)
        (provider as? AnthropicAgentProvider)?.extendedCacheTTL = enhancedCacheEnabled
        return provider
    }

    static func makeAgentProvider(for entry: ModelEntry) async -> AgentProvider {
        do {
            let provider = try await LLMProviderFactory.makeProvider(for: entry)
            switch provider {
            case let provider as AnthropicProvider: return AnthropicAgentProvider(provider: provider)
            case let provider as GeminiProvider: return GeminiAgentProvider(provider: provider)
            case let provider as RetiredGoogleProvider: return provider
            case let provider as OpenAIProvider: return OpenAIAgentProvider(provider: provider)
            case let provider as AppleAgentProvider: return provider
            default: break
            }
        } catch {
            AppLogger(category: "ProviderFactory").error("Cannot construct provider for entry \(entry.id): \(error)")
        }
        return AnthropicAgentProvider(provider: AnthropicProvider(apiKey: ""))
    }

    func makeAnthropicProviderForWarmup() -> AnthropicAgentProvider? {
        guard let entry = keepAliveEntry,
              let instance = ProviderConfigStore.shared.instance(for: entry.providerInstanceId),
              instance.providerType == .anthropic else { return nil }
        let provider = AnthropicAgentProvider(provider: LLMProviderFactory.makeAnthropicProvider(instance: instance, model: entry.model))
        provider.extendedCacheTTL = enhancedCacheEnabled
        return provider
    }

    static func makeLLMProvider(for entry: ModelEntry) async throws -> any LLMProvider {
        let instance = ProviderConfigStore.shared.instance(for: entry.providerInstanceId)
        if instance?.providerType != .apple { try await AIDataSharingConsent.require() }
        if entry.providerInstanceId == SenkoManaged.instanceID { return LLMProviderFactory.makeManagedProvider(model: entry.model) }
        guard let instance, instance.providerType != .unsupported else { throw LLMProviderError.noCredentials }
        if instance.providerType == .apple { return AppleAgentProvider(model: entry.model) }

        let userAgent = instance.supportsCustomUserAgent ? instance.effectiveCustomUserAgent : nil
        let key = ProviderKeychainHelper.loadAPIKey(instanceId: instance.id)
        let storedManual = instance.credentialType == .oauth
            ? ProviderKeychainHelper.loadOAuthString(instanceId: instance.id, account: "manual-oauth-token") : nil
        let manual = storedManual.flatMap { $0.isEmpty ? nil : $0 }
        if (instance.providerType != .antigravity && instance.credentialType == .apiKey) || (instance.providerType == .openRouter && manual == nil) {
            guard key != nil else { throw LLMProviderError.noCredentials }
        }
        switch instance.providerType {
        case .anthropic:
            if instance.credentialType == .oauth {
                if let manual, !manual.isEmpty {
                    return AnthropicProvider(manualToken: manual, model: entry.model, basePath: instance.effectiveCustomBaseURL,
                        appendV1Suffix: instance.appendV1Suffix, customUserAgent: userAgent)
                }
                return AnthropicProvider(oauthTokenProvider: { try await ClaudeOAuthManager.shared.validAccessToken(instanceId: instance.id) },
                    model: entry.model, basePath: instance.effectiveCustomBaseURL, appendV1Suffix: instance.appendV1Suffix)
            }
            return AnthropicProvider(apiKey: key ?? "", model: entry.model, basePath: instance.effectiveCustomBaseURL,
                appendV1Suffix: instance.appendV1Suffix, customUserAgent: userAgent)
        case .gemini:
            if instance.credentialType == .oauth, manual == nil || manual?.isEmpty == true {
                let provider = GeminiProvider(oauthTokenProvider: { try await GeminiOAuthManager.shared.validAccessToken(instanceId: instance.id) },
                    model: entry.model, customBasePath: instance.effectiveCustomBaseURL)
                provider.gcpProjectID = GeminiOAuthManager.shared.gcpProjectID(instanceId: instance.id)
                return provider
            }
            return GeminiProvider(apiKey: manual ?? key ?? "", model: entry.model, customBasePath: instance.effectiveCustomBaseURL)
        case .antigravity: return RetiredGoogleProvider(model: entry.model)
        case .openAI, .openAIResponses, .openRouter, .xAI, .kimiCode:
            let provider = try await LLMProviderFactory.makeProvider(for: entry)
            if let openAI = provider as? OpenAIProvider {
                openAI.isAzure = false
                openAI.providerInstanceId = nil
            }
            return provider
        case .apple, .unsupported: throw LLMProviderError.noCredentials
        }
    }
}
