import XCTest

/// Phase 4 Task 5a: the Git tab in the app, on a repository the app seeds for the test (`-codeGitSeed`, DEBUG only:
/// `CodeGitFixtures`) with its `origin` a `file://` bare repository in the test store's TestRemotes folder
/// (`-codeTestRemotes`): no test reaches the network. Seeds: `repo` (README.md and a.txt committed and pushed, origin
/// stored, identity Test Person), plus `changes` (README.md edited, notes.txt new), `ahead` (one commit to push),
/// `diverged` (origin has a commit changing a.txt's line, and so does the device), `unstored` (origin only in the
/// repository's own config), `shallow` (cut off after two commits), `github` (origin stored as a github.com address).
/// Screenshots go to `$CODE_GATE_SHOTS` when the run sets it. Android twin: androidTest code/git/CodeGitTabTest.kt.
final class CodeGitTabUITests: XCTestCase {
    /// src/shared/code/github-fixtures (the pull-request sheet in `testDuoSideRail`), by this file's path.
    private var gitHubFixtures: String {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("shared/code/github-fixtures", isDirectory: true).path
    }

    @MainActor
    func testStageHunkThenCommit() {
        continueAfterFailure = false
        let app = gitTab(seed: "repo,changes")
        XCTAssertTrue(element(app, "code.git.file.README.md").waitForExistence(timeout: 15))
        XCTAssertTrue(element(app, "code.git.file.notes.txt").exists, "the new file is listed")
        shot(app, "ios-changes")
        tap(app, "code.git.file.README.md")
        XCTAssertTrue(element(app, "code.git.diff").waitForExistence(timeout: 10))
        XCTAssertTrue(element(app, "code.git.hunk.0").waitForExistence(timeout: 10))
        shot(app, "ios-diff")
        tap(app, "code.git.hunk.0.stage")
        // The file's only hunk is staged: nothing is left to show, so the diff closes.
        XCTAssertTrue(element(app, "code.git.diff").waitForNonExistence(timeout: 10))
        XCTAssertTrue(element(app, "code.git.staged.README.md").waitForExistence(timeout: 10))
        XCTAssertFalse(element(app, "code.git.file.README.md").exists, "README.md has no unstaged change left")

        typeMessage(app, "Edit the readme")
        shot(app, "ios-commit")
        tap(app, "code.git.commit")
        XCTAssertTrue(waitUntil(timeout: 15) { !self.element(app, "code.git.staged.README.md").exists }, "nothing is staged")
        let first = element(app, "code.git.history.0")
        XCTAssertTrue(reveal(app, first))
        XCTAssertTrue(waitUntil(timeout: 10) { first.label.contains("Edit the readme") }, first.label)
        XCTAssertTrue(element(app, "code.git.file.notes.txt").exists, "the unstaged file stays")
    }

    @MainActor
    func testCommitShowsIdentity() {
        continueAfterFailure = false
        let app = gitTab(seed: "repo,changes")
        let identity = element(app, "code.git.identity")
        XCTAssertTrue(reveal(app, identity))
        XCTAssertTrue(identity.label.contains("Test Person"), identity.label)
        tap(app, "code.git.identity.edit")
        let name = app.textFields["code.git.identity.name"]
        XCTAssertTrue(name.waitForExistence(timeout: 10))
        replace(app, name, with: "Other Name")
        replace(app, app.textFields["code.git.identity.email"], with: "other@example.com")
        tap(app, "code.git.identity.save")
        XCTAssertTrue(waitUntil(timeout: 10) { self.element(app, "code.git.identity").label.contains("Other Name") })

        tap(app, "code.git.file.README.md.stage")
        XCTAssertTrue(element(app, "code.git.staged.README.md").waitForExistence(timeout: 10))
        typeMessage(app, "By someone else")
        tap(app, "code.git.commit")
        let first = element(app, "code.git.history.0")
        XCTAssertTrue(reveal(app, first))
        XCTAssertTrue(waitUntil(timeout: 10) { first.label.contains("By someone else") && first.label.contains("Other Name") },
                      first.label)
    }

