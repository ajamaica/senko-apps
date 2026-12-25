import SwiftUI
import XCTest
@testable import Senko
import SenkoSheets

/// Autosave that never fires (closing still saves).
private struct HeldAutosave: DocAutosaveScheduler {
    func schedule(after seconds: TimeInterval, _ work: @escaping @Sendable @MainActor () -> Void) -> DocScheduledWork { Held() }
    private struct Held: DocScheduledWork { func cancel() {} }
}

/// The Sheets editor on the Ask Senko chat panel (phase 3 Task 5): SheetsDocumentModel's host and chat session, the chip
/// (the cell menu, never mid-message), the editor's own edit controls while Senko holds the sheet, no editor note for
/// Ask's edits, closing mid-message (settled, let go, then closed), the chat list's "sheets" rows, the expanded window's
/// side column (from a document chat and from the ribbon) and its exclusion with the PivotTable field panel, and the
/// `-sheetsAskFake` scripted chat.
@MainActor
final class SheetsAskPanelTests: XCTestCase {
    private var hosting: SlidesHosting!
    private var models: [SheetsDocumentModel] = []

    override func setUp() async throws {
        try requireEnglishStrings()
        // Sets the Documents test folder (OfficeEnvironment.documentsURL) and hosted accessibility.
        hosting = SlidesHosting()
        try FileManager.default.createDirectory(at: OfficeEnvironment.documentsURL, withIntermediateDirectories: true)
    }

    override func tearDown() async throws {
        EditorDocumentCatalog.reset()
        for model in models { await model.close(discarding: true) }
        models = []
        await hosting.tearDown()
    }

    // MARK: Helpers

    private func blank(_ name: String = "Book") async throws -> URL {
        try DocumentStore(root: OfficeEnvironment.documentsURL)
            .create(title: name, template: try await OfficeDocumentsModel.blankWorkbook(), extension: "xlsx")
    }

    private func open(_ name: String = "Book") async throws -> SheetsDocumentModel {
        let model = try await SheetsDocumentModel.open(try await blank(name), scheduler: HeldAutosave())
        models.append(model)
        return model
    }

    private func set(_ cell: String, _ input: String) -> String {
        "[{\"id\":\"cell.set\",\"params\":{\"cell\":\"\(cell)\",\"input\":\"\(input)\",\"sheet\":0}}]"
    }

    private func text(_ model: SheetsDocumentModel, _ a1: String) async throws -> String {
        let cell = try XCTUnwrap(SheetRange(a1: a1))
        let view = try await model.engine.viewport(SheetViewport.Request(sheet: 0, row: cell.row, col: cell.col, rows: 1, cols: 1))
        return view.cells.first { $0.row == cell.row && $0.col == cell.col }?.text ?? ""
    }

    /// The spreadsheet's panel on the harness's scripted chat, opened as the panel opens it.
    private func openPanel(_ model: SheetsDocumentModel, _ h: AgentLoopHarness) async throws -> (SheetsEditorHost, EditorChatSession) {
        model.askLoadVM = { _ in h.vm }
        model.openAsk(withSelection: false)
        let host = try XCTUnwrap(model.askHost)
        let session = try XCTUnwrap(model.askSession)
        await session.open()
        XCTAssertTrue(session.isOpen)
        XCTAssertTrue(h.vm.editorHost === host)
        return (host, session)
    }

    /// Starts the harness's run on its seeded message as a send does (processing, the chat's current task, so Stop and
    /// detach cancel it) and waits until Senko's first edit holds the sheet.
    private func runUntilHeld(_ model: SheetsDocumentModel, _ h: AgentLoopHarness) async throws -> Task<Void, Never> {
        h.vm.isProcessing = true
        let run = Task { _ = try? await h.vm.runAgentLoop() }
        h.vm.currentTask = run
        try await slidesAskWait { model.askHolding }
        return run
    }

    // MARK: Opening and closing

