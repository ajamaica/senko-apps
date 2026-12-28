import SwiftUI
import XCTest
@testable import Senko

/// Slides in the Office app shell: what it puts in the shell's slots (the tool groups, Play, the Document menu, the
/// title), the commands that came with the menu, and the editor's own strips and sheets on the shell.
@MainActor
final class SlidesShellTests: XCTestCase {
    private var hosting: SlidesHosting!

    override func setUp() async throws {
        try requireEnglishStrings()
        hosting = SlidesHosting()
        OfficeHardwareKeyboard.testValue = false
        try await hosting.waitForScene()
    }

    override func tearDown() async throws {
        OfficeHardwareKeyboard.testValue = nil
        await hosting.tearDown()
    }

    private func menu(_ model: DeckModel, print: @escaping () -> Void = {}) -> ShellMenu { model.shellMenu(print: print) }

    private func row(_ id: String, _ rows: [ShellMenuRow]) throws -> ShellMenuRow { try XCTUnwrap(rows.first { $0.id == id }, id) }

    private func until(_ what: String, _ done: () -> Bool) async throws {
        let deadline = Date().addingTimeInterval(15)
        while !done(), Date() < deadline { try await Task.sleep(for: .milliseconds(20)) }
        XCTAssertTrue(done(), what)
    }

    // MARK: The slots

    func testTheDockHasTheFourGroups() {
        XCTAssertEqual(DeckModel.shellGroups.map(\.id), ["format", "insert", "design", "animate"])
    }

    /// Play is the dock's action: a tap plays from the current slide, holding it offers the rest.
    func testPlayIsTheActionAndItsMenuStartsFromTheStart() async throws {
        let model = try await hosting.model()
        let action = model.shellAction
        XCTAssertEqual(action.id, "play")
        XCTAssertEqual(action.menu.first?.id, "playFromStart")
        XCTAssertEqual(action.menu.map(\.id), ["playFromStart", "rehearse"], "no custom shows in a new presentation")
        XCTAssertTrue(action.enabled)
        action.action()
        try await until("the show runs") { model.presenting && !model.busy }
        await model.show("end")
        XCTAssertFalse(model.presenting)
    }

    func testTheTitleShowsTheNameAndTheSaveState() async throws {
        let model = try await hosting.model()
        XCTAssertEqual(model.shellDocument, ShellDocument(app: .slides, name: "Ribbon", state: "Saved"))
        model.busy = true
        XCTAssertEqual(model.shellDocument.state, "Editing…")
        model.busy = false
        model.saveFailed = true
        XCTAssertEqual(model.shellDocument.state, "Not saved")
        XCTAssertTrue(model.shellDocument.stateIsError)
    }

    func testTheDocumentMenuHoldsEveryCommandOfTheOldMoreAndShareMenus() async throws {
        let model = try await hosting.model()
        var printed = false
        let menu = menu(model, print: { printed = true })
        XCTAssertEqual(menu.tiles, [.share, .export, .print, .copy])
        XCTAssertEqual(menu.sections, [.name, .actions, .view, .app, .document])
        XCTAssertEqual(menu.appSection?.rows.map(\.id), ["comments", "spelling", "accessibility", "compare"])
        XCTAssertEqual(menu.export.map(\.id), ["pdf", "png", "potx", "ppsx", "deckcraft", "jpeg", "outline", "exportOptions"])
        XCTAssertEqual(menu.view.map(\.id), ["normal", "outlineView", "sorter", "notesPage", "reading",
                                             "gridlines", "guides", "ruler", "grayscale", "notes", "objects"])
        XCTAssertNotNil(menu.find)
        XCTAssertNotNil(menu.preferences)
        XCTAssertNotNil(menu.about)
        let info = try XCTUnwrap(menu.info)()
        XCTAssertEqual(info.count, 3, "slides, modified, size")
        XCTAssertEqual(info.first?.value, "1")
        XCTAssertTrue(info.allSatisfy { !$0.value.isEmpty })
        menu.print?()
        try await until("print asked") { printed }
        menu.delete?()
        try await until("Delete asks first") { model.confirmingDelete }
    }

