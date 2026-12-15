import XCTest
@testable import Senko

/// The Photos editor on the Ask Senko chat panel (phase 4 Task 2): ImagesEditorModel's host and chat session, the panel's
/// ✕, closing and backgrounding mid-message (one step, the lock released, a parked selection back, then the close), a
/// picture that outlives Stop, senko-images routed by the chat that issued it, the chat list's "photos" rows and the
/// `-imagesAskFake` scripted chat. Ported from the old ImagesAskModelTests' close and background tests.
@MainActor
final class ImagesAskPanelTests: XCTestCase {
    override func setUp() async throws { try requireEnglishStrings() }

    override func tearDown() async throws { EditorDocumentCatalog.reset() }

    // MARK: Helpers

    private static let newLayer = "[{\"id\":\"layer.new.layer\",\"params\":{}}]"

    /// The image's panel on the harness's scripted chat, opened as the panel opens it.
    private func openPanel(_ editor: ImagesEditorModel, _ h: AgentLoopHarness, pictures: ImagesPictureGenerator? = nil,
                           withSelection: Bool = false) async throws -> (ImagesEditorHost, EditorChatSession) {
        editor.askLoadVM = { _ in h.vm }
        editor.askPictures = pictures ?? ScriptedImagesPictureGenerator(delay: .milliseconds(5))
        editor.openAsk(withSelection: withSelection)
        let host = try XCTUnwrap(editor.askHost)
        let session = try XCTUnwrap(editor.askSession)
        await session.open()
        XCTAssertTrue(session.isOpen)
        XCTAssertTrue(h.vm.editorHost === host)
        return (host, session)
    }

    /// Starts the harness's run on its seeded message as a send does (processing, the chat's current task, so Stop and
    /// detach cancel it) and waits until `landed` holds with the image held.
    private func runUntilHeld(_ editor: ImagesEditorModel, _ h: AgentLoopHarness, _ landed: () -> Bool) async throws -> Task<Void, Never> {
        h.vm.isProcessing = true
        let run = Task { _ = try? await h.vm.runAgentLoop() }
        h.vm.currentTask = run
        try await slidesAskWait { landed() && editor.askHolding }
        return run
    }

    private func select(_ editor: ImagesEditorModel, _ x: Int, _ y: Int, _ width: Int, _ height: Int) async {
        await editor.run("select.rect", ["x": .number(Double(x)), "y": .number(Double(y)), "width": .number(Double(width)),
                                         "height": .number(Double(height))])
        XCTAssertNil(editor.error)
    }

    private func addLayerCall(_ id: String) -> [AgentStreamEvent] {
        AgentScript.tool(id, ImagesAsk.toolName, ["action": "edit", "commands": Self.newLayer]) + [AgentScript.toolUse]
    }

    // MARK: Opening and closing

    /// The panel's Minimize mid-message: the panel goes and its chat stays attached, so the message runs on with Senko
    /// still holding the image and the Ask button ringing; Ask brings the panel back on the same chat (Stop reachable).
    /// A close, or the chat closing itself (the app going to the background), clears minimized. Closed, it does nothing.
    func testMinimizeKeepsTheMessageRunning() async throws {
        let editor = try await imagesAskEditor(self)
        let layers = editor.askLayers.count
        let h = AgentLoopHarness()
        await h.start()
        addTeardownBlock { await h.stop() }
        editor.minimizeAsk()
        XCTAssertFalse(editor.askMinimized, "nothing to minimize while closed")
        let (host, session) = try await openPanel(editor, h)
        h.seedUserTurn("Add layers")
        h.provider.script(.reply(addLayerCall("t1")))
        h.provider.script(.stall(AgentScript.text("Working")))
        let run = try await runUntilHeld(editor, h) { editor.askLayers.count == layers + 1 }

        editor.minimizeAsk()
        XCTAssertFalse(editor.askOpen, "the panel is hidden")
        XCTAssertTrue(editor.askMinimized)
        XCTAssertTrue(session.isOpen, "the chat stays attached")
        XCTAssertTrue(h.vm.editorHost === host)
        XCTAssertTrue(editor.askHost === host)
        try? await Task.sleep(for: .milliseconds(300))
        XCTAssertTrue(h.vm.isProcessing, "minimizing doesn't stop the message")
        XCTAssertFalse(run.isCancelled)
        XCTAssertTrue(editor.askHolding, "Senko still holds the image")
        XCTAssertTrue(editor.askWorking, "the Ask button rings while Senko works")

        editor.openAsk(withSelection: false)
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
        editor.openAsk(withSelection: false)
        await session.open()
        editor.minimizeAsk()
        XCTAssertTrue(editor.askMinimized)
        session.close()
        XCTAssertFalse(editor.askMinimized)
        XCTAssertFalse(editor.askOpen)
    }

