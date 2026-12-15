import SwiftUI

/// Seed IDs are persisted model identities, so their order and spelling remain stable.
struct VoiceProviderTemplate: Identifiable {
    let id: String
    let name: String
    let providerType: ProviderType
    let baseURL: String
    let appendV1: Bool
    let capability: String
    let baseURLMarkers: [String]
    let mockModels: [LLMModel]
    let symbol: String
    let tint: Color
    let note: String?

    static func template(forBaseURL baseURL: String?) -> VoiceProviderTemplate? {
        guard let address = baseURL?.lowercased(), !address.isEmpty else { return nil }
        return all.first { template in template.baseURLMarkers.contains(where: address.contains) }
    }

    static func mockEntries(for instance: ProviderInstance) -> [ModelEntry] {
        guard let template = template(forBaseURL: instance.effectiveCustomBaseURL) else { return [] }
        return template.mockModels.map { ModelEntry(providerInstanceId: instance.id, model: $0) }
    }

    private static func seed(_ provider: String, _ id: String, _ name: String, input: Bool = false) -> LLMModel {
        LLMModel(id: id, displayName: name, provider: provider, modalityOverride: input ? .audioInput : .audioOutput)
    }

    private static func catalog(_ id: String, name: String, type: ProviderType = .openAI, url: String,
                                appendV1: Bool = false, markers: [String], models: [LLMModel],
                                symbol: String, tint: Color, note: String? = nil) -> VoiceProviderTemplate {
        let hasInput = models.contains { $0.modalityOverride == .audioInput }
        return VoiceProviderTemplate(id: id, name: name, providerType: type, baseURL: url, appendV1: appendV1,
            capability: hasInput ? AppLocalized("Speech to Text") + " + " + AppLocalized("Speech output") : AppLocalized("Speech output"), baseURLMarkers: markers,
            mockModels: models, symbol: symbol, tint: tint, note: note)
    }

    private static var azureVoices: [LLMModel] {
        let regions: [(String, [String])] = [
            ("zh-CN", ["Xiaoxiao", "Yunxi", "Yunyang", "Xiaoyi", "Xiaochen", "Xiaohan", "Xiaomeng", "Xiaomo", "Xiaorui", "Xiaoshuang", "Xiaoyou", "Xiaozhen", "Yunfeng", "Yunhao", "Yunjian", "Yunxia", "Yunye", "Yunze"]),
            ("zh-HK", ["HiuMaan", "WanLung", "HiuGaai"]), ("zh-TW", ["HsiaoChen", "YunJhe", "HsiaoYu"]),
            ("en-US", ["Jenny", "Guy", "Aria", "Davis", "Ava", "Andrew", "Emma", "Brian"]),
            ("ja-JP", ["Nanami", "Keita", "Aoi", "Daichi", "Shiori"]), ("ko-KR", ["SunHi", "InJoon"])
        ]
        return regions.flatMap { language, names in
            names.map { seed("azure-tts", "\(language)-\($0)Neural", "\($0) · \(language)") }
        }
    }

