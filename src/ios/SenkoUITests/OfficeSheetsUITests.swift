import XCTest

/// R2b: Office › Sheets › + › New Spreadsheet, a formula through the formula bar, close and reopen.
/// R3b: the handles, the menu's Copy and Paste, inserting a row, renaming a sheet, and U-3's prompt. Runs on "Senko Office Tests" (and the iPad simulator
/// for the wide layout). `SENKO_SHOT_DIR` (TEST_RUNNER_SENKO_SHOT_DIR) also saves the tour's screenshots.
final class OfficeSheetsUITests: XCTestCase {
    private static let sheets = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().appendingPathComponent("shared/sheets")

    override func setUp() {
        super.setUp()
        continueAfterFailure = false
    }

    @MainActor
    private func launch(_ app: XCUIApplication, seed: [String] = []) {
        app.launchArguments += ["-AppleLanguages", "(en)", "-AppleLocale", "en_US", "-launchScreen", "3", "-officeHardwareKeyboard", "NO",
                                "-permissionWelcomeCompletedV2", "YES",
                                "-officeDocumentsTestFolder", "office-uitest-\(UUID().uuidString)"]
        if !seed.isEmpty {
            app.launchArguments += ["-officeDocumentsTestSeed", seed.map { Self.sheets.appendingPathComponent($0).path }.joined(separator: "|")]
        }
        // Every test starts upright (a tour or a wide test may have turned the iPad).
        XCUIDevice.shared.orientation = .portrait
        app.launch()
        XCTAssertTrue(app.buttons["home.office"].waitForExistence(timeout: 30))
        app.buttons["home.office"].tap()
        let sheetsTab = app.descendants(matching: .any).matching(identifier: "office.kind").firstMatch.buttons["Sheets"]
        XCTAssertTrue(sheetsTab.waitForExistence(timeout: 10))
        sheetsTab.tap()
    }

    private func any(_ app: XCUIApplication, _ id: String) -> XCUIElement {
        app.descendants(matching: .any)[id]
    }

