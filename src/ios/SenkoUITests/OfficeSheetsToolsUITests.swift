import XCTest

/// The Analyze tools on iOS (GridCraft v0.20.0), one flow per tool: totals and text to numbers, tracing,
/// outlines, moving cells, Solver, Pick from List, a chart's data range and a PivotTable's Show Details.
/// Runs on the phone (the tools are in the Data sheet) and wide (the ribbon's Analyze tab).
/// `SENKO_SHOT_DIR` (TEST_RUNNER_SENKO_SHOT_DIR) saves screenshots as `tools-<prefix>-<what>.png`, with
/// `SENKO_SHOT_PREFIX` (TEST_RUNNER_SENKO_SHOT_PREFIX) such as `duo-light`. Pick from List needs a workbook
/// with a list validation on B2: `SENKO_PICK_LIST_FILE` (TEST_RUNNER_SENKO_PICK_LIST_FILE) names it.
final class OfficeSheetsToolsUITests: XCTestCase {
    private let folder = ProcessInfo.processInfo.environment["SENKO_SHOT_DIR"]
    private let prefix = "tools-" + (ProcessInfo.processInfo.environment["SENKO_SHOT_PREFIX"] ?? "light")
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
        app.descendants(matching: .any).matching(identifier: id).firstMatch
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

    @MainActor
    private func select(_ app: XCUIApplication, _ a1: String) {
        any(app, "sheets.cell.\(a1)").tap()
        XCTAssertTrue(eventually { self.any(app, "sheets.nameBox").label == "Cell \(a1)" }, "\(a1) is selected")
    }

