import AppIntents
import XCTest
@testable import Senko

/// Pulls the value an intent returned out of its opaque result.
func charIntentValue<T>(_ result: Any, as: T.Type = T.self) -> T? {
    var seen = 0
    func search(_ value: Any) -> T? {
        seen += 1
        if seen > 2_000 { return nil }
        if let hit = value as? T { return hit }
        for child in Mirror(reflecting: value).children {
            if let hit = search(child.value) { return hit }
        }
        return nil
    }
    return search(result)
}

/// Black-box pins for the App Intents' entities and run results (BI spec §5),
/// driven through `perform()` and the entity queries against real stores.
@MainActor
final class IntentBehaviourCharacterizationTests: XCTestCase {
    private var fixture: SharedSessionFixture!
    private var switches: KeepAliveSwitches!
    private var defaultsSnapshot: DefaultsSnapshot!

    override func setUp() async throws {
        fixture = SharedSessionFixture()
        switches = KeepAliveSwitches()
        defaultsSnapshot = DefaultsSnapshot(["shortcutDiag.pendingRuns.v1", "shortcutDiag.notifiedRuns.v1"])
        UserDefaults.standard.removeObject(forKey: "shortcutDiag.pendingRuns.v1")
        // Nothing here should post a real notification.
        BackgroundKeepAliveManager.shared.backgroundNotificationsEnabled = false
        Bundle.setLanguage("en")
    }

    override func tearDown() async throws {
        await fixture.cleanUp()
        switches.restore()
        defaultsSnapshot.restore()
        let lang = UserDefaults.standard.string(forKey: "appLanguage") ?? ""
        Bundle.setLanguage(lang.isEmpty ? nil : lang)
    }

    private func pendingRecords() -> [String: Any] {
        UserDefaults.standard.data(forKey: "shortcutDiag.pendingRuns.v1").flatMap(CharJSON.object) ?? [:]
    }

    // MARK: Quick Task

    func testQuickTaskRawValuesTitlesAndPrompts() {
        XCTAssertEqual(QuickTask.allCases.map(\.rawValue), [
            "analyzeSleep", "healthReport", "checkWeather", "morningBriefing",
            "checkCalendar", "takePhoto", "setAlarm", "controlHome",
        ])
        // Case titles are pinned by AppIntentsMetadataContractTests.
        for task in QuickTask.allCases {
            XCTAssertEqual(QuickTask(rawValue: task.rawValue), task)
            XCTAssertFalse(task.prompt.trimmingCharacters(in: .whitespaces).isEmpty, task.rawValue)
        }
        // The prompts name the device tool the task relies on (model-facing contract, R11).
        let tools: [QuickTask: String] = [
            .analyzeSleep: "apple-healthkit", .healthReport: "apple-healthkit", .checkWeather: "apple-weather",
            .morningBriefing: "apple-calendar", .checkCalendar: "apple-calendar", .takePhoto: "apple-media",
            .controlHome: "apple-homekit",
        ]
        for (task, tool) in tools { XCTAssertTrue(task.prompt.contains(tool), "\(task.rawValue) names \(tool)") }
        XCTAssertTrue(QuickTask.setAlarm.prompt.contains("5 minutes"))
    }

    // MARK: Prompt Result

    func testPromptResultIdentityAndDefaults() {
        let result = SendPromptResult(sessionId: "sid-1", modelName: "Model X", status: "Running", isNewSession: true)
        XCTAssertEqual(result.id, "sid-1")
        XCTAssertEqual(result.sessionId, "sid-1")
        XCTAssertEqual(result.runId, "")
        XCTAssertEqual(result.prompt, "")
        XCTAssertEqual(result.responseText, "")
        XCTAssertEqual(result.modelName, "Model X")
        XCTAssertEqual(result.status, "Running")
        XCTAssertTrue(result.isNewSession)
    }

    // MARK: Model selection

