import SwiftUI
import UIKit
import XCTest
@testable import Senko

/// `senko-docs` against a document open in the WordCraft editor (SPEC.md "Agent tool and Draft with Senko" F;
/// plan Review Focus 1 and 2), through the app's real environment and `OfficeOpenDocuments`: the agent reads and
/// edits what the editor shows through the editor's own session (`DocsCanvasCore`), an edit is one "Senko Edit"
/// undo step there and the session writes it; plus the guest paths, mounts and permission waits.
@MainActor
final class OfficeEditorAgentTests: XCTestCase {
    private var root: URL!
    private var documents: URL!
    private var store: DocumentStore!
    private var window: UIWindow?
    /// Input files by guest path, as DocsTool hands them to the bridge.
    private var inputs: [String: String] = [:]
    private var models: [OfficeEditorModel] = []

    override func setUp() async throws {
        try requireEnglishStrings()
        root = try OfficeFixtures.temporaryDirectory()
        documents = root.appendingPathComponent("Documents")
        try FileManager.default.createDirectory(at: documents, withIntermediateDirectories: true)
        store = DocumentStore(root: documents)
        inputs = [:]
    }

    override func tearDown() async throws {
        window?.isHidden = true
        window = nil
        models.forEach {
            OfficeOpenDocuments.unregister($0)
            $0.wordcraft?.close()
        }
        models = []
        try? FileManager.default.removeItem(at: root)
    }

    // MARK: Helpers

    private var env: DocsEnvironment {
        var env = DocsOffloadBridge.environment(documentsDir: documents, sessionId: nil)
        let inputs = inputs
        env.readInput = { inputs[$0] }
        env.showInEditor = { _ in .shown }
        return env
    }

    private func run(_ args: [String]) async -> DocsCommand.Output { await DocsCommand.run(args, env: env) }

    /// Creates `Doc.docx` from Markdown with `senko-docs create` and opens it in the editor.
    private func makeModel(markdown: String) async throws -> (OfficeEditorModel, URL) {
        inputs["/in/create.md"] = markdown
        let out = await run(["create", "Doc", "--from-markdown", "/in/create.md"])
        XCTAssertEqual(out.exit, 0, out.message ?? "")
        let url = documents.appendingPathComponent("Doc.docx")
        let model = try await WordCraftTestEditor.open(url, store: store)
        models.append(model)
        return (model, url)
    }

    /// The id of body block `index` as `outline` reports it now (through the editor when it is open).
    private func id(_ index: Int, _ name: String = "Doc") async throws -> String {
        let outline = await run(["outline", name])
        let ids = try XCTUnwrap(outline.data?["blocks"] as? [[String: Any]]).compactMap { $0["id"] as? String }
        XCTAssertGreaterThan(ids.count, index)
        return ids[index]
    }

    /// Types `text` at block `block`'s offset `offset` (UTF-8, as WordCraft counts) and waits for WordCraft.
    private func type(_ text: String, in model: OfficeEditorModel, block: Int, at offset: Int) async throws {
        let canvas = try XCTUnwrap(model.wordcraft)
        canvas.select(anchor: DocsPos(path: [block], off: offset), focus: DocsPos(path: [block], off: offset))
        canvas.insert(text)
        await canvas.idle()
    }

    /// What the editor shows, as WordCraft's Markdown.
    private func shown(_ model: OfficeEditorModel) async throws -> String {
        try await WordCraftTestEditor.markdown(model)
    }

