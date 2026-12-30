import XCTest

/// Phase 4 Task 10a on screen: Senko's commit and build-machine cards from the real tools (the scripted chat calls
/// `git_commit` and `build_machine_run` on a seeded repository and a seeded machine), their read-to-end gate, Commit,
/// Cancel, Don't run, a card restored after a relaunch, and the card states drawn from DEBUG fixtures (merge commit,
/// push, push after the branch moved, pull request, a head not on GitHub, failing checks). No network: `file://`
/// remotes, GitHub's fixtures inside the app, a machine that is never connected to. Screenshots go to
/// `$CODE_GATE_SHOTS` when the run sets it. Android twin: androidTest code/senko/CodeAgentCardsTest.kt.
final class CodeAgentCardsUITests: XCTestCase {
    /// src/shared/code/github-fixtures, by this file's path (the simulator reads the Mac's files).
    private var fixtures: String {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("shared/code/github-fixtures", isDirectory: true).path
    }

    @MainActor
    func testCommitCardCommitsOnlyOnTheTap() {
        continueAfterFailure = false
        let folder = UUID().uuidString
        let app = launch(folder: folder, extra: ["-codeGitSeed", "repo,changes"])
        openProject(app, "repo")
        // Cancel first: declined, nothing committed.
        send(app, "Commit this #commit")
        XCTAssertTrue(reveal(app, "code.card.commit.cancel"), "the commit card")
        app.buttons["code.card.commit.cancel"].tap()
        XCTAssertTrue(waitUntil(timeout: 10) { self.state(app, containing: "Declined").exists })
        shot(app, "ios-10a-declined")

        // Again: the card shows the tree, the files and the message; Commit commits once.
        send(app, "Commit it now #commit")
        XCTAssertTrue(waitUntil(timeout: 30) { app.buttons["code.card.commit.confirm"].exists }, "a new commit card")
        XCTAssertTrue(reveal(app, "code.card.commit.confirm"))
        let commit = app.buttons["code.card.commit.confirm"]
        XCTAssertTrue(element(app, "code.card.commit.tree").exists, "the tree it will commit")
        XCTAssertTrue(element(app, "code.card.commit.files").exists)
        shot(app, "ios-10a-commit")
        XCTAssertTrue(waitUntil(timeout: 10) { commit.isEnabled }, "Commit is on once the card was read whole")
        commit.tap()
        XCTAssertTrue(waitUntil(timeout: 20) { self.state(app, containing: "made").exists }, "the card says the commit was made")
        XCTAssertFalse(app.buttons["code.card.commit.confirm"].exists, "single-shot: no Commit after the tap")
        XCTAssertTrue(app.buttons["code.card.commit.push"].exists, "Push goes on from a made commit")
        shot(app, "ios-10a-commit-done")
    }

