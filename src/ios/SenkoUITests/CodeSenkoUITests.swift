import XCTest

/// Senko Code's project chat (Phase 3 Task 2) on a store of its own (`-codeTestFolder`) with the scripted chat model
/// (`-codeAskFake YES`). The flag is on in debug builds.
final class CodeSenkoUITests: XCTestCase {
    /// A project opens on Senko, the shared panel over the editor; ⌘K on a selection in Code puts it on the chip; a send
    /// gets the scripted reply; after a relaunch the main chat list has one row for the project with the Code icon and
    /// its name, and tapping it opens the project on Senko with its history.
    @MainActor
    func testOpenProjectStartsOnSenkoAndSends() {
        continueAfterFailure = false
        let folder = UUID().uuidString
        // Its own name each run, so the chat list's row is this run's.
        let name = "senko" + String((0..<6).map { _ in "abcdefghijklmnopqrstuvwxyz".randomElement()! })
        var app = launch(folder: folder, seed: name)
        openCode(app)

        tap(app, "code.project.\(name)")
        XCTAssertTrue(element(app, "code.senko.panel").waitForExistence(timeout: 15), "a project opens on Senko")
        XCTAssertFalse(app.buttons["code.tab.code"].isSelected, "no mode is chosen under the panel")
        XCTAssertTrue(element(app, "code.senko.empty").waitForExistence(timeout: 10), "no messages yet: the empty state")
        XCTAssertFalse(element(app, "code.senko.close").exists, "the panel is put away, not closed")
        XCTAssertFalse(element(app, "code.senko.grabber").exists)

        // A word selected in Code, then ⌘K: Senko's panel with the selection on the chip.
        tap(app, "code.tab.code")
        let editor = element(app, "code.editor.text")
        XCTAssertTrue(editor.waitForExistence(timeout: 10))
        XCTAssertTrue(waitUntil { (editor.value as? String)?.contains("# \(name)") == true }, "README.md is shown")
        editor.tap()
        XCTAssertTrue(waitUntil { (editor.value(forKey: "hasKeyboardFocus") as? Bool) == true }, "the editor takes the keyboard")
        // The project's name on line 1, past the gutter and "# ".
        editor.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: 100, dy: 16)).doubleTap()
        Thread.sleep(forTimeInterval: 0.5)
        // The double tap's edit menu takes the keys while it shows: Escape puts it away, the selection stays.
        app.typeKey(XCUIKeyboardKey.escape, modifierFlags: [])
        Thread.sleep(forTimeInterval: 0.5)
        app.typeKey("k", modifierFlags: .command)
        XCTAssertTrue(element(app, "code.senko.chip").waitForExistence(timeout: 10), "⌘K puts the selection on the chip")
        XCTAssertTrue(element(app, "code.senko.panel").exists, "⌘K shows Senko")

        // Send: the scripted reply streams in.
        let field = element(app, "code.senko.field")
        XCTAssertTrue(field.waitForExistence(timeout: 10))
        field.tap()
        XCTAssertTrue(waitUntil { (field.value(forKey: "hasKeyboardFocus") as? Bool) == true }, "the composer takes the keyboard")
        app.typeText("What does this name?")
        tap(app, "code.senko.send")
        XCTAssertTrue(reply(app).waitForExistence(timeout: 40), "Senko's reply appears")
        XCTAssertFalse(element(app, "code.senko.empty").exists, "the empty state went with the first message")
        // Past the reply's end, so the turn is saved.
        XCTAssertTrue(waitUntil(timeout: 20) { !self.element(app, "code.senko.stop").exists })

        // Relaunch: one row for the project in the chat list, with the Code icon and the project's name.
        app.terminate()
        app = launch(folder: folder, seed: name)
        let history = app.buttons["Open history"]
        XCTAssertTrue(history.waitForExistence(timeout: 30))
        history.tap()
        let rows = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@ AND label BEGINSWITH %@",
                                                    "History conversation ", "\(name), "))
        XCTAssertTrue(rows.firstMatch.waitForExistence(timeout: 15), "the project's chat is in the list")
        XCTAssertEqual(rows.count, 1, "one row per project")
        let row = rows.firstMatch
        XCTAssertTrue(row.label.hasSuffix("Code document chat"), "the Code row: \(row.label)")

        // The row opens the project on Senko, with its history.
        row.tap()
        XCTAssertTrue(element(app, "code.senko.panel").waitForExistence(timeout: 30), "the project opens on Senko")
        XCTAssertTrue(reply(app).waitForExistence(timeout: 20), "the history is still there")
    }

    /// Phase 3 Task 7: a scripted `file_edit` shows its diff card in Senko's panel and the panel's Updated row; the
    /// card's Undo takes the editor's text back. Then the person types in the file and sends again: Senko's edit waits,
    /// on the card and above the editor, and Accept puts it in. The same chat opened from the main chat list while the
    /// project is open shows the same card.
    @MainActor
    func testEditKeepUndoAndPendingFlow() {
        continueAfterFailure = false
        let name = "senko" + String((0..<6).map { _ in "abcdefghijklmnopqrstuvwxyz".randomElement()! })
        let app = launch(folder: UUID().uuidString, seed: name)
        openCode(app)
        tap(app, "code.project.\(name)")
        XCTAssertTrue(element(app, "code.senko.panel").waitForExistence(timeout: 15))

        send(app, "Add a line")
        XCTAssertTrue(waitUntil(timeout: 40) { !self.element(app, "code.senko.stop").exists && self.element(app, "code.senko.undo").exists })
        // The row's own identifier stands for the card's container: look for the card's parts.
        XCTAssertTrue(reveal(app, "code.card.diff.undo"), "the edit's diff card")
        XCTAssertTrue(element(app, "code.senko.updated").waitForExistence(timeout: 20), "the panel's Updated row")
        XCTAssertTrue(element(app, "code.senko.undo").waitForExistence(timeout: 20), "the message's Undo")
        shot(app, "1-diff-card")

        // The card's Undo: the editor's text is back.
        tap(app, "code.card.diff.undo")
        XCTAssertTrue(waitUntil(timeout: 15) { self.element(app, "code.card.diff.state").label.contains("Undone") }, "the card says Undone")
        shot(app, "6-undo-result")
        hideComposerKeyboard(app)
        tap(app, "code.tab.code")
        let editor = element(app, "code.editor.text")
        XCTAssertTrue(editor.waitForExistence(timeout: 10))
        XCTAssertTrue(waitUntil(timeout: 10) { (editor.value as? String)?.contains("Edited by Senko") == false }, "the edit is undone")

        // Asked again: Senko streams a while before its edit, and meanwhile the person types at the end of the file.
        tap(app, "code.workspace.ask")
        send(app, "Add it again #typing")
        hideComposerKeyboard(app)
        tap(app, "code.tab.code")
        editor.tap()
        XCTAssertTrue(waitUntil { (editor.value(forKey: "hasKeyboardFocus") as? Bool) == true })
        app.typeKey(XCUIKeyboardKey.downArrow, modifierFlags: .command)
        app.typeText("typed by me")
        // The person keeps typing until Senko's edit comes: it waits, above the editor.
        let bar = element(app, "code.pending.accept")
        let deadline = Date().addingTimeInterval(90)
        while !bar.exists, Date() < deadline {
            app.typeText(".")
            RunLoop.current.run(until: Date().addingTimeInterval(1.5))
        }
        XCTAssertTrue(bar.exists, "the editor shows Senko's waiting change")
        XCTAssertTrue((editor.value as? String)?.contains("typed by me") == true, "the typing is intact")
        XCTAssertFalse((editor.value as? String)?.contains("Edited by Senko") == true, "nothing written over the typing")
        shot(app, "5-pending-suggestion")
        // Accept in the editor's bar (the card offers the same: CodePendingTests covers its states).
        tap(app, "code.pending.accept")
        XCTAssertTrue(waitUntil(timeout: 15) { !self.element(app, "code.pending.accept").exists }, "nothing waits any more")
        // The editor's value is the caret's line: the last line is the typing, the one above it Senko's.
        app.typeKey(XCUIKeyboardKey.downArrow, modifierFlags: .command)
        XCTAssertTrue(waitUntil(timeout: 5) { (editor.value as? String)?.hasPrefix("typed by me") == true }, "the typing stays last")
        XCTAssertFalse(element(app, "code.pending").exists, "nothing waits any more")
        // The card says Accepted.
        hideCodeKeyboard(app)
        tap(app, "code.workspace.ask")
        XCTAssertTrue(waitUntil(timeout: 20) { self.reveal(app, "code.card.diff.state", tries: 3)
            && self.element(app, "code.card.diff.state").label.contains("Accepted") }, "the card says Accepted")
    }

    /// The command and approval cards on a project the runtime sees (`-codeTestSharedLibrary`): `#run` shows the command
    /// card with its output; `#check` asks first (a command the check can't read), and from the Code mode the banner says
    /// Senko is waiting and takes the person to the card; Allow runs it.
    @MainActor
    func testCommandAndApprovalCards() {
        continueAfterFailure = false
        let name = "senko" + String((0..<6).map { _ in "abcdefghijklmnopqrstuvwxyz".randomElement()! })
        let app = launch(folder: UUID().uuidString, seed: name, extra: ["-codeTestSharedLibrary", "YES"])
        openCode(app)
        tap(app, "code.project.\(name)")
        XCTAssertTrue(element(app, "code.senko.panel").waitForExistence(timeout: 15))

        send(app, "Run the tests #run")
        XCTAssertTrue(waitUntil(timeout: 120) { !self.element(app, "code.senko.stop").exists })
        let ran = reveal(app, "code.card.command.exit")
        if !ran { shot(app, "debug-run") }
        XCTAssertTrue(ran, "the command card")
        XCTAssertTrue(waitUntil(timeout: 10) { self.element(app, "code.card.command.tail").label.contains("All 12 tests passed") },
                      "its output's last lines")
        XCTAssertTrue(element(app, "code.card.command.exit").label.contains("Exit code 0"))
        shot(app, "2-command-card")

        send(app, "Clean up #check")
        // A short command: the card's top comes into view with the whole command (even with the keyboard up on the
        // Duo's outer display, where the card is taller than what shows), and Allow is on at once (fix round 2, N1).
        let detail = element(app, "code.approve.detail")
        let top = detail.waitForExistence(timeout: 60) && waitUntil(timeout: 10) { detail.isHittable }
        if !top { shot(app, "debug-approval-card") }
        XCTAssertTrue(top, "the command is on screen without scrolling")
        XCTAssertFalse(element(app, "code.approve.banner").exists, "no banner while the card shows")
        XCTAssertFalse(element(app, "code.approve.more").exists, "no scroll hint")
        hideComposerKeyboard(app)
        XCTAssertTrue(reveal(app, "code.approve.allow"), "Allow")
        XCTAssertTrue(app.buttons["code.approve.allow"].isEnabled, "Allow is on: the whole command was on screen")
        XCTAssertTrue(element(app, "code.approve.risk.0").label.contains("can’t tell what this command does"))
        shot(app, "3-approval-card")
        tap(app, "code.tab.code")
        XCTAssertTrue(element(app, "code.approve.banner").waitForExistence(timeout: 10), "the banner in the Code mode")
        shot(app, "4-approval-from-code-tab")
        tap(app, "code.tab.files")
        XCTAssertTrue(element(app, "code.approve.banner").waitForExistence(timeout: 5), "and on Files")
        tap(app, "code.approve.banner.show")
        XCTAssertTrue(element(app, "code.senko.panel").waitForExistence(timeout: 5), "it takes the person to Senko")
        XCTAssertFalse(element(app, "code.approve.banner").exists)
        XCTAssertTrue(reveal(app, "code.approve.allow"))
        tap(app, "code.approve.allow")
        XCTAssertTrue(element(app, "code.approve.decision").waitForExistence(timeout: 10), "the card shows the answer")
        XCTAssertFalse(element(app, "code.approve.allow").exists, "and loses its buttons")
        XCTAssertTrue(waitUntil(timeout: 60) { self.element(app, "code.card.command.tail").label.contains("cleaned") }, "Allow ran it")
        XCTAssertTrue(waitUntil(timeout: 60) { !self.element(app, "code.senko.stop").exists })

        // A 60-line command: the card's top comes into view first (title, hint, the command's start), Allow is off
        // until the person has scrolled to the command's end; Deny is on throughout.
        send(app, "Clean everything #long")
        let long = element(app, "code.approve.more").waitForExistence(timeout: 60)
        if !long { shot(app, "debug-long") }
        XCTAssertTrue(long, "the long approval card")
        // On screen: the hint (right under the title) and the command's first line sit inside the transcript.
        let hint = app.staticTexts["code.approve.more"]
        let transcriptFrame = element(app, "code.senko.transcript").frame
        let topFirst = waitUntil(timeout: 10) {
            let command = self.element(app, "code.approve.detail").frame
            return transcriptFrame.contains(hint.frame) && command.minY + 20 < transcriptFrame.maxY
                && command.minY >= transcriptFrame.minY
        }
        if !topFirst { shot(app, "debug-long-top") }
        XCTAssertTrue(topFirst, "its top shows first")
        let allow = app.buttons["code.approve.allow"]
        XCTAssertFalse(allow.exists && allow.isHittable && allow.isEnabled, "Allow is not usable before the end was read")
        if allow.exists { XCTAssertFalse(allow.isEnabled, "Allow is off") }
        if app.keyboards.count > 0 { app.typeKey(XCUIKeyboardKey.escape, modifierFlags: []) }
        shot(app, "3b-approval-long-top")
        hideComposerKeyboard(app)
        let transcript = element(app, "code.senko.transcript")
        for _ in 0..<20 where !(allow.exists && allow.isHittable) {
            transcript.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.7))
                .press(forDuration: 0.05, thenDragTo: transcript.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.3)))
            Thread.sleep(forTimeInterval: 0.4)
        }
        XCTAssertTrue(allow.isHittable, "Allow at the card's end")
        XCTAssertTrue(waitUntil(timeout: 5) { allow.isEnabled }, "Allow is on once the end was on screen")
        XCTAssertFalse(element(app, "code.approve.more").exists, "and the hint goes")
        XCTAssertTrue(app.buttons["code.approve.deny"].isEnabled)
        shot(app, "3c-approval-long-end")
        tap(app, "code.approve.deny")
        XCTAssertTrue(element(app, "code.approve.decision").waitForExistence(timeout: 10))
    }

    /// Final fix wave I2 (Task 11 defect 1): an approval waiting when the app goes to the background reads Denied on
    /// return, and its row is measured again: the "Interrupted" footer below it never draws over the card.
    @MainActor
    func testApprovalCardAfterBackgroundDoesntOverlapTheFooter() {
        continueAfterFailure = false
        let name = "senko" + String((0..<6).map { _ in "abcdefghijklmnopqrstuvwxyz".randomElement()! })
        let app = launch(folder: UUID().uuidString, seed: name, extra: ["-codeTestSharedLibrary", "YES"])
        openCode(app)
        tap(app, "code.project.\(name)")
        XCTAssertTrue(element(app, "code.senko.panel").waitForExistence(timeout: 15))
        send(app, "Clean up #check")
        XCTAssertTrue(element(app, "code.approve.detail").waitForExistence(timeout: 60), "the approval card")
        hideComposerKeyboard(app)
        // A real background: another app comes to the front (the Duo simulator's Home press doesn't background).
        let settings = XCUIApplication(bundleIdentifier: "com.apple.Preferences")
        settings.activate()
        XCTAssertTrue(settings.wait(for: .runningForeground, timeout: 15))
        Thread.sleep(forTimeInterval: 6)
        app.activate()
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 15))
        let decision = element(app, "code.approve.decision")
        XCTAssertTrue(decision.waitForExistence(timeout: 30), "the card reads its answer")
        let footer = app.staticTexts["Interrupted — tap Resume to continue"]
        XCTAssertTrue(footer.waitForExistence(timeout: 10), "the run ended as a Stop during the tool call")
        let settled = waitUntil(timeout: 10) { !decision.frame.intersects(footer.frame) }
        if !settled { shot(app, "debug-bg-overlap") }
        XCTAssertTrue(settled, "card \(decision.frame) and footer \(footer.frame) overlap")
        XCTAssertLessThanOrEqual(decision.frame.maxY, footer.frame.minY + 1, "the footer is below the card")
        shot(app, "5-approval-after-background")
    }

    /// `-codeCardFixtures YES`: the commit and checks cards draw, and their Git buttons are off until Phase 4.
    @MainActor
    func testCommitAndChecksButtonsAreInert() {
        continueAfterFailure = false
        let name = "senko" + String((0..<6).map { _ in "abcdefghijklmnopqrstuvwxyz".randomElement()! })
        let app = launch(folder: UUID().uuidString, seed: name, extra: ["-codeCardFixtures", "YES"])
        openCode(app)
        tap(app, "code.project.\(name)")
        XCTAssertTrue(element(app, "code.senko.panel").waitForExistence(timeout: 15))
        send(app, "Show #fixtures")
        XCTAssertTrue(waitUntil(timeout: 40) { !self.element(app, "code.senko.stop").exists })
        XCTAssertTrue(reveal(app, "code.card.checks.fix"))
        XCTAssertTrue(reveal(app, "code.card.commit.push"))
        for id in ["code.card.commit.push", "code.card.commit.pr", "code.card.checks.fix"] {
            let button = app.buttons[id]
            XCTAssertTrue(reveal(app, id), id)
            XCTAssertFalse(button.isEnabled, "\(id) is off until Git arrives")
        }
        XCTAssertFalse(element(app, "code.card.commit.later").exists, "no Phase 3 caption now that Git exists")
    }

    // MARK: Helpers

    @MainActor
    private func launch(folder: String, seed: String, extra: [String] = []) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments += ["-AppleLanguages", "(en)", "-AppleLocale", "en_US", "-launchScreen", "3",
                                "-permissionWelcomeCompletedV2", "YES", "-cloudSync.v2.enabled", "NO",
                                "-codeTestFolder", folder, "-codeTestSeed", seed, "-codeAskFake", "YES"] + extra
        app.launch()
        return app
    }

    /// Scrolls Senko's transcript until `id` shows (rows off screen aren't in the tree). The first drag puts the keyboard
    /// away; Escape would only hide it for a second here, and the transcript would move again under the next question.
    @MainActor
    private func reveal(_ app: XCUIApplication, _ id: String, tries: Int = 8) -> Bool {
        let target = element(app, id)
        if target.exists && target.isHittable { return true }
        let transcript = element(app, "code.senko.transcript")
        for attempt in 0..<(tries * 2) {
            if target.exists && target.isHittable { return true }
            guard transcript.exists else { return false }
            // Up first (cards sit above the reply), then back down.
            let from = transcript.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: attempt < tries ? 0.3 : 0.7))
            let to = transcript.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: attempt < tries ? 0.7 : 0.3))
            from.press(forDuration: 0.05, thenDragTo: to)
            Thread.sleep(forTimeInterval: 0.4)
        }
        return target.exists && target.isHittable
    }

    /// The composer's keyboard goes away (a drag on the transcript), so the tool strip comes back.
    @MainActor
    private func hideComposerKeyboard(_ app: XCUIApplication) {
        let transcript = element(app, "code.senko.transcript")
        for _ in 0..<3 where !element(app, "code.tab.code").exists {
            if app.keyboards.count > 0 { app.typeKey(XCUIKeyboardKey.escape, modifierFlags: []) }
            if element(app, "code.tab.code").waitForExistence(timeout: 1) { return }
            transcript.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.2))
                .press(forDuration: 0.05, thenDragTo: transcript.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.9)))
            _ = element(app, "code.tab.code").waitForExistence(timeout: 1)
        }
    }

    /// The editor's keyboard goes away (its bar's Hide key), so the tool strip comes back.
    @MainActor
    private func hideCodeKeyboard(_ app: XCUIApplication) {
        for _ in 0..<4 where !element(app, "code.tab.code").exists {
            let hide = element(app, "code.keys.hideKeyboard")
            if hide.waitForExistence(timeout: 2), hide.isHittable { hide.tap() }
            if element(app, "code.tab.code").waitForExistence(timeout: 3) { return }
        }
    }

    /// Types `text` in the Senko composer and sends it.
    @MainActor
    private func send(_ app: XCUIApplication, _ text: String, file: StaticString = #filePath, line: UInt = #line) {
        let field = element(app, "code.senko.field")
        XCTAssertTrue(field.waitForExistence(timeout: 10), file: file, line: line)
        field.tap()
        XCTAssertTrue(waitUntil { (field.value(forKey: "hasKeyboardFocus") as? Bool) == true }, file: file, line: line)
        app.typeText(text)
        tap(app, "code.senko.send", file: file, line: line)
    }

    /// A screenshot: kept with the test's results, and written to `$CODE_GATE_SHOTS` when the run sets it
    /// (`TEST_RUNNER_CODE_GATE_SHOTS`).
    @MainActor
    private func shot(_ app: XCUIApplication, _ name: String) {
        Thread.sleep(forTimeInterval: 1)
        let screenshot = XCUIScreen.main.screenshot()
        let attachment = XCTAttachment(screenshot: screenshot)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
        if let folder = ProcessInfo.processInfo.environment["CODE_GATE_SHOTS"] {
            try? screenshot.pngRepresentation.write(to: URL(fileURLWithPath: folder).appendingPathComponent(name + ".png"))
        }
    }

    /// The scripted reply's text, anywhere in the transcript.
    @MainActor
    private func reply(_ app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", "added a line under its title")).firstMatch
    }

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