    func testModelSelectionIdsSubtitlesQueryAndBindings() async throws {
        typealias G = ProviderGraph
        await SharedProviderConfigSwap.settleLaunchBootstrap()
        let on = G.instance("Alpha")
        let off = G.instance("Beta", enabled: false)
        let visible = G.entry(on, model: "alpha-visible")
        let hidden = G.entry(on, model: "alpha-hidden", hidden: true)
        let disabled = G.entry(off, model: "beta-model")
        let group = G.group("Team", members: [visible, disabled])
        let single = G.group("Solo", members: [visible])
        let empty = G.group("Empty", members: [])
        let swap = SharedProviderConfigSwap(G.config(instances: [on, off], entries: [visible, hidden, disabled],
                                                     groups: [group, single, empty]))
        defer { swap.restore() }

        let ge = ModelSelectionEntity(group: group)
        XCTAssertEqual(ge.id, "group:\(group.id)")
        XCTAssertEqual(ge.displayName, "Team")
        XCTAssertEqual(ge.subtitle, "Group · 2 models")
        XCTAssertEqual(ModelSelectionEntity(group: single).subtitle, "Group · 1 model")
        let ee = ModelSelectionEntity(entry: visible)
        XCTAssertEqual(ee.id, "entry:\(visible.compositeKey)")
        XCTAssertEqual(ee.displayName, "Display alpha-visible")
        XCTAssertEqual(ee.subtitle, "\(visible.model.provider) · alpha-visible")

        let query = ModelSelectionEntityQuery()
        // Stored ids resolve even when the provider is disabled.
        let resolved = try await query.entities(for: ["entry:\(disabled.compositeKey)", "group:\(group.id)",
                                                      "entry:nope", "group:nope", "bogus"])
        XCTAssertEqual(resolved.map(\.id), ["entry:\(disabled.compositeKey)", "group:\(group.id)"])

        let suggested = try await query.suggestedEntities()
        let suggestedIds = suggested.items.map(\.id)
        XCTAssertEqual(suggestedIds, ["group:\(group.id)", "group:\(single.id)", "group:\(empty.id)",
                                      "entry:\(visible.compositeKey)"],
                       "groups first, then offerable entries only (no hidden, no disabled provider)")
        XCTAssertEqual(suggested.sections.map { $0.description.map { String(localized: $0.title) } ?? "<untitled>" }, ["Model Groups", "Alpha"])

        let matched = try await query.entities(matching: "ALPHA")
        XCTAssertEqual(matched.items.map(\.id), ["entry:\(visible.compositeKey)"])
        let exact = try await query.entities(matching: "entry:\(disabled.compositeKey)")
        XCTAssertEqual(exact.items.map(\.id), ["entry:\(disabled.compositeKey)"])

        let store = ProviderConfigStore.shared
        let gb = try XCTUnwrap(ge.toSessionModelBinding(sessionId: "s", store: store))
        guard case .group(let gid, let resolvedEntry) = gb.primarySource else { return XCTFail("group binding") }
        XCTAssertEqual(gid, group.id)
        XCTAssertEqual(resolvedEntry, visible.id, "the group's first member")
        XCTAssertNil(ModelSelectionEntity(group: empty).toSessionModelBinding(sessionId: "s", store: store))
        let eb = try XCTUnwrap(ee.toSessionModelBinding(sessionId: "s", store: store))
        guard case .directEntry(let entryId, let key) = eb.primarySource else { return XCTFail("entry binding") }
        XCTAssertEqual(entryId, visible.id)
        XCTAssertEqual(key, visible.compositeKey)
    }

    // MARK: User message entity