    func testTheHeaderOpensThePanelOnTheImagesOwnChat() async throws {
        let editor = try await imagesAskEditor(self)
        editor.askLoadVM = { _ in AIChatViewModel() }
        editor.openAsk(withSelection: true)
        XCTAssertTrue(editor.askOpen)
        let host = try XCTUnwrap(editor.askHost)
        let session = try XCTUnwrap(editor.askSession)
        XCTAssertEqual(session.ref, host.documentRef)
        XCTAssertEqual(host.documentRef, DocumentRef(kind: "photos", id: editor.id.rawValue.uuidString, name: "Ask"))
        XCTAssertNil(host.state.chip, "nothing is selected: no chip")
        await select(editor, 8, 8, 16, 16)
        editor.openAsk(withSelection: true)
        XCTAssertTrue(editor.askHost === host, "one host per open image")
        XCTAssertTrue(editor.askSession === session, "and one chat")
        XCTAssertEqual(host.state.chip?.label, "Selection · 16 × 16 px")
        editor.openAsk(withSelection: false)
        XCTAssertNil(host.state.chip)
        editor.closeAsk()
        XCTAssertFalse(editor.askOpen)
        XCTAssertFalse(session.isOpen)
        XCTAssertTrue(editor.askHost === host, "closing keeps the host, so the chat reopens on the same image")
    }

    /// The editor going away (ImagesEditorView's @State teardown) drops the host and closes its chat.
    func testTheTeardownDropsAsk() async throws {
        let editor = try await imagesAskEditor(self)
        editor.askLoadVM = { _ in AIChatViewModel() }
        var teardown: ImagesAskTeardown? = ImagesAskTeardown()
        teardown?.model = editor
        editor.openAsk(withSelection: false)
        weak var host = editor.askHost
        XCTAssertNotNil(host)
        teardown = nil
        try await slidesAskWait(5) { editor.askHost == nil }
        XCTAssertFalse(editor.askOpen)
        XCTAssertNil(editor.askSession)
    }

    /// The panel's ✕ mid-message stops it (same as Stop): what landed is one step, the lock goes and Undo is offered.
    func testThePanelsCloseStopsTheMessageAsOneStep() async throws {
        let editor = try await imagesAskEditor(self)
        let layers = editor.askLayers.count, steps = editor.askHistory.count
        let h = AgentLoopHarness()
        await h.start()
        addTeardownBlock { await h.stop() }
        let (host, session) = try await openPanel(editor, h)
        h.seedUserTurn("Add layers")
        h.provider.script(.reply(addLayerCall("t1")))
        h.provider.script(.stall(AgentScript.text("Working")))
        let run = try await runUntilHeld(editor, h) { editor.askLayers.count == layers + 1 }
        XCTAssertTrue(host.state.senkoEditing)
        editor.closeAsk()
        XCTAssertFalse(editor.askOpen)
        XCTAssertFalse(session.isOpen)
        _ = await run.value
        await host.settled()
        XCTAssertFalse(editor.askHolding)
        XCTAssertFalse(editor.busy)
        XCTAssertFalse(host.state.senkoEditing)
        XCTAssertEqual(editor.askHistory.count, steps + 1)
        XCTAssertEqual(editor.askHistory.last, "Senko Edit")
        XCTAssertEqual(host.state.undo, .available)
    }

