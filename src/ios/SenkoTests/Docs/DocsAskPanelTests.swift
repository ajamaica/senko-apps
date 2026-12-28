import SwiftUI
import XCTest
@testable import Senko

/// The Docs editor on the Ask Senko chat panel (phase 5 Task 3): OfficeEditorModel's host and chat session, the
/// selection chip (the keyboard bar and the format sheet, never mid-message; "Selection · 1 word", never "1 words"), the
/// editor refusing the user's edits while Senko holds the document and showing no "Updated by Senko" banner for Ask's
/// edits, Done and backgrounding mid-message (stopped, squashed, saved, let go), the conversation kept across a close,
/// the chat list's "docs" rows, the expanded window's side column and the `-docsAskFake` scripted chat.
/// Android twin: office/docs/ask/DocsAskPanelTest.kt.
@MainActor
final class DocsAskPanelTests: XCTestCase {
    private var hosting: SlidesHosting!
    private var store: DocumentStore!
    private var models: [OfficeEditorModel] = []

    override func setUp() async throws {
        try requireEnglishStrings()
        // Sets the Documents test folder (OfficeEnvironment.documentsURL) and hosted accessibility.
        hosting = SlidesHosting()
        try FileManager.default.createDirectory(at: OfficeEnvironment.documentsURL, withIntermediateDirectories: true)
        store = DocumentStore(root: OfficeEnvironment.documentsURL)
    }

    override func tearDown() async throws {
        EditorDocumentCatalog.reset()
        for model in models {
            model.dropAsk()
            OfficeOpenDocuments.unregister(model)
            model.wordcraft?.close()
        }
        models = []
        await hosting.tearDown()
    }

    // MARK: Helpers

    private func open(_ markdown: String = "One\n\nTwo two", title: String = "Doc") async throws -> OfficeEditorModel {
        let model = try await WordCraftTestEditor.open(markdown, title: title, store: store)
        models.append(model)
        return model
    }

    private func shown(_ model: OfficeEditorModel) async throws -> String { try await WordCraftTestEditor.markdown(model) }

    /// Waits (up to 20 s) until the editor shows `text`.
    private func shows(_ model: OfficeEditorModel, _ text: String) async throws {
        let end = Date().addingTimeInterval(20)
        while !((try? await shown(model))?.contains(text) ?? false) {
            guard Date() < end else { XCTFail("the editor never showed \(text)"); return }
            try await Task.sleep(for: .milliseconds(30))
        }
    }

    private func onDisk(_ url: URL) async throws -> String {
        let engine = try await DocsEngine(name: url.lastPathComponent, file: Data(contentsOf: url))
        let markdown = try await engine.markdown()
        try await engine.close()
        return markdown
    }

    /// The document's panel on the harness's scripted chat, opened as the panel opens it.
    private func openPanel(_ model: OfficeEditorModel, _ h: AgentLoopHarness) async throws -> (DocsEditorHost, EditorChatSession) {
        model.askLoadVM = { _ in h.vm }
        await model.openAsk(withSelection: false)
        let host = try XCTUnwrap(model.askHost)
        let session = try XCTUnwrap(model.askSession)
        await session.open()
        XCTAssertTrue(session.isOpen)
        XCTAssertTrue(h.vm.editorHost === host)
        return (host, session)
    }

    /// Starts the harness's run on its seeded message as a send does (processing, the chat's current task, so Stop and
    /// detach cancel it) and waits until Senko's first change holds the document.
    private func runUntilHeld(_ model: OfficeEditorModel, _ h: AgentLoopHarness) async throws -> Task<Void, Never> {
        h.vm.isProcessing = true
        let run = Task { _ = try? await h.vm.runAgentLoop() }
        h.vm.currentTask = run
        try await slidesAskWait { model.askHolding }
        return run
    }

    private func append(_ markdown: String) -> [AgentStreamEvent] {
        AgentScript.tool("t1", DocsAsk.toolName, ["action": "append", "markdown": markdown]) + [AgentScript.toolUse]
    }

    // MARK: Opening and closing