    func testUserMessageEntitiesSkipToolResultRowsAndTruncatePreviews() async throws {
        let sid = await fixture.makeSession(title: "Retry source")
        let long = String(repeating: "abcdefghij", count: 9) // 90 chars
        await fixture.append([
            SessionRows.user(sid, "  first question  ", at: 1),
            SessionRows.row(sid, .assistant, [SessionRows.call("shell_execute", id: "t1")], at: 2),
            SessionRows.row(sid, .user, [SessionRows.result("ok", id: "t1")], at: 3),
            SessionRows.assistant(sid, "done", at: 4),
            SessionRows.user(sid, long, at: 5),
            SessionRows.row(sid, .user, [.text("   ")], at: 6),
        ])
        let all = await UserMessageEntity.loadFromDB(sessionId: sid, sessionTitle: "Retry source")
        XCTAssertEqual(all.map(\.id), ["\(sid):0", "\(sid):1", "\(sid):2"])
        XCTAssertEqual(all.map(\.index), [1, 2, 3])
        XCTAssertEqual(all.map(\.preview), ["first question", String(long.prefix(80)) + "…", "(attachment)"])
        XCTAssertEqual(Set(all.map(\.sessionTitle)), ["Retry source"])

        let picked = try await UserMessageEntityQuery().entities(for: ["\(sid):1", "garbage", "\(sid):x"])
        XCTAssertEqual(picked.map(\.id), ["\(sid):1"])
        XCTAssertEqual(picked.first?.sessionTitle, "Retry source")
    }

    // MARK: Retry Run

    private func cachedVM(for sid: String) async -> AIChatViewModel {
        let (vm, _) = ViewModelCache.shared.getOrCreate(for: sid)
        vm.kernelStatus = .booted
        vm.titleGenAttempts = 3
        vm.agentProviderOverride = { entry in
            let p = ScriptedAgentProvider(model: entry.model)
            p.script(.reply(AgentScript.text("Retried answer")))
            return p
        }
        await vm.loadSession()
        return vm
    }

    func testRetryWithoutUserMessagesReturnsErrorAndClearsItsTraces() async throws {
        let bka = BackgroundKeepAliveManager.shared
        bka.enhancedBackgroundEnabled = true
        bka.backgroundSpeakEnabled = true
        let sid = await fixture.makeSession(title: "Assistant only")
        await fixture.append([SessionRows.assistant(sid, "hello", at: 1)])
        _ = await cachedVM(for: sid)

        var intent = RetryRunIntent()
        intent.session = SessionEntity(id: sid, displayName: "Assistant only", modelId: "")
        intent.message = nil
        intent.files = nil
        intent.waitForResult = false
        intent.sendCompletionNotification = false
        let raw = try await intent.perform()
        let result = try XCTUnwrap(charIntentValue(raw, as: SendPromptResult.self))
        XCTAssertEqual(result.status, "Error")
        XCTAssertEqual(result.modelName, "N/A")
        XCTAssertEqual(result.sessionId, sid)
        XCTAssertFalse(result.isNewSession)
        XCTAssertTrue(pendingRecords().isEmpty, "pending record cleared on the early return")
        XCTAssertFalse(SessionActivityTracker.shared.activeSessions.contains(sid), "eager activation dropped")
    }

    func testRetryRetriesFromTheMessageChosenInThePicker() async throws {
        typealias G = ProviderGraph
        let h = AgentLoopHarness()
        await h.start(title: "Retry picker")
        addTeardownBlock { @MainActor in await h.stop() }
        let sid = h.sid
        await h.fx.append([
            SessionRows.user(sid, "first question", at: 1),
            SessionRows.row(sid, .assistant, [SessionRows.call("shell_execute", id: "t1")], at: 2),
            SessionRows.row(sid, .user, [SessionRows.result("ok", id: "t1")], at: 3),
            SessionRows.assistant(sid, "done", at: 4),
            SessionRows.user(sid, "second question", at: 5),
            SessionRows.assistant(sid, "answer", at: 6),
        ])
        let vm = await cachedVM(for: sid)
        defer { vm.cancel() }

        // What the Shortcuts picker offers and the user taps.
        let pickedList = try await UserMessageEntityQuery().entities(for: ["\(sid):1"])
        let picked = try XCTUnwrap(pickedList.first)
        XCTAssertEqual(picked.preview, "second question")

        var intent = RetryRunIntent()
        intent.session = SessionEntity(id: sid, displayName: "Retry picker", modelId: "")
        intent.message = picked
        intent.files = nil
        intent.waitForResult = false
        intent.sendCompletionNotification = false
        let raw = try await intent.perform()
        let result = try XCTUnwrap(charIntentValue(raw, as: SendPromptResult.self))
        XCTAssertEqual(result.status, "Retrying")
        XCTAssertFalse(result.isNewSession)
        // BI R12 (picker index vs runtime list) does not reproduce on a loaded
        // session: the transcript loader folds tool-result rows into the
        // assistant bubble. Pinned as the correct mapping.
        XCTAssertEqual(result.prompt, "second question")
    }