    // MARK: Closing the editor and backgrounding mid-message (Review Focus 2)

    /// Done mid-message: the panel's chat stops, the message squashes into one step with the parked selection back, the
    /// lock goes, then the image closes; reopened, History has the one step.
    func testCloseMidMessageSquashesThenCloses() async throws {
        let editor = try await imagesAskEditor(self)
        await select(editor, 8, 8, 16, 16)
        let box = editor.snapshot.document?.selectionBounds, channels = editor.askAlphaChannels
        let layers = editor.askLayers.count, steps = editor.askHistory.count
        let h = AgentLoopHarness()
        await h.start()
        addTeardownBlock { await h.stop() }
        let (host, session) = try await openPanel(editor, h)
        h.seedUserTurn("Add a layer")
        h.provider.script(.reply(addLayerCall("t1")))
        h.provider.script(.stall(AgentScript.text("Working")))
        let run = try await runUntilHeld(editor, h) { editor.askLayers.count == layers + 1 }
        XCTAssertFalse(editor.snapshot.document?.hasSelection ?? true, "chip off: the selection is parked")
        let closed = await editor.close()
        XCTAssertTrue(closed, "the close went ahead")
        XCTAssertTrue(editor.isEnded)
        XCTAssertFalse(session.isOpen, "the panel's chat closed")
        XCTAssertFalse(editor.askHolding, "the lock was released")
        XCTAssertFalse(editor.busy)
        XCTAssertNil(editor.askHost)
        XCTAssertFalse(editor.askOpen)
        XCTAssertFalse(host.state.senkoEditing)
        XCTAssertEqual(editor.askHistory.count, steps + 1, "squashed before the image closed")
        XCTAssertEqual(editor.askHistory.last, "Senko Edit")
        XCTAssertEqual(editor.snapshot.document?.selectionBounds, box, "the parked selection is back")
        XCTAssertEqual(editor.askAlphaChannels, channels)
        _ = await run.value
        // Reopened: the saved image has Senko's layer as one step.
        let owner = UUID()
        let reopened = try await editor.coordinator.open(editor.id, owner: owner)
        addTeardownBlock { try? await editor.coordinator.close(reopened.version.project, owner: owner, saving: false) }
        XCTAssertEqual(reopened.document?.flattenedLayers.count, layers + 1)
        XCTAssertEqual(reopened.document?.selectionBounds, box)
    }

    /// The app going to the background mid-message: the chat stops, what landed is one step with the selection back, the
    /// lock goes and the image saves; the panel's Undo is offered and takes the message back.
    func testBackgroundMidMessageSquashesAndSaves() async throws {
        let editor = try await imagesAskEditor(self)
        await select(editor, 8, 8, 16, 16)
        let box = editor.snapshot.document?.selectionBounds
        let layers = editor.askLayers.count, steps = editor.askHistory.count
        let h = AgentLoopHarness()
        await h.start()
        addTeardownBlock { await h.stop() }
        let (host, session) = try await openPanel(editor, h)
        h.seedUserTurn("Add layers")
        h.provider.script(.reply(addLayerCall("t1")))
        h.provider.script(.reply(addLayerCall("t2")))
        h.provider.script(.stall(AgentScript.text("Working")))
        let run = try await runUntilHeld(editor, h) { editor.askLayers.count == layers + 2 }
        await editor.enteredBackground()
        XCTAssertFalse(session.isOpen)
        XCTAssertFalse(editor.askOpen)
        XCTAssertFalse(editor.askHolding)
        XCTAssertFalse(editor.busy)
        XCTAssertEqual(editor.askHistory.count, steps + 1)
        XCTAssertEqual(editor.askHistory.last, "Senko Edit")
        XCTAssertEqual(editor.snapshot.document?.selectionBounds, box, "the parked selection is back")
        XCTAssertTrue(editor.snapshot.isSaved, "the image saved after the squash")
        _ = await run.value
        XCTAssertEqual(host.state.undo, .available, "a reopened panel offers the message's Undo")
        editor.openAsk(withSelection: false)
        XCTAssertTrue(editor.askHost === host)
        await host.undo()
        XCTAssertEqual(editor.askLayers.count, layers)
        XCTAssertEqual(editor.askHistory.count, steps)
    }

