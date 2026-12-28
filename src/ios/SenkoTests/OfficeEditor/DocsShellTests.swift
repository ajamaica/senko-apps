import SwiftUI
import XCTest
@testable import Senko

/// Docs in the Office app shell: what it puts in the shell's slots (the tool groups, the Document menu, the title), the
/// commands that came with the menu (Copy, Zoom, a rename that waits for Senko), and the editor hosted on the shell.
@MainActor
final class DocsShellTests: XCTestCase {
    private var hosting: SlidesHosting!
    private var store: DocumentStore!
    private var models: [OfficeEditorModel] = []
    private var keyboard: PostedKeyboard?

    override func setUp() async throws {
        try requireEnglishStrings()
        hosting = SlidesHosting()
        OfficeHardwareKeyboard.testValue = false
        try FileManager.default.createDirectory(at: OfficeEnvironment.documentsURL, withIntermediateDirectories: true)
        store = DocumentStore(root: OfficeEnvironment.documentsURL)
    }

    override func tearDown() async throws {
        keyboard = nil
        OfficeHardwareKeyboard.testValue = nil
        for model in models {
            model.dropAsk()
            OfficeOpenDocuments.unregister(model)
            model.wordcraft?.close()
        }
        models = []
        await hosting.tearDown()
    }

    private func open(_ markdown: String = "One\n\nTwo two", title: String = "Doc") async throws -> OfficeEditorModel {
        let model = try await WordCraftTestEditor.open(markdown, title: title, store: store)
        models.append(model)
        return model
    }

    private func menu(_ model: OfficeEditorModel, pageMode: Bool = false, share: @escaping () -> Void = {},
                      exportPDF: @escaping () -> Void = {}, exportMarkdown: @escaping () -> Void = {},
                      print: @escaping () -> Void = {}) -> ShellMenu {
        model.shellMenu(pageMode: pageMode, share: share, exportPDF: exportPDF, exportMarkdown: exportMarkdown, print: print)
    }

    private func type(_ text: String, in model: OfficeEditorModel) async throws {
        try await WordCraftTestEditor.select(model, block: 0, from: 0, to: 0)
        let canvas = try XCTUnwrap(model.wordcraft)
        canvas.insert(text)
        await canvas.idle()
    }

    /// Waits (up to 10 s) until `done` holds.
    private func waitUntil(_ what: String, _ done: () -> Bool) async throws {
        let deadline = Date().addingTimeInterval(10)
        while !done(), Date() < deadline { try await Task.sleep(for: .milliseconds(20)) }
        XCTAssertTrue(done(), what)
    }

    // MARK: The slots

    func testTheDockHasTheFourGroups() {
        XCTAssertEqual(OfficeEditorModel.shellGroups.map(\.id), ["format", "insert", "styles", "review"])
    }

    func testTheTitleShowsTheNameAndTheSaveState() async throws {
        let model = try await open()
        XCTAssertEqual(model.shellDocument, ShellDocument(app: .docs, name: "Doc", state: "Saved"))
        try await type("New ", in: model)
        XCTAssertEqual(model.shellDocument.state, "Editing…")
        XCTAssertFalse(model.shellDocument.stateIsError)
        model.session.externalSaveFailed("Full")
        XCTAssertEqual(model.shellDocument.state, "Not saved")
        XCTAssertTrue(model.shellDocument.stateIsError)
    }

    func testTheDocumentMenuHoldsEveryCommandOfTheOldMoreAndShareMenus() async throws {
        let model = try await open()
        var ran: [String] = []
        let menu = menu(model, share: { ran.append("word") }, exportPDF: { ran.append("pdf") },
                        exportMarkdown: { ran.append("markdown") }, print: { ran.append("print") })
        XCTAssertEqual(menu.tiles, [.share, .export, .print, .copy])
        XCTAssertEqual(menu.sections, [.name, .actions, .view, .document])
        XCTAssertEqual(menu.view.map(\.id), ["readingView", "outline"])
        XCTAssertNotNil(menu.find)
        XCTAssertNil(menu.preferences)
        XCTAssertNil(menu.about)
        menu.share?()
        menu.export.forEach { $0.action() }
        menu.print?()
        XCTAssertEqual(ran, ["word", "pdf", "markdown", "print"])
        menu.delete?()
        XCTAssertTrue(model.confirmingDelete, "Delete asks first")
    }

