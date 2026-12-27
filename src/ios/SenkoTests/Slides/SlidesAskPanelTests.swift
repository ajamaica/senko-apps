import SwiftUI
import XCTest
@testable import Senko

/// The Slides editor on the Ask Senko chat panel (phase 3 Task 3): DeckModel's host and chat session, closing and
/// backgrounding mid-message (one step, the deck let go, then the close), the chat list's "slides" rows, and the
/// generator pieces the old Ask image tests covered.
@MainActor
final class SlidesAskPanelTests: XCTestCase {
    private var hosting: SlidesHosting!

    override func setUp() async throws {
        try requireEnglishStrings()
        hosting = SlidesHosting()
    }

    override func tearDown() async throws {
        EditorDocumentCatalog.reset()
        await hosting.tearDown()
    }

    // MARK: Helpers

    private let one = "[{\"id\":\"insert.textBox\",\"params\":{\"text\":\"One\",\"rect\":[40,40,300,50]}}]"

    /// The deck's panel on the harness's scripted chat, opened as the panel opens it.
    private func openPanel(_ model: DeckModel, _ h: AgentLoopHarness, images: SlidesImageGenerator = ScriptedSlidesImageGenerator()) async throws
        -> (SlidesEditorHost, EditorChatSession) {
        model.askLoadVM = { _ in h.vm }
        model.askImages = images
        model.openAsk(withSelection: false)
        let host = try XCTUnwrap(model.askHost)
        let session = try XCTUnwrap(model.askSession)
        await session.open()
        XCTAssertTrue(session.isOpen)
        XCTAssertTrue(h.vm.editorHost === host)
        return (host, session)
    }

    /// Starts the harness's run on its seeded message as a send does (processing, the chat's current task, so Stop and
    /// detach cancel it) and waits until Senko's first edit holds the deck.
    private func runUntilHeld(_ model: DeckModel, _ h: AgentLoopHarness) async throws -> Task<Void, Never> {
        h.vm.isProcessing = true
        let run = Task { _ = try? await h.vm.runAgentLoop() }
        h.vm.currentTask = run
        try await slidesAskWait { slidesAskTexts(model).contains("One") && model.askHolding }
        return run
    }

    // MARK: Opening and closing

    /// The panel's Minimize mid-message: the panel goes and its chat stays attached, so the message runs on with Senko
    /// still holding the deck and the Ask button ringing; Ask brings the panel back on the same chat (Stop reachable).
    /// A close, or the chat closing itself (the app going to the background), clears minimized. Closed, it does nothing.
    func testMinimizeKeepsTheMessageRunning() async throws {
        let model = try await hosting.model()
        let h = AgentLoopHarness()
        await h.start()
        addTeardownBlock { await h.stop() }
        model.minimizeAsk()
        XCTAssertFalse(model.askMinimized, "nothing to minimize while closed")
        let (host, session) = try await openPanel(model, h)
        h.seedUserTurn("Add a box")
        h.provider.script(.reply(AgentScript.tool("t1", SlidesAsk.toolName, ["action": "edit", "commands": one]) + [AgentScript.toolUse]))
        h.provider.script(.stall(AgentScript.text("Working")))
        let run = try await runUntilHeld(model, h)

        model.minimizeAsk()
        XCTAssertFalse(model.askOpen, "the panel is hidden")
        XCTAssertTrue(model.askMinimized)
        XCTAssertTrue(session.isOpen, "the chat stays attached")
        XCTAssertTrue(h.vm.editorHost === host)
        XCTAssertTrue(model.askHost === host)
        try? await Task.sleep(for: .milliseconds(300))
        XCTAssertTrue(h.vm.isProcessing, "minimizing doesn't stop the message")
        XCTAssertFalse(run.isCancelled)
        XCTAssertTrue(model.askHolding, "Senko still holds the deck")
        XCTAssertTrue(model.askWorking, "the Ask button rings while Senko works")

        model.openAsk(withSelection: false)
        XCTAssertTrue(model.askOpen, "Ask brings the panel back")
        XCTAssertFalse(model.askMinimized)
        XCTAssertTrue(model.askSession === session && session.isOpen, "on the same chat")

        model.minimizeAsk()
        model.closeAsk()
        XCTAssertFalse(model.askMinimized, "a close clears minimized")
        XCTAssertFalse(session.isOpen, "and stops the message")
        _ = await run.value
        await host.settled()
        XCTAssertFalse(model.askHolding)
        try await slidesAskWait { !model.askWorking }
        model.minimizeAsk()
        XCTAssertFalse(model.askMinimized, "closed: nothing to minimize")

        // The chat closing itself while minimized (the app going to the background) clears it too.
        model.openAsk(withSelection: false)
        await session.open()
        model.minimizeAsk()
        XCTAssertTrue(model.askMinimized)
        session.close()
        XCTAssertFalse(model.askMinimized)
        XCTAssertFalse(model.askOpen)
    }

