import XCTest

/// R5 wave 2 on iOS (R5d), one flow per item: insert a chart from a selection, build a PivotTable, open
/// an `.xls` and edit it, Export as PDF with options; and the chart tour of `reader/r06-charts.xlsx`
/// (every family, each chart whole on at least one page). Runs on the phone and the iPad.
/// `SENKO_SHOT_DIR` (TEST_RUNNER_SENKO_SHOT_DIR) saves screenshots as `r5d-<prefix>-<what>.png`, with
/// `SENKO_SHOT_PREFIX` (TEST_RUNNER_SENKO_SHOT_PREFIX) such as `phone-light` or `ipad-dark`.
final class OfficeSheetsWave2UITests: XCTestCase {
    private static let sheets = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().appendingPathComponent("shared/sheets")
    private let folder = ProcessInfo.processInfo.environment["SENKO_SHOT_DIR"]
    private let prefix = "r5d-" + (ProcessInfo.processInfo.environment["SENKO_SHOT_PREFIX"] ?? "light")
    private var dark: Bool { prefix.hasSuffix("dark") }

    override func setUp() {
        super.setUp()
        continueAfterFailure = false
    }

    @MainActor
    private func launch(_ app: XCUIApplication, extra: [String] = []) {
        app.launchArguments += ["-AppleLanguages", "(en)", "-AppleLocale", "en_US", "-launchScreen", "3",
                                "-permissionWelcomeCompletedV2", "YES", "-appearanceMode", dark ? "2" : "1",
                                "-officeDocumentsTestFolder", "office-uitest-\(UUID().uuidString)"] + extra
        XCUIDevice.shared.orientation = .portrait
        app.launch()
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

    /// Types into the selected cell through the formula bar, then moves down.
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

    /// A new spreadsheet with `columns` of values from A1, column by column.
    @MainActor
    private func newSpreadsheet(_ app: XCUIApplication, _ columns: [[String]]) {
        app.buttons["office.add"].tap()
        XCTAssertTrue(app.buttons["office.add.newSpreadsheet"].waitForExistence(timeout: 5))
        app.buttons["office.add.newSpreadsheet"].tap()
        XCTAssertTrue(any(app, "sheets.nameBox").waitForExistence(timeout: 15))
        for (index, column) in columns.enumerated() {
            let letter = String(UnicodeScalar(UInt8(65 + index)))
            any(app, "sheets.cell.\(letter)1").tap()
            XCTAssertTrue(eventually { self.any(app, "sheets.nameBox").label == "Cell \(letter)1" })
            for value in column { enter(app, value) }
        }
        any(app, "sheets.cell.A1").tap()
        XCTAssertTrue(eventually { self.any(app, "sheets.nameBox").label == "Cell A1" })
    }

    /// A menu item by its identifier, else by its title.
    @MainActor
    private func item(_ app: XCUIApplication, _ id: String, _ title: String) -> XCUIElement {
        let byID = app.descendants(matching: .any).matching(identifier: id).firstMatch
        if byID.waitForExistence(timeout: 3) { return byID }
        for candidate in [app.menuItems[title], app.buttons[title]] where candidate.exists { return candidate }
        return app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH %@", title)).firstMatch
    }

    @MainActor
    private func cellValue(_ app: XCUIApplication, _ a1: String) -> String {
        let cell = any(app, "sheets.cell.\(a1)")
        guard cell.waitForExistence(timeout: 10) else { return "<missing>" }
        return cell.value as? String ?? ""
    }

    @MainActor
    private func charts(_ app: XCUIApplication) -> XCUIElementQuery {
        app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH %@", "sheets.chart.c"))
    }

    // MARK: Charts

    /// Insert › Chart from a selection: the type picker, the chart above the cells (selected), its menu.
    @MainActor
    func testInsertAChartFromASelection() throws {
        let app = XCUIApplication()
        launch(app)
        newSpreadsheet(app, [["Month", "Jan", "Feb", "Mar", "Apr"], ["Sales", "4", "6", "5", "8"]])
        // One cell: Insert Chart takes the data around it.
        any(app, "sheets.cell.A1").press(forDuration: 0.8)
        let insert = item(app, "sheets.menu.insertChart", "Insert Chart…")
        XCTAssertTrue(insert.waitForExistence(timeout: 5), "Insert Chart… is in the menu")
        insert.tap()
        XCTAssertTrue(any(app, "sheets.chartType").waitForExistence(timeout: 10), "the type picker")
        settle()
        shot("chart-picker")
        let column = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "sheets.chartType.column")).firstMatch
        XCTAssertTrue(column.waitForExistence(timeout: 5))
        column.tap()
        XCTAssertTrue(eventually(15) { self.charts(app).count == 1 }, "the chart is in the grid")
        settle(2)
        shot("chart-selected")
        let chart = charts(app).firstMatch
        XCTAssertTrue((chart.label).contains("chart"), chart.label)
        chart.press(forDuration: 0.9)
        XCTAssertTrue(item(app, "sheets.chart.delete", "Delete Chart").waitForExistence(timeout: 5), "the chart's menu")
        XCTAssertTrue(item(app, "sheets.chart.showData", "Show Data").exists, "Show Data for a chart inserted here")
        shot("chart-menu")
        item(app, "sheets.chart.delete", "Delete Chart").tap()
        XCTAssertTrue(eventually { self.charts(app).count == 0 }, "deleted")
        app.buttons["sheets.undo"].tap()
        XCTAssertTrue(eventually { self.charts(app).count == 1 }, "one undo brings it back")
    }

    /// The chart tour of `reader/r06-charts.xlsx`: every chart family, each chart whole on at least one page.
    @MainActor
    func testEveryChartFamilyTour() throws {
        let fixture = Self.sheets.appendingPathComponent("reader/r06-charts.xlsx")
        let app = XCUIApplication()
        launch(app, extra: ["-officeTestPickedFile", fixture.path, "-sheetsTestChartTour", "YES"])
        app.buttons["office.add"].tap()
        XCTAssertTrue(app.buttons["office.add.import"].waitForExistence(timeout: 5))
        app.buttons["office.add.import"].tap()
        XCTAssertTrue(any(app, "sheets.nameBox").waitForExistence(timeout: 20))
        let next = app.buttons["sheets.debug.tourNext"]
        XCTAssertTrue(next.waitForExistence(timeout: 10))
        var page = 1
        while page <= 40 {
            next.tap()
            settle(2.5)
            shot(String(format: "charts-%02d", page))
            if (next.value as? String) == "0" { break }
            page += 1
        }
        XCTAssertEqual(next.value as? String, "0", "every chart was shown whole on a page")
    }

    // MARK: PivotTables

    /// Insert › PivotTable from a selection: a new sheet with the field panel; Region to Rows, Sales to Values.
    @MainActor
    func testBuildAPivotTable() throws {
        let app = XCUIApplication()
        launch(app)
        newSpreadsheet(app, [["Region", "North", "South", "North", "South"], ["Sales", "10", "20", "5", "15"]])
        any(app, "sheets.cell.A1").press(forDuration: 0.8)
        let insert = item(app, "sheets.menu.insertPivot", "Insert PivotTable…")
        XCTAssertTrue(insert.waitForExistence(timeout: 5))
        insert.tap()
        XCTAssertTrue(any(app, "sheets.pivot.panel").waitForExistence(timeout: 15), "the field panel opens on the new report")
        let region = any(app, "sheets.pivot.field.Region")
        XCTAssertTrue(region.waitForExistence(timeout: 10))
        region.tap()
        XCTAssertTrue(eventually(15) { app.buttons["Region options"].exists }, "Region in Rows")
        any(app, "sheets.pivot.field.Sales").tap()
        // Values sits below the panel's fold on a phone (a lazy list): the report's cells say it instead.
        XCTAssertTrue(eventually { self.cellValue(app, "B6") == "50" }, "the grand total: \(cellValue(app, "B6"))")
        settle(1.5)
        shot("pivot-panel")
        any(app, "sheets.pivot.close").tap()
        let tabs = app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH %@", "sheets.tab."))
        XCTAssertTrue(eventually { tabs.count == 2 }, "the report is on a new sheet")
    }

    // MARK: .xls

    /// An `.xls` opens with its note; editing it makes "‹name›.xlsx" beside it, which the list then shows.
    @MainActor
    func testOpenAnXlsAndEditIt() throws {
        let fixture = Self.sheets.appendingPathComponent("structure/s05-legacy.xls")
        let app = XCUIApplication()
        launch(app, extra: ["-officeTestPickedFile", fixture.path])
        app.buttons["office.add"].tap()
        XCTAssertTrue(app.buttons["office.add.import"].waitForExistence(timeout: 5))
        app.buttons["office.add.import"].tap()
        XCTAssertTrue(any(app, "sheets.nameBox").waitForExistence(timeout: 20))
        let note = any(app, "sheets.xlsNote")
        XCTAssertTrue(note.waitForExistence(timeout: 10), "the .xls note")
        XCTAssertTrue(note.label.contains("s05-legacy.xlsx"), note.label)
        settle()
        shot("xls-note")
        any(app, "sheets.cell.B5").tap()
        any(app, "sheets.formula.content").tap()
        // U-3 (the .xls import leaves formatting out): Keep Editing.
        let keep = app.alerts.firstMatch.buttons["Keep Editing"].firstMatch
        if keep.waitForExistence(timeout: 5) {
            shot("xls-u3")
            keep.tap()
        }
        let field = app.textFields["sheets.formula.field"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.typeText("edited\n")
        app.buttons["sheets.back"].tap()
        XCTAssertTrue(app.buttons["office.sheet.s05-legacy.xlsx"].waitForExistence(timeout: 15), "the .xlsx is made")
        XCTAssertTrue(app.buttons["office.sheet.s05-legacy.xls"].exists, "the .xls stays")
    }

    // MARK: PDF options

    /// Share › Export as PDF…: the options (pages, fit, orientation, paper), then the share sheet.
    @MainActor
    func testExportAsPDFWithOptions() throws {
        let app = XCUIApplication()
        launch(app)
        newSpreadsheet(app, [["Rent", "Food"], ["1200", "450"]])
        if any(app, "sheets.share").exists {
            any(app, "sheets.share").tap()
        } else {
            any(app, "sheets.more").tap()
            item(app, "sheets.more.share", "Share").tap()
        }
        item(app, "sheets.share.pdf", "Export as PDF…").tap()
        XCTAssertTrue(any(app, "sheets.pdf").waitForExistence(timeout: 10), "the PDF options")
        let thisSheet = app.buttons["This sheet"].firstMatch
        if thisSheet.exists { thisSheet.tap() } else { app.staticTexts["This sheet"].firstMatch.tap() }
        settle()
        shot("pdf-options")
        app.buttons["sheets.pdf.go"].tap()
        let shareSheet = app.otherElements["ActivityListView"].firstMatch
        XCTAssertTrue(eventually(20) { shareSheet.exists || app.navigationBars["UIActivityContentView"].exists || app.buttons["Copy"].exists },
                      "the share sheet with the PDF")
    }
}
