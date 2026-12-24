import XCTest

/// Phase 6 Task 2 (SPEC "Wide layout, ribbon, shortcuts and pointer"; plan rulings 13, 18 and 19;
/// Review Focus 1 and 5). Runs only on the dedicated iPad simulator, "Senko Office iPad Tests"
/// (834 × 1194 pt: the page view at 0.95 in portrait and 1.0 in landscape).
final class OfficeWideUITests: XCTestCase {
    override func setUpWithError() throws {
        try super.setUpWithError()
        // Its sizes, ribbon and pointer checks are the iPad's; on a phone (CI's run_ui_tests) it doesn't apply.
        guard UIDevice.current.userInterfaceIdiom == .pad else {
            throw XCTSkip("OfficeWideUITests runs on the iPad simulator only")
        }
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
    }

    override func tearDown() {
        XCUIDevice.shared.orientation = .portrait
        super.tearDown()
    }

    // MARK: Helpers

    /// Launches into a new Blank document and returns its canvas. `keyboard` is the DEBUG
    /// hardware-keyboard override (the simulator reports whatever the Mac has). `language` is the
    /// app's language (Phase 6 Task 6: the audits in German and Russian).
    @MainActor
    private func openBlank(_ app: XCUIApplication, keyboard: Bool = false, language: String = "en",
                           extra: [String] = []) -> XCUIElement {
        let locale = ["en": "en_US", "de": "de_DE", "ru": "ru_RU"][language] ?? language
        app.launchArguments += ["-AppleLanguages", "(\(language))", "-AppleLocale", locale, "-launchScreen", "3",
                                "-permissionWelcomeCompletedV2", "YES",
                                "-officeHardwareKeyboard", keyboard ? "YES" : "NO",
                                "-officeDocumentsTestFolder", "office-uitest-\(UUID().uuidString)"] + extra
        app.launch()
        XCTAssertTrue(app.buttons["home.office"].waitForExistence(timeout: 30))
        app.buttons["home.office"].tap()
        XCTAssertTrue(app.buttons["office.empty.new"].waitForExistence(timeout: 10))
        app.buttons["office.empty.new"].tap()
        XCTAssertTrue(app.buttons["office.template.blank"].waitForExistence(timeout: 10))
        app.buttons["office.template.blank"].tap()
        let canvas = app.descendants(matching: .any)["office.editor.canvas"]
        XCTAssertTrue(canvas.waitForExistence(timeout: 10))
        return canvas
    }

    /// Taps outside the open popover (UIKit's dismiss region).
    private func dismissPopover(_ app: XCUIApplication) {
        let region = app.otherElements["PopoverDismissRegion"]
        if region.waitForExistence(timeout: 2) { region.tap() } else { app.coordinate(withNormalizedOffset: CGVector(dx: 0.05, dy: 0.5)).tap() }
    }

    private func any(_ app: XCUIApplication, _ id: String) -> XCUIElement {
        app.descendants(matching: .any)[id]
    }

    /// The ribbon's tab segment for `id` (home, insert, styles, table).
    private func tab(_ app: XCUIApplication, _ id: String) -> XCUIElement {
        any(app, "office.ribbon.tab.\(id)")
    }

    /// Waits until `element` stops existing or `timeout` passes; true when it is gone.
    private func gone(_ element: XCUIElement, timeout: TimeInterval = 5) -> Bool {
        element.waitForNonExistence(timeout: timeout)
    }

    /// The page view's chrome: the ribbon, no Format button, no sheet or panel, Redo and Ask Senko in the top bar.
    @MainActor
    private func assertPageView(_ app: XCUIApplication, _ canvas: XCUIElement, _ state: String,
                                file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(any(app, "office.ribbon").waitForExistence(timeout: 5), "\(state): the ribbon", file: file, line: line)
        XCTAssertFalse(app.buttons["office.editor.format"].exists, "\(state): no Format button", file: file, line: line)
        XCTAssertFalse(any(app, "office.format.sheet").exists, "\(state): no sheet", file: file, line: line)
        XCTAssertFalse(any(app, "office.format.panel").exists, "\(state): no panel", file: file, line: line)
        XCTAssertTrue(app.buttons["office.editor.redo"].exists, "\(state): Redo in the top bar", file: file, line: line)
        XCTAssertTrue(app.buttons["office.editor.topDraft"].exists, "\(state): Ask Senko in the top bar", file: file, line: line)
        XCTAssertTrue(app.buttons["office.editor.find"].exists, "\(state): Find", file: file, line: line)
        let window = app.windows.firstMatch.frame
        XCTAssertEqual(canvas.frame.width, window.width, accuracy: 1, "\(state): the canvas spans the window", file: file, line: line)
    }

