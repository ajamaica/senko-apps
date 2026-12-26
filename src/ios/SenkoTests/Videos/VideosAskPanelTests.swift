import XCTest
@testable import Senko

/// The Videos editor on the Ask Senko chat panel (phase 4 Task 4): VideosModel's host and chat session, the entry points'
/// chip, the panel's ✕, Done and backgrounding mid-message (one step, the lock released, then the close), a message that
/// outlives Stop, the chat list's "videos" rows and the `-videosAskFake` scripted chat. Ported from the old
/// VideosAskModelTests' close, background and teardown tests.
@MainActor
final class VideosAskPanelTests: XCTestCase {
    override func setUp() async throws { try requireEnglishStrings() }

    override func tearDown() async throws { EditorDocumentCatalog.reset() }

    // MARK: Helpers

    private func tint(_ clip: Int64) -> String {
        "[{\"id\":\"effects.apply\",\"params\":{\"clips\":[\(clip)],\"effect\":\"tint\"}}]"
    }

    private func editCall(_ id: String, _ commands: String) -> [AgentStreamEvent] {
        AgentScript.tool(id, VideosAsk.toolName, ["action": "edit", "commands": commands]) + [AgentScript.toolUse]
    }

    /// The project's panel on the harness's scripted chat, opened as the panel opens it.
    private func openPanel(_ editor: VideosModel, _ h: AgentLoopHarness,
                           scope: VideosAskScope? = .sequence) async throws -> (VideosEditorHost, EditorChatSession) {
        editor.askLoadVM = { _ in h.vm }
        editor.openAsk(scope: scope)
        let host = try XCTUnwrap(editor.askHost)
        let session = try XCTUnwrap(editor.askSession)
        await session.open()
        XCTAssertTrue(session.isOpen)
        XCTAssertTrue(h.vm.editorHost === host)
        return (host, session)
    }

    /// Starts the harness's run on its seeded message as a send does (processing, the chat's current task, so Stop and
    /// detach cancel it) and waits until `landed` holds with the editor held.
    private func runUntilHeld(_ editor: VideosModel, _ h: AgentLoopHarness, _ landed: () -> Bool) async throws -> Task<Void, Never> {
        h.vm.isProcessing = true
        let run = Task { _ = try? await h.vm.runAgentLoop() }
        h.vm.currentTask = run
        try await slidesAskWait(30) { landed() && editor.askHolding }
        return run
    }

    /// The editor's Done, which goes on in the background while Ask stops: waits until the project is closed.
    private func closeAndWait(_ editor: VideosModel) async throws {
        editor.close()
        try await slidesAskWait(30) { !editor.open && !editor.busy }
    }

    // MARK: Opening and closing

    /// The panel's Minimize mid-message: the panel goes and its chat stays attached, so the message runs on with Senko
    /// still holding the editor and the Ask button ringing; Ask brings the panel back on the same chat (Stop reachable).
    /// A close, or the chat closing itself (the app going to the background), clears minimized. Closed, it does nothing.
    func testMinimizeKeepsTheMessageRunning() async throws {
        let editor = try await videosAskEditor(self)
        let past = editor.askPast, matte = editor.askMatte
        let h = AgentLoopHarness()
        await h.start()
        addTeardownBlock { await h.stop() }
        editor.minimizeAsk()
        XCTAssertFalse(editor.askMinimized, "nothing to minimize while closed")
        let (host, session) = try await openPanel(editor, h)
        h.seedUserTurn("Tint it")
        h.provider.script(.reply(editCall("t1", tint(matte))))
        h.provider.script(.stall(AgentScript.text("Working")))
        let run = try await runUntilHeld(editor, h) { editor.askPast.count > past.count }

        editor.minimizeAsk()
        XCTAssertFalse(editor.askOpen, "the panel is hidden")
        XCTAssertTrue(editor.askMinimized)
        XCTAssertTrue(session.isOpen, "the chat stays attached")
        XCTAssertTrue(h.vm.editorHost === host)
        XCTAssertTrue(editor.askHost === host)
        try? await Task.sleep(for: .milliseconds(300))
        XCTAssertTrue(h.vm.isProcessing, "minimizing doesn't stop the message")
        XCTAssertFalse(run.isCancelled)
        XCTAssertTrue(editor.askHolding, "Senko still holds the editor")
        XCTAssertTrue(editor.askWorking, "the Ask button rings while Senko works")

        editor.openAsk(scope: .sequence)
        XCTAssertTrue(editor.askOpen, "Ask brings the panel back")
        XCTAssertFalse(editor.askMinimized)
        XCTAssertTrue(editor.askSession === session && session.isOpen, "on the same chat")

        editor.minimizeAsk()
        editor.closeAsk()
        XCTAssertFalse(editor.askMinimized, "a close clears minimized")
        XCTAssertFalse(session.isOpen, "and stops the message")
        _ = await run.value
        await host.settled()
        XCTAssertFalse(editor.askHolding)
        try await slidesAskWait { !editor.askWorking }
        editor.minimizeAsk()
        XCTAssertFalse(editor.askMinimized, "closed: nothing to minimize")

        // The chat closing itself while minimized (the app going to the background) clears it too.
        editor.openAsk(scope: .sequence)
        await session.open()
        editor.minimizeAsk()
        XCTAssertTrue(editor.askMinimized)
        session.close()
        XCTAssertFalse(editor.askMinimized)
        XCTAssertFalse(editor.askOpen)
    }

