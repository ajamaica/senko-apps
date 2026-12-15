import XCTest

/// S4 audits (spec §7; ruling 13): XCUITest's accessibility audit over the Slides editor's surfaces in English and German,
/// and the "every bar button on screen" walks in German, Russian and Japanese (Review Focus 5), as Docs has them
/// (OfficeDocumentsUITests, OfficeWideUITests). Each test walks what its device shows: the phone's Aa sheet, + grid and
/// ⋯; the iPad's ribbon tabs and More. Everything is found by id, so the walks are the same in every language. Run on
/// "Senko Slides Phone S2" and "Senko Slides iPad S2". No screenshots are written (the tour is Task 10's).
final class OfficeSlidesQualityUITests: XCTestCase {
    override func setUp() async throws {
        try await super.setUp()
        continueAfterFailure = true
        await MainActor.run { XCUIDevice.shared.orientation = .portrait }
    }

    @MainActor private var isPad: Bool { UIDevice.current.userInterfaceIdiom == .pad }

    @MainActor private func any(_ app: XCUIApplication, _ id: String) -> XCUIElement { app.descendants(matching: .any)[id].firstMatch }

    /// A new presentation in `language`, from Office › Documents › Slides (the last segment: its label is translated).
    @MainActor
    private func openNewPresentation(language: String, locale: String, _ extra: [String] = []) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments += ["-AppleLanguages", "(\(language))", "-AppleLocale", locale, "-launchScreen", "3",
                                "-permissionWelcomeCompletedV2", "YES", "-slidesAskFake", "PICTURE",
                                "-officeDocumentsTestFolder", "office-uitest-\(UUID().uuidString)"] + extra
        app.launch()
        XCTAssertTrue(app.buttons["home.office"].waitForExistence(timeout: 30))
        app.buttons["home.office"].tap()
        let kinds = app.descendants(matching: .any).matching(identifier: "office.kind").firstMatch.buttons
        XCTAssertTrue(kinds.firstMatch.waitForExistence(timeout: 10))
        kinds.element(boundBy: kinds.count - 1).tap()
        XCTAssertTrue(app.buttons["office.add"].waitForExistence(timeout: 10))
        app.buttons["office.add"].tap()
        let new = app.buttons["office.add.newPresentation"]
        XCTAssertTrue(new.waitForExistence(timeout: 5))
        new.tap()
        if !app.buttons["slides.editor.done"].waitForExistence(timeout: 8), new.exists { new.tap() }
        XCTAssertTrue(app.buttons["slides.editor.done"].waitForExistence(timeout: 20))
        return app
    }

    // MARK: The audit

    /// XCUITest's audit on what is on screen now; fails with every finding. Skipped, as Docs skips them: the canvas's own
    /// trait finding, and the system keyboard's unidentified keys and QuickType slots; with a popover (or the iPad's
    /// More Tools form sheet) open, up to `skipBehind` elementless "potentially inaccessible" findings for the text behind
    /// it (each logged). More than that fails, so text of the sheet's or popover's own can't be swallowed unnoticed.
    /// A failing state's screen is attached to the result bundle only, as Docs' helper does; nothing is written to disk.
    @MainActor
    private func audit(_ app: XCUIApplication, _ state: String, skipBehind: Int = 0,
                       file: StaticString = #filePath, line: UInt = #line) throws {
        let keyboard = app.keyboards.firstMatch
        var keyboardFrames: [CGRect] = []
        if keyboard.exists, let snapshot = try? keyboard.snapshot() {
            func collect(_ node: any XCUIElementSnapshot) { keyboardFrames.append(node.frame); node.children.forEach(collect) }
            collect(snapshot)
        }
        var found: [String] = []
        var skipped = 0
        try app.performAccessibilityAudit(for: [.sufficientElementDescription, .hitRegion, .elementDetection, .trait]) { issue in
            if let id = issue.element?.identifier, id.hasPrefix("slides.canvas"), issue.auditType == .trait { return true }
            if issue.detailedDescription.contains("TUIPredictionViewCell") { return true }
            if skipBehind > 0, issue.element == nil, issue.auditType == .elementDetection,
               ["Potentially inaccessible text", "Potentially inaccessible element"].contains(issue.compactDescription) {
                print("audit \(state): skipped (popover open) \(issue.compactDescription): \(issue.detailedDescription)")
                skipped += 1
                return true
            }
            if let element = issue.element, element.identifier.isEmpty, element.elementType == .key || keyboardFrames.contains(element.frame) { return true }
            found.append("\(issue.auditType.rawValue) \(issue.compactDescription) | id \(issue.element?.identifier ?? "-") "
                         + "| label \(issue.element?.label ?? "-") | frame \(issue.element?.frame ?? .zero) | \(issue.detailedDescription)")
            return true
        }
        if !found.isEmpty {
            // As Docs' audit helper: the screen goes into the result bundle only (never to disk), to find an elementless finding.
            let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
            attachment.name = "audit-\(state)"
            attachment.lifetime = .keepAlways
            add(attachment)
        }
        XCTAssertEqual(found, [], "\(state):\n" + found.joined(separator: "\n"), file: file, line: line)
        XCTAssertLessThanOrEqual(skipped, skipBehind, "\(state): more elementless findings than the editor behind gives", file: file, line: line)
    }

    /// The elementless findings the editor behind a modal panel gives, per idiom and language, exactly as observed (fix
    /// round 2), so any new one fails. Why they exist: while the ribbon's More popover or the iPad's More Tools form
    /// sheet is up, the editor is still drawn, dimmed, around it but is out of the accessibility tree, so the audit sees
    /// its text (the tab strip, the ribbon row, the title and its save status, the zoom) with no element to own it.
    /// - iPad, English: 7 (6 "Potentially inaccessible text", 1 "Potentially inaccessible element"), the same for both panels.
    /// - iPad, German: 6 (5 text, 1 element): the same dimmed editor, which the audit groups into one text region fewer.
    /// - Phone: 0. Its sheets cover the editor, and it has no ribbon More.
    @MainActor
    private func behindBound(_ language: String) -> Int {
        guard isPad else { return 0 }
        switch language {
        case "en": return 7
        case "de": return 6
        default: XCTFail("no observed count for \(language)"); return 0
        }
    }

    @MainActor
    private func dismissPopover(_ app: XCUIApplication) {
        let region = app.buttons["PopoverDismissRegion"]
        if region.exists { region.tap() } else { app.coordinate(withNormalizedOffset: CGVector(dx: 0.01, dy: 0.5)).tap() }
        RunLoop.current.run(until: Date().addingTimeInterval(0.6))
    }

    /// The editor, the iPad's ribbon tabs and More (or the phone's Aa tabs and + grid), the Ask card and More Tools.
    @MainActor
    private func auditWalk(language: String, locale: String) throws {
        let app = openNewPresentation(language: language, locale: locale)
        try audit(app, "\(language)-editor")
        if isPad {
            for tab in ["home", "insert", "design", "animate", "slideshow", "review", "view"] {
                let button = app.buttons["slides.ribbon.tab.\(tab)"]
                guard button.waitForExistence(timeout: 5) else { XCTFail("tab \(tab)"); continue }
                var swipes = 0
                while !button.isHittable && swipes < 6 { any(app, "slides.ribbon.tabs").swipeLeft(); swipes += 1 }
                button.tap()
                try audit(app, "\(language)-tab-\(tab)")
            }
            var swipes = 0
            while !app.buttons["slides.ribbon.tab.home"].isHittable && swipes < 6 { any(app, "slides.ribbon.tabs").swipeRight(); swipes += 1 }
            app.buttons["slides.ribbon.tab.home"].tap()
            if app.buttons["slides.ribbon.more"].exists {
                app.buttons["slides.ribbon.more"].tap()
                XCTAssertTrue(any(app, "slides.ribbon.more.menu").waitForExistence(timeout: 5))
                try audit(app, "\(language)-more", skipBehind: behindBound(language))
                dismissPopover(app)
                // A tap while More is still leaving is dropped: wait for it to be gone.
                XCTAssertTrue(any(app, "slides.ribbon.more.menu").waitForNonExistence(timeout: 5), "More closed")
            }
            any(app, "slides.ribbon.asksenko").tap()
            if !any(app, "slides.ask.field").waitForExistence(timeout: 10) { any(app, "slides.ribbon.asksenko").tap() }
        } else {
            app.buttons["slides.editor.format"].tap()
            XCTAssertTrue(any(app, "slides.format.sheet").waitForExistence(timeout: 5))
            // The pill buttons only (not elements nested in them), so each tab is tapped and audited once.
            let tabs = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'slides.format.tab.'"))
            var tabIDs: [String] = []
            for index in 0..<tabs.count where !tabIDs.contains(tabs.element(boundBy: index).identifier) {
                tabIDs.append(tabs.element(boundBy: index).identifier)
            }
            XCTAssertFalse(tabIDs.isEmpty, "the Aa tabs")
            for id in tabIDs {
                app.buttons[id].firstMatch.tap()
                try audit(app, "\(language)-format-\(id)")
            }
            app.buttons["slides.format.close"].tap()
            app.buttons["slides.editor.insert"].tap()
            XCTAssertTrue(any(app, "slides.insert").waitForExistence(timeout: 5))
            try audit(app, "\(language)-insert")
            app.buttons["slides.insert.close"].tap()
            tapAsk(app)
        }
        XCTAssertTrue(any(app, "slides.ask.field").waitForExistence(timeout: 10))
        try audit(app, "\(language)-ask")
        any(app, "slides.ask.minimize").tap()
        // More Tools: the editor's ⋯ on both idioms (pre-flight F2: the ribbon has it in More only at the largest sizes).
        app.buttons["slides.editor.more"].tap()
        XCTAssertTrue(app.buttons["slides.editor.moretools"].waitForExistence(timeout: 5))
        app.buttons["slides.editor.moretools"].tap()
        XCTAssertTrue(any(app, "slides.moretools").waitForExistence(timeout: 10))
        // On an iPad More Tools is a form sheet: the editor stays drawn, dimmed, around it but is outside the tree while
        // the sheet is modal, so its text is skipped as behind a popover (elementless findings only; the sheet's own
        // elements are all still audited). A phone's sheet covers the editor, so nothing is skipped there.
        try audit(app, "\(language)-moretools", skipBehind: behindBound(language))
        app.buttons["slides.moretools.done"].tap()
    }

    @MainActor func testTheEditorPassesTheAccessibilityAudit() throws { try auditWalk(language: "en", locale: "en_US") }
    @MainActor func testTheEditorPassesTheAccessibilityAuditInGerman() throws { try auditWalk(language: "de", locale: "de_DE") }

    // MARK: The walks (Review Focus 5)

    /// Every one of `ids` that exists is hittable and inside the window; the ones that exist are returned. `required`:
    /// each must exist (a fixed list, so a control gone from the tree fails rather than being passed over).
    @MainActor
    @discardableResult
    private func assertOnScreen(_ app: XCUIApplication, _ ids: [String], _ state: String, required: Bool = false,
                                file: StaticString = #filePath, line: UInt = #line) -> [String] {
        let window = app.windows.firstMatch.frame
        var checked: [String] = []
        for id in ids {
            let element = any(app, id)
            guard element.exists else {
                if required { XCTFail("\(state): \(id) is missing", file: file, line: line) }
                continue
            }
            checked.append(id)
            XCTAssertTrue(element.isHittable, "\(state): \(id) (\(element.label)) is not hittable", file: file, line: line)
            XCTAssertTrue(window.contains(element.frame.integral.insetBy(dx: 1, dy: 1)),
                          "\(state): \(id) (\(element.label)) at \(element.frame) is outside \(window)", file: file, line: line)
            XCTAssertFalse(element.label.count == 2 && element.label.hasSuffix("…"), "\(state): \(id) cut to \(element.label)", file: file, line: line)
        }
        return checked
    }

    /// Ask Senko: the ribbon's pill in a wide window (the editors' shared shell has no Ask in the bar there), else the bar's.
    @MainActor
    private func tapAsk(_ app: XCUIApplication) {
        let pill = any(app, "slides.ribbon.asksenko")
        (pill.exists ? pill : app.buttons["slides.ask"]).tap()
    }

    /// The ids under `prefix` on screen now (the rows of a sheet, the tools of a ribbon tab).
    @MainActor
    private func ids(_ app: XCUIApplication, prefix: String) -> [String] {
        let query = app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH %@", prefix))
        return (0..<query.count).map { query.element(boundBy: $0).identifier }.filter { !$0.isEmpty }
    }

    @MainActor
    private func barWalk(language: String, locale: String) {
        let app = openNewPresentation(language: language, locale: locale)
        XCTAssertNotEqual(app.buttons["slides.editor.done"].label, "Done", "the editor is in \(language)")
        let bar = ["slides.editor.done", "slides.editor.undo", "slides.editor.redo", "slides.editor.insert", "slides.editor.format",
                   "slides.ask", "slides.editor.play", "slides.editor.share", "slides.editor.more", "slides.editor.title"]
        XCTAssertGreaterThanOrEqual(assertOnScreen(app, bar, "\(language) top bar").count, 5)
        if isPad {
            // The tab strip scrolls when it doesn't fit (S2), so only its tabs are filtered to the ones in view (pre-flight
            // F9): those are whole, the first is in view, and swiping brings the last one in. Every other set is
            // unfiltered, so a control pushed off screen fails.
            let strip = any(app, "slides.ribbon.tabs")
            XCTAssertTrue(app.buttons["slides.ribbon.tab.home"].isHittable, "\(language): the first tab is in view")
            assertOnScreen(app, ids(app, prefix: "slides.ribbon.tab.").filter { app.buttons[$0].isHittable }, "\(language) tabs")
            let last = app.buttons["slides.ribbon.tab.view"]
            var swipes = 0
            while !last.isHittable && swipes < 6 { strip.swipeLeft(); swipes += 1 }
            XCTAssertEqual(assertOnScreen(app, ["slides.ribbon.tab.view"], "\(language) last tab").count, 1)
            for tab in ["home", "insert", "design", "animate"] {
                let button = app.buttons["slides.ribbon.tab.\(tab)"]
                swipes = 0
                while !button.isHittable && swipes < 6 { strip.swipeRight(); swipes += 1 }
                button.tap()
                RunLoop.current.run(until: Date().addingTimeInterval(0.5))
                let row = ids(app, prefix: "slides.ribbon.").filter { !$0.hasPrefix("slides.ribbon.tab") && $0 != "slides.ribbon.more.menu" }
                XCTAssertFalse(row.isEmpty, "\(language) \(tab) row has tools")
                assertOnScreen(app, row, "\(language) \(tab) row")
            }
            // Ask Senko sits beside the tabs on Home only.
            swipes = 0
            while !app.buttons["slides.ribbon.tab.home"].isHittable && swipes < 6 { strip.swipeRight(); swipes += 1 }
            app.buttons["slides.ribbon.tab.home"].tap()
            XCTAssertEqual(assertOnScreen(app, ["slides.ribbon.asksenko"], "\(language) Ask Senko").count, 1)
            any(app, "slides.ribbon.asksenko").tap()
        } else {
            app.buttons["slides.editor.format"].tap()
            XCTAssertTrue(any(app, "slides.format.sheet").waitForExistence(timeout: 5))
            assertOnScreen(app, ids(app, prefix: "slides.format.tab.") + ["slides.format.undo", "slides.format.redo", "slides.format.close"], "\(language) Aa header", required: true)
            app.buttons["slides.format.close"].tap()
            app.buttons["slides.editor.insert"].tap()
            XCTAssertTrue(any(app, "slides.insert").waitForExistence(timeout: 5))
            // The grid is lazy and scrolls vertically: each of its known tiles (SlideRibbon.insertGrid) is scrolled to
            // until it exists and is hittable, and must then be whole on screen. Afterwards no tile is one the walk
            // doesn't know.
            for tile in Self.insertGrid {
                var swipes = 0
                while !(any(app, tile).exists && any(app, tile).isHittable) && swipes < 4 { any(app, "slides.insert").swipeUp(); swipes += 1 }
                assertOnScreen(app, [tile], "\(language) + grid", required: true)
            }
            let unknown = Set(ids(app, prefix: "slides.insert.")).subtracting(Self.insertGrid + ["slides.insert.close"])
            XCTAssertEqual(unknown, [], "\(language) + grid: tiles the walk doesn't know")
            assertOnScreen(app, ["slides.insert.close"], "\(language) + grid", required: true)
            app.buttons["slides.insert.close"].tap()
            tapAsk(app)
        }
        XCTAssertTrue(any(app, "slides.ask.field").waitForExistence(timeout: 10))
        assertOnScreen(app, ["slides.ask.field", "slides.ask.send", "slides.ask.minimize"], "\(language) Ask panel", required: true)
        any(app, "slides.ask.minimize").tap()
    }

    @MainActor func testEveryBarButtonStaysOnScreenInGerman() { barWalk(language: "de", locale: "de_DE") }
    @MainActor func testEveryBarButtonStaysOnScreenInRussian() { barWalk(language: "ru", locale: "ru_RU") }
    @MainActor func testEveryBarButtonStaysOnScreenInJapanese() { barWalk(language: "ja", locale: "ja_JP") }

    /// The + grid's tiles in order (SlideRibbon.insertGrid; the test target can't see the app's types).
    private static let insertGrid = ["textbox", "shape", "picture", "table", "chart", "smartart", "wordart", "media", "link",
                                     "symbol", "datetime", "slidenumber", "moretools"].map { "slides.insert." + $0 }

    // MARK: The row at the largest text size (fix round 1)

    /// At the largest accessibility text size in German, every ribbon tool of every main tab is no taller than the row
    /// (64) and lies inside the ribbon, and every caption and symbol it draws lies inside its tile: nothing spills past
    /// the row.
    /// No screenshots (large text).
    @MainActor
    func testRibbonTilesStayInsideTheRowAtTheLargestTextSize() throws {
        try XCTSkipUnless(isPad, "wide windows: run on Senko Slides iPad S2")
        let app = openNewPresentation(language: "de", locale: "de_DE",
                                      ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"])
        let ribbon = any(app, "slides.ribbon")
        XCTAssertTrue(ribbon.waitForExistence(timeout: 10))
        let strip = any(app, "slides.ribbon.tabs")
        let toolQuery = NSPredicate(format: "identifier BEGINSWITH 'slides.ribbon.' AND NOT (identifier BEGINSWITH 'slides.ribbon.tab') "
                                    + "AND identifier != 'slides.ribbon.asksenko'")
        var checked = 0
        for tab in ["home", "insert", "design", "animate", "slideshow", "review", "view"] {
            let button = app.buttons["slides.ribbon.tab.\(tab)"]
            var swipes = 0
            while !button.isHittable && swipes < 6 { strip.swipeLeft(); swipes += 1 }
            swipes = 0
            while !button.isHittable && swipes < 6 { strip.swipeRight(); swipes += 1 }
            button.tap()
            RunLoop.current.run(until: Date().addingTimeInterval(0.5))
            let bounds = ribbon.frame.insetBy(dx: -0.5, dy: -0.5)
            let tools = app.buttons.matching(toolQuery)
            XCTAssertGreaterThan(tools.count, 0, "\(tab) has tools")
            for tool in tools.allElementsBoundByIndex {
                let tile = tool.frame
                XCTAssertLessThanOrEqual(tile.height, 64.5, "\(tab): \(tool.identifier) (\(tool.label)) at \(tile) is \(tile.height) tall")
                XCTAssertTrue(bounds.contains(tile), "\(tab): \(tool.identifier) at \(tile) is outside the ribbon \(bounds)")
                for part in tool.staticTexts.allElementsBoundByIndex + tool.images.allElementsBoundByIndex {
                    XCTAssertTrue(tile.insetBy(dx: -0.5, dy: -0.5).contains(part.frame),
                                  "\(tab): \(tool.identifier)'s \"\(part.label)\" at \(part.frame) spills out of \(tile)")
                }
                checked += 1
            }
        }
        XCTAssertGreaterThanOrEqual(checked, 7, "tools checked")
    }

    /// The tallest line of text in the Insert tab's Shapes gallery and Table picker popovers, opened from the ribbon row,
    /// at a text size.
    @MainActor
    private func panelTextHeights(_ category: String) -> (gallery: CGFloat, picker: CGFloat) {
        let app = openNewPresentation(language: "en", locale: "en_US", ["-UIPreferredContentSizeCategoryName", category])
        let strip = any(app, "slides.ribbon.tabs")
        XCTAssertTrue(strip.waitForExistence(timeout: 10))
        app.buttons["slides.ribbon.tab.insert"].tap()
        // A single line's height follows the font size (the smallest text frame: a one-line label).
        func lineHeight(_ panel: XCUIElement) -> CGFloat {
            panel.descendants(matching: .staticText).allElementsBoundByIndex.map(\.frame.height).filter { $0 > 0 }.min() ?? 0
        }
        func close(_ panel: XCUIElement) {
            // Escape (the iPad sim has a hardware keyboard), else a tap outside the popover: on the canvas, then the rail.
            app.typeKey(XCUIKeyboardKey.escape, modifierFlags: [])
            for point in [CGVector(dx: 0.9, dy: 0.9), CGVector(dx: 0.6, dy: 0.97), CGVector(dx: 0.02, dy: 0.6)] where panel.exists {
                if panel.waitForNonExistence(timeout: 2) { break }
                app.coordinate(withNormalizedOffset: point).tap()
            }
            XCTAssertTrue(panel.waitForNonExistence(timeout: 5), "\(category): the popover closed")
        }
        let table = app.buttons["slides.ribbon.table"].firstMatch
        XCTAssertTrue(table.waitForExistence(timeout: 5) && table.isHittable, "\(category): Table is in the row at \(table.frame)")
        table.tap()
        let picker = any(app, "slides.ribbon.table.insert")
        XCTAssertTrue(picker.waitForExistence(timeout: 5), "\(category): the Table picker")
        // The picker's Insert button is one line of body text (its label is the button's, with no text element of its own).
        let pickerHeight = picker.frame.height
        close(picker)
        let shapes = app.buttons["slides.ribbon.shape"].firstMatch
        XCTAssertTrue(shapes.waitForExistence(timeout: 5) && shapes.isHittable, "\(category): Shapes is in the row")
        shapes.tap()
        let gallery = any(app, "slides.ribbon.shape.gallery")
        XCTAssertTrue(gallery.waitForExistence(timeout: 5), "\(category): the Shapes gallery")
        let galleryHeight = lineHeight(gallery)
        // The gallery is left open: the app ends here.
        app.terminate()
        return (galleryHeight, pickerHeight)
    }

    /// Fix round 2 (re-review N1): the ribbon row's glyph cap stops at the row. The galleries and pickers its tools present
    /// keep the full text size, so at AccessibilityXXXL their text is larger than at xxxLarge. No screenshots.
    @MainActor
    func testRibbonPanelsKeepTheFullTextSize() throws {
        try XCTSkipUnless(isPad, "wide windows: run on Senko Slides iPad S2")
        let capped = panelTextHeights("UICTContentSizeCategoryXXXL")
        let largest = panelTextHeights("UICTContentSizeCategoryAccessibilityXXXL")
        print("panel text heights: xxxLarge \(capped), AccessibilityXXXL \(largest)")
        XCTAssertGreaterThan(capped.gallery, 0)
        XCTAssertGreaterThan(capped.picker, 0)
        XCTAssertGreaterThan(largest.gallery, capped.gallery * 1.3, "the Shapes gallery's text grows past xxxLarge: \(capped) → \(largest)")
        XCTAssertGreaterThan(largest.picker, capped.picker * 1.3, "the Table picker's text grows past xxxLarge: \(capped) → \(largest)")
    }
}
