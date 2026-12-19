import XCTest
@testable import Senko
import SenkoSheets

/// Autosave that never fires (closing still saves).
private struct HeldAutosave: DocAutosaveScheduler {
    func schedule(after seconds: TimeInterval, _ work: @escaping @Sendable @MainActor () -> Void) -> DocScheduledWork { Held() }
    private struct Held: DocScheduledWork { func cancel() {} }
}

/// A write that always fails (a full disk, a locked file).
private struct WriteFailed: Error {}

/// R4b: `senko-sheets` on iOS: argument parsing, the Documents folder, routing to an open editor
/// (prepare, write, commit, refresh, note) or a headless session, U-3, stale revisions, a failed
/// write, create, export, the card and Ask Senko, every action on the real engine (`SS_AGENT`
/// included; src/shared/sheets/agent.md).
@MainActor
final class SheetsCommandTests: XCTestCase {
    private var root: URL!

    /// The engine's own `SS_AGENT` (R4a).
    static let agent: SheetsAgentCall = SheetsAgentEngine.live

    override func setUp() async throws {
        root = try OfficeFixtures.temporaryDirectory().appendingPathComponent("Documents")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: root.deletingLastPathComponent())
    }

    private func env(open: SheetsOpenWorkbook? = nil, stdin: String? = nil, files: [String: String] = [:],
                     write: (@Sendable (Data, URL) throws -> Void)? = nil) -> SheetsCommandEnvironment {
        var env = SheetsCommandEnvironment(documentsDir: root, openWorkbook: { url in
            guard let open, SheetsCommand.key(url) == SheetsCommand.key(open.workbookURL) else { return nil }
            return open
        }, agent: Self.agent, stdin: stdin)
        if let write { env.write = write }
        env.readInput = { files[$0] }
        return env
    }

    private func blank(_ name: String = "Book") async throws -> URL {
        try DocumentStore(root: root).create(title: name, template: try await OfficeDocumentsModel.blankWorkbook(), extension: "xlsx")
    }

    /// The shown text of a cell in the file on disk.
    private func onDisk(_ url: URL, _ a1: String, sheet: Int = 0) async throws -> String {
        let engine = try await SheetsEngine(name: url.lastPathComponent, file: try Data(contentsOf: url))
        defer { Task { try? await engine.close() } }
        return try await text(engine, a1, sheet: sheet)
    }

    private func text(_ engine: SheetsEngine, _ a1: String, sheet: Int = 0) async throws -> String {
        let cell = try XCTUnwrap(SheetRange(a1: a1))
        let view = try await engine.viewport(SheetViewport.Request(sheet: sheet, row: cell.row, col: cell.col, rows: 1, cols: 1))
        return view.cells.first { $0.row == cell.row && $0.col == cell.col }?.text ?? ""
    }

    private func waitUntil(timeout: TimeInterval = 10, _ condition: () -> Bool) async throws {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition() {
            if Date() > deadline {
                XCTFail("timed out waiting")
                throw CancellationError()
            }
            try await Task.sleep(for: .milliseconds(20))
        }
    }

    private func set(_ cell: String, _ input: String) -> String {
        "[{\"id\":\"cell.set\",\"params\":{\"cell\":\"\(cell)\",\"input\":\"\(input)\",\"sheet\":0}}]"
    }

    // MARK: Arguments and paths

    func testArgumentsParse() throws {
        let read = try SheetsCommand.parse(["read", "Budget", "--sheet", "Q1", "--range=A1:C3", "--formulas", "--compact"])
        XCTAssertEqual(read, SheetsCommand.Parsed(command: "read", file: "Budget", options: ["--sheet": "Q1", "--range": "A1:C3"], flags: ["--formulas"]))
        let edit = try SheetsCommand.parse(["edit", "--revision", "4", "--copy", "--", "-odd name"])
        XCTAssertEqual(edit.file, "-odd name", "after --, every argument is positional")
        XCTAssertEqual(edit.options["--revision"], "4")
        XCTAssertEqual(edit.flags, ["--copy"])

        func refused(_ args: [String], _ fragment: String, line: UInt = #line) {
            XCTAssertThrowsError(try SheetsCommand.parse(args), line: line) { error in
                let failure = error as? SheetsCommand.Failure
                XCTAssertEqual(failure?.code, .invalid, line: line)
                XCTAssertTrue(failure?.message.contains(fragment) == true, "\(failure?.message ?? "")", line: line)
            }
        }
        refused(["frobnicate", "X"], "Unknown command")
        refused(["read", "X", "--commands", "[]"], "Unknown option '--commands'")
        refused(["read"], "read needs a spreadsheet path. Use --help for details.")
        refused(["read", "X", "Y"], "Unexpected argument 'Y'")
        refused(["read", "X", "--sheet", "A", "--sheet", "B"], "more than once")
        refused(["read", "X", "--sheet"], "needs a value")
        refused(["edit", "X", "--revision", "four"], "--revision must be a whole number.")
        refused(["read", "X", "--formulas=yes"], "--formulas takes no value.")
        refused(["export", "X"], "export needs --to xlsx, --to csv or --to pdf.")
        refused(["export", "X", "--to", "docx"], "export needs --to xlsx, --to csv or --to pdf.")
        refused(["export", "X", "--to", "pdf", "--sheet", "A"], "--sheet works only with --to csv.")
        refused(["export", "X", "--to", "xlsx", "--sheet", "A"], "--sheet works only with --to csv.")
        refused(["export", "X", "--to", "csv", "--out", "Out.xlsx"], "--out must end in .csv, or have no extension.")
        refused(["export", "X", "--to", "csv", "--replace"], "Unknown option '--replace'")
        refused(["edit", "X", "--commands", "[]", "--commands-file", "/x"], "Use --commands or --commands-file, not both.")

        XCTAssertTrue(SheetsCommand.isWrite(["edit", "X"]))
        XCTAssertTrue(SheetsCommand.isWrite(["--compact", "create", "X"]))
        XCTAssertTrue(SheetsCommand.isWrite(["export", "X", "--to", "csv"]))
        XCTAssertFalse(SheetsCommand.isWrite(["list"]))
        XCTAssertFalse(SheetsCommand.isWrite(["outline", "X"]))
        XCTAssertFalse(SheetsCommand.isWrite(["read", "X"]))
        XCTAssertFalse(SheetsCommand.isWrite(["open", "X"]))
        XCTAssertFalse(SheetsCommand.isWrite(["edit", "X", "--help"]), "help never asks")
    }

    func testPathsStayDirectlyInTheDocumentsFolder() {
        XCTAssertEqual(SheetsCommand.fileName("Budget"), "Budget.xlsx", "no extension means .xlsx")
        XCTAssertEqual(SheetsCommand.fileName("Budget.CSV"), "Budget.CSV")
        XCTAssertEqual(SheetsCommand.fileName("Macro.xlsm"), "Macro.xlsm")
        XCTAssertEqual(SheetsCommand.fileName("/var/senko/shared/Documents/Q 1.xlsx"), "Q 1.xlsx")
        XCTAssertEqual(SheetsCommand.fileName("senko://shared/Documents/Q%201.xlsx"), "Q 1.xlsx")
        XCTAssertEqual(SheetsCommand.fileName("/var/senko/shared/Documents/Report.docx"), "Report.docx",
                       "the extension check comes after (isn't a spreadsheet Senko opens)")
        XCTAssertNil(SheetsCommand.fileName("/var/senko/shared/Documents/sub/Budget.xlsx"))
        XCTAssertNil(SheetsCommand.fileName("../Budget.xlsx"))
        XCTAssertNil(SheetsCommand.fileName("/var/senko/workspace/Budget.xlsx".replacingOccurrences(of: "workspace", with: "shared/Documents/..")))
        XCTAssertNil(SheetsCommand.fileName(".xlsx"))
        XCTAssertEqual(SheetsCommand.outName("Out", format: "csv"), "Out.csv")
        XCTAssertEqual(SheetsCommand.outName("/var/senko/shared/Documents/Out.pdf", format: "pdf"), "Out.pdf")
        XCTAssertNil(SheetsCommand.outName("Out.xlsx", format: "csv"), "--out must match --to")
        XCTAssertNil(SheetsCommand.outName("a/b.csv", format: "csv"))
    }

    func testOutsideAndMissingFilesAreRefused() async throws {
        let outside = await SheetsCommand.run(["read", "/var/senko/workspace/x.xlsx"], env: env())
        XCTAssertEqual(outside.code, "invalid")
        XCTAssertEqual(outside.message, "'/var/senko/workspace/x.xlsx' is not a spreadsheet directly in /var/senko/shared/Documents.")
        let docx = await SheetsCommand.run(["read", "Report.docx"], env: env())
        XCTAssertEqual(docx.message, "'Report.docx' isn't a spreadsheet Senko opens (.xlsx, .xlsm, .xls, .csv or .tsv).")
        let missing = await SheetsCommand.run(["outline", "Nope"], env: env())
        XCTAssertEqual(missing.code, "not_found")
        XCTAssertEqual(missing.message, "No spreadsheet 'Nope.xlsx' in /var/senko/shared/Documents.")
        for args in [["--help"], ["-h"], ["edit", "X", "--help"], []] {
            let help = await SheetsCommand.run(args, env: env())
            XCTAssertEqual(help.action, "help")
            XCTAssertEqual(help.exit, 0)
            XCTAssertEqual(help.message, SheetsCommand.help)
        }
    }

    /// agent.md "--help": the text printed byte for byte, against the block extracted from agent.md
    /// at test time (never a pasted copy).
    func testTheHelpIsAgentMdsBlockByteForByte() throws {
        let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("shared/sheets/agent.md")
        let lines = try String(contentsOf: file, encoding: .utf8).components(separatedBy: "\n")
        let start = try XCTUnwrap(lines.firstIndex(of: "```text"), "the help block")
        let end = try XCTUnwrap(lines[(start + 1)...].firstIndex(of: "```"))
        let block = lines[(start + 1)..<end].map { $0 + "\n" }.joined()
        XCTAssertEqual(SheetsCommand.help, block)
        XCTAssertTrue(block.utf8.allSatisfy { $0 < 0x80 && $0 != 0x09 }, "ASCII, no tabs")
    }

    /// agent.md "Order of checks" and the mappings it names.
    func testTheCheckOrderAndTheEngineMappings() async throws {
        _ = try await blank()
        let manager = OffloadPermissionManager.shared
        let level = manager.permissionLevel(for: "senko-sheets")
        manager.setPermissionLevel(.notAllowed, for: "senko-sheets")
        defer { manager.setPermissionLevel(level, for: "senko-sheets") }
        // The arguments, then the path, come before the permission.
        let badArgs = await SheetsOffloadBridge.handle(["edit", "/etc/x.xlsx", "--revision", "x", "--commands", "[]"], sessionId: nil, env: env())
        XCTAssertEqual(((badArgs["json"] as? [String: Any])?["error"] as? [String: Any])?["message"] as? String, "--revision must be a whole number.")
        let badPath = await SheetsOffloadBridge.handle(["edit", "Nope", "--commands", set("A1", "x")], sessionId: nil, env: env())
        XCTAssertEqual(((badPath["json"] as? [String: Any])?["error"] as? [String: Any])?["code"] as? String, "not_found")
        let denied = await SheetsOffloadBridge.handle(["edit", "Book", "--commands", set("A1", "x")], sessionId: nil, env: env())
        let error = (denied["json"] as? [String: Any])?["error"] as? [String: Any]
        XCTAssertEqual(error?["code"] as? String, "permission")
        XCTAssertEqual(error?["message"] as? String, "Permission denied: the user didn't allow senko-sheets to change spreadsheets. "
                       + "Nothing was written. To change permissions: [Open Permissions](senko://settings/permissions)")
        // SS_HANDLE: the session closed under the call.
        let handle = SheetsCommand.Failure(SheetsEngine.BridgeError(status: UInt32(SS_HANDLE), code: "", message: "gone"))
        XCTAssertEqual(handle, SheetsCommand.Failure(code: .engine, message: "The spreadsheet closed while Senko was using it. Try again."))
        XCTAssertEqual(SheetsCommand.Failure(SheetsEngine.BridgeError(status: 5, code: "broken", message: "m")).code, .engine)
        // link: the name's UTF-8 bytes, unreserved ones as they are.
        XCTAssertEqual(SheetsCommand.link(for: URL(fileURLWithPath: "/d/Q3 Report é.xlsx")), "senko://shared/Documents/Q3%20Report%20%C3%A9.xlsx")
        // create's --sheet-name is spliced in before the batch, which stays as given.
        XCTAssertEqual(SheetsCommand.prepending(["id": "sheet.rename"], to: " [ {\"id\":\"x\"} ]"), "[{\"id\":\"sheet.rename\"}, {\"id\":\"x\"} ]")
        XCTAssertEqual(SheetsCommand.prepending(["id": "sheet.rename"], to: nil), "[{\"id\":\"sheet.rename\"}]")
    }

    // MARK: Headless

    func testOutlineAndReadHeadless() async throws {
        let url = try await blank()
        let outline = await SheetsCommand.run(["outline", "Book"], env: env())
        XCTAssertNil(outline.code, outline.message ?? "")
        XCTAssertEqual(outline.data?["path"] as? String, "/var/senko/shared/Documents/Book.xlsx")
        XCTAssertEqual(outline.data?["link"] as? String, "senko://shared/Documents/Book.xlsx")
        XCTAssertEqual(outline.data?["open"] as? Bool, false)
        XCTAssertNil(outline.data?["revision"], "a headless reply has no revision")
        XCTAssertEqual((outline.data?["dropped"] as? [Any])?.count, 0)
        XCTAssertEqual((outline.data?["sheets"] as? [[String: Any]])?.count, 1)
        let read = await SheetsCommand.run(["read", url.path.replacingOccurrences(of: root.path, with: "/var/senko/shared/Documents"),
                                            "--range", "A1:B2", "--formulas"], env: env())
        XCTAssertNil(read.code, read.message ?? "")
        XCTAssertEqual(read.data?["requested"] as? String, "A1:B2")
        XCTAssertEqual(read.data?["empty"] as? Bool, true, "a blank sheet reads as empty")
        XCTAssertEqual(read.data?["name"] as? String, "Sheet1", "the reply's own name: the sheet's")
        XCTAssertNil(read.data?["revision"])
    }

    func testAHeadlessEditSavesAtomicallyAndPrintsACard() async throws {
        let url = try await blank()
        let before = try await onDisk(url, "B2")
        XCTAssertEqual(before, "")
        let output = await SheetsCommand.run(["edit", "Book", "--commands", set("B2", "42")], env: env())
        XCTAssertNil(output.code, output.message ?? "")
        let shown = try await onDisk(url, "B2")
        XCTAssertEqual(shown, "42")
        XCTAssertNil(output.data?["revision"], "headless: no revision")
        XCTAssertEqual(output.data?["open"] as? Bool, false)
        XCTAssertEqual(output.data?["link"] as? String, "senko://shared/Documents/Book.xlsx")
        XCTAssertNotNil(output.data?["results"] as? [Any])
        XCTAssertEqual((output.data?["changes"] as? [[String: Any]])?.first?["ranges"] as? [String], ["B2"])
        XCTAssertTrue((output.data?["summary"] as? String)?.contains("B2") == true, "\(output.data?["summary"] ?? "")")
        let fence = try XCTUnwrap(output.data?["card"] as? String)
        XCTAssertTrue(fence.hasPrefix("```spreadsheet\n"))
        let card = try XCTUnwrap(SheetsCard.parse(String(fence.dropFirst("```spreadsheet\n".count).dropLast(4))))
        XCTAssertEqual(card.path, "/var/senko/shared/Documents/Book.xlsx")
        XCTAssertEqual(card.title, "Book")
        XCTAssertEqual(card.sheets, 1)
        XCTAssertEqual(card.range, "B2")
        XCTAssertEqual(card.preview, [["42"]], "the preview shows the changed cells")

        // The commands can come on stdin.
        let piped = await SheetsCommand.run(["edit", "Book", "--commands", "-"], env: env(stdin: set("C3", "7")))
        XCTAssertNil(piped.code, piped.message ?? "")
        let fromStdin = try await onDisk(url, "C3")
        XCTAssertEqual(fromStdin, "7")
        // Or from a guest file.
        let file = await SheetsCommand.run(["edit", "Book", "--commands-file", "/var/senko/workspace/batch.json"],
                                           env: env(files: ["/var/senko/workspace/batch.json": set("D4", "filed")]))
        XCTAssertNil(file.code, file.message ?? "")
        let fromFile = try await onDisk(url, "D4")
        XCTAssertEqual(fromFile, "filed")
        let unreadable = await SheetsCommand.run(["edit", "Book", "--commands-file", "/var/senko/workspace/none.json"], env: env())
        XCTAssertEqual(unreadable.message, "Couldn't read '/var/senko/workspace/none.json': give a UTF-8 file of at most 1 MiB.")
        let both = await SheetsCommand.run(["edit", "Book", "--commands", "[]", "--commands-file", "/x"], env: env())
        XCTAssertEqual(both.code, "invalid")
        let none = await SheetsCommand.run(["edit", "Book"], env: env())
        XCTAssertEqual(none.message, "edit needs --commands '<json>' or --commands-file <path>.")
        let notJSON = await SheetsCommand.run(["edit", "Book", "--commands", "{}"], env: env())
        XCTAssertEqual(notJSON.message, SheetsCommand.batchShape)
        let big = await SheetsCommand.run(["edit", "Book", "--commands", "[" + String(repeating: " ", count: 1 << 20) + "]"], env: env())
        XCTAssertEqual(big.code, "limit")
        XCTAssertEqual(big.message, "The batch is larger than 1 MiB.")
        // Headless, --revision is ignored.
        let ignored = await SheetsCommand.run(["edit", "Book", "--revision", "99", "--commands", set("E5", "x")], env: env())
        XCTAssertNil(ignored.code, ignored.message ?? "")
    }

    func testStaleAndBlockedEditsChangeNothing() async throws {
        let url = try await blank()
        let saved = try Data(contentsOf: url)
        let blocked = await SheetsCommand.run(["edit", "Book", "--commands", "[{\"id\":\"file.saveAs\",\"params\":{\"path\":\"/x\"}}]"], env: env())
        XCTAssertEqual(blocked.code, "blocked")
        let refused = await SheetsCommand.run(["edit", "Book", "--commands", "[{\"id\":\"no.such.command\",\"params\":{}}]"], env: env())
        XCTAssertNotNil(refused.code, "the engine refuses an unknown command")
        // The user's clipboard and history are refused (agent.md "Commands an edit may run").
        for command in ["{\"id\":\"edit.copy\",\"params\":{\"range\":\"A1\"}}", "{\"id\":\"edit.undo\",\"params\":{}}",
                        "{\"id\":\"edit.paste\",\"params\":{\"at\":\"A1\"}}"] {
            let output = await SheetsCommand.run(["edit", "Book", "--commands", "[" + command + "]"], env: env())
            XCTAssertEqual(output.code, "blocked", command)
        }
        XCTAssertEqual(try Data(contentsOf: url), saved, "nothing written")
    }

    func testAFailedHeadlessWriteLeavesTheFile() async throws {
        let url = try await blank()
        let saved = try Data(contentsOf: url)
        let output = await SheetsCommand.run(["edit", "Book", "--commands", set("A1", "x")], env: env(write: { _, _ in throw WriteFailed() }))
        XCTAssertEqual(output.code, "engine")
        XCTAssertEqual(output.message, "Couldn't write 'Book.xlsx'. Nothing was changed.")
        XCTAssertEqual(try Data(contentsOf: url), saved)
    }

    /// A fixture whose save removes something (U-3): copied into the folder.
    private func droppedListFixture() async throws -> URL? {
        for name in ["viewer/v03-unkept-parts.xlsx", "reader/r01-shared-parts.xlsx", "reader/r04-pivot-cache.xlsx",
                     "viewer/v01-date-filter.xlsx", "reader/r02-cf-hyperlinks.xlsx"] {
            let url = root.appendingPathComponent((name as NSString).lastPathComponent)
            try FileManager.default.copyItem(at: SheetsConformanceTests.root.appendingPathComponent(name), to: url)
            let engine = try await SheetsEngine(name: url.lastPathComponent, file: try Data(contentsOf: url))
            let dropped = SheetsCommand.needsCopy(engine, url)
            try await engine.close()
            if dropped { return url }
            try FileManager.default.removeItem(at: url)
        }
        return nil
    }

    func testU3RefusesHeadlessEditsUnlessForACopy() async throws {
        let fixture = try await droppedListFixture()
        let url = try XCTUnwrap(fixture, "a fixture with a dropped list")
        let saved = try Data(contentsOf: url)
        let file = url.lastPathComponent
        let outline = await SheetsCommand.run(["outline", file], env: env())
        XCTAssertFalse((outline.data?["dropped"] as? [Any] ?? []).isEmpty, "U-3's list")
        let refused = await SheetsCommand.run(["edit", file, "--commands", set("A1", "x")], env: env())
        XCTAssertEqual(refused.code, "permission")
        XCTAssertEqual(refused.message, SheetsCommand.u3HeadlessMessage)
        let copy = await SheetsCommand.run(["edit", file, "--copy", "--commands", set("A1", "copied")], env: env())
        XCTAssertNil(copy.code, copy.message ?? "")
        XCTAssertEqual(copy.data?["copy"] as? Bool, true)
        XCTAssertEqual(copy.data?["open"] as? Bool, false)
        let copyPath = try XCTUnwrap(copy.data?["path"] as? String)
        XCTAssertTrue(copyPath.contains(" copy."), copyPath)
        let copied = root.appendingPathComponent((copyPath as NSString).lastPathComponent)
        let shown = try await onDisk(copied, "A1")
        XCTAssertEqual(shown, "copied")
        XCTAssertEqual(try Data(contentsOf: url), saved, "the original is untouched")
    }

    // MARK: The open editor

    func testAnEditGoesThroughTheOpenEditorAsOneUndoStep() async throws {
        let url = try await blank()
        let model = try await SheetsDocumentModel.open(url, scheduler: HeldAutosave())
        defer { Task { await model.close() } }
        let before = model.revision
        let output = await SheetsCommand.run(["edit", "Book", "--revision", String(before),
                                              "--commands", "[{\"id\":\"cell.set\",\"params\":{\"cell\":\"A1\",\"input\":\"one\",\"sheet\":0}},"
                                                + "{\"id\":\"cell.set\",\"params\":{\"cell\":\"A2\",\"input\":\"two\",\"sheet\":0}}]"],
                                             env: env(open: model))
        XCTAssertNil(output.code, output.message ?? "")
        XCTAssertGreaterThan(model.revision, before)
        XCTAssertEqual(output.data?["revision"] as? UInt64, model.revision, "the editor's revision after the commit")
        XCTAssertEqual(output.data?["open"] as? Bool, true)
        let outline = await SheetsCommand.run(["outline", "Book"], env: env(open: model))
        XCTAssertEqual(outline.data?["open"] as? Bool, true)
        XCTAssertEqual((outline.data?["revision"] as? NSNumber)?.uint64Value, model.revision, "an open file's outline gives the editor's revision")
        XCTAssertNotNil(model.agentUpdate, "the editor shows its note")
        XCTAssertTrue(model.canUndo)
        let live = try await text(model.engine, "A2")
        XCTAssertEqual(live, "two", "the editor's session holds the edit")
        let disk = try await onDisk(url, "A1")
        XCTAssertEqual(disk, "one", "the prepared bytes were written before the commit")
        XCTAssertEqual(model.saveState, .saved, "the file holds every edit")
        XCTAssertNotNil(output.data?["card"] as? String)

        // Undo is the editor's own, one step for the whole batch.
        model.undoAgentEdit()
        await model.lane.idle()
        XCTAssertNil(model.agentUpdate)
        let undoneA1 = try await text(model.engine, "A1")
        let undoneA2 = try await text(model.engine, "A2")
        XCTAssertEqual([undoneA1, undoneA2], ["", ""])
        XCTAssertEqual(model.saveState, .dirty, "the undo autosaves")
    }

    func testTheOpenEditorRefusesU3StaleAndAFailedWrite() async throws {
        // Stale.
        let url = try await blank()
        let model = try await SheetsDocumentModel.open(url, scheduler: HeldAutosave())
        let stale = await SheetsCommand.run(["edit", "Book", "--revision", "999", "--commands", set("A1", "x")], env: env(open: model))
        XCTAssertEqual(stale.code, "stale")
        XCTAssertEqual(stale.message, "The spreadsheet changed (revision 999 is now \(model.revision)). Read it again and retry.")

        // A failed write: SS_CANCEL_EDIT, nothing changes, the editor carries on.
        let revision = model.revision
        let saved = try Data(contentsOf: url)
        let failed = await SheetsCommand.run(["edit", "Book", "--commands", set("A1", "x")],
                                             env: env(open: model, write: { _, _ in throw WriteFailed() }))
        XCTAssertEqual(failed.code, "engine")
        XCTAssertEqual(model.revision, revision)
        XCTAssertNil(model.agentUpdate)
        XCTAssertEqual(try Data(contentsOf: url), saved)
        let after = try await text(model.engine, "A1")
        XCTAssertEqual(after, "", "the edit was cancelled")
        await model.setCell(SheetCell(row: 0, col: 1), sheet: 0, input: "still works")
        let typed = try await text(model.engine, "B1")
        XCTAssertEqual(typed, "still works")
        await model.close()

        // U-3: refused until the user chooses Keep Editing; --copy edits a copy instead.
        let found = try await droppedListFixture()
        let dropped = try XCTUnwrap(found)
        let warned = try await SheetsDocumentModel.open(dropped, scheduler: HeldAutosave())
        XCTAssertTrue(warned.agentNeedsCopy)
        let refused = await SheetsCommand.run(["edit", dropped.lastPathComponent, "--commands", set("A1", "x")], env: env(open: warned))
        XCTAssertEqual(refused.code, "permission")
        XCTAssertEqual(refused.message, SheetsCommand.u3Message)
        XCTAssertNil(warned.changePrompt, "the agent never prompts the user")
        let revisionBefore = warned.revision
        let copy = await SheetsCommand.run(["edit", dropped.lastPathComponent, "--copy", "--commands", set("A1", "x")], env: env(open: warned))
        XCTAssertNil(copy.code, copy.message ?? "")
        XCTAssertEqual(warned.revision, revisionBefore, "the editor is never touched by a copy")
        XCTAssertNil(warned.agentUpdate)
        warned.requestChange {}
        warned.keepEditing()
        XCTAssertFalse(warned.agentNeedsCopy)
        let kept = await SheetsCommand.run(["edit", dropped.lastPathComponent, "--commands", set("A1", "kept")], env: env(open: warned))
        XCTAssertNil(kept.code, kept.message ?? "")
        await warned.close()
    }

    func testADraftIsCommittedBeforeTheAgentsEdit() async throws {
        let url = try await blank()
        let model = try await SheetsDocumentModel.open(url, scheduler: HeldAutosave())
        model.beginEditing(typing: "typed")
        XCTAssertTrue(model.editing)
        let output = await SheetsCommand.run(["edit", "Book", "--commands", set("B1", "agent")], env: env(open: model))
        XCTAssertNil(output.code, output.message ?? "")
        XCTAssertFalse(model.editing)
        let typed = try await text(model.engine, "A1")
        let agent = try await text(model.engine, "B1")
        XCTAssertEqual([typed, agent], ["typed", "agent"], "the user's typing is never lost")
        await model.close()
    }

    func testAClaimedButUnreadyScreenRefuses() async throws {
        _ = try await blank()
        var env = env()
        env.isClaimed = { _ in true }
        let output = await SheetsCommand.run(["edit", "Book", "--commands", set("A1", "x")], env: env)
        XCTAssertEqual(output.code, "engine")
        XCTAssertEqual(output.message, SheetsCommand.closedMessage)
    }

    /// R4f, agent.md "Order of checks": on an open file, U-3, then `--revision`, then `check_edit`,
    /// then the engine. A stale revision wins over a refused batch, check_edit isn't sent, and neither
    /// refusal commits the user's draft.
    func testTheRevisionIsCheckedBeforeCheckEditAndNeitherCommitsTheDraft() async throws {
        let url = try await blank()
        let model = try await SheetsDocumentModel.open(url, scheduler: HeldAutosave())
        let ops = AgentOps()
        var env = env(open: model)
        env.agent = { engine, request in
            ops.add(request)
            return try await SheetsAgentEngine.live(engine, request)
        }
        // The same blocked batch as Android's SheetsAgentModelTest (R4f review M3).
        let copy = "[{\"id\":\"file.save\",\"params\":{}}]"
        model.beginEditing(typing: "typed")
        let revision = model.revision

        let stale = await SheetsCommand.run(["edit", "Book", "--revision", String(revision + 5), "--commands", copy], env: env)
        XCTAssertEqual(stale.code, "stale", "--revision comes before check_edit")
        XCTAssertEqual(stale.message, SheetsCommand.staleMessage(revision + 5, revision))
        XCTAssertFalse(ops.list.contains("check_edit"), "check_edit isn't sent after a stale revision")
        XCTAssertTrue(model.editing, "the draft isn't committed")

        let blocked = await SheetsCommand.run(["edit", "Book", "--revision", String(revision), "--commands", copy], env: env)
        XCTAssertEqual(blocked.code, "blocked", "a current revision goes on to check_edit")
        XCTAssertEqual(ops.list.filter { $0 == "check_edit" }.count, 1)
        XCTAssertTrue(model.editing, "a refused batch doesn't commit the draft either")
        XCTAssertEqual(model.revision, revision)
        XCTAssertNil(model.agentUpdate)

        // An allowed batch commits the draft, then --revision is checked again: it moved, so stale.
        let moved = await SheetsCommand.run(["edit", "Book", "--revision", String(revision), "--commands", set("B1", "agent")], env: env)
        XCTAssertEqual(moved.code, "stale")
        XCTAssertFalse(model.editing)
        let typed = try await text(model.engine, "A1")
        XCTAssertEqual(typed, "typed", "the user's typing is never lost")
        await model.close()
    }

    /// R4f review M2: on an open U-3 file, U-3 is checked before `--revision`: a stale revision there is
    /// refused as `permission`, not `stale`, and nothing reaches check_edit.
    func testU3IsCheckedBeforeAStaleRevision() async throws {
        let found = try await droppedListFixture()
        let url = try XCTUnwrap(found)
        let model = try await SheetsDocumentModel.open(url, scheduler: HeldAutosave())
        XCTAssertTrue(model.agentNeedsCopy)
        let ops = AgentOps()
        var env = env(open: model)
        env.agent = { engine, request in
            ops.add(request)
            return try await SheetsAgentEngine.live(engine, request)
        }
        let output = await SheetsCommand.run(["edit", url.lastPathComponent, "--revision", String(model.revision + 7),
                                              "--commands", "[{\"id\":\"file.save\",\"params\":{}}]"], env: env)
        XCTAssertEqual(output.code, "permission", "U-3 wins over a stale revision")
        XCTAssertEqual(output.message, SheetsCommand.u3Message)
        XCTAssertFalse(ops.list.contains("check_edit"))
        await model.close()
    }

    /// R4f review M4: a headless edit's claim is let go after a refusal, a failed write and a
    /// cancellation, and a screen then opens at once.
    func testTheHeadlessClaimIsReleasedAfterAFailureAndACancellation() async throws {
        // A U-3 refusal.
        let found = try await droppedListFixture()
        let dropped = try XCTUnwrap(found)
        let refused = await SheetsCommand.run(["edit", dropped.lastPathComponent, "--commands", set("A1", "x")], env: env())
        XCTAssertEqual(refused.code, "permission")
        XCTAssertFalse(OfficeOpenDocuments.isClaimedForAgent(dropped))

        // A failed write.
        let url = try await blank()
        let failed = await SheetsCommand.run(["edit", "Book", "--commands", set("A1", "x")], env: env(write: { _, _ in throw WriteFailed() }))
        XCTAssertEqual(failed.code, "engine")
        XCTAssertFalse(OfficeOpenDocuments.isClaimedForAgent(url))
        let model = try await SheetsScreen.openWorkbook(url, changesAllowed: false, scheduler: HeldAutosave(), wait: .seconds(2))
        await model.close()

        // A cancellation: a second edit queued behind a held first one is cancelled, and lets go at once.
        let gate = AgentGate()
        var held = env()
        held.agent = { engine, request in
            if String(decoding: request, as: UTF8.self).contains("\"check_edit\"") { await gate.pass() }
            return try await SheetsAgentEngine.live(engine, request)
        }
        let first = Task { await SheetsCommand.run(["edit", "Book", "--commands", set("A1", "first")], env: held) }
        await gate.reached()
        let second = Task { await SheetsCommand.run(["edit", "Book", "--commands", set("A2", "second")], env: env()) }
        try await waitUntil { OfficeOpenDocuments.agentClaimCount(url) == 2 }
        second.cancel()
        let cancelled = await second.value
        XCTAssertNotNil(cancelled.code, "the cancelled edit doesn't run")
        XCTAssertEqual(OfficeOpenDocuments.agentClaimCount(url), 1, "its claim went with it, before the first edit ended")
        await gate.release()
        let done = await first.value
        XCTAssertNil(done.code, done.message ?? "")
        XCTAssertFalse(OfficeOpenDocuments.isClaimedForAgent(url))
        let a1 = try await onDisk(url, "A1")
        let a2 = try await onDisk(url, "A2")
        XCTAssertEqual([a1, a2], ["first", ""])
    }

    /// R4f review M5: a screen waiting for a headless edit stops at once when cancelled (Cancel on the
    /// spinner), and gives up with a message after its timeout instead of waiting forever.
    func testTheScreensWaitIsCancellableAndBounded() async throws {
        let url = try await blank()
        let gate = AgentGate()
        var held = env()
        held.agent = { engine, request in
            if String(decoding: request, as: UTF8.self).contains("\"check_edit\"") { await gate.pass() }
            return try await SheetsAgentEngine.live(engine, request)
        }
        let edit = Task { await SheetsCommand.run(["edit", "Book", "--commands", set("A1", "agent")], env: held) }
        await gate.reached()

        let start = ContinuousClock.now
        let opening = Task { try await SheetsScreen.openWorkbook(url, changesAllowed: false, scheduler: HeldAutosave()) }
        try await Task.sleep(for: .milliseconds(200))
        opening.cancel()
        do {
            _ = try await opening.value
            XCTFail("a cancelled wait opens nothing")
        } catch {
            XCTAssertTrue(error is CancellationError, "\(error)")
        }
        XCTAssertLessThan(ContinuousClock.now - start, .seconds(5), "Cancel returns at once, not when the edit ends")

        do {
            _ = try await SheetsScreen.openWorkbook(url, changesAllowed: false, scheduler: HeldAutosave(), wait: .milliseconds(300))
            XCTFail("the wait gives up")
        } catch {
            XCTAssertTrue(error is OfficeOpenDocuments.AgentWriteTimedOut, "\(error)")
            try requireEnglishStrings()
            XCTAssertEqual(SheetsScreen.message(for: error),
                           "Senko is still changing this spreadsheet. Close it and try again in a moment.")
        }
        XCTAssertTrue(OfficeOpenDocuments.isClaimedForAgent(url), "the edit itself goes on")
        await gate.release()
        let output = await edit.value
        XCTAssertNil(output.code, output.message ?? "")
    }

    /// R4f review M6 (ruling): right after a screen closes, while its last save runs, a headless edit
    /// waits for that save and then runs, as Android's claim joins it; it isn't refused as closed.
    func testAHeadlessEditWaitsForAClosingScreensLastSave() async throws {
        let url = try await blank()
        let claim = try XCTUnwrap(OfficeOpenDocuments.claimSheet(url))
        let model = try await SheetsDocumentModel.open(url, scheduler: HeldAutosave())
        OfficeOpenDocuments.registerSheetModel(model, claim: claim)
        await model.setCell(SheetCell(row: 1, col: 1), sheet: 0, input: "mine")
        // Hold the lane, so the close's save waits behind it.
        let gate = AgentGate()
        model.lane.submit { await gate.pass() }
        await gate.reached()
        let closing = Task {
            await model.close()
            OfficeOpenDocuments.releaseSheet(claim)
        }
        try await waitUntil { model.closing }
        var env = env()
        env.openWorkbook = { OfficeOpenDocuments.sheetModel(for: $0) }
        env.isClaimed = { OfficeOpenDocuments.isSheetOpen($0) }
        env.isClosing = { OfficeOpenDocuments.isSheetClosing($0) }
        XCTAssertTrue(OfficeOpenDocuments.isSheetClosing(url))
        let edit = Task { await SheetsCommand.run(["edit", "Book", "--commands", set("A1", "agent")], env: env) }
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertFalse(OfficeOpenDocuments.isClaimedForAgent(url), "it waits for the save, before claiming")
        await gate.release()
        await closing.value
        let output = await edit.value
        XCTAssertNil(output.code, output.message ?? "")
        XCTAssertEqual(output.data?["open"] as? Bool, false, "headless, once the screen let go")
        let agent = try await onDisk(url, "A1")
        let mine = try await onDisk(url, "B2")
        XCTAssertEqual([agent, mine], ["agent", "mine"], "the last save and the agent's edit are both kept")
    }

    /// Fix round 1, M5 (ruling): the wait for a closing screen is bounded: past `closeWait` the edit is
    /// refused as `closed`; `create --replace` waits the same way, then replaces the saved file.
    func testTheWaitForAClosingScreenIsBoundedAndCreateReplaceWaitsToo() async throws {
        let url = try await blank()
        let claim = try XCTUnwrap(OfficeOpenDocuments.claimSheet(url))
        let model = try await SheetsDocumentModel.open(url, scheduler: HeldAutosave())
        OfficeOpenDocuments.registerSheetModel(model, claim: claim)
        let gate = AgentGate()
        model.lane.submit { await gate.pass() }
        await gate.reached()
        let closing = Task {
            await model.close()
            OfficeOpenDocuments.releaseSheet(claim)
        }
        try await waitUntil { model.closing }
        var env = env()
        env.openWorkbook = { OfficeOpenDocuments.sheetModel(for: $0) }
        env.isClaimed = { OfficeOpenDocuments.isSheetOpen($0) }
        env.isClosing = { OfficeOpenDocuments.isSheetClosing($0) }
        env.closeWait = .milliseconds(300)
        let refused = await SheetsCommand.run(["edit", "Book", "--commands", set("A1", "late")], env: env)
        XCTAssertEqual(refused.code, "engine")
        XCTAssertEqual(refused.message, SheetsCommand.closedMessage, "past the limit: closed")
        let refusedCreate = await SheetsCommand.run(["create", "Book", "--replace"], env: env)
        XCTAssertEqual(refusedCreate.message, SheetsCommand.closedMessage, "create --replace waits the same way")

        env.closeWait = .seconds(30)
        let replace = Task { await SheetsCommand.run(["create", "Book", "--replace", "--commands", set("C3", "new")], env: env) }
        try await Task.sleep(for: .milliseconds(300))
        await gate.release()
        await closing.value
        let replaced = await replace.value
        XCTAssertNil(replaced.code, replaced.message ?? "")
        let c3 = try await onDisk(url, "C3")
        XCTAssertEqual(c3, "new", "replaced once the screen let go")
    }

    /// R4f, agent.md "The file's claim": a Sheets screen that opens a file while a headless edit of
    /// it runs waits for the edit, then shows (and later saves) the edited workbook.
    func testAScreenOpeningDuringAHeadlessEditWaitsForIt() async throws {
        let url = try await blank()
        let gate = AgentGate()
        var env = env()
        env.isClaimed = { OfficeOpenDocuments.isSheetOpen($0) }
        env.agent = { engine, request in
            // The edit stops inside check_edit, its claim held and the file not yet written.
            if String(decoding: request, as: UTF8.self).contains("\"check_edit\"") { await gate.pass() }
            return try await SheetsAgentEngine.live(engine, request)
        }
        let edit = Task { await SheetsCommand.run(["edit", "Book", "--commands", set("A1", "agent")], env: env) }
        await gate.reached()
        XCTAssertTrue(OfficeOpenDocuments.isClaimedForAgent(url))

        // The screen claims the file and opens it, as SheetsScreen does.
        let claim = try XCTUnwrap(OfficeOpenDocuments.claimSheet(url))
        defer { OfficeOpenDocuments.releaseSheet(claim) }
        let opened = Flag()
        let opening = Task {
            let model = try await SheetsScreen.openWorkbook(url, changesAllowed: false, scheduler: HeldAutosave())
            opened.on = true
            return model
        }
        try await Task.sleep(for: .milliseconds(400))
        XCTAssertFalse(opened.on, "the open waits for the headless edit")
        let second = await SheetsCommand.run(["edit", "Book", "--commands", set("A2", "x")], env: env)
        XCTAssertEqual(second.code, "engine", "a screen holds the file now: no second headless edit")

        await gate.release()
        let output = await edit.value
        XCTAssertNil(output.code, output.message ?? "")
        let model = try await opening.value
        XCTAssertFalse(OfficeOpenDocuments.isClaimedForAgent(url))
        let shown = try await text(model.engine, "A1")
        XCTAssertEqual(shown, "agent", "the screen opened the edited bytes")
        await model.setCell(SheetCell(row: 1, col: 1), sheet: 0, input: "mine")
        _ = await model.close()
        let agent = try await onDisk(url, "A1")
        let mine = try await onDisk(url, "B2")
        XCTAssertEqual([agent, mine], ["agent", "mine"], "the editor's save keeps the agent's edit")
    }

    // MARK: create, export

    func testCreateRefusesAnExistingNameUnlessReplace() async throws {
        let created = await SheetsCommand.run(["create", "Trip", "--sheet-name", "Costs", "--commands", set("A1", "Item")], env: env())
        XCTAssertNil(created.code, created.message ?? "")
        let url = root.appendingPathComponent("Trip.xlsx")
        let item = try await onDisk(url, "A1")
        XCTAssertEqual(item, "Item")
        let engine = try await SheetsEngine(name: "Trip.xlsx", file: try Data(contentsOf: url))
        let names = try await engine.sheets().sheets.map(\.name)
        try await engine.close()
        XCTAssertEqual(names, ["Costs"])
        XCTAssertTrue((created.data?["card"] as? String)?.contains("\"sheet\":\"Costs\"") == true)

        XCTAssertNil(created.data?["revision"])
        XCTAssertNil(created.data?["open"])
        let again = await SheetsCommand.run(["create", "Trip"], env: env())
        XCTAssertEqual(again.message, "'Trip.xlsx' already exists. Pass --replace to overwrite it, or pick another name.")
        let replaced = await SheetsCommand.run(["create", "Trip", "--replace"], env: env())
        XCTAssertNil(replaced.code, replaced.message ?? "")
        let empty = try await onDisk(url, "A1")
        XCTAssertEqual(empty, "")
        let csv = await SheetsCommand.run(["create", "Trip.csv"], env: env())
        XCTAssertEqual(csv.message, "create makes .xlsx files; 'Trip.csv' has another extension.")
        let model = try await SheetsDocumentModel.open(url, scheduler: HeldAutosave())
        let busy = await SheetsCommand.run(["create", "Trip", "--replace"], env: env(open: model))
        XCTAssertEqual(busy.code, "permission")
        XCTAssertEqual(busy.message, "'Trip.xlsx' is open in Sheets. Ask the user to close it first.")
        await model.close()
        let text = await SheetsCommand.run(["create", "Notes.txt"], env: env())
        XCTAssertEqual(text.code, "invalid", "any other extension is invalid")
        let badName = await SheetsCommand.run(["create", "Bad", "--sheet-name", "a/b"], env: env())
        XCTAssertEqual(badName.code, "invalid")
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.appendingPathComponent("Bad.xlsx").path))
    }

    func testExportWritesACopyInTheDocumentsFolder() async throws {
        _ = try await blank()
        _ = await SheetsCommand.run(["edit", "Book", "--commands", set("A1", "hello")], env: env())
        let csv = await SheetsCommand.run(["export", "Book", "--to", "csv"], env: env())
        XCTAssertNil(csv.code, csv.message ?? "")
        XCTAssertEqual(csv.data?["out"] as? String, "/var/senko/shared/Documents/Book.csv")
        let text = try String(contentsOf: root.appendingPathComponent("Book.csv"), encoding: .utf8)
        XCTAssertTrue(text.hasPrefix("hello"), text)
        let xlsx = await SheetsCommand.run(["export", "Book", "--to", "xlsx"], env: env())
        XCTAssertEqual(xlsx.data?["out"] as? String, "/var/senko/shared/Documents/Book 2.xlsx", "never over the file itself")
        let named = await SheetsCommand.run(["export", "Book", "--to", "csv", "--out", "Book.csv"], env: env())
        XCTAssertEqual(named.data?["out"] as? String, "/var/senko/shared/Documents/Book 2.csv", "export never overwrites")
        let renamed = await SheetsCommand.run(["export", "Book", "--to", "csv", "--out", "Sales"], env: env())
        XCTAssertEqual(renamed.data?["out"] as? String, "/var/senko/shared/Documents/Sales.csv")
        XCTAssertNotNil(renamed.data?["warnings"] as? [[String: String]])
        // GridCraft at this pin makes the PDF (`file.exportPdf`, every sheet).
        let pdf = await SheetsCommand.run(["export", "Book", "--to", "pdf"], env: env())
        XCTAssertNil(pdf.code, pdf.message ?? "")
        XCTAssertEqual(pdf.data?["out"] as? String, "/var/senko/shared/Documents/Book.pdf")
        XCTAssertNil(pdf.data?["card"], "a PDF has no spreadsheet card")
        let bytes = try Data(contentsOf: root.appendingPathComponent("Book.pdf"))
        XCTAssertTrue(bytes.starts(with: Data("%PDF".utf8)), "a PDF file")
    }

    // MARK: The card

    /// R4f, agent.md "export": `warnings` is the save's `dropped` and `changed` warnings, never `kept`,
    /// once per code in the save's order, as `{code, summary}` (the message for a blank summary).
    func testExportWarningsAreTheSavesDroppedAndChangedOncePerCode() async throws {
        let rule = SheetsCommand.exportWarnings([
            SheetWarning(code: "slicers", message: "slicers are not supported", effect: .dropped, summary: "Slicers"),
            SheetWarning(code: "macros_kept", message: "macros were kept", effect: .kept, summary: "Macros"),
            SheetWarning(code: "sheet_damaged", message: "sheet \"A\" is damaged", effect: .dropped, part: "A", summary: "Damaged rows"),
            SheetWarning(code: "sheet_damaged", message: "sheet \"B\" is damaged", effect: .dropped, part: "B", summary: "Damaged rows"),
            SheetWarning(code: "data_tables", message: "what-if data tables are not supported", effect: .changed, summary: " "),
            SheetWarning(code: "slicers", message: "slicers are not supported", effect: .dropped, summary: "Slicers"),
        ])
        XCTAssertEqual(rule, [["code": "slicers", "summary": "Slicers"], ["code": "sheet_damaged", "summary": "Damaged rows"],
                              ["code": "data_tables", "summary": "what-if data tables are not supported"]])
        XCTAssertEqual(SheetsCommand.exportWarnings([]), [])

        // On the engine: a CSV of a two-sheet workbook whose exported sheet holds a formula.
        let made = await SheetsCommand.run(["create", "Two", "--sheet-name", "Data", "--commands",
                                            "[{\"id\":\"cell.set\",\"params\":{\"cell\":\"A1\",\"input\":\"=1+2\",\"sheet\":0}},"
                                              + "{\"id\":\"home.insertSheet\",\"params\":{}}]"], env: env())
        XCTAssertNil(made.code, made.message ?? "")
        let csv = await SheetsCommand.run(["export", "Two", "--to", "csv", "--sheet", "Data"], env: env())
        XCTAssertNil(csv.code, csv.message ?? "")
        XCTAssertEqual(csv.data?["warnings"] as? [[String: String]], [
            ["code": "csv_other_sheets", "summary": "Other sheets"],
            ["code": "csv_formulas_as_values", "summary": "Formulas (saved as their values)"],
        ])
        let xlsx = await SheetsCommand.run(["export", "Two", "--to", "xlsx"], env: env())
        XCTAssertEqual(xlsx.data?["warnings"] as? [[String: String]], [], "always there, [] when there is none")
    }

    func testTheCardRoundTripsAndRefusesBadPaths() throws {
        try requireEnglishStrings()
        let card = SheetsCard.Card(path: "/var/senko/shared/Documents/Q \"1\".xlsx", title: "Q \"1\"", sheets: 3, sheet: "Jan",
                                   range: "A1:D5", preview: [["Month", "Sales"], ["Jan", "1,200"]])
        let fence = SheetsCard.fence(card)
        let body = String(fence.dropFirst("```spreadsheet\n".count).dropLast(4))
        XCTAssertEqual(SheetsCard.parse(body), card)
        XCTAssertEqual(card.link, "senko://shared/Documents/Q%20%221%22.xlsx")
        XCTAssertNil(SheetsCard.parse(#"{"v":1,"path":"/var/senko/shared/Documents/a.docx","title":"a"}"#))
        XCTAssertNil(SheetsCard.parse(#"{"v":1,"path":"/var/senko/workspace/a.xlsx","title":"a"}"#))
        XCTAssertNil(SheetsCard.parse(#"{"v":2,"path":"/var/senko/shared/Documents/a.xlsx"}"#))
        let long = SheetsCard.parse(#"{"path":"/var/senko/shared/Documents/a.csv","preview":[["1","2","3","4","5"],["a"],["b"],["c"],["d"],["e"],["f"]]}"#)
        XCTAssertEqual(long?.title, "a")
        XCTAssertEqual(long?.preview.count, 5, "at most 5 rows")
        XCTAssertEqual(long?.preview.first?.count, 4, "at most 4 columns")
        XCTAssertEqual(SpreadsheetCardModel.detail(card), "3 sheets · Jan!A1:D5", "as Android: Sheet!Range")
        // Android's parser rules (src/shared/blocks/spreadsheet/README.md).
        let rules = SheetsCard.parse(#"{"path":"/var/senko/shared/Documents/a.xlsx","sheets":0,"sheet":"\#(String(repeating: "x", count: 32))","preview":[["a\nb","\#(String(repeating: "y", count: 41))"],"not a row",["c"]]}"#)
        XCTAssertNil(rules?.sheets, "0 sheets is no count")
        XCTAssertNil(rules?.sheet, "a sheet name over 31 is absent")
        XCTAssertEqual(rules?.preview.count, 2, "a row that isn't an array is skipped")
        XCTAssertEqual(rules?.preview.first?.first, "a b", "a line break reads as a space")
        XCTAssertEqual(rules?.preview.first?.last, String(repeating: "y", count: 39) + "…")
        XCTAssertNotNil(RichBlockRegistry.attachment(language: "spreadsheet", body: body, context: RichBlockContext(messageId: nil)))
    }

    // MARK: Ask Senko

    func testAskSenkoIsScopedToItsFile() async throws {
        let url = try await blank()
        _ = try await blank("Other")
        var env = env()
        env.scope = url
        let other = await SheetsCommand.run(["read", "Other"], env: env)
        XCTAssertEqual(other.code, "permission")
        let export = await SheetsCommand.run(["export", "Book", "--to", "csv"], env: env)
        XCTAssertEqual(export.code, "permission")
        let own = await SheetsCommand.run(["outline", "Book"], env: env)
        XCTAssertNil(own.code, own.message ?? "")
        XCTAssertEqual(SheetsAsk.arguments(["action": "read", "range": "A1:B2", "formulas": true], file: "Book.xlsx"),
                       ["read", "Book.xlsx", "--range", "A1:B2", "--formulas"])
        XCTAssertEqual(SheetsAsk.arguments(["action": "edit", "commands": "[]"], file: "Book.xlsx"),
                       ["edit", "Book.xlsx", "--commands", "[]"])
        XCTAssertNil(SheetsAsk.arguments(["action": "export"], file: "Book.xlsx"))
    }

    /// src/shared/sheets/agent-prompts.json: Ask Senko's prompt, tool and first message, and the chat
    /// prompt's senko-sheets line, word for word (Android's AgentPromptsTest checks the same file).
    func testThePromptTextsAreTheSharedFixtures() throws {
        let shared = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("shared")
        let data = try Data(contentsOf: shared.appendingPathComponent("sheets/agent-prompts.json"))
        let fixture = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual(fixture["askSystemPrompt"] as? String, SheetsAsk.systemPrompt)
        // Ask can't run `--help`, so its prompt carries the command list: the same lines, so the two can't drift.
        let afterIntro = try XCTUnwrap(SheetsCommand.help.components(separatedBy: "0-based index.\n").last)
        let listed = try XCTUnwrap(afterIntro.components(separatedBy: "Type numbers and dates").first)
        XCTAssertTrue(listed.hasPrefix("  cell.set "))
        XCTAssertTrue(SheetsAsk.systemPrompt.contains(listed))
        let tool = try XCTUnwrap(fixture["askTool"] as? [String: Any])
        XCTAssertEqual(tool["name"] as? String, SheetsAsk.tool.name)
        XCTAssertEqual(tool["description"] as? String, SheetsAsk.tool.description)
        let parameters = try XCTUnwrap(tool["parameters"] as? [[String: Any]])
        XCTAssertEqual(parameters.compactMap { $0["name"] as? String }, SheetsAsk.tool.propertyOrdering, "the parameters, in order")
        XCTAssertEqual(Set(parameters.compactMap { $0["name"] as? String }), Set(SheetsAsk.tool.parameters.keys))
        for parameter in parameters {
            let name = try XCTUnwrap(parameter["name"] as? String)
            let mine = try XCTUnwrap(SheetsAsk.tool.parameters[name])
            XCTAssertEqual(parameter["type"] as? String, mine.type.rawValue, name)
            XCTAssertEqual(parameter["description"] as? String, mine.description, name)
            XCTAssertEqual(parameter["enum"] as? [String], mine.enumValues, name)
        }
        XCTAssertEqual(tool["required"] as? [String], SheetsAsk.tool.required)
        let message = try XCTUnwrap(fixture["askFirstMessage"] as? [String: Any])
        XCTAssertEqual(message["file"] as? String, SheetsAsk.fileLine)
        XCTAssertEqual(message["sheet"] as? String, SheetsAsk.sheetLine)
        XCTAssertEqual(message["selection"] as? String, SheetsAsk.selectionLine)
        XCTAssertEqual(message["activeCell"] as? String, SheetsAsk.activeCellLine)
        XCTAssertEqual(message["selectionRead"] as? String, SheetsAsk.selectionRead)
        XCTAssertEqual(message["usedRangeRead"] as? String, SheetsAsk.usedRangeRead)
        XCTAssertEqual(message["empty"] as? String, SheetsAsk.emptyRead)
        XCTAssertEqual(message["readFailed"] as? String, SheetsAsk.readFailed)
        XCTAssertEqual(message["request"] as? String, SheetsAsk.requestLine)
        let line = try XCTUnwrap((fixture["chatPromptLine"] as? [String: Any])?["text"] as? String)
        let source = try String(contentsOf: shared.deletingLastPathComponent().appendingPathComponent("ios/Agent/Chat/AgentPrompt.swift"),
                                encoding: .utf8)
        XCTAssertTrue(source.contains("\"" + line + " \""), "the chat prompt's senko-sheets line is the fixture's")
    }

    /// Ruling I3: an agent edit never touches the user's copy or cut (the engine sets its clipboard
    /// aside); the marching ants stay, and the user's paste then moves the cut cells.
    func testAnAgentEditLeavesTheUsersCutAlone() async throws {
        let url = try await blank()
        let model = try await SheetsDocumentModel.open(url, scheduler: HeldAutosave())
        await model.setCell(SheetCell(row: 0, col: 0), sheet: 0, input: "moved")
        model.select(SheetCell(row: 0, col: 0))
        model.copy(cut: true)
        await model.lane.idle()
        XCTAssertNotNil(model.copied)
        let output = await SheetsCommand.run(["edit", "Book", "--commands", set("B5", "agent")], env: env(open: model))
        XCTAssertNil(output.code, output.message ?? "")
        XCTAssertNotNil(model.copied, "the marching ants stay")
        model.paste((text: nil, html: nil), at: SheetCell(row: 2, col: 2), sheet: 0)
        await model.lane.idle()
        let a1 = try await text(model.engine, "A1")
        let c3 = try await text(model.engine, "C3")
        let b5 = try await text(model.engine, "B5")
        XCTAssertEqual([a1, c3, b5], ["", "moved", "agent"], "the user's cut is still GridCraft's to paste")
        await model.close()
    }

    /// Final review M16: --replace of a file whose save would remove content is refused like edit.
    func testCreateReplaceOfAU3FileIsRefused() async throws {
        let found = try await droppedListFixture()
        let url = try XCTUnwrap(found)
        let saved = try Data(contentsOf: url)
        let output = await SheetsCommand.run(["create", url.lastPathComponent, "--replace"], env: env())
        XCTAssertEqual(output.code, "permission")
        XCTAssertEqual(output.message, SheetsCommand.u3HeadlessMessage)
        XCTAssertEqual(try Data(contentsOf: url), saved)
    }

    /// Final review M15: reads open the file with O_NOFOLLOW, so a link swapped in after the path
    /// check can't redirect them.
    func testReadsNeverFollowALinkSwappedIn() throws {
        let file = root.appendingPathComponent("real.xlsx")
        try Data("bytes".utf8).write(to: file)
        XCTAssertEqual(SheetsCommand.readNoFollow(file), Data("bytes".utf8))
        let outside = root.deletingLastPathComponent().appendingPathComponent("secret.txt")
        try Data("secret".utf8).write(to: outside)
        let link = root.appendingPathComponent("link.xlsx")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: outside)
        XCTAssertNil(SheetsCommand.readNoFollow(link))
    }

    func testTheParserMatchesAndroid() throws {
        XCTAssertThrowsError(try SheetsCommand.parse(["read", "X", "-x"])) {
            XCTAssertEqual(($0 as? SheetsCommand.Failure)?.message, "Unexpected argument '-x'. Use --help for details.", "-x is an argument")
        }
        XCTAssertThrowsError(try SheetsCommand.parse(["edit", "X", "--copy=yes"])) {
            XCTAssertEqual(($0 as? SheetsCommand.Failure)?.message, "--copy takes no value.")
        }
        XCTAssertEqual(try SheetsCommand.parse(["read", "X", "--range", " A1:B2 "]).options["--range"], "A1:B2", "trimmed")
    }

    /// Ruling 1: an open `.xlsm` or `.csv` is written in its own format while the edit is pending
    /// (`SS_SAVE_AS` then `SS_COMMIT_EDIT`), never as the prepared `.xlsx`.
    func testAnOpenXlsmAndCsvAreWrittenInTheirOwnFormat() async throws {
        for (fixture, a1) in [("files/f05-macro.xlsm", "H9"), ("files/f08-data.csv", "H9")] {
            let url = root.appendingPathComponent((fixture as NSString).lastPathComponent)
            try FileManager.default.copyItem(at: SheetsConformanceTests.root.appendingPathComponent(fixture), to: url)
            let model = try await SheetsDocumentModel.open(url, scheduler: HeldAutosave())
            if model.agentNeedsCopy {
                model.requestChange {}
                model.keepEditing()
            }
            let output = await SheetsCommand.run(["edit", url.lastPathComponent, "--commands", set(a1, "agent")], env: env(open: model))
            XCTAssertNil(output.code, "\(fixture): \(output.message ?? "")")
            XCTAssertNotNil(output.data?["results"] as? [Any], "\(fixture): SS_COMMIT_EDIT's results")
            let bytes = try Data(contentsOf: url)
            if url.pathExtension == "csv" {
                let text = try XCTUnwrap(String(data: bytes, encoding: .utf8), "still CSV text")
                XCTAssertFalse(bytes.starts(with: [0x50, 0x4B]), "not a zip")
                XCTAssertTrue(text.contains("agent"), text)
            } else {
                XCTAssertTrue(bytes.starts(with: [0x50, 0x4B]))
                XCTAssertNotNil(bytes.range(of: Data("xl/vbaProject.bin".utf8)), "the macros are kept")
                let shown = try await onDisk(url, a1)
                XCTAssertEqual(shown, "agent")
            }
            XCTAssertEqual(model.saveState, .saved)
            await model.close()
        }
    }

    /// An open file's CSV export with --sheet comes from a headless copy of the editor's state: the
    /// editor's active sheet never moves, and unsaved edits are in the export.
    func testExportOfAnOpenFileUsesTheEditorsStateAndNeverMovesItsSheet() async throws {
        let url = try await blank()
        let model = try await SheetsDocumentModel.open(url, scheduler: HeldAutosave())
        model.addSheet()
        await model.lane.idle()
        model.show(sheet: 0)
        await model.lane.idle()
        await model.setCell(SheetCell(row: 0, col: 0), sheet: 0, input: "unsaved")
        let second = model.sheets[1].name
        let csv = await SheetsCommand.run(["export", "Book", "--to", "csv", "--sheet", second], env: env(open: model))
        XCTAssertNil(csv.code, csv.message ?? "")
        let active = try await model.engine.sheets().active
        XCTAssertEqual(active, 0, "the editor's active sheet never moves")
        let xlsx = await SheetsCommand.run(["export", "Book", "--to", "xlsx"], env: env(open: model))
        let out = try XCTUnwrap(xlsx.data?["out"] as? String)
        let exported = try await onDisk(root.appendingPathComponent((out as NSString).lastPathComponent), "A1")
        XCTAssertEqual(exported, "unsaved", "the editor session's current state")
        await model.close()
    }

    func testListAndOpenWork() async throws {
        _ = try await blank("Budget")
        try "a,b\n1,2\n".write(to: root.appendingPathComponent("notes.csv"), atomically: true, encoding: .utf8)
        try "ignored".write(to: root.appendingPathComponent("Report.docx"), atomically: true, encoding: .utf8)
        let listed = await SheetsCommand.run(["list"], env: env())
        XCTAssertEqual(listed.exit, 0)
        XCTAssertEqual(listed.action, "list")
        let files = try XCTUnwrap(listed.data?["spreadsheets"] as? [[String: Any]])
        XCTAssertEqual(files.map { $0["name"] as? String }, ["Budget.xlsx", "notes.csv"])
        XCTAssertEqual(files[0]["open"] as? Bool, false)

        var shown: [URL] = []
        var e = env()
        e.showInEditor = { url in shown.append(url); return .shown }
        let opened = await SheetsCommand.run(["open", "Budget"], env: e)
        XCTAssertEqual(opened.exit, 0)
        XCTAssertEqual(opened.action, "open")
        XCTAssertEqual(opened.data?["path"] as? String, "/var/senko/shared/Documents/Budget.xlsx")
        XCTAssertEqual(opened.data?["opened"] as? Bool, true)
        XCTAssertEqual(shown.map(\.lastPathComponent), ["Budget.xlsx"])
    }

    // MARK: Registration

    func testSenkoSheetsIsRegisteredLikeDocs() {
        let info = OffloadPermissionManager.allCommands.first { $0.name == "senko-sheets" }
        XCTAssertEqual(info?.displayLabel, "Sheets")
        XCTAssertEqual(info?.category, .privacy)
        XCTAssertEqual(info?.defaultLevel, .askOnce)
        XCTAssertEqual(info?.checkedAtDispatch, true)
        XCTAssertNil(OffloadPermissionManager.extractOffloadCommand(from: "senko-sheets edit X"))
        XCTAssertTrue((SheetsCommand.key(URL(fileURLWithPath: "/tmp/A.xlsx")) == SheetsCommand.key(URL(fileURLWithPath: "/tmp/a.XLSX"))))
    }

    func testAWriteIsDeniedWithoutAskingWhenNotAllowed() async throws {
        _ = try await blank()
        let manager = OffloadPermissionManager.shared
        let level = manager.permissionLevel(for: "senko-sheets")
        manager.setPermissionLevel(.notAllowed, for: "senko-sheets")
        defer { manager.setPermissionLevel(level, for: "senko-sheets") }
        let denied = await SheetsOffloadBridge.handle(["edit", "Book", "--commands", set("A1", "x")], sessionId: nil, env: env())
        XCTAssertEqual(denied["exit"] as? Int, 1, "agent.md: exit 1")
        XCTAssertEqual(SheetsOffloadBridge.timedOut, "Permission denied: the request for 'senko-sheets' timed out. Nothing was written. "
                       + "To change permissions: [Open Permissions](senko://settings/permissions)")
        XCTAssertEqual((denied["json"] as? [String: Any]).flatMap { $0["error"] as? [String: Any] }?["code"] as? String, "permission")
        let read = await SheetsOffloadBridge.handle(["outline", "Book"], sessionId: nil, env: env())
        XCTAssertEqual(read["exit"] as? Int, 0, "reads never ask")
    }
}

/// The `SS_AGENT` ops a test's calls sent, in order.
private final class AgentOps: @unchecked Sendable {
    private let lock = NSLock()
    private var ops: [String] = []

    func add(_ request: Data) {
        let op = ((try? JSONSerialization.jsonObject(with: request)) as? [String: Any])?["op"] as? String ?? "?"
        lock.withLock { ops.append(op) }
    }

    var list: [String] { lock.withLock { ops } }
}

/// Holds an agent call until released, and tells the test when the call got there.
private actor AgentGate {
    private var arrived = false
    private var open = false
    private var arrivals: [CheckedContinuation<Void, Never>] = []
    private var held: [CheckedContinuation<Void, Never>] = []

    func pass() async {
        arrived = true
        arrivals.forEach { $0.resume() }
        arrivals = []
        guard !open else { return }
        await withCheckedContinuation { held.append($0) }
    }

    func reached() async {
        guard !arrived else { return }
        await withCheckedContinuation { arrivals.append($0) }
    }

    func release() {
        open = true
        held.forEach { $0.resume() }
        held = []
    }
}

@MainActor
private final class Flag {
    var on = false
}
