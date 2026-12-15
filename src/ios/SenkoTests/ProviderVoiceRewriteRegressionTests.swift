import XCTest
@testable import Senko

/// Behaviour the stack #1225 rewrites of model metadata, spoken-text cleanup
/// and the model picker configuration must keep.
final class ModelKeywordRegressionTests: XCTestCase {
    private func dedicated(_ id: String) -> ModelModality? {
        LLMModel.inferDedicatedVoiceModality(id: id, displayName: id)
    }

    private func output(_ id: String) -> ModelModality? {
        LLMModel.inferOutputModality(id: id, displayName: id)
    }

    func testVoiceInputNamesAreDedicatedListeningModels() {
        for id in ["acme-voice-input-v1", "acme_voice_input", "whisper-1", "speech2text-large", "my-transcriber"] {
            XCTAssertEqual(dedicated(id), [.audioInput, .textOutput], id)
        }
        for id in ["acme-voice-output", "voice_output_hd", "text2speech-1", "audio-gen-2"] {
            XCTAssertEqual(dedicated(id), [.textInput, .audioOutput], id)
        }
        XCTAssertNil(dedicated("gpt-5"))
    }

    func testImageOutputNames() {
        for id in ["acme-img-output", "gpt-5.1-image", "gpt-5-image-mini", "image-output-xl", "img-gen-2",
                   "gemini-3-pro-image", "gemini-2.5-flash-image", "dall-e-3"] {
            XCTAssertEqual(output(id)?.contains(.imageOutput), true, id)
        }
        XCTAssertNil(output("gpt-5.1"))
    }

    func testAudioAndVideoOutputNames() {
        for id in ["gpt-4o-audio-preview", "gpt-audio-mini", "audio-gen-1", "speech-2.8-hd"] {
            XCTAssertEqual(output(id)?.contains(.audioOutput), true, id)
        }
        XCTAssertEqual(output("video-gen-1"), .videoOutput)
        XCTAssertNil(output("gpt-4o"))
    }

    func testDisplayNameCapitals() {
        XCTAssertEqual(modelDisplayName(from: "llama-3-dpo-gguf"), "Llama 3 DPO GGUF")
        XCTAssertEqual(modelDisplayName(from: "mistral-rp-sft-rl"), "Mistral RP SFT RL")
        XCTAssertEqual(modelDisplayName(from: "qwen-vl-xl-int8"), "Qwen VL XL INT8")
    }
}
@MainActor
final class ModelPickerConfigurationRegressionTests: XCTestCase {
    private func group(_ id: String, _ members: [String]) -> ModelGroup {
        ModelGroup(id: id, name: id, memberEntryIds: members)
    }

    func testGroupScopeDerivesThePreferredModality() {
        var config = ProviderConfigStore.shared.config
        config.modelGroups += [group("t-listen", []), group("t-speak", []), group("t-see", []), group("t-plain", [])]
        config.voiceInputGroupId = "t-listen"
        config.voiceOutputGroupId = "t-speak"
        config.visionGroupId = "t-see"
        let swap = SharedProviderConfigSwap(config)
        defer { swap.restore() }

        func preference(_ id: String?) -> [ModelModality]? {
            ModelPickerConfig(groupScope: .single(id)).effectivePreferModality
        }
        XCTAssertEqual(preference("t-listen"), [.audioInput])
        XCTAssertEqual(preference("t-speak"), [.audioOutput])
        XCTAssertEqual(preference("t-see"), [.imageInput])
        XCTAssertNil(preference("t-plain"))
        XCTAssertNil(preference(nil))
        XCTAssertEqual(ModelPickerConfig(explicitPreferModality: [.pdfInput], groupScope: .single("t-see")).effectivePreferModality,
                       [.pdfInput])
    }

    func testAgentLoopPickerHidesModelsAlreadyInALoopGroup() {
        var config = ProviderConfigStore.shared.config
        config.modelGroups += [group("t-loop", ["p/in-group-1", "p/in-group-2"]), group("t-other", ["p/elsewhere"])]
        config.agentLoopModelEntryIds = ["p/direct"]
        config.agentLoopGroupIds = ["t-loop"]
        let swap = SharedProviderConfigSwap(config)
        defer { swap.restore() }

        let present = ModelPickerConfig.agentLoopAddModels().existingIds?() ?? []
        XCTAssertEqual(present, ["p/direct", "p/in-group-1", "p/in-group-2"])
    }

    func testChoosingAVoiceOutputModelForgetsThePlayersLastModel() {
        let selection = VoiceSelectionStore.shared
        let player = VoiceOutputPlayer.shared
        let savedOutput = selection.outputEntryId, savedLabel = player.activeModelLabel
        defer { selection.outputEntryId = savedOutput; player.activeModelLabel = savedLabel }

        let picker = ModelPickerConfig.voiceOutput()
        let entry = ModelEntry(providerInstanceId: "t-provider",
                               model: LLMModel(id: "t-tts", displayName: "T", provider: "OpenAI", modalityOverride: .audioOutput))

        player.activeModelLabel = "previous"
        picker.onSelect?(entry)
        XCTAssertEqual(selection.outputEntryId, entry.id)
        XCTAssertNil(player.activeModelLabel)

        // A group with nothing resolvable still clears it.
        player.activeModelLabel = "previous"
        picker.onSelectGroup?(group("t-empty", []))
        XCTAssertNil(player.activeModelLabel)
        XCTAssertEqual(selection.outputEntryId, entry.id)
    }

    func testChoosingAVoiceInputModelLeavesThePlayerAlone() {
        let selection = VoiceSelectionStore.shared
        let player = VoiceOutputPlayer.shared
        let savedInput = selection.inputEntryId, savedLabel = player.activeModelLabel
        defer { selection.inputEntryId = savedInput; player.activeModelLabel = savedLabel }

        let entry = ModelEntry(providerInstanceId: "t-provider",
                               model: LLMModel(id: "t-asr", displayName: "T", provider: "OpenAI", modalityOverride: .audioInput))
        player.activeModelLabel = "previous"
        ModelPickerConfig.voiceInput().onSelect?(entry)
        XCTAssertEqual(selection.inputEntryId, entry.id)
        XCTAssertEqual(player.activeModelLabel, "previous")
    }
}
