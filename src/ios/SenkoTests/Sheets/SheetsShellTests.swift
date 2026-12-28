import SwiftUI
import XCTest
@testable import Senko
import SenkoSheets

/// Autosave that never fires (closing still saves).
private struct HeldAutosave: DocAutosaveScheduler {
    func schedule(after seconds: TimeInterval, _ work: @escaping @Sendable @MainActor () -> Void) -> DocScheduledWork { Held() }
    private struct Held: DocScheduledWork { func cancel() {} }
}

/// Sheets in the Office app shell: what it puts in the shell's slots (the tool groups, the Document menu, the title),
/// and the commands that came with the menu (Find, Copy, Gridlines, Zoom).
@MainActor
final class SheetsShellTests: XCTestCase {
    private var hosting: SlidesHosting!
    private var models: [SheetsDocumentModel] = []

    override func setUp() async throws {
        try requireEnglishStrings()
        hosting = SlidesHosting()
        OfficeHardwareKeyboard.testValue = false
        try FileManager.default.createDirectory(at: OfficeEnvironment.documentsURL, withIntermediateDirectories: true)
    }

    override func tearDown() async throws {
        OfficeHardwareKeyboard.testValue = nil
        for model in models { await model.close(discarding: true) }
        models = []
        await hosting.tearDown()
    }

    private func open(_ name: String = "Book") async throws -> SheetsDocumentModel {
        let url = try OfficeEnvironment.store.create(title: name, template: try await OfficeDocumentsModel.blankWorkbook(), extension: "xlsx")
        let model = try await SheetsDocumentModel.open(url, scheduler: HeldAutosave())
        models.append(model)
        return model
    }

    private func cellAt(_ a1: String) throws -> SheetCell {
        let range = try XCTUnwrap(SheetRange(a1: a1))
        return SheetCell(row: range.row, col: range.col)
    }

    private func menu(_ model: SheetsDocumentModel, share: @escaping () -> Void = {}, exportPDF: @escaping () -> Void = {},
                      print: @escaping () -> Void = {}) -> ShellMenu {
        model.shellMenu(share: share, exportPDF: exportPDF, print: print)
    }

    // MARK: The slots

    func testTheDockHasTheFourGroups() {
        XCTAssertEqual(SheetsDocumentModel.shellGroups.map(\.id), ["format", "cells", "data", "insert"])
    }

    func testTheTitleShowsTheNameAndTheSaveState() async throws {
        let model = try await open()
        XCTAssertEqual(model.shellDocument, ShellDocument(app: .sheets, name: "Book", state: "Saved"))
        model.enqueueEdit([SheetsDocumentModel.step("cell.set", ["sheet": 0, "cell": "A1", "input": "1"])])
        XCTAssertEqual(model.shellDocument.state, "Editing…")
        XCTAssertFalse(model.shellDocument.stateIsError)
        await model.lane.idle()
    }

    func testTheDocumentMenuHoldsEveryCommandOfTheOldMoreAndShareMenus() async throws {
        let model = try await open()
        var ran: [String] = []
        let menu = menu(model, share: { ran.append("share") }, exportPDF: { ran.append("pdf") }, print: { ran.append("print") })
        XCTAssertEqual(menu.tiles, [.share, .export, .print, .copy])
        XCTAssertEqual(menu.sections, [.name, .actions, .view, .document])
        XCTAssertTrue(menu.view.contains { $0.id == "gridlines" })
        XCTAssertNotNil(menu.find)
        XCTAssertNil(menu.preferences)
        XCTAssertNil(menu.about)
        let info = try XCTUnwrap(menu.info)()
        XCTAssertEqual(info.count, 3, "sheets, modified, size")
        XCTAssertEqual(info.first?.value, "1")
        XCTAssertTrue(info.allSatisfy { !$0.value.isEmpty })
        menu.share?()
        menu.export.first?.action()
        menu.print?()
        XCTAssertEqual(ran, ["share", "pdf", "print"])
        menu.delete?()
        XCTAssertTrue(model.confirmingDelete, "Delete asks first")
    }