    func testTheTopBarOpensThePanelOnTheDecksOwnChat() async throws {
        let model = try await hosting.model(textBox: true)
        model.askLoadVM = { _ in AIChatViewModel() }
        model.openAsk(withSelection: false)
        XCTAssertTrue(model.askOpen)
        let host = try XCTUnwrap(model.askHost)
        let session = try XCTUnwrap(model.askSession)
        XCTAssertEqual(session.ref, host.documentRef)
        XCTAssertEqual(host.documentRef, DocumentRef(kind: "slides", id: try XCTUnwrap(model.snapshot?.projectID).uuidString, name: "Ribbon"))
        XCTAssertNil(host.state.chip, "the top bar and the ribbon open the panel empty")
        XCTAssertEqual(host.state.contextLine, "Slide 1 of 1", "the context line comes from the host")
        model.openAsk(withSelection: true)
        XCTAssertTrue(model.askHost === host, "one host per open deck")
        XCTAssertTrue(model.askSession === session, "and one chat")
        XCTAssertTrue(host.state.chip?.label.hasSuffix(" · Slide 1") == true, host.state.chip?.label ?? "")
        model.closeAsk()
        XCTAssertFalse(model.askOpen)
        XCTAssertFalse(session.isOpen)
        XCTAssertTrue(model.askHost === host, "closing keeps the host, so the chat reopens on the same document")
    }

    /// The host holds the deck strongly: another deck opening in place and back() drop it, so neither leaks.
    func testTheHostGoesWithItsDeck() async throws {
        let model = try await hosting.model()
        model.askLoadVM = { _ in AIChatViewModel() }
        model.openAsk(withSelection: false)
        weak var first = model.askHost
        XCTAssertNotNil(first)
        await model.create("Another")
        XCTAssertNil(model.askHost, "another deck opened in place drops the old deck's Ask")
        XCTAssertFalse(model.askOpen)
        XCTAssertNil(first, "and it is released")
        model.openAsk(withSelection: false)
        weak var second = model.askHost
        XCTAssertEqual(second?.projectID, model.snapshot?.projectID)
        await model.back()
        XCTAssertNil(model.askHost)
        XCTAssertNil(second, "back() releases it")
    }

    /// The editor going away (DeckScreen's @State teardown) drops the host and closes its chat.
    func testTheTeardownDropsAsk() async throws {
        let model = try await hosting.model()
        model.askLoadVM = { _ in AIChatViewModel() }
        var teardown: DeckAskTeardown? = DeckAskTeardown()
        teardown?.model = model
        model.openAsk(withSelection: false)
        weak var host = model.askHost
        XCTAssertNotNil(host)
        teardown = nil
        try await slidesAskWait(5) { model.askHost == nil }
        XCTAssertFalse(model.askOpen)
        XCTAssertNil(host)
    }

    // MARK: The expanded window's side column