    /// The panel's Minimize mid-message: the panel goes and its chat stays attached, so the message runs on with Senko
    /// still holding the document and the Ask button ringing; Ask brings the panel back on the same chat (Stop reachable).
    /// A close, or the chat closing itself (the app going to the background), clears minimized. Closed, it does nothing.
    func testMinimizeKeepsTheMessageRunning() async throws {
        let model = try await open()
        let h = AgentLoopHarness()
        await h.start()
        addTeardownBlock { await h.stop() }
        model.minimizeAsk()
        XCTAssertFalse(model.askMinimized, "nothing to minimize while closed")
        let (host, session) = try await openPanel(model, h)
        h.seedUserTurn("Add a line")
        h.provider.script(.reply(append("Senko line")))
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
        XCTAssertTrue(model.askHolding, "Senko still holds the document")
        XCTAssertTrue(model.askWorking, "the Ask button rings while Senko works")

        await model.openAsk(withSelection: false)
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
        await model.openAsk(withSelection: false)
        await session.open()
        model.minimizeAsk()
        XCTAssertTrue(model.askMinimized)
        session.close()
        XCTAssertFalse(model.askMinimized)
        XCTAssertFalse(model.askOpen)
    }

    /// The top bar opens the panel empty; the keyboard bar and the format sheet put the text selection on the chip (one
    /// word: "Selection · 1 word"); one host and one chat per open document; ✕ keeps them; closing the document drops them.
    func testTheEntryPointsOpenThePanelOnTheDocumentsOwnChat() async throws {
        let model = try await open()
        model.askLoadVM = { _ in AIChatViewModel() }
        await model.openAsk(withSelection: false)
        XCTAssertTrue(model.askOpen)
        var host: DocsEditorHost! = try XCTUnwrap(model.askHost)
        var session: EditorChatSession! = try XCTUnwrap(model.askSession)
        XCTAssertEqual(session.ref, host.documentRef)
        XCTAssertEqual(host.documentRef.kind, "docs")
        XCTAssertEqual(host.documentRef.id, DocsDocumentID.stored(on: model.session.url)?.uuidString, "the file's own id")
        XCTAssertNil(host.state.chip, "the top bar opens the panel empty")

        // A caret: no chip even from the keyboard bar.
        await model.openAsk(withSelection: true)
        XCTAssertNil(host.state.chip, "a caret has no selection to put on the chip")
        // One word selected: the chip, in the singular.
        try await WordCraftTestEditor.select(model, block: 0, from: 0, to: 3)
        await model.openAsk(withSelection: true)
        XCTAssertTrue(model.askHost === host, "one host per open document")
        XCTAssertTrue(model.askSession === session, "and one chat")
        XCTAssertEqual(host.state.chip?.label, "Selection · 1 word")
        try await WordCraftTestEditor.select(model, block: 1, from: 0, to: 7)
        await model.openAsk(withSelection: true)
        XCTAssertEqual(host.state.chip?.label, "Selection · 2 words")
        await model.openAsk(withSelection: false)
        XCTAssertNil(host.state.chip, "the top bar again: no chip")

        model.closeAsk()
        XCTAssertFalse(model.askOpen)
        XCTAssertFalse(session.isOpen)
        XCTAssertTrue(model.askHost === host, "closing keeps the host, so the chat reopens on the same document")
        weak var released = model.askHost
        host = nil
        session = nil
        let closed = await model.closeStoppingAsk()
        XCTAssertTrue(closed)
        XCTAssertNil(model.askHost, "closing the document drops Ask")
        XCTAssertNil(model.askSession)
        XCTAssertNil(released, "and the host is released")
    }

    /// The entry points ask the screen for the panel (it opens once the format sheet has stepped aside).
    func testTheEntryPointsAskTheScreenForThePanel() async throws {
        let model = try await open()
        model.requestAsk(withSelection: true)
        XCTAssertEqual(model.askRequest?.withSelection, true)
        model.askRequest = nil
        model.requestAsk(withSelection: false)
        XCTAssertEqual(model.askRequest?.withSelection, false)
    }

    /// A message still running keeps the chip it was sent with: the keyboard bar doesn't change it.
    func testTheChipStaysWhileAMessageRuns() async throws {
        let model = try await open()
        let vm = AIChatViewModel()
        model.askLoadVM = { _ in vm }
        await model.openAsk(withSelection: false)
        await model.askSession?.open()
        try await WordCraftTestEditor.select(model, block: 0, from: 0, to: 3)
        vm.isProcessing = true
        await model.openAsk(withSelection: true)
        XCTAssertNil(model.askHost?.state.chip, "no chip mid-message")
        vm.isProcessing = false
        await model.openAsk(withSelection: true)
        XCTAssertNotNil(model.askHost?.state.chip)
        model.closeAsk()
    }

    // MARK: While Senko holds the document

