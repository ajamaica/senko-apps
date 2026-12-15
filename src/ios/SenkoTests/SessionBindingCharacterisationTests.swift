import XCTest
@testable import Senko

/// Characterisation of how a session gets its model binding: the synced-
/// session path (`ensureSessionBindingFromDefaults`), the new-session tiers
/// behind `ensureSessionReturningId` (long-press group → default group →
/// last-used model → newest provider) and the reasoning-support check.
///
/// The view model always reads `ProviderConfigStore.shared`, so each test
/// swaps in a small provider graph and restores the real one afterwards.
@MainActor
final class SessionBindingCharacterisationTests: XCTestCase {
    private typealias G = ProviderGraph
    private var fx: SharedSessionFixture!
    private var swap: SharedProviderConfigSwap?

    override func setUp() async throws {
        await SharedProviderConfigSwap.settleLaunchBootstrap()
        fx = SharedSessionFixture()
    }

    override func tearDown() async throws {
        await fx.cleanUp()
        swap?.restore()
        swap = nil
        fx = nil
    }

    private var store: ProviderConfigStore { ProviderConfigStore.shared }

    private func use(_ config: ProviderConfig) {
        if swap == nil {
            swap = SharedProviderConfigSwap(config)
        } else {
            store.applyConfig(config)
        }
    }

    private func uniqueModel(_ tag: String) -> String { "\(tag)-\(UUID().uuidString.prefix(6))" }

    /// A brand-new session made the way the composer makes one.
    private func createSession(configure: (AIChatViewModel) -> Void = { _ in }) async -> (AIChatViewModel, String) {
        let vm = AIChatViewModel()
        configure(vm)
        let sid = await vm.ensureSessionReturningId()
        fx.adopt(sid)
        return (vm, sid)
    }

    /// `createInitialBinding` records the model id from a detached Task.
    private func storedModelId(_ sid: String, notEqualTo old: String) async -> String? {
        for _ in 0..<50 {
            if let id = await ChatStore.shared.getSession(sid)?.modelId, id != old { return id }
            try? await Task.sleep(nanoseconds: 20_000_000)
        }
        return await ChatStore.shared.getSession(sid)?.modelId
    }

    // MARK: Synced sessions

    func testSyncedSessionWithoutADefaultGroupGetsNoBinding() async {
        let inst = G.instance("A")
        let e = G.entry(inst, model: uniqueModel("m"))
        use(G.config(instances: [inst], entries: [e], groups: [G.group("g", members: [e])]))
        let vm = AIChatViewModel()
        vm.ensureSessionBindingFromDefaults(sessionId: "sync-\(UUID())")
        XCTAssertTrue(store.config.sessionBindings.isEmpty)
    }

    func testSyncedSessionSticksToTheGroupMemberMatchingItsModel() async {
        let inst = G.instance("A")
        let first = G.entry(inst, model: uniqueModel("first"))
        let match = G.entry(inst, model: uniqueModel("match"))
        let group = G.group("default", members: [first, match], thinking: .high)
        use(G.config(instances: [inst], entries: [first, match], groups: [group], primary: group.id))
        let sid = "sync-\(UUID())"
        fx.adopt(sid)
        let vm = AIChatViewModel()
        vm.cachedSessionModelId = match.model.id
        vm.ensureSessionBindingFromDefaults(sessionId: sid)
        XCTAssertEqual(store.binding(for: sid)?.primarySource, .group(groupId: group.id, resolvedEntryId: match.id))
        XCTAssertNil(store.binding(for: sid)?.subModelSource)
        XCTAssertEqual(store.inferenceConfig(for: sid)?.thinkingLevel, .high)
    }

    func testSyncedSessionSkipsHiddenOrDisabledMatchesAndUsesTheRouter() async {
        let on = G.instance("on")
        let off = G.instance("off", enabled: false)
        let shared = uniqueModel("shared")
        let routed = G.entry(on, model: uniqueModel("routed"))
        let hiddenMatch = G.entry(on, model: shared, hidden: true)
        let disabledMatch = G.entry(off, model: shared)
        let group = G.group("default", members: [hiddenMatch, disabledMatch, routed])
        use(G.config(instances: [on, off], entries: [routed, hiddenMatch, disabledMatch], groups: [group],
                     primary: group.id))
        let sid = "sync-\(UUID())"
        fx.adopt(sid)
        let vm = AIChatViewModel()
        vm.cachedSessionModelId = shared
        vm.ensureSessionBindingFromDefaults(sessionId: sid)
        XCTAssertEqual(store.binding(for: sid)?.primarySource, .group(groupId: group.id, resolvedEntryId: routed.id))
    }