    /// The handles over `from`…`to`.
    @MainActor
    private func select(_ app: XCUIApplication, from: String, to: String) {
        select(app, from)
        any(app, "sheets.cell.\(from)").coordinate(withNormalizedOffset: CGVector(dx: 1, dy: 1))
            .press(forDuration: 0.1, thenDragTo: any(app, "sheets.cell.\(to)").coordinate(withNormalizedOffset: CGVector(dx: 0.6, dy: 0.6)))
        XCTAssertTrue(eventually { (self.any(app, "sheets.nameBox").value as? String) == "\(from):\(to)" }, "\(from):\(to) is selected")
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
            select(app, "\(letter)1")
            for value in column { enter(app, value) }
        }
        select(app, "A1")
    }

    @MainActor
    private func cellValue(_ app: XCUIApplication, _ a1: String) -> String {
        let cell = any(app, "sheets.cell.\(a1)")
        guard cell.waitForExistence(timeout: 10) else { return "<missing>" }
        return cell.value as? String ?? ""
    }

    /// A menu item by its identifier, else by its title.
    @MainActor
    private func item(_ app: XCUIApplication, _ id: String, _ title: String) -> XCUIElement {
        let byID = any(app, id)
        if byID.waitForExistence(timeout: 3) { return byID }
        for candidate in [app.menuItems[title], app.buttons[title]] where candidate.exists { return candidate }
        return app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH %@", title)).firstMatch
    }

    /// Whether the window shows the ribbon (wide) rather than the phone's bottom tool bar.
    @MainActor
    private func wide(_ app: XCUIApplication) -> Bool { any(app, "sheets.ribbon.tab.analyze").exists }

    /// Brings an Analyze control on screen: the ribbon's Analyze tab, or the phone's Data sheet pulled up.
    @MainActor
    private func tool(_ app: XCUIApplication, _ name: String) -> XCUIElement {
        let control = any(app, "sheets.ribbon.\(name)")
        if wide(app) {
            any(app, "sheets.ribbon.tab.analyze").tap()
        } else if !any(app, "sheets.tools.data").exists {
            any(app, "sheets.tool.data").tap()
            XCTAssertTrue(any(app, "sheets.tools.data").waitForExistence(timeout: 5), "the Data tools sheet")
            settle(0.5)
            // The Analyze groups are under the Data ones: the sheet's large detent shows them.
            let sheet = any(app, "sheets.tools.data")
            sheet.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.02))
                .press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.15)))
            settle(0.8)
        }
        XCTAssertTrue(control.waitForExistence(timeout: 5), "\(name) is in the tools")
        return control
    }

    /// Phones: the Data sheet goes, so the grid shows.
    @MainActor
    private func closeTools(_ app: XCUIApplication) {
        let sheet = any(app, "sheets.tools.data")
        var tries = 0
        while sheet.exists && tries < 3 {
            sheet.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.02))
                .press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.98)))
            settle(0.8)
            tries += 1
        }
    }

    // MARK: Totals, Text to Numbers

    /// Totals…: the sheet, then a row of sums under the data; Text to Numbers says what it found.
    @MainActor
    func testTotalsAndTextToNumbers() throws {
        let app = XCUIApplication()
        launch(app)
        newSpreadsheet(app, [["Item", "Tea", "Milk"], ["Q1", "10", "30"], ["Q2", "20", "40"]])
        if wide(app) {
            any(app, "sheets.ribbon.tab.analyze").tap()
            settle()
            shot("analyze-tab")
        }
        tool(app, "totals")
        if !wide(app) { shot("analyze-tools-sheet") }
        any(app, "sheets.ribbon.totals").tap()
        XCTAssertTrue(any(app, "sheets.totals.sum").waitForExistence(timeout: 10), "the Totals sheet")
        settle()
        shot("totals-sheet")
        any(app, "sheets.totals.sum").tap()
        // The sheet's ✓ (in the bar, or on Duo's side rail), not the editor's own Done.
        app.buttons.matching(NSPredicate(format: "label == %@ AND identifier != %@", "Done", "sheets.back")).firstMatch.tap()
        closeTools(app)
        XCTAssertTrue(eventually(15) { self.cellValue(app, "B4").hasPrefix("40") && self.cellValue(app, "C4").hasPrefix("60") },
                      "a row of sums: \(cellValue(app, "B4")), \(cellValue(app, "C4"))")
        settle()
        shot("totals-added")
        tool(app, "tonumbers").tap()
        closeTools(app)
        settle(0.6)
        shot("text-to-numbers-note")
    }

    // MARK: Tracing

    /// Trace Precedents, Dependents and Error draw arrows on the grid; Remove Arrows clears them.
    @MainActor
    func testTraceArrows() throws {
        let app = XCUIApplication()
        launch(app)
        newSpreadsheet(app, [["4", "0"], ["=A1*2", "=A1/A2", "=B2+1"], ["=B1+B2"]])
        select(app, "C1")
        tool(app, "precedents").tap()
        let trace = item(app, "sheets.ribbon.precedents.trace", "Trace Precedents")
        XCTAssertTrue(trace.waitForExistence(timeout: 5), "Precedents ▾")
        shot("precedents-menu")
        trace.tap()
        closeTools(app)
        settle(1.5)
        shot("trace-precedents")
        select(app, "A1")
        tool(app, "dependents").tap()
        item(app, "sheets.ribbon.dependents.trace", "Trace Dependents").tap()
        closeTools(app)
        settle(1.5)
        shot("trace-dependents")
        select(app, "B3")
        tool(app, "traceerror").tap()
        closeTools(app)
        settle(1.5)
        shot("trace-error")
        let remove = tool(app, "removearrows")
        XCTAssertTrue(remove.isEnabled, "Remove Arrows is on while arrows show")
        remove.tap()
        closeTools(app)
        settle()
        shot("arrows-removed")
        select(app, "C1")
        tool(app, "precedents").tap()
        item(app, "sheets.ribbon.precedents.goTo", "Go to Precedents").tap()
        closeTools(app)
        // C1 reads B1 and B2 as two references: the first is selected (a note says there are two).
        XCTAssertTrue(eventually { self.any(app, "sheets.nameBox").label == "Cell B1" },
                      "Go to Precedents selects B1, not \(any(app, "sheets.nameBox").label)")
    }

    // MARK: Outline

    /// Outline…: Group makes a level; level 1 hides the detail rows.
    @MainActor
    func testOutlineGroupsAndLevels() throws {
        let app = XCUIApplication()
        launch(app)
        newSpreadsheet(app, [["Item", "Tea", "Milk", "All"], ["Q1", "10", "30", "40"]])
        select(app, from: "A2", to: "B3")
        tool(app, "outline").tap()
        XCTAssertTrue(any(app, "sheets.outline.group.rows").waitForExistence(timeout: 10), "the Outline sheet")
        settle()
        shot("outline-sheet")
        any(app, "sheets.outline.group.rows").tap()
        XCTAssertTrue(any(app, "sheets.outline.level.rows.1").waitForExistence(timeout: 10), "the level buttons after a group")
        settle()
        shot("outline-grouped")
        any(app, "sheets.outline.level.rows.1").tap()
        settle(1.5)
        shot("outline-level-1")
        var swipes = 0
        while !any(app, "sheets.outline.summaryBelow").exists && swipes < 4 {
            any(app, "sheets.outline.hide.rows").swipeUp()
            settle(0.6)
            swipes += 1
        }
        XCTAssertTrue(any(app, "sheets.outline.summaryBelow").waitForExistence(timeout: 5), "the summary side")
        settle()
        shot("outline-summary")
        any(app, "sheets.outline.close").tap()
        closeTools(app)
        XCTAssertTrue(eventually { !self.any(app, "sheets.cell.A2").exists || !self.any(app, "sheets.cell.A2").isHittable },
                      "the grouped rows are hidden at level 1")
        settle()
        shot("outline-collapsed")
    }

    // MARK: Move Cells

    /// Move Cells…: a typed destination moves the block; Drag on the Sheet starts move mode.
    @MainActor
    func testMoveCells() throws {
        let app = XCUIApplication()
        launch(app)
        newSpreadsheet(app, [["1", "3"], ["2", "4"]])
        select(app, from: "A1", to: "B2")
        tool(app, "movecells").tap()
        let field = app.textFields["sheets.move.field"]
        XCTAssertTrue(field.waitForExistence(timeout: 10), "the Move Cells sheet")
        settle()
        shot("move-sheet")
        field.tap()
        field.typeText("C4\n")
        closeTools(app)
        XCTAssertTrue(eventually(15) { self.cellValue(app, "C4") == "1" && self.cellValue(app, "D5") == "4" },
                      "moved to C4:D5: \(cellValue(app, "C4")), \(cellValue(app, "D5"))")
        settle()
        shot("move-typed")
        // Move mode: the moved block is still selected; a drag on it moves it.
        tool(app, "movecells").tap()
        XCTAssertTrue(any(app, "sheets.move.drag").waitForExistence(timeout: 10))
        any(app, "sheets.move.drag").tap()
        closeTools(app)
        settle(0.6)
        shot("move-mode")
        any(app, "sheets.cell.C4").coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            .press(forDuration: 0.2, thenDragTo: any(app, "sheets.cell.A1").coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)))
        XCTAssertTrue(eventually(15) { self.cellValue(app, "A1") == "1" && self.cellValue(app, "B2") == "4" },
                      "dragged back to A1:B2: \(cellValue(app, "A1")), \(cellValue(app, "B2"))")
        settle()
        shot("move-dragged")
    }

    // MARK: Solver

    /// Solver…: the form, a solve that writes the solution, then the Answer Report on a new sheet.
    @MainActor
    func testSolver() throws {
        let app = XCUIApplication()
        launch(app)
        newSpreadsheet(app, [["1", "1", "=3*A1+2*A2", "=A1+A2"]])
        select(app, "A3")
        tool(app, "solver").tap()
        let objective = app.textFields["sheets.solver.objective"]
        XCTAssertTrue(objective.waitForExistence(timeout: 10), "the Solver form")
        XCTAssertEqual(objective.value as? String, "A3", "the active cell is the objective")
        let variables = app.textFields["sheets.solver.variables"]
        variables.tap()
        variables.typeText("A1:A2")
        any(app, "sheets.solver.addConstraint").tap()
        let first = app.textFields["sheets.solver.constraint.0"]
        XCTAssertTrue(first.waitForExistence(timeout: 5))
        first.tap()
        first.typeText("A4 <= 10")
        any(app, "sheets.solver.addConstraint").tap()
        let second = app.textFields["sheets.solver.constraint.1"]
        XCTAssertTrue(second.waitForExistence(timeout: 5))
        second.tap()
        second.typeText("A1 <= 6\n")
        settle()
        shot("solver-form")
        let solve = any(app, "sheets.solver.solve")
        if !solve.isHittable { app.swipeUp() }
        solve.tap()
        XCTAssertTrue(any(app, "sheets.solver.outcome").waitForExistence(timeout: 30), "how the solve ended")
        settle()
        shot("solver-solved")
        let report = any(app, "sheets.solver.report")
        XCTAssertTrue(report.waitForExistence(timeout: 5), "Answer Report after a solution")
        if !report.isHittable { app.swipeUp() }
        report.tap()
        closeTools(app)
        let tabs = app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH %@", "sheets.tab."))
        XCTAssertTrue(eventually(20) { tabs.count == 2 }, "the report is on a new sheet")
        settle(1.5)
        shot("solver-report")
    }

    // MARK: Pick from List

    /// Pick from List…: the cell's list entries, a search over them, and a tap enters one.
    @MainActor
    func testPickFromList() throws {
        guard let file = ProcessInfo.processInfo.environment["SENKO_PICK_LIST_FILE"] else {
            throw XCTSkip("Pick from List: set TEST_RUNNER_SENKO_PICK_LIST_FILE to a workbook with a list on B2")
        }
        let app = XCUIApplication()
        launch(app, extra: ["-officeTestPickedFile", file])
        app.buttons["office.add"].tap()
        XCTAssertTrue(app.buttons["office.add.import"].waitForExistence(timeout: 5))
        app.buttons["office.add.import"].tap()
        XCTAssertTrue(any(app, "sheets.nameBox").waitForExistence(timeout: 20))
        select(app, "B2")
        tool(app, "picklist").tap()
        XCTAssertTrue(any(app, "sheets.pickList.item.0").waitForExistence(timeout: 10), "the list's entries")
        settle()
        shot("pick-list")
        any(app, "sheets.pickList.item.1").tap()
        closeTools(app)
        XCTAssertTrue(eventually(15) { !self.cellValue(app, "B2").isEmpty }, "the picked entry is in B2")
        settle()
        shot("pick-list-picked")
    }

    // MARK: A chart's data range

    /// Data Range… in a chart's menu takes a new block for its values.
    @MainActor
    func testChartDataRange() throws {
        let app = XCUIApplication()
        launch(app)
        newSpreadsheet(app, [["Month", "Jan", "Feb", "Mar"], ["Sales", "4", "6", "5"], ["Cost", "1", "2", "3"]])
        any(app, "sheets.cell.A1").press(forDuration: 0.8)
        let insert = item(app, "sheets.menu.insertChart", "Insert Chart…")
        XCTAssertTrue(insert.waitForExistence(timeout: 5))
        insert.tap()
        let column = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "sheets.chartType.column")).firstMatch
        XCTAssertTrue(column.waitForExistence(timeout: 10))
        column.tap()
        let charts = app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH %@", "sheets.chart.c"))
        XCTAssertTrue(eventually(15) { charts.count == 1 }, "the chart is in the grid")
        settle(2)
        charts.firstMatch.press(forDuration: 0.9)
        let range = item(app, "sheets.chart.dataRange", "Data Range…")
        XCTAssertTrue(range.waitForExistence(timeout: 5), "Data Range… is in the chart's menu")
        shot("chart-menu")
        range.tap()
        let field = app.textFields["sheets.chartRange.field"]
        XCTAssertTrue(field.waitForExistence(timeout: 10), "the Data Range sheet")
        field.tap()
        field.typeText("B2:B4")
        settle()
        shot("chart-range-sheet")
        field.typeText("\n")
        XCTAssertTrue(eventually(10) { !field.exists })
        settle(2.5)
        shot("chart-range-set")
    }

    // MARK: Show Details

    /// A PivotTable's panel: Show Details lists the records behind the selected value on a new sheet.
    @MainActor
    func testPivotShowDetails() throws {
        let app = XCUIApplication()
        launch(app)
        newSpreadsheet(app, [["Region", "North", "South", "North", "South"], ["Sales", "10", "20", "5", "15"]])
        any(app, "sheets.cell.A1").press(forDuration: 0.8)
        let insert = item(app, "sheets.menu.insertPivot", "Insert PivotTable…")
        XCTAssertTrue(insert.waitForExistence(timeout: 5))
        insert.tap()
        XCTAssertTrue(any(app, "sheets.pivot.panel").waitForExistence(timeout: 15), "the field panel")
        let region = any(app, "sheets.pivot.field.Region")
        XCTAssertTrue(region.waitForExistence(timeout: 10))
        region.tap()
        XCTAssertTrue(eventually(15) { app.buttons["Region options"].exists }, "Region in Rows")
        any(app, "sheets.pivot.field.Sales").tap()
        XCTAssertTrue(eventually { self.cellValue(app, "B6") == "50" }, "the grand total: \(cellValue(app, "B6"))")
        any(app, "sheets.pivot.close").tap()
        // Leaving the report and entering it again on the value cell brings the panel back.
        select(app, "D12")
        select(app, "B4")
        XCTAssertTrue(any(app, "sheets.pivot.panel").waitForExistence(timeout: 10))
        let details = any(app, "sheets.pivot.showDetails")
        var swipes = 0
        while !(details.exists && details.isHittable) && swipes < 5 {
            any(app, "sheets.pivot.panel").swipeUp()
            swipes += 1
        }
        XCTAssertTrue(details.exists, "Show Details is in the panel")
        XCTAssertTrue(any(app, "sheets.pivot.allowDetails").exists, "and Allow Show Details")
        settle()
        shot("pivot-show-details")
        details.tap()
        let tabs = app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH %@", "sheets.tab."))
        XCTAssertTrue(eventually(20) { tabs.count == 3 }, "the records are on a new sheet")
        settle(1.5)
        shot("pivot-details-sheet")
    }
}