    // MARK: Tests

    @MainActor
    func testThePageViewShowsTheRibbonAndNoFormatButton() {
        let app = XCUIApplication()
        let canvas = openBlank(app)
        assertPageView(app, canvas, "portrait")
        canvas.tap()
        app.typeText("Page view")
        shot("t2-page-portrait")

        XCUIDevice.shared.orientation = .landscapeLeft
        let found = any(app, "office.ribbon").waitForExistence(timeout: 5)
        if !found { shot("t2-debug-landscape") }
        XCTAssertTrue(found, "the ribbon in landscape")
        RunLoop.current.run(until: Date().addingTimeInterval(1))
        assertPageView(app, canvas, "landscape")
        shot("t2-page-landscape")
    }

    /// The DEBUG probe on the title row (`-officeTestExposeZoom YES`): the model's page zoom, its undo
    /// depth and the save state.
    private struct Probe: Equatable {
        var zoom: Double
        var undo: Int
        var state: String
    }

    private func probe(_ app: XCUIApplication) -> Probe? {
        let value = app.buttons["office.editor.title"].value as? String ?? ""
        var fields: [String: String] = [:]
        for pair in value.split(separator: " ") {
            let parts = pair.split(separator: "=", maxSplits: 1).map(String.init)
            if parts.count == 2 { fields[parts[0]] = parts[1] }
        }
        guard let zoom = fields["zoom"].flatMap(Double.init), let undo = fields["undo"].flatMap(Int.init),
              let state = fields["state"] else { return nil }
        return Probe(zoom: zoom, undo: undo, state: state)
    }

    /// Waits until the probe's zoom is `zoom` (the 150 ms debounce and the restyle are done).
    @discardableResult
    private func waitForZoom(_ app: XCUIApplication, _ zoom: Double, file: StaticString = #filePath, line: UInt = #line) -> Probe? {
        let deadline = Date().addingTimeInterval(8)
        while Date() < deadline {
            if let probe = probe(app), abs(probe.zoom - zoom) < 0.001 { return probe }
            RunLoop.current.run(until: Date().addingTimeInterval(0.2))
        }
        XCTFail("zoom \(zoom) never applied: \(String(describing: probe(app)))", file: file, line: line)
        return probe(app)
    }

