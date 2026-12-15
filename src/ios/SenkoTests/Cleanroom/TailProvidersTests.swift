import CryptoKit
import SwiftUI
import UIKit
import XCTest
@testable import Senko

/// Contract tests for the provider holes of slice 7 (spec:
/// `docs/cleanroom/ios/tail-providers.md`). Each test name carries the hole
/// number it pins. No network: requests go to the in-process HTTP stub, and
/// every key and address here is made up.
@MainActor
final class TailProvidersTests: XCTestCase {
    private var instanceIds: [String] = []
    private var groupIds: [String] = []
    private var savedVisionGroup: String??
    private var savedConsent: Any??

    override func tearDown() async throws {
        CharHTTPStub.deactivate()
        let store = ProviderConfigStore.shared
        if let savedVisionGroup { store.visionGroupId = savedVisionGroup }
        savedVisionGroup = nil
        if let savedConsent {
            if let value = savedConsent { UserDefaults.standard.set(value, forKey: AIDataSharingConsent.key) }
            else { UserDefaults.standard.removeObject(forKey: AIDataSharingConsent.key) }
        }
        savedConsent = nil
        for id in groupIds { store.removeGroup(id) }
        for id in instanceIds { store.removeInstance(id) }
        groupIds = []
        instanceIds = []
    }

    // MARK: Hole 1 — Gemini stream reader

    private static func geminiChunk(_ text: String) -> String {
        "data: {\"candidates\":[{\"content\":{\"parts\":[{\"text\":\"\(text)\"}]}}]}\n\n"
    }

    private func geminiStream(_ reply: CharHTTPStub.Reply) async throws -> (items: [String], error: Error?) {
        nonisolated(unsafe) let provider = GeminiProvider(apiKey: "fixture-key",
            model: LLMModel(id: "gemini-tail", displayName: "gemini-tail", provider: "Gemini"))
        CharHTTPStub.activate([reply])
        let stream = try await provider.streamMessage(messages: [LLMMessage(role: .user, content: "x")],
                                                      systemPrompt: nil, maxTokens: 8, temperature: nil)
        let collected = await CharStream.collect(stream)
        return (collected.items.map(CharEvents.describe), collected.error)
    }

    func testHole1_onlyDataLinesWithJSONObjectsBecomeEventsInOrder() async throws {
        let run = try await geminiStream(.sse([
            ": keep-alive\n\n",
            Self.geminiChunk("A"),
            "event: note\n\n",
            "data: not json\n\n",
            "data: [1,2]\n\n",
            "data:{\"candidates\":[{\"content\":{\"parts\":[{\"text\":\"skipped\"}]}}]}\n\n",
            Self.geminiChunk("B"),
        ]))
        XCTAssertNil(run.error)
        XCTAssertEqual(run.items, ["started", "text(A)", "text(B)", "finished(end_turn)"])
    }

    func testHole1_bodyEndingEndsTheStreamWithoutError() async throws {
        let run = try await geminiStream(.sse([]))
        XCTAssertNil(run.error)
        XCTAssertEqual(run.items, ["finished(end_turn)"], "no event before the first snapshot")
    }

    func testHole1_failureMidBodyIsMappedToNetworkError() async throws {
        let run = try await geminiStream(.failAfter(status: 200, headers: ["Content-Type": "text/event-stream"],
                                                    chunks: [Data(Self.geminiChunk("A").utf8)], code: .networkConnectionLost))
        XCTAssertEqual(run.items, ["started", "text(A)"])
        XCTAssertEqual(CharEvents.error(run.error), "networkError(URLError \(URLError.Code.networkConnectionLost.rawValue))")
    }