    /// Fix round 1 (I3): in an expanded window (an iPad, the unfolded Duo) the panel is a column on the trailing edge and
    /// the editor moves over for it: the canvas ends where the panel starts, so nothing of the slide is under it. The
    /// real DeckScreen, opened from a document chat (the panel opens with the deck), in a 1000×800 window.
    func testTheExpandedWindowPutsThePanelBesideTheCanvas() async throws {
        try await hosting.waitForScene()
        let model = try await hosting.model()
        let id = try XCTUnwrap(model.snapshot?.projectID)
        await model.back()
        let size = CGSize(width: 1000, height: 800)
        let window = hosting.host(DeckScreen(initialProject: id, opensAsk: true, sideRailOverride: false)
                                    .environment(\.windowSize, size), width: size.width, height: size.height,
                                safeArea: false) // the Duo host's rail inset isn't part of an expanded window
        // The editor's own tasks (load, open, the chat) run on the main actor between these waits.
        for _ in 0..<200 where hosting.element("slides.ask.panel", in: window) == nil || hosting.element("slides.canvas", in: window) == nil {
            hosting.settle(window, turns: 1)
            try await Task.sleep(for: .milliseconds(100))
        }
        hosting.settle(window, turns: 10)
        let panel = try XCTUnwrap(hosting.element("slides.ask.panel", in: window), "the panel opened with the deck").accessibilityFrame
        let canvas = try XCTUnwrap(hosting.element("slides.canvas", in: window)).accessibilityFrame
        XCTAssertNil(hosting.element("slides.ask.grabber", in: window), "a side column, not the sheet")
        // The column is sideWidth wide (its composer has 8 pt either side). On the Duo test host UIKit keeps a bar rail on
        // the window's right edge, which the column stays clear of; an unfolded Duo or an iPad has none.
        let composer = try XCTUnwrap(hosting.element("slides.ask.composer", in: window)).accessibilityFrame
        XCTAssertEqual(composer.width, EditorChatPanelPlacement.sideWidth(windowWidth: size.width) - 16, accuracy: 1)
        XCTAssertGreaterThan(panel.minX, size.width / 3, "on the trailing side")
        XCTAssertGreaterThan(canvas.width, 200, "the canvas keeps its room")
        XCTAssertLessThanOrEqual(canvas.maxX, panel.minX + 1, "the canvas isn't covered: \(canvas) panel \(panel)")
        XCTAssertNotNil(hosting.element("slides.ask.minimize", in: window), "Minimize in the column's header")
        hosting.shot(window, "ios-slides-side-hosted")
    }

    /// Hosts the real DeckScreen on a new deck: `frame` is the window, `windowSize` what the editor is told the window
    /// is (`\.windowSize`, which picks Ask's placement).
    private func hostDeck(frame: CGSize, windowSize: CGSize, opensAsk: Bool = false) async throws -> UIWindow {
        try await hosting.waitForScene()
        let model = try await hosting.model()
        let id = try XCTUnwrap(model.snapshot?.projectID)
        await model.back()
        return hosting.host(DeckScreen(initialProject: id, opensAsk: opensAsk, sideRailOverride: false)
                                .environment(\.windowSize, windowSize).environment(\.horizontalSizeClass, .regular), width: frame.width, height: frame.height,
                            safeArea: false)
    }

    /// Waits (the editor's tasks run on the main actor between the waits) until `done` holds.
    private func wait(_ window: UIWindow, _ what: String, _ done: () -> Bool) async throws {
        for _ in 0..<200 where !done() {
            hosting.settle(window, turns: 1)
            try await Task.sleep(for: .milliseconds(100))
        }
        hosting.settle(window, turns: 4)
        XCTAssertTrue(done(), what)
    }

    private func activate(_ id: String, in window: UIWindow) throws {
        let element = try XCTUnwrap(hosting.element(id, in: window), id)
        XCTAssertTrue(element.accessibilityActivate(), "\(id) activates")
    }

    /// Fix round 2 (I3): the Home ribbon's Ask Senko pill opens the column in an expanded window, beside the canvas.
    func testTheRibbonPillOpensTheColumnBesideTheCanvas() async throws {
        let size = CGSize(width: 1000, height: 800)
        let window = try await hostDeck(frame: size, windowSize: size)
        try await wait(window, "the ribbon's pill") { hosting.element("office.ask", in: window) != nil }
        XCTAssertNil(hosting.element("slides.ask.panel", in: window))
        try activate("office.ask", in: window)
        try await wait(window, "the pill opened the panel") { hosting.element("slides.ask.composer", in: window) != nil }
        let panel = try XCTUnwrap(hosting.element("slides.ask.panel", in: window)).accessibilityFrame
        let canvas = try XCTUnwrap(hosting.element("slides.canvas", in: window)).accessibilityFrame
        XCTAssertNil(hosting.element("slides.ask.grabber", in: window), "a side column, not the sheet")
        XCTAssertNil(hosting.element("slides.ask.chip", in: window), "the ribbon opens the panel empty")
        XCTAssertLessThanOrEqual(canvas.maxX, panel.minX + 1, "the canvas isn't covered: \(canvas) panel \(panel)")
    }