    /// Review Focus 1 (fix round 1 I1): phone layout (portrait) → page view (landscape) and back, with a
    /// real restyle, the caret in a table cell. An 18000-twip section gives 0.64 in portrait (the phone layout at zoom 1) and 0.95 in
    /// landscape (the simulator's iPad Pro 11-inch M5 is 834 × 1210). Autosave is held, so the crossing happens while the document is still being edited.
    @MainActor
    func testCrossingIntoThePageViewKeepsTheCellTheTextAndTheUndoHistory() {
        func value(_ canvas: XCUIElement) -> String { canvas.value as? String ?? "" }
        let app = XCUIApplication()
        let canvas = openBlank(app, extra: ["-officeTestLandscapeSection", "18000", "-officeTestHoldAutosave", "YES",
                                            "-officeTestExposeZoom", "YES"])
        XCTAssertTrue(app.buttons["office.editor.format"].waitForExistence(timeout: 5), "the phone layout in portrait")
        XCTAssertFalse(any(app, "office.ribbon").exists)
        canvas.tap()
        waitForZoom(app, 1)
        shot("t2-landscape-section-portrait-phone")

        // A 2 × 2 table from Format › Insert, then "Kept" in its first cell.
        app.buttons["office.editor.format"].tap()
        let tabs = app.segmentedControls["office.format.tab"]
        XCTAssertTrue(tabs.buttons["Insert"].waitForExistence(timeout: 5))
        tabs.buttons["Insert"].tap()
        app.buttons["office.insert.table"].firstMatch.tap()
        for id in ["office.insert.table.rows", "office.insert.table.columns"] {
            let stepper = app.steppers[id]
            XCTAssertTrue(stepper.waitForExistence(timeout: 5))
            stepper.buttons.element(boundBy: 0).tap()
        }
        app.buttons["office.insert.table.insert"].tap()
        // The caret is in the new table's first cell (WordCraft's insert.table); the canvas reads its rows.
        XCTAssertTrue(any(app, "office.format.sheet").waitForNonExistence(timeout: 5))
        app.typeText("Kept")
        XCTAssertTrue(eventually { value(canvas).contains("Kept\t\n") }, value(canvas))

        // Format (the sheet, or the panel at 834) on its Styles tab.
        if !tabs.exists { app.buttons["office.editor.format"].tap() }
        XCTAssertTrue(tabs.buttons["Styles"].waitForExistence(timeout: 5))
        tabs.buttons["Styles"].tap()
        XCTAssertTrue(tabs.buttons["Styles"].isSelected)
        RunLoop.current.run(until: Date().addingTimeInterval(1))
        guard let before = probe(app) else { return XCTFail("no probe") }
        XCTAssertEqual(before.state, "dirty", "the typing isn't saved yet")
        XCTAssertGreaterThan(before.undo, 0)
        XCTAssertEqual(before.zoom, 1)

        XCUIDevice.shared.orientation = .landscapeLeft
        let ribbon = any(app, "office.ribbon")
        XCTAssertTrue(ribbon.waitForExistence(timeout: 5), "the ribbon in landscape")
        // (1210 − 48) / (18000 / 20 × 1.35) on this iPad's 1210-wide landscape window.
        let after = waitForZoom(app, 0.95)
        XCTAssertTrue(gone(any(app, "office.format.sheet")), "no sheet")
        XCTAssertTrue(gone(any(app, "office.format.panel")), "no panel")
        XCTAssertFalse(any(app, "office.format.sheet").exists || any(app, "office.format.panel").exists, "exactly the ribbon")
        XCTAssertTrue(tab(app, "styles").isSelected, "the ribbon opens on the tab Format showed")
        XCTAssertTrue(value(canvas).contains("Kept\t\n"), "the text in the cell stays: \(value(canvas))")
        XCTAssertEqual(after?.undo, before.undo, "the restyle added no undo step")
        XCTAssertEqual(after?.state, "dirty", "and changed nothing about the save state")
        XCTAssertTrue(app.buttons["office.editor.title"].label.contains("Editing"), app.buttons["office.editor.title"].label)
        XCTAssertTrue(app.buttons["office.editor.undo"].isEnabled, "the undo history is kept")
        shot("t2-crossed-to-page-view")

        app.buttons["office.editor.undo"].tap()
        XCTAssertTrue(eventually { !value(canvas).contains("Kept") }, "one Undo takes \"Kept\" back: \(value(canvas))")
        XCTAssertEqual(probe(app)?.undo, before.undo - 1, "as one step")
        XCTAssertTrue(value(canvas).contains("\t\n"), "the table stays: \(value(canvas))")

        XCUIDevice.shared.orientation = .portrait
        XCTAssertTrue(app.buttons["office.editor.format"].waitForExistence(timeout: 5), "the phone layout again")
        waitForZoom(app, 1)
        XCTAssertTrue(gone(ribbon), "no ribbon")
        XCTAssertFalse(any(app, "office.format.sheet").exists, "Format stays closed")
        XCTAssertFalse(any(app, "office.format.panel").exists, "Format stays closed")
        XCTAssertEqual(probe(app)?.state, "dirty")
    }

    @MainActor
    func testTheHardwareKeyboardOverrideHidesTheKeyboardBar() {
        let attached = XCUIApplication()
        let canvas = openBlank(attached, keyboard: true)
        canvas.tap()
        attached.typeText("Keys")
        XCTAssertFalse(attached.buttons["office.editor.bold"].waitForExistence(timeout: 3), "no keyboard bar with a hardware keyboard")
        shot("t2-hardware-keyboard-no-bar")
        attached.terminate()

        let detached = XCUIApplication()
        let again = openBlank(detached, keyboard: false)
        again.tap()
        XCTAssertTrue(detached.buttons["office.editor.bold"].waitForExistence(timeout: 5), "the keyboard bar without one")
    }

    /// Review Focus 5: XCUITest's audit in every page-view state (Phase 5's one exemption: the canvas's `.trait`).
    @MainActor
    func testThePageViewPassesTheAccessibilityAudit() throws {
        try pageViewAudit(language: "en")
    }

    /// Review Focus 5 in German (Phase 6 Task 6): the same walk with the app in German.
    @MainActor
    func testThePageViewPassesTheAccessibilityAuditInGerman() throws {
        try pageViewAudit(language: "de")
    }

    /// Review Focus 5 in Russian (Phase 6 Task 6).
    @MainActor
    func testThePageViewPassesTheAccessibilityAuditInRussian() throws {
        try pageViewAudit(language: "ru")
    }