    func testHole1_stoppingTheConsumerStopsTheRequestWithoutAnError() async throws {
        nonisolated(unsafe) let provider = GeminiProvider(apiKey: "fixture-key",
            model: LLMModel(id: "gemini-tail", displayName: "gemini-tail", provider: "Gemini"))
        CharHTTPStub.activate([.hang(status: 200, headers: ["Content-Type": "text/event-stream"],
                                     chunks: [Data(Self.geminiChunk("A").utf8)])])
        let stream = try await provider.streamMessage(messages: [LLMMessage(role: .user, content: "x")],
                                                      systemPrompt: nil, maxTokens: 8, temperature: nil)
        final class Seen: @unchecked Sendable {
            let lock = NSLock()
            var items: [String] = []
            var failure: Error?
            var count: Int { lock.withLock { items.count } }
        }
        let seen = Seen()
        let consumer = Task {
            do {
                for try await chunk in stream { seen.lock.withLock { seen.items.append(CharEvents.describe(chunk)) } }
            } catch { seen.lock.withLock { seen.failure = error } }
        }
        let deadline = Date().addingTimeInterval(5)
        while seen.count < 2, Date() < deadline { try await Task.sleep(nanoseconds: 20_000_000) }
        consumer.cancel()
        await consumer.value
        XCTAssertNil(seen.failure)
        XCTAssertEqual(seen.items, ["started", "text(A)"])
        let stopDeadline = Date().addingTimeInterval(5)
        while CharHTTPStub.stopCount == 0, Date() < stopDeadline { try await Task.sleep(nanoseconds: 20_000_000) }
        XCTAssertEqual(CharHTTPStub.stopCount, 1, "ending the consumer cancels the underlying request")
    }

    // MARK: Hole 2 — fallback prompt-cache seed

    private func sentCacheKey(_ messages: [AgentMessage]) async -> String? {
        nonisolated(unsafe) let provider = OpenAIProvider(apiKey: "fixture-key",
            model: LLMModel(id: "gpt-4.1", displayName: "gpt-4.1", provider: "OpenAI"))
        CharHTTPStub.activate([.sse(["data: [DONE]\n\n"])])
        nonisolated(unsafe) let agent = OpenAIAgentProvider(provider: provider)
        do {
            let stream = try await agent.streamAgentMessageClamped(messages: messages, systemPrompt: nil, tools: [],
                                                                    maxTokens: 64, thinkingLevel: .off)
            _ = await CharStream.collect(stream)
        } catch {
            XCTFail("stream failed: \(error)")
        }
        let key = CharHTTPStub.captured.first?.json?["prompt_cache_key"] as? String
        CharHTTPStub.deactivate()
        return key
    }

    private static let emptyConversationKey = "senko-7c94090d1facea06f991d697f4d3b40d"

    private func assertKeyShape(_ key: String?, file: StaticString = #filePath, line: UInt = #line) {
        guard let key else { return XCTFail("no prompt_cache_key sent", file: file, line: line) }
        XCTAssertTrue(key.hasPrefix("senko-"), key, file: file, line: line)
        let hex = key.dropFirst("senko-".count)
        XCTAssertEqual(hex.count, 32, key, file: file, line: line)
        XCTAssertTrue(hex.allSatisfy { "0123456789abcdef".contains($0) }, key, file: file, line: line)
    }

    func testHole2_fallbackKeyIsStableAndShapedLikeEveryOtherKey() async {
        let messages = [AgentMessage(role: .assistant, parts: [.toolUse(id: "call-1", name: "ls", input: [:])])]
        let first = await sentCacheKey(messages)
        let second = await sentCacheKey(messages)
        assertKeyShape(first)
        XCTAssertEqual(first, second)
        XCTAssertNotEqual(first, Self.emptyConversationKey)
    }