    /// Each row opens what the old ⋯ menu's row opened.
    func testTheRowsOpenTheirSheets() async throws {
        let model = try await hosting.model()
        let menu = menu(model)
        menu.find?()
        XCTAssertEqual(model.flowRequest, .find)
        let review = try XCTUnwrap(menu.appSection).rows
        try row("compare", review).action()
        try await until("compare") { model.flowRequest == .compare }
        try row("spelling", review).action()
        try await until("spelling") { model.reviewRequest == SlideRibbon.Tool.spelling.native[0] }
        menu.about?()
        XCTAssertTrue(model.showingAbout)
        menu.preferences?()
        try await until("preferences") { model.showingPreferences }
        try row("exportOptions", menu.export).action()
        try await until("export options") { model.exportOptions }
        try row("outline", menu.export).action()
        try await until("the outline is shared") { model.exportURL != nil }
    }

    func testTheViewRowsShowAndChangeTheView() async throws {
        let model = try await hosting.model()
        XCTAssertEqual(try row("normal", menu(model).view).isOn, true)
        XCTAssertEqual(try row("notes", menu(model).view).isOn, false)
        try row("notes", menu(model).view).action()
        XCTAssertTrue(model.showNotes)
        XCTAssertEqual(try row("notes", menu(model).view).isOn, true)
        try row("sorter", menu(model).view).action()
        try await until("the sorter") { model.viewMode == "Sorter" }
        XCTAssertEqual(try row("normal", menu(model).view).isOn, false)
    }

    func testZoomStepsTheCanvas() async throws {
        let model = try await hosting.model()
        XCTAssertEqual(menu(model).zoom?.percent, 100)
        menu(model).zoom?.zoomIn()
        XCTAssertGreaterThan(model.zoom, 1)
        XCTAssertEqual(menu(model).zoom?.percent, Int((model.zoom * 100).rounded()))
        // The shell's zoom row has no Fit: it is a view row while the slide isn't fitted.
        try row("fit", menu(model).view).action()
        XCTAssertEqual(model.zoom, 1)
        XCTAssertNil(menu(model).view.first { $0.id == "fit" })
        model.setZoom(SlideCanvas.maxZoom)
        XCTAssertEqual(menu(model).zoom?.canZoomIn, false)
        model.setZoom(SlideCanvas.minZoom)
        XCTAssertEqual(menu(model).zoom?.canZoomOut, false)
    }

    // MARK: The file

    /// Copy is the store's duplicate, with its own identity; the original stays open.
    func testCopyDuplicatesThePresentationAndStaysInTheOriginal() async throws {
        let model = try await hosting.model()
        let id = model.snapshot?.projectID
        await model.duplicateDocument()
        XCTAssertNil(model.error)
        XCTAssertEqual(model.snapshot?.projectID, id)
        XCTAssertEqual(Set(model.projects.map(\.title)), ["Ribbon", "Ribbon copy"])
        XCTAssertEqual(Set(model.projects.map(\.id)).count, 2)
        XCTAssertEqual(SenkoPassingNote.currentText, "Saved a copy: Ribbon copy")
        // The original still takes edits.
        await model.insertTextBox("After")
        XCTAssertNil(model.error)
    }

    func testRenameShowsAtOnce() async throws {
        let model = try await hosting.model()
        menu(model).rename("Budget")
        try await until("renamed") { model.title == "Budget" && !model.busy }
        XCTAssertEqual(model.shellDocument.name, "Budget")
        XCTAssertNil(model.heldRename)
        XCTAssertEqual(model.projects.map(\.title), ["Budget"])
    }

    // MARK: While Ask Senko holds the presentation