    /// Fix round 2 (I3): Aa's 320-pt side panel and Ask's 360-pt column never share the room beside the canvas. Aa
    /// beside the canvas needs a window that isn't wide (SlidesLayout: a short one, 900×380 here; the Duo test host's bar rail takes 172 pt of its width), while Ask's column
    /// follows the window size the editor is told (1000×800, expanded); so the hosted window is 900×380 and the editor
    /// is told 1000×800. Opening Aa hides the column and keeps the chat; opening Ask closes Aa. (The hosted bar keeps
    /// only Done, Undo and + on screen, so Ask and Aa are driven through the model, as the bar's buttons do.)
    func testAaAndTheAskColumnAreExclusive() async throws {
        try await hosting.waitForScene()
        let seed = try await hosting.model()
        let id = try XCTUnwrap(seed.snapshot?.projectID)
        await seed.back()
        let model = DeckModel()
        model.askLoadVM = { _ in AIChatViewModel() }
        let window = hosting.host(DeckScreen(initialProject: id, sideRailOverride: false, model: model)
                                    .environment(\.windowSize, CGSize(width: 1000, height: 800)),
                                  width: 900, height: 380, safeArea: false)
        try await wait(window, "the deck") { model.snapshot?.projectID == id && hosting.element("slides.canvas", in: window) != nil }
        model.openAsk(withSelection: false)
        try await wait(window, "the column") { hosting.element("slides.ask.composer", in: window) != nil }
        XCTAssertNil(hosting.element("slides.ask.grabber", in: window), "the column, not the sheet")
        let session = try XCTUnwrap(model.askSession)
        model.formatRequests += 1 // what the bar's Aa and the engine's "pane" request do on a window that isn't wide
        try await wait(window, "Aa beside the canvas, the column gone") {
            hosting.element("slides.format.sheet", in: window) != nil && hosting.element("slides.ask.panel", in: window) == nil
        }
        XCTAssertFalse(model.askOpen)
        XCTAssertTrue(model.askSession === session && session.isOpen, "the chat stays as it is")
        model.openAsk(withSelection: false)
        try await wait(window, "the column back, Aa closed") {
            hosting.element("slides.ask.composer", in: window) != nil && hosting.element("slides.format.sheet", in: window) == nil
        }
        XCTAssertTrue(model.askSession === session, "the same chat")
        model.closeAsk()
        await model.back()
    }

    // MARK: Leaving mid-message

    /// Review Focus 2: Done while Senko edits closes the panel's chat (the message ends stopped), waits for the squash
    /// and the lock's release, then closes the deck. Reopened, what landed is one "Senko edit".
    func testBackMidMessageSquashesThenCloses() async throws {
        let model = try await hosting.model()
        let id = try XCTUnwrap(model.snapshot?.projectID)
        let project = try XCTUnwrap(model.projects.first { $0.id == id })
        let h = AgentLoopHarness()
        await h.start()
        addTeardownBlock { await h.stop() }
        let (host, session) = try await openPanel(model, h)
        h.seedUserTurn("Add a box")
        h.provider.script(.reply(AgentScript.tool("t1", SlidesAsk.toolName, ["action": "edit", "commands": one]) + [AgentScript.toolUse]))
        h.provider.script(.stall(AgentScript.text("Working")))
        let run = try await runUntilHeld(model, h)
        XCTAssertTrue(host.state.senkoEditing)
        XCTAssertTrue(model.canClose, "Done stays usable while Ask holds the deck")
        await model.back()
        XCTAssertNil(model.snapshot, "the deck closed")
        XCTAssertFalse(session.isOpen, "the panel's chat closed")
        XCTAssertFalse(model.askHolding, "the lock was released")
        XCTAssertNil(model.askHost)
        XCTAssertFalse(host.state.senkoEditing)
        _ = await run.value
        await model.open(project)
        let label = try await slidesAskUndoLabel(model)
        XCTAssertEqual(label, .string("Senko edit"), "squashed before the deck closed")
    }

    /// Plan ruling 4: the app going to the background stops the message; what landed is one step and the deck is let go.
    func testBackgroundingStopsTheMessageAndSquashes() async throws {
        let model = try await hosting.model()
        let h = AgentLoopHarness()
        await h.start()
        addTeardownBlock { await h.stop() }
        let (host, session) = try await openPanel(model, h)
        h.seedUserTurn("Add a box")
        h.provider.script(.reply(AgentScript.tool("t1", SlidesAsk.toolName, ["action": "edit", "commands": one]) + [AgentScript.toolUse]))
        h.provider.script(.stall(AgentScript.text("Working")))
        let run = try await runUntilHeld(model, h)
        await model.enterBackground()
        XCTAssertFalse(session.isOpen)
        XCTAssertFalse(model.askHolding)
        XCTAssertFalse(model.busy)
        XCTAssertEqual(host.state.undo, .available, "a reopened panel offers the message's Undo")
        let label = try await slidesAskUndoLabel(model)
        XCTAssertEqual(label, .string("Senko edit"))
        _ = await run.value
        model.suspended = false
        await model.command("edit.undo")
        XCTAssertFalse(slidesAskTexts(model).contains("One"))
    }

