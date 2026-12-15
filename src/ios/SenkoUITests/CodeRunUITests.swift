import XCTest

/// Phase 4 Task 9b: the Run tab in the app. Runs on this device use a project in the shared library the runtime sees
/// (`-codeTestSharedLibrary YES`, `-codeTestSeed`); runs on a build machine go to the loopback test machine that
/// `scripts/tests/code_ssh_test_server.sh` starts on the Mac (its state folder is `CODE_SSH_SERVER`), saved and trusted
/// for the test by `-codeRunMachine` (DEBUG only) with the server's test key (`-codeTestDeviceSeed`, in memory). No test
/// leaves the Mac. `testConnectionLostEndsRunWithNotice` stops the server: run it in its own invocation. Screenshots go
/// to `$CODE_GATE_SHOTS` when the run sets it. Android twin: androidTest code/run/CodeRunTabTest.kt.
final class CodeRunUITests: XCTestCase {
    private struct Server: Decodable {
        let port: Int
        let fingerprintA: String
        let fingerprintB: String
        let deviceSeed: String
    }

    private var serverFolder: URL? {
        ProcessInfo.processInfo.environment["CODE_SSH_SERVER"].map { URL(fileURLWithPath: $0, isDirectory: true) }
    }

    private func server() throws -> Server {
        let folder = try XCTUnwrap(serverFolder, "run through scripts/tests/code_ssh_test_server.sh")
        return try JSONDecoder().decode(Server.self, from: Data(contentsOf: folder.appendingPathComponent("server.json")))
    }

    private func control(_ word: String) throws {
        let folder = try XCTUnwrap(serverFolder)
        try Data(word.utf8).write(to: folder.appendingPathComponent("control"))
        let end = Date().addingTimeInterval(5)
        while FileManager.default.fileExists(atPath: folder.appendingPathComponent("control").path), Date() < end {
            Thread.sleep(forTimeInterval: 0.1)
        }
    }

    override func setUpWithError() throws {
        continueAfterFailure = false
        if serverFolder != nil { try control("reset") }
    }

    // MARK: Tests

    @MainActor
    func testEmptyRunTabAndLocalRun() throws {
        let app = try runTab()
        XCTAssertTrue(element(app, "code.run.empty").waitForExistence(timeout: 15))
        XCTAssertTrue(element(app, "code.run.openTerminal").exists, "Open Terminal stays")
        shot(app, "ios-run-empty")
        addCommand(app, label: "Hello", command: "echo hello-from-run; exit 4", target: "code.run.editor.target.device",
                   shotName: "ios-run-add-command")
        XCTAssertTrue(element(app, "code.run.command.0").waitForExistence(timeout: 10))
        XCTAssertTrue(element(app, "code.run.commandText").label.contains("echo hello-from-run; exit 4"),
                      "the whole command shows above Run")
        XCTAssertTrue(element(app, "code.run.target").label.contains("This device"))
        shot(app, "ios-run-saved-commands")
        tap(app, "code.run.start")
        let exit = element(app, "code.run.exit")
        XCTAssertTrue(exit.waitForExistence(timeout: 60))
        XCTAssertTrue(exit.label.contains("Exited with code 4"), exit.label)
        XCTAssertTrue(waitUntil(timeout: 10) { self.terminalShows(app, "hello-from-run") })
        // The output panel shows what ran and where: that is what Run again runs.
        XCTAssertEqual(element(app, "code.run.output.command").label, "echo hello-from-run; exit 4")
        XCTAssertTrue(element(app, "code.run.output.target").label.contains("This device"), element(app, "code.run.output.target").label)
        shot(app, "ios-run-local-output")
        // Edit: the editor opens with the saved command; an edit doesn't change what Run again (shown) runs.
        tap(app, "code.run.command.0.edit")
        XCTAssertTrue(element(app, "code.run.editor.delete").waitForExistence(timeout: 10))
        shot(app, "ios-run-edit-command")
        replace(app, app.textFields["code.run.editor.command"], with: "echo edited-run; exit 5")
        tap(app, "code.run.editor.save")
        XCTAssertTrue(element(app, "code.run.editor.save").waitForNonExistence(timeout: 10))
        XCTAssertEqual(element(app, "code.run.output.command").label, "echo hello-from-run; exit 4", "the panel keeps the run's text")
        tap(app, "code.run.again")
        XCTAssertTrue(waitUntil(timeout: 60) { self.element(app, "code.run.history.0").exists && self.element(app, "code.run.exit").exists })
        XCTAssertTrue(element(app, "code.run.exit").label.contains("Exited with code 4"), "Run again ran the shown text")
        XCTAssertFalse(terminalShows(app, "edited-run"))
    }