    func testZoomStepsTheModelsZoom() async throws {
        let model = try await open()
        XCTAssertEqual(model.zoom, 1, accuracy: 0.001)
        XCTAssertEqual(menu(model).zoom?.percent, 100)
        menu(model).zoom?.zoomIn()
        XCTAssertEqual(model.zoom, 1.1, accuracy: 0.001)
        menu(model).zoom?.zoomOut()
        menu(model).zoom?.zoomOut()
        XCTAssertEqual(model.zoom, 0.9, accuracy: 0.001)
        model.setZoom(SheetGridView.maxZoom)
        XCTAssertEqual(menu(model).zoom?.canZoomIn, false)
        model.setZoom(SheetGridView.minZoom)
        XCTAssertEqual(menu(model).zoom?.canZoomOut, false)
    }

    // MARK: Its commands

    func testGridlinesTogglesTheSheetAndCanBeUndone() async throws {
        let model = try await open()
        func row() throws -> ShellMenuRow { try XCTUnwrap(menu(model).view.first { $0.id == "gridlines" }) }
        XCTAssertEqual(try row().isOn, true)
        try row().action()
        await model.lane.idle()
        XCTAssertNil(model.errorMessage)
        XCTAssertEqual(try row().isOn, false)
        XCTAssertEqual(model.layout?.showGridlines, false, "the grid draws none")
        model.undo()
        await model.lane.idle()
        XCTAssertEqual(try row().isOn, true)
    }

    func testCopyDuplicatesTheSavedFileAndStaysInTheOriginal() async throws {
        let model = try await open()
        let original = model.url
        model.enqueueEdit([SheetsDocumentModel.step("cell.set", ["sheet": 0, "cell": "A1", "input": "kept"])])
        let copied = await model.duplicateDocument()
        let copy = try XCTUnwrap(copied)
        XCTAssertEqual(copy.lastPathComponent, "Book copy.xlsx")
        XCTAssertEqual(model.url, original)
        XCTAssertTrue(model.isOpen)
        XCTAssertEqual(SenkoPassingNote.currentText, "Saved a copy: Book copy")
        let opened = try await SheetsDocumentModel.open(copy, scheduler: HeldAutosave())
        models.append(opened)
        await opened.lane.idle()
        XCTAssertEqual(opened.selectedInput, "kept", "the copy holds the latest edit")
    }

    func testRenameMovesTheFile() async throws {
        let model = try await open()
        await model.renameDocument(to: "Budget")
        XCTAssertEqual(model.title, "Budget")
        XCTAssertTrue(FileManager.default.fileExists(atPath: model.url.path))
        XCTAssertNil(model.errorMessage)
    }

    func testFindGoesThroughEverySheetAndWraps() async throws {
        let model = try await open()
        model.addSheet()
        await model.lane.idle()
        XCTAssertEqual(model.sheets.count, 2)
        for (sheet, cell, input) in [(0, "B2", "apple pie"), (0, "C5", "Apple"), (1, "A3", "apple")] {
            await model.setCell(try cellAt(cell), sheet: sheet, input: input)
        }
        model.show(sheet: 0)
        await model.lane.idle()
        menu(model).find?()
        XCTAssertTrue(model.finding)
        model.findQuery = "apple"
        func step(_ forward: Bool) async -> String {
            await model.find(forward: forward)
            await model.lane.idle()
            return "\(model.sheet) \(model.selection.a1) \(model.findStatus)"
        }
        var steps: [String] = []
        for forward in [true, true, true, true, false] { steps.append(await step(forward)) }
        XCTAssertEqual(steps, ["0 B2 1 of 3", "0 C5 2 of 3", "1 A3 3 of 3", "0 B2 1 of 3", "1 A3 3 of 3"])
        XCTAssertFalse(model.canRedo)
        // Another word starts over; nothing found says so, with no alert.
        model.findQuery = "pear"
        XCTAssertEqual(model.findStatus, "")
        _ = await step(true)
        XCTAssertEqual(model.findStatus, "0 matches")
        XCTAssertNil(model.errorMessage)
        model.closeFind()
        XCTAssertFalse(model.finding)
        XCTAssertEqual(model.findQuery, "")
    }

    /// A search the engine couldn't run is not a search that found nothing.
    func testAFailedSearchSaysSo() async throws {
        let model = try await open()
        await model.setCell(try cellAt("A1"), sheet: 0, input: "apple")
        menu(model).find?()
        model.findQuery = "apple"
        try await model.engine.close()
        await model.find(forward: true)
        XCTAssertNotEqual(model.findStatus, "0 matches")
        XCTAssertNotNil(model.errorMessage)
    }