    /// Info in the menu: Document Info's five lines, counted again a moment after the text changes.
    func testInfoCountsTheText() async throws {
        let model = try await open()
        func values() -> [String] { Array((menu(model).info?() ?? []).prefix(3).map(\.value)) }
        XCTAssertEqual(menu(model).info?().count, 5, "words, characters, paragraphs, modified, size")
        try await waitUntil("the first count") { values() == ["3", "10", "2"] }
        XCTAssertTrue(try XCTUnwrap(menu(model).info)().allSatisfy { !$0.value.isEmpty })
        try await type("New ", in: model)
        try await waitUntil("counted again") { values() == ["4", "14", "2"] }
    }

    // MARK: View

    func testZoomIsInTheMenuInThePageViewOnly() async throws {
        let model = try await open()
        XCTAssertNil(menu(model, pageMode: false).zoom)
        XCTAssertEqual(menu(model, pageMode: true).zoom?.percent, 100, "the automatic fit")
    }

    /// The user's zoom stays through a canvas made again for the document, and goes with the document.
    func testAZoomTheUserSetStaysUntilTheDocumentCloses() async throws {
        let model = try await open()
        func zoom() throws -> ShellZoom { try XCTUnwrap(menu(model, pageMode: true).zoom) }
        let (window, canvas) = WordCraftTestEditor.showCanvas(model)
        let fit = canvas.pageZoom
        try zoom().zoomIn()
        try zoom().zoomIn()
        XCTAssertEqual(try zoom().percent, 120)
        XCTAssertEqual(canvas.pageZoom, 1.2 * fit, accuracy: 0.001, "the page is drawn larger")
        window.frame.size.width = 1000
        window.isHidden = true
        let (again, second) = WordCraftTestEditor.showCanvas(model)
        defer { again.isHidden = true }
        XCTAssertEqual(try zoom().percent, 120, "a new canvas for the same document keeps it")
        XCTAssertEqual(second.pageZoom, 1.2 * fit, accuracy: 0.001)
        for _ in 0..<3 { try zoom().zoomOut() }
        XCTAssertEqual(try zoom().percent, 90)
        model.setUserZoom(DocsPageGeometry.maxUserScale)
        XCTAssertFalse(try zoom().canZoomIn)
        model.setUserZoom(DocsPageGeometry.minUserScale)
        XCTAssertFalse(try zoom().canZoomOut)

        XCTAssertTrue(model.close())
        let reopened = try await WordCraftTestEditor.open(model.session.url, store: store)
        models.append(reopened)
        XCTAssertEqual(menu(reopened, pageMode: true).zoom?.percent, 100, "the next open starts from the fit")
    }

    func testReadingViewAndOutlineToggleFromTheMenu() async throws {
        let model = try await open("# Title\n\nText")
        func row(_ id: String) throws -> ShellMenuRow { try XCTUnwrap(menu(model).view.first { $0.id == id }) }
        XCTAssertEqual(try row("readingView").isOn, false)
        XCTAssertEqual(try row("outline").isOn, false)
        XCTAssertTrue(OfficeFormatControls.groups(.view, model: model).joined().isEmpty, "nothing to set in the page's own view")
        try row("outline").action()
        try await waitUntil("the outline") { (try? row("outline").isOn) == true }
        let tools = OfficeFormatControls.groups(.view, model: model).joined()
        XCTAssertTrue(tools.contains(.tool("promote")), "the outline's own tools")
        XCTAssertFalse(tools.contains(.tool("outline")) || tools.contains(.tool("reading")), "the switches are only in the menu")
        try row("outline").action()
        try await waitUntil("the page again") { (try? row("outline").isOn) == false }
        try row("readingView").action()
        try await waitUntil("the reading view") { (try? row("readingView").isOn) == true }
        try row("readingView").action()
        try await waitUntil("the page again") { (try? row("readingView").isOn) == false }
    }