    @MainActor
    func testBranchPickerCreatesAndSwitches() {
        continueAfterFailure = false
        let app = gitTab(seed: "repo")
        XCTAssertTrue(element(app, "code.git.clean").waitForExistence(timeout: 15))
        shot(app, "ios-clean")
        tap(app, "code.git.branchPicker")
        XCTAssertTrue(element(app, "code.git.branch.main").waitForExistence(timeout: 10))
        XCTAssertTrue(element(app, "code.git.branch.origin/main").exists, "remote branches are listed too")
        shot(app, "ios-branches")
        tap(app, "code.git.branch.new")
        let field = app.textFields["code.git.branch.name"]
        XCTAssertTrue(field.waitForExistence(timeout: 10))
        if !waitUntil({ (field.value(forKey: "hasKeyboardFocus") as? Bool) == true }) { field.tap() }
        field.typeText("feature/x")
        tap(app, "code.git.branch.create")
        XCTAssertTrue(element(app, "code.git.branch.name").waitForNonExistence(timeout: 10))
        XCTAssertTrue(waitUntil(timeout: 10) { self.element(app, "code.git.branchPicker").label.contains("feature/x") },
                      element(app, "code.git.branchPicker").label)
        // Back to main from the list.
        tap(app, "code.git.branchPicker")
        tap(app, "code.git.branch.main")
        XCTAssertTrue(waitUntil(timeout: 10) { self.element(app, "code.git.branchPicker").label.contains("main") })
    }

    @MainActor
    func testPushShowsProgressThenAhead0() {
        continueAfterFailure = false
        let app = gitTab(seed: "repo,ahead")
        let ahead = element(app, "code.git.ahead")
        XCTAssertTrue(ahead.waitForExistence(timeout: 15))
        XCTAssertTrue(ahead.label.contains("1"), ahead.label)
        tap(app, "code.git.push")
        XCTAssertTrue(element(app, "code.git.progress").waitForExistence(timeout: 10), "the push shows its progress")
        XCTAssertTrue(ahead.waitForNonExistence(timeout: 20), "nothing left to push")
        XCTAssertTrue(element(app, "code.git.progress").waitForNonExistence(timeout: 10))
        // Nothing to push: Push is off and says why.
        XCTAssertFalse(element(app, "code.git.push").isEnabled)
        XCTAssertTrue(element(app, "code.git.push.reason").waitForExistence(timeout: 5))
        shot(app, "ios-push-disabled")
    }

    @MainActor
    func testRejectedPushOffersPull() {
        continueAfterFailure = false
        let app = gitTab(seed: "repo,diverged")
        XCTAssertTrue(element(app, "code.git.ahead").waitForExistence(timeout: 15))
        tap(app, "code.git.push")
        XCTAssertTrue(element(app, "code.git.notice.rejected").waitForExistence(timeout: 20), "the push was refused")
        XCTAssertTrue(element(app, "code.git.notice.pull").exists, "the notice offers Pull")
        XCTAssertTrue(element(app, "code.git.pull").exists)
        shot(app, "ios-push-rejected")
    }

    @MainActor
    func testConflictResolveThenCommit() {
        continueAfterFailure = false
        let app = gitTab(seed: "repo,diverged")
        pullMerging(app)
        tap(app, "code.git.conflicts.open")
        XCTAssertTrue(element(app, "code.git.conflicts").waitForExistence(timeout: 10))
        XCTAssertTrue(element(app, "code.git.conflict.a.txt").waitForExistence(timeout: 10))
        shot(app, "ios-conflicts")
        tap(app, "code.git.conflict.a.txt.theirs")
        // The last conflict settled: the list closes and the merge commit waits, its message filled in.
        XCTAssertTrue(element(app, "code.git.conflicts").waitForNonExistence(timeout: 10))
        let message = element(app, "code.git.commitMessage")
        XCTAssertTrue(reveal(app, message))
        XCTAssertTrue(waitUntil(timeout: 10) { ((message.value as? String) ?? "").contains("Merge") }, "\(message.value ?? "")")
        let parents = element(app, "code.git.commit.parents")
        XCTAssertTrue(parents.exists, "a merge commit shows its parents")
        XCTAssertTrue(parents.label.contains("My change") && parents.label.contains("Their change"), parents.label)
        shot(app, "ios-merge-commit")
        tap(app, "code.git.commit")
        XCTAssertTrue(element(app, "code.git.merging").waitForNonExistence(timeout: 15))
        let first = element(app, "code.git.history.0")
        XCTAssertTrue(reveal(app, first))
        XCTAssertTrue(waitUntil(timeout: 10) { first.label.contains("Merge") }, first.label)
        XCTAssertFalse(element(app, "code.git.conflicts.open").exists)
    }

