import XCTest

/// Docs' editor tools on the phone layout (the iPhone Duo's outer display): the tool panel's Format with
/// Layout, Review, the menu's Reading View and Outline, the contextual tools of a chart, a diagram, a form field, a header and WordArt, their forms, and Find's
/// options. Each walk taps the controls a person would and checks what the editor shows next. With
/// TEST_RUNNER_SENKO_SHOT_DIR set it also saves `ios-docs-tools-<state>.png` there.
final class OfficeDocsToolsUITests: XCTestCase {
    override func setUp() {
        super.setUp()
        continueAfterFailure = false
    }

    private var folder: String? {
        guard let folder = ProcessInfo.processInfo.environment["SENKO_SHOT_DIR"] else { return nil }
        try? FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
        return folder
    }

    private func shot(_ name: String) {
        guard let folder else { return }
        RunLoop.current.run(until: Date().addingTimeInterval(0.8))
        let screenshot = XCUIScreen.main.screenshot()
        try? screenshot.pngRepresentation.write(to: URL(fileURLWithPath: folder).appendingPathComponent("ios-docs-tools-\(name).png"))
    }

    private func any(_ app: XCUIApplication, _ id: String) -> XCUIElement { app.descendants(matching: .any)[id].firstMatch }

    private func tool(_ app: XCUIApplication, _ id: String) -> XCUIElement { any(app, "office.tool.\(id)") }

    /// A new Blank document with `text` typed, the keyboard put away.
    @MainActor
    private func open(_ text: String) -> (XCUIApplication, XCUIElement) {
        let app = XCUIApplication()
        app.launchArguments += ["-AppleLanguages", "(en)", "-AppleLocale", "en_US", "-launchScreen", "3",
                                "-permissionWelcomeCompletedV2", "YES", "-appearanceMode", "1",
                                "-officeDocumentsTestFolder", "office-uitest-\(UUID().uuidString)"]
        app.launch()
        XCTAssertTrue(app.buttons["home.office"].waitForExistence(timeout: 30))
        app.buttons["home.office"].tap()
        XCTAssertTrue(app.buttons["office.empty.new"].waitForExistence(timeout: 10))
        app.buttons["office.empty.new"].tap()
        XCTAssertTrue(app.buttons["office.template.blank"].waitForExistence(timeout: 10))
        app.buttons["office.template.blank"].tap()
        let canvas = any(app, "office.editor.canvas")
        XCTAssertTrue(canvas.waitForExistence(timeout: 10))
        canvas.tap()
        app.typeText(text)
        return (app, canvas)
    }

    /// Opens the tool panel on `group` ("Format", "Insert"…), or switches it there.
    @MainActor
    private func openTools(_ app: XCUIApplication, _ group: String = "Format") {
        if !any(app, "office.docs.panel").exists {
            // A new simulator's keyboard shows its slide-to-type tip once, over the tool bar.
            let tip = app.buttons["Continue"]
            if tip.exists { tip.tap() }
            app.officeTool(group.lowercased()).tap()
            XCTAssertTrue(any(app, "office.docs.panel").waitForExistence(timeout: 5), "\(group) opens the tool panel")
        }
        let segment = app.segmentedControls.firstMatch.buttons[group]
        if !segment.isSelected { segment.tap() }
    }

    /// Reading View or Outline, on or off: a switch in the Document menu, which closes the tool panel.
    @MainActor
    private func switchView(_ app: XCUIApplication, _ id: String) {
        app.openOfficeDocumentMenu()
        let row = any(app, id)
        for _ in 0..<4 where !(row.exists && row.isHittable) { app.swipeUp(velocity: .slow) }
        shot("menu-\(id)")
        row.tap()
        XCTAssertTrue(app.textFields["office.menu.name"].waitForNonExistence(timeout: 5))
    }

    @MainActor
    private func closeTools(_ app: XCUIApplication) {
        let close = app.buttons["office.panel.close"].firstMatch
        if close.exists { close.tap() }
        _ = any(app, "office.docs.panel").waitForNonExistence(timeout: 5)
    }

    /// The tool `id`, scrolled into reach in the tool panel.
    @MainActor
    private func reach(_ app: XCUIApplication, _ id: String, file: StaticString = #filePath, line: UInt = #line) -> XCUIElement {
        let element = tool(app, id)
        let sheet = any(app, "office.docs.panel")
        for _ in 0..<8 where !(element.exists && element.isHittable) {
            sheet.swipeUp(velocity: .slow)
        }
        XCTAssertTrue(element.exists && element.isHittable, "office.tool.\(id) is not in reach", file: file, line: line)
        return element
    }