    static let all: [VoiceProviderTemplate] = [
        catalog("elevenlabs", name: "ElevenLabs", url: "https://api.elevenlabs.io", markers: ["elevenlabs"], models: [
            seed("elevenlabs", "21m00Tcm4TlvDq8ikWAM", "Rachel"), seed("elevenlabs", "pNInz6obpgDQGcFmaJgB", "Adam"),
            seed("elevenlabs", "EXAVITQu4vr4xnSDxMaL", "Sarah"), seed("elevenlabs", "ErXwobaYiN019PkySvjV", "Antoni")
        ], symbol: "waveform", tint: .black),
        catalog("deepgram", name: "Deepgram", url: "https://api.deepgram.com", markers: ["deepgram"], models: [
            seed("deepgram", "nova-2", "Nova 2", input: true), seed("deepgram", "nova-3", "Nova 3", input: true),
            seed("deepgram", "aura-asteria-en", "Asteria · English"), seed("deepgram", "aura-luna-en", "Luna · English"),
            seed("deepgram", "aura-orion-en", "Orion · English")
        ], symbol: "mic.and.signal.meter", tint: .green),
        catalog("azure-tts", name: "Azure Speech", url: "https://eastasia.tts.speech.microsoft.com", markers: ["tts.speech.microsoft.com"],
                models: azureVoices, symbol: "cloud", tint: .blue, note: AppLocalized("Use your Azure region's speech URL.")),
        catalog("minimax", name: "MiniMax", type: .anthropic, url: "https://api.minimax.io", markers: ["minimax"], models: [
            seed("minimax", "speech-2.8-hd", "Speech 2.8 HD"), seed("minimax", "speech-2.8-turbo", "Speech 2.8 Turbo")
        ], symbol: "waveform", tint: .pink),
        catalog("alibaba", name: AppLocalized("Alibaba Bailian"), url: "https://dashscope.aliyuncs.com/compatible-mode", appendV1: true, markers: ["dashscope"], models: [
            seed("alibaba", "paraformer-realtime-v2", "Paraformer Realtime v2", input: true), seed("alibaba", "cosyvoice-v2", "CosyVoice v2")
        ], symbol: "mic.and.signal.meter", tint: .orange),
        catalog("doubao", name: AppLocalized("Doubao (Volcano)"), url: "https://openspeech.bytedance.com", markers: ["openspeech.bytedance", "volcano"], models: [
            seed("doubao", "bigmodel", "Speech recognition", input: true),
            seed("doubao", "zh_female_cancan_uranus_bigtts", "Cancan · Chinese"),
            seed("doubao", "zh_female_vv_uranus_bigtts", "Vivi · Chinese"),
            seed("doubao", "zh_male_liufei_uranus_bigtts", "Liufei · Chinese"),
            seed("doubao", "zh_male_m191_uranus_bigtts", "M191 · Chinese"),
            seed("doubao", "zh_female_shuangkuaisisi_moon_bigtts", "Shuangkuai Sisi · Chinese"),
            seed("doubao", "zh_female_sajiaonvyou_moon_bigtts", "Sajiao Nüyou · Chinese"),
            seed("doubao", "zh_female_gaolengyujie_moon_bigtts", "Gaoleng Yujie · Chinese"),
            seed("doubao", "multi_female_shuangkuaisisi_moon_bigtts", "Shuangkuai Sisi · Multilingual")
        ], symbol: "mic.and.signal.meter", tint: .blue, note: AppLocalized("Use a Volcano speech API key.")),
        catalog("xunfei", name: AppLocalized("iFlytek (Xunfei)"), url: "https://iat-api.xfyun.cn", markers: ["xfyun"], models: [
            seed("xunfei", "iat", "Speech recognition", input: true), seed("xunfei", "xiaoyan", "Xiaoyan"), seed("xunfei", "aisjiuxu", "Aisjiuxu")
        ], symbol: "mic", tint: .indigo, note: AppLocalized("Credentials: appId;apiKey;apiSecret")),
        catalog("mimo", name: AppLocalized("Xiaomi MiMo"), url: "https://api.xiaomimimo.com", appendV1: true, markers: ["xiaomimimo"], models: [
            seed("mimo", "mimo-v2.5-asr", "MiMo v2.5 recognition", input: true), seed("mimo", "mimo_default", "MiMo default"),
            seed("mimo", "冰糖", "冰糖"), seed("mimo", "茉莉", "茉莉"), seed("mimo", "苏打", "苏打"), seed("mimo", "白桦", "白桦"),
            seed("mimo", "Mia", "Mia"), seed("mimo", "Chloe", "Chloe"), seed("mimo", "Milo", "Milo"), seed("mimo", "Dean", "Dean")
        ], symbol: "mic.and.signal.meter", tint: .orange)
    ]
}