    func testSyncedSessionWithoutCachedModelUsesTheRouterAndResolvesTheSubGroup() async {
        let inst = G.instance("A")
        let a = G.entry(inst, model: uniqueModel("a"))
        let b = G.entry(inst, model: uniqueModel("b"))
        let primary = G.group("p", members: [a])
        let sub = G.group("s", members: [b])
        use(G.config(instances: [inst], entries: [a, b], groups: [primary, sub], primary: primary.id, sub: sub.id))
        let sid = "sync-\(UUID())"
        fx.adopt(sid)
        let vm = AIChatViewModel()
        vm.ensureSessionBindingFromDefaults(sessionId: sid)
        let binding = store.binding(for: sid)
        XCTAssertEqual(binding?.primarySource, .group(groupId: primary.id, resolvedEntryId: a.id))
        XCTAssertEqual(binding?.subModelSource, .group(groupId: sub.id, resolvedEntryId: b.id))
        XCTAssertNil(store.inferenceConfig(for: sid), "no group thinking default, nothing written")
    }

    func testSyncedSessionKeepsAnExistingBinding() async {
        let inst = G.instance("A")
        let a = G.entry(inst, model: uniqueModel("a"))
        let b = G.entry(inst, model: uniqueModel("b"))
        let group = G.group("p", members: [a], thinking: .max)
        let sid = "sync-\(UUID())"
        fx.adopt(sid)
        let existing = SessionModelBinding(sessionId: sid, primarySource: .directEntry(modelEntryId: b.id),
                                           subModelSource: nil)
        use(G.config(instances: [inst], entries: [a, b], groups: [group], primary: group.id, bindings: [sid: existing]))
        AIChatViewModel().ensureSessionBindingFromDefaults(sessionId: sid)
        XCTAssertEqual(store.binding(for: sid), existing)
        XCTAssertNil(store.inferenceConfig(for: sid))
    }

    func testSyncedSessionGroupDefaultOverwritesAnExistingThinkingLevel() async {
        let inst = G.instance("A")
        let a = G.entry(inst, model: uniqueModel("a"))
        let group = G.group("p", members: [a], thinking: .high)
        use(G.config(instances: [inst], entries: [a], groups: [group], primary: group.id))
        let sid = "sync-\(UUID())"
        fx.adopt(sid)
        var cfg = SessionInferenceConfig()
        cfg.thinkingLevel = .low
        store.setInferenceConfig(cfg, for: sid)
        AIChatViewModel().ensureSessionBindingFromDefaults(sessionId: sid)
        XCTAssertEqual(store.inferenceConfig(for: sid)?.thinkingLevel, .high)
    }

    func testSyncedSessionWithNoAvailableMemberGetsNoBinding() async {
        let off = G.instance("off", enabled: false)
        let a = G.entry(off, model: uniqueModel("a"))
        let group = G.group("p", members: [a])
        use(G.config(instances: [off], entries: [a], groups: [group], primary: group.id))
        let sid = "sync-\(UUID())"
        AIChatViewModel().ensureSessionBindingFromDefaults(sessionId: sid)
        XCTAssertNil(store.binding(for: sid))
    }

    // MARK: New sessions

