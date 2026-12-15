import Foundation

/// Provider selection is pure; credential access and construction occur at the boundary.
enum VoiceProviderFactory {
    enum HTTPProvider: String { case openAI, groq, alibaba, miniMax, mimo, elevenLabs, azure, deepgram, xai, openRouter, gemini }
    enum Selection: Equatable {
        case system, managed
        case http(HTTPProvider, id: String, baseURL: String, key: String?)
        case doubao(id: String, key: String?)
        case xunfei(id: String, appID: String, key: String, secret: String)
    }
    static func selection(for instance: ProviderInstance, loadAPIKey: (String) -> String?) -> Selection? {
        let id = instance.id
        if id == SystemVoiceProvider.builtinProviderId { return .system }
        if id == SenkoManaged.instanceID { return .managed }
        let key = loadAPIKey(id)
        let base = instance.effectiveCustomBaseURL ?? ""
        let lower = base.lowercased()
        func http(_ vendor: HTTPProvider, fallback: String) -> Selection {
            .http(vendor, id: id, baseURL: base.isEmpty ? fallback : base, key: key)
        }
        switch instance.providerType {
        case .openAI, .openAIResponses:
            let vendors: [(String, HTTPProvider)] = [("groq.com", .groq), ("dashscope", .alibaba), ("minimax", .miniMax)]
            for (marker, vendor) in vendors where lower.contains(marker) { return http(vendor, fallback: "") }
            if lower.contains("openspeech.bytedance") || lower.contains("volcano") { return .doubao(id: id, key: key) }
            if lower.contains("xfyun") {
                let parts = (key ?? "").components(separatedBy: ";").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
                guard parts.count >= 3 else { return nil }
                return .xunfei(id: id, appID: parts[0], key: parts[1], secret: parts[2])
            }
            for (marker, vendor) in [("xiaomimimo", HTTPProvider.mimo), ("elevenlabs", .elevenLabs)] where lower.contains(marker) {
                return http(vendor, fallback: "")
            }
            if lower.contains("tts.speech.microsoft.com") {
                let suffix = "/cognitiveservices"
                return .http(.azure, id: id, baseURL: base.hasSuffix(suffix) ? String(base.dropLast(suffix.count)) : base, key: key)
            }
            if lower.contains("deepgram") { return http(.deepgram, fallback: "") }
            return http(.openAI, fallback: "https://api.openai.com")
        case .anthropic: return lower.contains("minimax") ? http(.miniMax, fallback: "") : nil
        case .xAI: return http(.xai, fallback: "https://api.x.ai")
        case .openRouter: return http(.openRouter, fallback: "https://openrouter.ai/api")
        case .gemini: return http(.gemini, fallback: "https://generativelanguage.googleapis.com/v1beta")
        default: return nil
        }
    }
    @MainActor static func make(for instance: ProviderInstance) -> (any VoiceProviderCapable)? {
        guard let choice = selection(for: instance, loadAPIKey: {
            ProviderKeychainHelper.loadAPIKey(instanceId: $0, caller: "VoiceProviderFactory")
        }) else { return nil }
        switch choice {
        case .system: return SystemVoiceProvider.shared
        case .managed: return SenkoManagedVoiceProvider()
        case .doubao(let id, let key): return DoubaoVoiceProvider(providerId: id, apiKey: key)
        case .xunfei(let id, let app, let key, let secret): return XunfeiVoiceProvider(providerId: id, appId: app, apiKey: key, apiSecret: secret)
        case .http(let vendor, let id, let base, let key):
            switch vendor {
            case .openAI: return VoiceProvider(providerId: id, baseURL: base, apiKey: key)
            case .groq: return GroqVoiceProvider(providerId: id, baseURL: base, apiKey: key)
            case .alibaba: return AlibabaVoiceProvider(providerId: id, baseURL: base, apiKey: key)
            case .miniMax: return MiniMaxVoiceProvider(providerId: id, baseURL: base, apiKey: key)
            case .mimo: return MimoVoiceProvider(providerId: id, baseURL: base, apiKey: key)
            case .elevenLabs: return ElevenLabsVoiceProvider(providerId: id, baseURL: base, apiKey: key)
            case .azure: return AzureTTSVoiceProvider(providerId: id, baseURL: base, apiKey: key)
            case .deepgram: return DeepgramVoiceProvider(providerId: id, baseURL: base, apiKey: key)
            case .xai: return XAIVoiceProvider(providerId: id, baseURL: base, apiKey: key)
            case .openRouter: return OpenRouterVoiceProvider(providerId: id, baseURL: base, apiKey: key)
            case .gemini: return GeminiVoiceProvider(providerId: id, baseURL: base, apiKey: key)
            }
        }
    }
}