    /// The header opens the panel on the project's own chat (one host and chat per open project); the chip follows the
    /// entry point's scope, the whole sequence being none; ✕ keeps the host.
    func testTheHeaderOpensThePanelOnTheProjectsOwnChat() async throws {
        let editor = try await videosAskEditor(self)
        let id = try XCTUnwrap(editor.projectID)
        let matte = editor.askMatte
        editor.askLoadVM = { _ in AIChatViewModel() }
        editor.openAsk(scope: .sequence)
        XCTAssertTrue(editor.askOpen)
        let host = try XCTUnwrap(editor.askHost)
        let session = try XCTUnwrap(editor.askSession)
        XCTAssertEqual(session.ref, host.documentRef)
        XCTAssertEqual(host.documentRef, DocumentRef(kind: "videos", id: id.uuidString, name: "Transport fixture"))
        XCTAssertNil(host.state.chip, "the whole sequence: no chip")
        editor.openAsk(scope: .clip(id: matte, name: "Color Matte"))
        XCTAssertTrue(editor.askHost === host, "one host per open project")
        XCTAssertTrue(editor.askSession === session, "and one chat")
        XCTAssertEqual(host.state.chip?.label, "Clip · Color Matte")
        editor.closeAsk()
        XCTAssertFalse(editor.askOpen)
        XCTAssertFalse(session.isOpen)
        XCTAssertTrue(editor.askHost === host, "closing keeps the host, so the chat reopens on the same project")
    }

    /// The panel's chat is the session the host routes senko-videos by.
    func testTheHostRoutesByThePanelsChat() async throws {
        let editor = try await videosAskEditor(self)
        let h = AgentLoopHarness()
        await h.start()
        addTeardownBlock { await h.stop() }
        let (host, _) = try await openPanel(editor, h)
        XCTAssertNotNil(h.vm.sessionId)
        XCTAssertEqual(host.chatSessionID(), h.vm.sessionId)
    }

    /// Before the project's id is known (the open's update hasn't read it yet), nothing opens: the entries wait.
    func testNothingOpensBeforeTheProjectIsKnown() {
        let editor = VideosModel()
        editor.open = true
        XCTAssertNil(editor.projectID)
        XCTAssertFalse(editor.askEntryEnabled, "the entries wait for the project's id")
        editor.openAsk()
        XCTAssertFalse(editor.askOpen)
        XCTAssertNil(editor.askHost)
    }

    /// The screen going away without Done (VideosScreen's @State teardown) drops the host and closes its chat.
    func testTheTeardownDropsAsk() async throws {
        let editor = try await videosAskEditor(self)
        editor.askLoadVM = { _ in AIChatViewModel() }
        var teardown: VideosAskTeardown? = VideosAskTeardown()
        teardown?.model = editor
        editor.openAsk()
        XCTAssertNotNil(editor.askHost)
        teardown = nil
        try await slidesAskWait(5) { editor.askHost == nil }
        XCTAssertFalse(editor.askOpen)
        XCTAssertNil(editor.askSession)
    }

