import XCTest

/// Office › Documents › Slides: + › New Presentation opens the Slides editor, and its back button
/// returns to Documents, where the presentation is listed. Runs on
/// "Senko Office Tests". `SENKO_SHOT_DIR` (TEST_RUNNER_SENKO_SHOT_DIR) also saves screenshots.
final class OfficeSlidesUITests: XCTestCase {
    override func setUp() async throws {
        try await super.setUp()
        continueAfterFailure = false
        // A landscape test leaves the simulator turned; every test starts upright.
        await MainActor.run { XCUIDevice.shared.orientation = .portrait }
    }

    @MainActor
    func testNewPresentationOpensFromDocumentsAndReturnsThere() {
        let folder = ProcessInfo.processInfo.environment["SENKO_SHOT_DIR"]
        let app = launchIntoSlides()
        let slidesTab = app.descendants(matching: .any).matching(identifier: "office.kind").firstMatch.buttons["Slides"]
        XCTAssertTrue(slidesTab.isSelected)
        shot(folder, "slides-1-documents")

        app.buttons["office.add"].tap()
        XCTAssertTrue(app.buttons["office.add.newPresentation"].waitForExistence(timeout: 5))
        shot(folder, "slides-2-add-menu")
        app.buttons["office.add.newPresentation"].tap()

        let done = app.buttons["slides.editor.done"]
        XCTAssertTrue(done.waitForExistence(timeout: 20))
        let title = app.buttons["slides.editor.title"]
        XCTAssertTrue(title.waitForExistence(timeout: 20))
        XCTAssertTrue(title.label.contains("Untitled Presentation"), "the title row names the deck: \(title.label)")
        XCTAssertTrue(title.label.contains("Saved"), "and its save state: \(title.label)")
        for id in ["slides.editor.undo", "slides.ask", "slides.editor.more"] {
            XCTAssertTrue(app.buttons[id].exists, "\(id) in the top bar")
        }
        XCTAssertTrue(app.buttons["slides.editor.share"].exists, "Share in the bar (the editors' shared shell)")
        // Phones have Play in the bottom tool bar (and at the head of ⋯), not the top bar.
        XCTAssertEqual(app.buttons["slides.editor.play"].exists, UIDevice.current.userInterfaceIdiom == .pad, "Play in the bar on an iPad only")
        if UIDevice.current.userInterfaceIdiom == .phone {
            for id in ["slides.editor.insert", "slides.editor.format"] { XCTAssertTrue(app.buttons[id].exists, "\(id) on a phone") }
            XCTAssertFalse(app.otherElements["slides.ribbon"].exists, "no ribbon on a phone")
        } else {
            XCTAssertTrue(app.otherElements["slides.ribbon"].waitForExistence(timeout: 10), "the ribbon on an iPad")
        }
        XCTAssertFalse(app.buttons["Insert"].exists && app.buttons["Tools"].exists, "the old families strip is gone")
        shot(folder, "slides-3-editor")
        done.tap()

        let row = app.buttons["office.presentation.Untitled Presentation"].firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 10), "back in Documents, with the new presentation listed")
        shot(folder, "slides-4-listed")

        // Leave the shared Slides store as it was.
        row.swipeLeft()
        app.buttons["Delete"].firstMatch.tap()
        XCTAssertTrue(app.alerts["Delete Presentation?"].waitForExistence(timeout: 5))
        app.alerts.buttons["Delete"].tap()
    }

    /// A chat card or the agent asks for a deck that isn't in Documents: no library, no blank screen.
    @MainActor
    func testAMissingPresentationShowsUnavailable() {
        let app = XCUIApplication()
        app.launchArguments += ["-AppleLanguages", "(en)", "-AppleLocale", "en_US", "-launchScreen", "3",
                                "-permissionWelcomeCompletedV2", "YES",
                                "-officeDocumentsTestFolder", "office-uitest-\(UUID().uuidString)",
                                "-decksTestOpenMissing", "YES"]
        app.launch()
        XCTAssertTrue(app.otherElements["slides.editor.unavailable"].waitForExistence(timeout: 30))
        app.buttons["slides.editor.done"].tap()
        XCTAssertFalse(app.otherElements["slides.editor.unavailable"].waitForExistence(timeout: 3))
    }

    /// ⋯ › Delete removes the open presentation and returns to Documents.
    @MainActor
    func testDeletingFromTheMenuReturnsToDocuments() {
        let app = openNewPresentation()
        deleteOpenPresentation(app)
        XCTAssertFalse(app.buttons["office.presentation.Untitled Presentation"].firstMatch.waitForExistence(timeout: 3))
        XCTAssertFalse(app.otherElements["slides.editor.unavailable"].exists)
    }

    /// The rail: thumbnails named "Slide n of m", the current one selected; its menu adds a slide.
    @MainActor
    func testTheRailShowsThumbnailsAndAddsASlide() {
        let app = openNewPresentation()
        let first = app.buttons["slides.rail.slide.1"]
        XCTAssertTrue(first.waitForExistence(timeout: 20))
        XCTAssertTrue(first.label.hasPrefix("Slide 1 of 1"), first.label)
        XCTAssertTrue(first.isSelected)
        first.press(forDuration: 1)
        app.buttons["New Slide"].tap()
        XCTAssertTrue(app.buttons["slides.rail.slide.2"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons["slides.rail.slide.2"].label.hasPrefix("Slide 2 of 2"))
        deleteOpenPresentation(app)
    }

    /// A menu action on a slide that isn't current selects it first, then acts on it (not on the old current slide).
    @MainActor
    func testTheRailMenuActsOnTheSlideItWasOpenedOn() {
        let app = openNewPresentation()
        let first = app.buttons["slides.rail.slide.1"]
        XCTAssertTrue(first.waitForExistence(timeout: 20))
        first.press(forDuration: 1)
        app.buttons["New Slide"].tap()
        let second = app.buttons["slides.rail.slide.2"]
        XCTAssertTrue(second.waitForExistence(timeout: 10))
        second.tap()
        first.press(forDuration: 1)
        app.buttons["Delete Slide"].tap()
        let gone = expectation(for: NSPredicate(format: "exists == false"), evaluatedWith: app.buttons["slides.rail.slide.2"])
        wait(for: [gone], timeout: 10)
        XCTAssertTrue(app.buttons["slides.rail.slide.1"].label.hasPrefix("Slide 1 of 1"), app.buttons["slides.rail.slide.1"].label)
        deleteOpenPresentation(app)
    }

    /// ⌘B bolds and only bolds; one ⌘Z takes the bold back and a second the text box (S1 bug; S2 carry: assert Bold).
    @MainActor
    func testCommandZOnlyUndoes() throws {
        // The phone simulator drops hardware ⌘ keys; run this on the iPad simulator.
        try XCTSkipIf(UIDevice.current.userInterfaceIdiom != .pad, "needs the iPad simulator's hardware keyboard")
        let app = openNewPresentation()
        XCTAssertTrue(app.otherElements["slides.ribbon"].waitForExistence(timeout: 10))
        app.buttons["slides.ribbon.tab.insert"].tap()
        app.buttons["slides.ribbon.textbox"].tap()
        XCTAssertTrue(app.buttons["slides.ribbon.tab.shape"].waitForExistence(timeout: 10), "a text box, selected")
        // A sheet opened and closed over the editor: the host takes the keys back afterwards.
        app.buttons["slides.editor.more"].tap()
        app.buttons["slides.editor.moretools"].tap()
        XCTAssertTrue(app.buttons["slides.moretools.done"].waitForExistence(timeout: 10))
        app.buttons["slides.moretools.done"].tap()
        XCTAssertTrue(waitFor { !app.descendants(matching: .any)["slides.moretools"].exists }, "More Tools closed")
        XCTAssertTrue(waitFor { app.buttons["slides.editor.undo"].isEnabled }, "Undo ready")
        app.buttons["slides.ribbon.tab.home"].tap()
        let bold = app.buttons["slides.ribbon.bold"]
        XCTAssertEqual(bold.value as? String, "Off")
        XCTAssertTrue(typeKey(app, "b", .command, presses: 5) { (bold.value as? String) == "On" }, "⌘B bolded the box")
        XCTAssertTrue(app.buttons["slides.ribbon.tab.shape"].exists, "…and undid nothing")
        XCTAssertTrue(typeKey(app, "z", .command) { (bold.value as? String) == "Off" }, "one ⌘Z takes the bold back")
        XCTAssertTrue(app.buttons["slides.ribbon.tab.shape"].exists, "…and only the bold")
        XCTAssertTrue(typeKey(app, "z", .command) { !app.buttons["slides.ribbon.tab.shape"].exists }, "a second ⌘Z takes the box back")
        XCTAssertTrue(app.buttons["slides.ribbon.tab.home"].isSelected, "…and nothing else ran: Home is open")
        deleteOpenPresentation(app)
    }

    /// Spec §5.3 on the iPad's keyboard: ⌘D duplicates the selected box (each object listed as slides.canvas.object.<id>)
    /// and ⌘Z takes the copy back. XCUITest's bare ⌫ and ⌘↩ never reach the app on the iPad simulator (S3 Task 5 report),
    /// so SlidesKeyCommandsTests pins them through the host (testDeleteRemovesTheSelectedBox, testNewSlideRunsThroughTheHost).
    @MainActor
    func testTheSlideShortcutsRunTheirCommands() throws {
        try XCTSkipIf(UIDevice.current.userInterfaceIdiom != .pad, "needs the iPad simulator's hardware keyboard")
        let app = openNewPresentation()
        XCTAssertTrue(app.otherElements["slides.ribbon"].waitForExistence(timeout: 10))
        let objects = app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH 'slides.canvas.object.'"))
        app.buttons["slides.ribbon.tab.insert"].tap()
        app.buttons["slides.ribbon.textbox"].tap()
        XCTAssertTrue(app.buttons["slides.ribbon.tab.shape"].waitForExistence(timeout: 10))
        let count = objects.count
        XCTAssertGreaterThan(count, 0, "the canvas lists its objects")
        XCTAssertTrue(typeKey(app, "d", .command, presses: 5) { objects.count == count + 1 }, "⌘D duplicated the box: \(objects.count)")
        // The iPad simulator sometimes drops the chord after the first one too (Task 14: the copy stayed after one ⌘Z). A
        // re-press goes only while the copy is still there after typeKey's 5 s wait, and stops at any undo. A first ⌘Z that
        // was only late could still land next to a re-press, so the count is read again after a settle: exactly one undo.
        XCTAssertTrue(typeKey(app, "z", .command, presses: 3) { objects.count <= count }, "⌘Z took the copy back: \(objects.count)")
        RunLoop.current.run(until: Date().addingTimeInterval(1.5))
        XCTAssertEqual(objects.count, count, "…and only the copy: one undo ran")
        deleteOpenPresentation(app)
    }

    /// Editing a text box still works end to end with the key host behind the canvas: text typed in the editor, a ⌫
    /// typed into it deletes a letter, and the box is still there afterwards. XCUITest's ⌫ here is typed text, not a
    /// hardware key, so the ruling-14 guard itself (a hardware ⌫ never deletes the box while text is edited) is pinned by
    /// the hosted SlidesKeyCommandsTests.testATextInputBeingEditedKeepsItsKeys.
    @MainActor
    func testBackspaceWhileEditingTextDeletesText() throws {
        try XCTSkipIf(UIDevice.current.userInterfaceIdiom != .pad, "needs the iPad simulator's hardware keyboard")
        let app = openNewPresentation()
        XCTAssertTrue(app.otherElements["slides.ribbon"].waitForExistence(timeout: 10))
        let objects = app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH 'slides.canvas.object.'"))
        app.buttons["slides.ribbon.tab.insert"].tap()
        app.buttons["slides.ribbon.textbox"].tap()
        XCTAssertTrue(app.buttons["slides.ribbon.tab.shape"].waitForExistence(timeout: 10), "a text box, selected")
        let count = objects.count
        app.buttons["slides.ribbon.tab.shape"].tap()
        app.buttons["slides.ribbon.edittext"].tap()
        let text = app.textViews["decks.slide.text"]
        XCTAssertTrue(text.waitForExistence(timeout: 10), "the text editor")
        text.tap()
        text.typeText("xyz")
        // The caret follows what was typed, wherever the tap put it: ⌫ takes the "z".
        XCTAssertTrue(waitFor { (text.value as? String)?.contains("xyz") == true }, "typed: \(String(describing: text.value))")
        let typed = (text.value as? String) ?? ""
        // ⌫ typed into the text view, as the repo's other UI tests delete text (a bare typeKey ⌫ never lands here).
        text.typeText(XCUIKeyboardKey.delete.rawValue)
        XCTAssertTrue(waitFor { (text.value as? String) == typed.replacingOccurrences(of: "xyz", with: "xy") },
                      "⌫ deleted a letter: \(String(describing: text.value))")
        XCTAssertTrue(app.buttons["slides.ribbon.tab.shape"].exists, "…and the box is still selected")
        // Close waits out the editor's autosave (disabled while busy); a tap that lands as it saves is taken again.
        let close = app.buttons["Close"].firstMatch
        XCTAssertTrue(waitFor { close.isEnabled }, "Close ready")
        close.tap()
        if !waitFor(5, { !text.exists }), close.exists { close.tap() }
        XCTAssertTrue(waitFor { !text.exists }, "the editor closed")
        XCTAssertTrue(waitFor { objects.count == count }, "the box is still there: \(objects.count)")
        deleteOpenPresentation(app)
    }

    /// A point on the slide, as fractions of its width and height (spec §6 `slides.canvas.slide`). When XCUITest doesn't
    /// expose that id, the point is found from `slides.canvas` (DeckMainView, the editor's canvas area). DeckCanvas fits the
    /// slide, centred, into the area above the speaker-notes row (`slides.notes`, when shown) and, when the slide would
    /// otherwise sit under it, below the floating control (`slides.canvas.tools`, DeckCanvas.toolsBand), inset 16 pt on
    /// every side, at the new presentation's 16:9.
    @MainActor
    private func slidePoint(_ app: XCUIApplication, _ x: CGFloat, _ y: CGFloat) -> XCUICoordinate {
        let slide = app.descendants(matching: .any)["slides.canvas.slide"].firstMatch
        if slide.waitForExistence(timeout: 2) { return slide.coordinate(withNormalizedOffset: CGVector(dx: x, dy: y)) }
        let canvas = app.descendants(matching: .any)["slides.canvas"].firstMatch
        XCTAssertTrue(canvas.waitForExistence(timeout: 20), "the canvas")
        var area = canvas.frame
        let notes = app.descendants(matching: .any)["slides.notes"].firstMatch
        if notes.exists, notes.frame.minY > area.minY, notes.frame.minY < area.maxY {
            area = CGRect(x: area.minX, y: area.minY, width: area.width, height: notes.frame.minY - 12 - area.minY)
        }
        let tools = app.descendants(matching: .any)["slides.canvas.tools"].firstMatch
        if tools.exists {
            let fit = min(area.width - 32, (area.height - 32) * 16 / 9)
            let slide = CGRect(x: area.midX - fit / 2, y: area.midY - fit * 9 / 32, width: fit, height: fit * 9 / 16)
            if slide.intersects(tools.frame) {
                // DeckCanvas.toolsBand: the slide's 16-pt margin starts 12 pt above the control's bottom (its inset).
                let top = tools.frame.maxY - 12
                area = CGRect(x: area.minX, y: top, width: area.width, height: area.maxY - top)
            }
        }
        let width = min(area.width - 32, (area.height - 32) * 16 / 9)
        let height = width * 9 / 16
        let origin = CGPoint(x: area.midX - width / 2, y: area.midY - height / 2)
        return canvas.coordinate(withNormalizedOffset: .zero)
            .withOffset(CGVector(dx: origin.x - canvas.frame.minX + width * x, dy: origin.y - canvas.frame.minY + height * y))
    }

    /// Spec §5.2: a long press on the title placeholder opens the object menu on it; Duplicate adds a copy, Arrange ▸ Send to
    /// Back moves the pressed object behind the rest, Alt Text opens its form. (A long press is the press-and-hold every
    /// window has; a pointer's right-click opens the same UIContextMenuInteraction.) Ruling 17: phones get it by long press too.
    @MainActor
    func testTheCanvasMenuActsOnTheObjectUnderThePress() throws {
        let app = openNewPresentation()
        let objects = app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH 'slides.canvas.object.'"))
        XCTAssertTrue(waitFor(20) { objects.count >= 1 }, "the title slide's placeholders")
        /// The canvas lists its objects in drawing order (the VoiceOver representation walks `slide.shapes`).
        func order() -> [String] { objects.allElementsBoundByIndex.map(\.identifier) }
        let count = objects.count
        let title = slidePoint(app, 0.5, 0.33)
        title.press(forDuration: 1.0)
        let duplicate = app.descendants(matching: .any)["slides.menu.duplicate"].firstMatch
        XCTAssertTrue(duplicate.waitForExistence(timeout: 10), "the object menu")
        XCTAssertTrue(app.descendants(matching: .any)["slides.menu.edittext"].exists, "a placeholder offers Edit Text")
        duplicate.tap()
        XCTAssertTrue(waitFor { objects.count == count + 1 }, "Duplicate added a copy: \(objects.count)")
        let before = order()
        title.press(forDuration: 1.0)
        app.descendants(matching: .any)["slides.menu.arrange"].firstMatch.tap()
        let back = app.descendants(matching: .any)["slides.menu.back"].firstMatch
        XCTAssertTrue(back.waitForExistence(timeout: 5))
        back.tap()
        // Pre-flight D2: the order itself, not just "something ran". The pressed object (the copy, on top) is now first;
        // everything else keeps its order.
        XCTAssertTrue(waitFor { order() != before }, "Send to Back changed the drawing order: \(order())")
        let after = order()
        XCTAssertEqual(Set(after), Set(before))
        XCTAssertNotEqual(after.first, before.first, "the pressed object went to the back")
        XCTAssertEqual(Array(after.dropFirst()), before.filter { $0 != after.first }, "…and nothing else moved")
        title.press(forDuration: 1.0)
        app.descendants(matching: .any)["slides.menu.alttext"].firstMatch.tap()
        XCTAssertTrue(app.buttons["slides.form.cancel"].waitForExistence(timeout: 10), "Alt Text opens its form")
        app.buttons["slides.form.cancel"].tap()
        deleteOpenPresentation(app)
    }

    /// S2 carry (iOS side; ruling 14): ⌘Z typed in the speaker notes is the field's; a touch on the canvas gives the keys
    /// back to the deck.
    @MainActor
    func testATouchOnTheCanvasGivesTheKeysBackFromTheNotes() throws {
        try XCTSkipUnless(isPad, "needs the iPad simulator's hardware keyboard and the ribbon's View tab")
        let app = openNewPresentation()
        XCTAssertTrue(app.otherElements["slides.ribbon"].waitForExistence(timeout: 10))
        let objects = app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH 'slides.canvas.object.'"))
        app.buttons["slides.ribbon.tab.insert"].tap()
        app.buttons["slides.ribbon.textbox"].tap()
        // Counted once the box is in (its Shape tab is open), as testTheSlideShortcutsRunTheirCommands does: a count taken
        // while the title slide is still loading can make a later step look done before it ran.
        XCTAssertTrue(app.buttons["slides.ribbon.tab.shape"].waitForExistence(timeout: 10), "a text box, selected")
        let count = objects.count - 1
        XCTAssertGreaterThan(count, 0, "the title slide's placeholders and the box")
        // A new snapshot shows while the model is still busy (DeckModel.perform lists the projects after publishing it), and
        // a key that lands then is swallowed (SlideKeys.outcome): each ⌘Z below waits for the title row's "Saved".
        let title = app.buttons["slides.editor.title"]
        func idle() { XCTAssertTrue(waitFor { !title.exists || title.label.contains("Saved") }, "idle: \(title.label)") }
        // The launch's first ⌘ chord can be dropped (typeKey): a ⌘D and its ⌘Z on the deck first, so the chords this test
        // checks land. Both are warm-up and may retry: in 2 of 4 launches ⌘D landed and the ⌘Z right after it never reached
        // the app (S3 Task 8 report); a retry is typed only when the effect hasn't shown, and each effect is an exact count.
        idle()
        XCTAssertTrue(typeKey(app, "d", .command, presses: 5) { objects.count == count + 2 }, "⌘D on the deck: \(objects.count)")
        idle()
        XCTAssertTrue(typeKey(app, "z", .command, presses: 5) { objects.count == count + 1 }, "⌘Z on the deck: \(objects.count)")
        app.buttons["slides.ribbon.tab.view"].tap()
        app.buttons["slides.ribbon.notes"].tap()
        let notes = app.descendants(matching: .any)["slides.notes"].firstMatch
        XCTAssertTrue(notes.waitForExistence(timeout: 10))
        notes.tap()
        notes.typeText("Hello")
        app.typeKey("z", modifierFlags: .command)
        XCTAssertFalse(waitFor(3) { objects.count != count + 1 }, "⌘Z in the notes is the field's: \(objects.count)")
        // Empty slide area at the left edge, halfway down: no placeholder there, so the tap selects nothing and opens no editor.
        slidePoint(app, 0.04, 0.5).tap()
        // The tap is the Select tool's own gesture (an engine edit): wait it out too, once it has had a moment to start.
        _ = waitFor(1) { title.exists && !title.label.contains("Saved") }
        idle()
        XCTAssertTrue(typeKey(app, "z", .command) { objects.count == count }, "after a touch on the canvas ⌘Z undoes the deck: \(objects.count)")
        deleteOpenPresentation(app)
    }

    /// Types `key` until `effect` shows, up to `presses` presses. On the iPad simulator XCUITest drops the first ⌘ chord
    /// of a launch one to three times: nothing reaches the app, not even the modifier, while the Slides key host is the
    /// first responder of the key window (S3 Task 6 logs; KaTeX was not the cause). Every later chord landed on its first
    /// press. So a press is typed once by default (no retry), and each test passes `presses: 5` at its first ⌘ chord only
    /// (3 tries failed once in 7 launches). A press whose effect hasn't shown within 5 s changed nothing and is typed
    /// again; one that lands is never repeated.
    @MainActor
    private func typeKey(_ app: XCUIApplication, _ key: String, _ modifiers: XCUIElement.KeyModifierFlags,
                         presses: Int = 1, until effect: () -> Bool) -> Bool {
        for _ in 0..<presses {
            app.typeKey(key, modifierFlags: modifiers)
            if waitFor(5, effect) { return true }
        }
        return false
    }

    private func waitFor(_ timeout: TimeInterval = 10, _ condition: () -> Bool) -> Bool {
        let end = Date().addingTimeInterval(timeout)
        while Date() < end { if condition() { return true }; RunLoop.current.run(until: Date().addingTimeInterval(0.2)) }
        return condition()
    }

    @MainActor private var isPad: Bool { UIDevice.current.userInterfaceIdiom == .pad }

    /// Spec §7 (tablet): Insert › Text Box selects the box and opens Shape; Home › Bold bolds it; undoing the box on
    /// its Shape tab goes Home (Review Focus 1).
    @MainActor
    func testTheRibbonFormatsTextAndFollowsTheSelection() throws {
        try XCTSkipUnless(isPad, "wide windows: run on Senko Slides iPad Tests")
        let app = openNewPresentation()
        XCTAssertTrue(app.otherElements["slides.ribbon"].waitForExistence(timeout: 10))
        app.buttons["slides.ribbon.tab.insert"].tap()
        app.buttons["slides.ribbon.textbox"].tap()
        let shapeTab = app.buttons["slides.ribbon.tab.shape"]
        XCTAssertTrue(shapeTab.waitForExistence(timeout: 10))
        XCTAssertTrue(shapeTab.isSelected, "a new selection opens its context tab")
        app.buttons["slides.ribbon.tab.home"].tap()
        let bold = app.buttons["slides.ribbon.bold"]
        XCTAssertEqual(bold.value as? String, "Off")
        bold.tap()
        XCTAssertTrue(waitFor { (bold.value as? String) == "On" }, "Bold is on")
        app.buttons["slides.editor.undo"].tap()                       // the bold
        XCTAssertTrue(waitFor { (bold.value as? String) == "Off" })
        shapeTab.tap()
        app.buttons["slides.editor.undo"].tap()                       // the box
        XCTAssertTrue(waitFor { !app.buttons["slides.ribbon.tab.shape"].exists }, "the context tab leaves with its selection")
        XCTAssertTrue(app.buttons["slides.ribbon.tab.home"].isSelected, "…and Home is open")
        deleteOpenPresentation(app)
    }

    /// Spec §7: insert a shape from the gallery (tablet: Insert › Shapes popover).
    @MainActor
    func testTheRibbonInsertsAShapeFromTheGallery() throws {
        try XCTSkipUnless(isPad, "wide windows: run on Senko Slides iPad Tests")
        let app = openNewPresentation()
        app.buttons["slides.ribbon.tab.insert"].tap()
        app.buttons["slides.ribbon.shape"].tap()
        let rect = app.buttons["slides.ribbon.shape.rect"]
        XCTAssertTrue(rect.waitForExistence(timeout: 10), "the shapes gallery")
        rect.tap()
        XCTAssertTrue(app.buttons["slides.ribbon.tab.shape"].waitForExistence(timeout: 10), "the new shape is selected")
        deleteOpenPresentation(app)
    }

    /// Spec §7 / Review Focus 3: every tab of the strip is reachable (scrolling it when it doesn't fit) and opens.
    @MainActor
    func testEveryRibbonTabIsReachable() throws {
        try XCTSkipUnless(isPad, "wide windows: run on Senko Slides iPad Tests")
        let app = openNewPresentation()
        let strip = app.descendants(matching: .any)["slides.ribbon.tabs"].firstMatch
        XCTAssertTrue(strip.waitForExistence(timeout: 10))
        for tab in ["home", "insert", "design", "animate", "slideshow", "review", "view"] {
            let button = app.buttons["slides.ribbon.tab.\(tab)"]
            XCTAssertTrue(button.waitForExistence(timeout: 5), tab)
            var swipes = 0
            while !button.isHittable && swipes < 6 { strip.swipeLeft(); swipes += 1 }
            XCTAssertTrue(button.isHittable, "\(tab) reachable")
            button.tap()
            XCTAssertTrue(waitFor { button.isSelected }, "\(tab) opens")
        }
        // Review Focus 3: a new selection's context tab is scrolled into view, with no swipe.
        let insert = app.buttons["slides.ribbon.tab.insert"]
        var swipes = 0
        while !insert.isHittable && swipes < 6 { strip.swipeRight(); swipes += 1 }
        insert.tap()
        app.buttons["slides.ribbon.textbox"].tap()
        let shape = app.buttons["slides.ribbon.tab.shape"]
        XCTAssertTrue(shape.waitForExistence(timeout: 10))
        XCTAssertTrue(waitFor { shape.isHittable && shape.isSelected }, "the Shape tab, selected and in view")
        deleteOpenPresentation(app)
    }

    /// Spec §7 (phone): + › Text Box, then Aa opens on Text; Bold bolds.
    @MainActor
    func testTheAaSheetFormatsText() throws {
        try XCTSkipIf(isPad, "phones: run on Senko Slides Tests")
        let app = openNewPresentation()
        app.buttons["slides.editor.insert"].tap()
        app.buttons["slides.insert.textbox"].tap()
        XCTAssertTrue(waitFor { !app.otherElements["slides.insert"].exists }, "an insert closes the grid")
        app.buttons["slides.editor.format"].tap()
        XCTAssertTrue(app.otherElements["slides.format.sheet"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons["slides.format.tab.text"].isSelected)
        let bold = app.buttons["slides.format.bold"]
        bold.tap()
        XCTAssertTrue(waitFor { (bold.value as? String) == "On" })
        app.buttons["slides.format.close"].tap()
        deleteOpenPresentation(app)
    }

    /// Aa › Text › Edit Text closes Aa and opens the text editor (one sheet at a time from the editor's root).
    @MainActor
    func testEditTextFromTheAaSheetOpensTheEditor() throws {
        try XCTSkipIf(isPad, "phones: run on Senko Slides Tests")
        let app = openNewPresentation()
        app.buttons["slides.editor.insert"].tap()
        app.buttons["slides.insert.textbox"].tap()
        XCTAssertTrue(waitFor { !app.otherElements["slides.insert"].exists })
        app.buttons["slides.editor.format"].tap()
        let sheet = app.otherElements["slides.format.sheet"]
        XCTAssertTrue(sheet.waitForExistence(timeout: 10))
        let edit = app.buttons["slides.format.edittext"]
        var swipes = 0
        while !edit.isHittable && swipes < 6 { sheet.swipeUp(velocity: .slow); swipes += 1 }
        edit.tap()
        XCTAssertTrue(app.descendants(matching: .any)["decks.slide.text"].waitForExistence(timeout: 10), "the text editor")
        XCTAssertFalse(app.otherElements["slides.format.sheet"].exists, "Aa closed first")
        app.buttons["Close"].firstMatch.tap()
        XCTAssertTrue(waitFor { !app.descendants(matching: .any)["decks.slide.text"].exists }, "the editor closed")
        deleteOpenPresentation(app)
    }

    /// Opens the text editor on a new text box (phone: + › Text Box, Aa › Edit Text).
    @MainActor
    private func openTextEditor(_ app: XCUIApplication) -> XCUIElement {
        app.buttons["slides.editor.insert"].tap()
        app.buttons["slides.insert.textbox"].tap()
        XCTAssertTrue(waitFor { !app.otherElements["slides.insert"].exists })
        app.buttons["slides.editor.format"].tap()
        let sheet = app.otherElements["slides.format.sheet"]
        XCTAssertTrue(sheet.waitForExistence(timeout: 10))
        let edit = app.buttons["slides.format.edittext"]
        var swipes = 0
        while !edit.isHittable && swipes < 6 { sheet.swipeUp(velocity: .slow); swipes += 1 }
        edit.tap()
        let text = app.descendants(matching: .any)["decks.slide.text"].firstMatch
        XCTAssertTrue(text.waitForExistence(timeout: 10), "the text editor")
        return text
    }

    /// Spec §4.3: the keyboard bar above the software keyboard formats the selected text; Hide Keyboard hides it.
    @MainActor
    func testTheKeyboardBarFormatsTheSelectedText() throws {
        try XCTSkipIf(isPad, "phones: run on the phone simulator")
        let app = openNewPresentation(["-officeHardwareKeyboard", "NO"])
        let text = openTextEditor(app)
        text.tap()
        let bold = app.buttons["slides.keyboard.bold"]
        XCTAssertTrue(bold.waitForExistence(timeout: 10), "the bar is above the keyboard")
        for id in ["italic", "underline", "strike", "bullets", "numbering", "hide"] {
            XCTAssertTrue(app.buttons["slides.keyboard.\(id)"].exists, "\(id) on the bar")
        }
        text.doubleTap()                                   // selects the word "Text"
        XCTAssertEqual(bold.value as? String, "Off")
        bold.tap()
        XCTAssertTrue(waitFor { (bold.value as? String) == "On" }, "Bold applied to the selection")
        app.buttons["slides.keyboard.hide"].tap()
        XCTAssertTrue(waitFor { app.keyboards.count == 0 }, "Hide Keyboard")
        app.buttons["Close"].firstMatch.tap()
        deleteOpenPresentation(app)
    }

    /// Task 12 fix round 3: the bar sends an explicit `on`, so Underline, Bullets and Numbering turn off from it as well
    /// as on (the engine's plain toggle followed the range's first character).
    @MainActor
    func testTheKeyboardBarTurnsFormatsOff() throws {
        try XCTSkipIf(isPad, "phones: run on the phone simulator")
        let app = openNewPresentation(["-officeHardwareKeyboard", "NO"])
        let text = openTextEditor(app)
        text.tap()
        XCTAssertTrue(app.buttons["slides.keyboard.underline"].waitForExistence(timeout: 10), "the bar is above the keyboard")
        text.doubleTap()                                   // selects the word "Text"
        for id in ["underline", "bullets", "numbering"] {
            let button = app.buttons["slides.keyboard.\(id)"]
            XCTAssertTrue(waitFor { button.isEnabled && (button.value as? String) == "Off" }, "\(id) starts Off: \(String(describing: button.value))")
            button.tap()
            XCTAssertTrue(waitFor { (button.value as? String) == "On" }, "\(id) turned on")
            XCTAssertTrue(waitFor { button.isEnabled }, "\(id) ready again")
            button.tap()
            XCTAssertTrue(waitFor { (button.value as? String) == "Off" }, "\(id) turned off from the bar")
        }
        app.buttons["Close"].firstMatch.tap()
        deleteOpenPresentation(app)
    }

    /// S2 carry (formatSheetUp): a revision's reclaim while Aa is visible leaves it up; an animated swipe-down dismisses
    /// Aa without leaving its flag up, so the text editor (which waits while Aa is up or leaving) opens from the canvas
    /// menu; the next Aa tap opens the sheet, and Edit Text still closes Aa before the editor opens.
    @MainActor
    func testASwipedAwayAaSheetLeavesNothingStuck() throws {
        try XCTSkipIf(isPad, "phones: run on the phone simulator")
        let app = openNewPresentation()
        let objects = app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH 'slides.canvas.object.'"))
        XCTAssertTrue(waitFor(20) { objects.count >= 1 }, "the title slide's placeholders")
        app.buttons["slides.editor.insert"].tap()
        app.buttons["slides.insert.textbox"].tap()
        XCTAssertTrue(waitFor { !app.otherElements["slides.insert"].exists }, "an insert closes the grid")
        let sheet = app.otherElements["slides.format.sheet"]
        app.buttons["slides.editor.format"].tap()
        XCTAssertTrue(sheet.waitForExistence(timeout: 10))
        // A format while Aa is visible (a revision, so a reclaim, so the backstop's check) leaves Aa up.
        let bold = app.buttons["slides.format.bold"]
        bold.tap()
        XCTAssertTrue(waitFor { (bold.value as? String) == "On" }, "Bold applied")
        RunLoop.current.run(until: Date().addingTimeInterval(2))   // longer than the queue's grace
        XCTAssertTrue(sheet.exists, "a reclaim leaves the visible Aa up")
        // An animated swipe down from the sheet's top edge.
        sheet.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.02))
            .press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.99)), withVelocity: .fast, thenHoldForDuration: 0)
        XCTAssertTrue(waitFor { !sheet.exists }, "the swipe dismissed Aa")
        // Nothing stuck: the text editor presents (it waits while Aa is up or leaving).
        slidePoint(app, 0.5, 0.33).press(forDuration: 1.0)
        let editText = app.descendants(matching: .any)["slides.menu.edittext"].firstMatch
        XCTAssertTrue(editText.waitForExistence(timeout: 10), "the object menu")
        editText.tap()
        let editor = app.descendants(matching: .any)["decks.slide.text"].firstMatch
        XCTAssertTrue(editor.waitForExistence(timeout: 10), "the text editor opens after a swiped-away Aa")
        app.buttons["Close"].firstMatch.tap()
        XCTAssertTrue(waitFor { !editor.exists }, "the editor closed")
        // The next Aa tap opens it, and Edit Text still closes Aa before the editor opens.
        app.buttons["slides.editor.format"].tap()
        XCTAssertTrue(sheet.waitForExistence(timeout: 10), "Aa opens again")
        let edit = app.buttons["slides.format.edittext"]
        var swipes = 0
        while !edit.isHittable && swipes < 6 { sheet.swipeUp(velocity: .slow); swipes += 1 }
        edit.tap()
        XCTAssertTrue(editor.waitForExistence(timeout: 10), "Edit Text opens the editor")
        XCTAssertFalse(sheet.exists, "…after Aa closed")
        app.buttons["Close"].firstMatch.tap()
        XCTAssertTrue(waitFor { !editor.exists })
        deleteOpenPresentation(app)
    }

    /// Ruling 13: with a hardware keyboard the bar is not shown (Docs' rule).
    @MainActor
    func testAHardwareKeyboardHidesTheBar() throws {
        try XCTSkipIf(isPad, "phones: run on the phone simulator")
        let app = openNewPresentation(["-officeHardwareKeyboard", "YES"])
        let text = openTextEditor(app)
        text.tap()
        XCTAssertFalse(app.buttons["slides.keyboard.bold"].waitForExistence(timeout: 3), "no bar with a hardware keyboard")
        app.buttons["Close"].firstMatch.tap()
        deleteOpenPresentation(app)
    }

    /// Spec §7 (phone): + › Shapes › Rectangle inserts and selects a shape (Aa then offers Shape).
    @MainActor
    func testTheInsertGridAddsAShape() throws {
        try XCTSkipIf(isPad, "phones: run on Senko Slides Tests")
        let app = openNewPresentation()
        app.buttons["slides.editor.insert"].tap()
        app.buttons["slides.insert.shape"].tap()
        let rect = app.buttons["slides.insert.shape.rect"]
        XCTAssertTrue(rect.waitForExistence(timeout: 10))
        rect.tap()
        XCTAssertTrue(waitFor { !app.otherElements["slides.insert"].exists })
        app.buttons["slides.editor.format"].tap()
        XCTAssertTrue(app.buttons["slides.format.tab.shape"].waitForExistence(timeout: 10))
        app.buttons["slides.format.close"].tap()
        deleteOpenPresentation(app)
    }

    /// Spec §5.1: one floating control replaces the ten chips; Draw ▾ › Pen draws ink; Zoom ▾ zooms and fits.
    @MainActor
    func testTheCanvasToolsReplaceTheChips() throws {
        let app = openNewPresentation()
        XCTAssertTrue(app.buttons["slides.canvas.tool.select"].waitForExistence(timeout: 20))
        for chip in ["Pan", "Shape", "Text", "Multi-select", "Zoom in"] { XCTAssertFalse(app.buttons[chip].exists, "the \(chip) chip is gone") }
        XCTAssertTrue(app.buttons["slides.canvas.tool.select"].isSelected)
        app.buttons["slides.canvas.tool.draw"].tap()
        app.buttons["slides.canvas.tool.draw.pen"].tap()
        XCTAssertTrue(waitFor { app.buttons["slides.canvas.tool.draw"].isSelected })
        let objects = app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH 'slides.canvas.object.'"))
        let count = objects.count
        slidePoint(app, 0.2, 0.85).press(forDuration: 0.05, thenDragTo: slidePoint(app, 0.6, 0.9))
        XCTAssertTrue(waitFor { objects.count == count + 1 }, "Pen drew ink: \(objects.count)")
        app.buttons["slides.canvas.tool.select"].tap()
        XCTAssertTrue(waitFor { app.buttons["slides.canvas.tool.select"].isSelected })
        // Select Multiple: a visible toggle that says On; a plain tap on Select ends it.
        let multiple = app.buttons["slides.canvas.tool.select.multiple"]
        XCTAssertEqual(multiple.value as? String, "Off")
        multiple.tap()
        XCTAssertTrue(waitFor { multiple.isSelected && (multiple.value as? String) == "On" })
        XCTAssertEqual(app.buttons["slides.canvas.tool.select"].value as? String, "On")
        app.buttons["slides.canvas.tool.select"].tap()
        XCTAssertTrue(waitFor { !multiple.isSelected && (multiple.value as? String) == "Off" })
        let zoom = app.buttons["slides.canvas.tool.zoom"]
        zoom.tap()
        app.buttons["slides.canvas.tool.zoom.in"].tap()
        XCTAssertTrue(waitFor { (zoom.value as? String) == "125%" }, "\(String(describing: zoom.value))")
        zoom.tap()
        app.buttons["slides.canvas.tool.zoom.fit"].tap()
        XCTAssertTrue(waitFor { (zoom.value as? String) == "100%" })
        deleteOpenPresentation(app)
    }

    /// S2 carry (drawPreset): Insert's shapes gallery draws the shape picked (phone: + › Shapes › Oval).
    @MainActor
    func testInsertDrawsTheChosenShape() throws {
        try XCTSkipIf(isPad, "the phone's + grid; the iPad's ribbon gallery is testTheRibbonInsertsAShapeFromTheGallery")
        let app = openNewPresentation()
        let objects = app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH 'slides.canvas.object.'"))
        XCTAssertTrue(waitFor { objects.count >= 1 })
        let count = objects.count
        app.buttons["slides.editor.insert"].tap()
        app.buttons["slides.insert.shape"].tap()
        let ellipse = app.buttons["slides.insert.shape.ellipse"]
        XCTAssertTrue(ellipse.waitForExistence(timeout: 10))
        ellipse.tap()
        XCTAssertTrue(waitFor { objects.count == count + 1 }, "the oval was inserted")
        deleteOpenPresentation(app)
    }

    /// One presentation at a time (phone): a form or More Tools asked for from the + grid opens once the grid has gone.
    @MainActor
    func testTheInsertGridHandsFormsAndMoreToolsOn() throws {
        try XCTSkipIf(isPad, "phones: run on Senko Slides Tests")
        let app = openNewPresentation()
        app.buttons["slides.editor.insert"].tap()
        app.buttons["slides.insert.chart"].tap()
        XCTAssertTrue(app.buttons["slides.form.apply"].waitForExistence(timeout: 10), "the chart form, after the grid")
        XCTAssertFalse(app.otherElements["slides.insert"].exists, "the grid closed")
        app.buttons["slides.form.cancel"].tap()
        XCTAssertTrue(waitFor { !app.buttons["slides.form.apply"].exists })
        app.buttons["slides.editor.insert"].tap()
        let more = app.buttons["slides.insert.moretools"]
        XCTAssertTrue(more.waitForExistence(timeout: 10))
        var swipes = 0
        while !more.isHittable && swipes < 4 { app.otherElements["slides.insert"].swipeUp(); swipes += 1 }
        more.tap()
        XCTAssertTrue(app.descendants(matching: .any)["slides.moretools"].waitForExistence(timeout: 10), "More Tools, after the grid")
        app.buttons["slides.moretools.done"].tap()
        deleteOpenPresentation(app)
    }

    /// The phone bars (the editors' shared shell): Done · Undo · Redo · Ask · Share · ⋯ on top, Format · Insert · Design ·
    /// Animate · Play at the bottom, every button on screen and none overlapping.
    @MainActor
    func testThePhoneTopBarFits() throws {
        try XCTSkipIf(isPad, "phones: run on Senko Slides Tests")
        let app = openNewPresentation()
        let ids = ["slides.editor.done", "slides.editor.undo", "slides.editor.redo", "slides.ask", "slides.editor.share",
                   "slides.editor.more", "slides.editor.format", "slides.editor.insert", "slides.tool.design",
                   "slides.tool.animate", "slides.tool.play"]
        let window = app.windows.firstMatch.frame
        var frames: [CGRect] = []
        for id in ids {
            let button = app.buttons[id]
            XCTAssertTrue(button.waitForExistence(timeout: 10), id)
            XCTAssertTrue(button.isHittable, "\(id) hittable")
            XCTAssertTrue(window.contains(button.frame), "\(id) on screen: \(button.frame)")
            frames.append(button.frame)
        }
        for (i, a) in frames.enumerated() { for b in frames[(i + 1)...] { XCTAssertFalse(a.insetBy(dx: 1, dy: 1).intersects(b), "\(a) overlaps \(b)") } }
        XCTAssertFalse(app.buttons["slides.editor.play"].exists, "Play is in the bottom tool bar, not the top bar")
        app.buttons["slides.editor.more"].tap()
        XCTAssertTrue(app.buttons["slides.editor.play"].waitForExistence(timeout: 5), "Play leads ⋯")
        XCTAssertTrue(app.buttons["Play from Start"].exists)
        dismissMenu(app)
        deleteOpenPresentation(app)
    }

    /// Phone landscape at the largest text size (Task 7 review I1): the compact bar holds Done · Undo · Ask · ⋯ (Redo and
    /// Share in ⋯), the bottom tool bar Format, Insert and Play; every button on screen, hittable, the bar's 44 pt wide
    /// (the landscape bar's own height) and none overlapping.
    @MainActor
    func testThePhoneLandscapeTopBarFitsAtLargeText() throws {
        try XCTSkipIf(isPad, "phones: run on Senko Slides Tests")
        let app = openNewPresentation(["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXL"])
        XCUIDevice.shared.orientation = .landscapeLeft
        defer { XCUIDevice.shared.orientation = .portrait }
        let bar = ["slides.editor.undo", "slides.ask", "slides.editor.more"]
        let ids = ["slides.editor.done"] + bar + ["slides.editor.format", "slides.editor.insert", "slides.tool.play"]
        XCTAssertTrue(waitFor { app.buttons["slides.tool.play"].exists && app.windows.firstMatch.frame.width > app.windows.firstMatch.frame.height },
                      "landscape: Play in the bottom tool bar")
        let window = app.windows.firstMatch.frame
        var frames: [CGRect] = []
        for id in ids {
            let button = app.buttons[id]
            XCTAssertTrue(button.waitForExistence(timeout: 10), id)
            XCTAssertTrue(button.isHittable, "\(id) hittable")
            XCTAssertTrue(window.contains(button.frame), "\(id) on screen: \(button.frame)")
            if bar.contains(id) {
                // A compact-height bar (every phone in landscape) is 36 tall and UIKit extends its items' hit areas past
                // it; the width is ours (barIcon), so each control keeps 44 pt across.
                XCTAssertGreaterThanOrEqual(button.frame.width, 44, "\(id) is 44 pt wide: \(button.frame)")
                XCTAssertGreaterThanOrEqual(button.frame.height, 32, "\(id) fills the compact bar's height: \(button.frame)")
            }
            frames.append(button.frame)
        }
        for (i, a) in frames.enumerated() { for b in frames[(i + 1)...] { XCTAssertFalse(a.insetBy(dx: 1, dy: 1).intersects(b), "\(a) overlaps \(b)") } }
        XCUIDevice.shared.orientation = .portrait
        XCTAssertTrue(waitFor { app.buttons["slides.editor.more"].isHittable })
        deleteOpenPresentation(app)
    }

    /// Phone landscape (≥ 700 wide, not wide): Aa is the 320 side panel beside the canvas, not a sheet; back in
    /// portrait the panel leaves and Format stays open as the sheet (Review Focus 2).
    @MainActor
    func testPhoneLandscapeShowsAaAsTheSidePanel() throws {
        try XCTSkipIf(isPad, "phones: run on Senko Slides Tests")
        let app = openNewPresentation()
        XCUIDevice.shared.orientation = .landscapeLeft
        defer { XCUIDevice.shared.orientation = .portrait }
        let format = app.buttons["slides.editor.format"]
        XCTAssertTrue(waitFor { format.isHittable }, "Aa in the landscape bar")
        format.tap()
        let panel = app.otherElements["slides.format.panel"]
        XCTAssertTrue(panel.waitForExistence(timeout: 10), "the side panel")
        // 320 wide, plus the trailing safe area its background runs under in landscape.
        XCTAssertGreaterThanOrEqual(panel.frame.width, 319)
        XCTAssertLessThan(panel.frame.width, 420, "\(panel.frame)")
        XCTAssertFalse(app.otherElements["slides.format.sheet"].exists, "no sheet beside the panel")
        let canvas = app.descendants(matching: .any)["slides.canvas"].firstMatch
        XCTAssertTrue(canvas.isHittable, "the canvas stays")
        XCTAssertGreaterThanOrEqual(panel.frame.minX, canvas.frame.maxX - 1, "the panel sits beside the canvas")
        XCUIDevice.shared.orientation = .portrait
        XCTAssertTrue(app.otherElements["slides.format.sheet"].waitForExistence(timeout: 10), "Format stays open, as the sheet")
        XCTAssertFalse(app.otherElements["slides.format.panel"].exists)
        app.buttons["slides.format.close"].tap()
        deleteOpenPresentation(app)
    }

    /// Spec §6: the ribbon and the Aa sheet are usable at the largest text size.
    @MainActor
    func testLargeTextKeepsTheRibbonAndSheetUsable() throws {
        let app = openNewPresentation(["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXL"])
        if isPad {
            XCTAssertTrue(app.otherElements["slides.ribbon"].waitForExistence(timeout: 10))
            for id in ["slides.ribbon.font", "slides.ribbon.size", "slides.ribbon.bold", "slides.ribbon.more"] {
                XCTAssertTrue(app.descendants(matching: .any)[id].firstMatch.isHittable, "\(id) at AX XL")
            }
            app.buttons["slides.ribbon.more"].tap()
            XCTAssertTrue(app.descendants(matching: .any)["slides.ribbon.more.menu"].waitForExistence(timeout: 5))
            XCTAssertTrue(app.buttons["slides.ribbon.moretools"].isHittable, "More Tools ends More")
            dismissMenu(app)
        } else {
            // The bar keeps what fits at this size; Share moves into ⋯ rather than being dropped.
            for id in ["slides.editor.done", "slides.editor.undo", "slides.editor.insert", "slides.editor.format", "slides.ask", "slides.editor.more"] {
                XCTAssertTrue(app.buttons[id].isHittable, "\(id) in the bar at AX XL")
            }
            app.buttons["slides.editor.more"].tap()
            XCTAssertTrue(app.buttons["slides.editor.share"].waitForExistence(timeout: 5), "Share in ⋯ at AX XL")
            dismissMenu(app)
            app.buttons["slides.editor.insert"].tap()
            app.buttons["slides.insert.textbox"].tap()
            XCTAssertTrue(waitFor { !app.otherElements["slides.insert"].exists })
            app.buttons["slides.editor.format"].tap()
            let sheet = app.otherElements["slides.format.sheet"]
            XCTAssertTrue(sheet.waitForExistence(timeout: 10))
            XCTAssertTrue(app.buttons["slides.format.close"].isHittable)
            for id in ["slides.format.font", "slides.format.bold", "slides.format.color", "slides.format.alignleft", "slides.format.moretools"] {
                let control = app.descendants(matching: .any)[id].firstMatch
                // Scroll down to it, and back up if a long swipe went past it.
                var swipes = 0
                while !control.isHittable && swipes < 8 { sheet.swipeUp(velocity: .slow); swipes += 1 }
                swipes = 0
                while !control.isHittable && swipes < 8 { sheet.swipeDown(velocity: .slow); swipes += 1 }
                XCTAssertTrue(control.isHittable, "\(id) reachable at AX XL")
            }
            app.buttons["slides.format.close"].tap()
            XCTAssertTrue(waitFor { !sheet.exists })
        }
        // The canvas control stays usable at the largest text size (spec §6), beside or above the slide, never over it.
        let zoomTool = app.buttons["slides.canvas.tool.zoom"]
        XCTAssertTrue(zoomTool.waitForExistence(timeout: 10) && zoomTool.isHittable, "the canvas control at the largest text size")
        XCTAssertGreaterThanOrEqual(zoomTool.frame.height, 44)
        let tools = app.descendants(matching: .any)["slides.canvas.tools"].firstMatch
        let slide = app.descendants(matching: .any)["slides.canvas.slide"].firstMatch
        XCTAssertTrue(app.windows.firstMatch.frame.contains(tools.frame), "the control fits on screen: \(tools.frame)")
        if slide.exists { XCTAssertFalse(tools.frame.insetBy(dx: 1, dy: 1).intersects(slide.frame), "\(tools.frame) covers the slide \(slide.frame)") }
        deleteOpenPresentation(app)
    }

    /// Final review I1: a phone (no ribbon) reaches the Review tools from ⋯; each opens the review sheet.
    @MainActor
    func testAPhoneReachesTheReviewToolsFromMore() throws {
        try XCTSkipIf(isPad, "phones: run on Senko Slides Phone S2")
        let app = openNewPresentation()
        XCTAssertFalse(app.otherElements["slides.ribbon"].exists, "a phone: no ribbon")
        for id in ["showcomments", "spelling", "accessibility"] {
            app.buttons["slides.editor.more"].tap()
            let item = app.buttons["slides.editor." + id]
            XCTAssertTrue(item.waitForExistence(timeout: 5), "\(id) in ⋯")
            // The menu is long: scroll it to the item if it is below the fold.
            var swipes = 0
            while !item.isHittable && swipes < 4 { app.collectionViews.firstMatch.swipeUp(); swipes += 1 }
            item.tap()
            XCTAssertTrue(app.descendants(matching: .any)["slides.review"].waitForExistence(timeout: 10), "\(id) opens the review sheet")
            app.buttons["slides.review.done"].tap()
            XCTAssertTrue(waitFor { !app.descendants(matching: .any)["slides.review"].exists }, "the review sheet closed")
        }
        deleteOpenPresentation(app)
    }

    /// Final review I3: a tool in the ribbon's More popover hands off only once More has closed, so the sheet it asks
    /// for opens (AX XL text puts More Tools into More on the iPad).
    @MainActor
    func testMoreToolsFromTheRibbonsMoreOpens() throws {
        try XCTSkipUnless(isPad, "wide windows: run on Senko Slides iPad S2")
        let app = openNewPresentation(["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXL"])
        XCTAssertTrue(app.otherElements["slides.ribbon"].waitForExistence(timeout: 10))
        app.buttons["slides.ribbon.more"].tap()
        XCTAssertTrue(app.descendants(matching: .any)["slides.ribbon.more.menu"].waitForExistence(timeout: 5))
        let moreTools = app.buttons["slides.ribbon.moretools"]
        XCTAssertTrue(moreTools.isHittable, "More Tools is in More")
        moreTools.tap()
        XCTAssertTrue(app.descendants(matching: .any)["slides.moretools"].waitForExistence(timeout: 10), "More Tools opened")
        XCTAssertFalse(app.descendants(matching: .any)["slides.ribbon.more.menu"].exists, "More closed first")
        app.buttons["slides.moretools.done"].tap()
        XCTAssertTrue(waitFor { !app.descendants(matching: .any)["slides.moretools"].exists })
        deleteOpenPresentation(app)
    }

    /// Spec §4.4: ⋯ › More Tools… lists the catalog; a command with fields opens its Office-styled form.
    @MainActor
    func testMoreToolsOpensATypedForm() throws {
        let app = openNewPresentation()
        app.buttons["slides.editor.more"].tap()
        app.buttons["slides.editor.moretools"].tap()
        XCTAssertTrue(app.descendants(matching: .any)["slides.moretools"].waitForExistence(timeout: 10))
        let search = app.textFields["slides.moretools.search"]
        search.tap()
        search.typeText("Slide Size")
        let row = app.buttons.matching(NSPredicate(format: "label == 'Slide Size'")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        row.tap()
        XCTAssertTrue(app.buttons["slides.form.apply"].waitForExistence(timeout: 10), "the typed form")
        app.buttons["slides.form.cancel"].tap()
        app.buttons["slides.moretools.done"].tap()
        deleteOpenPresentation(app)
    }

    // MARK: Ask Senko (spec 2026-10-15 §4, §7)

    @MainActor
    private func askPrompt(_ app: XCUIApplication) -> XCUIElement { app.descendants(matching: .any)["slides.ask.field"].firstMatch }

    @MainActor
    private func ask(_ app: XCUIApplication, _ id: String) -> XCUIElement { app.descendants(matching: .any)[id].firstMatch }

    /// Done back to Documents. Each launch has its own Documents test folder, so the deck needs no delete (⋯ › Delete
    /// isn't reachable on the Duo simulator: testDeletingFromTheMenuReturnsToDocuments fails there too).
    @MainActor
    private func closeAskTest(_ app: XCUIApplication) {
        let done = app.buttons["slides.editor.done"]
        XCTAssertTrue(done.waitForExistence(timeout: 5))
        done.tap()
        XCTAssertTrue(app.descendants(matching: .any).matching(identifier: "office.kind").firstMatch.waitForExistence(timeout: 20))
    }

    /// The top bar's Senko mark opens the chat panel at half, without a chip. A scripted message adds a box to the canvas
    /// and says so; the panel collapses while Senko edits; its Undo takes the message back. Closed and reopened, the
    /// panel shows the earlier messages (phase 3 Task 3).
    @MainActor
    func testAskSenkoFromTheTopBarEditsAndUndoes() throws {
        let app = openNewPresentation(["-slidesAskFake", "YES"])
        let objects = app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH 'slides.canvas.object.'"))
        XCTAssertTrue(waitFor(20) { objects.count >= 1 })
        let before = objects.count
        app.buttons["slides.ask"].tap()
        XCTAssertTrue(ask(app, "slides.ask.panel").waitForExistence(timeout: 10))
        let grabber = ask(app, "slides.ask.grabber")
        if !isPad {
            XCTAssertTrue(grabber.waitForExistence(timeout: 5))
            XCTAssertEqual(grabber.value as? String, "Half height", "the panel opens at half")
        }
        XCTAssertFalse(ask(app, "slides.ask.chip").exists, "the top bar opens the panel empty")
        XCTAssertTrue(ask(app, "slides.ask.context").label.contains("Slide 1 of 1"), ask(app, "slides.ask.context").label)
        let field = askPrompt(app)
        XCTAssertTrue(field.waitForExistence(timeout: 10))
        field.tap()
        field.typeText("Add a box that says Senko")
        app.buttons["slides.ask.send"].tap()
        if !isPad {
            XCTAssertTrue(waitFor(15) { grabber.value as? String == "Collapsed" }, "the panel collapses while Senko edits")
        }
        XCTAssertTrue(app.buttons["slides.editor.done"].isEnabled, "Done stays usable while Ask runs (ruling 4)")
        XCTAssertTrue(waitFor(20) { objects.count == before + 1 }, "the box is on the canvas")
        XCTAssertTrue(waitFor(20) { !ask(app, "slides.ask.stop").exists }, "the message ends")
        // Task 6: the keyboard and the collapsed sheet together cover the slide, so Senko's edit puts the keyboard away
        // too (a follow-up being typed keeps it: EditorChatEditKeyboard).
        XCTAssertTrue(waitFor(5) { !app.keyboards.firstMatch.exists }, "Senko's edit puts the keyboard away so the edit shows (empty draft; Task 6)")
        if !isPad, grabber.value as? String == "Collapsed" { ask(app, "slides.ask.expand").tap() }
        let undo = ask(app, "slides.ask.undo")
        XCTAssertTrue(undo.waitForExistence(timeout: 10), "Updated by Senko, with Undo")
        XCTAssertTrue(ask(app, "slides.ask.updated").exists)
        XCTAssertTrue(transcriptText(app, containing: "that says Senko").waitForExistence(timeout: 10), "Senko says what it did")
        undo.tap()
        XCTAssertTrue(waitFor { objects.count == before }, "Undo took the message back")
        XCTAssertTrue(waitFor { !ask(app, "slides.ask.undo").exists }, "Undo is spent")
        ask(app, "slides.ask.minimize").tap()
        XCTAssertTrue(waitFor { !ask(app, "slides.ask.panel").exists }, "✕ closes the panel")
        app.buttons["slides.ask"].tap()
        XCTAssertTrue(ask(app, "slides.ask.panel").waitForExistence(timeout: 10))
        XCTAssertTrue(transcriptText(app, containing: "Add a box that says Senko").waitForExistence(timeout: 10),
                      "reopened, the panel shows the earlier messages")
        ask(app, "slides.ask.minimize").tap()
        XCTAssertTrue(waitFor { !ask(app, "slides.ask.panel").exists })
        closeAskTest(app)
    }

    /// Final review I4 (the old card's settings link, plan ruling 12): with no model set up, a send offers "Open AI
    /// Settings" (icon and label, 44 pt) at the top of the panel's conversation; it closes the editor first (every change
    /// saved), then Settings › Providers opens. Android twin: SlidesAskFlowTest.withNoModelThePanelOffersAISettings.
    @MainActor
    func testWithNoModelThePanelOffersAISettings() throws {
        let app = openNewPresentation(["-slidesAskFake", "NOMODEL"])
        app.buttons["slides.ask"].tap()
        XCTAssertTrue(ask(app, "slides.ask.panel").waitForExistence(timeout: 10))
        let field = askPrompt(app)
        XCTAssertTrue(field.waitForExistence(timeout: 10))
        field.tap()
        field.typeText("Add a box")
        app.buttons["slides.ask.send"].tap()
        let settings = app.buttons["slides.ask.settings"]
        XCTAssertTrue(settings.waitForExistence(timeout: 15), "no model: the panel offers AI settings")
        XCTAssertEqual(settings.label, "Open AI Settings")
        XCTAssertGreaterThanOrEqual(settings.frame.height, 44 - 0.5)
        let transcript = ask(app, "slides.ask.transcript")
        XCTAssertLessThanOrEqual(settings.frame.maxY, transcript.frame.minY + 1, "at the top of the conversation")
        settings.tap()
        XCTAssertTrue(waitFor(20) { !app.buttons["slides.editor.done"].exists }, "the editor closes first")
        XCTAssertFalse(ask(app, "slides.ask.panel").exists)
    }

    /// Text on screen containing `text` (the panel's transcript draws the chat's own message cells).
    @MainActor
    private func transcriptText(_ app: XCUIApplication, containing text: String) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@ OR value CONTAINS %@", text, text)).firstMatch
    }

    /// S4 #16 fix round 1 M2: on a phone the panel opens over the strip, which keeps its room, and the canvas is back to
    /// its frame once the panel closes.
    /// Android twin: SlidesAskFlowTest.thePhoneSlideKeepsItsFrameWhenTheCardOpensAndCloses.
    @MainActor
    func testThePhoneCanvasKeepsItsFrameWhenAskOpens() throws {
        try XCTSkipIf(isPad, "the phone's sheet")
        let app = openNewPresentation(["-slidesAskFake", "YES"])
        let canvas = app.descendants(matching: .any)["slides.canvas"].firstMatch
        XCTAssertTrue(canvas.waitForExistence(timeout: 20))
        RunLoop.current.run(until: Date().addingTimeInterval(1))
        let before = canvas.frame
        let strip = app.descendants(matching: .any)["slides.rail"].firstMatch
        XCTAssertTrue(strip.waitForExistence(timeout: 5))
        XCTAssertEqual(strip.frame.minY, before.maxY, accuracy: 1, "the strip sits right under the canvas")
        app.buttons["slides.ask"].tap()
        XCTAssertTrue(ask(app, "slides.ask.panel").waitForExistence(timeout: 10))
        RunLoop.current.run(until: Date().addingTimeInterval(1))
        XCTAssertFalse(app.buttons["slides.rail.slide.1"].exists, "the hidden strip is out of reach (VoiceOver, Full Keyboard Access)")
        XCTAssertEqual(canvas.frame, before, "the panel opens over the strip; the canvas stays")
        ask(app, "slides.ask.minimize").tap()
        XCTAssertTrue(waitFor { !ask(app, "slides.ask.panel").exists })
        RunLoop.current.run(until: Date().addingTimeInterval(1))
        XCTAssertEqual(canvas.frame, before, "and stays when it closes")
        XCTAssertTrue(app.buttons["slides.rail.slide.1"].waitForExistence(timeout: 5), "the strip is back")
        closeAskTest(app)
    }

    /// The Home ribbon's Ask Senko opens the panel as a column beside the canvas (iPad), and the editor makes room.
    @MainActor
    func testAskSenkoFromTheRibbonOpensBesideTheCanvas() throws {
        try XCTSkipIf(!isPad, "the ribbon: run on the iPad")
        let app = openNewPresentation(["-slidesAskFake", "YES"])
        let pill = ask(app, "slides.ribbon.asksenko")
        XCTAssertTrue(pill.waitForExistence(timeout: 10), "Ask Senko on Home")
        XCTAssertTrue(pill.isHittable)
        pill.tap()
        let panel = ask(app, "slides.ask.panel")
        XCTAssertTrue(panel.waitForExistence(timeout: 10))
        XCTAssertFalse(ask(app, "slides.ask.chip").exists, "the ribbon opens the panel empty")
        XCTAssertFalse(ask(app, "slides.ask.grabber").exists, "a side column, not the sheet")
        let canvas = ask(app, "slides.canvas")
        XCTAssertGreaterThanOrEqual(panel.frame.minX, canvas.frame.maxX - 1, "beside the canvas: \(panel.frame) \(canvas.frame)")
        ask(app, "slides.ask.minimize").tap()
        closeAskTest(app)
    }

    /// The canvas menu's Ask Senko opens the panel with the pressed object on its chip, which can be removed.
    @MainActor
    func testAskSenkoFromTheCanvasMenuShowsTheChip() throws {
        let app = openNewPresentation(["-slidesAskFake", "YES"])
        let objects = app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH 'slides.canvas.object.'"))
        XCTAssertTrue(waitFor(20) { objects.count >= 1 })
        slidePoint(app, 0.5, 0.33).press(forDuration: 1.0)
        let item = ask(app, "slides.menu.asksenko")
        XCTAssertTrue(item.waitForExistence(timeout: 10), "Ask Senko ends the object menu")
        item.tap()
        let chip = ask(app, "slides.ask.chip")
        XCTAssertTrue(chip.waitForExistence(timeout: 10), "the selection's chip")
        let words = chip.staticTexts.firstMatch.label
        XCTAssertTrue(words.contains("Slide 1"), words)
        ask(app, "slides.ask.chip.remove").tap()
        XCTAssertTrue(waitFor { !ask(app, "slides.ask.chip").exists }, "the chip can be removed")
        ask(app, "slides.ask.minimize").tap()
        closeAskTest(app)
    }

    /// Spec §7: the panel is usable at the largest text size, Undo included.
    @MainActor
    func testAskSenkoAtTheLargestTextSize() throws {
        let app = openNewPresentation(["-slidesAskFake", "YES", "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXL"])
        let open = isPad ? ask(app, "slides.ribbon.asksenko") : app.buttons["slides.ask"]
        XCTAssertTrue(open.waitForExistence(timeout: 10))
        XCTAssertTrue(open.isHittable, "Ask Senko at AX XL")
        open.tap()
        let field = askPrompt(app)
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.tap()
        field.typeText("Add Senko")
        sendAtLargeText(app, field)
        expandAfterTheEdit(app)
        let undo = ask(app, "slides.ask.undo")
        XCTAssertTrue(undo.waitForExistence(timeout: 20))
        XCTAssertTrue(undo.isHittable, "Undo reachable at AX XL")
        XCTAssertTrue(ask(app, "slides.ask.minimize").isHittable)
        ask(app, "slides.ask.minimize").tap()
        closeAskTest(app)
    }

    /// Send at an accessibility text size: with the keyboard up the panel's header gives its room to the composer
    /// (EditorChatShortRoom), so the field and Send stay above the keyboard.
    @MainActor
    private func sendAtLargeText(_ app: XCUIApplication, _ field: XCUIElement) {
        XCTAssertTrue(field.isHittable, "the composer above the keyboard")
        let send = app.buttons["slides.ask.send"]
        XCTAssertTrue(send.isHittable, "Send above the keyboard")
        send.tap()
    }

    /// The sheet collapses while Senko edits: once the message has ended, back to half so Updated and Undo show.
    @MainActor
    private func expandAfterTheEdit(_ app: XCUIApplication) {
        XCTAssertTrue(waitFor(30) { ask(app, "slides.ask.updated").exists || (ask(app, "slides.ask.expand").exists
                                                                              && !ask(app, "slides.ask.stop").exists
                                                                              && ask(app, "slides.ask.grabber").value as? String == "Collapsed") })
        if !ask(app, "slides.ask.undo").exists, ask(app, "slides.ask.expand").exists { ask(app, "slides.ask.expand").tap() }
    }

    /// Ask Senko's screenshots (Ask plan Task 13): skipped unless TEST_RUNNER_SENKO_SHOT_DIR is set. Files are
    /// `ask-ios-<device>-<orient>-<theme>-<surface>.png`: the canvas menu (phone), the empty card, Senko at work, the answer.
    @MainActor
    func testAskSenkoScreenshotTour() throws {
        let folder = try tourFolder()
        let (app, s1Stem) = tourLaunch(["-slidesAskFake", "PICTURE_SLOW"])
        let stem = s1Stem.replacingOccurrences(of: "s1-ios", with: "ask-ios")
        XCTAssertTrue(app.buttons["home.office"].waitForExistence(timeout: 30))
        app.buttons["home.office"].tap()
        app.descendants(matching: .any).matching(identifier: "office.kind").firstMatch.buttons["Slides"].tap()
        XCTAssertTrue(app.buttons["office.add"].waitForExistence(timeout: 10))
        app.buttons["office.add"].tap()
        app.buttons["office.add.newPresentation"].tap()
        XCTAssertTrue(app.buttons["slides.editor.done"].waitForExistence(timeout: 20))
        if isPad {
            ask(app, "slides.ribbon.asksenko").tap()
        } else {
            slidePoint(app, 0.5, 0.33).press(forDuration: 1.0)
            XCTAssertTrue(ask(app, "slides.menu.asksenko").waitForExistence(timeout: 10))
            settleShot(folder, "\(stem)-canvas-menu")
            ask(app, "slides.menu.asksenko").tap()
        }
        let field = askPrompt(app)
        XCTAssertTrue(field.waitForExistence(timeout: 10))
        settleShot(folder, "\(stem)-panel-empty")
        field.tap()
        field.typeText("Put a picture of a mountain behind the title")
        app.buttons["slides.ask.send"].tap()
        // PICTURE_SLOW holds the picture 75 s: past XCTest's 60 s idle wait after the tap, Senko is still at work.
        XCTAssertTrue(ask(app, "slides.ask.stop").waitForExistence(timeout: 10))
        shot(folder, "\(stem)-panel-working")
        expandAfterTheEdit(app)
        XCTAssertTrue(ask(app, "slides.ask.updated").waitForExistence(timeout: 120))
        settleShot(folder, "\(stem)-panel-done")
        ask(app, "slides.ask.minimize").tap()
        closeAskTest(app)
    }

    /// Review carry (Ask plan Task 13): the phone in landscape at the largest accessibility text, keyboard up, card open.
    /// The top bar's controls stay apart and hittable; the composer, Send and (after the answer) Undo stay reachable.
    @MainActor
    func testAskSenkoLargestTextLandscapeShot() throws {
        let folder = try tourFolder()
        try XCTSkipIf(isPad, "the phone's landscape bar")
        let (app, _) = tourLaunch(["-slidesAskFake", "YES", "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"])
        XCTAssertTrue(app.buttons["home.office"].waitForExistence(timeout: 30))
        app.buttons["home.office"].tap()
        app.descendants(matching: .any).matching(identifier: "office.kind").firstMatch.buttons["Slides"].tap()
        XCTAssertTrue(app.buttons["office.add"].waitForExistence(timeout: 10))
        app.buttons["office.add"].tap()
        app.buttons["office.add.newPresentation"].tap()
        XCTAssertTrue(app.buttons["slides.editor.done"].waitForExistence(timeout: 20))
        XCUIDevice.shared.orientation = .landscapeLeft
        RunLoop.current.run(until: Date().addingTimeInterval(1.5))
        let bar = ["slides.editor.done", "slides.editor.undo", "slides.ask", "slides.editor.more"].map { app.buttons[$0] }
        for button in bar { XCTAssertTrue(button.waitForExistence(timeout: 5) && button.isHittable, "\(button) hittable at AX XXXL landscape") }
        for (index, first) in bar.enumerated() {
            for second in bar.dropFirst(index + 1) {
                XCTAssertFalse(first.frame.intersects(second.frame), "bar overlap: \(first.frame) \(second.frame)")
            }
        }
        // Measured before the panel opens: with the keyboard up the bar folds its items away.
        let barBottom = bar.map(\.frame.maxY).max() ?? 0
        app.buttons["slides.ask"].tap()
        let field = askPrompt(app)
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.tap()
        field.typeText("Add Senko")
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5), "the keyboard is up")
        XCTAssertTrue(field.isHittable, "the composer above the keyboard")
        XCTAssertTrue(app.buttons["slides.ask.send"].isHittable, "Send above the keyboard")
        // Fix round 1: the panel stays under the top bar, its Close on screen and hittable.
        let close = ask(app, "slides.ask.minimize")
        XCTAssertTrue(close.isHittable, "Close hittable at AX XXXL landscape with the keyboard up")
        XCTAssertGreaterThanOrEqual(close.frame.minY, barBottom - 1, "Close below the top bar: \(close.frame) bar \(barBottom)")
        settleShot(folder, "ask-ios-phone-landscape-axxxl-keyboard-panel")
        sendAtLargeText(app, field)
        expandAfterTheEdit(app)
        let undo = ask(app, "slides.ask.undo")
        XCTAssertTrue(undo.waitForExistence(timeout: 20))
        XCTAssertTrue(undo.isHittable, "Undo reachable at AX XXXL landscape")
        ask(app, "slides.ask.minimize").tap()
        XCUIDevice.shared.orientation = .portrait
        // At AX XXXL ⋯'s Delete is out of reach; the launch's test folder is its own, so Done is enough.
        app.buttons["slides.editor.done"].tap()
    }
    // MARK: S1 screenshot tours (skipped unless SENKO_SHOT_DIR is set)

    private func tourFolder() throws -> String {
        let folder = ProcessInfo.processInfo.environment["SENKO_SHOT_DIR"]
        try XCTSkipIf(folder == nil, "set TEST_RUNNER_SENKO_SHOT_DIR to take the S1 tour")
        return folder ?? ""
    }

    /// File-name stem `s1-ios-<phone|ipad>-<portrait|landscape>-<light|dark|large>`, from
    /// TEST_RUNNER_SENKO_SHOT_DEVICE / _ORIENT / _THEME. THEME `large` is light at Accessibility L text.
    private func tourLaunch(_ extra: [String] = []) -> (app: XCUIApplication, stem: String) {
        let env = ProcessInfo.processInfo.environment
        let device = env["SENKO_SHOT_DEVICE"] ?? "phone"
        let orient = env["SENKO_SHOT_ORIENT"] ?? "portrait"
        let theme = env["SENKO_SHOT_THEME"] ?? "light"
        var args = ["-appearanceMode", theme == "dark" ? "2" : "1"]
        if theme == "large" { args += ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityL"] }
        XCUIDevice.shared.orientation = orient == "landscape" ? .landscapeLeft : .portrait
        let app = XCUIApplication()
        app.launchArguments += ["-AppleLanguages", "(en)", "-AppleLocale", "en_US", "-launchScreen", "3",
                                "-permissionWelcomeCompletedV2", "YES",
                                "-officeDocumentsTestFolder", "office-uitest-\(UUID().uuidString)"] + args + extra
        app.launch()
        return (app, "s1-ios-\(device)-\(orient)-\(theme)")
    }

    private func dismissMenu(_ app: XCUIApplication) {
        let region = app.buttons["PopoverDismissRegion"]
        if region.exists { region.tap() } else { app.coordinate(withNormalizedOffset: CGVector(dx: 0.01, dy: 0.5)).tap() }
        RunLoop.current.run(until: Date().addingTimeInterval(0.6))
    }

    private func settleShot(_ folder: String, _ name: String) {
        RunLoop.current.run(until: Date().addingTimeInterval(1))
        shot(folder, name)
    }

    @MainActor
    func testS1ScreenshotTour() throws {
        let folder = try tourFolder()
        let (app, stem) = tourLaunch()
        XCTAssertTrue(app.buttons["home.office"].waitForExistence(timeout: 30))
        app.buttons["home.office"].tap()
        app.descendants(matching: .any).matching(identifier: "office.kind").firstMatch.buttons["Slides"].tap()
        XCTAssertTrue(app.buttons["office.add"].waitForExistence(timeout: 10))
        settleShot(folder, "\(stem)-slides-list-empty")
        app.buttons["office.add"].tap()
        app.buttons["office.add.newPresentation"].tap()
        XCTAssertTrue(app.buttons["slides.editor.done"].waitForExistence(timeout: 20))
        XCTAssertTrue(app.buttons["slides.rail.slide.1"].waitForExistence(timeout: 20))
        settleShot(folder, "\(stem)-editor")

        // Menus that don't change the deck first.
        // A long press at the button's centre opens the menu; a tap would present (and at large text the press must still land on it).
        let play = app.buttons["slides.editor.play"]
        for _ in 0..<3 where play.exists && !app.buttons["Play from Start"].exists {
            play.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).press(forDuration: 1.2)
            _ = app.buttons["Play from Start"].waitForExistence(timeout: 2)
        }
        settleShot(folder, "\(stem)-play-menu")
        dismissMenu(app)
        if !app.buttons["slides.editor.share"].exists { app.buttons["slides.editor.more"].tap() }
        app.buttons["slides.editor.share"].tap()
        _ = app.buttons["PDF"].waitForExistence(timeout: 3)
        settleShot(folder, "\(stem)-share-menu")
        dismissMenu(app)
        if !app.buttons["slides.editor.more"].waitForExistence(timeout: 5) { settleShot(folder, "\(stem)-DEBUG-more") }
        app.buttons["slides.editor.more"].tap()
        settleShot(folder, "\(stem)-more-menu")
        let view = app.buttons["View"].firstMatch
        if view.waitForExistence(timeout: 3) {
            view.tap()
            settleShot(folder, "\(stem)-more-view-menu")
            // The next steps' shots must not carry a toggle the menu dismissal could have hit.
            let gridlines = app.switches["Gridlines"].firstMatch
            if gridlines.exists, (gridlines.value as? String) == "1" { gridlines.tap() }
        }
        dismissMenu(app)
        if !app.buttons["slides.editor.more"].isHittable { dismissMenu(app) }
        app.buttons["slides.editor.more"].tap()
        if app.buttons["slides.editor.info"].waitForExistence(timeout: 3) {
            app.buttons["slides.editor.info"].tap()
            // The editor's own Done stays in the tree behind the sheet; take the sheet's.
            let sheetDone = app.buttons.matching(NSPredicate(format: "label == 'Done' AND identifier != 'slides.editor.done'")).firstMatch
            _ = sheetDone.waitForExistence(timeout: 5)
            settleShot(folder, "\(stem)-info")
            sheetDone.tap()
        }
        let title = app.buttons["slides.editor.title"]
        if title.waitForExistence(timeout: 3) {
            title.tap()
        } else {
            // Short windows hide the title row: Rename lives in ⋯.
            RunLoop.current.run(until: Date().addingTimeInterval(1))
            var rename = app.buttons["slides.editor.rename"]
            for _ in 0..<3 where !rename.exists {
                app.buttons["slides.editor.more"].tap()
                if !rename.waitForExistence(timeout: 2) {
                    let byLabel = app.buttons["Rename"].firstMatch
                    if byLabel.exists { rename = byLabel }
                }
            }
            if !rename.exists { settleShot(folder, "\(stem)-DEBUG-rename-missing") }
            rename.tap()
        }
        settleShot(folder, "\(stem)-rename")
        app.buttons["Cancel"].firstMatch.tap()

        // Rail menu, then a second slide that is hidden.
        let first = app.buttons["slides.rail.slide.1"]
        XCTAssertTrue(first.waitForExistence(timeout: 10))
        first.press(forDuration: 1)
        settleShot(folder, "\(stem)-rail-menu")
        app.buttons["New Slide"].tap()
        XCTAssertTrue(app.buttons["slides.rail.slide.2"].waitForExistence(timeout: 10))
        app.buttons["slides.rail.slide.2"].press(forDuration: 1)
        app.buttons["Hide Slide"].tap()
        RunLoop.current.run(until: Date().addingTimeInterval(1.5))
        settleShot(folder, "\(stem)-hidden-slide")
        deleteOpenPresentation(app)
    }

    /// The Docs and Sheets editors as they open, for the side-by-side (the per-run test folder is abandoned afterwards).
    @MainActor
    func testS1ReferenceShots() throws {
        let folder = try tourFolder()
        let (app, stem) = tourLaunch()
        XCTAssertTrue(app.buttons["home.office"].waitForExistence(timeout: 30))
        app.buttons["home.office"].tap()
        XCTAssertTrue(app.buttons["office.add"].waitForExistence(timeout: 10))
        app.buttons["office.add"].tap()
        app.buttons["office.add.newDocument"].tap()
        let template = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'office.template.'")).firstMatch
        XCTAssertTrue(template.waitForExistence(timeout: 10))
        template.tap()
        XCTAssertTrue(app.buttons["office.editor.done"].waitForExistence(timeout: 20))
        settleShot(folder, "\(stem)-docs-editor")
        app.buttons["office.editor.done"].tap()

        app.descendants(matching: .any).matching(identifier: "office.kind").firstMatch.buttons["Sheets"].tap()
        XCTAssertTrue(app.buttons["office.add"].waitForExistence(timeout: 10))
        app.buttons["office.add"].tap()
        app.buttons["office.add.newSpreadsheet"].tap()
        XCTAssertTrue(app.descendants(matching: .any)["sheets.nameBox"].waitForExistence(timeout: 20))
        settleShot(folder, "\(stem)-sheets-editor")
        app.buttons["sheets.back"].tap()
    }

    @MainActor
    func testS1UnavailableShot() throws {
        let folder = try tourFolder()
        let (app, stem) = tourLaunch(["-decksTestOpenMissing", "YES"])
        XCTAssertTrue(app.otherElements["slides.editor.unavailable"].waitForExistence(timeout: 30))
        settleShot(folder, "\(stem)-unavailable")
    }

    /// Launches the app and opens Office's Slides tab.
    @MainActor
    private func launchIntoSlides(_ extra: [String] = []) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments += ["-AppleLanguages", "(en)", "-AppleLocale", "en_US", "-launchScreen", "3",
                                "-permissionWelcomeCompletedV2", "YES",
                                "-officeDocumentsTestFolder", "office-uitest-\(UUID().uuidString)"] + extra
        app.launch()
        XCTAssertTrue(app.buttons["home.office"].waitForExistence(timeout: 30))
        XCTAssertFalse(app.buttons["home.slides"].exists, "Slides lives in Office now, not on Home")
        app.buttons["home.office"].tap()
        let slidesTab = app.descendants(matching: .any).matching(identifier: "office.kind").firstMatch.buttons["Slides"]
        XCTAssertTrue(slidesTab.waitForExistence(timeout: 10))
        slidesTab.tap()
        return app
    }

    @MainActor
    private func openNewPresentation(_ extra: [String] = []) -> XCUIApplication {
        let app = launchIntoSlides(extra)
        XCTAssertTrue(app.buttons["office.add"].waitForExistence(timeout: 10))
        app.buttons["office.add"].tap()
        let new = app.buttons["office.add.newPresentation"]
        XCTAssertTrue(new.waitForExistence(timeout: 5))
        new.tap()
        // A tap that lands while the menu is still animating in is dropped (the menu stays up): tap again.
        if !app.buttons["slides.editor.done"].waitForExistence(timeout: 8), new.exists { new.tap() }
        XCTAssertTrue(app.buttons["slides.editor.done"].waitForExistence(timeout: 20))
        return app
    }

    @MainActor
    private func deleteOpenPresentation(_ app: XCUIApplication) {
        app.buttons["slides.editor.more"].tap()
        // At the largest text sizes ⋯ is taller than the screen: scroll it to Delete.
        let delete = app.buttons["slides.editor.delete"]
        var swipes = 0
        while !(delete.exists && delete.isHittable) && swipes < 8 { app.collectionViews.firstMatch.swipeUp(velocity: .slow); swipes += 1 }
        delete.tap()
        XCTAssertTrue(app.alerts["Delete Presentation?"].waitForExistence(timeout: 5))
        app.alerts["Delete Presentation?"].buttons["Delete"].tap()
        XCTAssertTrue(app.descendants(matching: .any).matching(identifier: "office.kind").firstMatch.waitForExistence(timeout: 20))
    }

    /// How far below the editor's keyboard edge XCUITest reports the keyboard's frame (its input bar, 44 points), plus 2.
    private static let keyboardBarSlack = 46.0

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
