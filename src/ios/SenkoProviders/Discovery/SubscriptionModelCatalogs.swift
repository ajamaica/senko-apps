import Foundation

enum XAIModelsAPI {
    static let allModels: [LLMModel] = [
        ("grok-4.5", "Grok 4.5"), ("grok-4.3", "Grok 4.3"),
        ("grok-4.20-0309-reasoning", "Grok 4.20 Reasoning"),
        ("grok-4.20-0309-non-reasoning", "Grok 4.20"),
        ("grok-4.20-multi-agent-0309", "Grok 4.20 Multi-Agent"),
        ("grok-build-0.1", "Grok Build 0.1"), ("grok-3-mini", "Grok 3 Mini"),
        ("grok-3-mini-fast", "Grok 3 Mini Fast"), ("grok-composer-2.5-fast", "Grok Composer 2.5 Fast"),
        ("grok-4-fast", "Grok 4 Fast"), ("grok-4-fast-non-reasoning", "Grok 4 Fast (Non-Reasoning)"),
        ("grok-code-fast-1", "Grok Code Fast 1")
    ].map { LLMModel(id: $0.0, displayName: $0.1, provider: "xAI") }
}

enum KimiModelsAPI {
    static let defaultModelId = "kimi-k3"
    static let allModels = [LLMModel(id: defaultModelId, displayName: "Kimi K3", provider: "Kimi"),
                            LLMModel(id: "kimi-k2", displayName: "Kimi K2", provider: "Kimi")]
}