    /// A switch tool's state reaches `value` (the editor answers after WordCraft has run the command).
    @MainActor
    private func shows(_ element: XCUIElement, _ value: String) -> Bool {
        let deadline = Date().addingTimeInterval(8)
        while Date() < deadline {
            if element.value as? String == value { return true }
            RunLoop.current.run(until: Date().addingTimeInterval(0.25))
        }
        return element.value as? String == value
    }

    /// Opens the menu of the tool `menu` and taps its entry `entry`.
    @MainActor
    private func choose(_ app: XCUIApplication, _ menu: String, _ entry: String, shotAs name: String? = nil,
                        file: StaticString = #filePath, line: UInt = #line) {
        reach(app, menu, file: file, line: line).tap()
        let item = app.buttons["office.tool.\(entry)"].firstMatch
        XCTAssertTrue(item.waitForExistence(timeout: 5), "office.tool.\(entry) is not in the menu", file: file, line: line)
        if let name { shot(name) }
        item.tap()
    }

    /// Fills the open form's field `key` with `text`, over what it holds.
    @MainActor
    private func fill(_ app: XCUIApplication, _ key: String, _ text: String) {
        let field = any(app, "office.form.\(key)")
        XCTAssertTrue(field.waitForExistence(timeout: 5), "office.form.\(key)")
        field.tap()
        if let old = field.value as? String, !old.isEmpty {
            field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: old.count))
        }
        field.typeText(text)
    }

    @MainActor
    func testReviewLayoutAndViewTools() {
        let (app, canvas) = open("Plan\nWe meet on Friday.\n\nBring a laptop.")
        openTools(app, "Review")
        let track = reach(app, "track")
        track.tap()
        XCTAssertTrue(shows(tool(app, "track"), "On"), "Track Changes shows on")
        XCTAssertTrue(tool(app, "acceptNext").exists && tool(app, "rejectAll").exists)
        shot("review")
        tool(app, "track").tap()

        openTools(app)
        choose(app, "clean", "clean.removeBlank", shotAs: "clean-up-menu")
        XCTAssertFalse((canvas.value as? String ?? "").contains("\n\n"), "the blank paragraph is gone")
        choose(app, "textDirection", "textDirection.horizontal", shotAs: "layout-menu")
        shot("layout")

        switchView(app, "readingView")
        openTools(app)
        XCTAssertTrue(reach(app, "readColor").exists, "the reading view's own tools show")
        choose(app, "readColor", "readColor.sepia")
        choose(app, "readSize", "readSize.130")
        shot("reading-tools")
        closeTools(app)
        shot("reading-view")
        switchView(app, "readingView")

        switchView(app, "outline")
        openTools(app)
        XCTAssertTrue(reach(app, "promote").exists, "the outline's own tools show")
        choose(app, "outlineLevel", "outlineLevel.1")
        shot("outline-tools")
        closeTools(app)
        shot("outline-view")
        switchView(app, "outline")
        openTools(app)
        XCTAssertTrue(tool(app, "promote").waitForNonExistence(timeout: 5))
    }

    @MainActor
    func testChartDiagramAndWordArt() {
        let (app, _) = open("Sales\n")
        openTools(app, "Insert")
        shot("insert")
        choose(app, "chart", "chart.column", shotAs: "chart-menu")
        openTools(app)
        XCTAssertTrue(tool(app, "chart.data").waitForExistence(timeout: 5), "the new chart is selected: its tools show")
        shot("chart-tools")
        reach(app, "chart.data").tap()
        XCTAssertTrue(any(app, "office.form").waitForExistence(timeout: 5))
        shot("chart-data-form")
        fill(app, "data", "Only categories")
        app.buttons["office.form.done"].tap()
        XCTAssertTrue(any(app, "office.form.problem").waitForExistence(timeout: 5), "the form says what is wrong and stays up")
        shot("chart-data-problem")
        fill(app, "data", "Q1, Q2, Q3\nNorth, 3, 5, 4\nSouth, 2, 4, 6")
        app.buttons["office.form.done"].tap()
        XCTAssertTrue(any(app, "office.form").waitForNonExistence(timeout: 5))
        openTools(app)
        choose(app, "chart.type", "chart.type.line")
        closeTools(app)
        shot("chart")

        openTools(app, "Insert")
        choose(app, "diagram", "diagram.process", shotAs: "diagram-menu")
        openTools(app)
        XCTAssertTrue(tool(app, "diagram.items").waitForExistence(timeout: 5), "the new diagram is selected: its tools show")
        shot("diagram-tools")
        reach(app, "diagram.items").tap()
        XCTAssertTrue(any(app, "office.form").waitForExistence(timeout: 5))
        fill(app, "items", "Plan\n- Scope\nBuild\nShip")
        shot("diagram-items-form")
        app.buttons["office.form.done"].tap()
        XCTAssertTrue(any(app, "office.form").waitForNonExistence(timeout: 5))
        closeTools(app)
        shot("diagram")

        openTools(app, "Insert")
        reach(app, "wordArt").tap()
        XCTAssertTrue(any(app, "office.form").waitForExistence(timeout: 5))
        fill(app, "text", "Launch")
        shot("wordart-form")
        app.buttons["office.form.done"].tap()
        XCTAssertTrue(any(app, "office.form").waitForNonExistence(timeout: 5))
        openTools(app)
        XCTAssertTrue(tool(app, "art.transform").waitForExistence(timeout: 5), "the caret is in the WordArt: its tools show")
        choose(app, "art.transform", "art.transform.textArchUp", shotAs: "wordart-menu")
        shot("wordart-tools")
        closeTools(app)
        shot("wordart")
    }

    @MainActor
    func testFormFieldsAndHeader() {
        let (app, canvas) = open("Order\nSize: ")
        openTools(app, "Insert")
        choose(app, "field", "field.dropDown", shotAs: "form-field-menu")
        XCTAssertTrue(any(app, "office.form").waitForExistence(timeout: 5))
        fill(app, "title", "Size")
        fill(app, "items", "Small\nMedium\nLarge")
        shot("form-field-form")
        app.buttons["office.form.done"].tap()
        XCTAssertTrue(any(app, "office.form").waitForNonExistence(timeout: 5))
        openTools(app)
        XCTAssertTrue(tool(app, "field.choose").waitForExistence(timeout: 5), "the caret is in the field: its tools show")
        choose(app, "field.choose", "field.choose.2", shotAs: "form-field-choices")
        XCTAssertTrue((canvas.value as? String ?? "").contains("Large"), "the choice is the field's text")
        shot("form-field-tools")
        reach(app, "field.remove").tap()
        XCTAssertTrue(tool(app, "field.remove").waitForNonExistence(timeout: 5))

        openTools(app, "Insert")
        choose(app, "field", "field.checkBox")
        XCTAssertTrue(any(app, "office.form").waitForExistence(timeout: 5))
        app.buttons["office.form.done"].tap()
        XCTAssertTrue(any(app, "office.form").waitForNonExistence(timeout: 5))
        openTools(app)
        reach(app, "field.checked").tap()
        XCTAssertTrue(shows(tool(app, "field.checked"), "On"), "the check box is ticked")
        shot("check-box-tools")

        openTools(app, "Insert")
        choose(app, "field", "field.datePicker")
        XCTAssertTrue(any(app, "office.form").waitForExistence(timeout: 5))
        app.buttons["office.form.done"].tap()
        XCTAssertTrue(any(app, "office.form").waitForNonExistence(timeout: 5))
        openTools(app)
        reach(app, "field.date").tap()
        XCTAssertTrue(any(app, "office.form").waitForExistence(timeout: 5))
        shot("date-form")
        app.buttons["office.form.done"].tap()
        XCTAssertTrue(any(app, "office.form").waitForNonExistence(timeout: 5))
        closeTools(app)
        shot("form-fields")

        openTools(app, "Insert")
        reach(app, "header").tap()
        openTools(app)
        XCTAssertTrue(tool(app, "hf.close").waitForExistence(timeout: 5), "editing the header: its tools show")
        reach(app, "hf.pageNumber").tap()
        shot("header-tools")
        closeTools(app)
        shot("header")
        openTools(app)
        reach(app, "hf.close").tap()
        XCTAssertTrue(tool(app, "hf.close").waitForNonExistence(timeout: 5), "back in the body")
    }

    @MainActor
    func testFindOptions() {
        let (app, _) = open("Body body somebody")
        app.openOfficeFind()
        let field = app.textFields["office.find.field"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.tap()
        field.typeText("body")
        app.buttons["office.find.next"].tap()
        let status = app.staticTexts["office.find.status"]
        XCTAssertTrue(status.waitForExistence(timeout: 5))
        XCTAssertEqual(status.label, "1 of 3")
        any(app, "office.find.options").tap()
        let matchCase = app.buttons["office.find.matchCase"].firstMatch
        XCTAssertTrue(matchCase.waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["office.find.wholeWord"].exists && app.buttons["office.find.wildcards"].exists)
        shot("find-options")
        matchCase.tap()
        app.buttons["office.find.next"].tap()
        let narrowed = NSPredicate(format: "label == %@", "1 of 2")
        wait(for: [expectation(for: narrowed, evaluatedWith: status)], timeout: 5)
        shot("find-match-case")
    }
}
