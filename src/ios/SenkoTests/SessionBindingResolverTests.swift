import XCTest
@testable import Senko

/// Unit tests for `SessionBindingResolver` on a throwaway provider store and
/// an injected recent-session list.
@MainActor
final class SessionBindingResolverTests: XCTestCase {
    private typealias G = ProviderGraph
    private var configURL: URL!

    override func setUp() async throws {
        configURL = FileManager.default.temporaryDirectory.appendingPathComponent("binding-\(UUID().uuidString).json")
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: configURL)
    }

    private func store(_ config: ProviderConfig) -> ProviderConfigStore {
        let store = ProviderConfigStore(fileURL: configURL)
        store.applyConfig(config)
        return store
    }

    private func session(_ id: String, model: String) -> ChatSession {
        ChatSession(id: id, title: nil, modelId: model, createdAt: Date(), updatedAt: Date())
    }

    private func resolver(_ store: ProviderConfigStore, recents: [ChatSession] = []) -> SessionBindingResolver {
        SessionBindingResolver(store: store, recentSessions: { recents })
    }

    func testTierZeroAndOneReportTheirTierAndModel() async {
        let inst = G.instance("A")
        let a = G.entry(inst, model: "model-a")
        let b = G.entry(inst, model: "model-b")
        let primary = G.group("p", members: [a])
        let picked = G.group("picked", members: [b], thinking: .low)
        let s = store(G.config(instances: [inst], entries: [a, b], groups: [primary, picked], primary: primary.id))

        let fromDefault = await resolver(s).bindNewSession("one", longPressGroupId: nil, keepThinkingLevel: false)
        XCTAssertEqual(fromDefault?.tier, .defaultGroup)
        XCTAssertEqual(fromDefault?.modelId, "model-a")
        XCTAssertNil(s.inferenceConfig(for: "one"))

        let fromPick = await resolver(s).bindNewSession("two", longPressGroupId: picked.id, keepThinkingLevel: false)
        XCTAssertEqual(fromPick?.tier, .longPressGroup)
        XCTAssertEqual(s.binding(for: "two")?.primarySource, .group(groupId: picked.id, resolvedEntryId: b.id))
        XCTAssertEqual(s.inferenceConfig(for: "two")?.thinkingLevel, .low)

        _ = await resolver(s).bindNewSession("three", longPressGroupId: picked.id, keepThinkingLevel: true)
        XCTAssertNil(s.inferenceConfig(for: "three"), "a kept level means no seeding at all")
    }

    func testUnknownLongPressGroupFallsThroughWithoutTryingTheDefault() async {
        let inst = G.instance("A")
        let a = G.entry(inst, model: "model-a")
        let primary = G.group("p", members: [a])
        let s = store(G.config(instances: [inst], entries: [a], groups: [primary], primary: primary.id))
        let outcome = await resolver(s, recents: [session("old", model: "model-a")])
            .bindNewSession("new", longPressGroupId: "deleted-group", keepThinkingLevel: false)
        XCTAssertEqual(outcome?.tier, .lastUsed)
        XCTAssertEqual(outcome?.binding.primarySource, .directEntry(modelEntryId: a.id))
    }

    func testLastUsedScanSkipsTheNewSessionAndStopsAfterTwentySessions() async {
        let inst = G.instance("A")
        let target = G.entry(inst, model: "target")
        let s = store(G.config(instances: [inst], entries: [target]))
        let fillers = (0..<20).map { session("f\($0)", model: "nothing-\($0)") }
        let found = await resolver(s, recents: [session("new", model: "target")] + fillers.prefix(19)
                                   + [session("hit", model: "target")])
            .lastUsedEntry(excluding: "new")
        XCTAssertEqual(found?.id, target.id, "the excluded session isn't counted")
        let missed = await resolver(s, recents: fillers + [session("hit", model: "target")])
            .lastUsedEntry(excluding: "new")
        XCTAssertNil(missed, "the 21st session is past the scan limit")
    }

    func testLastUsedPrefersAUsableDuplicateEntry() async {
        let off = G.instance("off", enabled: false)
        let on = G.instance("on")
        let dead = G.entry(off, model: "shared")
        let live = G.entry(on, model: "shared")
        let s = store(G.config(instances: [off, on], entries: [dead, live]))
        let found = await resolver(s, recents: [session("x", model: "shared")]).lastUsedEntry(excluding: "new")
        XCTAssertEqual(found?.id, live.id)
    }

    func testLatestProviderSkipsInstancesWithoutTextModels() {
        let older = G.instance("older")
        let imageOnly = G.instance("images")
        let keep = G.entry(older, model: "keep")
        let picture = G.entry(imageOnly, model: "pic", modality: [.imageOutput])
        let s = store(G.config(instances: [older, imageOnly], entries: [keep, picture]))
        XCTAssertEqual(resolver(s).latestProviderTextEntry()?.id, keep.id)
    }

    func testProducesText() {
        func model(_ modality: ModelModality?) -> LLMModel {
            LLMModel(id: "m", displayName: "m", provider: "p", modalityOverride: modality)
        }
        XCTAssertTrue(SessionBindingResolver.producesText(model(nil)))
        XCTAssertTrue(SessionBindingResolver.producesText(model([.textInput, .imageInput, .textOutput])))
        XCTAssertFalse(SessionBindingResolver.producesText(model([.textOutput, .videoOutput])))
        XCTAssertFalse(SessionBindingResolver.producesText(model([.audioOutput])))
        XCTAssertTrue(SessionBindingResolver.producesText(model([])), "an empty override reads as text")
    }

    func testSyncedSessionOutcomeAndSkips() {
        let inst = G.instance("A")
        let a = G.entry(inst, model: "a")
        let b = G.entry(inst, model: "b")
        let group = G.group("p", members: [a, b])
        let s = store(G.config(instances: [inst], entries: [a, b], groups: [group], primary: group.id))
        let outcome = resolver(s).bindSyncedSession("synced", cachedModelId: "b")
        XCTAssertNil(outcome?.tier)
        XCTAssertEqual(outcome?.modelId, "b")
        XCTAssertNil(resolver(s).bindSyncedSession("synced", cachedModelId: "a"), "already bound")
        XCTAssertEqual(s.binding(for: "synced")?.primarySource, .group(groupId: group.id, resolvedEntryId: b.id))
        let unknownModel = resolver(s).bindSyncedSession("other", cachedModelId: "not-in-group")
        XCTAssertEqual(unknownModel?.modelId, "a", "falls back to the router's pick")
    }

    func testSupportsReasoningOnAnOpenAICompatibleBase() {
        let custom = ProviderInstance(id: "c", label: "custom", providerType: .openAI, credentialType: .apiKey,
                                      customBaseURL: "http://localhost:11434")
        let official = ProviderInstance(id: "o", label: "official", providerType: .openAI, credentialType: .apiKey)
        let onCustom = G.entry(custom, model: "m", reasoning: false)
        let onOfficial = G.entry(official, model: "m", reasoning: false)
        let s = store(G.config(instances: [custom, official], entries: [onCustom, onOfficial]))
        func supports(_ entry: ModelEntry) -> Bool {
            resolver(s).supportsReasoning(SessionModelBinding(sessionId: "x", primarySource: .directEntry(modelEntryId: entry.id),
                                                              subModelSource: nil))
        }
        XCTAssertTrue(supports(onCustom))
        XCTAssertFalse(supports(onOfficial))
    }
}