    /// A picture generation that ignores Stop keeps the host's message from ending. Past back()'s bound the deck is let
    /// go and closed anyway, instead of the close being dropped.
    func testBackPastTheBoundStillCloses() async throws {
        let model = try await hosting.model()
        let id = try XCTUnwrap(model.snapshot?.projectID)
        let project = try XCTUnwrap(model.projects.first { $0.id == id })
        model.askStopBound = .milliseconds(500)
        let gate = SlidesAskGate()
        let h = AgentLoopHarness()
        await h.start()
        addTeardownBlock { @MainActor in
            gate.open()
            await h.stop()
        }
        let images = GatedImages(gate: gate)
        let (host, _) = try await openPanel(model, h, images: images)
        h.seedUserTurn("Add a box and a picture")
        h.provider.script(.reply(AgentScript.tool("t1", SlidesAsk.toolName, ["action": "edit", "commands": one]) + [AgentScript.toolUse]))
        h.provider.script(.reply(AgentScript.tool("t2", SlidesAsk.imageToolName, ["prompt": "A mountain"]) + [AgentScript.toolUse]))
        let run = try await runUntilHeld(model, h)
        // The picture is being made (its request ignores Stop) before Done.
        try await slidesAskWait { images.requests.all.count == 1 }
        await model.back()
        XCTAssertNil(model.snapshot, "the close went ahead")
        XCTAssertFalse(model.askHolding)
        XCTAssertFalse(model.busy)
        XCTAssertFalse(host.state.senkoEditing)
        // Reopened, what landed before the close is one step: the host squashed it before letting go.
        await model.open(project)
        let label = try await slidesAskUndoLabel(model)
        XCTAssertEqual(label, .string("Senko edit"))
        // A new message on the reopened deck holds it; the old host's late end must not touch that hold.
        let next = try XCTUnwrap(SlidesEditorHost(deck: model, images: ScriptedSlidesImageGenerator()))
        next.beginMessage()
        let add = "[{\"id\":\"insert.textBox\",\"params\":{\"text\":\"Two\",\"rect\":[40,140,300,50]}}]"
        let edit = await next.handle(name: SlidesAsk.toolName, argumentsJSON: AgentTranscript.json(["action": "edit", "commands": add]))
        XCTAssertTrue(edit.success, edit.text)
        XCTAssertTrue(model.askHolding)
        gate.open()
        _ = await run.value
        await host.settled()
        XCTAssertTrue(model.askHolding, "the abandoned host's late end leaves the new holder's lock alone")
        XCTAssertTrue(slidesAskTexts(model).contains("Two"))
        next.endMessage(.completed)
        await next.settled()
        XCTAssertFalse(model.busy)
        let after = try await slidesAskUndoLabel(model)
        XCTAssertEqual(after, .string("Senko edit"), "the new message squashed on its own")
        // Fix round 2: the abandoned host never holds again, even with the reopened deck idle.
        XCTAssertTrue(host.detached)
        let late = await host.handle(name: SlidesAsk.toolName, argumentsJSON: AgentTranscript.json(["action": "edit", "commands": add]))
        XCTAssertFalse(late.success, "an abandoned host can't take a fresh hold")
        XCTAssertFalse(model.askHolding)
        XCTAssertFalse(model.busy)
        XCTAssertEqual(slidesAskTexts(model).filter { $0 == "Two" }.count, 1, "nothing landed")
    }

    // MARK: The chat list

