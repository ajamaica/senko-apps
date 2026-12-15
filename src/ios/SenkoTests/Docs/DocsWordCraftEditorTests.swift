import PDFKit
import UIKit
import XCTest
@testable import Senko

@MainActor
private final class HeldScheduler: DocAutosaveScheduler {
    private(set) var scheduled = 0
    func schedule(after seconds: TimeInterval, _ work: @escaping @Sendable @MainActor () -> Void) -> DocScheduledWork {
        scheduled += 1
        return Held()
    }
    private struct Held: DocScheduledWork { func cancel() {} }
}

/// The Docs editor with WordCraft attached (D2 build-out), at the model: saving through the
/// session's external writer, rename, conflicts, find and replace, the Table tab, the VoiceOver
/// paragraphs and Make Larger / Smaller. Android: DocsWordCraftEditorTest.kt.
@MainActor
final class DocsWordCraftEditorTests: XCTestCase {
    private var root: URL!
    private var store: DocumentStore!
    private var scheduler: HeldScheduler!

    override func setUp() async throws {
        root = try OfficeFixtures.temporaryDirectory().appendingPathComponent("Documents")
        store = DocumentStore(root: root)
        scheduler = HeldScheduler()
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: root.deletingLastPathComponent())
    }

    private func open(_ template: String = "blank") async throws -> (OfficeEditorModel, DocsCanvasSession) {
        let url = try store.create(title: "Doc", template: Data(contentsOf: OfficeFixtures.template(template)))
        let model = OfficeEditorModel(url: url, store: store, scheduler: scheduler)
        try DocsEditorSetup.attach(model)
        let canvas = try XCTUnwrap(model.wordcraft)
        await canvas.idle()
        XCTAssertNil(canvas.failure)
        return (model, canvas)
    }

    /// The plain text of a `.docx` file, read by WordCraft.
    private func text(of url: URL) async throws -> String {
        let engine = try await DocsEngine(name: url.lastPathComponent, file: Data(contentsOf: url))
        let ran = try await engine.run(Data(#"{"id":"document.text","params":{}}"#.utf8), revision: 1)
        try await engine.close()
        return ((try ran.json() as? [String: Any])?["result"] as? [String: Any])?["text"] as? String ?? ""
    }

    func testTypingIsSavedByTheSessionOnDone() async throws {
        let (model, canvas) = try await open()
        canvas.insert("Hello WordCraft")
        await canvas.idle()
        XCTAssertEqual(model.session.state, .dirty, "WordCraft's .docx is waiting to be written")
        XCTAssertGreaterThan(scheduler.scheduled, 0, "autosave is scheduled")
        XCTAssertTrue(model.close())
        let saved = try await text(of: model.session.url)
        XCTAssertEqual(saved, "Hello WordCraft")
    }

    func testSaveNowWritesWhatWordCraftHasSoFar() async throws {
        let (model, canvas) = try await open()
        canvas.insert("Backgrounded")
        await canvas.idle()
        XCTAssertTrue(model.saveNow())
        XCTAssertEqual(model.session.state, .saved)
        let saved = try await text(of: model.session.url)
        XCTAssertEqual(saved, "Backgrounded")
    }

    func testRenameKeepsSavingToTheNewName() async throws {
        let (model, canvas) = try await open()
        canvas.insert("x")
        await canvas.idle()
        model.rename(to: "Renamed")
        XCTAssertNil(model.errorMessage)
        canvas.insert("y")
        await canvas.idle()
        XCTAssertTrue(model.close())
        XCTAssertEqual(try store.list().map(\.title), ["Renamed"])
        let saved = try await text(of: root.appendingPathComponent("Renamed.docx"))
        XCTAssertEqual(saved, "xy")
    }

    func testAConflictKeepsMineUntilTheirsIsTakenThenWordCraftShowsTheFile() async throws {
        let (model, canvas) = try await open()
        canvas.insert("mine")
        await canvas.idle()
        let letter = OfficeFixtures.template("letter")
        try FileManager.default.removeItem(at: model.session.url)
        try FileManager.default.copyItem(at: letter, to: model.session.url)
        try FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(60)], ofItemAtPath: model.session.url.path)
        model.checkForExternalChange()
        XCTAssertEqual(model.session.state, .conflict)
        XCTAssertFalse(model.close())
        model.takeTheirs()
        XCTAssertEqual(model.session.state, .saved)
        await canvas.idle()
        let shown = try await canvas.text()
        let theirs = try await text(of: letter)
        XCTAssertEqual(shown, theirs)
        XCTAssertFalse(shown.contains("mine"))
    }

    func testFindAndReplaceRunOnWordCraft() async throws {
        let (model, canvas) = try await open()
        canvas.insert("one two one")
        await canvas.idle()
        model.findQuery = "one"
        model.findNext()
        await canvas.idle()
        XCTAssertEqual(model.findStatus, "1 of 2")
        XCTAssertFalse(canvas.isCollapsed, "the match is selected")
        model.replaceCurrent(with: "1")
        await canvas.idle()
        let once = try await canvas.text()
        XCTAssertEqual(once, "1 two one")
        model.replaceAll(with: "1")
        await canvas.idle()
        let all = try await canvas.text()
        XCTAssertEqual(all, "1 two 1")
        XCTAssertTrue(canvas.canUndo)
    }

    func testTheTableTabFollowsWordCraftsCaretIntoATable() async throws {
        let (model, canvas) = try await open()
        XCTAssertFalse(model.tableTabAvailable)
        model.insertTable(rows: 2, columns: 2)
        await canvas.idle()
        XCTAssertTrue(model.tableTabAvailable, "the caret is in the new table's first cell")
        XCTAssertTrue(model.canRun(.insertRowBelow))
        model.run(.insertRowBelow)
        await canvas.idle()
        let rows = try await canvas.queued { engine -> Int in
            let blocks = ((try (try await engine.inspect()).json() as? [String: Any])?["document"] as? [String: Any])?["blocks"] as? [[String: Any]]
            return blocks?.first { $0["type"] as? String == "table" }?["rows"] as? Int ?? -1
        }
        XCTAssertEqual(rows, 3)
        model.run(.deleteTable)
        await canvas.idle()
        XCTAssertFalse(model.tableTabAvailable)
    }

    func testVoiceOverReadsParagraphsAndHeadings() async throws {
        let (_, canvas) = try await open()
        canvas.insert("Title\nBody text")
        await canvas.idle()
        canvas.select(anchor: DocsPos(path: [0], off: 0), focus: DocsPos(path: [0], off: 0))
        canvas.applyStyle("Heading1")
        canvas.wantsParagraphs = true
        await canvas.idle()
        XCTAssertEqual(canvas.paragraphs.map(\.text), ["Title", "Body text"])
        XCTAssertEqual(canvas.paragraphs.map(\.heading), [1, nil])
        // Review I-7: a long paragraph is read line by line, its lines together are its text.
        canvas.select(anchor: DocsPos(path: [1], off: 9), focus: DocsPos(path: [1], off: 9))
        canvas.insert("\n" + String(repeating: "Several words wrap across the lines here. ", count: 10))
        await canvas.idle()
        let long = try XCTUnwrap(canvas.paragraphs.last)
        XCTAssertGreaterThan(long.lines.count, 2)
        XCTAssertEqual(long.lines.map(\.text).joined(), long.text)
        XCTAssertEqual(long.lines.first?.start, 0)
        XCTAssertEqual(long.lines.last?.end, long.text.utf8.count)
        XCTAssertEqual(canvas.paragraphs.first?.lines.count, 1)
    }

    func testMakeLargerAndSmallerStopAtTheirLimits() async throws {
        let (_, canvas) = try await open()
        let view = DocsCanvasView(session: canvas)
        view.frame = CGRect(x: 0, y: 0, width: 390, height: 700)
        XCTAssertTrue(view.scale(by: 1.25))
        XCTAssertEqual(view.userScale, 1.25, accuracy: 0.001)
        var steps = 0
        while view.scale(by: 1.25) { steps += 1 }
        XCTAssertEqual(view.userScale, 3, accuracy: 0.001, "3x at most")
        while view.scale(by: 0.8) { steps += 1 }
        XCTAssertEqual(view.userScale, 0.5, accuracy: 0.001, "0.5x at least")
        XCTAssertGreaterThan(steps, 0)
    }

    // MARK: Pinch to zoom

    /// Waits (at most `seconds`) for `condition`, letting the canvas's tile tasks (main-actor tasks) land.
    private func eventually(_ seconds: TimeInterval = 10, _ condition: () -> Bool) async -> Bool {
        let deadline = Date().addingTimeInterval(seconds)
        while Date() < deadline {
            if condition() { return true }
            try? await Task.sleep(nanoseconds: 50_000_000)
        }
        return condition()
    }

    func testZoomedToTwiceTheFitATapPlacesTheCaretWhereTheWordIsDrawnAndTypingGoesThere() async throws {
        let (model, canvas) = try await open()
        canvas.insert("Alpha beta gamma delta")
        await canvas.idle()
        let (window, view) = WordCraftTestEditor.showCanvas(model, size: CGSize(width: 390, height: 700))
        defer { window.isHidden = true }
        XCTAssertTrue(view.becomeFirstResponder())
        let drawn = await eventually { view.cachedTileCount.current > 0 }
        XCTAssertTrue(drawn, "the fit's tiles are drawn")
        let fitPixels = view.tilePixelScale
        let fitZoom = view.pageZoom
        // Where WordCraft puts "gamma" (byte 11), in page points.
        canvas.select(anchor: DocsPos(path: [0], off: 11), focus: DocsPos(path: [0], off: 11))
        await canvas.idle()
        let gamma = try XCTUnwrap(canvas.focusCaret)
        canvas.select(anchor: DocsPos(path: [0], off: 0), focus: DocsPos(path: [0], off: 0))
        await canvas.idle()

        view.zoom(to: 2, at: view.viewPoint(CGPoint(x: gamma.x, y: gamma.top), page: gamma.page))
        XCTAssertEqual(view.userScale, 2, accuracy: 0.001)
        XCTAssertEqual(canvas.zoom, 2, accuracy: 0.001, "the session keeps the zoom while the document is open")
        XCTAssertEqual(view.pageZoom, 2 * fitZoom, accuracy: 0.0001)
        XCTAssertGreaterThan(view.contentSize.width, view.bounds.width, "zoomed in, the page scrolls sideways")
        // The tiles are drawn again, sharp, at twice the pixels per point; the stretched ones go once they're covered.
        XCTAssertEqual(view.tilePixelScale, 2 * fitPixels, accuracy: 0.001)
        let redrawn = await eventually { view.cachedTileCount.current > 0 && view.cachedTileCount.previous == 0 }
        XCTAssertTrue(redrawn, "\(view.cachedTileCount)")

        // A tap where 2x draws "gamma"'s first letter puts the caret before it; the caret is drawn twice as tall.
        view.tap(at: view.viewPoint(CGPoint(x: gamma.x + 1, y: gamma.top + gamma.height / 2), page: gamma.page))
        await canvas.idle()
        XCTAssertEqual(canvas.focus, DocsPos(path: [0], off: 11))
        let caret = view.caretRect(for: view.endOfDocument)
        XCTAssertEqual(caret.height, gamma.height * view.pageZoom, accuracy: 0.5)
        view.insertText("Zoomed ")
        await canvas.idle()
        let typed = try await canvas.text()
        XCTAssertEqual(typed, "Alpha beta Zoomed gamma delta")

        // A canvas made again for the document (a layout change) starts at its zoom; the two-finger double tap's fit
        // brings it back, with no sideways scroll.
        XCTAssertEqual(DocsCanvasView(session: canvas).userScale, 2, accuracy: 0.001)
        view.zoom(to: DocsZoom.fit, at: CGPoint(x: view.contentOffset.x + 100, y: view.contentOffset.y + 100))
        XCTAssertEqual(view.userScale, 1, accuracy: 0.001)
        XCTAssertEqual(canvas.zoom, 1, accuracy: 0.001)
        XCTAssertEqual(view.contentOffset.x, -view.adjustedContentInset.left, accuracy: 0.5)
        XCTAssertEqual(view.tilePixelScale, fitPixels, accuracy: 0.001)
    }

    func testDarkModeDrawsTheBlankPageDark() async throws {
        let (_, canvas) = try await open()
        func corner() async throws -> UInt8 {
            try await canvas.queued { engine in try await engine.raster(page: 0, x: 0, y: 0, width: 20, height: 20, scale: 1).pixels.first ?? 0 }
        }
        let light = try await corner()
        canvas.setDark(true)
        await canvas.idle()
        let dark = try await corner()
        XCTAssertGreaterThan(light, 200)
        XCTAssertLessThan(dark, 80)
    }

    // MARK: Clipboard (review C-1)

    private func inspected(_ canvas: DocsCanvasSession) async throws -> String {
        try await canvas.queued { engine in String(decoding: try await engine.inspect().bytes, as: UTF8.self) }
    }

    func testCopyCutAndPasteRunOnWordCraftsClipboard() async throws {
        let (model, canvas) = try await open()
        canvas.insert("Alpha beta")
        await canvas.idle()
        canvas.select(anchor: DocsPos(path: [0], off: 0), focus: DocsPos(path: [0], off: 5))
        await canvas.idle()
        let copied = try await canvas.copySelection()
        XCTAssertEqual(copied, "Alpha")
        let caretCopy = try await { () async throws -> String? in
            canvas.select(anchor: DocsPos(path: [0], off: 3), focus: DocsPos(path: [0], off: 3))
            await canvas.idle()
            return try await canvas.copySelection()
        }()
        XCTAssertNil(caretCopy, "a caret copies nothing")

        canvas.select(anchor: DocsPos(path: [0], off: 10), focus: DocsPos(path: [0], off: 10))
        canvas.paste(.init(text: " gamma"))
        await canvas.idle()
        let pasted = try await canvas.text()
        XCTAssertEqual(pasted, "Alpha beta gamma")

        canvas.select(anchor: DocsPos(path: [0], off: 0), focus: DocsPos(path: [0], off: 6))
        await canvas.idle()
        let cut = try await canvas.cutSelection()
        XCTAssertEqual(cut, "Alpha ")
        let afterCut = try await canvas.text()
        XCTAssertEqual(afterCut, "beta gamma")
        XCTAssertEqual(model.session.state, .dirty, "a cut is an edit the session saves")

        // Rich text from another app keeps its formatting (WordCraft's HTML import).
        canvas.select(anchor: DocsPos(path: [0], off: 10), focus: DocsPos(path: [0], off: 10))
        canvas.paste(.init(html: "<p><b>Bold</b> words</p>", text: "Bold words"))
        await canvas.idle()
        let rich = try await canvas.text()
        XCTAssertTrue(rich.contains("Bold words"), rich)
        let json = try await inspected(canvas)
        XCTAssertTrue(json.contains("\"bold\":true"), "the pasted bold run is bold")
        XCTAssertTrue(canvas.canUndo)
    }

    /// The responder's standard actions, which the edit menu and a hardware keyboard's ⌘C, ⌘X and ⌘V call.
    func testTheCanvasAnswersTheStandardEditActions() async throws {
        let (_, canvas) = try await open()
        let view = DocsCanvasView(session: canvas)
        canvas.insert("Copy me")
        await canvas.idle()
        XCTAssertFalse(view.canPerformAction(#selector(UIResponderStandardEditActions.copy(_:)), withSender: nil), "a caret copies nothing")
        canvas.select(anchor: DocsPos(path: [0], off: 0), focus: DocsPos(path: [0], off: 4))
        await canvas.idle()
        XCTAssertTrue(view.canPerformAction(#selector(UIResponderStandardEditActions.copy(_:)), withSender: nil))
        XCTAssertTrue(view.canPerformAction(#selector(UIResponderStandardEditActions.cut(_:)), withSender: nil))
        let saved = UIPasteboard.general.items
        defer { UIPasteboard.general.items = saved }
        UIPasteboard.general.string = " pasted"
        XCTAssertTrue(view.canPerformAction(#selector(UIResponderStandardEditActions.paste(_:)), withSender: nil))
        canvas.select(anchor: DocsPos(path: [0], off: 7), focus: DocsPos(path: [0], off: 7))
        await canvas.idle()
        view.paste(nil)
        await canvas.idle()
        let text = try await canvas.text()
        XCTAssertEqual(text, "Copy me pasted")
    }

    // MARK: Per-keystroke work on a long document (review I-4)

    /// Typing on a 50-page document: each keystroke's read is folded into the burst's one read, so a burst of 20
    /// keystrokes takes about one read, not 20. Logs the timings for the report.
    func testTypingOnAFiftyPageDocumentReadsOncePerBurst() async throws {
        let (_, canvas) = try await open()
        let paragraph = String(repeating: "A line of ordinary text that wraps across the page column. ", count: 4)
        try await canvas.queued { engine in
            _ = try await engine.setMarkdown(Array(repeating: paragraph, count: 600).joined(separator: "\n\n"), revision: 1)
        }
        canvas.reload(name: "long.docx", data: try await canvas.queued { try await $0.save(as: "docx").bytes })
        await canvas.idle()
        XCTAssertGreaterThanOrEqual(canvas.pages.count, 50)
        canvas.select(anchor: DocsPos(path: [0], off: 0), focus: DocsPos(path: [0], off: 0))
        await canvas.idle()
        let one = Date()
        canvas.insert("x")
        await canvas.idle()
        let single = Date().timeIntervalSince(one)
        let burst = Date()
        for _ in 0..<20 { canvas.insert("y") }
        await canvas.idle()
        let twenty = Date().timeIntervalSince(burst)
        print("metric fifty-pages one-keystroke \(Int(single * 1000)) ms, twenty-keystroke-burst \(Int(twenty * 1000)) ms, pages \(canvas.pages.count)")
        let text = try await canvas.text()
        XCTAssertTrue(text.hasPrefix("xyyyyyyyyyyyyyyyyyyyyA line"), String(text.prefix(40)))
        XCTAssertLessThan(twenty, single * 12, "a burst isn't one full read per keystroke")
    }

    // MARK: Share and Document Info (review C-2)

    func testShareAndInfoReadWhatWordCraftShows() async throws {
        let (model, canvas) = try await open()
        canvas.insert("Shared words here\nSecond paragraph")
        // No idle: the exports wait for WordCraft's queue themselves.
        let exported = await model.exportMarkdown()
        let markdown = try XCTUnwrap(exported)
        let md = try String(contentsOf: markdown, encoding: .utf8)
        XCTAssertTrue(md.contains("Shared words here"), md)
        XCTAssertTrue(md.contains("Second paragraph"), md)
        XCTAssertEqual(markdown.pathExtension, "md")

        let pdfURL = await model.exportPDF()
        let pdf = try XCTUnwrap(pdfURL)
        let document = try XCTUnwrap(PDFDocument(url: pdf))
        XCTAssertTrue(document.string?.contains("Shared words here") == true, document.string ?? "")

        canvas.insert(" more")
        let docxURL = await model.exportDocx()
        let docx = try XCTUnwrap(docxURL)
        let shared = try await text(of: docx)
        XCTAssertEqual(shared, "Shared words here\nSecond paragraph more", "the copy has the last keystrokes")

        let info = model.documentInfo()
        XCTAssertEqual(info.words, 6)
        XCTAssertEqual(info.paragraphs, 2)
        XCTAssertEqual(info.characters, "Shared words hereSecond paragraph more".count)
    }

    // MARK: Opening, and errors shown (review I-1, I-3)

    private func plainDocument() throws -> URL {
        let url = root.appendingPathComponent("Plain.docx")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: OfficeFixtures.fixture("01-plain.docx"), to: url)
        return url
    }

    func testAFileOpensInTheEditorAndSavesThroughWordCraft() async throws {
        let url = try plainDocument()
        let model = try await DocsEditorSetup.open(url, scheduler: scheduler)
        let canvas = try XCTUnwrap(model.wordcraft)
        let text = try await canvas.text()
        XCTAssertTrue(text.contains("Hello, world."), text)
        XCTAssertEqual(model.session.state, .saved)
        canvas.insert("Edited ")
        await canvas.idle()
        XCTAssertTrue(model.close())
        let saved = try await self.text(of: url)
        XCTAssertTrue(saved.hasPrefix("Edited Hello, world."), saved)
    }

    func testAFileWordCraftRefusesOpensReadOnly() async throws {
        let url = root.appendingPathComponent("Broken.docx")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try Data("not a document".utf8).write(to: url)
        do {
            _ = try await DocsEditorSetup.open(url, scheduler: scheduler)
            XCTFail("a file WordCraft refuses isn't opened for editing")
        } catch {
            XCTAssertFalse(error.localizedDescription.isEmpty)
        }
        XCTAssertNil(OfficeOpenDocuments.model(for: url), "nothing stays registered for the agent")
    }

    func testAFailedWordCraftSaveShowsAsAFailureAndDoneWaits() async throws {
        let (model, canvas) = try await open()
        canvas.insert("Typed")
        await canvas.idle()
        canvas.onSaveFailed?("The disk is full.")
        XCTAssertEqual(model.session.state, .failed("The disk is full."), "never 'Saved'")
    }

    // MARK: Agent edits and typing (review I-2)

    func testTypingDuringAnAgentEditIsNeitherLostNorAConflict() async throws {
        let (model, canvas) = try await open()
        canvas.insert("Start")
        await canvas.idle()
        XCTAssertTrue(model.saveNow())
        let workspace = root.deletingLastPathComponent().appendingPathComponent("workspace")
        try FileManager.default.createDirectory(at: workspace, withIntermediateDirectories: true)
        try "Appended by Senko".write(to: workspace.appendingPathComponent("a.md"), atomically: true, encoding: .utf8)
        let env = DocsEnvironment(
            documentsDir: root,
            template: { name in try Data(contentsOf: OfficeFixtures.template(name)) },
            readInput: { path in try? String(contentsOf: workspace.appendingPathComponent((path as NSString).lastPathComponent), encoding: .utf8) },
            resolveOutput: { _ in nil },
            openDocument: { url in url.lastPathComponent == model.session.url.lastPathComponent ? model : nil },
            showInEditor: { _ in .shown },
            openCore: { name, file in try await DocsEngineCore.open(name: name, file: file) })

        // The user types while the agent's append runs: each keystroke waits for the edit, none is refused.
        async let appended = DocsCommand.run(["append", "Doc", "--markdown=/var/senko/workspace/a.md"], env: env)
        for word in [" one", " two", " three"] {
            canvas.insert(word)
            await Task.yield()
        }
        let result = await appended
        XCTAssertEqual(result.exit, 0, result.message ?? "")
        await canvas.idle()
        let text = try await canvas.text()
        XCTAssertTrue(text.contains("one two three"), text)
        XCTAssertTrue(text.contains("Appended by Senko"), text)
        XCTAssertNil(canvas.failure, "no call met the pending edit")
        XCTAssertNotEqual(model.session.state, .conflict)
        XCTAssertTrue(model.close(), "the typing after the edit saves over the agent's file without a conflict")
        let saved = try await self.text(of: model.session.url)
        XCTAssertTrue(saved.contains("one two three") && saved.contains("Appended by Senko"), saved)
    }

    // MARK: Pictures (review I-9)

    func testATapSelectsAPictureForAltTextReplaceAndDelete() async throws {
        let url = try store.create(title: "Picture", template: Data(contentsOf: OfficeFixtures.fixture("08-image.docx")))
        let model = OfficeEditorModel(url: url, store: store, scheduler: scheduler)
        try DocsEditorSetup.attach(model)
        let canvas = try XCTUnwrap(model.wordcraft)
        await canvas.idle()
        // Find the picture: tap down page 0 until one is selected.
        var tapped: CGPoint?
        search: for y in stride(from: 72.0, to: 720.0, by: 12.0) {
            for x in stride(from: 90.0, to: 520.0, by: 40.0) {
                canvas.tap(page: 0, at: CGPoint(x: x, y: y))
                await canvas.idle()
                if canvas.selectedPicture != nil { tapped = CGPoint(x: x, y: y); break search }
            }
        }
        _ = try XCTUnwrap(tapped, "a tap on the fixture's picture selects it")
        XCTAssertFalse(canvas.isCollapsed, "the picture is the selection")
        // The resize handle's drag ends in WordCraft's picture.size, proportions kept.
        let before = try XCTUnwrap(canvas.selectedPicture?.frame)
        canvas.resizeSelectedPicture(toWidth: 100)
        await canvas.idle()
        let after = try XCTUnwrap(canvas.selectedPicture?.frame, "still selected after the resize")
        XCTAssertEqual(after.width, 100, accuracy: 1)
        XCTAssertEqual(after.height / after.width, before.height / before.width, accuracy: 0.02)
        let center = CGPoint(x: after.midX, y: after.midY)

        model.setAltText("Hills at dawn")
        await canvas.idle()
        canvas.tap(page: 0, at: CGPoint(x: 560, y: 760))
        await canvas.idle()
        XCTAssertNil(canvas.selectedPicture, "a tap elsewhere ends the picture selection")
        canvas.tap(page: 0, at: center)
        await canvas.idle()
        XCTAssertEqual(canvas.selectedPicture?.alt, "Hills at dawn")
        XCTAssertEqual(model.altText(), "Hills at dawn")

        canvas.backspace()
        await canvas.idle()
        canvas.tap(page: 0, at: center)
        await canvas.idle()
        XCTAssertNil(canvas.selectedPicture, "Delete took the picture out")
        XCTAssertTrue(canvas.canUndo)
    }
}
