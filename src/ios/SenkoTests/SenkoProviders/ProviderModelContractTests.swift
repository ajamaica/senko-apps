import Foundation
import XCTest
@testable import Senko

final class ProviderModelContractTests: XCTestCase {
    func testBuiltInCatalogsRetainTheirPersistedMetadataAndOrder() throws {
        let catalogs = ["allAnthropic": LLMModel.allAnthropic, "allGemini": LLMModel.allGemini,
            "allAntigravity": LLMModel.allAntigravity, "allOpenAI": LLMModel.allOpenAI,
            "allOpenAICodexOAuth": LLMModel.allOpenAICodexOAuth, "allOpenRouter": LLMModel.allOpenRouter]
        let expected = #"""
{"allAnthropic":[{"contextWindow":1000000,"displayName":"Claude Fable 5","id":"claude-fable-5","maxOutputTokens":128000,"provider":"Anthropic"},{"contextWindow":1000000,"displayName":"Claude Opus 5","id":"claude-opus-5","maxOutputTokens":128000,"provider":"Anthropic"},{"contextWindow":1000000,"displayName":"Claude Opus 4.8","id":"claude-opus-4-8","maxOutputTokens":128000,"provider":"Anthropic"},{"contextWindow":1000000,"displayName":"Claude Opus 4.6","id":"claude-opus-4-6","maxOutputTokens":128000,"provider":"Anthropic"},{"contextWindow":1000000,"displayName":"Claude Sonnet 5","id":"claude-sonnet-5","maxOutputTokens":64000,"provider":"Anthropic"},{"contextWindow":1000000,"displayName":"Claude Sonnet 4.6","id":"claude-sonnet-4-6","maxOutputTokens":64000,"provider":"Anthropic"},{"contextWindow":200000,"displayName":"Claude Haiku 4.5","id":"claude-haiku-4-5","maxOutputTokens":64000,"provider":"Anthropic"}],"allAntigravity":[{"displayName":"Gemini 3.1 Pro (High)","id":"gemini-3.1-pro-high","provider":"Antigravity"},{"displayName":"Gemini 3.1 Pro (Low)","id":"gemini-3.1-pro-low","provider":"Antigravity"},{"displayName":"Gemini 3 Pro (High)","id":"gemini-3-pro-high","provider":"Antigravity"},{"displayName":"Gemini 3 Pro (Low)","id":"gemini-3-pro-low","provider":"Antigravity"},{"displayName":"Gemini 3 Pro (Image)","id":"gemini-3-pro-image","provider":"Antigravity"},{"displayName":"Gemini 3 Flash","id":"gemini-3-flash","provider":"Antigravity"},{"displayName":"Claude Opus 4.6 Thinking","id":"claude-opus-4-6-thinking","provider":"Antigravity"},{"displayName":"Claude Sonnet 4.6","id":"claude-sonnet-4-6","provider":"Antigravity"},{"displayName":"Claude Sonnet 4.5 Thinking","id":"claude-sonnet-4-5-thinking","provider":"Antigravity"},{"displayName":"Claude Sonnet 4.5","id":"claude-sonnet-4-5","provider":"Antigravity"}],"allGemini":[{"displayName":"Gemini 3.1 Pro (Preview)","id":"gemini-3.1-pro-preview","provider":"Google"},{"displayName":"Gemini 3 Pro (Preview)","id":"gemini-3-pro-preview","provider":"Google"},{"displayName":"Gemini 3 Flash (Preview)","id":"gemini-3-flash-preview","provider":"Google"},{"displayName":"Gemini 2.5 Pro","id":"gemini-2.5-pro","provider":"Google"},{"displayName":"Gemini 2.5 Flash","id":"gemini-2.5-flash","provider":"Google"},{"displayName":"Gemini 2.5 Flash Lite","id":"gemini-2.5-flash-lite","provider":"Google"}],"allOpenAI":[{"displayName":"GPT-5.4","id":"gpt-5.4","provider":"OpenAI"},{"displayName":"GPT-5.2","id":"gpt-5.2","provider":"OpenAI"},{"displayName":"GPT-5","id":"gpt-5","provider":"OpenAI"},{"displayName":"GPT-4.1","id":"gpt-4.1","provider":"OpenAI"},{"displayName":"GPT-4o","id":"gpt-4o","provider":"OpenAI"},{"displayName":"GPT-4o Mini","id":"gpt-4o-mini","provider":"OpenAI"},{"displayName":"o3","id":"o3","provider":"OpenAI"},{"displayName":"o4 Mini","id":"o4-mini","provider":"OpenAI"},{"displayName":"Codex Mini","id":"codex-mini-latest","provider":"OpenAI"}],"allOpenAICodexOAuth":[{"displayName":"GPT-5.6 Sol","id":"gpt-5.6-sol","provider":"OpenAI"},{"displayName":"GPT-5.6 Terra","id":"gpt-5.6-terra","provider":"OpenAI"},{"displayName":"GPT-5.6 Luna","id":"gpt-5.6-luna","provider":"OpenAI"},{"displayName":"GPT-5.5","id":"gpt-5.5","provider":"OpenAI"},{"displayName":"GPT-5.4","id":"gpt-5.4","provider":"OpenAI"},{"displayName":"GPT-5.4 Mini","id":"gpt-5.4-mini","provider":"OpenAI"},{"displayName":"GPT Image 2","id":"gpt-image-2","modalityOverride":69,"provider":"OpenAI"}],"allOpenRouter":[{"displayName":"Claude Sonnet 4","id":"anthropic/claude-sonnet-4","provider":"OpenRouter"},{"displayName":"Gemini 2.5 Flash","id":"google/gemini-2.5-flash","provider":"OpenRouter"},{"displayName":"GPT-4o","id":"openai/gpt-4o","provider":"OpenRouter"},{"displayName":"Llama 4 Maverick","id":"meta-llama/llama-4-maverick","provider":"OpenRouter"}]}
"""#
        let actual = try JSONSerialization.jsonObject(with: JSONEncoder().encode(catalogs)) as! NSDictionary
        let golden = try JSONSerialization.jsonObject(with: Data(expected.utf8)) as! NSDictionary
        XCTAssertEqual(actual, golden)
        XCTAssertEqual(LLMModel.allModels, LLMModel.allAnthropic + LLMModel.allGemini + LLMModel.allOpenAI + LLMModel.allAntigravity + LLMModel.allOpenRouter)
    }

    func testCapabilityCaseSensitivityAndModalityProjection() throws {
        XCTAssertEqual(ModelModality.allInputs.rawValue, 61)
        XCTAssertEqual(ModelModality.allOutputs.rawValue, 450)
        XCTAssertEqual(ModelModality.fullMultimodal.rawValue, 63)
        for (provider, expected) in [("Anthropic", 15), ("anthropic", 3), ("Google", 63), ("Gemini", 3), ("OpenAI", 15), ("openai", 3), ("Antigravity", 63), ("OpenRouter", 15), ("xAI", 3)] {
            let model = LLMModel(id: "m", displayName: "M", provider: provider)
            XCTAssertEqual(model.capabilities.supportedModalities.rawValue, expected, provider)
            let copy = model.withModalityOverride([.textInput, .audioOutput])
            XCTAssertEqual(copy.capabilities.supportedModalities.inputs, .textInput)
            XCTAssertEqual(copy.capabilities.supportedModalities.outputs, .audioOutput)
            XCTAssertEqual(copy.capabilities.supportedAuth, model.capabilities.supportedAuth)
        }
        let unknownBits = ModelModality(rawValue: 1 << 20)
        XCTAssertEqual(try JSONDecoder().decode(ModelModality.self, from: JSONEncoder().encode(unknownBits)), unknownBits)
        XCTAssertEqual(String(data: try JSONEncoder().encode(ModelModality.vision), encoding: .utf8), "15")
    }

    func testLegacySessionShapesAndStrictStandaloneThinkingLevel() throws {
        let decoder = JSONDecoder()
        XCTAssertThrowsError(try decoder.decode(ThinkingLevel.self, from: Data(#""future""#.utf8)))
        let fixtures: [(String, ThinkingLevel)] = [("{}", .off), (#"{"thinkingEnabled":true}"#, .medium),
            (#"{"thinkingLevel":"future"}"#, .xhigh), (#"{"thinkingEnabled":false}"#, .off)]
        for (json, level) in fixtures {
            let value = try decoder.decode(SessionInferenceConfig.self, from: Data(json.utf8))
            XCTAssertEqual(value.thinkingLevel, level)
            XCTAssertEqual(value.thinkingEnabled, level != .off)
            let encoded = try JSONSerialization.jsonObject(with: JSONEncoder().encode(value)) as! NSDictionary
            XCTAssertEqual(encoded, ["thinkingLevel": level.rawValue])
        }
        XCTAssertThrowsError(try decoder.decode(SessionInferenceConfig.self, from: Data(#"{"thinkingLevel":3,"thinkingEnabled":true}"#.utf8)))
        let old = try decoder.decode(SessionModelBinding.self, from: Data(#"{"sessionId":"s","primarySource":{"directEntry":{"modelEntryId":"legacy"}}}"#.utf8))
        XCTAssertEqual(old.primarySource.preferredReference, "legacy")
        XCTAssertNil(old.subModelSource)
        let current = SessionModelBinding(sessionId: "s", primarySource: .directEntry(modelEntryId: "legacy", compositeKey: "p/m"), subModelSource: .group(groupId: "g", resolvedEntryId: "q/n"))
        XCTAssertEqual(current.primarySource.preferredReference, "p/m")
        XCTAssertEqual(current.subModelSource?.preferredReference, "q/n")
        XCTAssertEqual(try decoder.decode(SessionModelBinding.self, from: JSONEncoder().encode(current)), current)
    }

    func testContextHeuristicsAndExplicitValues() {
        let rows: [(String, Int)] = [("claude-haiku", 200000), ("claude-3-opus", 200000), ("claude-new", 1000000),
            ("gemini-1.0", 32000), ("gemini-pro", 1000000), ("gpt-3.5", 16000), ("gpt-4o", 128000),
            ("gpt-4-turbo", 128000), ("gpt-5", 400000), ("gpt-4", 8000), ("o3", 200000),
            ("o4", 200000), ("codex", 200000), ("deepseek", 128000), ("grok-2", 131072), ("grok", 256000), ("other", 128000)]
        for (id, expected) in rows {
            var model = LLMModel(id: id, displayName: id, provider: "Test")
            XCTAssertEqual(model.contextWindowTokens, expected, id)
            model.contextWindow = 0
            XCTAssertEqual(model.contextWindowTokens, expected)
            model.contextWindow = 7
            XCTAssertEqual(model.contextWindowTokens, 7)
        }
    }

    func testUncataloguedMediaFallbackBoundariesAndVoicePriority() {
        for name in ["flash-image", "pro-image", "acme-img-gen", "gpt-5-image", "image-output"] {
            XCTAssertEqual(LLMModel.inferOutputModality(id: name, displayName: ""), .imageOutput, name)
        }
        for name in ["image", "gpt-4-image", "flash image", "flash_image"] {
            XCTAssertNil(LLMModel.inferOutputModality(id: name, displayName: ""), name)
        }
        XCTAssertEqual(LLMModel.inferDedicatedVoiceModality(id: "transcribing-tts", displayName: ""), [.audioInput, .textOutput])
        XCTAssertEqual(LLMModel.inferDedicatedVoiceModality(id: "voice_output", displayName: ""), [.textInput, .audioOutput])
        XCTAssertEqual(LLMModel.inferDedicatedVoiceModality(id: "audio-gen", displayName: ""), [.textInput, .audioOutput])
        XCTAssertEqual(LLMModel.inferOutputModality(id: "gpt-audio", displayName: "video-gen"), [.audioOutput, .videoOutput])
    }

    func testGrokFallbackUsesLiteralVersionSubstringAndExplicitContext() {
        for (name, expected) in [("grok-3", 131072), ("grok-30", 131072), ("grok3", 256000), ("grok-4", 256000)] {
            var model = LLMModel(id: name, displayName: "", provider: "custom")
            XCTAssertEqual(model.contextWindowTokens, expected, name)
            model.contextWindow = 17
            XCTAssertEqual(model.contextWindowTokens, 17)
        }
    }

    func testModelDisplayAbbreviationsAreSelective() {
        XCTAssertEqual(modelDisplayName(from: "acme-vl-xl-xxl-llm-moe-gguf-sd-hd"), "Acme VL XL XXL LLM MOE GGUF SD HD")
        XCTAssertEqual(modelDisplayName(from: "fp16-bf16-int4-int8-fp32-fp8"), "FP16 BF16 INT4 INT8 Fp32 Fp8")
        XCTAssertEqual(modelDisplayName(from: "vl_fp16"), "Vl_fp16")
    }

    func testDedicatedVoiceAndOutputInference() {
        XCTAssertEqual(LLMModel.inferDedicatedVoiceModality(id: "voice-asr-tts", displayName: ""), [.audioInput, .textOutput])
        XCTAssertEqual(LLMModel.inferDedicatedVoiceModality(id: "tts-v1", displayName: ""), [.textInput, .audioOutput])
        XCTAssertNil(LLMModel.inferDedicatedVoiceModality(id: "chat", displayName: ""))
        let image = LLMModel(id: "image-gen", displayName: "", provider: "OpenAI").withInferredModality()
        XCTAssertEqual(image.modalityOverride, [.textInput, .textOutput, .imageInput, .pdfInput, .imageOutput])
        let asr = LLMModel(id: "whisper", displayName: "", provider: "OpenAI").withInferredModality()
        XCTAssertEqual(asr.modalityOverride, [.audioInput, .textOutput])
        XCTAssertEqual(LLMModel(id: "image-gen", displayName: "", provider: "OpenAI", modalityOverride: .textOnly).withInferredModality().modalityOverride, .textOnly)
        XCTAssertEqual(modelDisplayName(from: "openai/gpt-4o-deepseek-GLM"), "OpenAI GPT 4o DeepSeek GLM")
    }
}
