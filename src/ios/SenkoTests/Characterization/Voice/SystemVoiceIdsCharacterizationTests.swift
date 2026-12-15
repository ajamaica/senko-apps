import AVFoundation
import XCTest
@testable import Senko

/// Voice spec §3.6–§3.8, §4.5 / §17.3 G8 (id rules): the System sentinel, the
/// composite ids persisted in model groups, and the vendor template seeds.
@MainActor
final class SystemVoiceIdsCharacterizationTests: XCTestCase {
    private let sentinel = "__builtin_system_speech__"

    func testSentinelAndSyntheticInstance() {
        XCTAssertEqual(SystemVoiceProvider.builtinProviderId, sentinel)
        XCTAssertEqual(VoiceProviderResolver.systemEntryId, sentinel)
        let i = SystemVoiceProvider.providerInstance
        XCTAssertEqual(i.id, sentinel)
        XCTAssertTrue(i.isEnabled)
        XCTAssertEqual(i.createdAt, Date(timeIntervalSince1970: 0))
    }

    func testIsSystemEntryAndSelectedVoice() {
        XCTAssertTrue(VoiceProviderResolver.isSystemEntry(sentinel))
        XCTAssertTrue(VoiceProviderResolver.isSystemEntry(sentinel + "/system-tts"))
        XCTAssertFalse(VoiceProviderResolver.isSystemEntry(sentinel + "x"))
        XCTAssertFalse(VoiceProviderResolver.isSystemEntry(nil))
        XCTAssertFalse(VoiceProviderResolver.isSystemEntry("openai/tts-1"))
        let voice = "com.apple.voice.compact.zh-CN.Tingting"
        XCTAssertEqual(VoiceProviderResolver.selectedSystemVoiceId(sentinel + "/" + voice), voice)
        XCTAssertNil(VoiceProviderResolver.selectedSystemVoiceId(sentinel + "/system-tts"))
        XCTAssertNil(VoiceProviderResolver.selectedSystemVoiceId(sentinel))
        XCTAssertNil(VoiceProviderResolver.selectedSystemVoiceId("other/" + voice))
    }

    private func row(_ id: String) -> [String]? {
        guard let e = SystemVoiceCatalog.entry(forCompositeId: id) else { return nil }
        let m = e.model.modalityOverride ?? []
        return [e.providerInstanceId, e.model.id, e.model.provider,
                m.contains(.audioOutput) ? "out" : (m.contains(.audioInput) ? "in" : "?"),
                e.isHidden ? "hidden" : "visible"]
    }

    func testCompositeIdEntries() {
        XCTAssertEqual(row(sentinel + "/system-tts"), [sentinel, "system-tts", sentinel, "out", "hidden"])
        XCTAssertEqual(row(sentinel + "/output"), [sentinel, "system-tts", sentinel, "out", "hidden"])
        XCTAssertEqual(row(sentinel + "/system-asr-online"), [sentinel, "system-asr-online", sentinel, "in", "hidden"])
        XCTAssertEqual(row(sentinel + "/system-asr-offline"), [sentinel, "system-asr-offline", sentinel, "in", "hidden"])
        for legacy in [sentinel, sentinel + "/system-asr", sentinel + "/input", sentinel + "/whatever"] {
            XCTAssertEqual(row(legacy), [sentinel, "system-asr", sentinel, "in", "hidden"], legacy)
        }
        XCTAssertNil(row("openai/whisper-1"))
        XCTAssertNil(row(sentinel + "suffix"))
    }

    func testSpecificVoiceIdAndNotInstalledLabel() {
        let missing = "com.example.voice.zz-ZZ.Nobody"
        XCTAssertEqual(row(sentinel + "/" + missing), [sentinel, missing, sentinel, "out", "hidden"])
        XCTAssertEqual(SystemVoiceCatalog.entry(forCompositeId: sentinel + "/" + missing)?.model.displayName,
                       "Nobody (zz-ZZ) · not installed")
    }

    func testVoiceRosterRules() {
        let models = SystemVoiceCatalog.ttsModels()
        XCTAssertTrue(models.allSatisfy { $0.provider == sentinel && $0.modalityOverride == [.audioOutput] })
        XCTAssertFalse(models.contains { $0.id.lowercased().contains("eloquence") })
        let novelty = Set(AVSpeechSynthesisVoice.speechVoices().filter { $0.voiceTraits.contains(.isNoveltyVoice) }.map(\.identifier))
        XCTAssertTrue(models.allSatisfy { !novelty.contains($0.id) }, "novelty voices are dropped (iOS 17+ trait rule)")
        XCTAssertTrue(SystemVoiceCatalog.allowedLanguageCodes().isSuperset(of:
            ["de", "en", "es", "fil", "fr", "id", "ja", "ko", "ms", "pl", "pt", "ro", "ru", "th", "tr", "zh"]))
    }

    func testSampleText() {
        XCTAssertEqual(SystemVoiceProvider.sampleText(forLanguage: "zh-CN"), "你好，这是 Senko 的语音测试。")
        XCTAssertEqual(SystemVoiceProvider.sampleText(forLanguage: "ja"), "こんにちは、これは Senko の音声テストです。")
        XCTAssertEqual(SystemVoiceProvider.sampleText(forLanguage: "KO-kr"), "안녕하세요, Senko 음성 테스트입니다.")
        XCTAssertEqual(SystemVoiceProvider.sampleText(forLanguage: nil), "Hi! This is Senko testing this voice.")
        XCTAssertEqual(SystemVoiceProvider.sampleText(forLanguage: "fr"), "Hi! This is Senko testing this voice.")
    }