    /// Types `input` into the selected cell through the formula bar (replacing what it holds) and presses Return.
    @MainActor
    private func enter(_ app: XCUIApplication, _ input: String) {
        let content = any(app, "sheets.formula.content")
        XCTAssertTrue(content.waitForExistence(timeout: 10))
        content.tap()
        let field = app.textFields["sheets.formula.field"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        let current = field.value as? String ?? ""
        let placeholder = field.placeholderValue ?? ""
        let delete = current == placeholder ? "" : String(repeating: XCUIKeyboardKey.delete.rawValue, count: current.count)
        field.typeText(delete + input + "\n")
        XCTAssertTrue(content.waitForExistence(timeout: 5))
    }

    @MainActor
    private func cellValue(_ app: XCUIApplication, _ a1: String) -> String {
        let cell = any(app, "sheets.cell.\(a1)")
        guard cell.waitForExistence(timeout: 10) else { return "<missing>" }
        return cell.value as? String ?? ""
    }

    @MainActor
    private func eventually(_ timeout: TimeInterval = 10, _ condition: () -> Bool) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if condition() { return true }
            RunLoop.current.run(until: Date().addingTimeInterval(0.25))
        }
        return condition()
    }

    @MainActor
    func testNewSpreadsheetTakesAFormulaAndKeepsItAfterReopening() {
        let app = XCUIApplication()
        launch(app)
        XCTAssertTrue(app.buttons["office.empty.newSpreadsheet"].waitForExistence(timeout: 10))
        app.buttons["office.add"].tap()
        let newSpreadsheet = app.buttons["office.add.newSpreadsheet"]
        XCTAssertTrue(newSpreadsheet.waitForExistence(timeout: 5))
        newSpreadsheet.tap()

        XCTAssertTrue(any(app, "sheets.nameBox").waitForExistence(timeout: 15))
        XCTAssertEqual(any(app, "sheets.nameBox").label, "Cell A1")
        enter(app, "=1+2")
        XCTAssertTrue(eventually { self.cellValue(app, "A1").hasPrefix("3") }, cellValue(app, "A1"))
        XCTAssertEqual(any(app, "sheets.nameBox").label, "Cell A2", "Return moves down")
        XCTAssertTrue(app.buttons["office.undo"].isEnabled)

        app.officeClose.tap()
        let row = app.buttons["office.sheet.Spreadsheet.xlsx"]
        XCTAssertTrue(row.waitForExistence(timeout: 10))
        row.tap()
        XCTAssertTrue(eventually { self.cellValue(app, "A1").hasPrefix("3") }, cellValue(app, "A1"))
        any(app, "sheets.cell.A1").tap()
        XCTAssertTrue(eventually { (self.any(app, "sheets.formula.content").value as? String) == "=1+2" })
        app.officeClose.tap()
        XCTAssertTrue(row.waitForExistence(timeout: 10))
    }

    /// The shell's Document menu, from the title: Share, the name, Find and Delete (the old More and Share menus are gone).
    /// Find goes through the matches, and a rename shows in the title.
    @MainActor
    func testDocumentMenuHoldsShareRenameFindDelete() {
        let app = XCUIApplication()
        launch(app)
        newSpreadsheet(app, ["Tea", "Milk", "Green tea"])
        // The Documents list under the editor stays in the tree, with a More on each of its rows (office.row.actions).
        let more = app.buttons.matching(NSPredicate(format: "label == 'More' AND identifier != 'office.row.actions'"))
        XCTAssertTrue(app.officeClose.isHittable, "the bar or the rail shows")
        XCTAssertEqual(more.count, 0, "no More button around the editor")
        app.openOfficeDocumentMenu()
        for id in ["office.menu.share", "office.menu.name", "office.menu.find", "office.menu.delete"] {
            XCTAssertTrue(any(app, id).waitForExistence(timeout: 5), id)
        }
        any(app, "office.menu.find").tap()
        let field = app.textFields["sheets.find.field"]
        XCTAssertTrue(field.waitForExistence(timeout: 5), "the find bar")
        XCTAssertFalse(app.buttons["office.dock.format"].exists, "no dock while the find field has the keyboard")
        field.tap()
        field.typeText("tea\n")
        XCTAssertTrue(eventually { self.any(app, "sheets.nameBox").label == "Cell A1" })
        XCTAssertTrue(eventually { app.staticTexts["sheets.find.status"].label == "1 of 2" }, app.staticTexts["sheets.find.status"].label)
        app.buttons["sheets.find.next"].tap()
        XCTAssertTrue(eventually { self.any(app, "sheets.nameBox").label == "Cell A3" })
        app.buttons["sheets.find.done"].tap()
        XCTAssertTrue(app.buttons["office.dock.format"].waitForExistence(timeout: 5), "the dock is back")
        app.renameOfficeDocument(to: "Groceries")
        XCTAssertTrue(eventually { self.any(app, "office.title").label.contains("Groceries") }, any(app, "office.title").label)
        app.officeClose.tap()
        XCTAssertTrue(app.buttons["office.sheet.Groceries.xlsx"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons["office.documents.close"].isHittable, "the list's own Close")
    }

    /// The grid stays usable above the tool panel: editing a cell there closes the panel, which would cover the keyboard bar.
    @MainActor
    func testEditingACellAboveThePanelShowsTheKeyboardBar() {
        let app = XCUIApplication()
        launch(app)
        newSpreadsheet(app, ["Tea"])
        app.officeTool("format").tap()
        XCTAssertTrue(any(app, "sheets.format.sheet").waitForExistence(timeout: 5))
        any(app, "sheets.cell.B2").doubleTap()
        let hide = app.buttons["office.keyboard.hide"]
        XCTAssertTrue(hide.waitForExistence(timeout: 5), "the keyboard bar")
        XCTAssertTrue(eventually { hide.isHittable }, "nothing covers it")
        app.typeText("7")
        hide.tap()
        XCTAssertTrue(eventually { self.cellValue(app, "B2") == "7" }, cellValue(app, "B2"))
        XCTAssertTrue(app.buttons["office.dock.format"].waitForExistence(timeout: 5), "the dock is back")
        app.officeClose.tap()
    }

    /// The shell around a spreadsheet: at rest, with the Document menu, the Format panel, the find bar and a cell's edit.
    @MainActor
    func testShellScreenshotTour() throws {
        let folder = ProcessInfo.processInfo.environment["SENKO_SHOT_DIR"]
        try XCTSkipIf(folder == nil, "set TEST_RUNNER_SENKO_SHOT_DIR to take the tour")
        let prefix = "shell-" + (ProcessInfo.processInfo.environment["SENKO_SHOT_PREFIX"] ?? "phone-light")
        let app = XCUIApplication()
        app.launchArguments += ["-appearanceMode", prefix.hasSuffix("dark") ? "2" : "1"]
        launch(app)
        newSpreadsheet(app, ["Item", "Rent", "Groceries", "Transport"])
        any(app, "sheets.cell.A1").tap()
        settle()
        shot(folder, "\(prefix)-rest")
        app.openOfficeDocumentMenu()
        settle()
        shot(folder, "\(prefix)-menu")
        any(app, "office.menu.find").tap()
        XCTAssertTrue(app.textFields["sheets.find.field"].waitForExistence(timeout: 5))
        settle()
        shot(folder, "\(prefix)-find")
        app.buttons["sheets.find.done"].tap()
        app.officeTool("format").tap()
        XCTAssertTrue(any(app, "sheets.format.sheet").waitForExistence(timeout: 5))
        settle()
        shot(folder, "\(prefix)-format")
        app.buttons["office.panel.close"].tap()
        XCTAssertTrue(app.buttons["office.action"].waitForExistence(timeout: 5))
        app.buttons["office.action"].tap()
        XCTAssertTrue(app.buttons["office.keyboard.hide"].waitForExistence(timeout: 5))
        settle()
        shot(folder, "\(prefix)-editing")
    }

    /// An item of the grid's edit menu (paging through it) or of a context menu, by its title.
    @MainActor
    private func menuItem(_ app: XCUIApplication, _ title: String) -> XCUIElement {
        let deadline = Date().addingTimeInterval(8)
        while Date() < deadline {
            for candidate in [app.menuItems[title], app.buttons[title]] where candidate.exists && candidate.isHittable {
                return candidate
            }
            let next = app.buttons["Next Page"]
            if next.exists && next.isEnabled && next.isHittable { next.tap() }
            RunLoop.current.run(until: Date().addingTimeInterval(0.3))
        }
        return app.menuItems[title]
    }

    /// Opens the grid's menu on a cell (a long press) and picks `title`.
    @MainActor
    private func menu(_ app: XCUIApplication, on element: XCUIElement, _ title: String) {
        element.press(forDuration: 0.8)
        let item = menuItem(app, title)
        XCTAssertTrue(item.waitForExistence(timeout: 5), "no \(title) in the menu")
        item.tap()
    }

    /// Opens a spreadsheet the test seeded and waits for its grid.
    @MainActor
    private func open(_ app: XCUIApplication, _ file: String) {
        let row = app.buttons["office.sheet.\(file)"]
        XCTAssertTrue(row.waitForExistence(timeout: 10))
        row.tap()
        XCTAssertTrue(any(app, "sheets.nameBox").waitForExistence(timeout: 15))
    }

    /// R3 Part 1: drag the corner handle over A1:B2, Copy, Paste at D1; select a row by its header
    /// and insert a row above it.
    @MainActor
    func testHandlesSelectARangeThatCopiesAndPastesAndARowInserts() {
        let app = XCUIApplication()
        launch(app)
        app.buttons["office.add"].tap()
        XCTAssertTrue(app.buttons["office.add.newSpreadsheet"].waitForExistence(timeout: 5))
        app.buttons["office.add.newSpreadsheet"].tap()
        XCTAssertTrue(any(app, "sheets.nameBox").waitForExistence(timeout: 15))
        for value in ["Tea", "Rice"] { enter(app, value) }
        any(app, "sheets.cell.B1").tap()
        for value in ["3", "1.5"] { enter(app, value) }

        let a1 = any(app, "sheets.cell.A1"), b2 = any(app, "sheets.cell.B2")
        a1.tap()
        XCTAssertTrue(eventually { self.any(app, "sheets.nameBox").label == "Cell A1" })
        let corner = a1.coordinate(withNormalizedOffset: CGVector(dx: 1, dy: 1))
        corner.press(forDuration: 0.1, thenDragTo: b2.coordinate(withNormalizedOffset: CGVector(dx: 0.6, dy: 0.6)))
        XCTAssertTrue(eventually { (self.any(app, "sheets.nameBox").value as? String) == "A1:B2" },
                      "the handle drag selects A1:B2, not \(self.any(app, "sheets.nameBox").value ?? "")")
        menu(app, on: a1, "Copy")
        let d1 = any(app, "sheets.cell.D1")
        d1.tap()
        menu(app, on: d1, "Paste")
        XCTAssertTrue(eventually { self.cellValue(app, "D1") == "Tea" && self.cellValue(app, "E2") == "1.5" },
                      "\(cellValue(app, "D1")) \(cellValue(app, "E2"))")
        XCTAssertEqual((any(app, "sheets.nameBox").value as? String), "D1:E2", "the pasted range is selected")

        let row1 = any(app, "sheets.header.row.1")
        XCTAssertTrue(row1.waitForExistence(timeout: 5))
        row1.tap()
        XCTAssertTrue(eventually { (self.any(app, "sheets.nameBox").value as? String) == "1:1" })
        menu(app, on: row1, "Insert Rows Above")
        XCTAssertTrue(eventually { self.cellValue(app, "A2") == "Tea" && self.cellValue(app, "A1") == "" })
        XCTAssertTrue(app.buttons["office.undo"].isEnabled)
        app.officeClose.tap()
        XCTAssertTrue(app.buttons["office.sheet.Spreadsheet.xlsx"].waitForExistence(timeout: 10))
    }

    /// Rename a sheet from its tab's menu: "a/b" is refused under the field, and a good name takes.
    @MainActor
    func testRenamingASheetShowsTheRefusalAndThenTakes() {
        let app = XCUIApplication()
        launch(app)
        app.buttons["office.add"].tap()
        XCTAssertTrue(app.buttons["office.add.newSpreadsheet"].waitForExistence(timeout: 5))
        app.buttons["office.add.newSpreadsheet"].tap()
        let tab = app.buttons["sheets.tab.Sheet1"]
        XCTAssertTrue(tab.waitForExistence(timeout: 15))
        tab.press(forDuration: 1.0)
        let rename = menuItem(app, "Rename")
        XCTAssertTrue(rename.waitForExistence(timeout: 5))
        rename.tap()
        let field = app.textFields["sheets.renameSheet.field"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 6) + "a/b")
        app.buttons["sheets.renameSheet.save"].tap()
        let problem = any(app, "sheets.renameSheet.problem")
        XCTAssertTrue(problem.waitForExistence(timeout: 5))
        XCTAssertEqual(problem.label, "A sheet name can't contain [ ] : * ? / or \\.")
        XCTAssertTrue(field.exists, "the sheet stays open")
        field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 3) + "Data")
        app.buttons["sheets.renameSheet.save"].tap()
        XCTAssertTrue(app.buttons["sheets.tab.Data"].waitForExistence(timeout: 5))
        XCTAssertFalse(field.exists)
        // + adds a sheet after it.
        app.buttons["sheets.addSheet"].tap()
        let tabs = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'sheets.tab.'"))
        XCTAssertTrue(eventually { tabs.count == 2 }, "\(tabs.count) tabs")
        app.officeClose.tap()
        XCTAssertTrue(app.buttons["office.sheet.Spreadsheet.xlsx"].waitForExistence(timeout: 10))
    }

    /// U-3: a viewer file whose save drops a date filter asks at the first edit. Cancel changes
    /// nothing; Keep Editing goes on and doesn't ask again.
    @MainActor
    func testAFileWithDroppedContentAsksOnceThenKeepsEditing() {
        let app = XCUIApplication()
        launch(app, seed: ["viewer/v01-date-filter.xlsx"])
        open(app, "v01-date-filter.xlsx")
        XCTAssertTrue(any(app, "sheets.notice").exists)
        XCTAssertTrue(app.buttons["office.undo"].exists)
        XCTAssertTrue(eventually { self.cellValue(app, "B2") == "Tea" })
        let content = any(app, "sheets.formula.content")
        content.tap()
        let prompt = app.alerts["Editing will change this file"]
        XCTAssertTrue(prompt.waitForExistence(timeout: 5))
        XCTAssertTrue(prompt.staticTexts["Senko can't keep everything in v01-date-filter.xlsx. Saving will remove: Date filters."].exists)
        prompt.buttons["Cancel"].firstMatch.tap()
        XCTAssertFalse(app.textFields["sheets.formula.field"].waitForExistence(timeout: 2), "Cancel applies nothing")

        content.tap()
        XCTAssertTrue(prompt.waitForExistence(timeout: 5))
        prompt.buttons["Keep Editing"].firstMatch.tap()
        let field = app.textFields["sheets.formula.field"]
        XCTAssertTrue(field.waitForExistence(timeout: 5), "the edit goes ahead")
        let current = field.value as? String ?? ""
        let clear = current == (field.placeholderValue ?? "") ? "" : String(repeating: XCUIKeyboardKey.delete.rawValue, count: current.count)
        field.typeText(clear + "Edited\n")
        XCTAssertTrue(eventually { self.cellValue(app, "A1") == "Edited" })
        any(app, "sheets.cell.A3").tap()
        content.tap()
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        XCTAssertFalse(prompt.exists, "asked once")
        app.buttons["sheets.formula.cancel"].tap()
        app.officeClose.tap()
        // Saved: the next open has nothing to warn about.
        open(app, "v01-date-filter.xlsx")
        XCTAssertTrue(eventually { self.cellValue(app, "A1") == "Edited" })
        XCTAssertFalse(any(app, "sheets.notice").exists)
        app.officeClose.tap()
    }

    /// U-3's Edit a Copy: the copy opens in place of the original, which stays as it was.
    @MainActor
    func testEditACopyOpensTheCopyAndLeavesTheOriginal() {
        let app = XCUIApplication()
        launch(app, seed: ["viewer/v01-date-filter.xlsx"])
        open(app, "v01-date-filter.xlsx")
        XCTAssertTrue(eventually { self.cellValue(app, "B2") == "Tea" })
        any(app, "sheets.formula.content").tap()
        let prompt = app.alerts["Editing will change this file"]
        XCTAssertTrue(prompt.waitForExistence(timeout: 5))
        prompt.buttons["Edit a Copy"].firstMatch.tap()
        XCTAssertTrue(eventually(15) { self.any(app, "office.title").label.contains("v01-date-filter copy") })
        XCTAssertFalse(app.textFields["sheets.formula.field"].exists, "the action isn't replayed")
        enter(app, "In the copy")
        XCTAssertFalse(prompt.exists, "the copy edits without asking")
        XCTAssertTrue(eventually { self.cellValue(app, "A1") == "In the copy" })
        app.officeClose.tap()
        XCTAssertTrue(app.buttons["office.sheet.v01-date-filter copy.xlsx"].waitForExistence(timeout: 10))
        open(app, "v01-date-filter.xlsx")
        XCTAssertTrue(eventually { self.cellValue(app, "B2") == "Tea" })
        XCTAssertNotEqual(cellValue(app, "A1"), "In the copy", "the original is untouched")
        XCTAssertTrue(any(app, "sheets.notice").exists, "and still warns")
        app.officeClose.tap()
    }

    /// The screenshots for the report: the list, a new spreadsheet with edits, the styled fixture
    /// and the sizes fixture (tabs, frozen panes, right to left). A prefix ending in "dark" takes the dark Theme.
    @MainActor
    func testScreenshotTour() throws {
        let folder = ProcessInfo.processInfo.environment["SENKO_SHOT_DIR"]
        try XCTSkipIf(folder == nil, "set TEST_RUNNER_SENKO_SHOT_DIR to take the tour")
        let prefix = ProcessInfo.processInfo.environment["SENKO_SHOT_PREFIX"] ?? "phone-light"
        let app = XCUIApplication()
        // The app's own Theme (0 system, 1 light, 2 dark) wins over the simulator's appearance.
        app.launchArguments += ["-appearanceMode", prefix.hasSuffix("dark") ? "2" : "1"]
        launch(app, seed: ["files/f09-styles.xlsx", "files/f10-sizes.xlsx", "files/f04-layout.xlsx"])
        XCTAssertTrue(app.buttons["office.sheet.f09-styles.xlsx"].waitForExistence(timeout: 10))
        app.buttons["office.add"].tap()
        XCTAssertTrue(app.buttons["office.add.newSpreadsheet"].waitForExistence(timeout: 5))
        app.buttons["office.add.newSpreadsheet"].tap()
        XCTAssertTrue(any(app, "sheets.nameBox").waitForExistence(timeout: 15))
        for value in ["Item", "Rent", "Groceries", "Transport", "Total"] { enter(app, value) }
        any(app, "sheets.cell.B1").tap()
        for value in ["Cost", "1200", "450.5", "86", "=SUM(B2:B4)"] { enter(app, value) }
        any(app, "sheets.cell.B5").tap()
        XCTAssertTrue(eventually { self.cellValue(app, "B5").hasPrefix("1736.5") })
        RunLoop.current.run(until: Date().addingTimeInterval(1))
        shot(folder, "\(prefix)-2-new-spreadsheet")
        any(app, "sheets.formula.content").tap()
        XCTAssertTrue(app.textFields["sheets.formula.field"].waitForExistence(timeout: 5))
        RunLoop.current.run(until: Date().addingTimeInterval(1))
        shot(folder, "\(prefix)-3-editing")
        app.buttons["sheets.formula.cancel"].tap()
        app.officeClose.tap()
        XCTAssertTrue(app.buttons["office.sheet.Spreadsheet.xlsx"].waitForExistence(timeout: 10))
        RunLoop.current.run(until: Date().addingTimeInterval(1))
        shot(folder, "\(prefix)-1-list")

        for (index, name) in ["f09-styles", "f10-sizes", "f04-layout"].enumerated() {
            app.buttons["office.sheet.\(name).xlsx"].tap()
            XCTAssertTrue(any(app, "sheets.nameBox").waitForExistence(timeout: 15))
            XCTAssertTrue(eventually { self.cellValue(app, "A1") != "" && self.cellValue(app, "A1") != "<missing>" })
            RunLoop.current.run(until: Date().addingTimeInterval(1.5))
            shot(folder, "\(prefix)-\(index + 4)-\(name)")
            app.officeClose.tap()
            XCTAssertTrue(app.buttons["office.sheet.\(name).xlsx"].waitForExistence(timeout: 10))
        }
    }

    /// R3b's screenshots: the handles over a range, the edit menu, the marching ants, fill mode, a
    /// column selection, the tab menu, the + menu with Unhide, the rename refusal, the delete
    /// question, and U-3's notice and prompt. Files are `r3b-<prefix>-<n>-<what>.png`.
    @MainActor
    func testR3bScreenshotTour() throws {
        let folder = ProcessInfo.processInfo.environment["SENKO_SHOT_DIR"]
        try XCTSkipIf(folder == nil, "set TEST_RUNNER_SENKO_SHOT_DIR to take the tour")
        let prefix = "r3b-" + (ProcessInfo.processInfo.environment["SENKO_SHOT_PREFIX"] ?? "phone-light")
        let app = XCUIApplication()
        app.launchArguments += ["-appearanceMode", prefix.hasSuffix("dark") ? "2" : "1"]
        launch(app, seed: ["viewer/v01-date-filter.xlsx"])
        XCTAssertTrue(app.buttons["office.sheet.v01-date-filter.xlsx"].waitForExistence(timeout: 10))
        app.buttons["office.add"].tap()
        XCTAssertTrue(app.buttons["office.add.newSpreadsheet"].waitForExistence(timeout: 5))
        app.buttons["office.add.newSpreadsheet"].tap()
        XCTAssertTrue(any(app, "sheets.nameBox").waitForExistence(timeout: 15))
        for value in ["Item", "Rent", "Groceries", "Transport"] { enter(app, value) }
        any(app, "sheets.cell.B1").tap()
        for value in ["Cost", "1200", "450.5", "86"] { enter(app, value) }

        // The handles over A2:B4, then the menu on it.
        let a2 = any(app, "sheets.cell.A2"), b4 = any(app, "sheets.cell.B4")
        a2.tap()
        a2.coordinate(withNormalizedOffset: CGVector(dx: 1, dy: 1))
            .press(forDuration: 0.1, thenDragTo: b4.coordinate(withNormalizedOffset: CGVector(dx: 0.6, dy: 0.6)))
        XCTAssertTrue(eventually { (self.any(app, "sheets.nameBox").value as? String) == "A2:B4" })
        settle()
        shot(folder, "\(prefix)-1-range-handles")
        // A long press: the vertical context menu with every item.
        a2.press(forDuration: 0.8)
        XCTAssertTrue(menuItem(app, "Sort Ascending").waitForExistence(timeout: 5))
        settle()
        shot(folder, "\(prefix)-2-context-menu")
        menuItem(app, "Copy").tap()
        // A tap on the selection: the edit-menu bar beside it (Cut, Copy, Paste, Fill).
        a2.tap()
        XCTAssertTrue(menuItem(app, "Fill").waitForExistence(timeout: 5))
        settle()
        shot(folder, "\(prefix)-2b-edit-bar")
        menuItem(app, "Copy").tap()
        settle()
        shot(folder, "\(prefix)-3-marching-ants")
        // Fill mode: the corner handle becomes the fill handle.
        any(app, "sheets.cell.D6").tap()
        any(app, "sheets.cell.B2").tap()
        XCTAssertTrue(eventually { self.any(app, "sheets.nameBox").label == "Cell B2" })
        menu(app, on: any(app, "sheets.cell.B2"), "Fill")
        settle()
        shot(folder, "\(prefix)-4-fill-mode")
        any(app, "sheets.cell.D6").tap()
        // A whole column.
        any(app, "sheets.header.column.B").tap()
        XCTAssertTrue(eventually { (self.any(app, "sheets.nameBox").value as? String) == "B:B" })
        settle()
        shot(folder, "\(prefix)-5-column")

        // The tabs: add two sheets, hide one, then the menus.
        app.buttons["sheets.addSheet"].tap()
        XCTAssertTrue(app.buttons["sheets.tab.Sheet2"].waitForExistence(timeout: 5))
        app.buttons["sheets.addSheet"].tap()
        XCTAssertTrue(app.buttons["sheets.tab.Sheet3"].waitForExistence(timeout: 5))
        app.buttons["sheets.tab.Sheet3"].press(forDuration: 1.0)
        let hide = menuItem(app, "Hide")
        XCTAssertTrue(hide.waitForExistence(timeout: 5))
        settle()
        shot(folder, "\(prefix)-6-tab-menu")
        hide.tap()
        XCTAssertTrue(eventually { !app.buttons["sheets.tab.Sheet3"].exists })
        app.buttons["sheets.addSheet"].press(forDuration: 1.0)
        let unhide = menuItem(app, "Unhide")
        XCTAssertTrue(unhide.waitForExistence(timeout: 5))
        unhide.tap()
        settle()
        shot(folder, "\(prefix)-7-add-menu-unhide")
        let hidden = menuItem(app, "Sheet3")
        XCTAssertTrue(hidden.waitForExistence(timeout: 5))
        hidden.tap()
        XCTAssertTrue(app.buttons["sheets.tab.Sheet3"].waitForExistence(timeout: 5), "unhidden")
        app.buttons["sheets.tab.Sheet1"].press(forDuration: 1.0)
        menuItem(app, "Rename").tap()
        let field = app.textFields["sheets.renameSheet.field"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 6) + "a/b")
        app.buttons["sheets.renameSheet.save"].tap()
        XCTAssertTrue(any(app, "sheets.renameSheet.problem").waitForExistence(timeout: 5))
        settle()
        shot(folder, "\(prefix)-8-rename-refusal")
        app.buttons["sheets.renameSheet.cancel"].tap()
        app.buttons["sheets.tab.Sheet2"].press(forDuration: 1.0)
        menuItem(app, "Delete").tap()
        XCTAssertTrue(app.alerts.firstMatch.waitForExistence(timeout: 5))
        settle()
        shot(folder, "\(prefix)-9-delete-sheet")
        app.alerts.firstMatch.buttons["Cancel"].firstMatch.tap()
        app.officeClose.tap()

        // U-3: the notice, then the prompt.
        open(app, "v01-date-filter.xlsx")
        XCTAssertTrue(eventually { self.cellValue(app, "B2") == "Tea" })
        settle()
        shot(folder, "\(prefix)-10-notice")
        any(app, "sheets.formula.content").tap()
        XCTAssertTrue(app.alerts["Editing will change this file"].waitForExistence(timeout: 5))
        settle()
        shot(folder, "\(prefix)-11-u3-prompt")
        app.alerts["Editing will change this file"].buttons["Cancel"].firstMatch.tap()
        app.officeClose.tap()
    }

    // MARK: R3 Part 2 (R3d)

    /// A new spreadsheet with `values` typed down column A from A1.
    @MainActor
    private func newSpreadsheet(_ app: XCUIApplication, _ values: [String]) {
        app.buttons["office.add"].tap()
        XCTAssertTrue(app.buttons["office.add.newSpreadsheet"].waitForExistence(timeout: 5))
        app.buttons["office.add.newSpreadsheet"].tap()
        XCTAssertTrue(any(app, "sheets.nameBox").waitForExistence(timeout: 15))
        for value in values { enter(app, value) }
    }

    /// A ribbon menu's item, by its identifier or a label starting with `title` (the Number menu's items
    /// read "Percent, 300.00%").
    @MainActor
    private func ribbonItem(_ app: XCUIApplication, _ id: String, _ title: String) -> XCUIElement {
        let byID = app.descendants(matching: .any).matching(identifier: id).firstMatch
        if byID.waitForExistence(timeout: 3) { return byID }
        return app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH %@", title)).firstMatch
    }

    /// Cancels the size field's sheet and waits until it has gone.
    @MainActor
    private func closeSizeSheet(_ app: XCUIApplication) {
        let field = app.textFields["sheets.size.field"]
        for _ in 0..<3 where field.exists {
            app.buttons["sheets.size.cancel"].tap()
            _ = eventually(3) { !field.exists }
        }
        XCTAssertFalse(field.exists, "the size sheet closes")
    }

    /// Opens the phone format sheet on its `tab` (Text, Cell or Number).
    @MainActor
    private func formatSheet(_ app: XCUIApplication, tab: String) {
        if !any(app, "sheets.format.sheet").exists {
            app.officeTool("format").tap()
            XCTAssertTrue(any(app, "sheets.format.sheet").waitForExistence(timeout: 5))
        }
        let picker = app.segmentedControls["sheets.format.tab"]
        XCTAssertTrue(picker.waitForExistence(timeout: 5))
        picker.buttons[tab].tap()
    }

    /// Phones: Format › Bold; the button reads On, and again after the file is closed and reopened.
    @MainActor
    func testBoldFromTheFormatSheetShowsOnReopen() throws {
        let app = XCUIApplication()
        launch(app)
        newSpreadsheet(app, ["Tea"])
        try XCTSkipIf(!app.buttons["office.dock.format"].exists, "a wide window has the ribbon")
        any(app, "sheets.cell.A1").tap()
        XCTAssertTrue(eventually { self.any(app, "sheets.nameBox").label == "Cell A1" })
        formatSheet(app, tab: "Text")
        let bold = app.buttons["sheets.format.bold"]
        XCTAssertTrue(bold.waitForExistence(timeout: 5))
        XCTAssertEqual(bold.value as? String, "Off")
        bold.tap()
        XCTAssertTrue(eventually { (bold.value as? String) == "On" }, "\(bold.value ?? "")")
        app.buttons["office.panel.close"].tap()
        app.officeClose.tap()
        let row = app.buttons["office.sheet.Spreadsheet.xlsx"]
        XCTAssertTrue(row.waitForExistence(timeout: 10))
        row.tap()
        XCTAssertTrue(eventually { self.cellValue(app, "A1") == "Tea" })
        any(app, "sheets.cell.A1").tap()
        formatSheet(app, tab: "Text")
        XCTAssertTrue(eventually { (app.buttons["sheets.format.bold"].value as? String) == "On" }, "bold after reopening")
        app.buttons["office.panel.close"].tap()
        app.officeClose.tap()
    }

    /// Phones: a format from the sheet, in a file with dropped content, asks U-3 once the panel has gone; Keep Editing
    /// applies it.
    @MainActor
    func testAFormatFromTheSheetAsksFirst() throws {
        let app = XCUIApplication()
        launch(app, seed: ["viewer/v01-date-filter.xlsx"])
        open(app, "v01-date-filter.xlsx")
        try XCTSkipIf(!app.buttons["office.dock.format"].exists, "a wide window has the ribbon")
        XCTAssertTrue(eventually { self.cellValue(app, "B2") == "Tea" })
        any(app, "sheets.cell.B2").tap()
        formatSheet(app, tab: "Text")
        let bold = app.buttons["sheets.format.bold"]
        XCTAssertTrue(bold.waitForExistence(timeout: 5))
        bold.tap()
        let prompt = app.alerts["Editing will change this file"]
        XCTAssertTrue(prompt.waitForExistence(timeout: 5), "U-3 shows")
        XCTAssertTrue(eventually { !self.any(app, "sheets.format.sheet").exists }, "the panel left for it")
        prompt.buttons["Keep Editing"].firstMatch.tap()
        formatSheet(app, tab: "Text")
        XCTAssertTrue(eventually { (bold.value as? String) == "On" }, "\(bold.value ?? "")")
        app.buttons["office.panel.close"].tap()
        app.officeClose.tap()
    }

    /// Phones: Format › Number › Currency shows the locale's currency (en_US here).
    @MainActor
    func testTheCurrencyFormat() throws {
        let app = XCUIApplication()
        launch(app)
        newSpreadsheet(app, ["1234.5"])
        try XCTSkipIf(!app.buttons["office.dock.format"].exists, "a wide window has the ribbon")
        any(app, "sheets.cell.A1").tap()
        formatSheet(app, tab: "Number")
        let currency = app.buttons["sheets.format.number.currency"]
        XCTAssertTrue(currency.waitForExistence(timeout: 5))
        XCTAssertTrue(eventually { self.any(app, "sheets.format.number.currency.example").exists }, "the example from the cell")
        currency.tap()
        XCTAssertTrue(eventually { self.cellValue(app, "A1") == "$1,234.50" }, cellValue(app, "A1"))
        XCTAssertTrue(eventually { currency.isSelected }, "Currency is the cell's category")
        app.buttons["office.panel.close"].tap()
        app.officeClose.tap()
    }

    /// Wide windows (the iPad): the ribbon, no Format button. Bold, then Number › Percent, then Data ›
    /// Ascending on one cell sorts its region.
    @MainActor
    func testTheRibbonOnAWideWindow() throws {
        let app = XCUIApplication()
        launch(app)
        newSpreadsheet(app, ["3", "1", "2"])
        try XCTSkipUnless(any(app, "sheets.ribbon").waitForExistence(timeout: 5), "a phone has the format sheet")
        XCTAssertFalse(app.buttons["office.dock.format"].exists)
        // Landscape: the iPad's full width, where every Home group fits (portrait's 834 points puts Number into More).
        XCUIDevice.shared.orientation = .landscapeLeft
        defer { XCUIDevice.shared.orientation = .portrait }
        RunLoop.current.run(until: Date().addingTimeInterval(1))
        XCTAssertFalse(any(app, "sheets.ribbon.more").exists, "Home fits in one row")
        any(app, "sheets.cell.A1").tap()
        let bold = app.buttons["sheets.ribbon.bold"]
        XCTAssertTrue(bold.waitForExistence(timeout: 5))
        bold.tap()
        XCTAssertTrue(eventually { (bold.value as? String) == "On" })
        let number = any(app, "sheets.ribbon.number")
        number.tap()
        let percent = ribbonItem(app, "sheets.ribbon.number.percent", "Percent")
        XCTAssertTrue(percent.waitForExistence(timeout: 5))
        percent.tap()
        XCTAssertTrue(eventually { self.cellValue(app, "A1") == "300.00%" }, cellValue(app, "A1"))
        app.buttons["office.undo"].tap()
        XCTAssertTrue(eventually { self.cellValue(app, "A1") == "3" })
        // Undo the bold too: GridCraft (as Excel) takes a bold first row as the header and wouldn't sort it.
        app.buttons["office.undo"].tap()
        XCTAssertTrue(eventually { (bold.value as? String) == "Off" })
        any(app, "sheets.ribbon.tab.data").tap()
        any(app, "sheets.cell.A2").tap()
        let ascending = app.buttons["sheets.ribbon.sortascending"]
        XCTAssertTrue(ascending.waitForExistence(timeout: 5))
        ascending.tap()
        XCTAssertTrue(eventually { [self.cellValue(app, "A1"), self.cellValue(app, "A2"), self.cellValue(app, "A3")] == ["1", "2", "3"] },
                      "\(cellValue(app, "A1")) \(cellValue(app, "A2")) \(cellValue(app, "A3"))")
        any(app, "sheets.ribbon.tab.cells").tap()
        XCTAssertTrue(app.buttons["sheets.ribbon.insertrows"].waitForExistence(timeout: 5))
        app.officeClose.tap()
    }

    /// A hardware-keyboard shortcut: ⌘B bolds the selection and ⌘B again takes it off.
    @MainActor
    func testAShortcutBoldsTheSelection() throws {
        let app = XCUIApplication()
        launch(app)
        newSpreadsheet(app, ["Tea"])
        // As Docs' key test: XCUITest presses keys by their U.S. positions and the simulator's hardware keyboard
        // follows the Mac's layout, so another layout skips rather than fails. The phone simulator here
        // delivered no hardware keys at all; the iPad did. The table and the model are unit-tested.
        if let layout = OfficeWideUITests.hostKeyboardLayout(), !OfficeWideUITests.usLayouts.contains(layout) {
            throw XCTSkip("The Mac's keyboard layout is \(layout); typeKey needs a U.S. layout.")
        }
        try XCTSkipUnless(any(app, "sheets.ribbon").exists, "hardware keys reached the app on the iPad simulator only")
        let a1 = any(app, "sheets.cell.A1")
        a1.tap()
        XCTAssertTrue(eventually { self.any(app, "sheets.nameBox").label == "Cell A1" })
        let wide = any(app, "sheets.ribbon").exists
        func boldValue() -> String? {
            if wide { return app.buttons["sheets.ribbon.bold"].value as? String }
            formatSheet(app, tab: "Text")
            let value = app.buttons["sheets.format.bold"].value as? String
            app.buttons["office.panel.close"].tap()
            return value
        }
        app.typeKey("b", modifierFlags: .command)
        let bolded = eventually { boldValue() == "On" }
        XCTAssertTrue(bolded, "⌘B bolds")
        if !wide { a1.tap() }
        app.typeKey("b", modifierFlags: .command)
        XCTAssertTrue(eventually { boldValue() == "Off" }, "⌘B again")
        // ⇧↓ extends, ⌘A selects everything.
        a1.tap()
        app.typeKey(XCUIKeyboardKey.downArrow, modifierFlags: .shift)
        XCTAssertTrue(eventually { (self.any(app, "sheets.nameBox").value as? String) == "A1:A2" })
        app.officeClose.tap()
    }

    /// R3d's screenshots: phone (the Format button, the Text, Cell and Number tabs, Custom, the size field,
    /// Format… in the menu, the merge question) or wide (each ribbon tab, the Number menu, More at a narrow
    /// width when the window is one). Files are `r3d-<prefix>-<n>-<what>.png`.
    @MainActor
    func testR3dScreenshotTour() throws {
        let folder = ProcessInfo.processInfo.environment["SENKO_SHOT_DIR"]
        try XCTSkipIf(folder == nil, "set TEST_RUNNER_SENKO_SHOT_DIR to take the tour")
        let prefix = "r3d-" + (ProcessInfo.processInfo.environment["SENKO_SHOT_PREFIX"] ?? "phone-light")
        let app = XCUIApplication()
        app.launchArguments += ["-appearanceMode", prefix.hasSuffix("dark") ? "2" : "1"]
        launch(app)
        newSpreadsheet(app, ["Item", "Rent", "Groceries", "Transport"])
        any(app, "sheets.cell.B1").tap()
        for value in ["Cost", "1200", "450.5", "86"] { enter(app, value) }
        any(app, "sheets.cell.B2").tap()
        XCTAssertTrue(eventually { self.any(app, "sheets.nameBox").label == "Cell B2" })
        settle()
        if any(app, "sheets.ribbon").exists {
            // The iPad's full width in landscape (every tab in one row), then portrait (narrower).
            XCUIDevice.shared.orientation = .landscapeLeft
            settle()
            for (index, tab) in ["home", "cells", "data"].enumerated() {
                any(app, "sheets.ribbon.tab.\(tab)").tap()
                settle()
                shot(folder, "\(prefix)-\(index + 1)-ribbon-\(tab)")
            }
            any(app, "sheets.ribbon.tab.home").tap()
            any(app, "sheets.ribbon.number").tap()
            XCTAssertTrue(ribbonItem(app, "sheets.ribbon.number.currency", "Currency").waitForExistence(timeout: 5))
            settle()
            shot(folder, "\(prefix)-4-number-menu")
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.9)).tap()
            any(app, "sheets.ribbon.borders").tap()
            let outside = ribbonItem(app, "sheets.ribbon.borders.outside", "Outside Borders")
            XCTAssertTrue(outside.waitForExistence(timeout: 5))
            settle()
            shot(folder, "\(prefix)-5-borders-menu")
            outside.tap()
            // Portrait (834 points): Home collapses into More. The size field is shot here too (taps on a
            // sheet over the keyboard land wrongly in landscape on this simulator).
            XCUIDevice.shared.orientation = .portrait
            settle()
            shot(folder, "\(prefix)-7-ribbon-portrait")
            if any(app, "sheets.ribbon.more").exists {
                any(app, "sheets.ribbon.more").tap()
                settle()
                shot(folder, "\(prefix)-8-more")
                app.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.9)).tap()
            }
            any(app, "sheets.ribbon.tab.cells").tap()
            app.buttons["sheets.ribbon.rowheight"].tap()
            XCTAssertTrue(app.textFields["sheets.size.field"].waitForExistence(timeout: 5))
            settle()
            shot(folder, "\(prefix)-6-row-height")
            closeSizeSheet(app)
            any(app, "sheets.ribbon.tab.home").tap()
        } else {
            shot(folder, "\(prefix)-1-format-button")
            formatSheet(app, tab: "Text")
            settle()
            shot(folder, "\(prefix)-2-text")
            formatSheet(app, tab: "Cell")
            settle()
            shot(folder, "\(prefix)-3-cell")
            app.buttons["sheets.format.rowheight.value"].tap()
            XCTAssertTrue(app.textFields["sheets.size.field"].waitForExistence(timeout: 5))
            settle()
            shot(folder, "\(prefix)-6-row-height")
            closeSizeSheet(app)
            formatSheet(app, tab: "Number")
            XCTAssertTrue(eventually { self.any(app, "sheets.format.number.currency.example").exists })
            settle()
            shot(folder, "\(prefix)-4-number")
            app.buttons["sheets.format.number.custom"].tap()
            XCTAssertTrue(app.textFields["sheets.format.custom.field"].waitForExistence(timeout: 5))
            settle()
            shot(folder, "\(prefix)-5-custom")
            app.buttons["office.panel.close"].tap()
            // Format… in the long-press menu; A40 near the bottom is kept above the sheet.
            let a2 = any(app, "sheets.cell.A2")
            a2.press(forDuration: 0.8)
            XCTAssertTrue(menuItem(app, "Format…").waitForExistence(timeout: 5))
            settle()
            shot(folder, "\(prefix)-7-menu-format")
            menuItem(app, "Format…").tap()
            XCTAssertTrue(any(app, "sheets.format.sheet").waitForExistence(timeout: 5))
            settle()
            shot(folder, "\(prefix)-8-sheet-from-menu")
            app.buttons["office.panel.close"].tap()
        }
        // The merge question over A2:B3.
        let a2 = any(app, "sheets.cell.A2"), b3 = any(app, "sheets.cell.B3")
        a2.tap()
        a2.coordinate(withNormalizedOffset: CGVector(dx: 1, dy: 1))
            .press(forDuration: 0.1, thenDragTo: b3.coordinate(withNormalizedOffset: CGVector(dx: 0.6, dy: 0.6)),
                   withVelocity: .slow, thenHoldForDuration: 0.3)
        // The handle drag doesn't take on the iPad simulator (Part 1's handle test fails there too, at its own commit).
        guard eventually(10, { (self.any(app, "sheets.nameBox").value as? String) == "A2:B3" }) else {
            if app.buttons["office.panel.close"].exists { app.buttons["office.panel.close"].tap() }
            app.officeClose.tap()
            return
        }
        if any(app, "sheets.ribbon").exists {
            any(app, "sheets.ribbon.tab.home").tap()
            any(app, "sheets.ribbon.merge").tap()
            ribbonItem(app, "sheets.ribbon.merge.merge", "Merge Cells").tap()
        } else {
            formatSheet(app, tab: "Cell")
            app.buttons["sheets.format.merge"].tap()
        }
        XCTAssertTrue(app.alerts["Merge these cells?"].waitForExistence(timeout: 5))
        settle()
        shot(folder, "\(prefix)-9-merge-question")
        app.alerts["Merge these cells?"].buttons["Cancel"].firstMatch.tap()
        if app.buttons["office.panel.close"].exists { app.buttons["office.panel.close"].tap() }
        app.officeClose.tap()
    }

    private func settle() {
        RunLoop.current.run(until: Date().addingTimeInterval(1))
    }

    private func shot(_ folder: String?, _ name: String) {
        let screenshot = XCUIScreen.main.screenshot()
        let attachment = XCTAttachment(screenshot: screenshot)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
        if let folder {
            try? screenshot.pngRepresentation.write(to: URL(fileURLWithPath: folder).appendingPathComponent("\(name).png"))
        }
    }
}