    /// A picture generation that ignores Stop keeps the host's message from ending. Past close()'s bound the host squashes
    /// what landed and lets go (`abandonHold`), so the image closes; that host never holds an image again.
    func testClosePastTheBoundStillCloses() async throws {
        let editor = try await imagesAskEditor(self)
        editor.askStopBound = .milliseconds(500)
        let layers = editor.askLayers.count, steps = editor.askHistory.count
        let gate = SlidesAskGate()
        let pictures = GatedImagesPictures(gate: gate)
        let h = AgentLoopHarness()
        await h.start()
        addTeardownBlock { @MainActor in
            gate.open()
            await h.stop()
        }
        let (host, _) = try await openPanel(editor, h, pictures: pictures)
        h.seedUserTurn("Add a layer and a picture")
        h.provider.script(.reply(addLayerCall("t1")))
        h.provider.script(.reply(AgentScript.tool("t2", ImagesAsk.pictureToolName, ["prompt": "A mountain", "mode": "new"]) + [AgentScript.toolUse]))
        let run = try await runUntilHeld(editor, h) { editor.askLayers.count == layers + 1 }
        try await slidesAskWait { pictures.requests.all.count == 1 }
        let closed = await editor.close()
        XCTAssertTrue(closed, "the close went ahead")
        XCTAssertFalse(editor.askHolding)
        XCTAssertFalse(editor.busy)
        XCTAssertFalse(host.state.senkoEditing)
        XCTAssertTrue(host.detached)
        XCTAssertEqual(editor.askHistory.count, steps + 1, "what landed was squashed before the image closed")
        XCTAssertEqual(editor.askHistory.last, "Senko Edit")
        gate.open()
        _ = await run.value
        await host.settled()
        XCTAssertEqual(editor.askLayers.count, layers + 1, "the late picture never landed")
        let late = await host.handle(name: ImagesAsk.toolName, argumentsJSON: AgentTranscript.json(["action": "edit", "commands": Self.newLayer]))
        XCTAssertFalse(late.success, "an abandoned host can't take a fresh hold")
    }

    /// Fix round 1 (I1): backgrounding with a picture that ignores Stop. Past the bound the host squashes what landed and
    /// lets go, so the image is saved with the parked selection back before the app suspends; opening the panel again
    /// replaces the abandoned host, and Senko can edit the image again.
    func testBackgroundPastTheBoundSavesAndAskStillWorks() async throws {
        let editor = try await imagesAskEditor(self)
        editor.askStopBound = .milliseconds(500)
        await select(editor, 8, 8, 16, 16)
        let box = editor.snapshot.document?.selectionBounds, channels = editor.askAlphaChannels
        let layers = editor.askLayers.count, steps = editor.askHistory.count
        let gate = SlidesAskGate()
        let pictures = GatedImagesPictures(gate: gate)
        let h = AgentLoopHarness()
        await h.start()
        addTeardownBlock { @MainActor in
            gate.open()
            await h.stop()
        }
        let (host, _) = try await openPanel(editor, h, pictures: pictures)
        h.seedUserTurn("Add a layer and a picture")
        h.provider.script(.reply(addLayerCall("t1")))
        h.provider.script(.reply(AgentScript.tool("t2", ImagesAsk.pictureToolName, ["prompt": "A mountain", "mode": "new"]) + [AgentScript.toolUse]))
        let run = try await runUntilHeld(editor, h) { editor.askLayers.count == layers + 1 }
        try await slidesAskWait { pictures.requests.all.count == 1 }
        await editor.enteredBackground()
        XCTAssertFalse(editor.askHolding, "the lock was released")
        XCTAssertFalse(editor.busy)
        XCTAssertTrue(host.detached)
        XCTAssertFalse(host.state.senkoEditing)
        XCTAssertTrue(editor.snapshot.isSaved, "the image saved before the app suspends")
        XCTAssertEqual(editor.askHistory.count, steps + 1)
        XCTAssertEqual(editor.askHistory.last, "Senko Edit")
        XCTAssertEqual(editor.snapshot.document?.selectionBounds, box, "the parked selection is back")
        XCTAssertEqual(editor.askAlphaChannels, channels)
        gate.open()
        _ = await run.value
        await host.settled()
        XCTAssertEqual(editor.askLayers.count, layers + 1, "the late picture never landed")
        // Back in the foreground: the panel gets a fresh host, which can hold and edit the image.
        editor.openAsk(withSelection: false)
        let fresh = try XCTUnwrap(editor.askHost)
        XCTAssertFalse(fresh === host, "the abandoned host is replaced")
        XCTAssertFalse(fresh.detached)
        fresh.beginMessage()
        let edit = await fresh.handle(name: ImagesAsk.toolName, argumentsJSON: AgentTranscript.json(["action": "edit", "commands": Self.newLayer]))
        XCTAssertTrue(edit.success, edit.text)
        fresh.endMessage(.completed)
        await fresh.settled()
        XCTAssertEqual(editor.askLayers.count, layers + 2)
        XCTAssertEqual(editor.askHistory.count, steps + 2)
        XCTAssertFalse(editor.askHolding)
    }

