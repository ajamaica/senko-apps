import Foundation

// Raw values and case order are persisted contracts and settings-list ordering.
enum ProviderType: String, Codable, CaseIterable, Identifiable {
    case apple, openAI, anthropic, gemini, antigravity, openRouter, openAIResponses, xAI, kimiCode, unsupported

    var id: String { rawValue }
    var isUnsupported: Bool { self == .unsupported }

    var displayName: String {
        switch self {
        case .apple: "Apple Intelligence"
        case .openAI: "OpenAI"
        case .anthropic: "Anthropic"
        case .gemini: "Google Gemini"
        case .antigravity: "Antigravity"
        case .openRouter: "OpenRouter"
        case .openAIResponses: "Responses API (v3)"
        case .xAI: "xAI (Grok)"
        case .kimiCode: "Kimi Code"
        case .unsupported: "Unsupported"
        }
    }

    var builtInModels: [LLMModel] {
        switch self {
        case .apple: AppleAI.models
        case .openAI, .openAIResponses: LLMModel.allOpenAI
        case .anthropic: LLMModel.allAnthropic
        case .gemini: LLMModel.allGemini
        case .antigravity: LLMModel.allAntigravity
        case .openRouter: LLMModel.allOpenRouter
        case .xAI: XAIModelsAPI.allModels
        case .kimiCode: KimiModelsAPI.allModels
        case .unsupported: []
        }
    }

    var defaultModality: ModelModality {
        switch self {
        case .apple: .textOnly
        case .gemini, .antigravity: .fullMultimodal
        default: .vision
        }
    }
}

enum ProviderCredential: String, Codable, CaseIterable {
    case apiKey, oauth
}

enum ImageEndpointMode: String, Codable, CaseIterable {
    case auto
    case imagesGenerations = "images_generations"
    case chatCompletions = "chat_completions"
}
