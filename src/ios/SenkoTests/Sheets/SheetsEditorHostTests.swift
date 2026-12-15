import XCTest
@testable import Senko
import SenkoSheets

/// Autosave that never fires (closing still saves).
private struct HeldAutosave: DocAutosaveScheduler {
    func schedule(after seconds: TimeInterval, _ work: @escaping @Sendable @MainActor () -> Void) -> DocScheduledWork { Held() }
    private struct Held: DocScheduledWork { func cancel() {} }
}

/// SheetsDocumentID and SheetsEditorHost on the real engine (phase 3 Task 4): the id through renames and copies; the
/// tool, prompt section and note; edits counted and one Undo replaying them all; the lock from the first edit until
/// `endMessage`; the revision-guarded Undo; stale edits; closing mid-run; calls fired together running in order (R4);
/// two spreadsheets; a real chat run. Scenarios ported from SheetsCommandTests' old SheetsAskModel tests.
/// Android twin: SheetsEditorHostTest.kt.
@MainActor
final class SheetsEditorHostTests: XCTestCase {
    private var root: URL!
    private var models: [SheetsDocumentModel] = []

    override func setUp() async throws {
        try requireEnglishStrings()
        root = try OfficeFixtures.temporaryDirectory().appendingPathComponent("Documents")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDown() async throws {
        for model in models { await model.close(discarding: true) }
        models = []
        try? FileManager.default.removeItem(at: root.deletingLastPathComponent())
    }

    // MARK: Helpers

    private func blank(_ name: String = "Book") async throws -> URL {
        try DocumentStore(root: root).create(title: name, template: try await OfficeDocumentsModel.blankWorkbook(), extension: "xlsx")
    }

    private func open(_ name: String = "Book") async throws -> (SheetsDocumentModel, SheetsEditorHost) {
        let url = try await blank(name)
        let model = try await SheetsDocumentModel.open(url, scheduler: HeldAutosave())
        models.append(model)
        return (model, SheetsEditorHost(model: model, url: url))
    }

    private func call(_ host: SheetsEditorHost, _ args: [String: Any]) async -> EditorHostToolResult {
        await host.handle(name: SheetsAsk.toolName, argumentsJSON: AgentTranscript.json(args))
    }

    private func set(_ cell: String, _ input: String) -> String {
        "[{\"id\":\"cell.set\",\"params\":{\"cell\":\"\(cell)\",\"input\":\"\(input)\",\"sheet\":0}}]"
    }

    private func write(_ host: SheetsEditorHost, _ cell: String, _ input: String) async -> EditorHostToolResult {
        await call(host, ["action": "edit", "commands": set(cell, input)])
    }

    private func outline(_ host: SheetsEditorHost) async -> EditorHostToolResult {
        await call(host, ["action": "outline"])
    }

    private func end(_ host: SheetsEditorHost, _ outcome: EditorMessageOutcome = .completed) async {
        host.endMessage(outcome)
        await host.settled()
    }

    private func text(_ model: SheetsDocumentModel, _ a1: String) async throws -> String {
        let cell = try XCTUnwrap(SheetRange(a1: a1))
        let view = try await model.engine.viewport(SheetViewport.Request(sheet: 0, row: cell.row, col: cell.col, rows: 1, cols: 1))
        return view.cells.first { $0.row == cell.row && $0.col == cell.col }?.text ?? ""
    }

    private func wait(_ seconds: TimeInterval = 5, _ condition: () -> Bool) async throws {
        let deadline = Date().addingTimeInterval(seconds)
        while !condition() {
            guard Date() < deadline else { XCTFail("timed out waiting"); return }
            try await Task.sleep(for: .milliseconds(20))
        }
    }

    // MARK: Document id

    func testTheIdSurvivesARename() async throws {
        let url = try await blank()
        XCTAssertNil(SheetsDocumentID.stored(on: url))
        let id = SheetsDocumentID.id(for: url)
        XCTAssertEqual(SheetsDocumentID.stored(on: url), id, "assigned on first ask")
        XCTAssertEqual(SheetsDocumentID.id(for: url), id, "and kept")
        let renamed = root.appendingPathComponent("Budget 2027.xlsx")
        try FileManager.default.moveItem(at: url, to: renamed)
        XCTAssertEqual(SheetsDocumentID.id(for: renamed), id)
        XCTAssertEqual(SheetsDocumentID.url(for: id, in: root)?.lastPathComponent, "Budget 2027.xlsx")
        XCTAssertNil(SheetsDocumentID.url(for: UUID(), in: root), "an unknown id finds nothing")
        try FileManager.default.removeItem(at: renamed)
        XCTAssertNil(SheetsDocumentID.url(for: id, in: root), "a deleted file isn't found")
    }

    func testTheIdSurvivesSenkosSaves() async throws {
        let url = try await blank()
        let model = try await SheetsDocumentModel.open(url, scheduler: HeldAutosave())
        models.append(model)
        let host = SheetsEditorHost(model: model, url: url)
        let id = try XCTUnwrap(UUID(uuidString: host.documentRef.id))
        host.beginMessage()
        let edit = await write(host, "A1", "saved")
        XCTAssertTrue(edit.success, edit.text)
        await end(host)
        XCTAssertEqual(SheetsDocumentID.stored(on: url), id, "Senko's edit writes the file atomically and keeps the id")
        await model.setCell(SheetCell(row: 1, col: 0), sheet: 0, input: "user")
        await model.close()
        XCTAssertEqual(SheetsDocumentID.stored(on: url), id, "and so does the editor's own save")
        XCTAssertEqual(SheetsDocumentID.url(for: id, in: root)?.lastPathComponent, "Book.xlsx")
    }

    func testACopyMadeOutsideSenkoGetsANewId() async throws {
        let url = try await blank()
        let id = SheetsDocumentID.id(for: url)
        let copy = root.appendingPathComponent("Book copy.xlsx")
        try FileManager.default.copyItem(at: url, to: copy)
        let copyID = SheetsDocumentID.id(for: copy)
        XCTAssertNotEqual(copyID, id, "the copy gets its own id")
        XCTAssertEqual(SheetsDocumentID.stored(on: copy), copyID)
        XCTAssertEqual(SheetsDocumentID.id(for: url), id, "the original keeps its id")
        XCTAssertEqual(SheetsDocumentID.url(for: id, in: root)?.lastPathComponent, "Book.xlsx")
        XCTAssertEqual(SheetsDocumentID.url(for: copyID, in: root)?.lastPathComponent, "Book copy.xlsx")
    }

    /// Fix round 1 (review I3): a lone file whose inode changed (a move across volumes, a restore, a safe-save that
    /// keeps attributes) is no copy: it keeps its id and is stamped again.
    func testALoneFileWhoseInodeChangedKeepsItsId() async throws {
        let url = try await blank()
        let id = SheetsDocumentID.id(for: url)
        SheetsDocumentID.stampWrongInodeForTesting(on: url)
        XCTAssertEqual(SheetsDocumentID.stored(on: url), id)
        XCTAssertEqual(SheetsDocumentID.url(for: id, in: root)?.lastPathComponent, "Book.xlsx")
        XCTAssertEqual(SheetsDocumentID.id(for: url), id)
        // Stamped again: a copy made now is told apart.
        let copy = root.appendingPathComponent("Book copy.xlsx")
        try FileManager.default.copyItem(at: url, to: copy)
        XCTAssertNotEqual(SheetsDocumentID.id(for: copy), id)
        XCTAssertEqual(SheetsDocumentID.id(for: url), id)
    }

    /// Review minor 1: an `.xls`'s first save makes an `.xlsx` beside it; the id moves to the file now edited.
    func testTheIdMovesWithAnXlsToItsXlsx() async throws {
        let xls = root.appendingPathComponent("Old.xls")
        try FileManager.default.copyItem(at: try await blank("Old"), to: xls)
        let xlsx = root.appendingPathComponent("Old saved.xlsx")
        FileManager.default.createFile(atPath: xlsx.path, contents: Data("x".utf8))
        let id = SheetsDocumentID.id(for: xls)
        SheetsDocumentID.transfer(from: xls, to: xlsx)
        XCTAssertNil(SheetsDocumentID.stored(on: xls))
        XCTAssertEqual(SheetsDocumentID.stored(on: xlsx), id)
        XCTAssertEqual(SheetsDocumentID.url(for: id, in: root)?.lastPathComponent, "Old saved.xlsx")
    }

    // MARK: Surface

    func testTheToolIsSheetsAsksAndTheRefIsTheFile() async throws {
        let (model, host) = try await open()
        XCTAssertEqual(host.tools.count, 1)
        let tool = try XCTUnwrap(host.tools.first)
        XCTAssertEqual(tool.name, SheetsAsk.tool.name)
        XCTAssertEqual(tool.description, SheetsAsk.tool.description)
        XCTAssertEqual(tool.parameters.keys.sorted(), SheetsAsk.tool.parameters.keys.sorted())
        XCTAssertEqual(tool.propertyOrdering, SheetsAsk.tool.propertyOrdering)
        XCTAssertEqual(tool.required, SheetsAsk.tool.required)
        XCTAssertEqual(host.documentRef.kind, "sheets")
        XCTAssertEqual(host.documentRef.id, SheetsDocumentID.stored(on: model.url)?.uuidString)
        XCTAssertEqual(host.documentRef.name, "Book")
        let prompt = host.promptSection
        XCTAssertTrue(prompt.hasPrefix("You are inside the user's spreadsheet 'Book'. Change it only with senko_sheets; never recreate "
                                       + "it as a file or describe edits instead of making them, unless the user asks for a file. "
                                       + "Read before you edit."), prompt)
        XCTAssertTrue(prompt.contains("- outline: ") && prompt.contains("- read: ") && prompt.contains("- edit: "), prompt)
        XCTAssertTrue(prompt.contains("ids are accepted:\n  cell.set {cell, input, sheet?}"), prompt)
        XCTAssertTrue(prompt.contains("  data.validate {cell, input}  review.workbookStatistics {}\nType numbers"), prompt)
        XCTAssertTrue(prompt.contains("stale_revision") && prompt.contains("read it again"), prompt)
        XCTAssertTrue(prompt.contains("Don't save the document's contents to memory unless the user asks."), prompt)
        XCTAssertFalse(prompt.contains("Each request stands alone"), "the chat keeps the conversation now")
        XCTAssertFalse(prompt.contains("{name}") || prompt.contains("{commands}"))
    }

    func testTheContextNoteIsTheAskContextText() async throws {
        let (model, host) = try await open()
        model.select(range: SheetRange(row: 1, col: 1, rows: 8, cols: 2), active: SheetCell(row: 1, col: 1))
        await model.lane.idle()
        XCTAssertEqual(SheetsEditorHost.askContext(model), "Sheet1 · B2:C9")
        try await wait { host.state.contextLine == "Sheet1 · B2:C9" }
        var note = await host.contextNote()
        XCTAssertEqual(note, "Spreadsheet: Book.xlsx\nSheet1 · B2:C9")
        host.setChip(withSelection: true)
        XCTAssertEqual(host.state.chip?.label, "Sheet1 · B2:C9")
        note = await host.contextNote()
        XCTAssertEqual(note, "Spreadsheet: Book.xlsx\nSheet1 · B2:C9\nSelected: Sheet1 · B2:C9 (range B2:C9)")
        model.select(SheetCell(row: 0, col: 0))
        note = await host.contextNote()
        XCTAssertTrue(note.contains("\nSheet1 · A1\nSelected: Sheet1 · B2:C9"), "the chip stays as it was set: \(note)")
        host.state.onRemoveChip()
        XCTAssertNil(host.state.chip)
        note = await host.contextNote()
        XCTAssertFalse(note.contains("Selected"), note)
    }

    // MARK: Edits, Undo and the lock

    func testEditsAreCountedAndOneUndoReplaysThemAll() async throws {
        let (model, host) = try await open()
        await model.setCell(SheetCell(row: 9, col: 0), sheet: 0, input: "mine")
        host.beginMessage()
        _ = await outline(host)
        let one = await write(host, "A1", "one")
        XCTAssertTrue(one.success, one.text)
        let two = await write(host, "A2", "two")
        XCTAssertTrue(two.success, two.text)
        XCTAssertEqual(host.edits, 2)
        XCTAssertEqual(host.holds, 1, "the lock is taken once")
        await end(host)
        XCTAssertEqual(host.undoEdits, 2)
        XCTAssertEqual(host.state.undo, .available)
        host.state.onUndo()
        try await wait { host.state.undo == .none }
        await model.lane.idle()
        let a1 = try await text(model, "A1"), a2 = try await text(model, "A2"), a10 = try await text(model, "A10")
        XCTAssertEqual([a1, a2], ["", ""], "one Undo takes the whole message back")
        XCTAssertEqual(a10, "mine", "Undo never removes the user's edit before Senko's")
    }

    func testAMessageWithoutEditsKeepsThePreviousUndoAndANewOneReplacesIt() async throws {
        let (model, host) = try await open()
        host.beginMessage()
        _ = await write(host, "A1", "one")
        await end(host)
        host.beginMessage()
        _ = await outline(host)
        await end(host)
        XCTAssertEqual(host.state.undo, .available, "reading doesn't drop the last Undo")
        host.beginMessage()
        _ = await outline(host)
        _ = await write(host, "B1", "two")
        await end(host)
        XCTAssertEqual(host.undoEdits, 1, "only the latest message's edits")
        await host.undo()
        let a1 = try await text(model, "A1"), b1 = try await text(model, "B1")
        XCTAssertEqual([a1, b1], ["one", ""])
    }

    func testTheLockBlocksUserInputFromTheFirstEditUntilEndMessage() async throws {
        let (model, host) = try await open()
        host.beginMessage()
        _ = await outline(host)
        XCTAssertTrue(model.acceptsInput, "reading doesn't lock")
        XCTAssertFalse(host.state.senkoEditing)
        await model.setCell(SheetCell(row: 4, col: 0), sheet: 0, input: "before")
        _ = await outline(host)
        let senko = await write(host, "A1", "Senko")
        XCTAssertTrue(senko.success, senko.text)
        XCTAssertTrue(model.askHolding)
        XCTAssertFalse(model.acceptsInput, "the user's input waits")
        XCTAssertTrue(host.state.senkoEditing)
        XCTAssertEqual(host.state.undo, .none)
        await model.setCell(SheetCell(row: 5, col: 0), sheet: 0, input: "locked")
        model.beginEditing(typing: "x")
        XCTAssertFalse(model.editing, "the formula bar doesn't open")
        model.undo()
        await model.lane.idle()
        let locked = try await text(model, "A6"), still = try await text(model, "A1")
        XCTAssertEqual(locked, "", "a user edit doesn't land while Senko edits")
        XCTAssertEqual(still, "Senko", "nor does the user's Undo")
        model.select(SheetCell(row: 2, col: 2))
        XCTAssertEqual(model.selection, SheetCell(row: 2, col: 2), "selecting stays allowed")
        let second = await write(host, "A2", "more")
        XCTAssertTrue(second.success, "the holder still edits: \(second.text)")
        await end(host, .stopped)
        XCTAssertFalse(model.askHolding)
        XCTAssertTrue(model.acceptsInput)
        XCTAssertFalse(host.state.senkoEditing)
        await model.setCell(SheetCell(row: 6, col: 0), sheet: 0, input: "after")
        let after = try await text(model, "A7"), before = try await text(model, "A5")
        XCTAssertEqual([after, before], ["after", "before"])
    }

    /// Fix round 1 (review I1): the lock covers the user's input only. Another senko-sheets call (the main chat, the
    /// guest shell) still finds the open editor at once, and Copy, Share and PDF, moving and Ask Senko keep working.
    func testWhileHeldOtherSenkoSheetsCallsAndReadsStillWork() async throws {
        let (model, host) = try await open()
        let claim = try XCTUnwrap(OfficeOpenDocuments.claimSheet(model.url))
        defer { OfficeOpenDocuments.releaseSheet(claim) }
        OfficeOpenDocuments.registerSheetModel(model, claim: claim)
        host.beginMessage()
        _ = await write(host, "A1", "Senko")
        XCTAssertTrue(model.askHolding)
        XCTAssertTrue(OfficeOpenDocuments.sheetModel(for: model.url) === model, "the held editor is still the open one")
        XCTAssertFalse(OfficeOpenDocuments.isSheetClosing(model.url))
        let env = SheetsOffloadBridge.environment(documentsDir: root, stdin: nil, sessionId: nil)
        let started = ContinuousClock.now
        let read = await SheetsCommand.run(["read", "Book", "--range", "A1"], env: env)
        XCTAssertNil(read.code, read.message ?? "")
        XCTAssertEqual(read.data?["open"] as? Bool, true, "read through the editor")
        XCTAssertLessThan(ContinuousClock.now - started, .seconds(5), "no wait for a 'closing' screen")
        XCTAssertTrue(model.isEnabled(.copy) || !model.commands.isEnabled("edit.copy"), "Copy stays enabled")
        XCTAssertTrue(model.allows(.copy) && model.allows(.askSenko))
        XCTAssertFalse(model.allows(.cut) || model.allows(.paste), "Cut and Paste are edits")
        let pdf = await model.makePDF()
        XCTAssertNotNil(pdf, "Share and PDF work while held")
        model.move(rows: 1, cols: 0)
        XCTAssertEqual(model.selection, SheetCell(row: 1, col: 0), "moving the selection stays allowed")
        await end(host)
    }

    /// Fix round 1 (review I2): the user is typing in the formula bar when Senko's first edit comes. The hold waits for
    /// the draft, which the user then commits: it lands, and Senko's edit follows it.
    func testADraftCommittedWhileTheFirstEditWaitsIsKept() async throws {
        let (model, host) = try await open()
        model.select(SheetCell(row: 4, col: 1))
        await model.lane.idle()
        host.beginMessage()
        _ = await outline(host)
        model.beginEditing(typing: "kept")
        XCTAssertTrue(model.editing)
        let senko = Task { await self.write(host, "A1", "Senko") }
        try await Task.sleep(for: .milliseconds(200))
        XCTAssertFalse(model.askHolding, "the hold waits for the formula bar")
        model.commitEditing(move: nil)
        let result = await senko.value
        await end(host)
        let kept = try await text(model, "B5"), a1 = try await text(model, "A1")
        XCTAssertEqual(kept, "kept", "the user's draft is never lost")
        XCTAssertFalse(result.success, "the user's edit came after Senko's read: re-read first. \(result.text)")
        XCTAssertTrue(result.text.contains("stale_revision"), result.text)
        XCTAssertEqual(a1, "")
        XCTAssertFalse(model.askHolding)
    }

    /// Fix round 2: a formula bar still open after `draftWait` is never committed for the user. The edit is refused
    /// `busy` with guidance, nothing is held, and the draft stays open.
    func testADraftLeftOpenRefusesTheEditAndStaysOpen() async throws {
        let (model, host) = try await open()
        let wait = SheetsEditorHost.draftWait
        SheetsEditorHost.draftWait = .milliseconds(100)
        defer { SheetsEditorHost.draftWait = wait }
        model.select(SheetCell(row: 4, col: 1))
        await model.lane.idle()
        host.beginMessage()
        model.beginEditing(typing: "mine")
        let result = await write(host, "A1", "Senko")
        XCTAssertFalse(result.success)
        XCTAssertTrue(result.text.contains("\"busy\"") && result.text.contains("finish typing"), result.text)
        XCTAssertTrue(model.editing, "the formula bar stays open")
        XCTAssertEqual(model.draft, "mine", "the draft is untouched")
        XCTAssertFalse(model.askHolding)
        XCTAssertFalse(host.state.senkoEditing)
        await end(host)
        let a1 = try await text(model, "A1"), b5 = try await text(model, "B5")
        XCTAssertEqual([a1, b5], ["", ""], "nothing was written")
        model.commitEditing(move: nil)
        await model.lane.idle()
        let mine = try await text(model, "B5")
        XCTAssertEqual(mine, "mine", "the user still commits their own draft")
    }

    func testUndoIsGuardedByRevision() async throws {
        let (model, host) = try await open()
        host.beginMessage()
        _ = await write(host, "A1", "Senko")
        await end(host)
        XCTAssertEqual(host.state.undo, .available)
        XCTAssertTrue(host.canUndo)
        await model.setCell(SheetCell(row: 5, col: 5), sheet: 0, input: "mine")
        try await wait { host.state.undo != .available }
        XCTAssertEqual(host.state.undo, .unavailable(SheetsEditorHost.changedSinceMessage))
        XCTAssertEqual(SheetsEditorHost.changedSinceMessage, "The sheet changed since, so Undo is off.")
        XCTAssertFalse(host.canUndo)
        await host.undo()
        await model.lane.idle()
        let senko = try await text(model, "A1"), mine = try await text(model, "F6")
        XCTAssertEqual([senko, mine], ["Senko", "mine"], "Undo never undoes the user's later work")
    }

    /// Final review I3: only the panel's own edits skip the "Senko edited this sheet" note. Another chat's `senko-sheets`
    /// edit while the panel's message holds the sheet is announced, and the note's Undo takes it back once the sheet is
    /// let go. Android twin: SheetsModel.PanelEdit.
    func testAnotherChatsEditDuringTheHoldStillGetsTheNote() async throws {
        let (model, host) = try await open()
        host.beginMessage()
        let senko = await write(host, "A1", "Senko")
        XCTAssertTrue(senko.success, senko.text)
        XCTAssertTrue(model.askHolding)
        XCTAssertNil(model.agentUpdate, "the panel's own edit has no note")
        let env = SheetsCommandEnvironment(documentsDir: model.url.deletingLastPathComponent(),
                                           openWorkbook: { [weak model] url in
                                               guard let model, SheetsCommand.key(url) == SheetsCommand.key(model.url) else { return nil }
                                               return model
                                           },
                                           agent: SheetsAgentEngine.live)
        let other = await SheetsCommand.run(["edit", model.url.lastPathComponent, "--commands", set("B1", "chat")], env: env)
        XCTAssertNil(other.code, other.message ?? "")
        XCTAssertNotNil(model.agentUpdate, "another chat's edit during the hold is announced")
        await end(host)
        XCTAssertEqual(host.state.undo, .unavailable(SheetsEditorHost.changedSinceMessage), "the panel's Undo doesn't cover it")
        XCTAssertTrue(model.canUndoAgentEdit, "the note's Undo works once the sheet is let go")
        model.undoAgentEdit()
        await model.lane.idle()
        let a1 = try await text(model, "A1"), b1 = try await text(model, "B1")
        XCTAssertEqual([a1, b1], ["Senko", ""], "the note's Undo takes back only the other chat's edit")
    }

    /// Final review I5: the panel's Undo never cancels a formula-bar draft the user is typing; it waits for the draft.
    func testThePanelsUndoWaitsForAFormulaBarDraft() async throws {
        let (model, host) = try await open()
        host.beginMessage()
        _ = await write(host, "A1", "Senko")
        await end(host)
        XCTAssertTrue(host.canUndo)
        model.select(SheetCell(row: 4, col: 4))
        model.beginEditing(typing: "draft")
        XCTAssertTrue(model.editing)
        XCTAssertFalse(host.canUndo, "an open formula bar would be dropped")
        await host.undo()
        await model.lane.idle()
        XCTAssertTrue(model.editing, "the draft stays open")
        let a1 = try await text(model, "A1")
        XCTAssertEqual(a1, "Senko", "Undo did nothing")
        model.cancelEditing()
        XCTAssertTrue(host.canUndo, "Undo comes back once the formula bar closes")
    }

    func testAStaleEditIsRefusedWithReReadGuidance() async throws {
        let (model, host) = try await open()
        host.beginMessage()
        _ = await outline(host)
        await model.setCell(SheetCell(row: 0, col: 1), sheet: 0, input: "user")
        let stale = await write(host, "A1", "Senko")
        XCTAssertFalse(stale.success)
        XCTAssertTrue(stale.text.contains("stale_revision") && stale.text.contains("Read it again"), stale.text)
        XCTAssertFalse(model.askHolding, "a refused first edit doesn't lock the user out")
        XCTAssertFalse(host.state.senkoEditing)
        let blind = await write(host, "A1", "Senko")
        XCTAssertFalse(blind.success, "never retried blindly")
        XCTAssertTrue(blind.text.contains("stale_revision"), blind.text)
        _ = await call(host, ["action": "read", "range": "A1:B2"])
        let retry = await write(host, "A1", "Senko")
        XCTAssertTrue(retry.success, retry.text)
        await end(host)
        XCTAssertEqual(host.undoEdits, 1)
        await host.undo()
        let a1 = try await text(model, "A1"), b1 = try await text(model, "B1")
        XCTAssertEqual([a1, b1], ["", "user"], "the user's edit was never merged into Senko's")
    }

    func testClosingMidRunSettles() async throws {
        let (model, host) = try await open()
        host.beginMessage()
        _ = await write(host, "A1", "one")
        _ = await write(host, "A2", "two")
        XCTAssertTrue(model.askHolding)
        // The editor goes away while the message still runs: the host lets go out of turn.
        host.abandonHold()
        XCTAssertFalse(model.askHolding)
        XCTAssertTrue(model.acceptsInput)
        XCTAssertFalse(host.state.senkoEditing)
        XCTAssertEqual(host.state.undo, .available, "the message's edits are the panel's Undo")
        let late = await write(host, "A3", "late")
        XCTAssertFalse(late.success, "a call that outlives the close never takes the sheet back")
        XCTAssertFalse(model.askHolding)
        host.endMessage(.stopped)
        await host.settled()
        XCTAssertEqual(host.undoEdits, 2, "the late end changes nothing")
        XCTAssertEqual(host.state.undo, .available)
        await host.undo()
        let a1 = try await text(model, "A1"), a2 = try await text(model, "A2"), a3 = try await text(model, "A3")
        XCTAssertEqual([a1, a2, a3], ["", "", ""])
    }

    func testTheEditorClosingMidMessageStillSettles() async throws {
        let (model, host) = try await open()
        host.beginMessage()
        _ = await write(host, "A1", "one")
        let closing = Task { await model.close() }
        let late = await write(host, "A2", "two")
        await closing.value
        XCTAssertFalse(late.success, "the editor closed")
        host.endMessage(.stopped)
        await host.settled()
        XCTAssertFalse(model.askHolding)
        XCTAssertFalse(host.state.senkoEditing)
        XCTAssertEqual(host.undoEdits, 1)
        XCTAssertEqual(host.state.undo, .none, "nothing to undo in a closed editor")
        let note = await host.contextNote()
        XCTAssertEqual(note, "Spreadsheet: Book.xlsx\nThe spreadsheet isn't open.", "the same file name as while open")
    }

    /// Ruling R4: the chat runs a turn's calls in parallel (up to 10). Fired together, they run one after the other in
    /// the host, in the order they came, each at the last one's revision: no stale refusal, one lock, one Undo.
    func testCallsFiredTogetherRunInOrderWithoutInterleaving() async throws {
        let (model, host) = try await open()
        host.beginMessage()
        _ = await outline(host)
        let calls = (1...6).map { index in
            let args = AgentTranscript.json(["action": "edit",
                                             "commands": "[{\"id\":\"cell.set\",\"params\":{\"cell\":\"A\(index)\",\"input\":\"\(index)\",\"sheet\":0}},"
                                                + "{\"id\":\"cell.set\",\"params\":{\"cell\":\"C1\",\"input\":\"\(index)\",\"sheet\":0}}]"])
            return Task { await host.handle(name: SheetsAsk.toolName, argumentsJSON: args) }
        }
        var results: [EditorHostToolResult] = []
        for call in calls { results.append(await call.value) }
        XCTAssertTrue(results.allSatisfy(\.success), results.map(\.text).joined(separator: "\n"))
        let revisions = results.compactMap { result in
            ((try? JSONSerialization.jsonObject(with: Data(result.text.utf8))) as? [String: Any])?["revision"] as? Int
        }
        XCTAssertEqual(revisions.count, 6)
        XCTAssertEqual(revisions, revisions.sorted(), "applied in the order they came")
        XCTAssertEqual(Set(revisions).count, 6)
        // Outline, then six edits: each one ended before the next started.
        let expected = (0..<7).flatMap { ["start \($0)", "end \($0)"] }
        XCTAssertEqual(host.trace, expected)
        XCTAssertEqual(host.holds, 1)
        XCTAssertEqual(host.edits, 6)
        let last = try await text(model, "C1")
        XCTAssertEqual(last, "6", "the last call came last")
        await end(host)
        await host.undo()
        for index in 1...6 {
            let cell = try await text(model, "A\(index)")
            XCTAssertEqual(cell, "", "A\(index)")
        }
    }

    func testTwoHostsEditOnlyTheirOwnSpreadsheets() async throws {
        let (book, bookHost) = try await open("Book")
        let (other, otherHost) = try await open("Other")
        XCTAssertNotEqual(bookHost.documentRef, otherHost.documentRef)
        bookHost.beginMessage()
        otherHost.beginMessage()
        _ = await write(bookHost, "A1", "book")
        _ = await write(otherHost, "A1", "other")
        XCTAssertTrue(book.askHolding && other.askHolding)
        await end(bookHost)
        XCTAssertFalse(book.askHolding)
        XCTAssertTrue(other.askHolding, "one host's end never lets another's sheet go")
        await end(otherHost)
        let inBook = try await text(book, "A1"), inOther = try await text(other, "A1")
        XCTAssertEqual([inBook, inOther], ["book", "other"])
    }

    func testAChatRunEditsTheSheetAsOneUndo() async throws {
        let (model, host) = try await open()
        let h = AgentLoopHarness()
        await h.start()
        addTeardownBlock { await h.stop() }
        h.seedUserTurn("Fill two cells")
        h.vm.attach(host)
        h.provider.script(.reply(AgentScript.tool("t1", SheetsAsk.toolName, ["action": "edit", "commands": set("A1", "one")]) + [AgentScript.toolUse]))
        h.provider.script(.reply(AgentScript.tool("t2", SheetsAsk.toolName, ["action": "edit", "commands": set("A2", "two")]) + [AgentScript.toolUse]))
        h.provider.script(.reply(AgentScript.text("Filled A1 and A2.") + [AgentScript.endTurn]))
        try await h.vm.runAgentLoop()
        await host.settled()
        let request = try XCTUnwrap(h.provider.requests.first)
        XCTAssertTrue(request.toolNames.contains(SheetsAsk.toolName))
        XCTAssertTrue(request.systemPrompt?.contains("You are inside the user's spreadsheet 'Book'") == true)
        let a1 = try await text(model, "A1"), a2 = try await text(model, "A2")
        XCTAssertEqual([a1, a2], ["one", "two"])
        XCTAssertFalse(model.askHolding)
        XCTAssertEqual(host.state.undo, .available)
        await host.undo()
        let u1 = try await text(model, "A1"), u2 = try await text(model, "A2")
        XCTAssertEqual([u1, u2], ["", ""])
        h.vm.detach()
    }
}