    // MARK: Follow Up

    func testFollowUpWaitsAndReportsCompleted() async throws {
        let h = AgentLoopHarness()
        await h.start(title: "Follow target")
        addTeardownBlock { @MainActor in await h.stop() }
        let sid = h.sid
        await h.fx.append([SessionRows.user(sid, "earlier", at: 1), SessionRows.assistant(sid, "earlier answer", at: 2)])
        let vm = await cachedVM(for: sid)
        _ = vm

        var intent = FollowUpSessionIntent()
        intent.session = SessionEntity(id: sid, displayName: "Follow target", modelId: "")
        intent.prompt = "and then?"
        intent.files = nil
        intent.waitForResult = true
        intent.sendCompletionNotification = false
        // `perform()` hands the wait to the system's background task, which only runs for an intent the system started.
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let run = try IntentAgentRun(directory: folder)
        defer {
            run.releaseProgress()
            try? FileManager.default.removeItem(at: folder)
        }
        let raw = try await intent.performTask(run: run)
        let result = try XCTUnwrap(charIntentValue(raw, as: SendPromptResult.self))
        XCTAssertEqual(result.status, "Completed")
        XCTAssertFalse(result.isNewSession)
        XCTAssertEqual(result.sessionId, sid)
        XCTAssertEqual(result.prompt, "and then?")
        XCTAssertEqual(result.responseText, "Retried answer")
        XCTAssertEqual(result.runId, run.record.id)
        XCTAssertTrue(pendingRecords().isEmpty, "record cleared with waitForResult.done")
    }

    // MARK: Response text

    func testResponseTextSkipsBridgeTurnsAndHasFallbacks() async {
        let answered = await fixture.makeSession(title: "Answered")
        await fixture.append([
            SessionRows.user(answered, "q", at: 1),
            SessionRows.assistant(answered, "  The answer  ", at: 2),
            SessionRows.assistant(answered, RawMessage.internalBridgeTexts[0], at: 3),
        ])
        let toolOnly = await fixture.makeSession(title: "Tool only")
        await fixture.append([
            SessionRows.user(toolOnly, "q", at: 1),
            SessionRows.row(toolOnly, .assistant, [SessionRows.call("shell_execute", id: "t9")], at: 2),
        ])
        let none = await fixture.makeSession(title: "Nothing")
        await fixture.append([SessionRows.user(none, "q", at: 1)])

        let vmA = await cachedVM(for: answered)
        let vmT = await cachedVM(for: toolOnly)
        let vmN = await cachedVM(for: none)
        XCTAssertEqual(SendPromptIntent.extractResponseText(from: vmA), "The answer")
        XCTAssertEqual(SendPromptIntent.extractResponseText(from: vmT), "Task completed.")
        XCTAssertEqual(SendPromptIntent.extractResponseText(from: vmN), "No response.")
        XCTAssertEqual(SendPromptIntent.noResponseText, "No response.")
    }

    // MARK: List / status / open