    /// The audit walk in `language`: the page view, each ribbon tab, More open, the Table tab in a table and the
    /// find bar. Everything is found by identifier, so the walk is the same in every language. The walk's
    /// ribbon states are the report's screenshots (`t6-ios-<language>-…`).
    @MainActor
    private func pageViewAudit(language: String) throws {
        continueAfterFailure = true
        let app = XCUIApplication()
        let canvas = openBlank(app, language: language, extra: ["-docsAskFake", "YES"])
        canvas.tap()
        app.typeText("Audit")
        let prefix = language == "en" ? "" : "\(language)-"
        try audit(app, "\(prefix)page-view")
        // The tab row holds exactly the tabs, the chosen one selected (fix round 1 M6). XCUITest types only
        // UITabBar as TabBar; the tab-bar trait behind "tab, 1 of 6" is checked by OfficeRibbonTests.
        let strip = any(app, "office.ribbon.tabs")
        XCTAssertTrue(strip.waitForExistence(timeout: 5))
        let tabButtons = strip.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'office.ribbon.tab.'"))
        XCTAssertEqual(tabButtons.count, 6)
        XCTAssertTrue(tab(app, "home").isSelected)
        XCTAssertFalse(tab(app, "insert").isSelected)

        for id in ["home", "insert", "styles"] {
            tab(app, id).tap()
            XCTAssertTrue(tab(app, id).isSelected)
            try audit(app, "\(prefix)tab-\(id)")
            shot("t6-ios-\(language)-portrait-\(id)")
        }

        tab(app, "home").tap()
        let more = app.buttons["office.ribbon.more"]
        XCTAssertTrue(more.waitForExistence(timeout: 5), "the Home row overflows at 834")
        more.tap()
        XCTAssertTrue(app.buttons["office.format.indent"].waitForExistence(timeout: 5), "More holds the trailing groups")
        try audit(app, "\(prefix)more", popoverOpen: true)
        shot("t6-ios-\(language)-portrait-more")
        // The exemption above covers the text behind the modal popover; the popover's own items all speak.
        let menu = any(app, "office.ribbon.moreMenu")
        XCTAssertTrue(menu.exists, "More's popover")
        // More's own items: a Menu item (highlight, color) also shows SwiftUI's inner UIKit button as an unnamed
        // child of its named element, which isn't an element of its own (the audit above passes); found when German
        // and Russian put those two into More (Task 6).
        for item in menu.children(matching: .button).allElementsBoundByIndex {
            XCTAssertFalse(item.label.isEmpty, "a More item without a label: \(item.identifier)")
        }
        XCTAssertGreaterThan(menu.children(matching: .button).count, 0)
        // Out of More (a tap outside the popover).
        dismissPopover(app)
        XCTAssertTrue(app.buttons["office.format.indent"].waitForNonExistence(timeout: 5))

        // Ask Senko's panel from the top bar (a side column here), before and after Senko's answer.
        app.buttons["office.editor.topDraft"].tap()
        let field = any(app, "docs.ask.field")
        XCTAssertTrue(field.waitForExistence(timeout: 10))
        for id in ["docs.ask.attach", "docs.ask.send", "docs.ask.minimize"] {
            XCTAssertTrue(any(app, id).exists, "\(id) in the panel")
        }
        try audit(app, "\(prefix)ask-panel")
        shot("p5-ios-\(language)-page-ask-audit")
        field.tap()
        field.typeText("Next steps")
        app.buttons["docs.ask.send"].tap()
        XCTAssertTrue(any(app, "docs.ask.undo").waitForExistence(timeout: 30), "Updated by Senko, with Undo")
        XCTAssertTrue(app.buttons["docs.ask.stop"].waitForNonExistence(timeout: 30))
        try audit(app, "\(prefix)ask-answer")
        any(app, "docs.ask.minimize").tap()
        XCTAssertTrue(field.waitForNonExistence(timeout: 5))
        canvas.tap()

        // The caret in a table, with the Table tab.
        tab(app, "insert").tap()
        app.buttons["office.insert.table"].firstMatch.tap()
        let insert = app.buttons["office.insert.table.insert"]
        XCTAssertTrue(insert.waitForExistence(timeout: 5))
        insert.tap()
        XCTAssertTrue(insert.waitForNonExistence(timeout: 5))
        app.typeText("Cell")
        XCTAssertTrue(tab(app, "table").waitForExistence(timeout: 5))
        tab(app, "table").tap()
        XCTAssertTrue(app.buttons["office.ribbon.table.rowBelow"].waitForExistence(timeout: 5))
        XCTAssertEqual(tabButtons.count, 4, "Table joins the tab row in a table")
        XCTAssertTrue(tab(app, "table").isSelected)
        try audit(app, "\(prefix)cell-table-tab")
        shot("t6-ios-\(language)-portrait-table")

        // The find bar.
        app.buttons["office.editor.find"].tap()
        XCTAssertTrue(app.textFields["office.find.field"].waitForExistence(timeout: 5))
        try audit(app, "\(prefix)find")
    }