    // MARK: While Ask Senko holds the sheet

    /// Delete and Gridlines say why nothing happens.
    func testDeleteAndGridlinesSayThatSenkoIsWorking() async throws {
        let model = try await open()
        XCTAssertTrue(model.holdForAsk(self))
        menu(model).delete?()
        XCTAssertFalse(model.confirmingDelete)
        XCTAssertEqual(SenkoPassingNote.currentText, OfficeEditorModel.askBusyMessage)
        SenkoPassingNote.show("Other", systemImage: "info.circle")
        try XCTUnwrap(menu(model).view.first { $0.id == "gridlines" }).action()
        await model.lane.idle()
        XCTAssertEqual(model.layout?.showGridlines, true)
        XCTAssertEqual(SenkoPassingNote.currentText, OfficeEditorModel.askBusyMessage)
        model.releaseAsk(self)
    }

    /// A name typed meanwhile is kept: the title shows it, and the file takes it when Senko is done.
    func testARenameWaitsForSenko() async throws {
        let model = try await open()
        XCTAssertTrue(model.holdForAsk(self))
        menu(model).rename("Budget")
        XCTAssertEqual(model.title, "Book", "the file keeps its name meanwhile")
        XCTAssertEqual(model.shellDocument.name, "Budget", "the name isn't lost")
        XCTAssertEqual(SenkoPassingNote.currentText, "Senko is changing this document. It will be renamed when it's done.")
        model.releaseAsk(self)
        let deadline = Date().addingTimeInterval(10)
        while model.title != "Budget", Date() < deadline { try await Task.sleep(for: .milliseconds(20)) }
        XCTAssertEqual(model.title, "Budget")
        XCTAssertEqual(model.shellDocument.name, "Budget")
        XCTAssertTrue(FileManager.default.fileExists(atPath: model.url.path))
    }

    /// Closing while a rename waits still renames the file.
    func testClosingAppliesAWaitingRename() async throws {
        let model = try await open()
        XCTAssertTrue(model.holdForAsk(self))
        menu(model).rename("Budget")
        let closed = await model.close()
        XCTAssertTrue(closed)
        XCTAssertEqual(model.title, "Budget")
        XCTAssertTrue(FileManager.default.fileExists(atPath: model.url.path))
    }

    // Share, Export, Print and Copy while Ask Senko holds the sheet: a note says why nothing happens.

    func testShareSaysSenkoIsWorking() async throws {
        let model = try await open()
        XCTAssertTrue(model.holdForAsk(self))
        SenkoPassingNote.show("Other", systemImage: "info.circle")
        var shared = 0
        let menu = menu(model, share: { shared += 1 })
        menu.share?()
        XCTAssertEqual(SenkoPassingNote.currentText, OfficeEditorModel.askBusyMessage)
        XCTAssertEqual(shared, 0)
        model.releaseAsk(self)
        menu.share?()
        XCTAssertEqual(shared, 1, "and once Senko is done it shares")
    }

    func testExportSaysSenkoIsWorking() async throws {
        let model = try await open()
        XCTAssertTrue(model.holdForAsk(self))
        SenkoPassingNote.show("Other", systemImage: "info.circle")
        var asked = 0
        let menu = menu(model, exportPDF: { asked += 1; model.requestPDF(.export) })
        try XCTUnwrap(menu.export.first).action()
        XCTAssertEqual(SenkoPassingNote.currentText, OfficeEditorModel.askBusyMessage)
        XCTAssertEqual(asked, 0)
        XCTAssertNil(model.pdfRequest)
        model.releaseAsk(self)
        try XCTUnwrap(menu.export.first).action()
        XCTAssertEqual(asked, 1)
        XCTAssertNotNil(model.pdfRequest, "and once Senko is done it asks for the options")
    }

    func testPrintSaysSenkoIsWorking() async throws {
        let model = try await open()
        XCTAssertTrue(model.holdForAsk(self))
        SenkoPassingNote.show("Other", systemImage: "info.circle")
        var asked = 0
        let menu = menu(model, print: { asked += 1; model.requestPDF(.print) })
        try XCTUnwrap(menu.print)()
        XCTAssertEqual(SenkoPassingNote.currentText, OfficeEditorModel.askBusyMessage)
        XCTAssertEqual(asked, 0)
        XCTAssertNil(model.pdfRequest)
        model.releaseAsk(self)
        try XCTUnwrap(menu.print)()
        XCTAssertEqual(asked, 1)
        XCTAssertNotNil(model.pdfRequest)
    }