    /// Senko's edit lands live and shows in the panel (Updated, its one Undo), never as the editor's "Updated by Senko"
    /// banner; the user's edits are refused while Senko holds the document, and come back after.
    func testWhileSenkoEditsTheEditorRefusesTheUsersEdits() async throws {
        let model = try await open()
        let h = AgentLoopHarness()
        await h.start()
        addTeardownBlock { await h.stop() }
        let (host, session) = try await openPanel(model, h)
        h.seedUserTurn("Add a line")
        h.provider.script(.reply(append("Senko line")))
        h.provider.script(.stall(AgentScript.text("Working")))
        let run = try await runUntilHeld(model, h)
        XCTAssertTrue(host.state.senkoEditing)
        XCTAssertFalse(model.acceptsInput)
        XCTAssertFalse(model.canPerform(.bold), "formatting waits")
        XCTAssertFalse(model.canPerform(.undo), "and the editor's Undo")
        try await shows(model, "Senko line")
        XCTAssertFalse(model.showsAgentBanner, "Ask's edit shows in the panel, not as the banner")
        // Typing is refused at the canvas.
        let canvas = try XCTUnwrap(model.wordcraft)
        canvas.select(anchor: DocsPos(path: [0], off: 3), focus: DocsPos(path: [0], off: 3))
        canvas.insert("X")
        await canvas.idle()
        let held = try await shown(model)
        XCTAssertFalse(held.contains("OneX"), held)
        session.close()
        _ = await run.value
        await host.settled()
        XCTAssertFalse(model.askHolding)
        XCTAssertTrue(model.acceptsInput, "the editor takes the user's edits again")
        XCTAssertEqual(host.state.undo, .available, "the panel's one Undo")
        XCTAssertFalse(model.showsAgentBanner)
        await host.undo()
        let undone = try await shown(model)
        XCTAssertFalse(undone.contains("Senko line"), "the panel's Undo takes the message back: \(undone)")
    }

    // MARK: Leaving mid-message

    /// Review Focus 2: Done while Senko edits closes the panel's chat (the message ends stopped), squashes it into one
    /// step, lets go of the document, then saves and closes. The file has Senko's edit.
    func testDoneMidMessageStopsSavesAndCloses() async throws {
        let model = try await open()
        let url = model.session.url
        let h = AgentLoopHarness()
        await h.start()
        addTeardownBlock { await h.stop() }
        let (host, session) = try await openPanel(model, h)
        h.seedUserTurn("Add a line")
        h.provider.script(.reply(append("Senko line")))
        h.provider.script(.stall(AgentScript.text("Working")))
        let run = try await runUntilHeld(model, h)
        try await shows(model, "Senko line")
        let closed = await model.closeStoppingAsk()
        XCTAssertTrue(closed, "the close goes ahead while Ask holds the document")
        XCTAssertTrue(model.isClosed)
        XCTAssertFalse(session.isOpen, "the panel's chat closed")
        XCTAssertFalse(model.askHolding, "the lock was let go")
        XCTAssertFalse(host.state.senkoEditing)
        XCTAssertNil(model.askHost, "Ask is dropped with the document")
        _ = await run.value
        let saved = try await onDisk(url)
        XCTAssertTrue(saved.contains("Senko line"), "saved with Senko's edit: \(saved)")
        XCTAssertEqual(DocsDocumentID.stored(on: url)?.uuidString, host.documentID, "and its id")
    }

    /// Going to the background mid-message: the panel closes, the message stops and squashes into one step, the document
    /// is let go and saved; the editor stays open with the panel's Undo.
    func testBackgroundingStopsSquashesAndSaves() async throws {
        let model = try await open()
        let url = model.session.url
        let h = AgentLoopHarness()
        await h.start()
        addTeardownBlock { await h.stop() }
        let (host, session) = try await openPanel(model, h)
        h.seedUserTurn("Add a line")
        h.provider.script(.reply(append("Senko line")))
        h.provider.script(.stall(AgentScript.text("Working")))
        let run = try await runUntilHeld(model, h)
        try await shows(model, "Senko line")
        await model.enteredBackground()
        XCTAssertFalse(model.askOpen, "the panel closed")
        XCTAssertFalse(session.isOpen)
        XCTAssertFalse(model.askHolding, "the lock was let go")
        XCTAssertFalse(model.isClosed, "the editor stays open")
        XCTAssertTrue(model.acceptsInput)
        _ = await run.value
        await host.settled()
        XCTAssertEqual(host.state.undo, .available, "one Undo for the message")
        let saved = try await onDisk(url)
        XCTAssertTrue(saved.contains("Senko line"), "saved before the app suspends: \(saved)")
    }