    /// What changes or exports the presentation says why nothing happens; the view and Find still work.
    func testCommandsSayThatSenkoIsWorking() async throws {
        let model = try await hosting.model()
        XCTAssertTrue(model.holdForAsk(self))
        let menu = menu(model)
        let blocked: [(String, () -> Void)] = [
            ("delete", menu.delete ?? {}), ("share", menu.share ?? {}), ("print", menu.print ?? {}), ("copy", menu.copy ?? {}),
            ("preferences", menu.preferences ?? {}), ("pdf", try row("pdf", menu.export).action),
            ("compare", try row("compare", XCTUnwrap(menu.appSection).rows).action),
            ("reading", try row("reading", menu.view).action),
        ]
        for (name, command) in blocked {
            SenkoPassingNote.show("Other", systemImage: "info.circle")
            command()
            XCTAssertEqual(SenkoPassingNote.currentText, OfficeEditorModel.askBusyMessage, name)
        }
        XCTAssertFalse(model.confirmingDelete)
        XCTAssertNil(model.flowRequest)
        XCTAssertFalse(model.shellAction.enabled)
        XCTAssertEqual(model.shellToolGroups.filter(\.enabled).map(\.id), ["format"])
        XCTAssertTrue(model.shellCommands(close: {}).canUndo == false)
        try row("gridlines", menu.view).action()
        XCTAssertTrue(model.gridlines)
        menu.find?()
        XCTAssertEqual(model.flowRequest, .find)
        model.releaseAsk(self)
    }

    /// A name typed meanwhile is kept: the title shows it, and the file takes it when Senko is done.
    func testARenameWaitsForSenko() async throws {
        let model = try await hosting.model()
        XCTAssertTrue(model.holdForAsk(self))
        menu(model).rename("Budget")
        XCTAssertEqual(model.title, "Ribbon")
        XCTAssertEqual(model.shellDocument.name, "Budget")
        XCTAssertEqual(SenkoPassingNote.currentText, "Senko is changing this document. It will be renamed when it's done.")
        model.releaseAsk(self)
        try await until("renamed") { model.title == "Budget" }
        XCTAssertEqual(model.shellDocument.name, "Budget")
    }

    func testClosingAppliesAWaitingRename() async throws {
        let model = try await hosting.model()
        model.askStopBound = .milliseconds(50)
        XCTAssertTrue(model.holdForAsk(self))
        menu(model).rename("Budget")
        model.releaseAsk(self)
        await model.back()
        XCTAssertNil(model.snapshot)
        XCTAssertEqual(model.projects.map(\.title), ["Budget"])
    }

    /// "Open in new window" names the project after a waiting rename has landed.
    func testAWaitingRenameGoesBeforeTheNewWindow() async throws {
        let model = try await hosting.model()
        let id = model.snapshot?.projectID
        XCTAssertTrue(model.holdForAsk(self))
        menu(model).rename("Budget")
        model.releaseAsk(self)
        let project = await model.projectForNewWindow()
        XCTAssertEqual(project, id)
        XCTAssertEqual(model.title, "Budget")
        XCTAssertNil(model.heldRename)
    }

    // MARK: Editing text

    func testTheNotesAndFindFieldsCountAsEditingText() async throws {
        let model = try await hosting.model()
        XCTAssertFalse(model.isEditingText)
        model.notesFocused = true
        XCTAssertTrue(model.isEditingText)
        model.notesFocused = false
        model.findFocused = true
        XCTAssertTrue(model.isEditingText)
        model.findFocused = false
        model.textEditing = true
        XCTAssertTrue(model.isEditingText)
    }

    // MARK: The editor on the shell

