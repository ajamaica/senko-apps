import XCTest

/// R5 wave 1 on iOS (R5b), one flow per item: Fill Series from the menu and the ribbon, the ribbon's on
/// state, Export as PDF and Print, Import into New Spreadsheet, "Open in Senko" for a CSV, and Settings ›
/// About › Open-Source Licenses. Runs on the iPad simulator (the ribbon and hardware keys) and the phone.
/// `SENKO_SHOT_DIR` (TEST_RUNNER_SENKO_SHOT_DIR) saves screenshots as `r5b-<prefix>-<what>.png`, with
/// `SENKO_SHOT_PREFIX` (TEST_RUNNER_SENKO_SHOT_PREFIX) such as `ipad-light` or `ipad-dark`.
final class OfficeSheetsR5UITests: XCTestCase {
    private static let sheets = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().appendingPathComponent("shared/sheets")
    private let folder = ProcessInfo.processInfo.environment["SENKO_SHOT_DIR"]
    private let prefix = "r5b-" + (ProcessInfo.processInfo.environment["SENKO_SHOT_PREFIX"] ?? "light")
    private var dark: Bool { prefix.hasSuffix("dark") }

    override func setUp() {
        super.setUp()
        continueAfterFailure = false
    }

    @MainActor
    private func launch(_ app: XCUIApplication, extra: [String] = [], office: Bool = true) {
        app.launchArguments += ["-AppleLanguages", "(en)", "-AppleLocale", "en_US", "-launchScreen", "3",
                                "-permissionWelcomeCompletedV2", "YES", "-appearanceMode", dark ? "2" : "1",
                                "-officeDocumentsTestFolder", "office-uitest-\(UUID().uuidString)"] + extra
        XCUIDevice.shared.orientation = .portrait
        app.launch()
        guard office else { return }
        XCTAssertTrue(app.buttons["home.office"].waitForExistence(timeout: 30))
        app.buttons["home.office"].tap()
        let sheetsTab = app.descendants(matching: .any).matching(identifier: "office.kind").firstMatch.buttons["Sheets"]
        XCTAssertTrue(sheetsTab.waitForExistence(timeout: 10))
        sheetsTab.tap()
    }