    /// Closing the panel detaches the chat and reopening attaches it again with its whole conversation.
    func testClosingAndReopeningKeepsTheConversation() async throws {
        let model = try await open()
        let h = AgentLoopHarness()
        await h.start()
        addTeardownBlock { await h.stop() }
        let (host, session) = try await openPanel(model, h)
        h.seedUserTurn("Add a line")
        h.provider.script(.reply(append("Senko line")))
        h.provider.script(.reply(AgentScript.text("Added a line.") + [AgentScript.endTurn]))
        try await h.vm.runAgentLoop()
        await host.settled()
        func transcript(_ messages: [ChatMessage]) -> [String] {
            messages.map { "\($0.role):\($0.content)|" + $0.blocks.map(\.content).joined(separator: "|") }
        }
        let before = transcript(h.vm.messages)
        XCTAssertTrue(before.contains { $0.contains("Added a line.") }, "\(before)")
        model.closeAsk()
        XCTAssertFalse(session.isOpen)
        XCTAssertNil(h.vm.editorHost, "detached")
        await model.openAsk(withSelection: false)
        await session.open()
        XCTAssertTrue(session.vm === h.vm && h.vm.editorHost === host, "reattached to the same chat")
        XCTAssertEqual(transcript(session.vm?.messages ?? []), before, "and the messages are all there")
        model.closeAsk()
    }

    /// A host that abandoned its hold (Done past the bound) never holds again: the next open makes a fresh one.
    func testADetachedHostIsReplacedOnTheNextOpen() async throws {
        let model = try await open()
        let h = AgentLoopHarness()
        await h.start()
        addTeardownBlock { await h.stop() }
        let (host, _) = try await openPanel(model, h)
        h.seedUserTurn("Add a line")
        h.provider.script(.reply(append("Senko line")))
        h.provider.script(.stall(AgentScript.text("Working")))
        let run = try await runUntilHeld(model, h)
        await host.abandonHold()
        XCTAssertTrue(host.detached)
        model.closeAsk()
        _ = await run.value
        await model.openAsk(withSelection: false)
        XCTAssertNotNil(model.askHost)
        XCTAssertFalse(model.askHost === host, "a fresh host")
        model.closeAsk()
    }

    // MARK: The chat list

    /// A "docs" row opens its document with the panel (renamed: still), and a deleted file says no, so the row opens as
    /// a plain chat.
    func testTheChatListOpensTheDocumentWithThePanel() async throws {
        let url = try store.create(title: "Notes", template: try await WordCraftTestEditor.docx(markdown: "Hello"))
        let id = DocsDocumentID.id(for: url)
        DocsEditorDocuments.register()
        XCTAssertEqual(EditorDocumentCatalog.stubTools(for: "docs").map(\.name), [DocsAsk.toolName])
        var posted: [Notification] = []
        let observer = NotificationCenter.default.addObserver(forName: .senkoDocsOpenAsk, object: nil, queue: nil) { posted.append($0) }
        defer { NotificationCenter.default.removeObserver(observer) }
        var shown: [URL] = []
        let ref = DocumentRef(kind: "docs", id: id.uuidString, name: "Notes")
        XCTAssertTrue(DocsEditorDocuments.open(ref) { shown.append($0) })
        XCTAssertEqual(shown.map(\.lastPathComponent), ["Notes.docx"], "the editor is asked for the file")
        XCTAssertEqual((posted.first?.object as? URL)?.lastPathComponent, "Notes.docx", "an editor already showing it opens the panel")
        XCTAssertTrue(DocsEditorDocuments.takeAskRequest(for: url), "the editor that opens takes the panel request")
        XCTAssertFalse(DocsEditorDocuments.takeAskRequest(for: url), "once")

        let renamed = url.deletingLastPathComponent().appendingPathComponent("Minutes.docx")
        try FileManager.default.moveItem(at: url, to: renamed)
        shown = []
        XCTAssertTrue(DocsEditorDocuments.open(ref) { shown.append($0) }, "a rename keeps the row")
        XCTAssertEqual(shown.map(\.lastPathComponent), ["Minutes.docx"])
        XCTAssertTrue(DocsEditorDocuments.takeAskRequest(for: renamed))

        try FileManager.default.removeItem(at: renamed)
        shown = []
        posted = []
        XCTAssertFalse(EditorDocumentCatalog.open(ref), "a deleted document opens as a plain chat")
        XCTAssertTrue(shown.isEmpty && posted.isEmpty)
        XCTAssertFalse(EditorDocumentCatalog.open(DocumentRef(kind: "docs", id: "not-a-uuid", name: "x")))
    }