    private func editor(_ model: DeckModel, size: CGSize = CGSize(width: 402, height: 874), rail: Bool = false,
                        sizeClass: UserInterfaceSizeClass = .compact) async throws -> UIWindow {
        let window = hosting.host(DeckScreen(sideRailOverride: rail, model: model)
            .environment(\.windowSize, size).environment(\.horizontalSizeClass, sizeClass),
                                  width: size.width, height: size.height, safeArea: false)
        try await wait(window, "the editor") { shows("slides.canvas", window) }
        // Its own load, during which the model takes no other command.
        try await wait(window, "the editor is free") { !model.busy }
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

    private static func top(_ window: UIWindow) -> UIViewController? {
        var top = window.rootViewController
        while let next = top?.presentedViewController { top = next }
        return top
    }

    func testThePhoneEditorHasTheShellsBarStripAndDock() async throws {
        let model = try await hosting.model()
        let window = try await editor(model)
        for id in ["office.close", "office.title", "office.undo", "office.redo", "office.ask", "office.dock.format",
                   "office.dock.insert", "office.dock.design", "office.dock.animate", "office.action", "slides.rail"] {
            XCTAssertTrue(shows(id, window), id)
        }
        XCTAssertFalse(shows("slides.ribbon", window))
        XCTAssertFalse(shows("slides.editor.more", window))
        let strip = try XCTUnwrap(hosting.element("slides.rail", in: window)).accessibilityFrame
        XCTAssertEqual(strip.height, 64, accuracy: 1, "the phone's strip")
    }

    func testTheFoldedStripIsShorter() async throws {
        let model = try await hosting.model()
        let window = try await editor(model, size: CGSize(width: 480, height: 700), rail: true)
        XCTAssertEqual(try XCTUnwrap(hosting.element("slides.rail", in: window)).accessibilityFrame.height, 58, accuracy: 1)
        let tile = try XCTUnwrap(hosting.element("slides.rail.slide.1", in: window)).accessibilityFrame
        XCTAssertGreaterThanOrEqual(tile.height, 44 - 0.5)
        XCTAssertGreaterThanOrEqual(tile.width, 44)
    }

    func testTheWideEditorHasTheRibbonAndNoDock() async throws {
        let model = try await hosting.model()
        let window = try await editor(model, size: CGSize(width: 1100, height: 800), sizeClass: .regular)
        for id in ["office.close", "office.title", "slides.ribbon", "office.ask", "slides.rail"] { XCTAssertTrue(shows(id, window), id) }
        XCTAssertFalse(shows("office.dock.format", window))
    }

    /// The notes show in the bottom strip with the thumbnails; typing in them puts the dock away and shows the shell's
    /// keyboard bar, so Ask Senko stays in reach.
    func testTheNotesFieldHidesTheDockAndShowsTheKeyboardBar() async throws {
        let model = try await hosting.model()
        let window = try await editor(model, rail: true)
        model.showNotes = true
        try await wait(window, "the notes") { shows("slides.notes", window) }
        XCTAssertTrue(shows("slides.rail", window))
        model.notesFocused = true
        try await wait(window, "the keyboard bar") { shows("office.keyboard.hide", window) }
        XCTAssertTrue(model.isEditingText, "the focus landed in the field")
        XCTAssertFalse(shows("office.dock.format", window))
        XCTAssertTrue(try XCTUnwrap(hosting.element("office.keyboard.hide", in: window)).accessibilityActivate())
        try await wait(window, "the dock is back") { shows("office.dock.format", window) }
        XCTAssertFalse(model.notesFocused)
    }

    /// With a hardware keyboard the notes have no bar while the rail has all its tools.
    func testAHardwareKeyboardLeavesTheNotesNoEmptyBar() async throws {
        OfficeHardwareKeyboard.testValue = true
        let model = try await hosting.model()
        let window = try await editor(model, rail: true)
        model.showNotes = true
        try await wait(window, "the notes") { shows("slides.notes", window) }
        model.notesFocused = true
        try await wait(window, "typing") { !shows("office.dock.format", window) }
        XCTAssertFalse(shows("office.keyboard.hide", window))
        model.notesFocused = false
    }

    /// The panel is a sheet, and so is the text editor: the panel goes first.
    func testTheTextEditorComesAfterThePanel() async throws {
        let model = try await hosting.model(textBox: true)
        let window = try await editor(model)
        XCTAssertTrue(try XCTUnwrap(hosting.element("office.dock.format", in: window)).accessibilityActivate())
        try await wait(window, "the Format panel") { shows("slides.format.sheet", window) }
        XCTAssertFalse(shows("slides.format.undo", window), "Undo is only in the bar")
        await model.beginText()
        try await wait(window, "the text editor") { shows("slides.text.editor", window) || Self.hasTextView(window) }
        XCTAssertNil(model.openGroup)
        XCTAssertFalse(shows("slides.format.sheet", window))
        model.textEditing = false
        try await wait(window, "gone") { window.rootViewController?.presentedViewController == nil }
    }

    private static func hasTextView(_ window: UIWindow) -> Bool {
        func find(_ view: UIView) -> Bool { view is DeckTextView || view.subviews.contains(where: find) }
        return find(window) || (top(window)?.viewIfLoaded).map(find) == true
    }

    /// Beside the canvas nothing is covered: the panel stays open while a text field has the keyboard.
    func testTheSidePanelStaysWhileTheNotesAreTyped() async throws {
        let model = try await hosting.model()
        model.showNotes = true
        let window = try await editor(model, size: CGSize(width: 820, height: 560))
        model.openGroup = "format"
        try await wait(window, "the side panel") { shows("slides.format.sheet", window) }
        model.notesFocused = true
        try await wait(window, "typing") { shows("office.keyboard.hide", window) }
        XCTAssertEqual(model.openGroup, "format")
        model.notesFocused = false
    }

    func testAnAlertComesAfterThePanelAndTheMenu() async throws {
        let model = try await hosting.model()
        let window = try await editor(model)
        model.openGroup = "design"
        try await wait(window, "the panel") { shows("slides.format.sheet", window) }
        model.confirmingDelete = true
        try await wait(window, "the alert") { Self.top(window) is UIAlertController }
        XCTAssertNil(model.openGroup)
        model.confirmingDelete = false
        try await wait(window, "gone") { window.rootViewController?.presentedViewController == nil }
        XCTAssertTrue(try XCTUnwrap(hosting.element("office.title", in: window)).accessibilityActivate())
        try await wait(window, "the menu") { shows("office.menu.share", window) }
        model.confirmingDelete = true
        hosting.settle(window, turns: 6)
        XCTAssertFalse(Self.top(window) is UIAlertController, "it waits for the menu")
        XCTAssertTrue(try XCTUnwrap(hosting.element("office.menu.close", in: window)).accessibilityActivate())
        try await wait(window, "the alert after the menu") { Self.top(window) is UIAlertController }
        model.confirmingDelete = false
        try await wait(window, "gone") { window.rootViewController?.presentedViewController == nil }
    }

    /// A tool in the panel that opens a form: the panel closes, then the form shows from the editor.
    func testWhatAPanelToolOpensComesAfterThePanel() async throws {
        let model = try await hosting.model()
        let window = try await editor(model)
        model.openGroup = "insert"
        try await wait(window, "the Insert panel") { shows("slides.insert", window) }
        model.flowRequest = .find
        try await wait(window, "Find") { shows("slides.find.text", window) }
        XCTAssertNil(model.openGroup)
        XCTAssertFalse(shows("slides.insert", window))
    }

    /// A gallery pick runs with its panel still up; only an insert closes the panel.
    func testAGalleryPickKeepsItsPanelAndAnInsertClosesIt() async throws {
        let model = try await hosting.model()
        let window = try await editor(model)
        model.openGroup = "design"
        try await wait(window, "the Design panel") { shows("slides.format.theme", window) }
        XCTAssertTrue(try XCTUnwrap(hosting.element("slides.format.theme", in: window)).accessibilityActivate())
        try await wait(window, "the gallery") { shows("slides.format.theme.gallery", window) }
        let revision = model.state["revision"].number
        let tiles = hosting.elements(in: window).filter {
            let id = SlidesHosting.identifier($0) ?? ""
            return id.hasPrefix("slides.format.theme.") && id != "slides.format.theme.gallery"
        }
        XCTAssertTrue(try XCTUnwrap(tiles.last, "a theme").accessibilityActivate())
        try await wait(window, "the theme is applied") { model.state["revision"].number != revision && !model.busy }
        hosting.settle(window, turns: 12)
        XCTAssertNil(model.error)
        XCTAssertEqual(model.openGroup, "design")
        XCTAssertTrue(shows("slides.format.sheet", window), "the panel is still up")

        model.openGroup = "insert"
        try await wait(window, "the Insert panel") { shows("slides.insert.textbox", window) }
        XCTAssertTrue(try XCTUnwrap(hosting.element("slides.insert.textbox", in: window)).accessibilityActivate())
        try await wait(window, "an insert closes the panel") { model.openGroup == nil }
    }

    // MARK: The text editor's rail tools

    private static func textCoordinator(_ window: UIWindow) -> DeckNativeText.Coordinator? {
        func find(_ view: UIView) -> DeckTextView? { (view as? DeckTextView) ?? view.subviews.lazy.compactMap(find).first }
        return ((top(window)?.viewIfLoaded).flatMap(find) ?? find(window))?.delegate as? DeckNativeText.Coordinator
    }

    /// Undo and Redo from the bar act on the text being edited, what was typed saved first.
    func testTheTextEditorsUndoAndRedo() async throws {
        let model = try await hosting.model(textBox: true)
        let window = try await editor(model, rail: true)
        await model.beginText()
        try await wait(window, "the text editor") { Self.textCoordinator(window) != nil }
        await model.saveText("Changed", selection: NSRange(location: 0, length: 0))
        try await wait(window, "the new text") { Self.textCoordinator(window)?.view?.text == "Changed" && !model.busy }
        try XCTUnwrap(Self.textCoordinator(window)).bar.onTool(.undo)
        try await wait(window, "undone") { Self.textCoordinator(window)?.view?.text == "Text" && !model.busy }
        try XCTUnwrap(Self.textCoordinator(window)).bar.onTool(.redo)
        try await wait(window, "redone") { Self.textCoordinator(window)?.view?.text == "Changed" && !model.busy }
        XCTAssertNil(model.error)
        model.textEditing = false
        try await wait(window, "gone") { window.rootViewController?.presentedViewController == nil }
    }

    /// A tap while a save is running (the buttons look enabled then) isn't lost: it runs after the save, in order.
    func testTheTextEditorsToolsWaitForASave() async throws {
        let model = try await hosting.model(textBox: true)
        let window = try await editor(model, rail: true)
        await model.beginText()
        try await wait(window, "the text editor") { Self.textCoordinator(window) != nil }
        await model.saveText("Changed", selection: NSRange(location: 0, length: 0))
        try await wait(window, "the new text") { Self.textCoordinator(window)?.view?.text == "Changed" && !model.busy }
        let before = model.textDraft["revision"].number
        model.busy = true
        let bar = try XCTUnwrap(Self.textCoordinator(window)).bar
        for tool in [ShellRail.Tool.undo, .redo, .undo] { bar.onTool(tool) }
        hosting.settle(window, turns: 4)
        XCTAssertEqual(Self.textCoordinator(window)?.view?.text, "Changed", "not during the save")
        model.busy = false
        // Each tool saves and then runs, a revision each: the first undo gives "Text" too, only the last one the sixth.
        try await wait(window, "undone") {
            Self.textCoordinator(window)?.view?.text == "Text" && !model.busy && model.textDraft["revision"].number >= before + 6
        }
        hosting.settle(window, turns: 10)
        XCTAssertEqual(Self.textCoordinator(window)?.view?.text, "Text")
        XCTAssertNil(model.error)
        model.textEditing = false
        try await wait(window, "gone") { window.rootViewController?.presentedViewController == nil }
    }

    /// Ask Senko's panel is drawn in the editor, so every sheet over it goes first.
    func testAskFromTheTextEditorOpensOnceItHasGone() async throws {
        let model = try await hosting.model(textBox: true)
        model.askLoadVM = { _ in AIChatViewModel() }
        let window = try await editor(model, rail: true)
        await model.beginText()
        try await askFromTheTextEditor(model, window)
    }

    func testAskFromATableCellClosesTheTableToo() async throws {
        let model = try await hosting.model()
        model.askLoadVM = { _ in AIChatViewModel() }
        await model.command("insert.table", ["rows": .number(2), "cols": .number(2)])
        XCTAssertNil(model.error)
        let window = try await editor(model, rail: true)
        await model.beginTable()
        try await wait(window, "the table sheet") { Self.top(window) !== window.rootViewController }
        let table = Self.top(window)
        await model.beginText(["id": model.tableData["id"], "cell": .array([.number(0), .number(0)])])
        try await wait(window, "the cell's text editor") { Self.top(window) !== table }
        try await askFromTheTextEditor(model, window)
        XCTAssertFalse(model.tableEditing)
    }

    private func askFromTheTextEditor(_ model: DeckModel, _ window: UIWindow) async throws {
        try await wait(window, "the text editor") { Self.textCoordinator(window) != nil && !model.busy }
        try XCTUnwrap(Self.textCoordinator(window)).bar.onTool(.ask)
        var coveredWhenOpened: Bool?
        try await wait(window, "Ask Senko") {
            if model.askOpen, coveredWhenOpened == nil { coveredWhenOpened = window.rootViewController?.presentedViewController != nil }
            return model.askOpen
        }
        XCTAssertEqual(coveredWhenOpened, false, "nothing over the editor when Ask Senko opens")
        XCTAssertFalse(model.textEditing)
        hosting.settle(window, turns: 12)
        XCTAssertNil(window.rootViewController?.presentedViewController)
        XCTAssertTrue(shows("slides.ask.panel", window))
    }

    /// Folded, a sheet of the editor's covers the whole rail, whatever room the keyboard leaves on it.
    func testASheetsKeyboardBarHasEveryRailTool() async throws {
        let model = try await hosting.model(textBox: true)
        let window = try await editor(model, size: CGSize(width: 480, height: 700), rail: true)
        await model.beginText()
        try await wait(window, "the text editor") { Self.textCoordinator(window) != nil }
        XCTAssertEqual(Self.textCoordinator(window)?.bar.cluster.dropped, [.undo, .redo, .ask])
        model.textEditing = false
        try await wait(window, "gone") { window.rootViewController?.presentedViewController == nil }
    }

    func testAPhonesTextEditorHasNoRailTools() async throws {
        let model = try await hosting.model(textBox: true)
        let window = try await editor(model)
        await model.beginText()
        try await wait(window, "the text editor") { Self.textCoordinator(window) != nil }
        XCTAssertEqual(Self.textCoordinator(window)?.bar.cluster, SlidesKeyboardBar.Cluster(), "its bar keeps them")
        model.textEditing = false
        try await wait(window, "gone") { window.rootViewController?.presentedViewController == nil }
    }

    // MARK: Rehearsing

    /// The timings are asked about once the show's cover has gone, and survive until then.
    func testRehearsalTimingsAreAskedAboutAfterTheShow() async throws {
        let model = try await hosting.model()
        let window = try await editor(model)
        await model.show("start", params: ["rehearse": .bool(true)])
        XCTAssertTrue(model.presenting)
        try await wait(window, "the show") { window.rootViewController?.presentedViewController != nil }
        let cover = try XCTUnwrap(window.rootViewController?.presentedViewController)
        hosting.settle(window, turns: 12)
        while model.presenting {
            await model.show("end")
            try await Task.sleep(for: .milliseconds(20))
        }
        XCTAssertFalse(model.rehearsalTimings.isEmpty)
        try await wait(window, "the question") {
            if let alert = Self.top(window) as? UIAlertController {
                XCTAssertFalse(alert.presentingViewController === cover, "not on the leaving show")
                XCTAssertNil(cover.presentingViewController, "the show has gone")
                return true
            }
            return false
        }
        XCTAssertFalse(model.rehearsalTimings.isEmpty, "still there to keep")
        model.keepRehearsal()
        try await until("saved") { !model.busy && model.enabled("edit.undo") }
        XCTAssertNil(model.error)
        try await wait(window, "gone") { window.rootViewController?.presentedViewController == nil }
    }

    /// Keep Timings, tapped: the alert's dismissal clears the question's timings, and they are saved all the same.
    func testKeepTimingsSavesThem() async throws {
        let model = try await hosting.model()
        let window = try await editor(model)
        XCTAssertFalse(model.enabled("edit.undo"))
        model.rehearsalTimings = [.object(["index": .number(0), "ms": .number(1000)])]
        try await wait(window, "the question") { Self.top(window) is UIAlertController }
        let alert = try XCTUnwrap(Self.top(window) as? UIAlertController)
        let keep = try XCTUnwrap(alert.actions.first { $0.title == "Keep timings" })
        typealias Handler = @convention(block) (UIAlertAction) -> Void
        let handler = try XCTUnwrap(keep.value(forKey: "handler") as AnyObject?)
        alert.dismiss(animated: false)
        unsafeBitCast(handler, to: Handler.self)(keep)
        XCTAssertTrue(model.rehearsalTimings.isEmpty, "taken at once, before the question's dismissal clears them")
        try await wait(window, "gone") { window.rootViewController?.presentedViewController == nil && model.rehearsalTimings.isEmpty }
        try await wait(window, "saved") { model.enabled("edit.undo") && !model.busy }
        XCTAssertNil(model.error)
    }

    /// A show that ends before its cover was up (the panel still leaving) asks too, and leaves nothing waiting.
    func testRehearsalTimingsAreAskedAboutWithoutACover() async throws {
        let model = try await hosting.model()
        let window = try await editor(model)
        model.rehearsalTimings = [.object(["index": .number(0), "ms": .number(1000)])]
        try await wait(window, "the question") { Self.top(window) is UIAlertController }
        model.rehearsalTimings = []
        try await wait(window, "gone") { window.rootViewController?.presentedViewController == nil }
    }

    /// Every panel has More Tools… at its foot, and no Undo, Redo or Ask Senko of its own.
    func testEveryPanelEndsWithMoreTools() async throws {
        let model = try await hosting.model(textBox: true)
        for (group, container) in [("format", "slides.format.sheet"), ("insert", "slides.insert"),
                                   ("design", "slides.format.sheet"), ("animate", "slides.format.sheet")] {
            let window = hosting.host(SlidesPanel(model: model, group: group, tab: .constant(.text)), width: 402, height: 1400, safeArea: false)
            let ids = hosting.ids(in: window)
            XCTAssertTrue(ids.contains(container), group)
            XCTAssertTrue(ids.contains(group == "insert" ? "slides.insert.moretools" : "slides.format.moretools"), "\(group): \(ids.sorted())")
            XCTAssertEqual(ids.contains("slides.format.tab"), group == "format", "\(group): only Format has tabs")
            for old in ["slides.format.undo", "slides.format.redo", "slides.format.close", "slides.insert.close", "office.ask"] {
                XCTAssertFalse(ids.contains(old), old)
            }
        }
    }
}
