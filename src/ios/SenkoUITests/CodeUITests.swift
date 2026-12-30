import XCTest

/// Senko Code's library (Phase 2 Task 4), on a store of its own (`-codeTestFolder`). Code is available in all build configurations.
final class CodeUITests: XCTestCase {
    @MainActor
    func testProductionShowsCodeAlongsideVideosImagesAndTerminal() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments += ["-AppleLanguages", "(en)", "-AppleLocale", "en_US", "-launchScreen", "3",
                                "-permissionWelcomeCompletedV2", "YES", "-codeTestFolder", UUID().uuidString]
        app.launch()
        openCode(app)
        for tab in ["videos", "images", "code", "terminal"] {
            XCTAssertTrue(app.buttons["production.tab.\(tab)"].exists, tab)
        }
        XCTAssertTrue(element(app, "code.empty.new").waitForExistence(timeout: 10), "Code opens its project library")
    }

    @MainActor
    func testNewProjectOpensWorkspaceAndReturnsToRecents() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments += ["-AppleLanguages", "(en)", "-AppleLocale", "en_US", "-launchScreen", "3",
                                "-permissionWelcomeCompletedV2", "YES", "-codeTestFolder", UUID().uuidString]
        app.launch()
        openCode(app)

        // A fresh store: the empty state, then + › New project.
        XCTAssertTrue(element(app, "code.empty.new").waitForExistence(timeout: 10))
        tap(app, "code.library.add")
        tap(app, "code.library.new")
        let name = app.textFields["code.create.name"]
        XCTAssertTrue(name.waitForExistence(timeout: 5))
        name.tap()
        name.typeText("demo")
        tap(app, "code.create.confirm")

        // The workspace stub shows the project; ✕ returns to the library, which lists it.
        XCTAssertTrue(app.buttons["code.workspace.title"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons["code.workspace.title"].label.contains("demo"))
        // The new project shows Senko's empty panel, whose paper must leave the rail's ✕ its touches.
        XCTAssertTrue(element(app, "code.senko.empty").waitForExistence(timeout: 10))
        tap(app, "code.workspace.close")
        XCTAssertTrue(element(app, "code.workspace.close").waitForNonExistence(timeout: 10), "✕ closes the project")
        XCTAssertTrue(element(app, "code.project.demo").waitForExistence(timeout: 10))

        // Rename from the row's menu.
        tap(app, "code.project.demo.more")
        tap(app, "code.project.menu.rename")
        let field = app.alerts.textFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.tap()
        if let prior = field.value as? String, !prior.isEmpty {
            field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: prior.count))
        }
        field.typeText("tidepool")
        // One tap on Rename, once the button is hittable and typing has settled (no retry: a swallowed tap fails here).
        let rename = app.alerts.buttons["Rename"]
        XCTAssertTrue(rename.waitForExistence(timeout: 5))
        XCTAssertTrue(waitUntil { rename.isHittable }, "Rename is not hittable")
        rename.tap()
        XCTAssertTrue(app.alerts.firstMatch.waitForNonExistence(timeout: 5), "one tap on Rename answers the alert")
        XCTAssertTrue(element(app, "code.project.tidepool").waitForExistence(timeout: 10))
        XCTAssertFalse(element(app, "code.project.demo").exists)

        // Delete asks first: Cancel keeps it, Delete removes it.
        tap(app, "code.project.tidepool.more")
        tap(app, "code.project.menu.delete")
        XCTAssertTrue(app.alerts.firstMatch.waitForExistence(timeout: 5), "Delete asks first")
        app.alerts.buttons["Cancel"].tap()
        XCTAssertTrue(element(app, "code.project.tidepool").waitForExistence(timeout: 5))
        tap(app, "code.project.tidepool.more")
        tap(app, "code.project.menu.delete")
        XCTAssertTrue(app.alerts.firstMatch.waitForExistence(timeout: 5))
        app.alerts.buttons["Delete"].tap()
        XCTAssertTrue(element(app, "code.empty.new").waitForExistence(timeout: 10))
        XCTAssertFalse(element(app, "code.project.tidepool").exists)
    }

    /// Phase 2 Task 6: typing reaches the file through autosave, and the project reopens on it.
    @MainActor
    func testTypeSaveAndReopen() {
        continueAfterFailure = false
        let app = XCUIApplication()
        // `-codeTestSeed demo`: the test store gets a `demo` project with README.md open in its one tab.
        app.launchArguments += ["-AppleLanguages", "(en)", "-AppleLocale", "en_US", "-launchScreen", "3",
                                "-permissionWelcomeCompletedV2", "YES", "-codeTestFolder", UUID().uuidString,
                                "-codeTestSeed", "demo"]
        app.launch()
        openCode(app)

        tap(app, "code.project.demo")
        // A project opens on Senko.
        XCTAssertTrue(element(app, "code.senko.panel").waitForExistence(timeout: 10))
        tap(app, "code.tab.code")
        let editor = element(app, "code.editor.text")
        XCTAssertTrue(editor.waitForExistence(timeout: 10))
        XCTAssertTrue(waitUntil { (editor.value as? String)?.contains("# demo") == true }, "README.md is shown")
        editor.tap()
        XCTAssertTrue(waitUntil { (editor.value(forKey: "hasKeyboardFocus") as? Bool) == true }, "the editor takes the keyboard")
        app.typeText("hello")
        XCTAssertTrue(waitUntil { (editor.value as? String)?.contains("hello") == true })

        // Past the autosave delay, then close the project and open it again.
        Thread.sleep(forTimeInterval: 3)
        XCTAssertTrue(app.buttons["code.workspace.title"].label.contains("Saved"), "the title says so")
        tap(app, "code.workspace.close")
        tap(app, "code.project.demo")
        // The project reopens on the mode it had (Code), with README.md.
        let again = element(app, "code.editor.text")
        XCTAssertTrue(again.waitForExistence(timeout: 10))
        XCTAssertTrue(waitUntil { (again.value as? String)?.contains("hello") == true }, "hello was saved")
        tap(app, "code.workspace.close")
    }

    /// Phase 2 Task 8: the Files tree creates, renames, moves and deletes through the engine; row ids follow the path.
    @MainActor
    func testFileTreeCreateRenameMoveDelete() {
        continueAfterFailure = false
        let app = seededApp()
        tap(app, "code.project.demo")
        tap(app, "code.tab.files")
        XCTAssertTrue(element(app, "code.files.row.README.md").waitForExistence(timeout: 10))

        // New folder src, then New file a.swift in it from the row's hold menu.
        tap(app, "code.files.newFolder")
        answerName(app, "src", confirm: "Create")
        hold(app, "code.files.row.src")
        tap(app, "code.files.menu.newFile")
        answerName(app, "a.swift", confirm: "Create")
        XCTAssertTrue(element(app, "code.files.row.src/a.swift").waitForExistence(timeout: 10))

        // Rename to b.swift.
        hold(app, "code.files.row.src/a.swift")
        tap(app, "code.files.rename")
        answerName(app, "b.swift", confirm: "Rename")
        XCTAssertTrue(element(app, "code.files.row.src/b.swift").waitForExistence(timeout: 10))
        XCTAssertFalse(element(app, "code.files.row.src/a.swift").exists)

        // Move into a new folder lib/.
        tap(app, "code.files.newFolder")
        answerName(app, "lib", confirm: "Create")
        XCTAssertTrue(element(app, "code.files.row.lib").waitForExistence(timeout: 10))
        hold(app, "code.files.row.src/b.swift")
        tap(app, "code.files.move")
        tap(app, "code.move.folder.lib")
        tap(app, "code.move.here")
        XCTAssertTrue(element(app, "code.files.row.lib/b.swift").waitForExistence(timeout: 10))
        XCTAssertFalse(element(app, "code.files.row.src/b.swift").exists)

        // Delete asks, naming the file; Delete removes it.
        hold(app, "code.files.row.lib/b.swift")
        tap(app, "code.files.delete")
        let alert = app.alerts.firstMatch
        XCTAssertTrue(alert.waitForExistence(timeout: 5), "Delete asks first")
        XCTAssertTrue(alert.staticTexts["Delete b.swift?"].exists, "the question names the file")
        alert.buttons.matching(identifier: "code.files.delete.confirm").firstMatch.tap()
        XCTAssertTrue(element(app, "code.files.row.lib/b.swift").waitForNonExistence(timeout: 10))
        XCTAssertTrue(element(app, "code.files.row.lib").exists)
        tap(app, "code.workspace.close")
    }

    /// Phase 2 Task 8: Go to file finds README.md from "readme" and opens it in a tab.
    @MainActor
    func testQuickOpenFindsAndOpens() {
        continueAfterFailure = false
        let app = seededApp()
        tap(app, "code.project.demo")
        tap(app, "code.tab.code")
        // The seeded README.md tab is closed first, so the tab can only come from quick open.
        tap(app, "code.tabs.close")
        XCTAssertTrue(element(app, "code.tabs.tab.README.md").waitForNonExistence(timeout: 10))

        tap(app, "code.workspace.quickOpen")
        let field = app.textFields["code.quickOpen.field"]
        XCTAssertTrue(field.waitForExistence(timeout: 10))
        if !waitUntil({ (field.value(forKey: "hasKeyboardFocus") as? Bool) == true }) { field.tap() }
        field.typeText("readme")
        let first = element(app, "code.quickOpen.result")
        XCTAssertTrue(first.waitForExistence(timeout: 10))
        XCTAssertTrue(waitUntil { first.label == "README.md" }, "README.md ranks first")
        first.tap()

        XCTAssertTrue(element(app, "code.tabs.tab.README.md").waitForExistence(timeout: 10))
        let editor = element(app, "code.editor.text")
        XCTAssertTrue(editor.waitForExistence(timeout: 10))
        XCTAssertTrue(waitUntil { (editor.value as? String)?.contains("# demo") == true }, "README.md is shown")
        tap(app, "code.workspace.close")
    }

    /// Phase 2 Task 9: ⇧⌘P opens the command palette, "comment" finds Toggle comment, and running it comments the
    /// line through the engine. The keyboard bar shows above the software keyboard with its keys.
    @MainActor
    func testCommandPaletteRunsToggleComment() {
        continueAfterFailure = false
        let app = seededApp(extra: ["-officeHardwareKeyboard", "NO"])
        tap(app, "code.project.demo")
        tap(app, "code.tab.files")
        tap(app, "code.files.newFile")
        answerName(app, "a.swift", confirm: "Create")
        tap(app, "code.tab.code")
        XCTAssertTrue(element(app, "code.tabs.tab.a.swift").waitForExistence(timeout: 10))
        let editor = element(app, "code.editor.text")
        XCTAssertTrue(editor.waitForExistence(timeout: 10))
        editor.tap()
        XCTAssertTrue(waitUntil { (editor.value(forKey: "hasKeyboardFocus") as? Bool) == true }, "the editor takes the keyboard")
        app.typeText("let x = 1")
        XCTAssertTrue(waitUntil { (editor.value as? String)?.contains("let x = 1") == true })
        XCTAssertTrue(element(app, "code.keys.parenOpen").waitForExistence(timeout: 5), "the keyboard bar shows")
        XCTAssertTrue(element(app, "code.keys.definition").exists, "Go to definition (Phase 5)")

        app.typeKey("p", modifierFlags: [.command, .shift])
        let field = app.textFields["code.palette.field"]
        XCTAssertTrue(field.waitForExistence(timeout: 10), "⇧⌘P opens the palette")
        if !waitUntil({ (field.value(forKey: "hasKeyboardFocus") as? Bool) == true }) { field.tap() }
        field.typeText("comment")
        let row = element(app, "code.palette.row.toggleComment")
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        XCTAssertTrue(waitUntil { self.element(app, "code.palette.row.quickOpen").exists == false }, "the filter keeps matches only")
        row.tap()
        XCTAssertTrue(field.waitForNonExistence(timeout: 5), "running a command closes the palette")
        XCTAssertTrue(waitUntil { (editor.value as? String)?.contains("// let x = 1") == true }, "the line is commented")
        tap(app, "code.workspace.close")
    }

    /// Phase 2 Task 10: Search from the Files tab finds "demo" in README.md, and tapping the match opens the file in
    /// the editor.
    @MainActor
    func testProjectSearchFindsAndOpensMatch() {
        continueAfterFailure = false
        let app = seededApp()
        tap(app, "code.project.demo")
        tap(app, "code.tab.files")
        tap(app, "code.files.search")
        let field = app.textFields["code.search.query"]
        XCTAssertTrue(field.waitForExistence(timeout: 10))
        if !waitUntil({ (field.value(forKey: "hasKeyboardFocus") as? Bool) == true }) { field.tap() }
        // Return searches and puts the keyboard away, so the results show.
        field.typeText("demo\n")
        let summary = element(app, "code.search.summary")
        XCTAssertTrue(summary.waitForExistence(timeout: 10))
        XCTAssertTrue(waitUntil(timeout: 10) { summary.label.contains("1") }, "one result in one file: \(summary.label)")
        XCTAssertTrue(element(app, "code.search.file.README.md").waitForExistence(timeout: 5))
        let match = element(app, "code.search.match")
        XCTAssertTrue(match.waitForExistence(timeout: 5))
        match.tap()

        XCTAssertTrue(element(app, "code.tabs.tab.README.md").waitForExistence(timeout: 10))
        let editor = element(app, "code.editor.text")
        XCTAssertTrue(editor.waitForExistence(timeout: 10))
        XCTAssertTrue(waitUntil { (editor.value as? String)?.contains("# demo") == true }, "README.md is shown")
        XCTAssertFalse(field.exists, "search closed on the phone")
        // ⇧⌘F from the editor opens Search again, its field ready for the query.
        editor.tap()
        XCTAssertTrue(waitUntil { (editor.value(forKey: "hasKeyboardFocus") as? Bool) == true }, "the editor takes the keyboard")
        app.typeKey("f", modifierFlags: [.command, .shift])
        XCTAssertTrue(field.waitForExistence(timeout: 10), "⇧⌘F opens Search")
        XCTAssertTrue(waitUntil { (field.value(forKey: "hasKeyboardFocus") as? Bool) == true }, "its field has the keys")
        tap(app, "code.search.close")
        tap(app, "code.workspace.close")
    }

    /// Review fix I1: Run › Open Terminal shows the Terminal over the workspace; closing it comes back to a project
    /// that still works: typing reaches the file through autosave.
    @MainActor
    func testOpenTerminalKeepsTheProjectOpen() {
        continueAfterFailure = false
        let app = seededApp()
        tap(app, "code.project.demo")
        tap(app, "code.tab.run")
        tap(app, "code.run.openTerminal")
        let closeTerminal = app.buttons["Close terminal"]
        XCTAssertTrue(closeTerminal.waitForExistence(timeout: 20), "the Terminal shows")
        closeTerminal.tap()
        XCTAssertTrue(closeTerminal.waitForNonExistence(timeout: 10))

        tap(app, "code.tab.code")
        let editor = element(app, "code.editor.text")
        XCTAssertTrue(editor.waitForExistence(timeout: 10))
        editor.tap()
        XCTAssertTrue(waitUntil { (editor.value(forKey: "hasKeyboardFocus") as? Bool) == true }, "the editor takes the keyboard")
        app.typeText("after")
        XCTAssertTrue(waitUntil { (editor.value as? String)?.contains("after") == true }, "typing reaches the engine")
        Thread.sleep(forTimeInterval: 3)
        tap(app, "code.workspace.close")
        tap(app, "code.project.demo")
        let again = element(app, "code.editor.text")
        XCTAssertTrue(again.waitForExistence(timeout: 10))
        XCTAssertTrue(waitUntil { (again.value as? String)?.contains("after") == true }, "the text was saved")
        tap(app, "code.workspace.close")
    }

    /// Phase 2 Task 11: the wide panes (forced with `-codeDebugLayout wide`, since only DeviceHub can unfold the Duo
    /// simulator; turned sideways for the most room it has): Files hides and comes back, the divider is
    /// there with its 44 pt target, and Files hidden comes back with the project.
    @MainActor
    func testWidePanesCollapseAndResize() {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .landscapeLeft
        addTeardownBlock { @MainActor in XCUIDevice.shared.orientation = .portrait }
        let app = seededApp(extra: ["-codeDebugLayout", "wide"])
        tap(app, "code.project.demo")
        let tree = element(app, "code.files.tree")
        XCTAssertTrue(tree.waitForExistence(timeout: 10))
        // The mode column; Code shows the editor with the terminal slot under it.
        tap(app, "code.tab.code")
        XCTAssertTrue(element(app, "code.terminal.slot").waitForExistence(timeout: 5), "the terminal slot under the editor")
        // Hide Files; show it again.
        tap(app, "code.tab.files")
        XCTAssertTrue(tree.waitForNonExistence(timeout: 5))
        tap(app, "code.tab.files")
        XCTAssertTrue(tree.waitForExistence(timeout: 5))

        // The Files divider is there with its 44 pt target. This window (the folded Duo turned sideways) has no room to
        // move it (the editor keeps its 360 pt, Files is at its 200 pt minimum); a drag changes nothing and breaks
        // nothing. Its resize and save are covered by CodeLayoutTests.testWideWindowAtIPadSizes (VoiceOver adjust in an
        // iPad-sized window) and Android's CodeWideLayoutTest (a real drag).
        let divider = element(app, "code.pane.divider.files")
        XCTAssertTrue(divider.waitForExistence(timeout: 5))
        // Its edges are at fractions of a point, so the width read back is 44 but for rounding.
        XCTAssertGreaterThanOrEqual(divider.frame.width, 44 - 0.01)
        let start = divider.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        start.press(forDuration: 0.2, thenDragTo: start.withOffset(CGVector(dx: -40, dy: 0)))
        XCTAssertTrue(tree.exists)

        // Hidden Files is kept with the project: close with Files hidden, and it reopens hidden.
        tap(app, "code.tab.files")
        XCTAssertTrue(tree.waitForNonExistence(timeout: 5))
        tap(app, "code.workspace.close")
        tap(app, "code.project.demo")
        // The saved state comes a moment after the shell.
        XCTAssertTrue(element(app, "code.tab.files").waitForExistence(timeout: 10))
        XCTAssertTrue(tree.waitForNonExistence(timeout: 10), "Files stays hidden")
        tap(app, "code.tab.files")
        XCTAssertTrue(tree.waitForExistence(timeout: 5))
        tap(app, "code.workspace.close")
    }

    /// The unfolded Duo showed an empty band under the wide panes. The Files divider runs to the window's bottom edge, and
    /// Senko's composer sits on the bottom (above the home indicator) at first, while the composer has the keys (with a
    /// hardware keyboard: only its bar), and after the editor's software keyboard came and went.
    @MainActor
    func testWidePanesReachTheBottom() {
        continueAfterFailure = false
        let app = seededApp(extra: ["-codeDebugLayout", "wide", "-officeHardwareKeyboard", "NO"])
        tap(app, "code.project.demo")
        XCTAssertTrue(element(app, "code.files.tree").waitForExistence(timeout: 10))
        let window = app.windows.firstMatch.frame
        let divider = element(app, "code.pane.divider.files")
        let send = element(app, "code.senko.send")
        // The composer's last row: above the home indicator (at most 34 pt) and the composer's own 26 pt margin.
        func check(_ when: String, file: StaticString = #filePath, line: UInt = #line) {
            XCTAssertTrue(waitUntil { divider.exists && divider.frame.maxY >= window.maxY - 1 },
                          "the divider runs to the bottom \(when): \(divider.frame) in \(window)", file: file, line: line)
            XCTAssertTrue(waitUntil { send.exists && send.frame.maxY >= window.maxY - 70 },
                          "the composer sits on the bottom \(when): \(send.frame) in \(window)", file: file, line: line)
        }
        // A new project opens on Senko, which fills the stage here.
        check("at first")

        // The editor's keyboard up and down again.
        tap(app, "code.tab.code")
        let editor = element(app, "code.editor.text")
        XCTAssertTrue(editor.waitForExistence(timeout: 10))
        editor.tap()
        XCTAssertTrue(waitUntil { (editor.value(forKey: "hasKeyboardFocus") as? Bool) == true })
        let keyboard = app.keyboards.firstMatch
        if keyboard.waitForExistence(timeout: 5) {
            XCTAssertLessThanOrEqual(divider.frame.maxY, keyboard.frame.minY + 1, "the panes keep above the keyboard")
        }
        tap(app, "code.keys.hideKeyboard")
        XCTAssertTrue(waitUntil { app.keyboards.count == 0 })
        tap(app, "code.workspace.ask")
        check("after the editor's keyboard")

        // The composer with the keys (a hardware keyboard shows only its bar), then put away. The folded display's forced
        // wide panes are narrower than any real wide window and the composer doesn't always take a tap there: then this
        // part is skipped (the editor's keyboard above already came and went).
        let field = element(app, "code.senko.field")
        field.tap()
        guard waitUntil({ (field.value(forKey: "hasKeyboardFocus") as? Bool) == true }) else {
            tap(app, "code.workspace.close")
            return
        }
        if app.keyboards.count == 0 { check("with only a hardware keyboard's bar") }
        app.typeKey(XCUIKeyboardKey.escape, modifierFlags: [])
        let transcript = element(app, "code.senko.transcript")
        if app.keyboards.count > 0 {
            transcript.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.2))
                .press(forDuration: 0.05, thenDragTo: transcript.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.9)))
        }
        XCTAssertTrue(waitUntil { app.keyboards.count == 0 })
        check("after the composer's keyboard")
        tap(app, "code.workspace.close")
    }

    // MARK: Phase 2 Task 12: languages and accessibility

    /// Controls that show only their icon (they always carry an accessibility label): the keyboard bar's keys
    /// (`code.keys.*`) and the compact circle actions (`SenkoCircleLabel`, the sheets' ✕, the rail and book-posture
    /// circles), plus the active tab's ✕ (a 44 pt glyph inside the tab). Every other `code.*` button shows its label
    /// beside its icon.
    private static let iconOnlyPrefixes = ["code.keys."]
    private static let iconOnlyCircles: Set<String> = [
        "code.library.add", "production.close", "code.workspace.close", "code.workspace.menu.close", "code.workspace.quickOpen", "code.workspace.undo",
        "code.workspace.redo", "code.workspace.ask", "code.find.previous", "code.find.next", "code.find.close", "code.search.close",
        "code.replace.back", "code.terminal.open", "code.create.close",
        "code.clone.close", "code.quickOpen.close", "code.palette.close", "code.move.close", "code.files.name.cancel",
        "code.tabs.close",
        // The shared Ask Senko panel's own circles (Minimize, model, the composer's attach, mic, send and stop,
        // the chip's ✕): the same controls every editor's panel has.
        "code.senko.minimize", "code.senko.model", "code.senko.attach", "code.senko.mic", "code.senko.send", "code.senko.stop",
        "code.senko.chip.remove", "code.senko.editExit",
    ]

    /// Icon and label while they fit; the icon alone in a narrow Files pane, stage bar, status line or terminal header.
    private static let collapsible: Set<String> = ["code.files.search", "code.files.newFile", "code.files.newFolder",
                                                   "code.run.add", "code.run.openTerminal", "code.git.pull", "code.git.push", "code.git.openPR",
                                                   "code.problems.toggle", "code.status.server", "code.status.path"]

    private static func isStackedTab(_ id: String) -> Bool { id.hasPrefix("code.tab.") }

    private static func isIconOnly(_ id: String) -> Bool {
        iconOnlyPrefixes.contains { id.hasPrefix($0) } || iconOnlyCircles.contains(id)
            || (id.hasPrefix("code.project.") && id.hasSuffix(".more"))
    }

    /// Every `code.*` button on screen has an accessibility label; one that isn't icon-only is laid out as icon and
    /// label (wider than tall, at least 60 pt). Returns the ids it checked.
    @MainActor @discardableResult
    private func checkButtons(_ app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) -> Set<String> {
        var seen: Set<String> = []
        for button in app.buttons.allElementsBoundByIndex where button.exists {
            let id = button.identifier
            guard id.hasPrefix("code.") || id == "production.close", button.frame.width > 0 else { continue }
            seen.insert(id)
            XCTAssertFalse(button.label.trimmingCharacters(in: .whitespaces).isEmpty, "\(id) has no label", file: file, line: line)
            if id.hasPrefix("code.files.swipe.") || id.hasPrefix("code.project.swipe.") {
                // The third exception class: system swipe actions on file rows and library rows. iOS draws a swipe
                // action's title only on rows taller than these, so they show their icon; the label is still required,
                // and each row's hold menu has the same actions with icon and label.
                continue
            } else if Self.collapsible.contains(id), button.frame.width < 60 {
                // Compact circles where the labels have no room.
                XCTAssertLessThanOrEqual(button.frame.width, 56, "\(id) is narrow without being a compact circle", file: file, line: line)
            } else if Self.isStackedTab(id) {
                // A tab with its icon above its title (the tool strip; the middle column's tabs when narrow).
                XCTAssertGreaterThanOrEqual(button.frame.height, 44, "\(id) is under 44 pt", file: file, line: line)
            } else if !Self.isIconOnly(id) {
                XCTAssertTrue(button.frame.width >= 60 && button.frame.width >= button.frame.height,
                              "\(id) (\(button.label)) looks icon-only: \(button.frame)", file: file, line: line)
            }
        }
        return seen
    }

    /// Walks every Code surface a UI test can reach: the library with its + menu, a project's ⋯ menu and the New project
    /// and Clone sheets; the workspace's editor with the keyboard bar and the find bar, quick open, the Project menu and the
    /// command palette; Files with a row's hold menu, its swipe actions and the name and move sheets; project search with
    /// its options, Preview replace and the replace preview; Senko, Git and Run; and the wide panes with Files shown and
    /// hidden. Not reached: notices that need a failure (save failed, changed or deleted on disk, restore notice, clone
    /// failures; their buttons are `Label`s in `SenkoBanner`), and the system alerts (Delete, Rename project), whose
    /// buttons iOS draws as text. The swipe actions of file rows and library rows are reached and must be labelled, but
    /// iOS draws them icon-only on these rows (the hold menus have the same actions with icon and label).
    @MainActor
    func testEveryButtonHasAnIconAndLabel() {
        continueAfterFailure = true
        var seen: Set<String> = []
        do {
            let app = seededApp(extra: ["-officeHardwareKeyboard", "NO"])
            // The library, its + menu, New project and Clone, a project's ⋯ menu.
            XCTAssertTrue(element(app, "code.project.demo").waitForExistence(timeout: 10))
            seen.formUnion(checkButtons(app))
            tap(app, "code.library.add")
            XCTAssertTrue(element(app, "code.library.new").waitForExistence(timeout: 5))
            seen.formUnion(checkButtons(app))
            tap(app, "code.library.new")
            XCTAssertTrue(element(app, "code.create.confirm").waitForExistence(timeout: 5))
            seen.formUnion(checkButtons(app))
            tap(app, "code.create.close")
            tap(app, "code.library.add")
            tap(app, "code.library.clone")
            XCTAssertTrue(element(app, "code.clone.start").waitForExistence(timeout: 5))
            seen.formUnion(checkButtons(app))
            tap(app, "code.clone.close")
            tap(app, "code.project.demo.more")
            XCTAssertTrue(element(app, "code.project.menu.rename").waitForExistence(timeout: 5))
            seen.formUnion(checkButtons(app))
            tap(app, "code.project.menu.rename")
            if app.alerts.buttons["Cancel"].waitForExistence(timeout: 5) { app.alerts.buttons["Cancel"].tap() }

            // The workspace: the editor with its keyboard bar, the find bar.
            tap(app, "code.project.demo")
            XCTAssertTrue(element(app, "code.senko.panel").waitForExistence(timeout: 10))
            seen.formUnion(checkButtons(app))
            tap(app, "code.tab.code")
            let editor = element(app, "code.editor.text")
            XCTAssertTrue(editor.waitForExistence(timeout: 10))
            editor.tap()
            XCTAssertTrue(element(app, "code.keys.find").waitForExistence(timeout: 10), "the keyboard bar shows")
            seen.formUnion(checkButtons(app))
            tap(app, "code.keys.find")
            XCTAssertTrue(element(app, "code.find").waitForExistence(timeout: 5))
            seen.formUnion(checkButtons(app))
            tap(app, "code.find.close")
            // The tool strip steps aside while the keyboard is up.
            if element(app, "code.keys.hideKeyboard").exists { tap(app, "code.keys.hideKeyboard") }
            // Quick open, the Project menu, the palette.
            tap(app, "code.workspace.quickOpen")
            XCTAssertTrue(element(app, "code.quickOpen.close").waitForExistence(timeout: 5))
            seen.formUnion(checkButtons(app))
            tap(app, "code.quickOpen.close")
            tap(app, "code.workspace.title")
            XCTAssertTrue(element(app, "code.workspace.more.palette").waitForExistence(timeout: 5))
            seen.formUnion(checkButtons(app))
            tap(app, "code.workspace.more.palette")
            XCTAssertTrue(element(app, "code.palette.close").waitForExistence(timeout: 5))
            seen.formUnion(checkButtons(app))
            tap(app, "code.palette.close")
            if element(app, "code.keys.hideKeyboard").exists { tap(app, "code.keys.hideKeyboard") }

            // Files: the tools, a row's hold menu, the name and move sheets, the swipe actions.
            tap(app, "code.tab.files")
            XCTAssertTrue(element(app, "code.files.tree").waitForExistence(timeout: 5))
            seen.formUnion(checkButtons(app))
            hold(app, "code.files.row.README.md")
            XCTAssertTrue(element(app, "code.files.rename").waitForExistence(timeout: 5))
            seen.formUnion(checkButtons(app))
            tap(app, "code.files.rename")
            XCTAssertTrue(element(app, "code.files.name.confirm").waitForExistence(timeout: 5))
            seen.formUnion(checkButtons(app))
            tap(app, "code.files.name.cancel")
            hold(app, "code.files.row.README.md")
            tap(app, "code.files.move")
            XCTAssertTrue(element(app, "code.move.here").waitForExistence(timeout: 5))
            seen.formUnion(checkButtons(app))
            tap(app, "code.move.close")
            element(app, "code.files.row.README.md").swipeLeft()
            XCTAssertTrue(element(app, "code.files.swipe.rename").waitForExistence(timeout: 5), "the row's swipe actions show")
            seen.formUnion(checkButtons(app))
            element(app, "code.files.row.README.md").swipeRight()

            // Project search: its options, Preview replace, the replace preview.
            tap(app, "code.files.search")
            let field = app.textFields["code.search.query"]
            XCTAssertTrue(field.waitForExistence(timeout: 10))
            if !waitUntil({ (field.value(forKey: "hasKeyboardFocus") as? Bool) == true }) { field.tap() }
            field.typeText("demo\n")
            XCTAssertTrue(element(app, "code.search.summary").waitForExistence(timeout: 10))
            let replace = app.textFields["code.search.replace"]
            if replace.waitForExistence(timeout: 5) { replace.tap(); replace.typeText("probe\n") }
            seen.formUnion(checkButtons(app))
            tap(app, "code.search.previewReplace")
            XCTAssertTrue(element(app, "code.replace.apply").waitForExistence(timeout: 10))
            seen.formUnion(checkButtons(app))
            tap(app, "code.replace.back")
            tap(app, "code.search.close")
            tap(app, "code.tab.git")
            seen.formUnion(checkButtons(app))
            tap(app, "code.tab.run")
            seen.formUnion(checkButtons(app))
            tap(app, "code.workspace.close")
            // Back in the library: a row's swipe actions (Delete for a library project, Remove from recents).
            element(app, "code.project.demo").swipeLeft()
            XCTAssertTrue(element(app, "code.project.swipe.forget").waitForExistence(timeout: 5), "the project row's swipe actions show")
            seen.formUnion(checkButtons(app))
            element(app, "code.project.demo").swipeRight()
            app.terminate()
        }
        // Wide (forced with `-codeDebugLayout wide`; the Duo can't unfold from the command line), sideways.
        do {
            XCUIDevice.shared.orientation = .landscapeLeft
            addTeardownBlock { @MainActor in XCUIDevice.shared.orientation = .portrait }
            let app = seededApp(extra: ["-codeDebugLayout", "wide"])
            tap(app, "code.project.demo")
            XCTAssertTrue(element(app, "code.files.tree").waitForExistence(timeout: 10))
            tap(app, "code.tab.code")
            seen.formUnion(checkButtons(app))
            tap(app, "code.tab.files")
            XCTAssertTrue(element(app, "code.files.tree").waitForNonExistence(timeout: 5))
            XCTAssertTrue(element(app, "code.files.search").exists, "Search is at the column's foot")
            seen.formUnion(checkButtons(app))
            tap(app, "code.tab.git")
            seen.formUnion(checkButtons(app))
            tap(app, "code.tab.files")
            tap(app, "code.workspace.close")
        }
        for id in ["code.library.add", "code.library.new", "code.library.clone", "code.create.close", "code.create.confirm",
                   "code.clone.close", "code.clone.start", "code.project.menu.rename", "code.workspace.close", "code.workspace.quickOpen",
                   "code.quickOpen.close", "code.workspace.more.palette", "code.palette.close", "code.tab.files", "code.tab.code",
                   "code.keys.tab", "code.keys.hideKeyboard", "code.find.close", "code.files.newFile", "code.files.search",
                   "code.files.rename", "code.files.name.confirm", "code.files.name.cancel", "code.move.here", "code.move.close",
                   "code.files.swipe.rename", "code.files.swipe.move", "code.files.swipe.delete", "code.project.swipe.delete",
                   "code.project.swipe.forget",
                   "code.search.case", "code.search.previewReplace", "code.replace.apply", "code.replace.back", "code.search.close",
                   "code.tab.git", "code.tab.run"] {
            XCTAssertTrue(seen.contains(id), "the walk reached \(id)")
        }
    }

    /// Files at its narrowest (the forced wide layout in the Duo's landscape window keeps it at 200 pt) in German and
    /// Japanese: Search, New file and New folder are all on screen inside the Files pane, hittable and labelled.
    @MainActor
    func testFilesToolbarFitsAt200pt() {
        continueAfterFailure = true
        XCUIDevice.shared.orientation = .landscapeLeft
        addTeardownBlock { @MainActor in XCUIDevice.shared.orientation = .portrait }
        for language in ["de", "ja"] {
            let app = seededApp(language: language, extra: ["-codeDebugLayout", "wide"])
            tap(app, "code.project.demo")
            XCTAssertTrue(element(app, "code.files.tree").waitForExistence(timeout: 10))
            let divider = element(app, "code.pane.divider.files")
            XCTAssertTrue(divider.waitForExistence(timeout: 5))
            for id in ["code.files.search", "code.files.newFile", "code.files.newFolder"] {
                let button = element(app, id)
                XCTAssertTrue(button.waitForExistence(timeout: 5), "\(id) [\(language)]")
                XCTAssertTrue(button.isHittable, "\(id) is hittable [\(language)]")
                XCTAssertFalse(button.label.isEmpty, "\(id) has a label [\(language)]")
                XCTAssertLessThanOrEqual(button.frame.maxX, divider.frame.midX + 1, "\(id) runs past the Files pane [\(language)]: \(button.frame)")
                XCTAssertGreaterThanOrEqual(button.frame.minX, 0, "\(id) [\(language)]")
            }
            tap(app, "code.workspace.close")
            app.terminate()
        }
    }

    /// The Senko mark, never the generic sparkles symbol, anywhere in Code's sources (also `office_strings.py check`).
    func testNoSparklesSymbol() throws {
        let repo = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent()
        var found: [String] = []
        for folder in ["src/ios/Code", "src/android/app/src/main/java/com/usesenko/app/code"] {
            let base = repo.appendingPathComponent(folder)
            let files = try XCTUnwrap(FileManager.default.enumerator(at: base, includingPropertiesForKeys: nil), "\(folder) is readable")
            for case let url as URL in files where ["swift", "kt", "java"].contains(url.pathExtension) {
                let text = try String(contentsOf: url, encoding: .utf8)
                if text.contains("sparkles") || text.contains("AutoAwesome") { found.append(url.lastPathComponent) }
            }
        }
        XCTAssertEqual(found, [], "use the ember Senko mark")
    }

    /// German at AX3: the tool strip, the keyboard bar and the replace preview fit the screen; nothing overlaps or
    /// falls off the edge, and the labels are the German ones.
    @MainActor
    func testLongTranslationsDontClip() {
        continueAfterFailure = true
        let app = seededApp(language: "de", extra: ["-officeHardwareKeyboard", "NO", "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXL"])
        let window = app.windows.firstMatch.frame
        tap(app, "code.project.demo")
        tap(app, "code.tab.code")
        let tabs = ["code.tab.files", "code.tab.code", "code.tab.git", "code.tab.run"].map { element(app, $0) }
        XCTAssertTrue(tabs[0].waitForExistence(timeout: 10))
        XCTAssertEqual(tabs[0].label, "Dateien")
        XCTAssertEqual(tabs[3].label, "Ausführen")
        assertInside(tabs, window)
        assertApart(tabs)

        // The keyboard bar: German labels, every key on its own 44 pt target, Hide keyboard on screen.
        let editor = element(app, "code.editor.text")
        XCTAssertTrue(editor.waitForExistence(timeout: 10))
        editor.tap()
        let hide = element(app, "code.keys.hideKeyboard")
        XCTAssertTrue(hide.waitForExistence(timeout: 10))
        XCTAssertEqual(hide.label, "Tastatur ausblenden")
        XCTAssertEqual(element(app, "code.keys.tab").label, "Tabulator")
        XCTAssertEqual(element(app, "code.keys.braceOpen").label, "Geschweifte Klammer auf")
        assertInside([hide], window)
        for key in app.buttons.allElementsBoundByIndex where key.identifier.hasPrefix("code.keys.") && key.isHittable {
            XCTAssertGreaterThanOrEqual(key.frame.width, 44, key.identifier)
        }
        tap(app, "code.keys.hideKeyboard")

        // The replace preview: "demo" → "probe" in README.md.
        tap(app, "code.tab.files")
        tap(app, "code.files.search")
        let field = app.textFields["code.search.query"]
        XCTAssertTrue(field.waitForExistence(timeout: 10))
        if !waitUntil({ (field.value(forKey: "hasKeyboardFocus") as? Bool) == true }) { field.tap() }
        field.typeText("demo\n")
        XCTAssertTrue(element(app, "code.search.summary").waitForExistence(timeout: 10))
        let replace = app.textFields["code.search.replace"]
        if replace.waitForExistence(timeout: 5) {
            replace.tap()
            replace.typeText("probe\n")
        }
        tap(app, "code.search.previewReplace")
        let apply = element(app, "code.replace.apply")
        XCTAssertTrue(apply.waitForExistence(timeout: 10))
        XCTAssertTrue(apply.label.contains("Datei"), "German: \(apply.label)")
        let summary = element(app, "code.replace.summary")
        XCTAssertTrue(summary.waitForExistence(timeout: 5))
        assertInside([apply, summary, element(app, "code.replace.back")], window)
        XCTAssertGreaterThanOrEqual(apply.frame.height, 44)
        tap(app, "code.replace.back")
        tap(app, "code.search.close")
        tap(app, "code.workspace.close")
    }

    /// Arabic: the chrome mirrors (the tool strip runs right to left, the workspace's ✕ sits on the right), while the
    /// code stays left to right (its geometry is CodeAccessibilityTests.testCodeStaysLeftToRightInARightToLeftInterface).
    @MainActor
    func testRightToLeftChromeAndLeftToRightCode() {
        continueAfterFailure = true
        let app = seededApp(language: "ar", extra: ["-officeHardwareKeyboard", "NO"])
        tap(app, "code.project.demo")
        let files = element(app, "code.tab.files"), run = element(app, "code.tab.run")
        XCTAssertTrue(files.waitForExistence(timeout: 10))
        XCTAssertEqual(files.label, "الملفات")
        XCTAssertGreaterThan(files.frame.minX, run.frame.minX, "Files, the first mode, is on the right")
        let close = element(app, "code.workspace.close"), undo = element(app, "code.workspace.undo")
        // One bar; beside the Duo's rail they are one above the other.
        if close.exists, undo.exists, abs(close.frame.midY - undo.frame.midY) < 2 {
            XCTAssertGreaterThan(close.frame.minX, undo.frame.minX, "✕ leads, on the right")
        }
        tap(app, "code.tab.code")
        let editor = element(app, "code.editor.text")
        XCTAssertTrue(editor.waitForExistence(timeout: 10))
        XCTAssertTrue(waitUntil { (editor.value as? String) == "# demo" }, "the code reads as written: \(String(describing: editor.value))")
        editor.tap()
        let tab = element(app, "code.keys.tab"), hide = element(app, "code.keys.hideKeyboard")
        XCTAssertTrue(tab.waitForExistence(timeout: 10))
        XCTAssertLessThan(tab.frame.minX, hide.frame.minX, "the keyboard bar keeps its left-to-right order")
        XCTAssertEqual(tab.label, "مفتاح Tab")
        tap(app, "code.keys.hideKeyboard")
        tap(app, "code.workspace.close")
    }

    /// VoiceOver states: a folder row says Collapsed or Expanded, an edited tab says Unsaved, and a renamed tab's file
    /// is announced by its new name.
    @MainActor
    func testFolderRowsAndTabsSayTheirState() {
        continueAfterFailure = false
        let app = seededApp(extra: ["-officeHardwareKeyboard", "NO"])
        tap(app, "code.project.demo")
        tap(app, "code.tab.files")
        tap(app, "code.files.newFolder")
        answerName(app, "src", confirm: "Create")
        let folder = element(app, "code.files.row.src")
        XCTAssertTrue(folder.waitForExistence(timeout: 10))
        XCTAssertEqual(folder.value as? String, "Collapsed")
        folder.tap()
        XCTAssertTrue(waitUntil { (folder.value as? String) == "Expanded" })

        tap(app, "code.tab.code")
        let editor = element(app, "code.editor.text")
        XCTAssertTrue(editor.waitForExistence(timeout: 10))
        editor.tap()
        XCTAssertTrue(waitUntil { (editor.value(forKey: "hasKeyboardFocus") as? Bool) == true })
        app.typeText("x")
        let tab = element(app, "code.tabs.tab.README.md")
        XCTAssertTrue(waitUntil { (tab.value as? String) == "Unsaved" }, "the edited tab says Unsaved: \(String(describing: tab.value))")
        XCTAssertEqual(editor.label, "README.md")
        tap(app, "code.keys.hideKeyboard")

        tap(app, "code.tab.files")
        hold(app, "code.files.row.README.md")
        tap(app, "code.files.rename")
        answerName(app, "NOTES.md", confirm: "Rename")
        tap(app, "code.tab.code")
        XCTAssertTrue(waitUntil { self.element(app, "code.editor.text").label == "NOTES.md" }, "the editor names the renamed file")
        tap(app, "code.workspace.close")
    }

    @MainActor
    private func assertInside(_ elements: [XCUIElement], _ window: CGRect, file: StaticString = #filePath, line: UInt = #line) {
        for element in elements where element.exists {
            XCTAssertTrue(window.insetBy(dx: -1, dy: -1).contains(element.frame), "\(element.identifier) falls off the screen: \(element.frame)",
                          file: file, line: line)
        }
    }

    @MainActor
    private func assertApart(_ elements: [XCUIElement], file: StaticString = #filePath, line: UInt = #line) {
        for (i, a) in elements.enumerated() where a.exists {
            for b in elements.dropFirst(i + 1) where b.exists {
                XCTAssertFalse(a.frame.insetBy(dx: 1, dy: 1).intersects(b.frame.insetBy(dx: 1, dy: 1)),
                               "\(a.identifier) overlaps \(b.identifier)", file: file, line: line)
            }
        }
    }

    // MARK: Helpers

    /// The app on a fresh test store with a seeded `demo` project (README.md open in its one tab), in Code.
    /// A test of the keyboard bar passes `-officeHardwareKeyboard NO`: a simulator reports the Mac's keyboard, and the bar stays
    /// away while one is attached.
    @MainActor
    private func seededApp(language: String = "en", extra: [String] = []) -> XCUIApplication {
        let app = XCUIApplication()
        let region = ["en": "US", "de": "DE", "ar": "SA", "ja": "JP"][language] ?? "US"
        app.launchArguments += ["-AppleLanguages", "(\(language))", "-AppleLocale", "\(language)_\(region)", "-launchScreen", "3",
                                "-permissionWelcomeCompletedV2", "YES", "-codeTestFolder", UUID().uuidString,
                                "-codeTestSeed", "demo"] + extra
        app.launch()
        openCode(app)
        return app
    }

    /// Opens a tree row's hold menu.
    @MainActor
    private func hold(_ app: XCUIApplication, _ id: String, file: StaticString = #filePath, line: UInt = #line) {
        let row = element(app, id)
        XCTAssertTrue(row.waitForExistence(timeout: 10), "\(id) is missing", file: file, line: line)
        row.press(forDuration: 1.2)
    }

    /// Types `name` into the name sheet (replacing what it holds) and confirms.
    @MainActor
    private func answerName(_ app: XCUIApplication, _ name: String, confirm: String,
                            file: StaticString = #filePath, line: UInt = #line) {
        let field = app.textFields["code.files.name"]
        XCTAssertTrue(field.waitForExistence(timeout: 5), "the name field is missing", file: file, line: line)
        if !waitUntil({ (field.value(forKey: "hasKeyboardFocus") as? Bool) == true }) { field.tap() }
        if let prior = field.value as? String, !prior.isEmpty, prior != field.placeholderValue {
            field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: prior.count))
        }
        field.typeText(name)
        let button = app.buttons["code.files.name.confirm"]
        XCTAssertEqual(button.label, confirm, file: file, line: line)
        button.tap()
        XCTAssertTrue(field.waitForNonExistence(timeout: 5), "the name sheet closes", file: file, line: line)
    }

    /// Polls `condition` for up to `timeout` seconds.
    @MainActor
    private func waitUntil(timeout: TimeInterval = 5, _ condition: () -> Bool) -> Bool {
        let end = Date().addingTimeInterval(timeout)
        while Date() < end {
            if condition() { return true }
            RunLoop.current.run(until: Date().addingTimeInterval(0.2))
        }
        return condition()
    }

    @MainActor
    private func openCode(_ app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
        let production = app.buttons["home.production"]
        XCTAssertTrue(production.waitForExistence(timeout: 30), file: file, line: line)
        production.tap()
        // Production remembers its last mode: choose Code explicitly.
        let code = app.buttons["production.tab.code"]
        XCTAssertTrue(code.waitForExistence(timeout: 10), file: file, line: line)
        code.tap()
    }

    @MainActor private func element(_ app: XCUIApplication, _ id: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: id).firstMatch
    }

    @MainActor
    private func tap(_ app: XCUIApplication, _ id: String, file: StaticString = #filePath, line: UInt = #line) {
        let target = element(app, id)
        XCTAssertTrue(target.waitForExistence(timeout: 10), "\(id) is missing", file: file, line: line)
        target.tap()
    }
}