    func testSystemASRRejectsHeaderOnlyAudioWithoutTouchingSpeech() async {
        // §3.6 crash guard: ≤ 44 bytes never reaches the recognizer.
        do {
            _ = try await SystemVoiceProvider.shared.transcribe(.init(audioData: Data(count: 44)))
            XCTFail("expected an error")
        } catch VoiceProviderError.noAudioData {
        } catch VoiceProviderError.unsupported {
            // Speech authorization is checked first on a test host without permission.
        } catch {
            XCTFail("unexpected \(error)")
        }
    }

    // MARK: Templates (§3.7)

    private func seeds(_ id: String) -> [String] {
        guard let t = VoiceProviderTemplate.all.first(where: { $0.id == id }) else { return ["<missing \(id)>"] }
        return t.mockModels.map { m in
            let mod = m.modalityOverride ?? []
            return m.id + (mod.contains(.audioInput) ? " in" : mod.contains(.audioOutput) ? " out" : " ?")
        }
    }

    func testTemplateCatalog() {
        let rows = VoiceProviderTemplate.all.map { [$0.id, $0.baseURL, $0.appendV1 ? "v1" : "", $0.baseURLMarkers.joined(separator: ",")] }
        XCTAssertEqual(rows, [
            ["elevenlabs", "https://api.elevenlabs.io", "", "elevenlabs"],
            ["deepgram", "https://api.deepgram.com", "", "deepgram"],
            ["azure-tts", "https://eastasia.tts.speech.microsoft.com", "", "tts.speech.microsoft.com"],
            ["minimax", "https://api.minimax.io", "", "minimax"],
            ["alibaba", "https://dashscope.aliyuncs.com/compatible-mode", "v1", "dashscope"],
            ["doubao", "https://openspeech.bytedance.com", "", "openspeech.bytedance,volcano"],
            ["xunfei", "https://iat-api.xfyun.cn", "", "xfyun"],
            ["mimo", "https://api.xiaomimimo.com", "v1", "xiaomimimo"],
        ])
        XCTAssertEqual(VoiceProviderTemplate.all.first { $0.id == "minimax" }?.providerType, .anthropic)
        XCTAssertEqual(VoiceProviderTemplate.template(forBaseURL: "https://API.Deepgram.com/v1")?.id, "deepgram")
        XCTAssertEqual(VoiceProviderTemplate.template(forBaseURL: "https://foo.volcano.example")?.id, "doubao")
        XCTAssertNil(VoiceProviderTemplate.template(forBaseURL: ""))
        XCTAssertNil(VoiceProviderTemplate.template(forBaseURL: "https://api.openai.com"))
    }

    func testTemplateSeedIds() {
        XCTAssertEqual(seeds("elevenlabs"), ["21m00Tcm4TlvDq8ikWAM out", "pNInz6obpgDQGcFmaJgB out",
                                             "EXAVITQu4vr4xnSDxMaL out", "ErXwobaYiN019PkySvjV out"])
        XCTAssertEqual(seeds("deepgram"), ["nova-2 in", "nova-3 in", "aura-asteria-en out", "aura-luna-en out", "aura-orion-en out"])
        XCTAssertEqual(seeds("minimax"), ["speech-2.8-hd out", "speech-2.8-turbo out"])
        XCTAssertEqual(seeds("alibaba"), ["paraformer-realtime-v2 in", "cosyvoice-v2 out"])
        XCTAssertEqual(seeds("doubao"), ["bigmodel in", "zh_female_cancan_uranus_bigtts out", "zh_female_vv_uranus_bigtts out",
                                         "zh_male_liufei_uranus_bigtts out", "zh_male_m191_uranus_bigtts out",
                                         "zh_female_shuangkuaisisi_moon_bigtts out", "zh_female_sajiaonvyou_moon_bigtts out",
                                         "zh_female_gaolengyujie_moon_bigtts out", "multi_female_shuangkuaisisi_moon_bigtts out"])
        XCTAssertEqual(seeds("xunfei"), ["iat in", "xiaoyan out", "aisjiuxu out"])
        XCTAssertEqual(seeds("mimo"), ["mimo-v2.5-asr in", "mimo_default out", "冰糖 out", "茉莉 out", "苏打 out", "白桦 out",
                                       "Mia out", "Chloe out", "Milo out", "Dean out"])
        let azure = seeds("azure-tts")
        let names = ["Xiaoxiao", "Yunxi", "Yunyang", "Xiaoyi", "Xiaochen", "Xiaohan", "Xiaomeng", "Xiaomo", "Xiaorui",
                     "Xiaoshuang", "Xiaoyou", "Xiaozhen", "Yunfeng", "Yunhao", "Yunjian", "Yunxia", "Yunye", "Yunze"]
            .map { "zh-CN-\($0)Neural out" }
            + ["HiuMaan", "WanLung", "HiuGaai"].map { "zh-HK-\($0)Neural out" }
            + ["HsiaoChen", "YunJhe", "HsiaoYu"].map { "zh-TW-\($0)Neural out" }
            + ["Jenny", "Guy", "Aria", "Davis", "Ava", "Andrew", "Emma", "Brian"].map { "en-US-\($0)Neural out" }
            + ["Nanami", "Keita", "Aoi", "Daichi", "Shiori"].map { "ja-JP-\($0)Neural out" }
            + ["SunHi", "InJoon"].map { "ko-KR-\($0)Neural out" }
        XCTAssertEqual(azure, names)
    }
}