    /// A "slides" row opens its deck with the panel (renamed: still), and a deleted deck says no, so the row opens as a
    /// plain chat.
    func testTheChatListOpensTheDeckWithThePanel() async throws {
        let model = try await hosting.model()
        let id = try XCTUnwrap(model.snapshot?.projectID)
        SlidesEditorDocuments.register()
        XCTAssertEqual(EditorDocumentCatalog.stubTools(for: "slides").map(\.name), [SlidesAsk.toolName, SlidesAsk.imageToolName])
        var posted: [Notification] = []
        let observer = NotificationCenter.default.addObserver(forName: .senkoDecksOpen, object: nil, queue: nil) { posted.append($0) }
        defer { NotificationCenter.default.removeObserver(observer) }
        let ref = DocumentRef(kind: "slides", id: id.uuidString, name: "Ribbon")
        XCTAssertTrue(EditorDocumentCatalog.open(ref))
        XCTAssertEqual(posted.count, 1)
        XCTAssertEqual(posted.first?.object as? UUID, id)
        XCTAssertTrue(posted.first.map(senkoDecksOpenAsk) == true, "the editor opens with the panel")

        let project = try XCTUnwrap(model.projects.first { $0.id == id })
        await model.perform(mutating: true) { try await $0.rename(project, title: "Renamed"); return nil }
        XCTAssertNil(model.error)
        XCTAssertTrue(EditorDocumentCatalog.open(DocumentRef(kind: "slides", id: id.uuidString, name: "Ribbon")), "a rename keeps the row")

        await model.back()
        let renamed = try XCTUnwrap(model.projects.first { $0.id == id })
        await model.perform { try await $0.delete(renamed); return nil }
        XCTAssertFalse(model.projects.contains { $0.id == id })
        posted = []
        XCTAssertFalse(EditorDocumentCatalog.open(ref), "a deleted deck opens as a plain chat")
        XCTAssertTrue(posted.isEmpty)
        XCTAssertFalse(EditorDocumentCatalog.open(DocumentRef(kind: "slides", id: "not-a-uuid", name: "x")))
    }

    // MARK: Generator pieces (from the old SlidesAskImageTests)

    func testTheManagedGeneratorsErrors() async throws {
        do {
            _ = try await ManagedSlidesImageGenerator(entry: { nil }).generate(prompt: "x", size: "1024x1024", quality: "auto")
            XCTFail("no managed image model: unavailable")
        } catch {
            XCTAssertEqual(error as? SlidesAskImageError, .unavailable)
        }
        do {
            _ = try await slidesAskManagedImages { _, _, _, _ in throw SenkoAccountError.unavailable }
                .generate(prompt: "x", size: "1024x1024", quality: "auto")
            XCTFail("no Senko access: unavailable")
        } catch {
            XCTAssertEqual(error as? SlidesAskImageError, .unavailable)
        }
        do {
            _ = try await slidesAskManagedImages { _, _, _, _ in LLMResponse(text: "", stopReason: nil, usage: nil) }
                .generate(prompt: "x", size: "1024x1024", quality: "auto")
            XCTFail("an answer with no picture: empty")
        } catch {
            XCTAssertEqual(error as? SlidesAskImageError, .empty)
        }
    }

    func testTemporaryPictureNamesTheThreeKinds() throws {
        let webp = Data("RIFF".utf8) + Data([0, 0, 0, 0]) + Data("WEBPVP8 ".utf8)
        for (bytes, ext) in [(ScriptedSlidesImageGenerator.png(width: 2, height: 2), "png"), (Data([0xFF, 0xD8, 0xFF, 0xE0, 0]), "jpg"), (webp, "webp")] {
            let file = try SlidesEditorHost.temporaryPicture(bytes)
            defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
            XCTAssertEqual(file.lastPathComponent, "Senko Picture." + ext)
            XCTAssertEqual(try Data(contentsOf: file), bytes)
        }
    }

    // MARK: The scripted chat (-slidesAskFake)

    /// The UI tests' scripted model: a new message gets the edit (or the picture), the tool's result gets one line.
    func testTheScriptedProviderPlaysTheOldUITestTurns() {
        let ask = AgentMessage(role: .user, parts: [.text("Add a box")])
        let first = ScriptedEditorTurns.slides([ask], picture: false)
        XCTAssertTrue(first.contains { if case .toolCallComplete(_, SlidesAsk.toolName, _, _) = $0 { return true } else { return false } })
        let picture = ScriptedEditorTurns.slides([ask], picture: true)
        XCTAssertTrue(picture.contains { if case .toolCallComplete(_, SlidesAsk.imageToolName, _, _) = $0 { return true } else { return false } })
        let result = AgentMessage(role: .user, parts: [.toolResult(id: "t", name: SlidesAsk.toolName, content: "{}", isError: false)])
        let reply = ScriptedEditorTurns.slides([ask, AgentMessage(role: .assistant, parts: []), result], picture: false)
        let text = reply.compactMap { if case .textDelta(let t) = $0 { return t } else { return nil } }.joined()
        XCTAssertEqual(text, "I added a text box that says Senko.")
    }
}