    /// The panel's ✕ mid-message stops it (same as Stop): what landed is one step, the lock goes and Undo is offered.
    func testThePanelsCloseStopsTheMessageAsOneStep() async throws {
        let editor = try await videosAskEditor(self)
        let past = editor.askPast, matte = editor.askMatte
        let h = AgentLoopHarness()
        await h.start()
        addTeardownBlock { await h.stop() }
        let (host, session) = try await openPanel(editor, h)
        h.seedUserTurn("Tint it")
        h.provider.script(.reply(editCall("t1", tint(matte))))
        h.provider.script(.stall(AgentScript.text("Working")))
        let run = try await runUntilHeld(editor, h) { editor.askPast.count > past.count }
        XCTAssertTrue(host.state.senkoEditing)
        editor.closeAsk()
        XCTAssertFalse(editor.askOpen)
        XCTAssertFalse(session.isOpen)
        _ = await run.value
        await host.settled()
        XCTAssertFalse(editor.askHolding)
        XCTAssertFalse(editor.busy)
        XCTAssertFalse(host.state.senkoEditing)
        XCTAssertEqual(editor.askPast, past + ["Senko Edit"])
        XCTAssertEqual(host.state.undo, .available)
    }

    // MARK: Done and backgrounding mid-message (Review Focus 2)

    /// Done mid-message: the panel's chat stops, the message squashes into one step and saves, the lock goes, then the
    /// project closes; reopened, History has the one step.
    func testDoneMidMessageSquashesThenCloses() async throws {
        let editor = try await videosAskEditor(self)
        let project = try await videosAskFixtureProject(editor)
        let past = editor.askPast, matte = editor.askMatte
        let h = AgentLoopHarness()
        await h.start()
        addTeardownBlock { await h.stop() }
        let (host, session) = try await openPanel(editor, h)
        h.seedUserTurn("Tint it")
        h.provider.script(.reply(editCall("t1", tint(matte))))
        h.provider.script(.stall(AgentScript.text("Working")))
        let run = try await runUntilHeld(editor, h) { editor.askPast.count > past.count }
        try await closeAndWait(editor)
        XCTAssertNil(editor.error, "no error")
        XCTAssertFalse(session.isOpen, "the panel's chat closed")
        XCTAssertFalse(editor.askHolding, "the lock was released")
        XCTAssertNil(editor.askHost)
        XCTAssertFalse(editor.askOpen)
        XCTAssertFalse(host.state.senkoEditing)
        XCTAssertEqual(editor.askPast, past + ["Senko Edit"], "squashed before the project closed")
        let effects = editor.askVideo.array.map { $0["items"].array.map { $0["effects"] } }
        _ = await run.value
        // Reopened: the saved project has Senko's change (History is the editor session's own).
        editor.open(project)
        try await slidesAskWait(30) { editor.open && !editor.busy && editor.projectID == project.id }
        XCTAssertEqual(editor.askVideo.array.map { $0["items"].array.map { $0["effects"] } }, effects, "saved before the project closed")
    }

    /// The app going to the background mid-message: the chat stops, what landed is one step (saved), the lock goes; the
    /// panel's Undo is offered and takes the message back.
    func testBackgroundMidMessageSquashesAndSaves() async throws {
        let editor = try await videosAskEditor(self)
        let past = editor.askPast, matte = editor.askMatte
        let h = AgentLoopHarness()
        await h.start()
        addTeardownBlock { await h.stop() }
        let (host, session) = try await openPanel(editor, h)
        h.seedUserTurn("Tint it")
        h.provider.script(.reply(editCall("t1", tint(matte))))
        h.provider.script(.stall(AgentScript.text("Working")))
        let run = try await runUntilHeld(editor, h) { editor.askPast.count > past.count }
        await editor.enteredBackground()
        XCTAssertFalse(session.isOpen)
        XCTAssertFalse(editor.askOpen)
        XCTAssertFalse(editor.askHolding)
        XCTAssertFalse(editor.busy)
        XCTAssertEqual(editor.askPast, past + ["Senko Edit"])
        XCTAssertFalse(editor.snapshot["project"]["dirty"].flag, "saved")
        _ = await run.value
        XCTAssertEqual(host.state.undo, .available, "a reopened panel offers the message's Undo")
        editor.openAsk()
        XCTAssertTrue(editor.askHost === host)
        await host.undo()
        XCTAssertEqual(editor.askPast, past)
    }