    @MainActor
    private func state(_ app: XCUIApplication, containing text: String) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "identifier == 'code.card.action.state' AND label CONTAINS %@", text)).firstMatch
    }

    /// A card that waited when the app was killed is restored inert after the relaunch: Check again builds it anew.
    @MainActor
    func testRestoredCardIsInert() {
        continueAfterFailure = false
        let folder = UUID().uuidString
        let app = launch(folder: folder, extra: ["-codeGitSeed", "repo,changes"])
        openProject(app, "repo")
        send(app, "Commit this #commit")
        XCTAssertTrue(reveal(app, "code.card.commit.confirm"))
        // Stop: the run ends (the call answers "waiting"), the card stays and the turn is saved with its row.
        tap(app, "code.senko.stop")
        XCTAssertTrue(waitUntil(timeout: 20) { !self.element(app, "code.senko.stop").exists })
        XCTAssertTrue(app.buttons["code.card.commit.confirm"].exists, "the card stays after the run ended")
        // Give the store its background write, then kill.
        Thread.sleep(forTimeInterval: 1.5)
        app.terminate()
        let again = launch(folder: folder, extra: ["-codeGitSeed", "repo,changes", "-codeCardArmDelay", "8"])
        openProject(again, "repo")
        let restored = reveal(again, "code.card.action.refresh")
        if !restored { shot(again, "debug-10a-restored-missing") }
        XCTAssertTrue(restored, "the restored card offers Check again")
        XCTAssertFalse(again.buttons["code.card.commit.confirm"].exists, "nothing on a restored card acts")
        shot(again, "ios-10a-restored")
        again.buttons["code.card.action.refresh"].tap()
        // Built anew from what is true now: it says it changed, and Commit stays off for a second after it is laid out.
        // (This launch waits 8 s instead of 1 s, so the screenshot catches it.)
        let commit = again.buttons["code.card.commit.confirm"]
        XCTAssertTrue(commit.waitForExistence(timeout: 10), "built anew from what is true now")
        XCTAssertTrue(element(again, "code.card.action.changed").exists, "the card says it changed")
        _ = reveal(again, "code.card.commit.confirm", downward: true)
        XCTAssertFalse(commit.isEnabled, "Commit is off right after the card changed")
        shot(again, "ios-10a-changed-review-again", settle: 0.2)
        XCTAssertTrue(waitUntil(timeout: 20) { commit.isEnabled }, "and comes on after the wait")
        shot(again, "ios-10a-restored-rebuilt")
    }

    /// A long build-machine command: Run once stays off until the end of the command was on screen; Don't run runs
    /// nothing.
    @MainActor
    func testMachineCardWaitsForTheWholeCommand() {
        continueAfterFailure = false
        let name = "senko" + String((0..<6).map { _ in "abcdefghijklmnopqrstuvwxyz".randomElement()! })
        let app = launch(folder: UUID().uuidString, extra: ["-codeTestSeed", name,
                                                           "-codeRunMachine", "2222,SHA256:AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA"])
        openProject(app, name)
        send(app, "Run the tests #machine")
        let found = waitUntil(timeout: 30) { app.buttons["code.card.machine.deny"].exists }
        if !found { shot(app, "debug-10a-machine-missing") }
        XCTAssertTrue(found, "the build-machine card")
        let once = app.buttons["code.card.machine.once"]
        // Its top comes into view first: the end of the command is below.
        XCTAssertTrue(waitUntil(timeout: 10) { self.element(app, "code.card.action.title").exists })
        XCTAssertTrue(element(app, "code.card.action.more").exists, "the card says to read to the end")
        XCTAssertFalse(once.exists && once.isEnabled, "Run once is off before the whole command was on screen")
        shot(app, "ios-10a-machine-before-reading")
        XCTAssertTrue(reveal(app, "code.card.machine.once", downward: true))
        XCTAssertTrue(waitUntil(timeout: 10) { once.isEnabled }, "Run once is on after the end was on screen")
        shot(app, "ios-10a-machine-after-reading")
        app.buttons["code.card.machine.deny"].tap()
        XCTAssertTrue(waitUntil(timeout: 10) { self.state(app, containing: "Declined").exists })
        shot(app, "ios-10a-machine-declined")
    }

    /// The states that are hard to reach live, from fixtures (drawn by the same view, nothing on them acts), and the
    /// live checks card on GitHub's fixtures.
    @MainActor
    func testCardStatesFromFixtures() {
        continueAfterFailure = false
        let name = "senko" + String((0..<6).map { _ in "abcdefghijklmnopqrstuvwxyz".randomElement()! })
        let app = launch(folder: UUID().uuidString, extra: ["-codeTestSeed", name, "-codeCardFixtures", "YES",
                                                           "-codeGitHubFixtures", fixtures])
        openProject(app, name)
        send(app, "Show #cards")
        XCTAssertTrue(waitUntil(timeout: 40) { !self.element(app, "code.senko.stop").exists })
        for (id, shotName) in [("code.card.commit.parent.1", "ios-10a-merge-commit"),
                               ("code.card.commit.discardMerge", "ios-10a-commit-outside-merge"),
                               ("code.card.push.commits", "ios-10a-push"),
                               ("code.card.pr.headOid", "ios-10a-pull-request"), ("code.card.action.dismiss", "ios-10a-pr-head-not-on-remote")] {
            XCTAssertTrue(reveal(app, id), id)
            shot(app, shotName)
        }
        // The push card after its branch moved (built again, with the note).
        // The push card back at its first step (the branch moved): Check what will be sent, no list, no Push.
        XCTAssertTrue(reveal(app, "code.card.push.check"), "the first step's Check what will be sent")
        XCTAssertTrue(element(app, "code.card.push.unchecked").exists)
        shot(app, "ios-10a-push-stale")
        send(app, "Show #fixtures")
        XCTAssertTrue(waitUntil(timeout: 40) { !self.element(app, "code.senko.stop").exists })
        XCTAssertTrue(reveal(app, "code.card.checks.fix"))
        shot(app, "ios-10a-checks-failing")
    }

    // MARK: Helpers

    @MainActor
    private func launch(folder: String, extra: [String]) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments += ["-AppleLanguages", "(en)", "-AppleLocale", "en_US", "-launchScreen", "3",
                                "-permissionWelcomeCompletedV2", "YES", "-cloudSync.v2.enabled", "NO",
                                "-codeTestFolder", folder, "-codeTestRemotes", "YES", "-codeAskFake", "YES"] + extra
        app.launch()
        return app
    }

    @MainActor
    private func openProject(_ app: XCUIApplication, _ name: String) {
        let production = app.buttons["home.production"]
        XCTAssertTrue(production.waitForExistence(timeout: 30))
        production.tap()
        tap(app, "production.tab.code")
        tap(app, "code.project.\(name)", timeout: 30)
        XCTAssertTrue(element(app, "code.senko.panel").waitForExistence(timeout: 20))
    }

    @MainActor
    private func send(_ app: XCUIApplication, _ text: String) {
        let field = element(app, "code.senko.field")
        XCTAssertTrue(field.waitForExistence(timeout: 10))
        field.tap()
        XCTAssertTrue(waitUntil { (field.value(forKey: "hasKeyboardFocus") as? Bool) == true })
        app.typeText(text)
        tap(app, "code.senko.send")
        if app.keyboards.count > 0 { app.typeKey(XCUIKeyboardKey.escape, modifierFlags: []) }
    }

    /// Scrolls Senko's transcript until `id` is on screen (`downward`: towards the end only).
    @MainActor
    private func reveal(_ app: XCUIApplication, _ id: String, downward: Bool = false, tries: Int = 10) -> Bool {
        _ = element(app, id).waitForExistence(timeout: 20)
        return revealElement(app, element(app, id), downward: downward, tries: tries)
    }

    @MainActor
    private func revealElement(_ app: XCUIApplication, _ target: XCUIElement, downward: Bool = false, tries: Int = 10) -> Bool {
        if app.keyboards.count > 0 { app.typeKey(XCUIKeyboardKey.escape, modifierFlags: []) }
        let transcript = element(app, "code.senko.transcript")
        for attempt in 0..<(tries * 2) {
            guard transcript.exists else { return target.exists && target.isHittable }
            // XCTest can raise an error, not answer no, when asked about a control scrolled out of the transcript.
            if target.exists, transcript.frame.intersects(target.frame), target.isHittable { return true }
            let up = downward || attempt < tries
            let from = transcript.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: up ? 0.7 : 0.3))
            let to = transcript.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: up ? 0.4 : 0.6))
            from.press(forDuration: 0.05, thenDragTo: to)
            Thread.sleep(forTimeInterval: 0.4)
        }
        return target.exists && target.isHittable
    }

    @MainActor
    private func shot(_ app: XCUIApplication, _ name: String, settle: TimeInterval = 1) {
        Thread.sleep(forTimeInterval: settle)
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

    @MainActor private func element(_ app: XCUIApplication, _ id: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: id).firstMatch
    }

    @MainActor
    private func tap(_ app: XCUIApplication, _ id: String, timeout: TimeInterval = 10, file: StaticString = #filePath, line: UInt = #line) {
        let target = element(app, id)
        XCTAssertTrue(target.waitForExistence(timeout: timeout), "\(id) is missing", file: file, line: line)
        target.tap()
    }
}
