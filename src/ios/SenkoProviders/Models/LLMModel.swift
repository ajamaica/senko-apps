import Foundation

/// Catalog metadata remains lossless; inferred values are exposed separately.
struct LLMModel: Codable, Hashable, Identifiable, Sendable {
    let id: String
    var displayName: String
    let provider: String
    var modalityOverride: ModelModality?
    var contextWindow: Int?
    var maxOutputTokens: Int?
    var supportsReasoning: Bool?
    var interleavedReasoningField: String?
    var reasoningEffortValues: [String]?
    var declaresNoEffortTiers: Bool?
    var effortDeclarationIsAuthoritative: Bool?

    init(id: String, displayName: String, provider: String, modalityOverride: ModelModality? = nil,
         contextWindow: Int? = nil, maxOutputTokens: Int? = nil, supportsReasoning: Bool? = nil,
         interleavedReasoningField: String? = nil, reasoningEffortValues: [String]? = nil,
         declaresNoEffortTiers: Bool? = nil) {
        self.id = id
        self.displayName = displayName
        self.provider = provider
        self.modalityOverride = modalityOverride
        self.contextWindow = contextWindow
        self.maxOutputTokens = maxOutputTokens
        self.supportsReasoning = supportsReasoning
        self.interleavedReasoningField = interleavedReasoningField
        self.reasoningEffortValues = reasoningEffortValues
        self.declaresNoEffortTiers = declaresNoEffortTiers
        self.effortDeclarationIsAuthoritative = nil
    }

    var capabilities: ModelCapabilities {
        let defaultMedia: ModelModality
        let auth: Set<ProviderAuthMethod>
        switch provider {
        case "Anthropic", "OpenAI", "OpenRouter":
            defaultMedia = .vision
            auth = [.apiKey, .oauth]
        case "Google":
            defaultMedia = .fullMultimodal
            auth = [.apiKey, .oauth]
        case "Antigravity":
            defaultMedia = .fullMultimodal
            auth = [.oauth]
        default:
            defaultMedia = .textOnly
            auth = [.apiKey]
        }
        return ModelCapabilities(supportedModalities: modalityOverride ?? defaultMedia, supportedAuth: auth)
    }

    func withModalityOverride(_ modality: ModelModality) -> Self {
        var result = self
        result.modalityOverride = modality
        return result
    }

    func withInferredModality() -> Self {
        let enriched = ModelsDevAPI.enrichModel(self)
        guard enriched.modalityOverride == nil else { return enriched }
        if let dedicated = Self.inferDedicatedVoiceModality(id: enriched.id, displayName: enriched.displayName) {
            return enriched.withModalityOverride(dedicated)
        }
        guard let output = Self.inferOutputModality(id: enriched.id, displayName: enriched.displayName) else { return enriched }
        return enriched.withModalityOverride(enriched.capabilities.supportedModalities.union(output))
    }

    private static func matches(_ needles: [String], in text: String) -> Bool {
        needles.contains { text.contains($0) }
    }

    static func inferDedicatedVoiceModality(id: String, displayName: String) -> ModelModality? {
        let text = (id + " " + displayName).lowercased()
        if matches(["whisper", "transcrib", "speech-to-text", "speech2text", "voice-input", "voice_input", "asr-", "-asr", "asr_", "_asr", "stt-", "-stt", "stt_", "_stt"], in: text) {
            return [.audioInput, .textOutput]
        }
        return matches(["tts", "text-to-speech", "text2speech", "voice-output", "voice_output", "audio-gen"], in: text) ? [.textInput, .audioOutput] : nil
    }

    static func inferOutputModality(id: String, displayName: String) -> ModelModality? {
        let text = (id + " " + displayName).lowercased()
        var media: ModelModality = []
        if matches(["image-gen", "dall-e", "dalle", "imagen", "gpt-5-image", "pro-image", "flash-image", "gpt-5.1-image", "img-gen", "image-output", "img-output"], in: text) { media.insert(.imageOutput) }
        if matches(["tts", "speech", "audio-gen", "gpt-audio", "4o-audio"], in: text) { media.insert(.audioOutput) }
        if matches(["sora", "veo", "video-gen"], in: text) { media.insert(.videoOutput) }
        return media.isEmpty ? nil : media
    }