    /// A message that outlives Stop (a tool call already sent) keeps the host holding the editor. Past Done's bound the
    /// host squashes what landed and lets go (`abandonHold`), so the project closes; that host never holds again.
    func testDonePastTheBoundStillCloses() async throws {
        let editor = try await videosAskEditor(self)
        editor.askStopBound = .milliseconds(500)
        let past = editor.askPast, matte = editor.askMatte
        editor.askLoadVM = { _ in AIChatViewModel() }
        editor.openAsk()
        let host = try XCTUnwrap(editor.askHost)
        // A message the panel's chat doesn't end: Stop never reaches it.
        host.beginMessage()
        let first = await host.handle(name: VideosAsk.toolName, argumentsJSON: AgentTranscript.json(["action": "edit", "commands": tint(matte)]))
        XCTAssertTrue(first.success, first.text)
        XCTAssertTrue(editor.askHolding)
        try await closeAndWait(editor)
        XCTAssertNil(editor.error)
        XCTAssertFalse(editor.askHolding)
        XCTAssertTrue(host.detached)
        XCTAssertFalse(host.state.senkoEditing)
        XCTAssertEqual(editor.askPast, past + ["Senko Edit"], "what landed was squashed before the project closed")
        let late = await host.handle(name: VideosAsk.toolName, argumentsJSON: AgentTranscript.json(["action": "edit", "commands": tint(matte)]))
        XCTAssertFalse(late.success, "an abandoned host can't take a fresh hold")
        host.endMessage(.stopped)
        await host.settled()
    }

    /// Backgrounding with a message that outlives Stop: past the bound the host squashes and lets go, so the project is
    /// saved before the app suspends; opening the panel again replaces the abandoned host, which can edit again.
    func testBackgroundPastTheBoundSavesAndAskStillWorks() async throws {
        let editor = try await videosAskEditor(self)
        editor.askStopBound = .milliseconds(500)
        let past = editor.askPast, matte = editor.askMatte
        editor.askLoadVM = { _ in AIChatViewModel() }
        editor.openAsk()
        let host = try XCTUnwrap(editor.askHost)
        host.beginMessage()
        let first = await host.handle(name: VideosAsk.toolName, argumentsJSON: AgentTranscript.json(["action": "edit", "commands": tint(matte)]))
        XCTAssertTrue(first.success, first.text)
        await editor.enteredBackground()
        XCTAssertFalse(editor.askHolding, "the lock was released")
        XCTAssertFalse(editor.busy)
        XCTAssertTrue(host.detached)
        XCTAssertEqual(editor.askPast, past + ["Senko Edit"])
        XCTAssertFalse(editor.snapshot["project"]["dirty"].flag, "saved before the app suspends")
        host.endMessage(.stopped)
        await host.settled()
        editor.openAsk()
        let fresh = try XCTUnwrap(editor.askHost)
        XCTAssertFalse(fresh === host, "the abandoned host is replaced")
        XCTAssertFalse(fresh.detached)
        fresh.beginMessage()
        let blur = "[{\"id\":\"effects.apply\",\"params\":{\"clips\":[\(matte)],\"effect\":\"gaussian_blur\"}}]"
        let edit = await fresh.handle(name: VideosAsk.toolName, argumentsJSON: AgentTranscript.json(["action": "edit", "commands": blur]))
        XCTAssertTrue(edit.success, edit.text)
        fresh.endMessage(.completed)
        await fresh.settled()
        XCTAssertEqual(editor.askPast, past + ["Senko Edit", "Senko Edit"])
        XCTAssertFalse(editor.askHolding)
    }