    func testHole2_fallbackKeyDependsOnRoleAndEachPartsIdentity() async {
        let base = [AgentMessage(role: .assistant, parts: [.toolUse(id: "call-1", name: "ls", input: [:])])]
        let variants: [(String, [AgentMessage])] = [
            ("role", [AgentMessage(role: .user, parts: [.toolUse(id: "call-1", name: "ls", input: [:])])]),
            ("tool id", [AgentMessage(role: .assistant, parts: [.toolUse(id: "call-2", name: "ls", input: [:])])]),
            ("tool name", [AgentMessage(role: .assistant, parts: [.toolUse(id: "call-1", name: "cat", input: [:])])]),
            ("part kind", [AgentMessage(role: .assistant, parts: [.toolResult(id: "call-1", name: "ls", content: "", isError: false)])]),
            ("extra part", [AgentMessage(role: .assistant, parts: [.toolUse(id: "call-1", name: "ls", input: [:]), .text("")])]),
        ]
        let baseKey = await sentCacheKey(base)
        assertKeyShape(baseKey)
        for (label, messages) in variants {
            let key = await sentCacheKey(messages)
            assertKeyShape(key)
            XCTAssertNotEqual(key, baseKey, "changing the \(label) changes the key")
        }
        let png = await sentCacheKey([AgentMessage(role: .assistant, parts: [.imageData(data: Data([1]), mimeType: "image/png")])])
        let jpeg = await sentCacheKey([AgentMessage(role: .assistant, parts: [.imageData(data: Data([1]), mimeType: "image/jpeg")])])
        let samePngOtherBytes = await sentCacheKey([AgentMessage(role: .assistant, parts: [.imageData(data: Data([2, 3]), mimeType: "image/png")])])
        XCTAssertNotEqual(png, jpeg, "the image MIME type is part of the seed")
        XCTAssertEqual(png, samePngOtherBytes, "image bytes are not part of the seed")
        let shortText = await sentCacheKey([AgentMessage(role: .assistant, parts: [.text("ab")])])
        let otherShortText = await sentCacheKey([AgentMessage(role: .assistant, parts: [.text("cd")])])
        let longerText = await sentCacheKey([AgentMessage(role: .assistant, parts: [.text("abc")])])
        XCTAssertEqual(shortText, otherShortText, "assistant text contributes its length, not its words")
        XCTAssertNotEqual(shortText, longerText)
    }

    func testHole2_firstUserTextStillSeedsTheKeyBeforeAnyFallback() async {
        let withText = await sentCacheKey([
            AgentMessage(role: .assistant, parts: [.toolUse(id: "call-1", name: "ls", input: [:])]),
            AgentMessage(role: .user, parts: [.text(""), .text("Stable")]),
        ])
        XCTAssertEqual(withText, "senko-90ee305714d7103317705bfffd734c65", "same key as a conversation seeded by the same text")
        let empty = await sentCacheKey([])
        XCTAssertEqual(empty, Self.emptyConversationKey)
    }

    func testHole2_fallbackKeyIsPinnedForAFixedConversation() async {
        // Computed once from the fill's seed format; a per-launch or random seed would not match.
        let key = await sentCacheKey([AgentMessage(role: .assistant, parts: [.toolUse(id: "call-1", name: "ls", input: [:])])])
        XCTAssertEqual(key, "senko-f443e6d5bcf3152c6853a972d4e478cb")
    }

    func testHole2_fallbackKeyIgnoresToolInputAndOutput() async {
        let use = await sentCacheKey([AgentMessage(role: .assistant, parts: [.toolUse(id: "call-1", name: "ls", input: [:])])])
        let otherInput = await sentCacheKey([AgentMessage(role: .assistant,
            parts: [.toolUse(id: "call-1", name: "ls", input: ["path": "/secret", "depth": 3])])])
        XCTAssertEqual(use, otherInput, "tool input is not part of the seed")
        let result = await sentCacheKey([AgentMessage(role: .assistant,
            parts: [.toolResult(id: "call-1", name: "ls", content: "a.txt", isError: false)])])
        let otherOutput = await sentCacheKey([AgentMessage(role: .assistant,
            parts: [.toolResult(id: "call-1", name: "ls", content: "b.txt\nc.txt", isError: true)])])
        XCTAssertEqual(result, otherOutput, "tool output is not part of the seed")
    }