    /// The screenshots for the report: each ribbon tab in both orientations, More, and the Table tab.
    @MainActor
    func testScreenshotTour() {
        let app = XCUIApplication()
        let canvas = openBlank(app)
        canvas.tap()
        app.typeText("Quarterly report\nThe page view shows the document at its own width.")
        for orientation in [UIDeviceOrientation.portrait, .landscapeLeft] {
            XCUIDevice.shared.orientation = orientation
            RunLoop.current.run(until: Date().addingTimeInterval(1.5))
            let name = orientation == .portrait ? "portrait" : "landscape"
            for id in ["home", "insert", "styles"] {
                tab(app, id).tap()
                RunLoop.current.run(until: Date().addingTimeInterval(0.5))
                shot("t2-ribbon-\(name)-\(id)")
            }
        }
        XCUIDevice.shared.orientation = .portrait
        RunLoop.current.run(until: Date().addingTimeInterval(1.5))
        tab(app, "home").tap()
        let more = app.buttons["office.ribbon.more"]
        if more.waitForExistence(timeout: 5) {
            more.tap()
            RunLoop.current.run(until: Date().addingTimeInterval(1))
            shot("t2-more-portrait")
            dismissPopover(app)
        }
        tab(app, "insert").tap()
        app.buttons["office.insert.table"].firstMatch.tap()
        let insert = app.buttons["office.insert.table.insert"]
        XCTAssertTrue(insert.waitForExistence(timeout: 5))
        shot("t2-table-picker-popover")
        insert.tap()
        XCTAssertTrue(insert.waitForNonExistence(timeout: 5))
        app.typeText("Cell")
        XCTAssertTrue(tab(app, "table").waitForExistence(timeout: 5), "the caret is in the new table")
        tab(app, "table").tap()
        RunLoop.current.run(until: Date().addingTimeInterval(0.5))
        shot("t2-cell-table-tab")
    }

    // MARK: Phase 6 Task 4: shortcuts, pointer and right-click