    /// The editor showing a document a chat-list row asked for opens the panel: on appear (the request was left for it)
    /// and when already open (the notification).
    func testTheEditorTakesTheChatListsRequest() async throws {
        let model = try await open()
        model.askLoadVM = { _ in AIChatViewModel() }
        let ref = DocumentRef(kind: "docs", id: DocsDocumentID.id(for: model.session.url).uuidString, name: "Doc")
        XCTAssertTrue(DocsEditorDocuments.open(ref) { _ in })
        let window = try await hostEditor(model, size: CGSize(width: 402, height: 800))
        try await wait(window, "the panel opened with the document") { model.askOpen && model.askHost != nil }
        model.closeAsk()
        try await wait(window, "closed") { !model.askOpen }
        NotificationCenter.default.post(name: .senkoDocsOpenAsk, object: model.session.url)
        XCTAssertFalse(model.askOpen, "the notification alone doesn't open it: the request must be there")
        XCTAssertTrue(DocsEditorDocuments.open(ref) { _ in })
        try await wait(window, "the open editor took the request") { model.askOpen }
        model.closeAsk()
    }

    // MARK: The expanded window's side column

    /// Hosts the real OfficeEditorView on `model`: `size` is the window, also what the editor is told the window is
    /// (`\.windowSize`, which picks Ask's placement).
    /// `sizeClass` sets both size classes; nil leaves the host's.
    private func hostEditor(_ model: OfficeEditorModel, size: CGSize,
                            sizeClass: UserInterfaceSizeClass? = nil) async throws -> UIWindow {
        try await hosting.waitForScene()
        let editor = OfficeEditorView(model: model, sideRailOverride: false, onClose: {}).environment(\.windowSize, size)
        let view = sizeClass.map { AnyView(editor.environment(\.horizontalSizeClass, $0).environment(\.verticalSizeClass, $0)) }
            ?? AnyView(editor)
        return hosting.host(view,
                            width: size.width, height: size.height,
                            safeArea: false) // the Duo host's rail inset isn't part of an expanded window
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

    /// In an expanded window (an iPad, the unfolded Duo) the panel is a column on the trailing edge and the page moves
    /// over for it: the canvas ends where the panel starts.
    func testTheExpandedWindowPutsThePanelBesideThePage() async throws {
        let model = try await open()
        model.askLoadVM = { _ in AIChatViewModel() }
        let size = CGSize(width: 1000, height: 800)
        let window = try await hostEditor(model, size: size)
        try await wait(window, "the editor") { hosting.element("office.ask", in: window) != nil }
        let entry = try XCTUnwrap(hosting.element("office.ask", in: window))
        XCTAssertEqual(entry.accessibilityLabel, "Ask Senko")
        XCTAssertTrue(entry.accessibilityActivate())
        try await wait(window, "the panel opened") { hosting.element("docs.ask.composer", in: window) != nil }
        let panel = try XCTUnwrap(hosting.element("docs.ask.panel", in: window)).accessibilityFrame
        let canvas = try XCTUnwrap(hosting.element("office.editor.canvas", in: window)).accessibilityFrame
        XCTAssertNil(hosting.element("docs.ask.grabber", in: window), "a side column, not the sheet")
        let composer = try XCTUnwrap(hosting.element("docs.ask.composer", in: window)).accessibilityFrame
        XCTAssertEqual(composer.width, EditorChatPanelPlacement.sideWidth(windowWidth: size.width) - 16, accuracy: 1)
        XCTAssertGreaterThan(panel.minX, size.width / 3, "on the trailing side")
        XCTAssertGreaterThan(canvas.width, 300, "the page keeps its room")
        XCTAssertLessThanOrEqual(canvas.maxX, panel.minX + 1, "the page isn't covered: \(canvas) panel \(panel)")
        XCTAssertNotNil(hosting.element("docs.ask.minimize", in: window), "Minimize in the column's header")
        hosting.shot(window, "ios-docs-side-hosted")
        model.closeAsk()
    }

    /// Under the phone's sheet with the keyboard up the page answers nothing to VoiceOver; beside the side column it does.
    func testThePageIsHiddenUnderAskAndTheKeyboard() async throws {
        for (title, size, covered) in [("Phone", CGSize(width: 402, height: 874), true), ("Beside", CGSize(width: 1000, height: 800), false)] {
            let model = try await open(title: title)
            model.askLoadVM = { _ in AIChatViewModel() }
            let window = try await hostEditor(model, size: size)
            try await wait(window, "the editor") { hosting.element("office.ask", in: window) != nil }
            let canvas = try XCTUnwrap(model.wordcraftCanvas)
            canvas.accessibilityElements = [UIAccessibilityElement(accessibilityContainer: canvas)]
            await model.openAsk(withSelection: false)
            try await wait(window, "the panel") { hosting.element("docs.ask.composer", in: window) != nil }
            NotificationCenter.default.post(name: UIResponder.keyboardWillShowNotification, object: nil)
            hosting.settle(window, turns: 4)
            XCTAssertEqual(canvas.accessibilityElementsHidden, covered, title)
            XCTAssertEqual(canvas.accessibilityElements?.count, covered ? 0 : 1, title)
            NotificationCenter.default.post(name: UIResponder.keyboardWillHideNotification, object: nil)
            hosting.settle(window, turns: 4)
            XCTAssertFalse(canvas.accessibilityElementsHidden, title)
            XCTAssertEqual(canvas.accessibilityElements?.count, 1, title)
            model.closeAsk()
            window.isHidden = true
        }
    }

    // MARK: The top bar and the keyboard (phase 5 Task 4, ruling R6)

    /// Ask Senko is on the screen once: in the bar on a phone, on the ribbon in the page view.
    func testEachLayoutHasOneAskSenko() async throws {
        for (title, size, sizeClass) in [("Phone", CGSize(width: 402, height: 874), UserInterfaceSizeClass.compact),
                                         ("Wide", CGSize(width: 1000, height: 800), .regular)] {
            let model = try await open(title: title)
            let window = try await hostEditor(model, size: size, sizeClass: sizeClass)
            try await wait(window, title) { hosting.element("office.ask", in: window) != nil }
            // By place: the walk meets a button's node and its view.
            let places = Set(hosting.elements(in: window).filter { $0.accessibilityLabel == "Ask Senko" }
                .map { NSCoder.string(for: $0.accessibilityFrame.integral) })
            XCTAssertEqual(places.count, 1, "\(title): \(places)")
            window.isHidden = true
        }
    }

    /// Only the panel's own Minimize (the user's, in the ✕'s place) gives the page its keyboard back. A close the editor
    /// makes (Done, Stop, the app going to the background) leaves the keyboard down.
    func testOnlyThePanelsMinimizeGivesThePageTheKeyboardBack() async throws {
        let model = try await open()
        model.askLoadVM = { _ in AIChatViewModel() }
        let window = try await hostEditor(model, size: CGSize(width: 1000, height: 800))
        try await wait(window, "the editor") { model.wordcraftCanvas?.window != nil }
        let canvas = try XCTUnwrap(model.wordcraftCanvas)
        func openPanel() async throws {
            model.requestAsk(withSelection: false)
            try await wait(window, "the panel opened") { hosting.element("docs.ask.minimize", in: window) != nil }
        }
        XCTAssertTrue(canvas.becomeFirstResponder())
        try await openPanel()
        XCTAssertFalse(canvas.isFirstResponder, "opening the panel takes the keyboard from the page")

        // The editor's own close (closeStoppingAsk, stopAsk and enteredBackground all come here).
        model.closeAsk()
        try await wait(window, "the panel closed") { hosting.element("docs.ask.minimize", in: window) == nil }
        XCTAssertFalse(canvas.isFirstResponder, "an editor close leaves the keyboard down")

        // The chat closing itself, as it does when the app goes to the background.
        try await openPanel()
        model.askSession?.close()
        try await wait(window, "the panel closed") { hosting.element("docs.ask.minimize", in: window) == nil }
        XCTAssertFalse(canvas.isFirstResponder, "a background close leaves the keyboard down")

        // The user's Minimize, with Senko idle.
        try await openPanel()
        let minimize = try XCTUnwrap(hosting.element("docs.ask.minimize", in: window))
        XCTAssertTrue(minimize.accessibilityActivate())
        try await wait(window, "the panel hid") { hosting.element("docs.ask.minimize", in: window) == nil && canvas.isFirstResponder }
        XCTAssertTrue(canvas.isFirstResponder, "Minimize gives the page its keyboard back")
        XCTAssertTrue(model.askMinimized)
        _ = canvas.resignFirstResponder()
        model.closeAsk()
    }

    /// Final review M2: the panel's Minimize while Senko holds the document leaves the message running and the keyboard
    /// down: the page takes no typing at that moment.
    func testThePanelsMinimizeWhileSenkoHoldsTheDocumentLeavesTheKeyboardDown() async throws {
        let model = try await open()
        let h = AgentLoopHarness()
        await h.start()
        addTeardownBlock { await h.stop() }
        model.askLoadVM = { _ in h.vm }
        let window = try await hostEditor(model, size: CGSize(width: 1000, height: 800))
        try await wait(window, "the editor") { model.wordcraftCanvas?.window != nil }
        let canvas = try XCTUnwrap(model.wordcraftCanvas)
        model.requestAsk(withSelection: false)
        try await wait(window, "the panel opened") { hosting.element("docs.ask.minimize", in: window) != nil }
        let session = try XCTUnwrap(model.askSession)
        await session.open()
        h.seedUserTurn("Add a line")
        h.provider.script(.reply(append("Senko line")))
        h.provider.script(.stall(AgentScript.text("Working")))
        let run = try await runUntilHeld(model, h)
        _ = canvas.resignFirstResponder()
        let minimize = try XCTUnwrap(hosting.element("docs.ask.minimize", in: window))
        XCTAssertTrue(minimize.accessibilityActivate())
        XCTAssertFalse(canvas.isFirstResponder, "Minimize while Senko holds the document gives the page no keyboard")
        try await wait(window, "the panel hid") { hosting.element("docs.ask.minimize", in: window) == nil }
        XCTAssertTrue(session.isOpen && model.askHolding, "the message goes on")
        XCTAssertFalse(canvas.isFirstResponder)
        model.closeAsk()
        _ = await run.value
        try await wait(window, "the hold ended") { !model.askHolding }
        XCTAssertFalse(canvas.isFirstResponder, "nor once the message let go")
    }

    /// The app going to the background while Senko holds the document writes nothing before the message is squashed
    /// (Senko's own steps write the file as they land; WordCraft's saves wait for the hold's end): `enteredBackground`
    /// saves once Senko lets go.
    func testTheBackgroundPreSaveWaitsWhileSenkoHoldsTheDocument() async throws {
        let model = try await open()
        let url = model.session.url
        let h = AgentLoopHarness()
        await h.start()
        addTeardownBlock { await h.stop() }
        _ = try await openPanel(model, h)
        h.seedUserTurn("Add a line")
        h.provider.script(.reply(append("Senko line")))
        h.provider.script(.stall(AgentScript.text("Working")))
        let run = try await runUntilHeld(model, h)
        try await shows(model, "Senko line")
        // WordCraft's own save of the edited page, which the hold keeps for later.
        model.session.externalEdit(try Data(contentsOf: url))
        XCTAssertEqual(model.session.state, .dirty)
        let modified = try url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
        try await Task.sleep(for: .milliseconds(20))
        model.saveBeforeBackground()
        XCTAssertEqual(model.session.state, .dirty, "nothing is saved while Senko holds the document")
        XCTAssertEqual(try url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate, modified)
        await model.enteredBackground()
        _ = await run.value
        XCTAssertEqual(model.session.state, .saved, "saved once Senko let go")
        let saved = try await onDisk(url)
        XCTAssertTrue(saved.contains("Senko line"), saved)
    }

    // MARK: The keyboard bar

    /// The keyboard bar with what the keyboard covers on the rail in it: every button at its full size, on a 375 pt phone and
    /// on Duo's folded screen (466, its rail in the safe area), as the tools come and go. The formatting row is whole, or cut
    /// in the middle of a button so it is seen to scroll; the toolbar would squeeze the first buttons away.
    func testTheKeyboardBarFitsAPhoneWidth() async throws {
        try await hosting.waitForScene()
        let model = try await open()
        let bar = model.keyboardBar
        let row = try XCTUnwrap(bar.formattingRow)
        XCTAssertEqual(row.arrangedSubviews.map(\.accessibilityIdentifier),
                       ["office.editor.bold", "office.editor.italic", "office.editor.underline",
                        "office.editor.strike", "office.editor.bullets"])
        XCTAssertEqual(bar.items?.count, 1, "one item: the formatting row and the cluster")
        for width in [CGFloat(375), 466] {
            let window = hosting.host(Color.clear, width: width)
            // Low in the window, as on a keyboard: a phone's top inset doesn't reach it.
            bar.frame = CGRect(x: 0, y: 300, width: width, height: 60)
            window.addSubview(bar)
            for dropped in [[], [.redo, .ask], [.undo, .redo, .ask], [.ask], []] as [[ShellRail.Tool]] {
                let label = "\(width) \(dropped)"
                bar.dropped = dropped
                hosting.settle(window, turns: 4)
                let usable = bar.bounds.inset(by: bar.safeAreaInsets)
                let cluster = bar.clusterButtons.map { $0.convert($0.bounds, to: bar) }
                XCTAssertEqual(cluster.count, dropped.count + 1, label)
                for frame in cluster {
                    XCTAssertEqual(frame.width, ShellMetrics.keyboardTool, accuracy: 0.5, label)
                    XCTAssertTrue(usable.contains(frame), "\(label): \(frame) in \(usable)")
                }
                for button in row.arrangedSubviews {
                    let whole = button.systemLayoutSizeFitting(UIView.layoutFittingCompressedSize).width
                    XCTAssertEqual(button.bounds.width, whole, accuracy: 1, "\(label): \(button.accessibilityIdentifier ?? "")")
                }
                let scroller = try XCTUnwrap(row.superview)
                let shown = scroller.convert(scroller.bounds, to: bar)
                XCTAssertTrue(usable.contains(shown), "\(label): \(shown)")
                XCTAssertLessThanOrEqual(shown.maxX, try XCTUnwrap(cluster.first).minX, "\(label): \(shown)")
                if let cut = row.arrangedSubviews.first(where: { $0.frame.maxX > shown.width + 1 }) {
                    XCTAssertEqual(cut.frame.midX, shown.width, accuracy: 1, "\(label): half of the next button shows")
                }
                // From the narrowest phone up (the test window's rail inset can leave less).
                if dropped.isEmpty, usable.width >= 320 { XCTAssertEqual(shown.width, row.bounds.width, accuracy: 1, "\(label): the whole row") }
            }
            bar.removeFromSuperview()
        }
    }

    // MARK: The scripted chat (-docsAskFake)

    /// The UI tests' scripted model: a new message reads the outline, the read's result gets an edit after the last block
    /// (or in place of the chip's first block), the edit's result a reply.
    func testTheScriptedProviderPlaysTheDocsTurns() throws {
        func args(_ events: [AgentStreamEvent]) -> (id: String, args: [String: Any])? {
            events.compactMap { event -> (String, [String: Any])? in
                if case .toolCallComplete(let id, DocsAsk.toolName, let args, _) = event { return (id, args) } else { return nil }
            }.first
        }
        let note = EditorContextNote.apply(note: "Document: Doc\nWords: 3", to: [AgentMessage(role: .user, parts: [.text("Add next steps")])])
        let read = try XCTUnwrap(args(ScriptedEditorTurns.docs(note)))
        XCTAssertEqual(read.args["action"] as? String, "outline", "read before the edit")
        func result(_ id: String, _ content: String) -> AgentMessage {
            AgentMessage(role: .user, parts: [.toolResult(id: id, name: DocsAsk.toolName, content: content, isError: false)])
        }
        let outline = #"{"title":"Doc","blocks":[{"id":"0-aa","type":"paragraph","text":"One"},{"id":"1-bb","type":"paragraph","text":"Two"}]}"#
        let afterRead = note + [AgentMessage(role: .assistant, parts: []), result(read.id, outline)]
        let edit = try XCTUnwrap(args(ScriptedEditorTurns.docs(afterRead)))
        XCTAssertEqual(edit.args["action"] as? String, "edit")
        XCTAssertEqual(edit.args["ops"] as? String, #"[{"id":"1-bb","markdown":"Next steps from Senko","op":"insert_after"}]"#)
        let chipNote = EditorContextNote.apply(note: "Document: Doc\nSelected: Selection · 1 word, blocks 0-aa: \"One\"",
                                               to: [AgentMessage(role: .user, parts: [.text("Rewrite it")])])
        let chipRead = try XCTUnwrap(args(ScriptedEditorTurns.docs(chipNote)))
        let chipEdit = try XCTUnwrap(args(ScriptedEditorTurns.docs(chipNote + [AgentMessage(role: .assistant, parts: []),
                                                                                result(chipRead.id, outline)])))
        XCTAssertEqual(chipEdit.args["ops"] as? String, #"[{"id":"0-aa","markdown":"Rewritten by Senko","op":"replace"}]"#)
        let reply = ScriptedEditorTurns.docs(afterRead + [AgentMessage(role: .assistant, parts: []), result(edit.id, "{}")])
        let text = reply.compactMap { if case .textDelta(let t) = $0 { return t } else { return nil } }.joined()
        XCTAssertTrue(text.hasPrefix("I changed the document"), text)
    }
}