    // MARK: The file

    func testCopyDuplicatesTheSavedFileAndStaysInTheOriginal() async throws {
        let model = try await open()
        let original = model.session.url
        try await type("Kept ", in: model)
        let made = await model.duplicateDocument()
        let copy = try XCTUnwrap(made)
        XCTAssertEqual(copy.lastPathComponent, "Doc copy.docx")
        XCTAssertEqual(model.session.url, original)
        XCTAssertEqual(SenkoPassingNote.currentText, "Saved a copy: Doc copy")
        let engine = try await DocsEngine(name: copy.lastPathComponent, file: Data(contentsOf: copy))
        let markdown = try await engine.markdown()
        try await engine.close()
        XCTAssertTrue(markdown.contains("Kept One"), markdown)
    }

    func testACopyThatCannotBeSavedSpeaksOfCopying() async throws {
        let model = try await open()
        try await type("Mine ", in: model)
        try Data("Theirs".utf8).write(to: model.session.url)
        try FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(60)], ofItemAtPath: model.session.url.path)
        model.checkForExternalChange()
        XCTAssertEqual(model.session.state, .conflict)
        let copy = await model.duplicateDocument()
        XCTAssertNil(copy)
        XCTAssertEqual(model.errorMessage, "Save or resolve the changes before copying.")
        let shared = await model.exportDocx()
        XCTAssertNil(shared)
        XCTAssertEqual(model.errorMessage, "Save or resolve the changes before sharing.")
    }

    func testRenameMovesTheFile() async throws {
        let model = try await open()
        menu(model).rename("Letter")
        XCTAssertEqual(model.title, "Letter")
        XCTAssertTrue(FileManager.default.fileExists(atPath: model.session.url.path))
    }

    /// The menu is still up when Return renames, so a name that can't be used is said in a note, not in an alert under it.
    func testARenameThatFailsSaysSo() async throws {
        let model = try await open()
        try FileManager.default.removeItem(at: model.session.url)
        menu(model).rename("Letter")
        XCTAssertEqual(model.title, "Doc")
        XCTAssertNil(model.errorMessage)
        XCTAssertFalse(try XCTUnwrap(SenkoPassingNote.currentText).isEmpty)
    }

    /// The PDF the menu exports and prints.
    func testThePDFCanBePrinted() async throws {
        let model = try await open()
        let made = await model.makePDF()
        XCTAssertNil(OfficePrint.problem(try XCTUnwrap(made)))
    }

    // MARK: While Ask Senko holds the document

    func testDeleteAndCopySayThatSenkoIsWorking() async throws {
        let model = try await open()
        XCTAssertTrue(model.holdForAsk(self))
        menu(model).delete?()
        XCTAssertFalse(model.confirmingDelete)
        XCTAssertEqual(SenkoPassingNote.currentText, OfficeEditorModel.askBusyMessage)
        SenkoPassingNote.show("Other", systemImage: "info.circle")
        let copy = await model.duplicateDocument()
        XCTAssertNil(copy)
        XCTAssertEqual(SenkoPassingNote.currentText, OfficeEditorModel.askBusyMessage)
        model.releaseAsk(self)
    }

    /// The views change nothing in the document, so they still switch.
    func testTheViewsSwitchWhileSenkoWorks() async throws {
        let model = try await open()
        XCTAssertTrue(model.holdForAsk(self))
        try XCTUnwrap(menu(model).view.first { $0.id == "readingView" }).action()
        try await waitUntil("the reading view") { menu(model).view.first { $0.id == "readingView" }?.isOn == true }
        model.releaseAsk(self)
    }

    /// A name typed meanwhile is kept: the title shows it, and the file takes it when Senko is done.
    func testARenameWaitsForSenko() async throws {
        let model = try await open()
        XCTAssertTrue(model.holdForAsk(self))
        menu(model).rename("Letter")
        XCTAssertEqual(model.title, "Doc", "the file keeps its name meanwhile")
        XCTAssertEqual(model.shellDocument.name, "Letter", "the name isn't lost")
        XCTAssertEqual(SenkoPassingNote.currentText, "Senko is changing this document. It will be renamed when it's done.")
        model.releaseAsk(self)
        XCTAssertEqual(model.title, "Letter")
        XCTAssertEqual(model.shellDocument.name, "Letter")
        XCTAssertNil(model.heldRename)
        XCTAssertTrue(FileManager.default.fileExists(atPath: model.session.url.path))
    }

    /// Typing the file's own name again takes the waiting name back.
    func testTheOldNameCancelsAWaitingRename() async throws {
        let model = try await open()
        XCTAssertTrue(model.holdForAsk(self))
        menu(model).rename("Letter")
        menu(model).rename("Doc")
        XCTAssertNil(model.heldRename)
        model.releaseAsk(self)
        XCTAssertEqual(model.title, "Doc")
    }

    func testClosingAppliesAWaitingRename() async throws {
        let model = try await open()
        XCTAssertTrue(model.holdForAsk(self))
        menu(model).rename("Letter")
        let closed = await model.closeStoppingAsk(bound: .milliseconds(50))
        // Nobody's host holds it, so the hold is let go as an orphan's.
        XCTAssertTrue(closed)
        XCTAssertEqual(model.title, "Letter")
        XCTAssertTrue(FileManager.default.fileExists(atPath: model.session.url.path))
    }

    /// "Open in new window" reads the file before the editor closes: a waiting rename goes first, so closing doesn't move it.
    func testAWaitingRenameGoesBeforeTheNewWindowsFile() async throws {
        let model = try await open()
        model.askStopBound = .milliseconds(50)
        XCTAssertTrue(model.holdForAsk(self))
        menu(model).rename("Letter")
        let file = await model.fileForNewWindow()
        XCTAssertEqual(file?.deletingPathExtension().lastPathComponent, "Letter")
        let closed = await model.closeStoppingAsk()
        XCTAssertTrue(closed)
        XCTAssertEqual(model.session.url, file)
        XCTAssertTrue(FileManager.default.fileExists(atPath: try XCTUnwrap(file).path))
    }

    /// A name that waited can't be used while the file is in conflict: it stays, and goes in once the conflict is answered.
    func testAWaitingRenameStaysThroughAConflict() async throws {
        let model = try await open()
        XCTAssertTrue(model.holdForAsk(self))
        menu(model).rename("Letter")
        try await type("Mine ", in: model)
        model.session.externalEdit(try Data(contentsOf: model.session.url))
        try FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(60)], ofItemAtPath: model.session.url.path)
        model.releaseAsk(self)
        XCTAssertEqual(model.session.state, .conflict)
        XCTAssertEqual(model.title, "Doc")
        XCTAssertEqual(model.shellDocument.name, "Letter")
        model.keepMine()
        XCTAssertEqual(model.title, "Letter")
        XCTAssertEqual(model.session.state, .saved)
    }

    // MARK: The keyboard bar

    /// Docs' formatting buttons lead; the shell's cluster trails: Hide Keyboard, after what the rail has no room for.
    func testTheKeyboardBarEndsWithTheShellsCluster() async throws {
        let model = try await open()
        let bar = model.keyboardBar
        func trailing() -> [String?] { bar.clusterButtons.map(\.accessibilityIdentifier) }
        XCTAssertEqual(bar.formattingRow.arrangedSubviews.map(\.accessibilityIdentifier),
                       ["office.editor.bold", "office.editor.italic", "office.editor.underline", "office.editor.strike", "office.editor.bullets"])
        XCTAssertEqual(trailing(), ["office.keyboard.hide"])
        bar.dropped = [.undo, .redo, .ask]
        XCTAssertEqual(trailing(), ["office.keyboard.ask", "office.keyboard.undo", "office.keyboard.redo", "office.keyboard.hide"])
        XCTAssertEqual(bar.clusterButtons.first { $0.accessibilityIdentifier == "office.keyboard.undo" }?.isEnabled, false)
        try await type("New ", in: model)
        XCTAssertEqual(bar.clusterButtons.first { $0.accessibilityIdentifier == "office.keyboard.undo" }?.isEnabled, true, "there is something to undo now")
        XCTAssertTrue(model.holdForAsk(self))
        XCTAssertEqual(bar.clusterButtons.first { $0.accessibilityIdentifier == "office.keyboard.undo" }?.isEnabled, false, "Undo waits for Senko")
        model.releaseAsk(self)
        bar.dropped = []
        XCTAssertEqual(trailing(), ["office.keyboard.hide"])
    }

    // MARK: The editor on the shell

    /// The real editor in a window; `rail`: iPhone Duo's outer display, with the tools on the side rail.
    private func host(_ model: OfficeEditorModel, size: CGSize = CGSize(width: 390, height: 844), rail: Bool = false,
                      sizeClass: UserInterfaceSizeClass = .compact) async throws -> UIWindow {
        try await hosting.waitForScene()
        let window = hosting.host(OfficeEditorView(model: model, sideRailOverride: rail, onClose: {})
                                      .environment(\.windowSize, size)
                                      .environment(\.horizontalSizeClass, sizeClass)
                                      .environment(\.verticalSizeClass, sizeClass),
                                  width: size.width, height: size.height, safeArea: false)
        try await wait(window, "the editor") { shows("office.editor.canvas", window) }
        return window
    }

    private func wait(_ window: UIWindow, _ what: String, _ done: () -> Bool) async throws {
        let deadline = Date().addingTimeInterval(20)
        while !done(), Date() < deadline {
            hosting.settle(window, turns: 1)
            try await Task.sleep(for: .milliseconds(20))
        }
        hosting.settle(window, turns: 2)
        XCTAssertTrue(done(), what)
    }

    private func shows(_ id: String, _ window: UIWindow) -> Bool { hosting.element(id, in: window) != nil }

    private func activate(_ id: String, _ window: UIWindow) throws {
        XCTAssertTrue(try XCTUnwrap(hosting.element(id, in: window), id).accessibilityActivate(), id)
    }

    func testThePhoneEditorHasTheShellsBarAndDock() async throws {
        let model = try await open()
        let window = try await host(model)
        for id in ["office.close", "office.title", "office.undo", "office.redo", "office.ask", "office.dock.format", "office.dock.insert",
                   "office.dock.styles", "office.dock.review"] {
            XCTAssertTrue(shows(id, window), id)
        }
        XCTAssertFalse(shows("office.ribbon", window))
        XCTAssertFalse(shows("office.action", window))
        let canvas = try XCTUnwrap(hosting.element("office.editor.canvas", in: window)).accessibilityFrame
        let dock = try XCTUnwrap(hosting.element("office.dock.format", in: window)).accessibilityFrame
        let bar = try XCTUnwrap(hosting.element("office.title", in: window)).accessibilityFrame
        XCTAssertEqual(bar.height, ShellMetrics.bar, accuracy: 1)
        // From the bar's top: the editor's navigation stack keeps off a phone's status bar.
        XCTAssertEqual(canvas.minY - bar.minY, ShellMetrics.bar, accuracy: 1, "the page starts under the bar: no top strip at rest")
        XCTAssertLessThanOrEqual(canvas.maxY, dock.minY + 1)
    }

    func testThePageViewHasTheRibbonAndNoDock() async throws {
        let model = try await open()
        let window = try await host(model, size: CGSize(width: 1000, height: 800), sizeClass: .regular)
        for id in ["office.close", "office.title", "office.undo", "office.redo", "office.ask", "office.ribbon"] {
            XCTAssertTrue(shows(id, window), id)
        }
        XCTAssertFalse(shows("office.dock.format", window))
        hosting.shot(window, "docs-shell-wide")
    }

    /// A regular window too narrow for the page view keeps the phone's chrome: the ribbon follows the page view.
    func testARegularWindowWithoutThePageViewHasTheDock() async throws {
        let model = try await open()
        let window = try await host(model, size: CGSize(width: 640, height: 800), sizeClass: .regular)
        XCTAssertFalse(shows("office.ribbon", window))
        XCTAssertTrue(shows("office.dock.format", window))
    }

    /// Find from the menu: the find bar is the top strip and the dock is down until Done.
    func testFindOpensTheBarUnderTheTitle() async throws {
        let model = try await open()
        let window = try await host(model, rail: true)
        menu(model).find?()
        try await wait(window, "the find bar") { shows("office.find.field", window) }
        try await wait(window, "no dock while the find field is edited") { !shows("office.dock.format", window) }
        XCTAssertTrue(shows("office.find.toggleReplace", window), "Replace is still there")
        try activate("office.find.done", window)
        try await wait(window, "the dock is back") { shows("office.dock.format", window) }
        XCTAssertFalse(model.showingFind)
    }

    /// The find field has no formatting to offer, but the rail's tools the keyboard covers are in a bar over it, as over
    /// the page; Hide Keyboard leaves the find bar up. The replacement field has the bar too.
    func testTheFindFieldsHaveTheKeyboardBar() async throws {
        let model = try await open()
        let window = try await host(model, size: CGSize(width: 466, height: 678), rail: true)
        XCTAssertFalse(shows("office.keyboard.hide", window), "none at rest")
        menu(model).find?()
        try await wait(window, "the keyboard bar") { shows("office.keyboard.hide", window) }
        postKeyboard(CGRect(x: 0, y: 300, width: 466, height: 378))
        try await wait(window, "Ask Senko is in the bar") { shows("office.keyboard.ask", window) }
        XCTAssertFalse(shows("office.ask", window), "and not on the rail")
        try activate("office.keyboard.hide", window)
        hideKeyboard()
        try await wait(window, "the dock is back") { shows("office.dock.format", window) }
        XCTAssertFalse(shows("office.keyboard.hide", window))
        XCTAssertTrue(model.showingFind)
        try activate("office.find.toggleReplace", window)
        model.findQuery = "One"
        func fields(_ view: UIView) -> [UITextField] { (view as? UITextField).map { [$0] } ?? view.subviews.flatMap(fields) }
        func replacement() -> UITextField? { fields(window).first { $0.placeholder == "Replace with" && $0.isEnabled } }
        try await wait(window, "the replacement field") { replacement() != nil }
        XCTAssertTrue(try XCTUnwrap(replacement()).becomeFirstResponder())
        try await wait(window, "the keyboard bar under Replace") { shows("office.keyboard.hide", window) }
    }

    /// With a hardware keyboard the find field has no bar, unless the rail lost a tool: a strip with only Hide Keyboard says
    /// nothing.
    func testAHardwareKeyboardLeavesTheFindFieldNoEmptyBar() async throws {
        OfficeHardwareKeyboard.testValue = true
        let model = try await open()
        let window = try await host(model, size: CGSize(width: 466, height: 678), rail: true)
        menu(model).find?()
        try await wait(window, "the find field is edited") { !shows("office.dock.format", window) }
        XCTAssertFalse(shows("office.keyboard.hide", window))
        postKeyboard(CGRect(x: 0, y: 300, width: 466, height: 378))
        try await wait(window, "Ask Senko is in the bar") { shows("office.keyboard.ask", window) }
        XCTAssertTrue(shows("office.keyboard.hide", window))
        hideKeyboard()
    }

    /// Ask Senko from the find field's bar opens the panel, and the field gives the keyboard up.
    func testAskFromTheFindFieldOpensThePanel() async throws {
        let model = try await open()
        let window = try await host(model, size: CGSize(width: 466, height: 678), rail: true)
        menu(model).find?()
        try await wait(window, "the keyboard bar") { shows("office.keyboard.hide", window) }
        postKeyboard(CGRect(x: 0, y: 300, width: 466, height: 378))
        try await wait(window, "Ask Senko is in the bar") { shows("office.keyboard.ask", window) }
        try activate("office.keyboard.ask", window)
        try await wait(window, "the panel") { model.askOpen }
        try await wait(window, "the find field is done") { !shows("office.keyboard.hide", window) }
        hideKeyboard()
    }

    /// Puts the keyboard at `frame` until `hideKeyboard()`.
    private func postKeyboard(_ frame: CGRect) {
        keyboard = PostedKeyboard(frame: frame)
        // Another comes after it: a 390 by 844 phone's own, which leaves the rail its tools.
        PostedKeyboard.post(CGRect(x: 0, y: 508, width: 390, height: 336))
    }

    private func hideKeyboard() {
        keyboard = nil
        NotificationCenter.default.post(name: UIResponder.keyboardWillHideNotification, object: nil)
    }

    /// The keyboard where a test puts it. A simulator without a hardware keyboard raises its own for the field, some time
    /// later and where its own screen has it: whenever that one moves, the test's comes back.
    @MainActor private final class PostedKeyboard {
        private let frame: CGRect
        private var posting = false
        nonisolated(unsafe) private var observers: [NSObjectProtocol] = []

        init(frame: CGRect) {
            self.frame = frame
            for name in [UIResponder.keyboardWillChangeFrameNotification, UIResponder.keyboardWillHideNotification] {
                observers.append(NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                    MainActor.assumeIsolated { self?.keyboardMoved() }
                })
            }
            show()
        }

        deinit { observers.forEach(NotificationCenter.default.removeObserver) }

        private func keyboardMoved() {
            guard !posting else { return }
            // After every observer of the other keyboard's notification.
            Task { [weak self] in self?.show() }
        }

        private func show() {
            posting = true
            Self.post(frame)
            posting = false
        }

        static func post(_ frame: CGRect) {
            NotificationCenter.default.post(name: UIResponder.keyboardWillChangeFrameNotification, object: nil,
                                            userInfo: [UIResponder.keyboardFrameEndUserInfoKey: NSValue(cgRect: frame)])
        }
    }

    /// The panel switches between the groups, with Layout in Format and Review a group of its own.
    func testThePanelShowsTheOpenGroup() async throws {
        let model = try await open()
        let window = try await host(model)
        try activate("office.dock.format", window)
        try await wait(window, "Format") { shows("office.format.bold", window) }
        XCTAssertFalse(shows("office.format.draft", window), "Ask Senko is only in the bar")
        XCTAssertFalse(shows("office.tool.track", window))
        model.openGroup = "review"
        try await wait(window, "Review") { shows("office.tool.track", window) }
        XCTAssertFalse(shows("office.format.bold", window))
        model.openGroup = "styles"
        try await wait(window, "Styles") { shows("office.format.style.Heading1", window) }
        model.openGroup = "insert"
        try await wait(window, "Insert") { shows("office.insert.photo", window) }
        try activate("office.panel.close", window)
        try await wait(window, "the panel gone") { window.rootViewController?.presentedViewController == nil }
        XCTAssertNil(model.openGroup)
        XCTAssertFalse(model.pageFocused, "nobody was typing: the keyboard stays down")
    }

    /// The panel is a sheet, and so is a tool's form: the panel goes first, then the form shows.
    func testAToolsFormComesAfterThePanel() async throws {
        let model = try await open()
        let window = try await host(model)
        model.openGroup = "insert"
        try await wait(window, "the panel") { shows("office.insert.photo", window) }
        model.formRequest = DocsToolForm(id: "test", title: "Test", fields: [.init(key: "text", label: "Text", kind: .text, value: "")],
                                         steps: { _ in [] })
        try await wait(window, "the form") { shows("office.form.done", window) }
        XCTAssertNil(model.openGroup)
        model.formRequest = nil // as its Cancel does (a hosted window's toolbar takes no activation)
        try await wait(window, "the form gone") { window.rootViewController?.presentedViewController == nil }
    }

    func testAnAlertComesAfterThePanel() async throws {
        let model = try await open()
        let window = try await host(model)
        model.openGroup = "format"
        try await wait(window, "the panel") { shows("office.format.bold", window) }
        model.errorMessage = "Refused"
        try await wait(window, "the alert") { window.rootViewController?.presentedViewController is UIAlertController }
        XCTAssertNil(model.openGroup)
        model.errorMessage = nil
        try await wait(window, "the alert gone") { window.rootViewController?.presentedViewController == nil }
    }

    /// The file changes outside Senko while the Document menu is up: the question comes once the menu has gone, and
    /// Close asks it again.
    func testAConflictUnderTheMenuIsAskedAfterIt() async throws {
        let model = try await open()
        let window = try await host(model)
        try activate("office.title", window)
        try await wait(window, "the menu") { shows("office.menu.close", window) }
        try await type("Mine ", in: model)
        model.session.externalEdit(try Data(contentsOf: model.session.url))
        try FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(60)], ofItemAtPath: model.session.url.path)
        model.checkForExternalChange()
        XCTAssertEqual(model.session.state, .conflict)
        hosting.settle(window, turns: 20)
        XCTAssertTrue(shows("office.menu.close", window), "the menu stays up")
        try activate("office.menu.close", window)
        func asks() -> Bool { window.rootViewController?.presentedViewController is UIAlertController }
        try await wait(window, "the question, after the menu") { asks() }
        window.rootViewController?.presentedViewController?.dismiss(animated: false)
        try await wait(window, "the alert gone") { window.rootViewController?.presentedViewController == nil }
        try activate("office.close", window)
        try await wait(window, "Close asks again") { asks() }
    }

    /// A tap in the page above the panel's sheet starts typing: the panel goes, so the keyboard doesn't cover it.
    func testTypingClosesThePanelOverThePage() async throws {
        let model = try await open()
        let window = try await host(model)
        model.openGroup = "format"
        try await wait(window, "the panel") { shows("office.format.bold", window) }
        XCTAssertTrue(try XCTUnwrap(model.wordcraftCanvas).becomeFirstResponder())
        try await wait(window, "the panel gone") { window.rootViewController?.presentedViewController == nil }
        XCTAssertNil(model.openGroup)
        XCTAssertTrue(model.pageFocused)
        XCTAssertFalse(shows("office.dock.format", window), "no dock while typing")
    }

    /// A new table takes the panel away and the keyboard: its caret is in the first cell.
    func testInsertingATableGivesThePageTheKeyboard() async throws {
        let model = try await open()
        let window = try await host(model)
        model.openGroup = "insert"
        try await wait(window, "the panel") { shows("office.insert.photo", window) }
        model.insertTable(rows: 2, columns: 2)
        try await wait(window, "the keyboard") { model.pageFocused }
        XCTAssertNil(model.openGroup)
        XCTAssertFalse(model.focusRequested)
        XCTAssertTrue(model.tableTabAvailable, "the caret is in the table")
    }

    /// Beside the page the panel covers nothing: it stays while the page is edited.
    func testTypingKeepsThePanelBesideThePage() async throws {
        let model = try await open()
        let window = try await host(model, size: CGSize(width: 820, height: 700))
        model.openGroup = "format"
        try await wait(window, "the panel") { shows("office.format.bold", window) }
        XCTAssertNil(window.rootViewController?.presentedViewController, "beside the page, not a sheet")
        XCTAssertTrue(try XCTUnwrap(model.wordcraftCanvas).becomeFirstResponder())
        try await wait(window, "typing") { model.pageFocused }
        XCTAssertEqual(model.openGroup, "format")
        XCTAssertTrue(shows("office.format.bold", window))
    }
}