    /// Waits until `condition` holds or `timeout` passes.
    private func eventually(_ timeout: TimeInterval = 5, _ condition: () -> Bool) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if condition() { return true }
            RunLoop.current.run(until: Date().addingTimeInterval(0.2))
        }
        return condition()
    }

    /// Layouts whose keys for b, e, z, f, 1, = and ] are where the U.S. layout has them.
    static let usLayouts: Set<String> = ["com.apple.keylayout.US", "com.apple.keylayout.ABC",
                                         "com.apple.keylayout.USExtended", "com.apple.keylayout.USInternational-PC"]

    /// The Mac's current keyboard layout (its input source ID), read from the host's preferences; nil when it
    /// can't be read (not a simulator, or no such preference), and then the test runs.
    static func hostKeyboardLayout() -> String? {
        guard let home = ProcessInfo.processInfo.environment["SIMULATOR_HOST_HOME"] else { return nil }
        let url = URL(fileURLWithPath: home).appendingPathComponent("Library/Preferences/com.apple.HIToolbox.plist")
        guard let preferences = NSDictionary(contentsOf: url) else { return nil }
        return preferences["AppleCurrentKeyboardLayoutInputSourceID"] as? String
    }

    /// SPEC "Wide layout, ribbon, shortcuts and pointer" 7: hardware keys reach the page in the page view
    /// (landscape, so every Home group is in the row) and do what the ribbon's buttons show.
    @MainActor
    func testHardwareShortcutsReachTheDocument() throws {
        // XCUITest presses keys by their U.S. positions, and the simulator's hardware keyboard follows the Mac's
        // layout, so on another layout ⌘⇧= and ⌘] arrive as other characters (and ⌘B can too). The Mac's input
        // source is the user's to choose, so this skips there rather than failing.
        if let layout = Self.hostKeyboardLayout(), !Self.usLayouts.contains(layout) {
            throw XCTSkip("The Mac's keyboard layout is \(layout); XCUITest's typeKey needs a U.S. layout "
                          + "(\(Self.usLayouts.sorted().joined(separator: ", "))) for these shortcuts. Select U.S. or ABC to run it.")
        }
        let app = XCUIApplication()
        let canvas = openBlank(app, keyboard: true, extra: ["-officeTestHoldAutosave", "YES", "-officeTestExposeZoom", "YES"])
        XCUIDevice.shared.orientation = .landscapeLeft
        XCTAssertTrue(any(app, "office.ribbon").waitForExistence(timeout: 5))
        canvas.tap()
        app.typeText("Hello world")
        // Select "world" (Shift-Option-Left: the hardware keyboard's word selection).
        canvas.typeKey(XCUIKeyboardKey.leftArrow, modifierFlags: [.shift, .option])
        let bold = app.buttons["office.format.bold"]
        XCTAssertEqual(bold.value as? String, "Off")

        canvas.typeKey("b", modifierFlags: .command)
        XCTAssertTrue(eventually { bold.value as? String == "On" }, "⌘B: Bold is On (once, with the software keyboard up too)")

        canvas.typeKey("=", modifierFlags: [.command, .shift])
        let superscript = app.buttons["office.format.superscript"]
        XCTAssertTrue(eventually { superscript.value as? String == "On" }, "⌘⇧=: Superscript is On")

        canvas.typeKey("e", modifierFlags: .command)
        let center = app.buttons["office.format.center"]
        XCTAssertTrue(eventually { center.value as? String == "On" }, "⌘E: Center is On")

        canvas.typeKey("1", modifierFlags: [.command, .option])
        tab(app, "styles").tap()
        let heading = app.buttons["office.format.style.Heading1"]
        XCTAssertTrue(heading.waitForExistence(timeout: 5))
        XCTAssertTrue(eventually { heading.isSelected }, "⌘⌥1: the Styles tab marks Heading 1")
        tab(app, "home").tap()

        guard let before = probe(app) else { return XCTFail("no probe") }
        canvas.typeKey("]", modifierFlags: .command)
        XCTAssertTrue(eventually { self.probe(app)?.undo == before.undo + 1 }, "⌘]: one Increase Indent step")
        canvas.typeKey("z", modifierFlags: .command)
        XCTAssertTrue(eventually { self.probe(app)?.undo == before.undo }, "⌘Z undoes it")
        XCTAssertEqual(bold.value as? String, "On", "only the indent was undone")

        canvas.typeKey("f", modifierFlags: .command)
        XCTAssertTrue(app.textFields["office.find.field"].waitForExistence(timeout: 5), "⌘F: the find bar")
        shot("t4-shortcuts-applied")
    }

    /// Review M5 (SPEC 7 "Where they work"; spec §6): while the find field or Ask Senko's field has focus,
    /// ⌘B and ⌘E are the field's, never the document's.
    @MainActor
    func testTextFieldsKeepShortcutsAwayFromTheDocument() {
        let app = XCUIApplication()
        let canvas = openBlank(app, keyboard: true, extra: ["-officeTestHoldAutosave", "YES", "-officeTestExposeZoom", "YES",
                                                            "-docsAskFake", "YES"])
        canvas.tap()
        app.typeText("Hello")
        RunLoop.current.run(until: Date().addingTimeInterval(1))
        guard let before = probe(app) else { return XCTFail("no probe") }
        let bold = app.buttons["office.format.bold"], center = app.buttons["office.format.center"]

        app.buttons["office.editor.find"].tap()
        let field = app.textFields["office.find.field"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.tap()
        field.typeText("Hel")
        field.typeKey("b", modifierFlags: .command)
        field.typeKey("e", modifierFlags: .command)
        RunLoop.current.run(until: Date().addingTimeInterval(1))
        XCTAssertEqual(probe(app)?.undo, before.undo, "find: nothing recorded in the document")
        XCTAssertEqual(bold.value as? String, "Off", "find: not bold")
        if center.exists { XCTAssertEqual(center.value as? String, "Off", "find: not centered") }
        dismissAnyMenu(app)

        app.buttons["office.editor.topDraft"].tap()
        let prompt = any(app, "docs.ask.field")
        XCTAssertTrue(prompt.waitForExistence(timeout: 10))
        prompt.tap()
        prompt.typeText("Make it")
        prompt.typeKey("b", modifierFlags: .command)
        prompt.typeKey("e", modifierFlags: .command)
        RunLoop.current.run(until: Date().addingTimeInterval(1))
        XCTAssertEqual(probe(app)?.undo, before.undo, "Ask Senko: nothing recorded in the document")
        shot("t4-fields-keep-shortcuts")
    }

    /// The ribbon's buttons take the pointer's highlight (`.hoverEffect`).
    @MainActor
    func testRibbonButtonsHover() throws {
        let app = XCUIApplication()
        let canvas = openBlank(app, keyboard: true)
        canvas.tap()
        app.typeText("Hover")
        let bold = app.buttons["office.format.bold"]
        XCTAssertTrue(bold.waitForExistence(timeout: 5))
        bold.hover()
        RunLoop.current.run(until: Date().addingTimeInterval(0.6))
        shot("t4-hover-ribbon-bold")
        XCTAssertTrue(bold.isHittable)
    }

    /// The ⌘-hold overlay and the right-click menus, for the report (plan Task 4 Step 6).
    @MainActor
    func testRightClickScreenshotTour() throws {
        let app = XCUIApplication()
        let canvas = openBlank(app, keyboard: true)
        canvas.tap()
        app.typeText("Right-click shows the text menu here.")
        XCUIElement.perform(withKeyModifiers: .command) {
            RunLoop.current.run(until: Date().addingTimeInterval(2.5))
            shot("t4-command-hold-overlay")
        }
        dismissAnyMenu(app)
        canvas.typeKey(XCUIKeyboardKey.leftArrow, modifierFlags: [.shift, .option])
        let caret = canvas.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: canvas.frame.width / 2, dy: 90))
        caret.rightClick()
        RunLoop.current.run(until: Date().addingTimeInterval(1))
        shot("t4-rightclick-text")
        dismissAnyMenu(app)
    }

    /// A seeded fixture (src/shared/docs/fixtures) opened on the iPad.
    @MainActor
    private func openFixture(_ app: XCUIApplication, _ name: String) -> XCUIElement {
        let fixture = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("shared/docs/fixtures/\(name).docx")
        app.launchArguments += ["-AppleLanguages", "(en)", "-AppleLocale", "en_US", "-launchScreen", "3",
                                "-permissionWelcomeCompletedV2", "YES", "-officeHardwareKeyboard", "YES",
                                "-officeDocumentsTestFolder", "office-uitest-\(UUID().uuidString)",
                                "-officeDocumentsTestSeed", fixture.path]
        app.launch()
        XCTAssertTrue(app.buttons["home.office"].waitForExistence(timeout: 30))
        app.buttons["home.office"].tap()
        let row = app.buttons["office.document.\(name)"]
        XCTAssertTrue(row.waitForExistence(timeout: 10))
        row.tap()
        let canvas = app.descendants(matching: .any)["office.editor.canvas"]
        XCTAssertTrue(canvas.waitForExistence(timeout: 10))
        return canvas
    }

    private func dismissAnyMenu(_ app: XCUIApplication) {
        app.typeKey(XCUIKeyboardKey.escape, modifierFlags: [])
        RunLoop.current.run(until: Date().addingTimeInterval(0.5))
    }

    /// Right-click on a picture selects it and shows Alt Text, Replace and Delete with the platform's actions.
    @MainActor
    func testRightClickOnAPictureSelectsIt() throws {
        let app = XCUIApplication()
        let canvas = openFixture(app, "08-image")
        let handle = any(app, "office.picture.handle")
        let altText = app.descendants(matching: .any).matching(NSPredicate(format: "label == 'Alt Text'")).firstMatch
        // The picture follows "Our machine: " on the first line, about (253, 92) from the canvas's
        // top-left in portrait; a few points around it are tried.
        var found = false
        let origin = canvas.coordinate(withNormalizedOffset: .zero)
        search: for (dx, dy) in [(253.0, 92.0), (240, 85), (265, 100), (230, 100), (275, 85)] {
            origin.withOffset(CGVector(dx: dx, dy: dy)).rightClick()
            if altText.waitForExistence(timeout: 2) { found = true; break search }
            dismissAnyMenu(app)
        }
        XCTAssertTrue(found, "a right-click on the picture offers Alt Text")
        XCTAssertTrue(handle.exists, "and selects it")
        RunLoop.current.run(until: Date().addingTimeInterval(1))
        shot("t4-rightclick-picture")
        handle.hover()
        RunLoop.current.run(until: Date().addingTimeInterval(0.6))
        shot("t4-pointer-picture-handle")
    }

    /// Right-click on a table cell puts the caret in it and the menu offers the seven table commands after the
    /// platform's actions.
    @MainActor
    func testRightClickOnACellEntersIt() throws {
        let app = XCUIApplication()
        let canvas = openFixture(app, "06-table")
        XCTAssertTrue(eventually { (canvas.value as? String)?.contains("Victrola\t2000") == true }, String(describing: canvas.value))
        // The table's rows follow the "Shops" heading, from about 110 pt below the canvas's top in portrait; a
        // right-click goes down the second column until the menu has the table section.
        let rowBelow = app.descendants(matching: .any).matching(NSPredicate(format: "label == 'Insert Row Below'")).firstMatch
        let origin = canvas.coordinate(withNormalizedOffset: .zero)
        var found = false
        search: for dy in stride(from: 100.0, through: 240.0, by: 14.0) {
            origin.withOffset(CGVector(dx: canvas.frame.width * 0.62, dy: dy)).rightClick()
            RunLoop.current.run(until: Date().addingTimeInterval(1))
            // The compact edit menu shows UIKit's actions first; the table section follows on its next page.
            for _ in 0..<4 where !rowBelow.exists {
                let next = app.buttons["Next Page"]
                guard next.exists else { break }
                next.tap()
                RunLoop.current.run(until: Date().addingTimeInterval(0.5))
            }
            if rowBelow.exists { found = true; break search }
            dismissAnyMenu(app)
        }
        XCTAssertTrue(found, "a right-click in a cell offers the table commands")
        shot("t4-rightclick-cell-table-section")
        rowBelow.tap()
        // 06-table reads as five lines (the heading, three rows, the paragraph after): a sixth is the new row.
        XCTAssertTrue(eventually { ((canvas.value as? String)?.components(separatedBy: "\n").count ?? 0) == 6 },
                      "a row was added: \(String(describing: canvas.value))")
    }

    // MARK: Audit (as OfficeDocumentsUITests)

    @MainActor
    /// `popoverOpen`: a popover is modal, so the text behind it (the ribbon's fields, the page) is on
    /// screen but outside the accessibility tree; the audit reports it as elementless "potentially
    /// inaccessible text" (zero frame), which is skipped then.
    private func audit(_ app: XCUIApplication, _ state: String, popoverOpen: Bool = false,
                       file: StaticString = #filePath, line: UInt = #line) throws {
        shot("t2-audit-\(state)")
        let keyboard = app.keyboards.firstMatch
        var keyboardFrames: [CGRect] = []
        if keyboard.exists, let snapshot = try? keyboard.snapshot() {
            func collect(_ node: any XCUIElementSnapshot) {
                keyboardFrames.append(node.frame)
                node.children.forEach(collect)
            }
            collect(snapshot)
        }
        var found: [String] = []
        try app.performAccessibilityAudit(for: [.sufficientElementDescription, .hitRegion, .elementDetection, .trait]) { issue in
            if issue.element?.identifier == "office.editor.canvas", issue.auditType == .trait { return true }
            // The system keyboard's QuickType cells (on the iPad they aren't a third of the keyboard each).
            if issue.detailedDescription.contains("TUIPredictionViewCell") { return true }
            // Only elementless findings (XCUITest gives no element or frame for text it sees on screen but not
            // in the tree); anything it can point at, inside the popover too, is still reported. Each one skipped
            // is logged, so a pattern of them stays visible (Task 6 fix round 1, F4).
            // Element detection only, as the walks have reported it (raw value 2, Task 6 and the final fix).
            // The German walk once reported the same elementless, zero-frame finding as "…element" (Task 6).
            if popoverOpen, issue.element == nil, issue.auditType == .elementDetection,
               ["Potentially inaccessible text", "Potentially inaccessible element"].contains(issue.compactDescription) {
                print("audit \(state): skipped (popover open) \(issue.auditType.rawValue) \(issue.compactDescription): \(issue.detailedDescription)")
                return true
            }
            if let element = issue.element, element.identifier.isEmpty,
               element.elementType == .key || keyboardFrames.contains(element.frame)
                || Self.isQuickTypeSlot(element, over: keyboard) { return true }
            found.append("\(issue.auditType.rawValue) \(issue.compactDescription) | id \(issue.element?.identifier ?? "-") "
                         + "| label \(issue.element?.label ?? "-") | type \(issue.element?.elementType.rawValue ?? 0) "
                         + "| frame \(issue.element?.frame ?? .zero) | \(issue.detailedDescription)")
            return true
        }
        XCTAssertEqual(found, [], "\(state):\n" + found.joined(separator: "\n"), file: file, line: line)
    }

    @MainActor
    private static func isQuickTypeSlot(_ element: XCUIElement, over keyboard: XCUIElement) -> Bool {
        guard keyboard.exists, element.elementType == .button, element.label.isEmpty else { return false }
        let slot = element.frame, keys = keyboard.frame
        let resting = abs(slot.maxY - keys.minY) <= 2 || abs(slot.minY - keys.minY) <= 2
        return resting && slot.height <= 50 && abs(slot.width - keys.width / 3) <= 2
            && slot.minX >= keys.minX - 1 && slot.maxX <= keys.maxX + 1
    }

    private func shot(_ name: String) {
        let screenshot = XCUIScreen.main.screenshot()
        let attachment = XCTAttachment(screenshot: screenshot)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
        if let folder = ProcessInfo.processInfo.environment["SENKO_SHOT_DIR"] {
            try? screenshot.pngRepresentation.write(to: URL(fileURLWithPath: folder).appendingPathComponent("\(name).png"))
        }
    }
}