    /// The panel's Minimize mid-message: the panel goes and its chat stays attached, so the message runs on with Senko
    /// still holding the sheet and the Ask button ringing; Ask brings the panel back on the same chat (Stop reachable).
    /// A close, or the chat closing itself (the app going to the background), clears minimized. Closed, it does nothing.
    func testMinimizeKeepsTheMessageRunning() async throws {
        let model = try await open()
        let h = AgentLoopHarness()
        await h.start()
        addTeardownBlock { await h.stop() }
        model.minimizeAsk()
        XCTAssertFalse(model.askMinimized, "nothing to minimize while closed")
        let (host, session) = try await openPanel(model, h)
        h.seedUserTurn("Fill A1")
        h.provider.script(.reply(AgentScript.tool("t1", SheetsAsk.toolName, ["action": "edit", "commands": set("A1", "one")]) + [AgentScript.toolUse]))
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
        XCTAssertTrue(model.askHolding, "Senko still holds the sheet")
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

    func testTheFormulaBarOpensThePanelOnTheSpreadsheetsOwnChat() async throws {
        let model = try await open()
        model.select(SheetCell(row: 1, col: 1))
        await model.lane.idle()
        model.askLoadVM = { _ in AIChatViewModel() }
        model.openAsk(withSelection: false)
        XCTAssertTrue(model.askOpen)
        var host: SheetsEditorHost! = try XCTUnwrap(model.askHost)
        var session: EditorChatSession! = try XCTUnwrap(model.askSession)
        XCTAssertEqual(session.ref, host.documentRef)
        XCTAssertEqual(host.documentRef.kind, "sheets")
        XCTAssertEqual(host.documentRef.id, SheetsDocumentID.stored(on: model.url)?.uuidString, "the file's own id")
        XCTAssertNil(host.state.chip, "the formula bar and the ribbon open the panel empty")
        XCTAssertEqual(host.state.contextLine, "Sheet1 · B2", "the context line comes from the host")
        // The cell menu: the same host and chat, with the selection on the chip.
        model.perform(.askSenko)
        XCTAssertTrue(model.askHost === host, "one host per open workbook")
        XCTAssertTrue(model.askSession === session, "and one chat")
        XCTAssertEqual(host.state.chip?.label, "Sheet1 · B2")
        model.closeAsk()
        XCTAssertFalse(model.askOpen)
        XCTAssertFalse(session.isOpen)
        XCTAssertTrue(model.askHost === host, "closing keeps the host, so the chat reopens on the same spreadsheet")
        weak var released = model.askHost
        host = nil
        session = nil
        await model.close()
        XCTAssertNil(model.askHost, "closing the workbook drops Ask")
        XCTAssertNil(model.askSession)
        XCTAssertNil(released, "and the host is released")
    }

    /// A message still running keeps the chip it was sent with: the cell menu doesn't change it (DeckModel.openAsk).
    func testTheChipStaysWhileAMessageRuns() async throws {
        let model = try await open()
        let vm = AIChatViewModel()
        model.askLoadVM = { _ in vm }
        model.openAsk(withSelection: false)
        await model.askSession?.open()
        vm.isProcessing = true
        model.openAsk(withSelection: true)
        XCTAssertNil(model.askHost?.state.chip, "no chip mid-message")
        vm.isProcessing = false
        model.openAsk(withSelection: true)
        XCTAssertNotNil(model.askHost?.state.chip)
        model.closeAsk()
    }

    // MARK: While Senko holds the sheet

    /// Senko's edits show in the panel (Updated, its one Undo), never in the editor's "Senko edited this sheet" note; the
    /// user's edit controls are off while Senko holds the sheet, and copying and the panel stay; the note still comes
    /// for the chat's own `senko-sheets` edits.
    func testWhileSenkoEditsTheEditorsEditControlsWaitAndNoNoteShows() async throws {
        let model = try await open()
        _ = try await blank("Other")
        let h = AgentLoopHarness()
        await h.start()
        addTeardownBlock { await h.stop() }
        let (host, session) = try await openPanel(model, h)
        h.seedUserTurn("Fill A1")
        h.provider.script(.reply(AgentScript.tool("t1", SheetsAsk.toolName, ["action": "edit", "commands": set("A1", "one")]) + [AgentScript.toolUse]))
        h.provider.script(.stall(AgentScript.text("Working")))
        let run = try await runUntilHeld(model, h)
        XCTAssertTrue(host.state.senkoEditing)
        XCTAssertFalse(model.acceptsInput)
        XCTAssertFalse(model.canAddSheets, "Add Sheet waits")
        XCTAssertFalse(model.canDeleteSheet(0))
        XCTAssertFalse(model.canDuplicateSheet(0))
        XCTAssertNil(model.moveTarget(0, by: 1))
        XCTAssertFalse(model.canFormat("home.bold"))
        XCTAssertFalse(model.allows(.paste))
        XCTAssertTrue(model.allows(.copy), "copying still works")
        XCTAssertTrue(model.allows(.askSenko))
        XCTAssertTrue(model.isOpen, "Done, Share and PDF only need the workbook open")
        try await slidesAskWait { host.edits == 1 }
        XCTAssertNil(model.agentUpdate, "Ask's edit shows in the panel, not as the editor's note")
        session.close()
        _ = await run.value
        await host.settled()
        XCTAssertFalse(model.askHolding)
        XCTAssertTrue(model.acceptsInput)
        XCTAssertTrue(model.canAddSheets, "and the editor's own controls come back")
        XCTAssertEqual(host.state.undo, .available, "the panel's one Undo")
        XCTAssertNil(model.agentUpdate)
        let a1 = try await text(model, "A1")
        XCTAssertEqual(a1, "one")

        // The chat's own senko-sheets edit (no panel holding the sheet) still shows the note.
        let env = SheetsCommandEnvironment(documentsDir: model.url.deletingLastPathComponent(),
                                           openWorkbook: { [weak model] url in
                                               guard let model, SheetsCommand.key(url) == SheetsCommand.key(model.url) else { return nil }
                                               return model
                                           },
                                           agent: SheetsAgentEngine.live, scope: model.url)
        let output = await SheetsCommand.run(["edit", model.url.lastPathComponent, "--commands", set("A2", "two")], env: env)
        XCTAssertNil(output.code, output.message ?? "")
        XCTAssertNotNil(model.agentUpdate, "the chat's edit gets the note")
    }

    // MARK: Leaving mid-message

    /// Review Focus 2: Done while Senko edits closes the panel's chat (the message ends stopped), settles the message
    /// (its edits become the panel's Undo), lets go of the sheet, then saves and closes. Reopened, the file has the edit.
    func testDoneMidMessageSettlesThenCloses() async throws {
        let model = try await open()
        let url = model.url
        let h = AgentLoopHarness()
        await h.start()
        addTeardownBlock { await h.stop() }
        let (host, session) = try await openPanel(model, h)
        h.seedUserTurn("Fill A1")
        h.provider.script(.reply(AgentScript.tool("t1", SheetsAsk.toolName, ["action": "edit", "commands": set("A1", "one")]) + [AgentScript.toolUse]))
        h.provider.script(.stall(AgentScript.text("Working")))
        let run = try await runUntilHeld(model, h)
        try await slidesAskWait { host.edits == 1 }
        let closed = await model.close()
        XCTAssertTrue(closed, "the close goes ahead while Ask holds the sheet")
        XCTAssertFalse(model.isOpen)
        XCTAssertFalse(session.isOpen, "the panel's chat closed")
        XCTAssertFalse(model.askHolding, "the lock was let go")
        XCTAssertFalse(host.state.senkoEditing)
        XCTAssertEqual(host.undoEdits, 1, "the message settled: its edit is the Undo")
        XCTAssertNil(model.askHost)
        _ = await run.value
        let reopened = try await SheetsDocumentModel.open(url, scheduler: HeldAutosave())
        models.append(reopened)
        let a1 = try await text(reopened, "A1")
        XCTAssertEqual(a1, "one", "saved with Senko's edit")
    }

    /// Review I1: closing the panel detaches the chat and reopening attaches it again with its whole conversation: the
    /// messages survive, not only the objects.
    func testClosingAndReopeningKeepsTheConversation() async throws {
        let model = try await open()
        let h = AgentLoopHarness()
        await h.start()
        addTeardownBlock { await h.stop() }
        let (host, session) = try await openPanel(model, h)
        h.seedUserTurn("Fill A1")
        h.provider.script(.reply(AgentScript.tool("t1", SheetsAsk.toolName, ["action": "edit", "commands": set("A1", "one")]) + [AgentScript.toolUse]))
        h.provider.script(.reply(AgentScript.text("Wrote one in A1.") + [AgentScript.endTurn]))
        try await h.vm.runAgentLoop()
        await host.settled()
        func transcript(_ messages: [ChatMessage]) -> [String] {
            messages.map { "\($0.role):\($0.content)|" + $0.blocks.map(\.content).joined(separator: "|") }
        }
        let before = transcript(h.vm.messages)
        XCTAssertTrue(before.contains { $0.hasPrefix("user:Fill A1") })
        XCTAssertTrue(before.contains { $0.contains("Wrote one in A1.") }, "\(before)")
        XCTAssertNotNil(h.vm.sessionId, "a sent chat has its session row")
        model.closeAsk()
        XCTAssertFalse(session.isOpen)
        XCTAssertNil(h.vm.editorHost, "detached")
        XCTAssertEqual(transcript(h.vm.messages), before, "detaching keeps the conversation")
        model.openAsk(withSelection: false)
        await session.open()
        XCTAssertTrue(session.vm === h.vm && h.vm.editorHost === host, "reattached to the same chat")
        XCTAssertEqual(transcript(session.vm?.messages ?? []), before, "and the messages are all there")
        XCTAssertEqual(EditorChatEarlier.count(messages: h.vm.messages), 0, "one exchange: nothing folded yet")
        model.closeAsk()
    }

    // MARK: The chat list

    /// A "sheets" row opens its spreadsheet with the panel (renamed: still), and a deleted file says no, so the row opens
    /// as a plain chat.
    func testTheChatListOpensTheSpreadsheetWithThePanel() async throws {
        let url = try await blank()
        let id = SheetsDocumentID.id(for: url)
        SheetsEditorDocuments.register()
        XCTAssertEqual(EditorDocumentCatalog.stubTools(for: "sheets").map(\.name), [SheetsAsk.toolName])
        var posted: [Notification] = []
        let observer = NotificationCenter.default.addObserver(forName: .senkoSheetsOpenAsk, object: nil, queue: nil) { posted.append($0) }
        defer { NotificationCenter.default.removeObserver(observer) }
        var shown: [URL] = []
        let ref = DocumentRef(kind: "sheets", id: id.uuidString, name: "Book")
        XCTAssertTrue(SheetsEditorDocuments.open(ref) { shown.append($0) })
        XCTAssertEqual(shown.map(\.lastPathComponent), ["Book.xlsx"], "the editor is asked for the file")
        XCTAssertEqual((posted.first?.object as? URL)?.lastPathComponent, "Book.xlsx", "an editor already showing it opens the panel")
        XCTAssertTrue(SheetsEditorDocuments.takeAskRequest(for: url), "the editor that opens takes the panel request")
        XCTAssertFalse(SheetsEditorDocuments.takeAskRequest(for: url), "once")

        let renamed = url.deletingLastPathComponent().appendingPathComponent("Budget.xlsx")
        try FileManager.default.moveItem(at: url, to: renamed)
        shown = []
        XCTAssertTrue(SheetsEditorDocuments.open(ref) { shown.append($0) }, "a rename keeps the row")
        XCTAssertEqual(shown.map(\.lastPathComponent), ["Budget.xlsx"])
        XCTAssertTrue(SheetsEditorDocuments.takeAskRequest(for: renamed))

        try FileManager.default.removeItem(at: renamed)
        shown = []
        posted = []
        XCTAssertFalse(EditorDocumentCatalog.open(ref), "a deleted spreadsheet opens as a plain chat")
        XCTAssertTrue(shown.isEmpty && posted.isEmpty)
        XCTAssertFalse(EditorDocumentCatalog.open(DocumentRef(kind: "sheets", id: "not-a-uuid", name: "x")))
    }

    // MARK: The expanded window's side column

    /// Hosts the real SheetsEditorView on `model`: `frame` is the window, `windowSize` what the editor is told the window
    /// is (`\.windowSize`, which picks Ask's placement). A regular width, as an iPad or the unfolded Duo, gives the ribbon.
    private func hostEditor(_ model: SheetsDocumentModel, size: CGSize) async throws -> UIWindow {
        try await hosting.waitForScene()
        return hosting.host(SheetsEditorView(model: model, claim: nil, sideRailOverride: false, onClose: {}, onOpenCopy: { _ in })
                                .environment(\.windowSize, size)
                                .environment(\.horizontalSizeClass, .regular),
                            width: size.width, height: size.height,
                            safeArea: false) // the Duo host's rail inset isn't part of an expanded window
    }

    /// Waits (the editor's tasks run on the main actor between the waits) until `done` holds.
    private func wait(_ window: UIWindow, _ what: String, _ done: () -> Bool) async throws {
        let deadline = Date().addingTimeInterval(30)
        while !done(), Date() < deadline {
            hosting.settle(window, turns: 1)
            try await Task.sleep(for: .milliseconds(20))
        }
        hosting.settle(window, turns: 4)
        XCTAssertTrue(done(), what)
    }

    /// In an expanded window (an iPad, the unfolded Duo) the panel is a column on the trailing edge and the editor moves
    /// over for it: the grid ends where the panel starts. The real editor, opened from a document chat (the panel opens
    /// with the spreadsheet), in a 1000×800 window.
    func testTheExpandedWindowPutsThePanelBesideTheGrid() async throws {
        let model = try await open()
        model.askLoadVM = { _ in AIChatViewModel() }
        let ref = DocumentRef(kind: "sheets", id: SheetsDocumentID.id(for: model.url).uuidString, name: "Book")
        XCTAssertTrue(SheetsEditorDocuments.open(ref) { _ in })
        let size = CGSize(width: 1000, height: 800)
        let window = try await hostEditor(model, size: size)
        try await wait(window, "the panel opened with the spreadsheet") {
            hosting.element("sheets.ask.composer", in: window) != nil && hosting.element("sheets.grid", in: window) != nil
        }
        let panel = try XCTUnwrap(hosting.element("sheets.ask.panel", in: window)).accessibilityFrame
        let grid = try XCTUnwrap(hosting.element("sheets.grid", in: window)).accessibilityFrame
        XCTAssertNil(hosting.element("sheets.ask.grabber", in: window), "a side column, not the sheet")
        let composer = try XCTUnwrap(hosting.element("sheets.ask.composer", in: window)).accessibilityFrame
        XCTAssertEqual(composer.width, EditorChatPanelPlacement.sideWidth(windowWidth: size.width) - 16, accuracy: 1)
        XCTAssertGreaterThan(panel.minX, size.width / 3, "on the trailing side")
        XCTAssertGreaterThan(grid.width, 300, "the grid keeps its room")
        XCTAssertLessThanOrEqual(grid.maxX, panel.minX + 1, "the grid isn't covered: \(grid) panel \(panel)")
        XCTAssertNotNil(hosting.element("sheets.ask.minimize", in: window), "Minimize in the column's header")
        hosting.shot(window, "ios-sheets-side-hosted")
        model.closeAsk()
    }

    /// The Home ribbon's Ask Senko pill opens the column in an expanded window, beside the grid, with no chip.
    func testTheRibbonPillOpensTheColumnBesideTheGrid() async throws {
        let model = try await open()
        model.askLoadVM = { _ in AIChatViewModel() }
        let size = CGSize(width: 1000, height: 800)
        let window = try await hostEditor(model, size: size)
        try await wait(window, "the ribbon's pill") { hosting.element("sheets.ribbon.ask", in: window) != nil }
        XCTAssertNil(hosting.element("sheets.ask.panel", in: window))
        let pill = try XCTUnwrap(hosting.element("sheets.ribbon.ask", in: window))
        XCTAssertTrue(pill.accessibilityActivate(), "the pill activates")
        try await wait(window, "the pill opened the panel") { hosting.element("sheets.ask.composer", in: window) != nil }
        let panel = try XCTUnwrap(hosting.element("sheets.ask.panel", in: window)).accessibilityFrame
        let grid = try XCTUnwrap(hosting.element("sheets.grid", in: window)).accessibilityFrame
        XCTAssertNil(hosting.element("sheets.ask.grabber", in: window), "a side column, not the sheet")
        XCTAssertNil(hosting.element("sheets.ask.chip", in: window), "the ribbon opens the panel empty")
        XCTAssertLessThanOrEqual(grid.maxX, panel.minX + 1, "the grid isn't covered: \(grid) panel \(panel)")
        model.closeAsk()
    }

    /// The PivotTable field panel (320 pt beside the grid on a wide window) and Ask's column never share the room:
    /// the field panel opening hides the column and keeps the chat; Ask opening closes the field panel.
    func testThePivotFieldPanelAndTheAskColumnAreExclusive() async throws {
        let model = try await open()
        model.askLoadVM = { _ in AIChatViewModel() }
        let window = try await hostEditor(model, size: CGSize(width: 1000, height: 800))
        try await wait(window, "the editor") { hosting.element("sheets.grid", in: window) != nil }
        model.openAsk(withSelection: false)
        try await wait(window, "the column") { hosting.element("sheets.ask.composer", in: window) != nil }
        let session = try XCTUnwrap(model.askSession)
        model.pivotPanelOpen = true // what entering a PivotTable's report or the menu's PivotTable Fields does
        try await wait(window, "the column gone") { hosting.element("sheets.ask.panel", in: window) == nil }
        XCTAssertFalse(model.askOpen)
        XCTAssertTrue(model.askSession === session && session.isOpen, "the chat stays as it is")
        model.openAsk(withSelection: false)
        try await wait(window, "the column back, the field panel closed") {
            hosting.element("sheets.ask.composer", in: window) != nil && !model.pivotPanelOpen
        }
        XCTAssertTrue(model.askSession === session, "the same chat")
        // Review M5: mid-message the column stays (the locked editor shows why, with Stop); the field panel waits.
        try XCTUnwrap(session.vm).isProcessing = true
        model.pivotPanelOpen = true
        try await wait(window, "the field panel gave way") { !model.pivotPanelOpen }
        XCTAssertTrue(model.askOpen, "the column stays mid-message")
        XCTAssertNotNil(hosting.element("sheets.ask.composer", in: window))
        session.vm?.isProcessing = false
        model.closeAsk()
    }

    // MARK: The scripted chat (-sheetsAskFake)

    /// The UI tests' scripted model: a new message reads the sheet, the read's result gets "Senko" in the note's first
    /// cell, the edit's result one line.
    func testTheScriptedProviderPlaysTheOldUITestTurns() throws {
        func args(_ events: [AgentStreamEvent]) -> (id: String, args: [String: Any])? {
            events.compactMap { event -> (String, [String: Any])? in
                if case .toolCallComplete(let id, SheetsAsk.toolName, let args, _) = event { return (id, args) } else { return nil }
            }.first
        }
        let note = EditorContextNote.apply(note: "Spreadsheet: Book.xlsx\nQ1 · B2:C9\nSelected: Q1 · B2:C9 (range B2:C9)",
                                           to: [AgentMessage(role: .user, parts: [.text("Write my name")])])
        let read = try XCTUnwrap(args(ScriptedEditorTurns.sheets(note)))
        XCTAssertEqual(read.args["action"] as? String, "outline", "read before the edit")
        func result(_ id: String) -> AgentMessage {
            AgentMessage(role: .user, parts: [.toolResult(id: id, name: SheetsAsk.toolName, content: "{}", isError: false)])
        }
        let afterRead = note + [AgentMessage(role: .assistant, parts: []), result(read.id)]
        let edit = try XCTUnwrap(args(ScriptedEditorTurns.sheets(afterRead)))
        XCTAssertEqual(edit.args["commands"] as? String, "[{\"id\":\"cell.set\",\"params\":{\"cell\":\"B2\",\"input\":\"Senko\",\"sheet\":\"Q1\"}}]")
        XCTAssertTrue(ScriptedEditorTurns.sheetsPosition([]) == ("Sheet1", "A1"), "no note: A1 on Sheet1")
        let reply = ScriptedEditorTurns.sheets(afterRead + [AgentMessage(role: .assistant, parts: []), result(edit.id)])
        let text = reply.compactMap { if case .textDelta(let t) = $0 { return t } else { return nil } }.joined()
        XCTAssertEqual(text, "I wrote Senko in the selected cell.")
    }
}