    // MARK: The chat list (Review Focus 5)

    /// A "videos" row asks for its project (renamed: still), and a deleted project says no, so the row opens as a plain
    /// chat. The editor that gets the request and already shows the project opens its panel.
    func testTheChatListOpensTheProjectWithThePanel() async throws {
        let editor = try await videosAskEditor(self)
        let project = try await videosAskFixtureProject(editor)
        let library = project.root.deletingLastPathComponent()
        editor.askLoadVM = { _ in AIChatViewModel() }
        VideosEditorDocuments.register()
        XCTAssertEqual(EditorDocumentCatalog.stubTools(for: "videos").map(\.name), [VideosAsk.toolName])
        var shown: [UUID] = []
        let ref = DocumentRef(kind: "videos", id: project.id.uuidString, name: "Transport fixture")
        XCTAssertTrue(VideosEditorDocuments.open(ref, in: library) { shown.append($0) })
        XCTAssertEqual(shown, [project.id])
        editor.openFromChat(project.id)
        XCTAssertTrue(editor.askOpen, "showing the project: the panel opens")
        XCTAssertNil(editor.chatRequest)

        await editor.rename("Renamed")
        XCTAssertTrue(VideosEditorDocuments.open(DocumentRef(kind: "videos", id: ref.id, name: "Transport fixture"), in: library) { shown.append($0) },
                      "a rename keeps the row")

        editor.dropAsk()
        try await closeAndWait(editor)
        try FileManager.default.removeItem(at: project.root)
        shown = []
        XCTAssertFalse(VideosEditorDocuments.open(ref, in: library) { shown.append($0) }, "a deleted project opens as a plain chat")
        XCTAssertTrue(shown.isEmpty)
        XCTAssertFalse(VideosEditorDocuments.open(DocumentRef(kind: "videos", id: "not-a-uuid", name: "x"), in: library) { shown.append($0) })
        XCTAssertFalse(VideosEditorDocuments.open(DocumentRef(kind: "photos", id: ref.id, name: "x"), in: library) { shown.append($0) })
    }

    /// Fix round 1 (I1): a chat-list tap reaches one window, the one that claims the request; another window's editor, with
    /// a project open, is never closed or given a panel. The claiming window's editor opens the project with its panel.
    func testAChatTapReachesOnlyTheWindowThatClaimedIt() async throws {
        // Window A shows the fixture; window B shows nothing yet.
        let a = try await videosAskEditor(self)
        let fixture = try await videosAskFixtureProject(a)
        let b = VideosModel()
        b.askLoadVM = { _ in AIChatViewModel() }
        await b.perform { b.snapshot = try await b.worker.create(name: "Other", preset: "landscape", fps: 30); b.open = true; try await b.update() }?.value
        let other = try XCTUnwrap(b.projectID)
        b.close()
        // Closing renders the project's thumbnail first; on a loaded CI machine the close didn't finish within 30 s.
        try await slidesAskWait(90) { (!b.open && !b.busy) || b.error != nil }
        XCTAssertNil(b.error, "closing window B's project")
        addTeardownBlock { @MainActor in
            b.dropAsk()
            // A busy editor refuses Done (`perform`): work still running goes first.
            for _ in 0..<1500 where b.busy { try? await Task.sleep(for: .milliseconds(20)) }
            b.close()
            try? await slidesAskWait(30) { !b.open && !b.busy }
            try? FileManager.default.removeItem(at: VideosWorker.directory().appendingPathComponent(other.uuidString))
        }

        let registry = SenkoWindowRegistry(), coordinator = DeepLinkCoordinator()
        let windowA = SenkoWindowContext(), windowB = SenkoWindowContext()
        for context in [windowA, windowB] { context.registry = registry }
        registry.candidate = { WindowCandidate(id: $0.id, isKey: $0.id == windowA.id, isForeground: true,
                                               sessionIds: $0.id == windowB.id ? ["chatB"] : ["chatA"]) }
        registry.register(windowA)
        registry.register(windowB)
        coordinator.requestVideoProject(other, from: "chatB")
        // Each window's presenter tries; only B's claim succeeds and only B's editor gets the request.
        for (window, editor) in [(windowA, a), (windowB, b)] where coordinator.claim(.videoProject, for: window) {
            editor.openFromChat(other)
        }
        // The panel opens partway through the open's refresh (the id is read before the still is rendered): the open has
        // landed once the editor is free again.
        for _ in 0..<300 where !(b.open && b.projectID == other && b.askOpen && !b.busy) { try await Task.sleep(for: .milliseconds(100)) }
        XCTAssertTrue(b.open, "B opened the project: \(String(describing: b.error))")
        XCTAssertEqual(b.projectID, other)
        XCTAssertTrue(b.askOpen, "with the panel")
        XCTAssertTrue(a.open, "window A's project stays open")
        XCTAssertEqual(a.projectID, fixture.id)
        XCTAssertFalse(a.askOpen)
        XCTAssertNil(a.chatRequest)
        XCTAssertNil(b.chatRequest)
    }

