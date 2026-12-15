import XCTest

/// Phase 4 Task 4b's GitHub screens in the app, on GitHub's shared fixtures answered inside the app
/// (`-codeGitHubFixtures <folder>`, `CodeGitHubFixtures`) and a clone that never connects (`CodeGitHubFixtures.Cloner`):
/// no request leaves the device. Clone from GitHub (picker, search, pages, the clone), the signed-out and missing-scope
/// states, the pull-request sheet (nothing created before the tap), and a failed check's Fix this. Screenshots go to
/// `$CODE_GATE_SHOTS` when the run sets it. Android twin: androidTest code/git/CodeGitHubScreensDeviceTest.kt.
final class CodeGitHubUITests: XCTestCase {
    /// src/shared/code/github-fixtures, by this file's path (the simulator reads the Mac's files).
    private var fixtures: String {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("shared/code/github-fixtures", isDirectory: true).path
    }

    @MainActor
    func testCloneFromGitHubPicksSearchesAndClones() {
        continueAfterFailure = false
        let app = launch()
        openCode(app)
        tap(app, "code.empty.clone")
        tap(app, "code.clone.fromGitHub")
        XCTAssertTrue(element(app, "code.github.repo.octocat/Hello-World").waitForExistence(timeout: 15))
        XCTAssertTrue(element(app, "code.github.repo.octocat/Spoon-Knife").exists)
        XCTAssertFalse(element(app, "code.github.scopes").exists, "a token with repo and workflow needs nothing more")
        shot(app, "ios-picker")

        // Search narrows the list on the device.
        let search = element(app, "code.github.search")
        search.tap()
        app.typeText("spoon")
        XCTAssertTrue(waitUntil { !self.element(app, "code.github.repo.octocat/Hello-World").exists })
        XCTAssertTrue(element(app, "code.github.repo.octocat/Spoon-Knife").exists)
        app.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 5))
        XCTAssertTrue(element(app, "code.github.repo.octocat/Hello-World").waitForExistence(timeout: 5))
        if app.keyboards.count > 0 { app.typeKey(XCUIKeyboardKey.escape, modifierFlags: []) }

        // The next page.
        let more = element(app, "code.github.more")
        if !more.isHittable { app.swipeUp() }
        tap(app, "code.github.more")
        XCTAssertTrue(element(app, "code.github.repo.octo-org/octo-repo").waitForExistence(timeout: 10))
        XCTAssertFalse(element(app, "code.github.more").exists, "the last page has no Load more")

        // A tap clones it with the token, named after it, and opens it.
        let row = element(app, "code.github.repo.octocat/Hello-World")
        if !row.isHittable { app.swipeDown() }
        row.tap()
        XCTAssertTrue(element(app, "code.clone.progress").waitForExistence(timeout: 10))
        XCTAssertTrue(element(app, "code.clone.repo").exists)
        shot(app, "ios-clone")
        XCTAssertTrue(app.staticTexts["code.workspace.title"].waitForExistence(timeout: 30))
        XCTAssertEqual(app.staticTexts["code.workspace.title"].label, "Hello-World")
    }

    @MainActor
    func testSignedOutOffersConnectGitHub() {
        continueAfterFailure = false
        let app = launch(extra: ["-codeGitHubSignedOut", "YES"])
        openCode(app)
        tap(app, "code.empty.clone")
        tap(app, "code.clone.fromGitHub")
        XCTAssertTrue(element(app, "code.github.connect").waitForExistence(timeout: 15))
        XCTAssertFalse(element(app, "code.github.search").exists)
        shot(app, "ios-signed-out")
        // Connect GitHub opens Settings › Integrations as its own sheet, with a ✕ (the Duo side rail here) that brings
        // the picker back, read again.
        connectThenClose(app, shot: "ios-integrations-sheet")
    }

    @MainActor
    private func connectThenClose(_ app: XCUIApplication, shot name: String) {
        tap(app, "code.github.connect")
        XCTAssertTrue(app.navigationBars["Integrations"].waitForExistence(timeout: 10))
        let close = element(app, "settings.integrations.close")
        XCTAssertTrue(close.waitForExistence(timeout: 10), "the stacked Integrations sheet has a ✕")
        XCTAssertTrue(waitUntil { close.isHittable }, "the ✕ can be tapped")
        XCTAssertEqual(close.label, "Close")
        shot(app, name)
        close.tap()
        XCTAssertTrue(app.navigationBars["Integrations"].waitForNonExistence(timeout: 10), "the ✕ closes Integrations")
        XCTAssertTrue(element(app, "code.github.connect").waitForExistence(timeout: 10), "back on the picker")
        XCTAssertTrue(element(app, "code.clone.close").exists, "the clone sheet is still open")
    }

    @MainActor
    func testMissingScopesOfferCreateToken() {
        continueAfterFailure = false
        let app = launch(extra: ["-codeGitHubScopes", "repo"])
        openCode(app)
        tap(app, "code.empty.clone")
        tap(app, "code.clone.fromGitHub")
        XCTAssertTrue(element(app, "code.github.scopes").waitForExistence(timeout: 15))
        let notice = element(app, "code.github.scopes")
        XCTAssertTrue(notice.label.contains("workflow") || app.staticTexts.containing(NSPredicate(format: "label CONTAINS 'workflow'")).count > 0)
        XCTAssertFalse(app.staticTexts.containing(NSPredicate(format: "label CONTAINS 'ghp_'")).count > 0, "the token never shows")
        XCTAssertTrue(element(app, "code.github.createToken").exists)
        XCTAssertTrue(element(app, "code.github.repo.octocat/Hello-World").exists, "the list still shows")
        shot(app, "ios-scopes")
    }

    @MainActor
    func testPullRequestSheetCreatesOnlyOnTheTap() {
        continueAfterFailure = false
        let app = launch(extra: ["-codeGitHubPullRequest", "YES"])
        openCode(app)
        let open = element(app, "code.github.openPR")
        XCTAssertTrue(open.waitForExistence(timeout: 15))
        XCTAssertTrue(waitUntil(timeout: 10) { self.element(app, "code.github.pr.base").label.contains("main") },
                      "the base is the repository's default branch")
        XCTAssertTrue(element(app, "code.github.pr.repo").label.contains("octo-org/octo-repo"))
        XCTAssertTrue(element(app, "code.github.pr.head").label.contains("feature/fix-tests"))
        XCTAssertFalse(element(app, "code.github.pr.opened").exists, "nothing is created before the tap")
        shot(app, "ios-pull-request")
        open.tap()
        XCTAssertTrue(element(app, "code.github.pr.opened").waitForExistence(timeout: 10))
        XCTAssertTrue(element(app, "code.github.pr.view").exists, "Open on GitHub")
        XCTAssertFalse(element(app, "code.github.openPR").exists, "one pull request per tap")
    }

    @MainActor
    func testFailedCheckFixThisAsksSenko() {
        continueAfterFailure = false
        let name = "senko" + String((0..<6).map { _ in "abcdefghijklmnopqrstuvwxyz".randomElement()! })
        let app = launch(extra: ["-codeTestSeed", name, "-codeAskFake", "YES", "-codeCardFixtures", "YES"])
        openCode(app)
        tap(app, "code.project.\(name)")
        XCTAssertTrue(element(app, "code.senko.panel").waitForExistence(timeout: 15))
        send(app, "Show #fixtures")
        XCTAssertTrue(waitUntil(timeout: 40) { !self.element(app, "code.senko.stop").exists })
        // Live: the fixture repository's runs (build passed, test failed), not the card's own three.
        XCTAssertTrue(reveal(app, "code.card.checks.fix"))
        let fix = app.buttons["code.card.checks.fix"]
        XCTAssertTrue(waitUntil(timeout: 10) { fix.isEnabled }, "Fix this is on for a failed check")
        XCTAssertTrue(element(app, "code.card.checks.summary").exists)
        // The whole card on screen: the transcript down a little, the keyboard away.
        let transcript = element(app, "code.senko.transcript")
        transcript.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.35))
            .press(forDuration: 0.05, thenDragTo: transcript.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.6)))
        XCTAssertTrue(reveal(app, "code.card.checks.fix"))
        shot(app, "ios-checks")
        fix.tap()
        // The check is on the panel's chip and the request waits in the composer (Phase 4 Task 10 ruling: Fix only sets
        // the chip); the person sends it.
        XCTAssertTrue(waitUntil(timeout: 20) { self.element(app, "code.senko.chip").exists }, "the check is on the chip")
        let field = element(app, "code.senko.field")
        XCTAssertTrue(waitUntil(timeout: 10) { (field.value as? String)?.contains("Fix the failing check test.") == true },
                      "the request waits in the composer")
        XCTAssertFalse(element(app, "code.senko.stop").exists, "nothing was sent")
        tap(app, "code.senko.send")
        let chip = element(app, "code.senko.chip")
        XCTAssertTrue(chip.label.contains("test")
                      || chip.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS 'test'")).count > 0,
                      "the chip names the check")
        XCTAssertTrue(waitUntil(timeout: 60) { !self.element(app, "code.senko.stop").exists })
        let sent = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", "Fix the failing check test.")).firstMatch
        XCTAssertTrue(revealElement(app, sent), "the person's send sends the request")
        XCTAssertFalse(sent.label.contains("Last "), "the failure text stays out of the saved message")
        shot(app, "ios-checks-after-fix")
    }

    // MARK: Helpers

    @MainActor
    private func launch(extra: [String] = []) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments += ["-AppleLanguages", "(en)", "-AppleLocale", "en_US", "-launchScreen", "3",
                                "-permissionWelcomeCompletedV2", "YES", "-cloudSync.v2.enabled", "NO",
                                "-codeTestFolder", UUID().uuidString, "-codeGitHubFixtures", fixtures] + extra
        app.launch()
        return app
    }

    @MainActor
    private func send(_ app: XCUIApplication, _ text: String) {
        let field = element(app, "code.senko.field")
        XCTAssertTrue(field.waitForExistence(timeout: 10))
        field.tap()
        XCTAssertTrue(waitUntil { (field.value(forKey: "hasKeyboardFocus") as? Bool) == true })
        app.typeText(text)
        tap(app, "code.senko.send")
    }

    /// Scrolls Senko's transcript (up first) until `target` is on screen.
    @MainActor
    private func revealElement(_ app: XCUIApplication, _ target: XCUIElement, tries: Int = 8) -> Bool {
        if app.keyboards.count > 0 { app.typeKey(XCUIKeyboardKey.escape, modifierFlags: []) }
        let transcript = element(app, "code.senko.transcript")
        for attempt in 0..<(tries * 2) {
            if target.exists && target.isHittable { return true }
            guard transcript.exists else { return false }
            let from = transcript.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: attempt < tries ? 0.3 : 0.7))
            let to = transcript.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: attempt < tries ? 0.7 : 0.3))
            from.press(forDuration: 0.05, thenDragTo: to)
            Thread.sleep(forTimeInterval: 0.4)
        }
        return target.exists && target.isHittable
    }

    /// Puts the keyboard away and scrolls Senko's transcript until `id` shows.
    @MainActor
    private func reveal(_ app: XCUIApplication, _ id: String, tries: Int = 8) -> Bool {
        let target = element(app, id)
        if target.exists && target.isHittable { return true }
        if app.keyboards.count > 0 { app.typeKey(XCUIKeyboardKey.escape, modifierFlags: []) }
        let transcript = element(app, "code.senko.transcript")
        for attempt in 0..<(tries * 2) {
            if target.exists && target.isHittable { return true }
            guard transcript.exists else { return false }
            let from = transcript.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: attempt < tries ? 0.3 : 0.7))
            let to = transcript.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: attempt < tries ? 0.7 : 0.3))
            from.press(forDuration: 0.05, thenDragTo: to)
            Thread.sleep(forTimeInterval: 0.4)
        }
        return target.exists && target.isHittable
    }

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
    private func openCode(_ app: XCUIApplication) {
        let production = app.buttons["home.production"]
        XCTAssertTrue(production.waitForExistence(timeout: 30))
        production.tap()
        let code = app.buttons["production.tab.code"]
        XCTAssertTrue(code.waitForExistence(timeout: 10))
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