    func testCopySaysSenkoIsWorking() async throws {
        let model = try await open()
        XCTAssertTrue(model.holdForAsk(self))
        SenkoPassingNote.show("Other", systemImage: "info.circle")
        let folder = model.url.deletingLastPathComponent().path
        let files = try FileManager.default.contentsOfDirectory(atPath: folder).sorted()
        let copied = await model.duplicateDocument()
        XCTAssertNil(copied)
        XCTAssertEqual(SenkoPassingNote.currentText, OfficeEditorModel.askBusyMessage)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder).sorted(), files, "no copy")
        model.releaseAsk(self)
        let later = await model.duplicateDocument()
        XCTAssertNotNil(later)
    }

    /// "Open in new window" reads the file before the editor closes: a waiting rename goes first, so closing doesn't move it.
    func testAWaitingRenameGoesBeforeTheNewWindowsFile() async throws {
        let model = try await open()
        XCTAssertTrue(model.holdForAsk(self))
        menu(model).rename("Budget")
        let file = await model.fileForNewWindow()
        XCTAssertEqual(file?.deletingPathExtension().lastPathComponent, "Budget")
        let closed = await model.close()
        XCTAssertTrue(closed)
        XCTAssertEqual(model.url, file)
        XCTAssertTrue(FileManager.default.fileExists(atPath: try XCTUnwrap(file).path))
    }

    // MARK: The editor on the shell

    /// The real editor in a window; `rail`: iPhone Duo's outer display, with the tools on the side rail.
    private func host(_ model: SheetsDocumentModel, size: CGSize = CGSize(width: 390, height: 844), rail: Bool = false,
                      sizeClass: UserInterfaceSizeClass = .compact) async throws -> UIWindow {
        try await hosting.waitForScene()
        let window = hosting.host(SheetsEditorView(model: model, claim: nil, sideRailOverride: rail, onClose: {}, onOpenCopy: { _ in })
                                      .environment(\.windowSize, size)
                                      .environment(\.horizontalSizeClass, sizeClass),
                                  width: size.width, height: size.height, safeArea: false)
        try await wait(window, "the editor") { hosting.element("sheets.grid", in: window) != nil }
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

    func testThePhoneEditorHasTheShellsBarStripsAndDock() async throws {
        let model = try await open()
        let window = try await host(model)
        for id in ["office.close", "office.title", "office.undo", "office.redo", "office.ask", "office.dock.format", "office.dock.cells",
                   "office.dock.data", "office.dock.insert", "office.action", "sheets.nameBox", "sheets.tab.Sheet1"] {
            XCTAssertTrue(shows(id, window), id)
        }
        XCTAssertFalse(shows("sheets.ribbon", window))
        XCTAssertTrue(model.formatInMenu, "the grid's menu offers Format…")
        let name = try XCTUnwrap(hosting.element("sheets.nameBox", in: window)).accessibilityFrame
        let grid = try XCTUnwrap(hosting.element("sheets.grid", in: window)).accessibilityFrame
        let bar = try XCTUnwrap(hosting.element("office.title", in: window)).accessibilityFrame
        XCTAssertEqual(bar.height, ShellMetrics.bar, accuracy: 1)
        // From the bar's top: the editor's navigation stack keeps off a phone's status bar.
        XCTAssertEqual(grid.minY - bar.minY, ShellMetrics.bar + OfficeShellMetrics.strip + SenkoBorder.regular, accuracy: 1,
                       "a 44 formula bar")
        XCTAssertLessThan(name.maxY, grid.minY)
    }

    func testTheWideEditorHasTheRibbonAndNoDock() async throws {
        let model = try await open()
        let window = try await host(model, size: CGSize(width: 1000, height: 800), sizeClass: .regular)
        for id in ["office.close", "office.title", "office.undo", "office.redo", "office.ask", "sheets.ribbon"] {
            XCTAssertTrue(shows(id, window), id)
        }
        XCTAssertFalse(shows("office.dock.format", window))
        XCTAssertFalse(model.formatInMenu)
        hosting.shot(window, "sheets-shell-wide")
    }

    /// Function types "=" in the cell: the dock gives way to the keyboard bar, whose Hide Keyboard keeps the edit.
    func testFunctionStartsAFormulaWithTheKeyboardBar() async throws {
        let model = try await open()
        let window = try await host(model, rail: true)
        XCTAssertFalse(shows("office.keyboard.hide", window))
        XCTAssertTrue(try XCTUnwrap(hosting.element("office.action", in: window)).accessibilityActivate())
        try await wait(window, "the keyboard bar") { shows("office.keyboard.hide", window) }
        XCTAssertTrue(model.editing)
        XCTAssertEqual(model.draft, "=")
        XCTAssertFalse(shows("office.dock.format", window), "no dock while editing")
        model.draft = "=1+2"
        XCTAssertTrue(try XCTUnwrap(hosting.element("office.keyboard.hide", in: window)).accessibilityActivate())
        try await wait(window, "the dock is back") { shows("office.dock.format", window) }
        XCTAssertFalse(model.editing)
        XCTAssertEqual(model.selection.a1, "A1", "the selection stays")
        await model.lane.idle()
        XCTAssertEqual(model.selectedInput, "=1+2", "the edit is kept")
    }

    /// With a hardware keyboard there is no strip with only Hide Keyboard under the grid, on a phone or on a wide window.
    func testAHardwareKeyboardLeavesNoEmptyBar() async throws {
        OfficeHardwareKeyboard.testValue = true
        for (size, sizeClass) in [(CGSize(width: 390, height: 844), UserInterfaceSizeClass.compact),
                                  (CGSize(width: 1000, height: 800), .regular)] {
            let model = try await open()
            let window = try await host(model, size: size, sizeClass: sizeClass)
            model.beginEditing(typing: "1")
            try await wait(window, "the edit") { shows("sheets.formula.field", window) }
            XCTAssertFalse(shows("office.keyboard.hide", window), "\(size)")
            window.isHidden = true
        }
    }

    /// Find works beside the panel's sheet: focusing its field leaves the panel open, as only a cell's edit closes it.
    func testTheFindFieldLeavesThePanelOpen() async throws {
        let model = try await open()
        let window = try await host(model)
        model.openGroup = "format"
        try await wait(window, "the Format panel") { shows("sheets.format.sheet", window) }
        model.openFind()
        try await wait(window, "the find field is edited") { !shows("office.dock.format", window) }
        XCTAssertEqual(model.openGroup, "format")
        model.closeFind()
    }

    /// The panel is a sheet, and so is the size field: the panel goes first, then the field shows.
    func testWhatAPanelToolPresentsComesAfterThePanel() async throws {
        let model = try await open()
        let window = try await host(model)
        XCTAssertTrue(try XCTUnwrap(hosting.element("office.dock.format", in: window)).accessibilityActivate())
        try await wait(window, "the Format panel") { shows("sheets.format.sheet", window) }
        XCTAssertFalse(shows("sheets.format.undo", window), "Undo is only in the bar")
        model.sizeRequest = .row
        try await wait(window, "the size field") { shows("sheets.size.field", window) }
        XCTAssertNil(model.openGroup)
        XCTAssertFalse(shows("sheets.format.sheet", window))
        model.sizeRequest = nil
        try await wait(window, "the field gone") { window.rootViewController?.presentedViewController == nil }
    }

    /// A refusal while the panel is up: its alert shows once the panel has gone.
    func testAnAlertComesAfterThePanel() async throws {
        let model = try await open()
        let window = try await host(model)
        model.openGroup = "format"
        try await wait(window, "the Format panel") { shows("sheets.format.sheet", window) }
        model.errorMessage = "Refused"
        try await wait(window, "the alert") { Self.top(window) is UIAlertController }
        XCTAssertNil(model.openGroup)
        model.errorMessage = nil
        try await wait(window, "the alert gone") { window.rootViewController?.presentedViewController == nil }
    }

    /// A refusal while the Document menu is up: its alert shows once the menu has gone.
    func testAnAlertComesAfterTheMenu() async throws {
        let model = try await open()
        let window = try await host(model)
        XCTAssertTrue(try XCTUnwrap(hosting.element("office.title", in: window)).accessibilityActivate())
        try await wait(window, "the menu") { shows("office.menu.close", window) }
        model.errorMessage = "Refused"
        hosting.settle(window, turns: 20)
        XCTAssertTrue(shows("office.menu.close", window), "the menu stays up")
        XCTAssertTrue(try XCTUnwrap(hosting.element("office.menu.close", in: window)).accessibilityActivate())
        try await wait(window, "the alert") { window.rootViewController?.presentedViewController is UIAlertController }
        XCTAssertEqual(model.errorMessage, "Refused")
        model.errorMessage = nil
        try await wait(window, "the alert gone") { window.rootViewController?.presentedViewController == nil }
    }

    /// Whether the PivotTable fields' sheet is up: it opens by itself when a report's cell is selected, and leaves the
    /// title and the grid usable above it.
    private func showPivotFields(_ model: SheetsDocumentModel, in window: UIWindow) async throws {
        model.pivotPanelOpen = true
        try await wait(window, "the PivotTable fields") {
            window.rootViewController?.presentedViewController.map { !$0.isBeingPresented } == true
        }
    }

    /// A tap on the title with the PivotTable fields up: they go, then the Document menu shows.
    func testTheTitleOpensTheMenuOverThePivotFields() async throws {
        let model = try await open()
        let window = try await host(model)
        try await showPivotFields(model, in: window)
        XCTAssertTrue(try XCTUnwrap(hosting.element("office.title", in: window)).accessibilityActivate())
        try await wait(window, "the Document menu") { shows("office.menu.name", window) }
        XCTAssertFalse(model.pivotPanelOpen, "the fields are closed, not hidden")
        XCTAssertTrue(try XCTUnwrap(hosting.element("office.menu.close", in: window)).accessibilityActivate())
        try await wait(window, "the menu gone") { window.rootViewController?.presentedViewController == nil }
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertNil(window.rootViewController?.presentedViewController, "the fields don't come back")
    }

    /// Format… with the PivotTable fields up: the fields' sheet is gone before the panel is asked for.
    func testFormatOpensThePanelAfterThePivotFields() async throws {
        let model = try await open()
        let window = try await host(model)
        try await showPivotFields(model, in: window)
        let fields = try XCTUnwrap(window.rootViewController?.presentedViewController)
        model.perform(.format)
        while fields.presentingViewController != nil, !shows("sheets.format.sheet", window), model.openGroup == nil {
            hosting.settle(window, turns: 1)
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertNil(fields.presentingViewController, "the panel is asked for once the fields have gone")
        try await wait(window, "the Format panel") { shows("sheets.format.sheet", window) }
        XCTAssertFalse(model.pivotPanelOpen)
        XCTAssertEqual(model.openGroup, "format")
    }

    /// Editing a cell above the tool panel: the panel goes, so the keyboard bar shows.
    func testEditingACellClosesThePanel() async throws {
        let model = try await open()
        let window = try await host(model)
        model.openGroup = "format"
        try await wait(window, "the Format panel") { shows("sheets.format.sheet", window) }
        model.beginEditing(typing: "1")
        try await wait(window, "the panel gone") { window.rootViewController?.presentedViewController == nil }
        XCTAssertNil(model.openGroup)
        XCTAssertTrue(model.editing, "the edit goes on")
        XCTAssertEqual(model.draft, "1")
        XCTAssertTrue(shows("office.keyboard.hide", window))
    }

    /// Beside the grid the panel covers nothing: it stays while a cell is edited.
    func testEditingACellKeepsThePanelBesideTheGrid() async throws {
        let model = try await open()
        let window = try await host(model, size: CGSize(width: 820, height: 700))
        model.openGroup = "format"
        try await wait(window, "the Format panel") { shows("sheets.format.sheet", window) }
        XCTAssertNil(window.rootViewController?.presentedViewController, "beside the grid, not a sheet")
        model.beginEditing(typing: "1")
        try await wait(window, "the keyboard bar") { shows("office.keyboard.hide", window) }
        XCTAssertEqual(model.openGroup, "format")
        XCTAssertTrue(shows("sheets.format.sheet", window))
        XCTAssertTrue(model.editing)
    }

    private static func top(_ window: UIWindow) -> UIViewController? {
        var top = window.rootViewController
        while let next = top?.presentedViewController { top = next }
        return top
    }
}