    func testHole2_fallbackKeySeparatesToolIdentitiesAndPartKinds() async {
        let parts: [(String, AgentContentPart)] = [
            ("use ls/1", .toolUse(id: "call-1", name: "ls", input: [:])),
            ("use ls/2", .toolUse(id: "call-2", name: "ls", input: [:])),
            ("use cat/1", .toolUse(id: "call-1", name: "cat", input: [:])),
            ("result ls/1", .toolResult(id: "call-1", name: "ls", content: "", isError: false)),
            ("result cat/2", .toolResult(id: "call-2", name: "cat", content: "", isError: false)),
            ("text", .text("")),
            ("image", .imageData(data: Data(), mimeType: "image/png")),
        ]
        var seen: [String: String] = [:]
        for (label, part) in parts {
            guard let key = await sentCacheKey([AgentMessage(role: .assistant, parts: [part])]) else {
                return XCTFail("no key for \(label)")
            }
            XCTAssertNil(seen[key], "\(label) shares a key with \(seen[key] ?? "")")
            seen[key] = label
        }
    }

    // MARK: Hole 5 — model-id field input traits

    private func hostedTextInputs(_ root: UIView) -> [UIView] {
        var found: [UIView] = []
        func walk(_ view: UIView) {
            if view is UITextView || view is UITextField { found.append(view) }
            view.subviews.forEach(walk)
        }
        walk(root)
        return found
    }