    @MainActor
    func testStopButton() throws {
        let app = try runTab()
        addCommand(app, label: "Sleep", command: "echo sleeping; sleep 60", target: "code.run.editor.target.device")
        tap(app, "code.run.start")
        let stop = element(app, "code.run.stop")
        XCTAssertTrue(stop.waitForExistence(timeout: 30))
        XCTAssertEqual(stop.label, "Stop")
        XCTAssertTrue(waitUntil(timeout: 20) { self.terminalShows(app, "sleeping") })
        shot(app, "ios-run-stop")
        stop.tap()
        let exit = element(app, "code.run.exit")
        XCTAssertTrue(exit.waitForExistence(timeout: 10), "Stop ends it")
        XCTAssertTrue(element(app, "code.run.again").exists)
        shot(app, "ios-run-stopped")
    }

    @MainActor
    func testSuggestionsAddCommand() throws {
        let server = try server()
        let app = try runTab(server: server, extra: ["-codeRunSuggestFiles", "YES"])
        let chips = app.descendants(matching: .any)
            .matching(NSPredicate(format: "identifier BEGINSWITH 'code.run.suggestion.' AND NOT identifier ENDSWITH '.reason'"))
        XCTAssertTrue(chips.firstMatch.waitForExistence(timeout: 20), "suggestions from the project's files")
        XCTAssertTrue(waitUntil(timeout: 10) { chips.count == 4 }, "cargo, two npm scripts and gradle: \(chips.count)")
        shot(app, "ios-run-suggestions")
        // The build-machine one (this device lacks cargo and npm, so theirs are off with the reason).
        let gradle = chips.matching(NSPredicate(format: "label CONTAINS 'Gradle'")).firstMatch
        XCTAssertTrue(gradle.exists && gradle.isEnabled)
        let disabled = chips.matching(NSPredicate(format: "label CONTAINS 'npm'")).firstMatch
        if !disabled.isEnabled { XCTAssertTrue(element(app, disabled.identifier + ".reason").exists, "a disabled chip says why") }
        gradle.tap()
        let command = app.textFields["code.run.editor.command"]
        XCTAssertTrue(command.waitForExistence(timeout: 10), "the editor opens filled in; nothing ran")
        XCTAssertFalse(element(app, "code.run.terminal").exists, "no run started")
        XCTAssertEqual(command.value as? String, "./gradlew test")
        XCTAssertTrue(element(app, "code.run.editor.target.Test Mac").isSelected, "a machine suggestion targets the machine")
        // Editable before saving.
        replace(app, app.textFields["code.run.editor.label"], with: "Checked")
        shot(app, "ios-run-suggestion-editor")
        tap(app, "code.run.editor.save")
        XCTAssertTrue(element(app, "code.run.command.0").waitForExistence(timeout: 10))
        XCTAssertTrue(element(app, "code.run.command.0").label.contains("Checked"))
        XCTAssertTrue(waitUntil(timeout: 10) { chips.count == 3 }, "the saved suggestion is hidden")
        XCTAssertFalse(element(app, "code.run.terminal").exists, "still nothing ran")
    }