    /// Fix round 1 (M2): a request that can't open (its project gone) is dropped, so a later manual open shows no panel
    /// and a later close opens nothing; a request overtaken by the person opening another project is dropped too.
    func testAChatRequestThatCantOpenIsDropped() async throws {
        let editor = try await videosAskEditor(self)
        let fixture = try await videosAskFixtureProject(editor)
        editor.askLoadVM = { _ in AIChatViewModel() }
        try await closeAndWait(editor)
        editor.openFromChat(UUID())
        try await slidesAskWait(10) { editor.chatRequest == nil }
        XCTAssertFalse(editor.open, "nothing opened")
        editor.open(fixture)
        try await slidesAskWait(30) { editor.open && !editor.busy && editor.projectID == fixture.id }
        XCTAssertFalse(editor.askOpen, "a manual open shows no panel")
        try await closeAndWait(editor)
        XCTAssertFalse(editor.open, "and closing opens nothing")

        // The person opens another project first: the chat's request goes.
        editor.openFromChat(UUID())
        editor.open(fixture)
        try await slidesAskWait(30) { editor.open && !editor.busy && editor.projectID == fixture.id }
        try await slidesAskWait(10) { editor.chatRequest == nil }
        XCTAssertFalse(editor.askOpen)
    }

    // MARK: The scripted chat (-videosAskFake)

    /// The UI tests' scripted model: a new message gets a fade into V1's first clip (from the context note's clip list);
    /// the tool's result gets one line, or fourteen with `long`.
    func testTheScriptedProviderPlaysTheOldUITestTurns() {
        let note = "\n\n\(EditorContextNote.open)\nProject: Transport fixture\n- clip 7, V1, 0:00–0:06, Color Matte\n\(EditorContextNote.close)"
        let ask = AgentMessage(role: .user, parts: [.text("Add a fade"), .text(note)])
        var call: (String, [String: Any])?
        for case .toolCallComplete(_, let name, let args, _) in ScriptedEditorTurns.videos([ask], long: false) { call = (name, args) }
        XCTAssertEqual(call?.0, VideosAsk.toolName)
        XCTAssertEqual(call?.1["action"] as? String, "edit")
        XCTAssertEqual(call?.1["commands"] as? String, "[{\"id\":\"sequence.applyVideoTransition\",\"params\":{\"clip\":7,\"edge\":\"in\"}}]")
        let result = AgentMessage(role: .user, parts: [.toolResult(id: "t", name: VideosAsk.toolName, content: "{}", isError: false)])
        func text(_ events: [AgentStreamEvent]) -> String {
            events.compactMap { if case .textDelta(let t) = $0 { return t } else { return nil } }.joined()
        }
        XCTAssertEqual(text(ScriptedEditorTurns.videos([ask, AgentMessage(role: .assistant, parts: []), result], long: false)),
                       "I added a fade at the start.")
        let long = text(ScriptedEditorTurns.videos([ask, AgentMessage(role: .assistant, parts: []), result], long: true))
        XCTAssertTrue(long.hasPrefix("Line 1: ") && long.contains("Line 14: "), long)
        // `slow`'s script: the fade in's result gets a fade out of the same clip, and that one's result the closing line.
        var firstID = ""
        for case .toolCallComplete(let id, _, _, _) in ScriptedEditorTurns.videos([ask], long: false, fadeOut: true) { firstID = id }
        XCTAssertTrue(firstID.hasPrefix("videos-in-"), firstID)
        let afterIn = [ask, AgentMessage(role: .assistant, parts: []),
                       AgentMessage(role: .user, parts: [.toolResult(id: firstID, name: VideosAsk.toolName, content: "{}", isError: false)])]
        var out: [String: Any]?
        var outID = ""
        for case .toolCallComplete(let id, _, let args, _) in ScriptedEditorTurns.videos(afterIn, long: false, fadeOut: true) { out = args; outID = id }
        XCTAssertEqual(out?["commands"] as? String, "[{\"id\":\"sequence.applyVideoTransition\",\"params\":{\"clip\":7,\"edge\":\"out\"}}]")
        let afterOut = afterIn + [AgentMessage(role: .assistant, parts: []),
                                  AgentMessage(role: .user, parts: [.toolResult(id: outID, name: VideosAsk.toolName, content: "{}", isError: false)])]
        XCTAssertEqual(text(ScriptedEditorTurns.videos(afterOut, long: false, fadeOut: true)), "I added a fade in and out.")
    }
    // MARK: The expanded window's side column