    var contextWindowTokens: Int {
        if let contextWindow, contextWindow > 0 { return contextWindow }
        let name = id.lowercased()
        if name.contains("claude") {
            return Self.matches(["haiku", "claude-3", "claude-2"], in: name) ? 200_000 : 1_000_000
        }
        if name.contains("gemini") { return name.contains("1.0") ? 32_000 : 1_000_000 }
        let rules: [(String, Int)] = [
            ("gpt-3.5", 16_000), ("gpt-4o", 128_000), ("gpt-4-turbo", 128_000),
            ("gpt-5", 400_000), ("gpt-4", 8_000), ("o3", 200_000),
            ("o4", 200_000), ("codex", 200_000), ("deepseek", 128_000),
            ("grok-2", 131_072), ("grok-3", 131_072), ("grok", 256_000)
        ]
        return rules.first { name.contains($0.0) }?.1 ?? 128_000
    }

    var selectableThinkingLevels: [ThinkingLevel] {
        let declared = Set(reasoningEffortValues ?? [])
        return [ThinkingLevel.low, .medium, .high, .xhigh, .max].filter { declared.contains($0.rawValue) }
    }

    var catalogMaxThinkingLevel: ThinkingLevel {
        if supportsReasoning == false { return .off }
        return selectableThinkingLevels.last ?? ThinkingLevelCatalog.declaredMaxLevel(for: id) ?? .xhigh
    }

    var capabilityPromptFragment: String? {
        let accepted = capabilities.supportedModalities
        let media: [(ModelModality, String)] = [(.imageInput, "images"), (.pdfInput, "PDFs"), (.audioInput, "audio"), (.videoInput, "video")]
        let supported = media.filter { accepted.contains($0.0) }.map(\.1)
        let unsupported = media.filter { !accepted.contains($0.0) }.map(\.1)
        guard !accepted.contains(.fullMultimodal) else { return nil }
        let description = supported.isEmpty ? "This model accepts text input." : "This model can process " + supported.joined(separator: ", ") + " directly."
        return description + " Use shell tools such as ffmpeg to inspect or convert unsupported media: " + unsupported.joined(separator: ", ") + "."
    }

    var agentBehaviorPromptFragment: String? {
        let codingFamilies = ["codex-mini", "gpt-5-codex", "gpt-5.1-codex", "gpt-5.2-codex", "gpt-5.3-codex"]
        if codingFamilies.contains(where: { id.hasPrefix($0) }) {
            return "Carry the user's requested work through implementation and verification. Make reasonable decisions and continue when the task is clear. Ask for confirmation for actions identified as requiring it in the tool instructions; otherwise take the authorized next step."
        }
        return id.lowercased().contains("gemini") ? "Invoke tools through function calls. Tool syntax written as reply text does not execute a tool." : nil
    }
}

func modelDisplayName(from id: String) -> String {
    let spelling = ["gpt": "GPT", "ai": "AI", "api": "API", "oss": "OSS", "glm": "GLM",
                    "openai": "OpenAI", "deepseek": "DeepSeek", "llama": "Llama", "qwen": "Qwen",
                    "mistral": "Mistral", "mixtral": "Mixtral", "chatgpt": "ChatGPT",
                    "vl": "VL", "xl": "XL", "xxl": "XXL", "llm": "LLM", "moe": "MOE",
                    "fp16": "FP16", "bf16": "BF16", "int4": "INT4", "int8": "INT8",
                    "gguf": "GGUF", "sd": "SD", "hd": "HD",
                    "rp": "RP", "sft": "SFT", "rl": "RL", "dpo": "DPO"]
    return id.split { $0 == "-" || $0 == "/" || $0 == " " }.map { token in
        spelling[token.lowercased()] ?? (token.prefix(1).uppercased() + token.dropFirst())
    }.joined(separator: " ")
}