    /// An abandoned host never holds again, even on an image that is open and idle.
    func testAnAbandonedHostNeverHoldsAgain() async throws {
        let editor = try await imagesAskEditor(self)
        let host = try XCTUnwrap(ImagesEditorHost(editor: editor, pictures: ScriptedImagesPictureGenerator()))
        host.beginMessage()
        let first = await host.handle(name: ImagesAsk.toolName, argumentsJSON: AgentTranscript.json(["action": "edit", "commands": Self.newLayer]))
        XCTAssertTrue(first.success, first.text)
        XCTAssertTrue(editor.askHolding)
        await host.abandonHold()
        XCTAssertFalse(editor.askHolding)
        XCTAssertFalse(editor.busy)
        XCTAssertEqual(editor.askHistory.last, "Senko Edit")
        let late = await host.handle(name: ImagesAsk.toolName, argumentsJSON: AgentTranscript.json(["action": "edit", "commands": Self.newLayer]))
        XCTAssertFalse(late.success)
        XCTAssertFalse(editor.askHolding)
        host.endMessage(.stopped)
        await host.settled()
        XCTAssertFalse(editor.busy)
    }

    // MARK: senko-images routed by the issuing chat (controller ruling R3.2)

    /// The chat's senko-images write goes through the host only when it comes from that host's own chat session; another
    /// chat's write to the same image goes to the coordinator as before.
    func testSenkoImagesRoutesByTheIssuingChat() async throws {
        let editor = try await imagesAskEditor(self)
        let h = AgentLoopHarness()
        await h.start()
        addTeardownBlock { await h.stop() }
        let (host, _) = try await openPanel(editor, h)
        let mine = try XCTUnwrap(h.vm.sessionId)
        XCTAssertNil(ImagesEditorHost.messageHost(for: editor.id, session: mine), "no message, no routing")
        host.beginMessage()
        XCTAssertTrue(ImagesEditorHost.messageHost(for: editor.id, session: mine) === host, "the panel's own chat")
        XCTAssertNil(ImagesEditorHost.messageHost(for: editor.id, session: "another-chat"), "another chat's write isn't the message's")
        XCTAssertNil(ImagesEditorHost.messageHost(for: editor.id, session: nil))
        host.endMessage(.completed)
        await host.settled()
        XCTAssertNil(ImagesEditorHost.messageHost(for: editor.id, session: mine))
    }

    // MARK: The chat list