    @MainActor
    private func any(_ app: XCUIApplication, _ id: String) -> XCUIElement {
        app.descendants(matching: .any)[id]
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
    private func enter(_ app: XCUIApplication, _ input: String) {
        let content = any(app, "sheets.formula.content")
        XCTAssertTrue(content.waitForExistence(timeout: 10))
        content.tap()
        let field = app.textFields["sheets.formula.field"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.typeText(input + "\n")
        XCTAssertTrue(content.waitForExistence(timeout: 5))
    }

    @MainActor
    private func cellValue(_ app: XCUIApplication, _ a1: String) -> String {
        let cell = any(app, "sheets.cell.\(a1)")
        guard cell.waitForExistence(timeout: 10) else { return "<missing>" }
        return cell.value as? String ?? ""
    }

    @MainActor
    private func newSpreadsheet(_ app: XCUIApplication, _ values: [String]) {
        app.buttons["office.add"].tap()
        XCTAssertTrue(app.buttons["office.add.newSpreadsheet"].waitForExistence(timeout: 5))
        app.buttons["office.add.newSpreadsheet"].tap()
        XCTAssertTrue(any(app, "sheets.nameBox").waitForExistence(timeout: 15))
        for value in values { enter(app, value) }
    }

    /// A menu item by its identifier, else by its title.
    @MainActor
    private func item(_ app: XCUIApplication, _ id: String, _ title: String) -> XCUIElement {
        let byID = app.descendants(matching: .any).matching(identifier: id).firstMatch
        if byID.waitForExistence(timeout: 3) { return byID }
        for candidate in [app.menuItems[title], app.buttons[title]] where candidate.exists { return candidate }
        return app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH %@", title)).firstMatch
    }

    private func settle(_ seconds: TimeInterval = 1) {
        RunLoop.current.run(until: Date().addingTimeInterval(seconds))
    }

    @MainActor
    private func shot(_ name: String) {
        let screenshot = XCUIScreen.main.screenshot()
        let attachment = XCTAttachment(screenshot: screenshot)
        attachment.name = "\(prefix)-\(name)"
        attachment.lifetime = .keepAlways
        add(attachment)
        if let folder {
            try? screenshot.pngRepresentation.write(to: URL(fileURLWithPath: folder).appendingPathComponent("\(prefix)-\(name).png"))
        }
    }

    /// Selects A1:A‹rows› with the keyboard (iPad) or the menu's range handles' stand-in: ⇧↓.
    @MainActor
    private func selectColumnA(_ app: XCUIApplication, rows: Int) throws {
        any(app, "sheets.cell.A1").tap()
        XCTAssertTrue(eventually { self.any(app, "sheets.nameBox").label == "Cell A1" })
        try XCTSkipUnless(any(app, "sheets.ribbon").exists, "hardware keys reach the app on the iPad simulator only")
        for _ in 1..<rows { app.typeKey(XCUIKeyboardKey.downArrow, modifierFlags: .shift) }
        XCTAssertTrue(eventually { (self.any(app, "sheets.nameBox").value as? String) == "A1:A\(rows)" })
    }

    // MARK: 1. Fill Series

    @MainActor
    func testFillSeriesFromTheMenuAndTheDataTab() throws {
        let app = XCUIApplication()
        launch(app)
        newSpreadsheet(app, ["1"])
        try selectColumnA(app, rows: 5)
        any(app, "sheets.cell.A1").press(forDuration: 0.8)
        let series = item(app, "sheets.menu.fillSeries", "Series…")
        XCTAssertTrue(series.waitForExistence(timeout: 5), "Series… is in the menu")
        shot("1-menu-series")
        series.tap()
        XCTAssertTrue(any(app, "sheets.series").waitForExistence(timeout: 5))
        let step = app.textFields["sheets.series.step"]
        XCTAssertTrue(step.waitForExistence(timeout: 5))
        // Select the "1" the field starts with, and type over it.
        step.doubleTap()
        step.typeText("2")
        XCTAssertTrue(eventually(3) { (step.value as? String) == "2" }, "\(step.value ?? "nil")")
        settle(0.5)
        shot("1-series-dialog")
        app.buttons["sheets.series.fill"].tap()
        XCTAssertTrue(eventually { self.cellValue(app, "A5") == "9" }, cellValue(app, "A5"))
        XCTAssertEqual(cellValue(app, "A3"), "5")
        app.buttons["sheets.undo"].tap()
        XCTAssertTrue(eventually { self.cellValue(app, "A5") == "" }, "one undo takes the series back")

        // Data › Fill › Series…: a date series, then Cancel.
        any(app, "sheets.ribbon.tab.data").tap()
        let ribbonSeries = app.buttons["sheets.ribbon.fillseries"]
        XCTAssertTrue(ribbonSeries.waitForExistence(timeout: 5))
        shot("1-ribbon-data-series")
        ribbonSeries.tap()
        XCTAssertTrue(any(app, "sheets.series").waitForExistence(timeout: 5))
        app.buttons["Date"].firstMatch.tap()
        XCTAssertTrue(any(app, "sheets.series.unit").waitForExistence(timeout: 5), "a date series asks for its unit")
        settle(0.5)
        shot("1-series-date")
        app.buttons["sheets.series.cancel"].tap()
        XCTAssertTrue(eventually { !self.any(app, "sheets.series").exists })
        XCTAssertEqual(cellValue(app, "A2"), "", "Cancel fills nothing")
        app.buttons["sheets.back"].tap()
    }

    /// Fix round 1, I2: from one cell, Series… grows to the stop (no range to select first, so it runs on
    /// the phone too); a step out of range is refused in the dialog.
    @MainActor
    func testSeriesFromOneCellGrowsToTheStop() throws {
        let app = XCUIApplication()
        launch(app)
        newSpreadsheet(app, ["1"])
        any(app, "sheets.cell.A1").tap()
        XCTAssertTrue(eventually { self.any(app, "sheets.nameBox").label == "Cell A1" })
        any(app, "sheets.cell.A1").press(forDuration: 0.8)
        let series = item(app, "sheets.menu.fillSeries", "Series…")
        XCTAssertTrue(series.waitForExistence(timeout: 5), "Series… is offered on one cell")
        series.tap()
        XCTAssertTrue(any(app, "sheets.series").waitForExistence(timeout: 5))
        let step = app.textFields["sheets.series.step"]
        XCTAssertTrue(step.waitForExistence(timeout: 5))
        step.doubleTap()
        step.typeText("1e20")
        app.buttons["sheets.series.fill"].tap()
        let problem = any(app, "sheets.series.problem")
        XCTAssertTrue(problem.waitForExistence(timeout: 5), "a step out of range is refused in the dialog")
        shot("fr1-series-step-refused")
        step.doubleTap()
        step.typeText("1")
        XCTAssertTrue(eventually(3) { (step.value as? String) == "1" }, "\(step.value ?? "nil")")
        let stop = app.textFields["sheets.series.stop"]
        stop.tap()
        stop.typeText("12")
        settle(0.5)
        shot("fr1-series-one-cell")
        app.buttons["sheets.series.fill"].tap()
        XCTAssertTrue(eventually { self.cellValue(app, "A12") == "12" }, cellValue(app, "A12"))
        XCTAssertEqual(cellValue(app, "A13"), "")
        XCTAssertTrue(eventually { (self.any(app, "sheets.nameBox").value as? String) == "A1:A12" },
                      "\(any(app, "sheets.nameBox").value ?? "nil")")
        app.buttons["sheets.back"].tap()
    }

    // MARK: 2. The ribbon's on state

    @MainActor
    func testUnderlineAndWrapShowTheirOnState() throws {
        let app = XCUIApplication()
        launch(app)
        newSpreadsheet(app, ["Tea"])
        try XCTSkipUnless(any(app, "sheets.ribbon").waitForExistence(timeout: 5), "a phone has the format sheet")
        XCUIDevice.shared.orientation = .landscapeLeft
        defer { XCUIDevice.shared.orientation = .portrait }
        settle()
        any(app, "sheets.cell.A1").tap()
        let underline = any(app, "sheets.ribbon.underline")
        XCTAssertTrue(underline.waitForExistence(timeout: 5))
        XCTAssertEqual(underline.value as? String ?? "", "")
        underline.tap()
        let strike = item(app, "sheets.ribbon.underline.strike", "Strikethrough")
        XCTAssertTrue(strike.waitForExistence(timeout: 5))
        strike.tap()
        XCTAssertTrue(eventually { (underline.value as? String) == "Strikethrough" }, "\(underline.value ?? "nil")")
        shot("2-ribbon-underline-lit")
        underline.tap()
        XCTAssertTrue(item(app, "sheets.ribbon.underline.strike", "Strikethrough").waitForExistence(timeout: 5))
        settle(0.5)
        shot("2-ribbon-underline-menu")
        app.typeKey(XCUIKeyboardKey.escape, modifierFlags: [])
        if item(app, "sheets.ribbon.underline.strike", "Strikethrough").exists { any(app, "sheets.formula.content").tap() }

        let align = any(app, "sheets.ribbon.align")
        align.tap()
        let wrap = item(app, "sheets.ribbon.align.wrap", "Wrap Text")
        XCTAssertTrue(wrap.waitForExistence(timeout: 5))
        wrap.tap()
        XCTAssertTrue(eventually { (align.value as? String) == "Wrap Text" }, "\(align.value ?? "nil")")
        align.tap()
        XCTAssertTrue(item(app, "sheets.ribbon.align.wrap", "Wrap Text").waitForExistence(timeout: 5))
        settle(0.5)
        shot("2-ribbon-align-menu")
        app.typeKey(XCUIKeyboardKey.escape, modifierFlags: [])
        settle(0.5)
        app.buttons["sheets.back"].tap()
    }

    // MARK: 3. Export as PDF and Print

    @MainActor
    func testExportAsPDFAndPrint() throws {
        let app = XCUIApplication()
        launch(app)
        newSpreadsheet(app, ["Rent", "1200"])
        let wide = any(app, "sheets.ribbon").exists
        func openShare() {
            if wide {
                any(app, "sheets.share").tap()
            } else {
                any(app, "sheets.more").tap()
                item(app, "sheets.more.share", "Share").tap()
            }
        }
        openShare()
        let pdf = item(app, "sheets.share.pdf", "Export as PDF")
        XCTAssertTrue(pdf.waitForExistence(timeout: 5))
        XCTAssertTrue(item(app, "sheets.share.print", "Print").exists)
        shot("3-share-menu")
        pdf.tap()
        // The PDF options come first (scope, fit, orientation, paper), then the share sheet.
        let go = app.buttons["sheets.pdf.go"]
        XCTAssertTrue(go.waitForExistence(timeout: 10), "the PDF options")
        go.tap()
        // The share sheet names the PDF.
        let named = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", "Spreadsheet")).firstMatch
        XCTAssertTrue(app.otherElements["ActivityListView"].waitForExistence(timeout: 15) || named.waitForExistence(timeout: 5))
        settle(2)
        shot("3-pdf-share-sheet")
        // The share sheet's close button, else a swipe down on the sheet itself.
        // Inside the share sheet: the first "Close" in the app is Office's own, under it (office.close).
        let close = app.otherElements["ActivityListView"].buttons
            .matching(NSPredicate(format: "label == %@ OR identifier == %@", "Close", "Close")).firstMatch
        for _ in 0..<3 where app.otherElements["ActivityListView"].exists {
            if close.exists && close.isHittable { close.tap() } else { app.otherElements["ActivityListView"].swipeDown(velocity: .fast) }
            _ = eventually(4) { !app.otherElements["ActivityListView"].exists }
        }
        XCTAssertTrue(eventually { !app.otherElements["ActivityListView"].exists })

        openShare()
        item(app, "sheets.share.print", "Print").tap()
        // Print goes through the same options, its button reading Print.
        XCTAssertTrue(go.waitForExistence(timeout: 10), "the print options")
        go.tap()
        let printPanel = app.descendants(matching: .any).matching(NSPredicate(format: "label == %@ OR identifier == %@", "Print", "Print")).firstMatch
        XCTAssertTrue(app.navigationBars.matching(NSPredicate(format: "identifier CONTAINS %@", "Option")).firstMatch.waitForExistence(timeout: 15)
                      || printPanel.waitForExistence(timeout: 5), "the print panel shows")
        settle()
        shot("3-print-panel")
        let cancel = app.buttons["Cancel"].firstMatch
        if cancel.exists { cancel.tap() } else { app.swipeDown() }
        settle()
        if app.buttons["sheets.back"].isHittable { app.buttons["sheets.back"].tap() }
    }

    // MARK: 4. CSV import

    @MainActor
    func testImportIntoNewSpreadsheetMakesAWorkbook() throws {
        let csv = Self.sheets.appendingPathComponent("files/f08-data.csv")
        let app = XCUIApplication()
        launch(app, extra: ["-officeTestPickedFile", csv.path])
        app.buttons["office.add"].tap()
        let importSpreadsheet = app.buttons["office.add.importSpreadsheet"]
        XCTAssertTrue(importSpreadsheet.waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["office.add.import"].exists)
        shot("4-add-menu")
        importSpreadsheet.tap()
        XCTAssertTrue(any(app, "sheets.nameBox").waitForExistence(timeout: 15))
        XCTAssertTrue(eventually { self.cellValue(app, "A1") == "Region" }, cellValue(app, "A1"))
        XCTAssertEqual(cellValue(app, "B3"), "20.5")
        // An .xlsx: sheets can be added (a CSV holds one).
        let add = app.buttons["sheets.addSheet"]
        XCTAssertTrue(add.waitForExistence(timeout: 5))
        XCTAssertTrue(add.isEnabled)
        let tabs = app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH %@", "sheets.tab."))
        XCTAssertEqual(tabs.count, 1)
        add.tap()
        XCTAssertTrue(eventually { tabs.count == 2 }, "a second sheet is added")
        settle()
        shot("4-imported-workbook")
        app.buttons["sheets.back"].tap()
        XCTAssertTrue(app.buttons["office.sheet.f08-data.xlsx"].waitForExistence(timeout: 10), "the new .xlsx is listed")
    }

    // MARK: 4b. Open in Senko

    @MainActor
    func testOpenInSenkoImportsACSV() throws {
        let csv = Self.sheets.appendingPathComponent("files/f08-data.csv")
        let app = XCUIApplication()
        launch(app, office: false)
        XCTAssertTrue(app.buttons["home.office"].waitForExistence(timeout: 30))
        app.open(csv)
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        let openButton = springboard.buttons["Open"]
        if openButton.waitForExistence(timeout: 3) { openButton.tap() }
        XCTAssertTrue(any(app, "sheets.nameBox").waitForExistence(timeout: 20), "the CSV opens in Sheets")
        XCTAssertTrue(eventually { self.cellValue(app, "A1") == "Region" }, cellValue(app, "A1"))
        settle()
        shot("4-open-in-senko")
        app.buttons["sheets.back"].tap()
    }

    // MARK: R4f review I1: the phone bar with a long name

    /// A long file name on a phone, upright and turned: the name stays in the title row, and the bar's
    /// controls stay where a tap reaches them, never in UIKit's own overflow.
    @MainActor
    func testALongTitleKeepsMoreAndRedoReachable() throws {
        let app = XCUIApplication()
        launch(app)
        newSpreadsheet(app, ["1"])
        try XCTSkipIf(any(app, "sheets.ribbon").exists, "a wide window has no phone title")
        let long = "Quarterly household budget and savings plan for 2026 final version"
        app.buttons["sheets.more"].tap()
        let rename = item(app, "sheets.more.rename", "Rename")
        XCTAssertTrue(rename.waitForExistence(timeout: 5))
        rename.tap()
        let field = app.textFields["office.rename.field"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.tap()
        let current = field.value as? String ?? ""
        field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: current.count) + long)
        app.buttons["office.rename.save"].tap()
        // The name is in the title row (the editors' shared shell), so it never takes the bar's room.
        let title = any(app, "sheets.editor.title")
        XCTAssertTrue(eventually { title.exists && title.label.contains(long) }, title.label)
        app.buttons["sheets.undo"].tap()
        defer { XCUIDevice.shared.orientation = .portrait }
        for (orientation, name) in [(UIDeviceOrientation.portrait, "portrait"), (.landscapeLeft, "landscape")] {
            XCUIDevice.shared.orientation = orientation
            settle(1.5)
            for id in ["sheets.undo", "sheets.redo", "sheets.ask", "sheets.share", "sheets.more"] {
                let button = app.buttons[id]
                XCTAssertTrue(button.waitForExistence(timeout: 5), "\(id) is in the bar (\(name))")
                XCTAssertTrue(button.isHittable, "\(id) can be tapped (\(name))")
                XCTAssertTrue(app.frame.contains(button.frame), "\(id) is on screen (\(name))")
            }
            let shown = app.navigationBars.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "Quarter")).count
            XCTAssertEqual(shown, 0, "the bar doesn't repeat the name (\(name))")
            shot("i1-long-title-\(name)")
        }
        app.buttons["sheets.back"].tap()
    }

    /// Fix round 1, I3: an "Open in Senko" while App Lock is on opens nothing over the lock; after Unlock
    /// the file opens once, and Documents lists it once.
    @MainActor
    func testOpenInSenkoWhileLockedOpensOnceAfterUnlock() throws {
        let csv = Self.sheets.appendingPathComponent("files/f08-data.csv")
        let app = XCUIApplication()
        launch(app, extra: ["-uiTestAppLock", "YES"], office: false)
        let unlock = app.buttons["appLock.unlock"]
        XCTAssertTrue(unlock.waitForExistence(timeout: 30), "the app starts locked")
        app.open(csv)
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        let openButton = springboard.buttons["Open"]
        if openButton.waitForExistence(timeout: 3) { openButton.tap() }
        settle(3)
        XCTAssertFalse(any(app, "sheets.nameBox").exists, "nothing opens over the lock")
        XCTAssertTrue(unlock.exists, "still locked")
        shot("fr1-open-in-locked")
        unlock.tap()
        XCTAssertTrue(any(app, "sheets.nameBox").waitForExistence(timeout: 20), "the file opens after Unlock")
        XCTAssertTrue(eventually { self.cellValue(app, "A1") == "Region" }, cellValue(app, "A1"))
        XCTAssertFalse(app.alerts.firstMatch.exists, "no Can't Open")
        settle()
        shot("fr1-open-in-after-unlock")
        app.buttons["sheets.back"].tap()
        XCTAssertTrue(app.buttons["home.office"].waitForExistence(timeout: 10))
        app.buttons["home.office"].tap()
        let sheetsTab = app.descendants(matching: .any).matching(identifier: "office.kind").firstMatch.buttons["Sheets"]
        XCTAssertTrue(sheetsTab.waitForExistence(timeout: 10))
        sheetsTab.tap()
        XCTAssertTrue(app.buttons["office.sheet.f08-data.csv"].waitForExistence(timeout: 10))
        let rows = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "office.sheet.f08-data"))
        XCTAssertEqual(rows.count, 1, "imported once")
    }

    /// Fix round 2 (ruling): the agent's `senko-docs open` while App Lock is on shows no editor over the
    /// lock; after Unlock the file opens once.
    @MainActor
    func testAnAgentOpenWhileLockedShowsAfterUnlock() throws {
        let app = XCUIApplication()
        let fixture = Self.sheets.appendingPathComponent("files/f01-values.xlsx")
        launch(app, extra: ["-uiTestAppLock", "YES", "-officeDocumentsTestSeed", fixture.path, "-uiTestShowDocument", "f01-values.xlsx"],
               office: false)
        let unlock = app.buttons["appLock.unlock"]
        XCTAssertTrue(unlock.waitForExistence(timeout: 30), "the app starts locked")
        settle(6)
        XCTAssertFalse(any(app, "sheets.nameBox").exists, "the agent's open waits behind the lock")
        XCTAssertTrue(unlock.isHittable, "the lock is on top")
        shot("fr2-agent-open-locked")
        unlock.tap()
        XCTAssertTrue(any(app, "sheets.nameBox").waitForExistence(timeout: 20), "it opens after Unlock")
        settle()
        shot("fr2-agent-open-after-unlock")
        app.buttons["sheets.back"].tap()
        settle(2)
        XCTAssertFalse(any(app, "sheets.nameBox").exists, "and only once")
    }

    /// App Lock covers every screen (ruling): with an editor open and a sheet over it, leaving the app
    /// and coming back locks it, and the lock is on top of both: nothing under it can be tapped.
    @MainActor
    func testTheLockCoversAnOpenEditorAndSheet() throws {
        let app = XCUIApplication()
        launch(app, extra: ["-uiTestAppLock", "YES"], office: false)
        let unlock = app.buttons["appLock.unlock"]
        XCTAssertTrue(unlock.waitForExistence(timeout: 30))
        unlock.tap()
        XCTAssertTrue(app.buttons["home.office"].waitForExistence(timeout: 15))
        app.buttons["home.office"].tap()
        let sheetsTab = app.descendants(matching: .any).matching(identifier: "office.kind").firstMatch.buttons["Sheets"]
        XCTAssertTrue(sheetsTab.waitForExistence(timeout: 10))
        sheetsTab.tap()
        newSpreadsheet(app, ["Secret"])
        let back = app.buttons["sheets.back"]
        XCTAssertTrue(back.isHittable)
        // Re-lock with the editor open.
        XCUIDevice.shared.press(.home)
        settle(2)
        app.activate()
        XCTAssertTrue(unlock.waitForExistence(timeout: 15), "locked again on return")
        XCTAssertTrue(unlock.isHittable)
        XCTAssertFalse(back.isHittable, "the editor is under the lock")
        XCTAssertFalse(any(app, "sheets.cell.A1").isHittable)
        shot("lock-over-editor")
        unlock.tap()
        XCTAssertTrue(eventually { back.isHittable }, "the editor again after Unlock")
        // A sheet over the editor (Rename), then re-lock.
        app.buttons["sheets.more"].tap()
        item(app, "sheets.more.rename", "Rename").tap()
        let field = app.textFields["office.rename.field"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.tap()
        settle(1)
        XCUIDevice.shared.press(.home)
        settle(2)
        app.activate()
        XCTAssertTrue(unlock.waitForExistence(timeout: 15))
        XCTAssertTrue(unlock.isHittable)
        XCTAssertFalse(field.isHittable, "the sheet is under the lock")
        // App Lock round 4 (W2, W4): locking ended the typing, so no keyboard shows over the lock, and the
        // app under it is out of the accessibility tree.
        XCTAssertTrue(eventually(5) { app.keyboards.count == 0 }, "no keyboard over the lock")
        XCTAssertFalse(field.exists, "the field under the lock is hidden from accessibility")
        XCTAssertFalse(any(app, "sheets.cell.A1").exists, "the editor under the lock is hidden from accessibility")
        shot("lock-over-sheet")
        unlock.tap()
        XCTAssertTrue(eventually { field.isHittable }, "the sheet again after Unlock")
    }

    // MARK: 5. The license screen

    @MainActor
    func testTheLicenseScreenSearches() throws {
        let app = XCUIApplication()
        launch(app, office: false)
        XCTAssertTrue(app.buttons["Settings"].waitForExistence(timeout: 30))
        app.buttons["Settings"].tap()
        let about = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "About Senko")).firstMatch
        for _ in 0..<8 where !(about.exists && about.isHittable) { app.swipeUp() }
        about.tap()
        let licenses = any(app, "about.licenses")
        for _ in 0..<4 where !(licenses.exists && licenses.isHittable) { app.swipeUp() }
        XCTAssertTrue(licenses.waitForExistence(timeout: 5))
        licenses.tap()
        XCTAssertTrue(any(app, "licenses.preamble").waitForExistence(timeout: 15))
        settle()
        shot("5-licenses")
        let search = app.searchFields.firstMatch
        XCTAssertTrue(search.waitForExistence(timeout: 5))
        search.tap()
        search.typeText("gridcraft-calc")
        let entry = any(app, "licenses.entry.gridcraft-calc 0.20.0")
        XCTAssertTrue(entry.waitForExistence(timeout: 5))
        settle(0.5)
        shot("5-licenses-search")
        entry.tap()
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "Permission is hereby granted")).firstMatch
            .waitForExistence(timeout: 10), "the MIT text shows")
        settle(0.5)
        shot("5-license-detail")
    }
}