    func testNewSessionBindsToTheDefaultGroupAndRecordsItsModel() async {
        let inst = G.instance("A")
        let a = G.entry(inst, model: uniqueModel("a"))
        let b = G.entry(inst, model: uniqueModel("b"))
        let primary = G.group("p", members: [a], thinking: .high)
        let sub = G.group("s", members: [b])
        use(G.config(instances: [inst], entries: [a, b], groups: [primary, sub], primary: primary.id, sub: sub.id))
        var created: String?
        let token = NotificationCenter.default.addObserver(forName: .sessionDidCreate, object: nil, queue: nil) { note in
            created = note.object as? String
        }
        defer { NotificationCenter.default.removeObserver(token) }

        let (vm, sid) = await createSession()

        XCTAssertEqual(vm.sessionId, sid)
        XCTAssertEqual(AIChatViewModel.activeSessionId, sid)
        XCTAssertEqual(created, sid)
        let binding = store.binding(for: sid)
        XCTAssertEqual(binding?.primarySource, .group(groupId: primary.id, resolvedEntryId: a.id))
        XCTAssertEqual(binding?.subModelSource, .group(groupId: sub.id, resolvedEntryId: b.id))
        XCTAssertEqual(store.inferenceConfig(for: sid)?.thinkingLevel, .high)
        let modelId = await storedModelId(sid, notEqualTo: vm.selectedModel.id)
        XCTAssertEqual(modelId, a.model.id)

        let again = await vm.ensureSessionReturningId()
        XCTAssertEqual(again, sid, "idempotent once the session exists")
    }

    func testThinkingLevelPickedBeforeTheFirstSendIsKept() async {
        let inst = G.instance("A")
        let a = G.entry(inst, model: uniqueModel("a"), reasoning: true)
        let primary = G.group("p", members: [a], thinking: .high)
        use(G.config(instances: [inst], entries: [a], groups: [primary], primary: primary.id))
        let (_, sid) = await createSession { $0.setThinkingLevel(.low) }
        XCTAssertEqual(store.inferenceConfig(for: sid)?.thinkingLevel, .low)
    }

    func testLongPressGroupWinsOverTheDefaultGroup() async {
        let inst = G.instance("A")
        let a = G.entry(inst, model: uniqueModel("a"))
        let b = G.entry(inst, model: uniqueModel("b"))
        let primary = G.group("p", members: [a])
        let picked = G.group("picked", members: [b])
        use(G.config(instances: [inst], entries: [a, b], groups: [primary, picked], primary: primary.id))
        let (vm, sid) = await createSession { $0.initialGroupId = picked.id }
        XCTAssertEqual(store.binding(for: sid)?.primarySource, .group(groupId: picked.id, resolvedEntryId: b.id))
        let modelId = await storedModelId(sid, notEqualTo: vm.selectedModel.id)
        XCTAssertEqual(modelId, b.model.id)
    }

    func testWithoutADefaultGroupTheLastUsedModelIsBoundDirectly() async {
        let on = G.instance("on")
        let off = G.instance("off", enabled: false)
        let good = G.entry(on, model: uniqueModel("good"))
        let unusable = G.entry(off, model: uniqueModel("unusable"))
        use(G.config(instances: [on, off], entries: [good, unusable]))
        await fx.makeSession(modelId: good.model.id)
        try? await Task.sleep(nanoseconds: 30_000_000)
        await fx.makeSession(modelId: unusable.model.id)
        try? await Task.sleep(nanoseconds: 30_000_000)

        let (vm, sid) = await createSession()

        let binding = store.binding(for: sid)
        XCTAssertEqual(binding?.primarySource, .directEntry(modelEntryId: good.id))
        XCTAssertNil(binding?.subModelSource)
        let modelId = await storedModelId(sid, notEqualTo: vm.selectedModel.id)
        XCTAssertEqual(modelId, good.model.id)
    }

    func testDefaultGroupWithNoAvailableMemberFallsThroughToLastUsed() async {
        let on = G.instance("on")
        let off = G.instance("off", enabled: false)
        let good = G.entry(on, model: uniqueModel("good"))
        let dead = G.entry(off, model: uniqueModel("dead"))
        let primary = G.group("p", members: [dead], thinking: .high)
        use(G.config(instances: [on, off], entries: [good, dead], groups: [primary], primary: primary.id))
        await fx.makeSession(modelId: good.model.id)
        try? await Task.sleep(nanoseconds: 30_000_000)
        let (_, sid) = await createSession()
        XCTAssertEqual(store.binding(for: sid)?.primarySource, .directEntry(modelEntryId: good.id))
        XCTAssertNil(store.inferenceConfig(for: sid), "tier 2 doesn't seed a thinking level")
    }