    /// A "photos" row opens its image with the panel (renamed: still), and a deleted image says no, so the row opens as a
    /// plain chat.
    func testTheChatListOpensTheImageWithThePanel() async throws {
        let editor = try await imagesAskEditor(self)
        let file = await editor.coordinator.projectURL(editor.id)
        let root = file.deletingLastPathComponent()
        ImagesEditorDocuments.register()
        XCTAssertEqual(EditorDocumentCatalog.stubTools(for: "photos").map(\.name), [ImagesAsk.toolName, ImagesAsk.pictureToolName])
        var shown: [URL] = []
        let ref = DocumentRef(kind: "photos", id: editor.id.rawValue.uuidString, name: "Ask")
        XCTAssertTrue(ImagesEditorDocuments.open(ref, in: root) { shown.append($0) })
        XCTAssertEqual(shown, [file])
        XCTAssertTrue(ImagesEditorDocuments.takeAskRequest(for: editor.id), "the library that opens it takes the panel request")
        XCTAssertFalse(ImagesEditorDocuments.takeAskRequest(for: editor.id), "once")
        // Fix round 1 (M2): the request is taken by whichever open comes next, so it never lingers for a later one.
        XCTAssertTrue(ImagesEditorDocuments.open(ref, in: root) { shown.append($0) })
        XCTAssertFalse(ImagesEditorDocuments.takeAskRequest(for: ImagesProjectID(UUID())), "another image's open")
        XCTAssertFalse(ImagesEditorDocuments.takeAskRequest(for: editor.id), "dropped by that open")

        await editor.rename(to: "Renamed")
        XCTAssertTrue(ImagesEditorDocuments.open(DocumentRef(kind: "photos", id: ref.id, name: "Ask"), in: root) { shown.append($0) },
                      "a rename keeps the row")
        XCTAssertTrue(ImagesEditorDocuments.takeAskRequest(for: editor.id))

        let deleted = await editor.delete()
        XCTAssertTrue(deleted)
        shown = []
        XCTAssertFalse(ImagesEditorDocuments.open(ref, in: root) { shown.append($0) }, "a deleted image opens as a plain chat")
        XCTAssertTrue(shown.isEmpty)
        XCTAssertFalse(ImagesEditorDocuments.takeAskRequest(for: editor.id))
        XCTAssertFalse(ImagesEditorDocuments.open(DocumentRef(kind: "photos", id: "not-a-uuid", name: "x"), in: root) { shown.append($0) })
        XCTAssertFalse(ImagesEditorDocuments.open(DocumentRef(kind: "slides", id: ref.id, name: "x"), in: root) { shown.append($0) })
    }

    // MARK: The scripted chat (-imagesAskFake)

    /// The UI tests' scripted model: a new message gets a new layer (or a picture: a selection fill when the note carries
    /// the chip, else a new picture); the tool's result gets one line.
    func testTheScriptedProviderPlaysTheOldUITestTurns() {
        let ask = AgentMessage(role: .user, parts: [.text("Add a layer")])
        func call(_ events: [AgentStreamEvent]) -> (String, [String: Any])? {
            for case .toolCallComplete(_, let name, let args, _) in events { return (name, args) }
            return nil
        }
        let layer = call(ScriptedEditorTurns.images([ask], picture: false))
        XCTAssertEqual(layer?.0, ImagesAsk.toolName)
        XCTAssertEqual(layer?.1["action"] as? String, "edit")
        let picture = call(ScriptedEditorTurns.images([ask], picture: true))
        XCTAssertEqual(picture?.0, ImagesAsk.pictureToolName)
        XCTAssertEqual(picture?.1["mode"] as? String, "new")
        let noted = AgentMessage(role: .user, parts: [.text("Fill it"), .text("\n\n\(EditorContextNote.open)\nImage: Ask, 64x64 px\nSelected: Selection · 16 × 16 px\n\(EditorContextNote.close)")])
        let fill = call(ScriptedEditorTurns.images([noted], picture: true))
        XCTAssertEqual(fill?.1["mode"] as? String, "selection")
        let result = AgentMessage(role: .user, parts: [.toolResult(id: "t", name: ImagesAsk.toolName, content: "{}", isError: false)])
        let reply = ScriptedEditorTurns.images([ask, AgentMessage(role: .assistant, parts: []), result], picture: false)
        let text = reply.compactMap { if case .textDelta(let t) = $0 { return t } else { return nil } }.joined()
        XCTAssertEqual(text, "I added a new layer.")
    }