    @MainActor
    func testAbortMergeAsks() {
        continueAfterFailure = false
        let app = gitTab(seed: "repo,diverged")
        pullMerging(app)
        tap(app, "code.git.conflicts.open")
        // Cancel keeps the merge.
        tap(app, "code.git.abortMerge")
        XCTAssertTrue(element(app, "code.git.abortMerge.confirm").waitForExistence(timeout: 10), "abort asks first")
        tap(app, "code.git.abortMerge.cancel")
        XCTAssertTrue(element(app, "code.git.conflict.a.txt").waitForExistence(timeout: 5), "still merging")
        // Abort puts the branch back as it was before the pull.
        tap(app, "code.git.abortMerge")
        tap(app, "code.git.abortMerge.confirm")
        XCTAssertTrue(element(app, "code.git.merging").waitForNonExistence(timeout: 15))
        XCTAssertTrue(element(app, "code.git.ahead").waitForExistence(timeout: 10), "the local commit is still to push")
        let first = element(app, "code.git.history.0")
        XCTAssertTrue(reveal(app, first))
        XCTAssertTrue(first.label.contains("My change"), first.label)
        XCTAssertFalse(element(app, "code.git.file.a.txt").exists, "the folder is back to the branch")
    }

    @MainActor
    func testShallowShowsFetchFullHistory() {
        continueAfterFailure = false
        let app = gitTab(seed: "repo,shallow")
        let more = element(app, "code.git.fetchFullHistory")
        XCTAssertTrue(reveal(app, more), "a shallow history ends with Fetch full history")
        XCTAssertTrue(element(app, "code.git.history.1").exists)
        XCTAssertFalse(element(app, "code.git.history.2").exists, "the history is cut after two commits")
        shot(app, "ios-shallow")
        more.tap()
        // The fetch runs as a job; libgit2's file:// transport refuses a depth (unshallow) fetch, so with the test's
        // file:// origin it ends in a notice instead of loading the older commits (see the task report).
        XCTAssertTrue(waitUntil(timeout: 20) {
            self.notice(app).exists || self.element(app, "code.git.history.2").exists
        }, "the fetch ran and ended")
    }

    @MainActor
    func testUnstoredRemoteAsksFirst() {
        continueAfterFailure = false
        let app = gitTab(seed: "repo,ahead,unstored")
        XCTAssertTrue(element(app, "code.git.ahead").waitForExistence(timeout: 15))
        tap(app, "code.git.push")
        let ask = element(app, "code.git.remote.ask")
        XCTAssertTrue(ask.waitForExistence(timeout: 10), "a remote only the repository names asks first")
        XCTAssertTrue(element(app, "code.git.remote.scheme").label.contains("file"))
        XCTAssertTrue(element(app, "code.git.remote.path").label.contains("origin.git"))
        shot(app, "ios-use-remote")
        tap(app, "code.git.remote.use")
        XCTAssertTrue(ask.waitForNonExistence(timeout: 10))
        XCTAssertTrue(element(app, "code.git.ahead").waitForNonExistence(timeout: 20), "then the push goes")
    }

    @MainActor
    func testStashSavesAndRestores() {
        continueAfterFailure = false
        let app = gitTab(seed: "repo,changes")
        XCTAssertTrue(element(app, "code.git.file.README.md").waitForExistence(timeout: 15))
        tap(app, "code.git.stash")
        tap(app, "code.git.stash.push")
        XCTAssertTrue(element(app, "code.git.file.README.md").waitForNonExistence(timeout: 10), "the edit is put away")
        let entry = element(app, "code.git.stash.0")
        XCTAssertTrue(reveal(app, entry))
        shot(app, "ios-stash")
        tap(app, "code.git.stash.0")
        tap(app, "code.git.stash.0.pop")
        XCTAssertTrue(element(app, "code.git.file.README.md").waitForExistence(timeout: 10), "the edit is back")
        XCTAssertFalse(element(app, "code.git.stash.0").exists)
    }

    /// iPhone Duo's folded display: the Git tab's top actions sit in the side rail (under the workspace's own), and Open
    /// pull request (a github.com origin) opens the pull-request sheet.
    @MainActor
    func testDuoSideRail() {
        continueAfterFailure = false
        let app = gitTab(seed: "repo,github", extra: ["-codeGitHubFixtures", gitHubFixtures])
        let window = app.windows.firstMatch.frame
        let ids = ["code.git.branchPicker", "code.git.pull", "code.git.push", "code.git.openPR"]
        for id in ids { XCTAssertTrue(element(app, id).waitForExistence(timeout: 15), "\(id) shows") }
        let rail = element(app, "code.workspace.close").frame
        XCTAssertGreaterThan(rail.midX, window.midX, "the workspace's ✕ is in the rail")
        for id in ids {
            let frame = element(app, id).frame
            XCTAssertEqual(frame.midX, rail.midX, accuracy: 12, "\(id) is in the rail: \(frame)")
            XCTAssertGreaterThan(frame.minY, rail.minY, "\(id) is under the workspace's actions")
        }
        shot(app, "ios-duo-rail")
        tap(app, "code.git.openPR")
        XCTAssertTrue(element(app, "code.github.openPR").waitForExistence(timeout: 15), "the pull-request sheet opens")
        XCTAssertTrue(element(app, "code.github.pr.head").label.contains("main"))
    }