    func testWithNoUsableHistoryTheNewestProviderAndTextModelAreUsed() async {
        let older = G.instance("older")
        let newest = G.instance("newest")
        let disabledNewer = G.instance("disabled", enabled: false)
        let olderText = G.entry(older, model: uniqueModel("older-text"))
        let text1 = G.entry(newest, model: uniqueModel("text-1"))
        let text2 = G.entry(newest, model: uniqueModel("text-2"), modality: [.textInput, .textOutput])
        let hidden = G.entry(newest, model: uniqueModel("zzz-hidden"), hidden: true)
        let image = G.entry(newest, model: uniqueModel("zz-image"), modality: [.textInput, .imageOutput])
        let disabledText = G.entry(disabledNewer, model: uniqueModel("disabled-text"))
        use(G.config(instances: [older, newest, disabledNewer],
                     entries: [olderText, text1, text2, hidden, image, disabledText]))
        let (_, sid) = await createSession()
        XCTAssertEqual(store.binding(for: sid)?.primarySource, .directEntry(modelEntryId: text2.id))
    }

    /// Pinned: "text output" excludes any model whose modality mentions image,
    /// audio or video OUTPUT, even when it also outputs text.
    func testMixedTextAndImageOutputModelsAreNotTreatedAsText() async {
        let inst = G.instance("only")
        let plain = G.entry(inst, model: uniqueModel("a-plain"))
        let mixed = G.entry(inst, model: uniqueModel("z-mixed"), modality: [.textInput, .textOutput, .imageOutput])
        let speech = G.entry(inst, model: uniqueModel("y-speech"), modality: [.textInput, .textOutput, .audioOutput])
        use(G.config(instances: [inst], entries: [plain, mixed, speech]))
        let (_, sid) = await createSession()
        XCTAssertEqual(store.binding(for: sid)?.primarySource, .directEntry(modelEntryId: plain.id))
    }

    func testNoUsableProviderLeavesTheSessionUnbound() async {
        let off = G.instance("off", enabled: false)
        let noKey = G.instance("nokey", type: .anthropic)
        let a = G.entry(off, model: uniqueModel("a"))
        let b = G.entry(noKey, model: uniqueModel("b"))
        use(G.config(instances: [off, noKey], entries: [a, b]))
        let (vm, sid) = await createSession()
        XCTAssertNil(store.binding(for: sid))
        let session = await ChatStore.shared.getSession(sid)
        XCTAssertEqual(session?.modelId, vm.selectedModel.id, "the placeholder model id stays")
    }

    // MARK: Reasoning support

    func testReasoningSupportFollowsTheBoundEntryOrAnyGroupMember() async {
        let inst = G.instance("A")
        let no = G.entry(inst, model: uniqueModel("no"), reasoning: false)
        let unknown = G.entry(inst, model: uniqueModel("unknown"), reasoning: nil)
        let yes = G.entry(inst, model: uniqueModel("yes"), reasoning: true)
        let mixed = G.group("mixed", members: [no, yes])
        let none = G.group("none", members: [no])
        func supports(_ source: SessionModelSource) -> Bool {
            let sid = "reason-\(UUID())"
            use(G.config(instances: [inst], entries: [no, unknown, yes], groups: [mixed, none],
                         bindings: [sid: SessionModelBinding(sessionId: sid, primarySource: source, subModelSource: nil)]))
            let vm = AIChatViewModel()
            vm.sessionId = sid
            return vm.currentModelSupportsReasoning
        }
        XCTAssertFalse(supports(.directEntry(modelEntryId: no.id)))
        XCTAssertTrue(supports(.directEntry(modelEntryId: unknown.id)))
        XCTAssertFalse(supports(.directEntry(modelEntryId: "missing")))
        XCTAssertTrue(supports(.group(groupId: mixed.id, resolvedEntryId: no.id)))
        XCTAssertFalse(supports(.group(groupId: none.id, resolvedEntryId: no.id)))
        XCTAssertTrue(supports(.group(groupId: "gone", resolvedEntryId: yes.id)))
        XCTAssertFalse(supports(.group(groupId: "gone", resolvedEntryId: no.id)))
    }
}