    /// In an expanded window (an iPad, the unfolded Duo) the panel is a column on the trailing edge and the editor moves
    /// over for it: the monitor and the timeline end where the panel starts. The real screen in a 1000×800 window, after
    /// one message that tinted the first clip (Updated by Senko, Undo). With TEST_RUNNER_SENKO_SHOT_DIR it draws
    /// ios-videos-side-hosted(-dark).png.
    func testTheExpandedWindowPutsThePanelBesideTheEditor() async throws {
        let hosting = SlidesHosting()
        try await hosting.waitForScene()
        let editor = try await videosAskEditor(self)
        let h = AgentLoopHarness()
        await h.start()
        addTeardownBlock { await h.stop(); await hosting.tearDown() }
        let (host, _) = try await openPanel(editor, h)
        h.seedUserTurn("Tint the first clip")
        h.provider.script(.reply(editCall("t1", tint(editor.askMatte))))
        h.provider.script(.reply(AgentScript.text("I tinted the first clip.") + [AgentScript.endTurn]))
        try await h.vm.runAgentLoop()
        await host.settled()
        XCTAssertEqual(host.state.undo, .available)
        let size = CGSize(width: 1000, height: 800)
        let window = hosting.host(VideosScreen(model: editor, sideRailOverride: false).environment(\.windowSize, size), width: size.width,
                                  height: size.height, safeArea: false) // an expanded window has no Duo rail inset
        for _ in 0..<100 where hosting.element("videos.ask.panel", in: window) == nil || hosting.element("videos.monitor", in: window) == nil {
            hosting.settle(window, turns: 1)
            try await Task.sleep(for: .milliseconds(100))
        }
        hosting.settle(window, turns: 10)
        let panel = try XCTUnwrap(hosting.element("videos.ask.panel", in: window), "the panel is open").accessibilityFrame
        let monitor = try XCTUnwrap(hosting.element("videos.monitor", in: window)).accessibilityFrame
        let timeline = try XCTUnwrap(hosting.element("videos.timeline.panel", in: window)).accessibilityFrame
        XCTAssertNil(hosting.element("videos.ask.grabber", in: window), "a side column, not the sheet")
        XCTAssertGreaterThan(panel.minX, size.width / 3, "on the trailing side")
        XCTAssertLessThanOrEqual(monitor.maxX, panel.minX + 1, "the monitor isn't covered: \(monitor) panel \(panel)")
        XCTAssertLessThanOrEqual(timeline.maxX, panel.minX + 1, "the timeline isn't covered: \(timeline) panel \(panel)")
        XCTAssertNotNil(hosting.element("videos.ask.minimize", in: window), "Minimize in the column's header")
        hosting.shot(window, "ios-videos-side-hosted")
    }
}