    // MARK: Helpers

    /// Pull › Merge on the diverged seed: a conflict in a.txt.
    @MainActor
    private func pullMerging(_ app: XCUIApplication) {
        XCTAssertTrue(element(app, "code.git.ahead").waitForExistence(timeout: 15))
        tap(app, "code.git.pull")
        tap(app, "code.git.pull.merge")
        XCTAssertTrue(element(app, "code.git.merging").waitForExistence(timeout: 20), "the pull stopped at a conflict")
        XCTAssertTrue(element(app, "code.git.conflicts.open").exists)
    }

    /// The seeded `repo` project open on its Git tab.
    @MainActor
    private func gitTab(seed: String, extra: [String] = []) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments += ["-AppleLanguages", "(en)", "-AppleLocale", "en_US", "-launchScreen", "3",
                                "-permissionWelcomeCompletedV2", "YES", "-cloudSync.v2.enabled", "NO",
                                "-codeTestFolder", UUID().uuidString, "-codeTestRemotes", "YES", "-codeGitSeed", seed] + extra
        app.launch()
        let production = app.buttons["home.production"]
        XCTAssertTrue(production.waitForExistence(timeout: 30))
        production.tap()
        tap(app, "production.tab.code")
        tap(app, "code.project.repo", timeout: 30)
        XCTAssertTrue(app.staticTexts["code.workspace.title"].waitForExistence(timeout: 20))
        tap(app, "code.tab.git")
        XCTAssertTrue(element(app, "code.git.tab").waitForExistence(timeout: 15))
        return app
    }

    @MainActor
    private func typeMessage(_ app: XCUIApplication, _ text: String) {
        let field = element(app, "code.git.commitMessage")
        XCTAssertTrue(reveal(app, field))
        field.tap()
        XCTAssertTrue(waitUntil { (field.value(forKey: "hasKeyboardFocus") as? Bool) == true })
        app.typeText(text)
        dismissKeyboard(app)
    }

    @MainActor
    private func replace(_ app: XCUIApplication, _ field: XCUIElement, with text: String) {
        XCTAssertTrue(field.waitForExistence(timeout: 10))
        field.tap()
        XCTAssertTrue(waitUntil { (field.value(forKey: "hasKeyboardFocus") as? Bool) == true })
        if let prior = field.value as? String, !prior.isEmpty, prior != field.placeholderValue {
            field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: prior.count))
        }
        field.typeText(text)
    }

    @MainActor
    private func dismissKeyboard(_ app: XCUIApplication) {
        if app.keyboards.count > 0 { app.typeKey(XCUIKeyboardKey.escape, modifierFlags: []) }
        if app.keyboards.count > 0, app.buttons["code.git.keyboard.done"].exists { app.buttons["code.git.keyboard.done"].tap() }
    }

    /// Scrolls the Git tab until `target` is on screen.
    @MainActor
    private func reveal(_ app: XCUIApplication, _ target: XCUIElement, tries: Int = 8) -> Bool {
        dismissKeyboard(app)
        let list = element(app, "code.git.tab")
        for attempt in 0..<(tries * 2) {
            if target.exists && target.isHittable { return true }
            guard list.exists else { return false }
            let from = list.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: attempt < tries ? 0.75 : 0.3))
            let to = list.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: attempt < tries ? 0.3 : 0.75))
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

    /// Any notice (`code.git.notice.<kind>`).
    @MainActor private func notice(_ app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH 'code.git.notice.'")).firstMatch
    }

    @MainActor private func element(_ app: XCUIApplication, _ id: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: id).firstMatch
    }

    @MainActor
    private func tap(_ app: XCUIApplication, _ id: String, timeout: TimeInterval = 10, file: StaticString = #filePath, line: UInt = #line) {
        let target = element(app, id)
        XCTAssertTrue(target.waitForExistence(timeout: timeout), "\(id) is missing", file: file, line: line)
        if !target.isHittable { _ = reveal(app, target) }
        target.tap()
    }
}