    func testHole5_customModelIdFieldIsTrailingAndUncorrected() async throws {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: 390, height: 844)
        let view = Form {
            ModelEditorFields(custom: true, providerName: "Fixture", contextPlaceholder: "128000", baseThinking: nil,
                              baseTokenLimit: nil, exceedsLimit: false,
                              draft: .constant(ModelEditorPolicy.Draft(modelId: "model-x")))
        }
        window.rootViewController = UIHostingController(rootView: view)
        window.isHidden = false
        defer { window.isHidden = true; window.rootViewController = nil }
        var inputs: [UIView] = []
        let deadline = Date().addingTimeInterval(5)
        while Date() < deadline {
            window.layoutIfNeeded()
            inputs = hostedTextInputs(window).filter { input in
                (input as? UITextView)?.text == "model-x" || (input as? UITextField)?.text == "model-x"
            }
            if !inputs.isEmpty { break }
            try await Task.sleep(nanoseconds: 50_000_000)
        }
        let input = try XCTUnwrap(inputs.first, "the model-id field is on screen")
        let traits = input as! UITextInputTraits
        XCTAssertEqual(traits.autocapitalizationType, UITextAutocapitalizationType.none)
        XCTAssertEqual(traits.autocorrectionType, .no)
        let alignment = (input as? UITextView)?.textAlignment ?? (input as? UITextField)?.textAlignment
        XCTAssertEqual(alignment, .right, "trailing in a left-to-right layout")
    }

    // MARK: Hole 7 — selectable thinking levels of an entry

    private func entry(declared: [String]? = nil, id: String = "tail-model", reasoning: Bool? = nil,
                       ceiling: ThinkingLevel? = nil) -> ModelEntry {
        let model = LLMModel(id: id, displayName: id, provider: "Fixture", supportsReasoning: reasoning,
                             reasoningEffortValues: declared)
        return ModelEntry(providerInstanceId: "tail-instance", model: model,
                          overrides: ModelOverrides(maxThinkingLevel: ceiling))
    }

    func testHole7_selectableThinkingLevels() {
        let cases: [(String, ModelEntry, [ThinkingLevel])] = [
            ("ceiling off", entry(declared: ["low", "high"], ceiling: .off), []),
            ("no reasoning", entry(declared: ["low", "high"], reasoning: false), []),
            ("declared, catalog ceiling", entry(declared: ["low", "high"]), [.low, .high]),
            ("declared, lower override", entry(declared: ["low", "high", "max"], ceiling: .medium), [.low]),
            ("declared all above ceiling", entry(declared: ["high", "max"], ceiling: .low), [.high]),
            ("declared, override above all", entry(declared: ["medium", "xhigh"], ceiling: .ultra), [.medium, .xhigh]),
            ("undeclared, default ceiling", entry(), [.low, .medium, .high, .xhigh]),
            ("undeclared, catalog ceiling", entry(id: "seed-tail"), [.low, .medium, .high]),
            ("undeclared, override", entry(ceiling: .medium), [.low, .medium]),
            ("undeclared, top override", entry(ceiling: .ultra), [.low, .medium, .high, .xhigh, .max, .ultra]),
            ("undeclared, lowest override", entry(ceiling: .low), [.low]),
        ]
        for (label, entry, expected) in cases {
            XCTAssertEqual(entry.selectableThinkingLevels, expected, label)
        }
    }

    // MARK: Holes 8–10 — vision group errors

    private func addInstance(_ suffix: String, type: ProviderType = .openAI, base: String? = nil) -> String {
        let id = "tail-prov-\(suffix)"
        instanceIds.append(id)
        ProviderConfigStore.shared.removeInstance(id)
        ProviderConfigStore.shared.addInstance(ProviderInstance(id: id, label: "Tail \(suffix)", providerType: type,
                                                                credentialType: .apiKey, customBaseURL: base))
        return id
    }

    private func setVisionGroup(_ id: String?) {
        if savedVisionGroup == nil { savedVisionGroup = .some(ProviderConfigStore.shared.visionGroupId) }
        ProviderConfigStore.shared.visionGroupId = id
    }

    func testHole8and9_noVisionModelGivesTheNotConfiguredMessage() async {
        setVisionGroup(nil)
        do {
            _ = try await VisionGroupResolver.describe(imageData: Data([0]), mimeType: "image/png")
            XCTFail("expected an error")
        } catch {
            XCTAssertEqual(error.localizedDescription, "The vision group has no enabled model that accepts images.")
            XCTAssertFalse(error is CancellationError)
        }
    }

    func testHole8and10_everyCandidateFailingListsEachFailureInOrder() async throws {
        let first = addInstance("vision-a", base: "https://vision-a.invalid/v1")
        let second = addInstance("vision-b", base: "https://vision-b.invalid/v1")
        let modality: ModelModality = [.textInput, .imageInput, .textOutput]
        var entryIds: [String] = []
        for (instance, name) in [(first, "Eye One"), (second, "Eye Two")] {
            let entry = ModelEntry(providerInstanceId: instance,
                                   model: LLMModel(id: name.lowercased(), displayName: name, provider: "Fixture", modalityOverride: modality))
            XCTAssertTrue(ProviderConfigStore.shared.addEntry(entry))
            entryIds.append(entry.id)
        }
        let group = ModelGroup(name: "Tail vision", memberEntryIds: entryIds)
        groupIds.append(group.id)
        ProviderConfigStore.shared.addGroup(group)
        setVisionGroup(group.id)
        savedConsent = .some(UserDefaults.standard.object(forKey: AIDataSharingConsent.key))
        AIDataSharingConsent.shared.allow()
        CharHTTPStub.activate([.json(400, #"{"error":{"message":"no"}}"#)])
        do {
            _ = try await VisionGroupResolver.describe(imageData: Data([0]), mimeType: "image/png")
            XCTFail("expected an error")
        } catch {
            XCTAssertEqual(error.localizedDescription, "No vision model returned a usable description. "
                + "Eye One (Tail vision-a): Provider error: [400] no; Eye Two (Tail vision-b): Provider error: [400] no")
        }
    }

    /// A failing candidate's error text can echo the request or carry an
    /// address: the log line says only its kind, status and length, and the
    /// listed reason has addresses and credentials masked.
    func testVisionFailureLogAndReasonCarryNoRawText() async throws {
        let instance = addInstance("vision-log", base: "https://vision-log.invalid/v1")
        let modality: ModelModality = [.textInput, .imageInput, .textOutput]
        let entry = ModelEntry(providerInstanceId: instance,
                               model: LLMModel(id: "eye-log", displayName: "Eye Log", provider: "Fixture", modalityOverride: modality))
        XCTAssertTrue(ProviderConfigStore.shared.addEntry(entry))
        let group = ModelGroup(name: "Tail vision log", memberEntryIds: [entry.id])
        groupIds.append(group.id)
        ProviderConfigStore.shared.addGroup(group)
        setVisionGroup(group.id)
        savedConsent = .some(UserDefaults.standard.object(forKey: AIDataSharingConsent.key))
        AIDataSharingConsent.shared.allow()
        CharHTTPStub.activate([.json(400, #"{"error":{"message":"echo-of-the-prompt via https://made-up:pass@relay.internal/v1?token=abc123"}}"#)])
        var thrown = ""
        do {
            _ = try await VisionGroupResolver.describe(imageData: Data([0]), mimeType: "image/png")
            XCTFail("expected an error")
        } catch { thrown = error.localizedDescription }
        let logged = CrashReporter.shared.logRingSnapshot().filter { $0.contains("Vision attempt failed for Eye Log") }
        XCTAssertEqual(logged.count, 1, "\(logged)")
        for line in logged {
            XCTAssertFalse(line.contains("echo-of-the-prompt"), line)
            XCTAssertFalse(line.contains("relay.internal"), line)
            // The length of the error's text, which the provider path has already masked.
            XCTAssertNotNil(line.range(of: #"kind=providerError status=400 length=\d+$"#, options: .regularExpression), line)
        }
        XCTAssertFalse(thrown.contains("made-up:pass"), thrown)
        XCTAssertFalse(thrown.contains("abc123"), thrown)
    }

    // MARK: Hole 14 — built-in thinking rules for display

    func testHole14_unknownInstanceListsNoRules() {
        XCTAssertEqual(ThinkingRuleResolver.builtInRulesForDisplay(instanceId: "tail-no-such-instance").count, 0)
    }

    func testHole14_rulesAreFilteredByTheInstancesModels() {
        let id = addInstance("rules", base: "https://dashscope.aliyuncs.com/compatible-mode/v1")
        let unfiltered = ThinkingRuleResolver.builtInRulesForDisplay(instanceId: id)
        XCTAssertFalse(unfiltered.isEmpty, "an instance with no models lists every built-in rule for its base")
        XCTAssertTrue(ProviderConfigStore.shared.addEntry(ModelEntry(providerInstanceId: id,
            model: LLMModel(id: "tail-unmatched-model", displayName: "x", provider: "Fixture"))))
        let filtered = ThinkingRuleResolver.builtInRulesForDisplay(instanceId: id)
        for rule in filtered {
            if case .allModels = rule.scope { continue }
            XCTAssertTrue(rule.scope.matches("tail-unmatched-model"), rule.label)
        }
        let general = unfiltered.filter { if case .allModels = $0.scope { return true } else { return false } }
        XCTAssertEqual(filtered.map(\.label), general.map(\.label), "only rules for every model survive an unmatched list")
    }

    func testHole14_rulesMatchTheBaseModelIdNotTheDisplayName() {
        let renamed = addInstance("rules-renamed", base: "https://dashscope.aliyuncs.com/compatible-mode/v1")
        XCTAssertTrue(ProviderConfigStore.shared.addEntry(ModelEntry(providerInstanceId: renamed,
            model: LLMModel(id: "tail-plain", displayName: "tail-plain", provider: "Fixture"),
            overrides: ModelOverrides(displayName: "gpt-5-tail"))))
        let renamedLabels = ThinkingRuleResolver.builtInRulesForDisplay(instanceId: renamed).map(\.label)
        XCTAssertFalse(renamedLabels.contains("openai-native"), "a display name matching gpt-5* does not count")

        let based = addInstance("rules-based", base: "https://dashscope.aliyuncs.com/compatible-mode/v1")
        XCTAssertTrue(ProviderConfigStore.shared.addEntry(ModelEntry(providerInstanceId: based,
            model: LLMModel(id: "gpt-5-tail", displayName: "gpt-5-tail", provider: "Fixture"),
            overrides: ModelOverrides(displayName: "tail-plain"))))
        let rules = ThinkingRuleResolver.builtInRulesForDisplay(instanceId: based)
        let matched = rules.filter { if case .allModels = $0.scope { return false } else { return true } }
        XCTAssertEqual(matched.map(\.label), ["openai-native"], "only the rule whose pattern matches the base id is kept")
        XCTAssertTrue(matched.allSatisfy { $0.scope.matches("gpt-5-tail") })
    }

    // MARK: Hole 15 — transcription probe without a usable provider

    func testHole15_transcriptionProbeWithoutAUsableVoiceProviderFailsBeforeRecording() async {
        let noVoice = addInstance("no-voice", type: .anthropic, base: "https://anthropic.invalid")
        let outputOnly = addInstance("speech-only", type: .gemini, base: "https://speech.invalid")
        for instance in [noVoice, outputOnly] {
            let entry = ModelEntry(providerInstanceId: instance,
                                   model: LLMModel(id: "whisper-tail", displayName: "w", provider: "Fixture"))
            var recorded = false
            do {
                _ = try await TestSession.performTestStatic(.transcription, entry: entry, clip: { recorded = true; return Data() })
                XCTFail("expected an error for \(instance)")
            } catch {
                XCTAssertEqual(error.localizedDescription, AppLocalized("This model can't be used for transcription."), instance)
            }
            XCTAssertFalse(recorded, "no clip is recorded for \(instance)")
        }
    }

    func testHole15_transcriptionProbeWithoutInstanceFailsBeforeRecording() async {
        let entry = ModelEntry(providerInstanceId: "tail-no-such-instance",
                               model: LLMModel(id: "whisper-tail", displayName: "w", provider: "Fixture"))
        var recorded = false
        do {
            _ = try await TestSession.performTestStatic(.transcription, entry: entry, clip: { recorded = true; return Data() })
            XCTFail("expected an error")
        } catch {
            XCTAssertEqual(error.localizedDescription, AppLocalized("This model can't be used for transcription."))
        }
        XCTAssertFalse(recorded, "no clip is recorded when the probe cannot run")
    }

    // MARK: Hole 16 — Gemini speech model choice

    func testHole16_geminiSpeechUsesTheRequestedModelElseTheDefault() throws {
        let provider = GeminiVoiceProvider(providerId: "tail", baseURL: "https://speech.invalid", apiKey: "fixture-key")
        let fallback = try provider.buildVoiceOutputRequest(VoiceOutputRequest(input: "hi"))
        XCTAssertEqual(fallback.url?.path, "/v1beta/models/gemini-2.5-flash-preview-tts:generateContent")
        let chosen = try provider.buildVoiceOutputRequest(VoiceOutputRequest(input: "hi", model: "tts-tail"))
        XCTAssertEqual(chosen.url?.path, "/v1beta/models/tts-tail:generateContent")
        XCTAssertEqual(chosen.httpMethod, "POST")
    }

    // MARK: Hole 17 — allowed CORS hosts compare without case

    func testHole17_allowedHostsMatchWhateverTheirCase() throws {
        var server: OAuthCallbackServer?
        var attempt = 0
        while server == nil {
            let made = OAuthCallbackServer(port: UInt16(59_000 + Int.random(in: 0..<500)), optionsCORSAllowedHosts: ["Auth.Example.TEST"])
            do { try made.start(); server = made } catch { attempt += 1; if attempt > 5 { throw error } }
        }
        defer { server?.stop() }
        let port = try XCTUnwrap(server).port
        let upper = try Loopback.send("OPTIONS /callback HTTP/1.1\r\nOrigin: https://AUTH.example.test\r\n\r\n", port: port)
        XCTAssertTrue(upper.contains("Access-Control-Allow-Origin: https://AUTH.example.test\r\n"), upper)
        let lower = try Loopback.send("OPTIONS /callback HTTP/1.1\r\nOrigin: https://auth.example.test\r\n\r\n", port: port)
        XCTAssertTrue(lower.contains("Access-Control-Allow-Origin: https://auth.example.test\r\n"), lower)
        let other = try Loopback.send("OPTIONS /callback HTTP/1.1\r\nOrigin: https://other.example.test\r\n\r\n", port: port)
        XCTAssertTrue(other.contains("Access-Control-Allow-Origin: null\r\n"), other)
    }
}