    @MainActor
    func testRunSavedCommandOnMachine() throws {
        let server = try server()
        let app = try runTab(server: server)
        addCommand(app, label: "Remote", command: "printf 'alpha\\nbeta\\n'; sleep 2; exit 3", target: "code.run.editor.target.Test Mac")
        tap(app, "code.run.command.0")
        let target = element(app, "code.run.target")
        XCTAssertTrue(target.label.contains("Test Mac"), target.label)
        XCTAssertTrue(element(app, "code.run.machineNote").exists, "the machine is named before the tap")
        tap(app, "code.run.start")
        shot(app, "ios-run-remote-syncing", wait: 0)
        let status = element(app, "code.run.status")
        XCTAssertTrue(waitUntil(timeout: 30) { status.exists && status.label.contains("Running on Test Mac") }, status.label)
        shot(app, "ios-run-remote-running")
        let exit = element(app, "code.run.exit")
        XCTAssertTrue(exit.waitForExistence(timeout: 30))
        XCTAssertTrue(exit.label.contains("Exited with code 3"), exit.label)
        let shownTarget = element(app, "code.run.output.target").label
        XCTAssertTrue(shownTarget.contains("Test Mac") && shownTarget.contains("me@127.0.0.1:\(server.port)"), shownTarget)
        XCTAssertTrue(waitUntil(timeout: 10) { self.terminalShows(app, "alpha") && self.terminalShows(app, "beta") },
                      "the machine's output shows")
        shot(app, "ios-run-remote-finished")
    }

    @MainActor
    func testHostKeyChangedBlocksRun() throws {
        let server = try server()
        let app = try runTab(server: server)
        addCommand(app, label: "Remote", command: "echo should-not-run", target: "code.run.editor.target.Test Mac")
        try control("switch")
        tap(app, "code.run.start")
        let notice = element(app, "code.run.notice.hostKeyChanged")
        XCTAssertTrue(notice.waitForExistence(timeout: 30), "the changed key stops the run")
        XCTAssertFalse(terminalShows(app, "should-not-run"), "nothing ran")
        shot(app, "ios-run-host-key")
        tap(app, "code.run.openMachines")
        XCTAssertTrue(element(app, "code.machines.list").waitForExistence(timeout: 10), "Settings › Build machines opens")
        XCTAssertFalse(element(app, "code.machines.trust").exists, "nothing is trusted from a run")
        shot(app, "ios-run-host-key-machines")
        try control("reset")
    }

    /// Stops the test server mid-run: run this test in its own invocation.
    @MainActor
    func testConnectionLostEndsRunWithNotice() throws {
        let server = try server()
        let app = try runTab(server: server)
        addCommand(app, label: "Long", command: "echo started; sleep 60", target: "code.run.editor.target.Test Mac")
        tap(app, "code.run.start")
        XCTAssertTrue(waitUntil(timeout: 30) { self.terminalShows(app, "started") })
        try control("stop")
        let notice = element(app, "code.run.notice.connectionLost")
        XCTAssertTrue(notice.waitForExistence(timeout: 60), "the dropped connection ends the run")
        XCTAssertTrue(notice.label.contains("Connection to Test Mac was lost. The command may still be running there."), notice.label)
        XCTAssertTrue(element(app, "code.run.again").exists, "Run again")
        XCTAssertTrue(terminalShows(app, "started"), "the output so far stays")
        shot(app, "ios-run-connection-lost")
    }

    @MainActor
    func testProjectOutsideTheRuntimeHasNoLocalRuns() throws {
        let app = try runTab(shared: false)
        XCTAssertTrue(element(app, "code.run.noLocal").waitForExistence(timeout: 15))
        tap(app, "code.run.add")
        let device = element(app, "code.run.editor.target.device")
        XCTAssertTrue(device.waitForExistence(timeout: 10))
        XCTAssertFalse(device.isEnabled, "this device is off for a project outside the runtime")
        shot(app, "ios-run-no-local")
        tap(app, "code.run.editor.close")
    }