    // MARK: The expanded window's side column

    /// In an expanded window (an iPad, the unfolded Duo) the panel is a column on the trailing edge and the editor moves
    /// over for it: the canvas ends where the panel starts. The real editor in a 1000×800 window, after one message that
    /// added a layer (Updated by Senko, Undo). With TEST_RUNNER_SENKO_SHOT_DIR it draws ios-photos-side-hosted(-dark).png.
    func testTheExpandedWindowPutsThePanelBesideTheCanvas() async throws {
        let hosting = SlidesHosting()
        try await hosting.waitForScene()
        let editor = try await imagesAskEditor(self, width: 800, height: 600)
        let h = AgentLoopHarness()
        await h.start()
        addTeardownBlock { await h.stop(); await hosting.tearDown() }
        let (host, _) = try await openPanel(editor, h)
        h.seedUserTurn("Add a layer")
        h.provider.script(.reply(addLayerCall("t1")))
        h.provider.script(.reply(AgentScript.text("I added a new layer.") + [AgentScript.endTurn]))
        try await h.vm.runAgentLoop()
        await host.settled()
        XCTAssertEqual(host.state.undo, .available)
        let size = CGSize(width: 1000, height: 800)
        let window = hosting.host(ImagesEditorView(model: editor, sideRailOverride: false) {}.environment(\.windowSize, size), width: size.width,
                                  height: size.height, safeArea: false) // an expanded window has no Duo rail inset
        for _ in 0..<100 where hosting.element("images.ask.panel", in: window) == nil || hosting.element("images.canvas", in: window) == nil {
            hosting.settle(window, turns: 1)
            try await Task.sleep(for: .milliseconds(100))
        }
        hosting.settle(window, turns: 10)
        let panel = try XCTUnwrap(hosting.element("images.ask.panel", in: window), "the panel is open").accessibilityFrame
        let canvas = try XCTUnwrap(hosting.element("images.canvas", in: window)).accessibilityFrame
        XCTAssertNil(hosting.element("images.ask.grabber", in: window), "a side column, not the sheet")
        XCTAssertGreaterThan(panel.minX, size.width / 3, "on the trailing side")
        XCTAssertGreaterThan(canvas.width, 200, "the canvas keeps its room")
        XCTAssertLessThanOrEqual(canvas.maxX, panel.minX + 1, "the canvas isn't covered: \(canvas) panel \(panel)")
        XCTAssertNotNil(hosting.element("images.ask.minimize", in: window), "Minimize in the column's header")
        hosting.shot(window, "ios-photos-side-hosted")
    }
}

/// A senko_picture generator that waits for `gate` and ignores Stop (a request already sent), as a slow network would.
struct GatedImagesPictures: ImagesPictureGenerator, @unchecked Sendable {
    let gate: SlidesAskGate
    let requests: ImagesPictureRequests

    @MainActor
    init(gate: SlidesAskGate) {
        self.gate = gate
        requests = ImagesPictureRequests()
    }

    @MainActor
    func generate(prompt: String, size: String, quality: String) async throws -> Data {
        requests.append(.init(prompt: prompt, size: size, quality: quality, reference: nil))
        await gate.wait()
        return ScriptedSlidesImageGenerator.png(width: 64, height: 64)
    }

    @MainActor
    func edit(prompt: String, reference: Data, size: String, quality: String) async throws -> Data {
        requests.append(.init(prompt: prompt, size: size, quality: quality, reference: reference))
        await gate.wait()
        return ScriptedSlidesImageGenerator.png(width: 64, height: 64)
    }
}