    private func tick() {
        for _ in 0..<2 { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
    }

    /// The file's body as WordCraft reads it.
    private func onDisk(_ url: URL) async throws -> String {
        let engine = try await DocsEngine(name: url.lastPathComponent, file: Data(contentsOf: url))
        let markdown = try await engine.markdown()
        try await engine.close()
        return markdown
    }

    private func edit(_ url: URL, _ ops: String) async -> DocsCommand.Output {
        inputs["/in/ops.json"] = ops
        return await run(["edit", url.lastPathComponent, "--ops", "/in/ops.json"])
    }

    // MARK: Review Focus 1 and 2

    /// The agent edits what the editor shows, unsaved typing included; the editor's session writes the result and
    /// the edit is one undo step there.
    func testAgentEditOnAnOpenDocumentKeepsUnsavedTyping() async throws {
        let (model, url) = try await makeModel(markdown: "One\n\nTwo\n\nThree")
        try await type(" typed", in: model, block: 0, at: 3)               // unsaved local typing in block 0
        let out = await edit(url, #"[{"op":"replace","id":"\#(try await id(2))","markdown":"3"}]"#)
        XCTAssertEqual(out.exit, 0, out.message ?? "")
        let edited = try await shown(model)
        XCTAssertTrue(edited.contains("One typed") && edited.contains("3") && !edited.contains("Three"), edited)
        let file = try await onDisk(url)
        XCTAssertTrue(file.contains("One typed") && file.contains("3"), "the editor's session wrote what it shows: \(file)")
        XCTAssertEqual(model.session.state, .saved)
        model.undo()
        await model.wordcraft?.idle()
        let undone = try await shown(model)
        XCTAssertTrue(undone.contains("One typed") && undone.contains("Three"), undone)
    }

    func testEditWithIdsReadBeforeTheUserTypedIsRefused() async throws {
        let (model, url) = try await makeModel(markdown: "One\n\nTwo\n\nThree")
        let stale = try await id(1)
        // The user types into the target block after the agent read it.
        try await type("!", in: model, block: 1, at: 3)
        let before = try await shown(model)
        let refused = await edit(url, #"[{"op":"replace","id":"\#(stale)","markdown":"2"}]"#)
        XCTAssertEqual(refused.exit, 1)
        XCTAssertEqual(refused.code, "stale_ids")
        let awaited27 = try await shown(model)
        XCTAssertEqual(awaited27, before)
        XCTAssertNil(model.agentUpdate)
        // A fresh read, then the edit works.
        let out = await edit(url, #"[{"op":"replace","id":"\#(try await id(1))","markdown":"2"}]"#)
        XCTAssertEqual(out.exit, 0, out.message ?? "")
        let after = try await shown(model)
        XCTAssertTrue(after.contains("2") && !after.contains("Two!"), after)
    }

    // MARK: Applying an edit (SPEC F.2–F.4)

    /// The page's composition is committed before the edit is computed, and find closes.
    func testAnAgentEditKeepsACompositionInTheBody() async throws {
        let (model, url) = try await makeModel(markdown: "One\n\nTwo")
        let (window, canvas) = WordCraftTestEditor.showCanvas(model)
        self.window = window
        XCTAssertTrue(canvas.becomeFirstResponder())
        try await WordCraftTestEditor.select(model, block: 0, from: 3, to: 3)
        canvas.setMarkedText("かな", selectedRange: NSRange(location: 2, length: 0))
        XCTAssertNotNil(canvas.markedTextRange)
        model.showingFind = true
        let out = await edit(url, #"[{"op":"replace","id":"\#(try await id(1))","markdown":"2"}]"#)
        XCTAssertEqual(out.exit, 0, out.message ?? "")
        XCTAssertNil(canvas.markedTextRange)
        XCTAssertFalse(model.showingFind)
        let after = try await shown(model)
        XCTAssertTrue(after.contains("Oneかな") && after.contains("2"), after)
        XCTAssertTrue(model.saveNow())
        let file = try await onDisk(url)
        XCTAssertTrue(file.contains("Oneかな"), file)
    }

    /// Review minor 1: a read the main actor doesn't pick up in time (a busy main thread) is `busy`,
    /// not a permission timeout; a write still gets the denial and never runs.
    func testAReadWaitingOnABusyMainActorIsBusyNotDenied() throws {
        for args in [["read", "Doc"], ["outline", "Doc"], ["open", "Doc"], ["--compact", "read", "Doc"]] {
            let out = DocsOffloadBridge.outcome(of: DocsOffloadBridge.Invocation(timeout: 0.05), args: args)
            XCTAssertEqual(out["exit"] as? Int, 1, "\(args)")
            let json = try XCTUnwrap(out["json"] as? NSDictionary)
            let error = try XCTUnwrap(json["error"] as? NSDictionary)
            XCTAssertEqual(error["code"] as? String, "busy", "\(args)")
            XCTAssertEqual(error["message"] as? String, "Senko is busy; try again.")
            XCTAssertEqual(json["action"] as? String, args.first { $0 != "--compact" })
        }
        let write = DocsOffloadBridge.Invocation(timeout: 0.05)
        let out = DocsOffloadBridge.outcome(of: write, args: ["append", "Doc", "--markdown", "/in/x.md"])
        let error = try XCTUnwrap((out["json"] as? NSDictionary)?["error"] as? NSDictionary)
        XCTAssertEqual(error["code"] as? String, NativeTool.ErrorCode.authorizationDenied.rawValue)
        XCTAssertEqual(error["message"] as? String, DocsOffloadBridge.timedOut)
        XCTAssertFalse(write.proceed(), "the abandoned write never runs")
    }


    func testTheBannerShowsAfterAnAgentEditAndHidesOnTheNextKeystroke() async throws {
        let (model, url) = try await makeModel(markdown: "One\n\nTwo")
        XCTAssertNil(model.agentUpdate)
        let out = await edit(url, #"[{"op":"replace","id":"\#(try await id(1))","markdown":"2"}]"#)
        XCTAssertEqual(out.exit, 0, out.message ?? "")
        let shown = try XCTUnwrap(model.agentUpdate)
        // The view's timer ends only the update it started with.
        model.agentUpdateExpired(Date.distantPast)
        XCTAssertEqual(model.agentUpdate, shown)
        tick()
        try await type("x", in: model, block: 0, at: 0)
        XCTAssertNil(model.agentUpdate, "the next keystroke hides it (SPEC F.4)")
        _ = await edit(url, #"[{"op":"replace","id":"\#(try await id(1))","markdown":"Two"}]"#)
        let again = try XCTUnwrap(model.agentUpdate)
        model.agentUpdateExpired(again)
        XCTAssertNil(model.agentUpdate)
        XCTAssertEqual(OfficeEditorModel.agentBannerSeconds, 6)
    }

    func testUndoAgentEditUndoesAndRedoReappliesIt() async throws {
        let (model, url) = try await makeModel(markdown: "One\n\nTwo")
        let out = await edit(url, ###"[{"op":"insert_after","id":"\###(try await id(1))","markdown":"## Three"}]"###)
        XCTAssertEqual(out.exit, 0, out.message ?? "")
        let edited = try await shown(model)
        XCTAssertTrue(edited.contains("## Three"), edited)
        model.undoAgentEdit()
        await model.wordcraft?.idle()
        let awaited26 = try await shown(model).contains("Three")
        XCTAssertFalse(awaited26)
        XCTAssertNil(model.agentUpdate)
        XCTAssertTrue(model.canRedo)
        model.redo()
        await model.wordcraft?.idle()
        let awaited25 = try await shown(model)
        XCTAssertEqual(awaited25, edited)
        XCTAssertTrue(model.saveNow())
        let awaited24 = try await onDisk(url).contains("## Three")
        XCTAssertTrue(awaited24)
    }

    func testAnEditAddingAListKeepsIt() async throws {
        let (model, url) = try await makeModel(markdown: "One")
        let out = await edit(url, #"[{"op":"insert_after","id":"\#(try await id(0))","markdown":"- a\n- b"}]"#)
        XCTAssertEqual(out.exit, 0, out.message ?? "")
        XCTAssertTrue(model.saveNow())
        let file = try await onDisk(url)
        XCTAssertTrue(file.contains("- a") && file.contains("- b"), file)
    }

    // MARK: Reading and the registry

    func testReadOfAnOpenDocumentIncludesUnsavedTyping() async throws {
        let (model, url) = try await makeModel(markdown: "One")
        try await type(" more", in: model, block: 0, at: 3)
        let out = await run(["read", url.lastPathComponent])
        XCTAssertEqual(out.exit, 0, out.message ?? "")
        XCTAssertTrue((out.data?["content"] as? String)?.contains("One more") == true, String(describing: out.data))
        let awaited23 = try await onDisk(url).contains("more")
        XCTAssertFalse(awaited23, "a read writes nothing")
    }

    func testOpenDocumentsFollowARenameAndForgetOnClose() async throws {
        let (model, url) = try await makeModel(markdown: "One")
        XCTAssertTrue(OfficeOpenDocuments.model(for: url) === model)
        XCTAssertTrue(OfficeOpenDocuments.current === model)
        model.rename(to: "Renamed")
        let renamed = documents.appendingPathComponent("Renamed.docx")
        XCTAssertNil(OfficeOpenDocuments.model(for: url))
        XCTAssertTrue(OfficeOpenDocuments.model(for: renamed) === model)
        // Any spelling of the file reaches it: a symlinked folder path, a different case.
        let alias = root.appendingPathComponent("alias")
        try FileManager.default.createSymbolicLink(at: alias, withDestinationURL: documents)
        XCTAssertTrue(OfficeOpenDocuments.model(for: alias.appendingPathComponent("Renamed.docx")) === model)
        XCTAssertTrue(model.close())
        XCTAssertNil(OfficeOpenDocuments.model(for: renamed))
        XCTAssertNil(OfficeOpenDocuments.current)
    }

    /// A full-screen picker over the editor (Insert › Camera) covers it, but it is still open: the
    /// agent must keep editing through it (SPEC F.1).
    func testACoveredEditorStaysOpen() async throws {
        let (model, url) = try await makeModel(markdown: "One")
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 400, height: 800))
        let host = UIHostingController(rootView: OfficeEditorView(model: model, onClose: {}))
        window.rootViewController = host
        window.makeKeyAndVisible()
        self.window = window
        for _ in 0..<5 { tick() }
        XCTAssertTrue(OfficeOpenDocuments.model(for: url) === model)
        let cover = UIViewController()
        cover.modalPresentationStyle = .fullScreen
        host.present(cover, animated: false)
        for _ in 0..<10 { tick() }
        XCTAssertTrue(host.presentedViewController === cover)
        XCTAssertTrue(OfficeOpenDocuments.model(for: url) === model, "a covered editor is still open")
        cover.dismiss(animated: false)
        for _ in 0..<5 { tick() }
        XCTAssertTrue(OfficeOpenDocuments.model(for: url) === model)
        // Taking the editor off the screen without Done (Close Without Saving) is closing it.
        window.rootViewController = UIViewController()
        for _ in 0..<5 { tick() }
    }

    func testADeletedOrReleasedDocumentIsNotOpen() async throws {
        let (model, url) = try await makeModel(markdown: "One")
        XCTAssertTrue(model.deleteDocument())
        XCTAssertNil(OfficeOpenDocuments.model(for: url))
        let otherURL = try store.create(title: "Other", template: Data(contentsOf: OfficeFixtures.template("blank")))
        // Opened as DocsEditorSetup does, but not kept by the test helpers, so releasing it is its last reference.
        var other: OfficeEditorModel? = OfficeEditorModel(url: otherURL, store: store, scheduler: HeldAutosaveScheduler())
        let otherCanvas = DocsCanvasSession()
        other?.attachWordCraft(otherCanvas)
        otherCanvas.open(name: otherURL.lastPathComponent, data: try Data(contentsOf: otherURL))
        await otherCanvas.idle()
        weak var released = other
        XCTAssertNotNil(OfficeOpenDocuments.current)
        other?.wordcraft?.close()
        other = nil
        XCTAssertNil(released)
        XCTAssertNil(OfficeOpenDocuments.current)
    }

    func testOpenSaysAlreadyOpenOrBusy() async throws {
        let (model, url) = try await makeModel(markdown: "One")
        XCTAssertEqual(DocsOffloadBridge.show(url), .alreadyOpen)
        let other = try store.create(title: "Other", template: Data(contentsOf: OfficeFixtures.template("blank")))
        XCTAssertEqual(DocsOffloadBridge.show(other), .busy)
        withExtendedLifetime(model) {}
    }

    // MARK: Links and guest paths

    func testEditableDocumentLinks() throws {
        let folder = OfficeEnvironment.documentsURL
        XCTAssertEqual(OfficeLinks.editableDocument(folder.appendingPathComponent("Plan.docx")),
                       folder.appendingPathComponent("Plan.docx"))
        XCTAssertNotNil(OfficeLinks.editableDocument(folder.appendingPathComponent("Old Plan.DOCX")))
        XCTAssertNil(OfficeLinks.editableDocument(folder.appendingPathComponent("Sub/Plan.docx")))
        XCTAssertNil(OfficeLinks.editableDocument(folder.appendingPathComponent("Plan.pdf")))
        XCTAssertNil(OfficeLinks.editableDocument(AIChatViewModel.senkoPersistentBase.appendingPathComponent("s1/workspace/Plan.docx")))
        XCTAssertEqual(OfficeLinks.cardDocument(path: "/var/senko/shared/Documents/Q3 Report.docx"),
                       folder.appendingPathComponent("Q3 Report.docx"))
        XCTAssertNil(OfficeLinks.cardDocument(path: "/var/senko/workspace/Q3.docx"))
    }

    func testHostArgumentsMapBackToGuestPaths() {
        let roots: [(host: String, guest: String)] = [("/host/shared", "/var/senko/shared"), ("/host/data", "")]
        XCTAssertEqual(DocsOffloadBridge.guestPath("/host/shared/Documents/A B.docx", roots: roots), "/var/senko/shared/Documents/A B.docx")
        XCTAssertEqual(DocsOffloadBridge.guestPath("/private/host/shared/Documents/A.docx", roots: roots), "/var/senko/shared/Documents/A.docx")
        // Lexical only: `..` stays, so senko-docs still refuses it.
        XCTAssertEqual(DocsOffloadBridge.guestPath("/host/shared/Documents/../x.docx", roots: roots), "/var/senko/shared/Documents/../x.docx")
        XCTAssertEqual(DocsOffloadBridge.guestPath("/host/data/tmp/x.pdf", roots: roots), "/tmp/x.pdf")
        XCTAssertEqual(DocsOffloadBridge.guestPath("/host/sharedX/a", roots: roots), "/host/sharedX/a")
        XCTAssertEqual(DocsOffloadBridge.guestPath("Notes", roots: roots), "Notes")
        XCTAssertEqual(DocsOffloadBridge.guestPath("senko://shared/Documents/A.docx", roots: roots), "senko://shared/Documents/A.docx")
    }

    // MARK: Files through the shell's mounts (fix round 1: I1, I2)

    /// A chat session whose `/var/senko/workspace` is a real per-session folder, as SenkoFsRouter maps it.
    private func session() throws -> (sid: String, workspace: URL) {
        let sid = "t3-\(UUID().uuidString)"
        _ = SenkoFsRouter.shared.context(for: sid)
        let workspace = try XCTUnwrap(SenkoFsRouter.shared.hostURL(forGuest: "/var/senko/workspace", sid: sid))
        try FileManager.default.createDirectory(at: workspace, withIntermediateDirectories: true)
        addTeardownBlock {
            try? FileManager.default.removeItem(at: AIChatViewModel.senkoPersistentBase.appendingPathComponent(sid))
        }
        return (sid, workspace)
    }

    private func create(_ markdown: String, sid: String, workspace: URL) async throws {
        try markdown.write(to: workspace.appendingPathComponent("source.md"), atomically: true, encoding: .utf8)
        let out = await DocsCommand.run(["create", "Doc", "--from-markdown", "/var/senko/workspace/source.md"],
                                        env: DocsOffloadBridge.environment(documentsDir: documents, sessionId: sid))
        XCTAssertEqual(out.exit, 0, out.message ?? "")
    }

    func testExportWithAndWithoutOutThroughTheAppEnvironment() async throws {
        let (sid, workspace) = try session()
        try await create("# Title\n\nBody", sid: sid, workspace: workspace)
        let env = DocsOffloadBridge.environment(documentsDir: documents, sessionId: sid)
        // Ruling 17: no --out is /var/senko/workspace/NAME.ext, the chat's own workspace.
        var out = await DocsCommand.run(["export", "Doc", "--to", "md"], env: env)
        XCTAssertEqual(out.exit, 0, out.message ?? "")
        XCTAssertEqual(out.data?["out"] as? String, "/var/senko/workspace/Doc.md")
        XCTAssertEqual(try String(contentsOf: workspace.appendingPathComponent("Doc.md"), encoding: .utf8), "# Title\n\nBody\n")
        out = await DocsCommand.run(["export", "Doc", "--to", "pdf"], env: env)
        XCTAssertEqual(out.exit, 0, out.message ?? "")
        let pdf = try Data(contentsOf: workspace.appendingPathComponent("Doc.pdf"))
        XCTAssertEqual(pdf.prefix(5), Data("%PDF-".utf8))
        // An explicit --out, in both forms.
        out = await DocsCommand.run(["export", "Doc", "--to", "md", "--out", "/var/senko/workspace/a.md"], env: env)
        XCTAssertEqual(out.exit, 0, out.message ?? "")
        out = await DocsCommand.run(["export", "Doc", "--to", "md", "--out=/var/senko/workspace/b.md"], env: env)
        XCTAssertEqual(out.exit, 0, out.message ?? "")
        for name in ["a.md", "b.md"] {
            XCTAssertTrue(FileManager.default.fileExists(atPath: workspace.appendingPathComponent(name).path), name)
        }
    }

    func testEqualsFormFilesResolveThroughTheMounts() async throws {
        let (sid, workspace) = try session()
        try await create("One", sid: sid, workspace: workspace)
        let env = DocsOffloadBridge.environment(documentsDir: documents, sessionId: sid)
        // A closed document is edited on the Rust core, so its ids come from the core's outline.
        let outline = await DocsCommand.run(["outline", "Doc"], env: env)
        let ids = try XCTUnwrap(outline.data?["blocks"] as? [[String: Any]]).compactMap { $0["id"] as? String }
        try #"[{"op":"replace","id":"\#(ids[0])","markdown":"Two"}]"#.write(to: workspace.appendingPathComponent("ops.json"),
                                                                          atomically: true, encoding: .utf8)
        let edited = await DocsCommand.run(["edit", "Doc", "--ops=/var/senko/workspace/ops.json"], env: env)
        XCTAssertEqual(edited.exit, 0, edited.message ?? "")
        try "More".write(to: workspace.appendingPathComponent("more.md"), atomically: true, encoding: .utf8)
        let appended = await DocsCommand.run(["append", "Doc", "--markdown=/var/senko/workspace/more.md"], env: env)
        XCTAssertEqual(appended.exit, 0, appended.message ?? "")
        let created = await DocsCommand.run(["create", "Other", "--from-markdown=/var/senko/workspace/more.md"], env: env)
        XCTAssertEqual(created.exit, 0, created.message ?? "")
        let awaited22 = try await onDisk(documents.appendingPathComponent("Doc.docx"))
        XCTAssertEqual(awaited22, "Two\n\nMore\n")
        let awaited21 = try await onDisk(documents.appendingPathComponent("Other.docx"))
        XCTAssertEqual(awaited21, "More\n")
        // A file that isn't there, or is over 1 MiB, is invalid_args.
        let missing = await DocsCommand.run(["append", "Doc", "--markdown=/var/senko/workspace/none.md"], env: env)
        XCTAssertEqual(missing.code, "invalid_args")
        try Data(count: DocsOffloadBridge.maxInputBytes + 1).write(to: workspace.appendingPathComponent("big.md"))
        let big = await DocsCommand.run(["append", "Doc", "--markdown", "/var/senko/workspace/big.md"], env: env)
        XCTAssertEqual(big.code, "invalid_args")
    }



    func testGuestPathsResolveLikeTheShell() throws {
        let roots: [(host: String, guest: String)] = [("/host/shared", "/var/senko/shared"), ("/host/data", "")]
        XCTAssertEqual(DocsOffloadBridge.hostPath("/var/senko/shared/Documents/A.docx", roots: roots), "/host/shared/Documents/A.docx")
        XCTAssertEqual(DocsOffloadBridge.hostPath("/var/senko/shared", roots: roots), "/host/shared")
        XCTAssertEqual(DocsOffloadBridge.hostPath("/var/senko/sharedX/a", roots: roots), "/host/data/var/senko/sharedX/a")
        XCTAssertEqual(DocsOffloadBridge.hostPath("/tmp/x.pdf", roots: roots), "/host/data/tmp/x.pdf")
        // The app's own: the session's folders first, a host path kept, nothing for a relative path.
        let (sid, workspace) = try session()
        XCTAssertEqual(DocsOffloadBridge.hostPath(forGuest: "/var/senko/workspace/x.md", sessionId: sid),
                       workspace.appendingPathComponent("x.md").path)
        XCTAssertEqual(DocsOffloadBridge.hostPath(forGuest: "/var/senko/shared/Documents/A.docx", sessionId: sid),
                       AIChatViewModel.senkoSharedPersistentDir.appendingPathComponent("Documents/A.docx").path)
        // A host path typed by the guest is a guest path like any other: it stays in the root filesystem.
        XCTAssertNil(DocsOffloadBridge.hostPath(forGuest: workspace.path + "/y.md", sessionId: nil))
        XCTAssertNil(DocsOffloadBridge.hostPath(forGuest: "x.md", sessionId: sid))
    }

    // MARK: Waiting for the permission decision (fix round 1: M2)

    func testAGuestThreadStopsWaitingAndTheWriteNeverRuns() async throws {
        let invocation = DocsOffloadBridge.Invocation(timeout: 0.2)
        let timedOut = await Task.detached { invocation.wait() == nil }.value
        XCTAssertTrue(timedOut, "no decision in time")
        XCTAssertFalse(invocation.proceed(), "the work may no longer start")
        // A decision in time: the guest thread gets the result.
        let ok = DocsOffloadBridge.Invocation(timeout: 5)
        let waiting = Task.detached { ok.wait()?["exit"] as? Int }
        XCTAssertTrue(ok.proceed())
        ok.finish(["exit": 0])
        let finished = await waiting.value
        XCTAssertEqual(finished, 0)
    }



    func testAnAbandonedWriteWritesNothing() async throws {
        let (model, url) = try await makeModel(markdown: "One")
        let key = "offloadPermission.senko-docs"
        let saved = UserDefaults.standard.object(forKey: key)
        UserDefaults.standard.set(OffloadPermissionLevel.bypass.rawValue, forKey: key)
        defer { if let saved { UserDefaults.standard.set(saved, forKey: key) } else { UserDefaults.standard.removeObject(forKey: key) } }
        inputs["/in/more.md"] = "More"
        let text = try await shown(model)
        let out = await DocsOffloadBridge.handle(["append", url.lastPathComponent, "--markdown", "/in/more.md"],
                                                 sessionId: nil, env: env, proceed: { false })
        XCTAssertEqual(out["exit"] as? Int, Int(Int(NativeTool.Exit.authDenied)))
        let awaited20 = try await shown(model)
        XCTAssertEqual(awaited20, text)
        let awaited19 = try await onDisk(url).contains("More")
        XCTAssertFalse(awaited19)
        // Allowed and still waited for: it runs.
        let ran = await DocsOffloadBridge.handle(["append", url.lastPathComponent, "--markdown", "/in/more.md"],
                                                 sessionId: nil, env: env)
        XCTAssertEqual(ran["exit"] as? Int, 0)
        let awaited18 = try await shown(model).contains("More")
        XCTAssertTrue(awaited18)
    }

    /// A write whose guest thread already gave up while its check was queued shows no prompt.
    func testAQueuedCheckForAnAbandonedWriteShowsNoPrompt() async throws {
        let (model, url) = try await makeModel(markdown: "One")
        let key = "offloadPermission.senko-docs"
        let saved = UserDefaults.standard.object(forKey: key)
        UserDefaults.standard.removeObject(forKey: key)   // the default: Ask Once
        defer { if let saved { UserDefaults.standard.set(saved, forKey: key) } }
        inputs["/in/more.md"] = "More"
        let out = await DocsOffloadBridge.handle(["append", url.lastPathComponent, "--markdown", "/in/more.md"],
                                                 sessionId: "t3-abandoned", env: env, abandoned: { true })
        XCTAssertEqual(out["exit"] as? Int, Int(Int(NativeTool.Exit.authDenied)))
        XCTAssertNil(OffloadPermissionManager.shared.pendingRequest, "no stale prompt")
        let awaited17 = try await shown(model).contains("More")
        XCTAssertFalse(awaited17)
        let awaited16 = try await onDisk(url).contains("More")
        XCTAssertFalse(awaited16)
    }


    // MARK: open while another screen covers the app (fix round 1: M4)

    func testOpenWhileAnotherScreenCoversTheAppIsBusy() async throws {
        let other = try store.create(title: "Other", template: Data(contentsOf: OfficeFixtures.template("blank")))
        let windows = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.flatMap(\.windows)
        let root = try XCTUnwrap(windows.first { $0.windowLevel == .normal && !$0.isHidden }?.rootViewController)
        let cover = UIViewController()
        cover.modalPresentationStyle = .fullScreen
        root.present(cover, animated: false)
        defer { cover.dismiss(animated: false) }
        XCTAssertTrue(DocsOffloadBridge.appIsCovered())
        XCTAssertEqual(DocsOffloadBridge.show(other), .covered)
        XCTAssertNil(DeepLinkCoordinator.shared.pendingOfficeDocument)
    }

    // MARK: Path safety (fix round 2)

    /// A path into the app's container, typed by the guest, can't be read with --ops, --markdown or
    /// --from-markdown, nor written with --out: it resolves inside the root filesystem.
    func testAGuestTypedHostPathCantReadOrWrite() async throws {
        let (sid, workspace) = try session()
        try await create("One", sid: sid, workspace: workspace)
        let env = DocsOffloadBridge.environment(documentsDir: documents, sessionId: sid)
        let secret = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("t3-secret-\(UUID().uuidString).md")
        try "Secret".write(to: secret, atomically: true, encoding: .utf8)
        defer { try? FileManager.default.removeItem(at: secret) }
        let outline = await DocsCommand.run(["outline", "Doc"], env: env)
        let ids = try XCTUnwrap(outline.data?["blocks"] as? [[String: Any]]).compactMap { $0["id"] as? String }
        try #"[{"op":"replace","id":"\#(ids[0])","markdown":"x"}]"#.write(to: secret, atomically: true, encoding: .utf8)
        for args in [["append", "Doc", "--markdown", secret.path], ["append", "Doc", "--markdown=\(secret.path)"],
                     ["edit", "Doc", "--ops", secret.path], ["edit", "Doc", "--ops=\(secret.path)"],
                     ["create", "Other", "--from-markdown", secret.path]] {
            let out = await DocsCommand.run(args, env: env)
            XCTAssertEqual(out.code, "invalid_args", args.joined(separator: " "))
        }
        let written = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("t3-out-\(UUID().uuidString).md")
        for out in ["--out", "--out="] {
            let args = out == "--out" ? ["export", "Doc", "--to", "md", "--out", written.path]
                                      : ["export", "Doc", "--to", "md", "--out=\(written.path)"]
            let result = await DocsCommand.run(args, env: env)
            XCTAssertEqual(result.code, "invalid_args")
            XCTAssertFalse(FileManager.default.fileExists(atPath: written.path))
        }
        let awaited15 = try await onDisk(documents.appendingPathComponent("Doc.docx"))
        XCTAssertEqual(awaited15, "One\n")
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: documents.path).sorted(), ["Doc.docx"])
    }

    /// `..` collapses against `/` before the mounts map it: it can't reach another chat's folders or
    /// the senko base, and into Documents an export is still refused.
    func testDotDotStaysInsideTheMounts() async throws {
        let (sid, workspace) = try session()
        let (other, otherWorkspace) = try session()
        try await create("One", sid: sid, workspace: workspace)
        try "Theirs".write(to: otherWorkspace.appendingPathComponent("x.md"), atomically: true, encoding: .utf8)
        let env = DocsOffloadBridge.environment(documentsDir: documents, sessionId: sid)
        let escape = "/var/senko/workspace/../../\(other)/workspace/x.md"
        XCTAssertNotEqual(DocsOffloadBridge.hostPath(forGuest: escape, sessionId: sid), otherWorkspace.appendingPathComponent("x.md").path)
        let read = await DocsCommand.run(["append", "Doc", "--markdown", escape], env: env)
        XCTAssertEqual(read.code, "invalid_args")
        let write = await DocsCommand.run(["export", "Doc", "--to", "md", "--out=/var/senko/workspace/../../\(other)/workspace/y.md"], env: env)
        XCTAssertNotEqual(write.exit, 0)
        XCTAssertFalse(FileManager.default.fileExists(atPath: otherWorkspace.appendingPathComponent("y.md").path))
        XCTAssertNil(DocsOffloadBridge.hostPath(forGuest: "/var/senko/workspace/../..", sessionId: sid))
        XCTAssertNil(DocsOffloadBridge.hostPath(forGuest: "/var/senko/workspace/../../../../..", sessionId: sid))
        // Out of shared: back into an allowed mount, the session's own workspace.
        XCTAssertEqual(DocsOffloadBridge.hostPath(forGuest: "/var/senko/shared/../workspace/x.md", sessionId: sid),
                       workspace.appendingPathComponent("x.md").path)
        XCTAssertNil(DocsOffloadBridge.hostPath(forGuest: "/var/senko/shared/../../../etc/x", sessionId: sid))
        let documentsOut = await DocsCommand.run(["export", "Doc", "--to", "md",
                                                  "--out", "/var/senko/workspace/../shared/Documents/Doc.md"], env: env)
        XCTAssertEqual(documentsOut.code, "invalid_args")
        XCTAssertTrue(documentsOut.message?.contains("exports don't go in /var/senko/shared/Documents") == true)
    }



    // MARK: Links (the Task 5 review's I1, for iOS)

    /// A host link inside a mount that points out of the mounts can't be read through, even when it
    /// is put there after the path was checked: the opened descriptor's real path is what counts.
    func testAReadThroughALinkOutOfTheMountsIsRefused() async throws {
        let (sid, workspace) = try session()
        let outside = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("t3-outside-\(UUID().uuidString).md")
        try "Secret".write(to: outside, atomically: true, encoding: .utf8)
        defer { try? FileManager.default.removeItem(at: outside) }
        try "Mine".write(to: workspace.appendingPathComponent("mine.md"), atomically: true, encoding: .utf8)
        try FileManager.default.createSymbolicLink(at: workspace.appendingPathComponent("inside.md"),
                                                   withDestinationURL: workspace.appendingPathComponent("mine.md"))
        try FileManager.default.createSymbolicLink(at: workspace.appendingPathComponent("link.md"), withDestinationURL: outside)
        let env = DocsOffloadBridge.environment(documentsDir: documents, sessionId: sid)
        XCTAssertNil(env.readInput("/var/senko/workspace/link.md"))
        XCTAssertEqual(env.readInput("/var/senko/workspace/inside.md"), "Mine")
        // Checked while it was a plain file, swapped for a link before the read: still refused.
        let roots = DocsOffloadBridge.allowedRoots(sessionId: sid)
        let swapped = workspace.appendingPathComponent("swap.md")
        try "Mine".write(to: swapped, atomically: true, encoding: .utf8)
        let checked = try XCTUnwrap(DocsOffloadBridge.hostPath(forGuest: "/var/senko/workspace/swap.md", sessionId: sid))
        try FileManager.default.removeItem(at: swapped)
        try FileManager.default.createSymbolicLink(at: swapped, withDestinationURL: outside)
        XCTAssertNil(DocsOffloadBridge.readText(checked, roots: roots))
    }

    /// The Rust runtime's roots are canonical (`/private/var/…` on a device) and the resolved path
    /// has no `/private`: the root still holds it, in either spelling.
    func testARootMatchesWithAndWithoutPrivate() {
        XCTAssertNotNil(DocsOffloadBridge.contained("/private/tmp", roots: ["/private/tmp"]))
        XCTAssertNotNil(DocsOffloadBridge.contained("/tmp", roots: ["/private/tmp"]))
        XCTAssertNotNil(DocsOffloadBridge.contained("/private/tmp", roots: ["/tmp"]))
        XCTAssertNil(DocsOffloadBridge.contained("/private/tmp", roots: ["/private/tmpx", "/private/var"]))
    }

    func testAnOutputThroughALinkOutOfTheMountsIsRefused() async throws {
        let (sid, workspace) = try session()
        try await create("One", sid: sid, workspace: workspace)
        let outside = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("t3-outdir-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: outside, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: outside) }
        try FileManager.default.createSymbolicLink(at: workspace.appendingPathComponent("away"), withDestinationURL: outside)
        let env = DocsOffloadBridge.environment(documentsDir: documents, sessionId: sid)
        XCTAssertNil(DocsOffloadBridge.hostPath(forGuest: "/var/senko/workspace/away/x.md", sessionId: sid))
        let out = await DocsCommand.run(["export", "Doc", "--to", "md", "--out", "/var/senko/workspace/away/x.md"], env: env)
        XCTAssertEqual(out.code, "invalid_args")
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: outside.path), [])
        XCTAssertFalse(DocsOffloadBridge.isLocked("/var/senko/workspace/x.md", sessionId: sid))
    }



    // MARK: Output (no escaped slashes)

    func testTheRawOutputNeverEscapesSlashes() async throws {
        let (sid, workspace) = try session()
        try await create("One", sid: sid, workspace: workspace)
        let env = DocsOffloadBridge.environment(documentsDir: documents, sessionId: sid)
        let key = "offloadPermission.senko-docs"
        let saved = UserDefaults.standard.object(forKey: key)
        UserDefaults.standard.set(OffloadPermissionLevel.bypass.rawValue, forKey: key)
        defer { if let saved { UserDefaults.standard.set(saved, forKey: key) } else { UserDefaults.standard.removeObject(forKey: key) } }
        let result = await DocsOffloadBridge.handle(["export", "Doc", "--to", "md"], sessionId: sid, env: env)
        XCTAssertEqual(result["exit"] as? Int, 0)
        let json = try XCTUnwrap(result["json"] as? NSDictionary)
        for (compact, quiet) in [(false, false), (true, false), (true, true)] {
            let raw = DocsOffloadBridge.outputText(json, compact: compact, quiet: quiet)
            XCTAssertFalse(raw.contains("\\/"), raw)
            XCTAssertTrue(raw.contains("senko://workspace/Doc.md"), raw)
            XCTAssertTrue(raw.contains("/var/senko/shared/Documents/Doc.docx"), raw)
        }
        // A literal backslash before a slash in a value stays escaped as a backslash only.
        let tricky: NSDictionary = ["ok": true, "data": ["path": "a\\/b"]]
        XCTAssertTrue(DocsOffloadBridge.outputText(tricky, compact: true, quiet: true).contains(#""a\\/b""#))
    }
}