    @MainActor
    func testDuoSideRail() throws {
        let app = try runTab()
        XCTAssertTrue(element(app, "code.run.empty").waitForExistence(timeout: 15))
        let window = app.windows.firstMatch.frame
        let rail = element(app, "code.workspace.close").frame
        guard rail.midX > window.midX else { throw XCTSkip("no side rail on this simulator") }
        for id in ["code.run.add", "code.run.openTerminal"] {
            let frame = element(app, id).frame
            XCTAssertEqual(frame.midX, rail.midX, accuracy: 12, "\(id) is in the rail: \(frame)")
            XCTAssertGreaterThan(frame.minY, rail.minY, "\(id) is under the workspace's actions")
        }
        shot(app, "ios-run-duo-rail")
        tap(app, "code.run.add")
        let close = element(app, "code.run.editor.close")
        XCTAssertTrue(close.waitForExistence(timeout: 10))
        XCTAssertGreaterThan(close.frame.midX, window.midX, "the editor's ✕ is in the rail")
        tap(app, "code.run.editor.close")
    }

    // MARK: Helpers

    @MainActor
    private func runTab(shared: Bool = true, server: Server? = nil, extra: [String] = []) throws -> XCUIApplication {
        let app = XCUIApplication()
        let name = "run-" + UUID().uuidString.prefix(6).lowercased()
        var arguments = ["-AppleLanguages", "(en)", "-AppleLocale", "en_US", "-launchScreen", "3",
                         "-permissionWelcomeCompletedV2", "YES", "-cloudSync.v2.enabled", "NO",
                         "-codeTestFolder", UUID().uuidString, "-codeTestSeed", name]
        if shared { arguments += ["-codeTestSharedLibrary", "YES"] }
        if let server {
            arguments += ["-codeTestDeviceSeed", server.deviceSeed, "-codeRunMachine", "\(server.port),\(server.fingerprintA)"]
        }
        app.launchArguments += arguments + extra
        app.launch()
        let production = app.buttons["home.production"]
        XCTAssertTrue(production.waitForExistence(timeout: 30))
        production.tap()
        tap(app, "production.tab.code")
        tap(app, "code.project.\(name)", timeout: 30)
        XCTAssertTrue(app.staticTexts["code.workspace.title"].waitForExistence(timeout: 20))
        tap(app, "code.tab.run")
        XCTAssertTrue(element(app, "code.run.tab").waitForExistence(timeout: 15))
        return app
    }

    @MainActor
    private func addCommand(_ app: XCUIApplication, label: String, command: String, target: String, shotName: String? = nil) {
        tap(app, "code.run.add")
        // The target first, before a keyboard covers the rows; Save stays above the keyboard.
        tap(app, target)
        replace(app, app.textFields["code.run.editor.label"], with: label)
        replace(app, app.textFields["code.run.editor.command"], with: command)
        if let shotName { shot(app, shotName) }
        tap(app, "code.run.editor.save")
        XCTAssertTrue(element(app, "code.run.editor.save").waitForNonExistence(timeout: 10))
    }

    /// Whether the run's terminal (the shared terminal view's text view) shows `text`. Matched in one query: the terminal
    /// also holds the keyboard's input view while a command runs, and the tree changes as a run ends.
    @MainActor
    private func terminalShows(_ app: XCUIApplication, _ text: String) -> Bool {
        let terminal = element(app, "code.run.terminal")
        guard terminal.exists else { return false }
        return terminal.descendants(matching: .textView).matching(NSPredicate(format: "value CONTAINS %@", text)).firstMatch.exists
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
    private func reveal(_ app: XCUIApplication, _ target: XCUIElement, tries: Int = 6) -> Bool {
        let list = app.scrollViews.containing(.any, identifier: target.identifier).firstMatch
        for attempt in 0..<(tries * 2) {
            if target.exists && target.isHittable { return true }
            let scroll = list.exists ? list : app.windows.firstMatch
            let from = scroll.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: attempt < tries ? 0.7 : 0.3))
            let to = scroll.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: attempt < tries ? 0.3 : 0.7))
            from.press(forDuration: 0.05, thenDragTo: to)
            Thread.sleep(forTimeInterval: 0.4)
        }
        return target.exists && target.isHittable
    }

    @MainActor
    private func shot(_ app: XCUIApplication, _ name: String, wait: TimeInterval = 1) {
        Thread.sleep(forTimeInterval: wait)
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
        if !target.isHittable { _ = reveal(app, target) }
        target.tap()
    }
}