    func testListSessionsLineFormat() async throws {
        let titled = await fixture.makeSession(title: "Char list title")
        let untitled = await fixture.makeSession(title: nil)
        let raw = try await ListSessionsIntent().perform()
        let value = try XCTUnwrap(charIntentValue(raw, as: String.self))
        let lines = value.components(separatedBy: "\n")
        let line = try XCTUnwrap(lines.first { $0.hasSuffix(" — \(titled)") })
        XCTAssertNotNil(line.range(of: #"^Char list title \([^()]+\) — "#, options: .regularExpression), line)
        let bare = try XCTUnwrap(lines.first { $0.hasSuffix(" — \(untitled)") })
        XCTAssertTrue(bare.hasPrefix("Untitled ("), bare)
    }

    func testSessionStatusWithAndWithoutACachedViewModel() async throws {
        let sid = await fixture.makeSession(title: "Status target")
        await fixture.append([
            SessionRows.user(sid, "q", at: 1),
            SessionRows.assistant(sid, "Stored reply", at: 2),
        ])
        ViewModelCache.shared.remove(sessionId: sid)
        var intent = GetSessionStatusIntent()
        intent.sessionID = sid
        var raw: Any = try await intent.perform()
        var status = try XCTUnwrap(charIntentValue(raw, as: SessionStatus.self))
        XCTAssertEqual(status.id, sid)
        XCTAssertEqual(status.sessionId, sid)
        XCTAssertEqual(status.title, "Status target")
        XCTAssertEqual(status.modelName, fixture.modelId, "stored model id without a binding")
        XCTAssertFalse(status.isRunning)
        XCTAssertEqual(status.lastMessage, "Stored reply")
        XCTAssertEqual(status.lastTool, "")

        _ = await cachedVM(for: sid)
        SessionActivityTracker.shared.setActive(sid, source: "char-test")
        defer { SessionActivityTracker.shared.setInactive(sid, source: "char-test") }
        raw = try await intent.perform()
        status = try XCTUnwrap(charIntentValue(raw, as: SessionStatus.self))
        XCTAssertTrue(status.isRunning)
        XCTAssertEqual(status.lastMessage, "Stored reply")

        intent.sessionID = "missing-\(UUID().uuidString)"
        raw = try await intent.perform()
        status = try XCTUnwrap(charIntentValue(raw, as: SessionStatus.self))
        XCTAssertEqual(status.title, "Untitled")
        XCTAssertEqual(status.modelName, "unknown")
        XCTAssertEqual(status.lastMessage, "")
    }

    func testOpenSessionBuffersThenPostsTheRoute() async throws {
        let store = NotificationNavigationStore.shared
        _ = store.takePending()
        let sid = "char-open-\(UUID().uuidString)"
        let posted = expectation(forNotification: Notification.Name("openSessionFromIntent"), object: nil) { note in
            note.userInfo?["sessionId"] as? String == sid
        }
        _ = try await OpenSessionIntent(session: SessionEntity(id: sid, displayName: "x", modelId: "")).perform()
        await fulfillment(of: [posted], timeout: 2)
        // The mounted ContentView consumes the post (warm path) and marks the
        // buffered copy handled, so nothing is left to replay at launch.
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertNil(store.takePending())
        XCTAssertTrue(store.handledRecently)
        store.setPending(sid)
        XCTAssertEqual(store.takePending(), sid)
        XCTAssertNil(store.takePending(), "one-shot")
        XCTAssertEqual(Notification.Name.openSessionFromIntent.rawValue, "openSessionFromIntent")
    }

    func testNavigationStoreHandledWindow() {
        let store = NotificationNavigationStore.shared
        store.setPending("a")
        store.markHandled()
        XCTAssertNil(store.takePending(), "handled clears the buffer")
        XCTAssertTrue(store.handledRecently)
    }

    // MARK: Shortcut source note

    func testShortcutSourceNoteIsAHiddenSystemReminder() {
        let note = SendPromptIntent.shortcutSourceNote
        XCTAssertTrue(note.hasPrefix("<system-reminder>"))
        XCTAssertTrue(note.hasSuffix("</system-reminder>"))
        XCTAssertTrue(note.contains("Shortcuts automation"))
        XCTAssertTrue(note.contains("confirm"))
    }
}
