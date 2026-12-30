import Darwin
import XCTest

/// Phase 5 iOS-A: the language-server chip, sheet and start card, and the device's fallback, in the app. The build
/// machine is the loopback test machine `scripts/tests/code_ssh_test_server.sh` starts on the Mac, run with
/// `CODE_SSH_LSP=1`: its "language server" is the engine's scripted fake under Pyright's program name, and its
/// `<state>/lsp.json` names the folder where a test swaps the script (`lsp-script.json`) or the login profile
/// (`.profile`). The machine is saved and trusted for the test as "Test Mac" (`-codeRunMachine`); the project holds a
/// Python file (`-codeServerSeed YES`). No test leaves the Mac. Screenshots go to `$CODE_GATE_SHOTS` when set.
/// Android twin: androidTest code/CodeServerTest.kt.
final class CodeServerUITests: XCTestCase {
    private struct Server: Decodable {
        let port: Int
        let fingerprintA: String
        let deviceSeed: String
    }

    private struct Machine: Decodable {
        let home: String
        let fixtures: String
    }

    private var serverFolder: URL? {
        ProcessInfo.processInfo.environment["CODE_SSH_SERVER"].map { URL(fileURLWithPath: $0, isDirectory: true) }
    }

    private func server() throws -> Server {
        let folder = try XCTUnwrap(serverFolder, "run through scripts/tests/code_ssh_test_server.sh with CODE_SSH_LSP=1")
        return try JSONDecoder().decode(Server.self, from: Data(contentsOf: folder.appendingPathComponent("server.json")))
    }

    private func machine() throws -> Machine {
        let folder = try XCTUnwrap(serverFolder)
        return try JSONDecoder().decode(Machine.self, from: Data(contentsOf: folder.appendingPathComponent("lsp.json")))
    }

    private var home: URL { URL(fileURLWithPath: (try? machine().home) ?? "/nonexistent", isDirectory: true) }

    /// The machine's login PATH (its `.profile`).
    private func profile(_ path: String) throws {
        try Data("PATH=\"\(path)\"\nexport PATH\n".utf8).write(to: home.appendingPathComponent(".profile"))
    }

    /// The fake server's script, from the shared fixtures.
    private func script(_ name: String) throws {
        let fixtures = URL(fileURLWithPath: try machine().fixtures, isDirectory: true)
        let target = home.appendingPathComponent("lsp-script.json")
        try? FileManager.default.removeItem(at: target)
        try FileManager.default.copyItem(at: fixtures.appendingPathComponent(name), to: target)
    }

    /// The process ids of the server's starts.
    private func runs() -> [Int32] {
        guard let text = try? String(contentsOf: home.appendingPathComponent("lsp-runs"), encoding: .utf8) else { return [] }
        return text.split(separator: "\n").compactMap { Int32($0.trimmingCharacters(in: .whitespaces)) }
    }

    private var cleanPath: String { "$HOME/tools:/usr/bin:/bin:/usr/sbin:/sbin" }

    override func setUpWithError() throws {
        continueAfterFailure = false
        guard serverFolder != nil else { return }
        try profile(cleanPath)
        try script("basic.json")
        try? FileManager.default.removeItem(at: home.appendingPathComponent("lsp-runs"))
    }

    // MARK: Tests

    /// The sheet opens from the chip; choosing a machine starts nothing; Start on this machine… shows the card, whose
    /// Start (after the whole command was on screen) starts the server; Stop stops it. Every step is a touch.
    @MainActor
    func testServerSheetByTouchOnly() throws {
        let app = try editor(server: try server())
        let chip = element(app, "code.status.server")
        XCTAssertTrue(chip.waitForExistence(timeout: 20))
        XCTAssertTrue(chip.label.contains("Pyright"), chip.label)
        XCTAssertTrue(chip.label.contains("Not set up"), chip.label)
        shot(app, "ios-server-editor-chip")
        chip.tap()
        XCTAssertTrue(element(app, "code.server.sheet").waitForExistence(timeout: 10) || element(app, "code.server.name").waitForExistence(timeout: 5))
        XCTAssertTrue(element(app, "code.server.fallback").exists, "the fallback is named")
        shot(app, "ios-server-sheet-none")
        tap(app, "code.server.machine.0")
        XCTAssertTrue(waitUntil(timeout: 5) { self.element(app, "code.server.state").label.contains("Not started") })
        XCTAssertFalse(element(app, "code.server.card").exists, "choosing a machine shows no card and starts nothing")
        Thread.sleep(forTimeInterval: 1)
        XCTAssertEqual(runs().count, 0)
        tap(app, "code.server.setUp")
        let start = element(app, "code.server.card.start")
        XCTAssertTrue(start.waitForExistence(timeout: 30), "the plan is shown")
        XCTAssertTrue(element(app, "code.server.card.command").label.contains("exec"), "the whole command")
        XCTAssertTrue(element(app, "code.server.card.mirror").exists)
        XCTAssertTrue(element(app, "code.server.card.destination").label.contains("me@127.0.0.1"))
        XCTAssertEqual(runs().count, 0, "planning runs no server")
        reveal(app, start)
        XCTAssertTrue(waitUntil(timeout: 5) { start.isEnabled }, "on once read and armed")
        start.tap()
        let state = element(app, "code.server.state")
        XCTAssertTrue(waitUntil(timeout: 60) { state.label.contains("Ready") }, state.label)
        XCTAssertEqual(runs().count, 1)
        shot(app, "ios-server-sheet-ready")
        tap(app, "code.server.log")
        XCTAssertTrue(element(app, "code.server.log.copy").waitForExistence(timeout: 10), "the log, with Copy")
        tap(app, "code.server.stop")
        XCTAssertTrue(waitUntil(timeout: 10) { state.label.contains("Stopped") }, state.label)
        XCTAssertTrue(element(app, "code.server.stopReason").label.contains("You stopped it"))
    }

    /// A long command (a long login PATH): Start stays off until the command's end has been on screen; a double tap
    /// starts the server once.
    @MainActor
    func testStartDisabledUntilWholeCommandShownAndDoubleTapStartsOnce() throws {
        let long = (0..<36).map { "/opt/senko-test/tools-folder-number-\($0)/bin" }.joined(separator: ":")
        try profile(cleanPath + ":" + long)
        let app = try editor(server: try server())
        openSheet(app)
        tap(app, "code.server.machine.0")
        tap(app, "code.server.setUp")
        let start = element(app, "code.server.card.start")
        XCTAssertTrue(start.waitForExistence(timeout: 30))
        Thread.sleep(forTimeInterval: 2)
        shot(app, "ios-server-start-card-long")
        XCTAssertFalse(start.isEnabled, "off while the command's end hasn't been on screen")
        XCTAssertTrue(element(app, "code.server.card.more").exists, "it says to read all of it")
        reveal(app, start)
        XCTAssertTrue(waitUntil(timeout: 5) { start.isEnabled })
        shot(app, "ios-server-start-card-read")
        start.doubleTap()
        // A started card goes from the sheet; one still there takes a third tap, which must do nothing either.
        if start.exists && start.isHittable { start.tap() }
        let state = element(app, "code.server.state")
        XCTAssertTrue(waitUntil(timeout: 60) { state.label.contains("Ready") }, state.label)
        Thread.sleep(forTimeInterval: 2)
        XCTAssertEqual(runs().count, 1, "one start for every tap")
        XCTAssertFalse(element(app, "code.server.card.refused.starting").exists)
    }

    /// A short command that fits on screen, with no swipe at all: Start comes on by itself once the command's end has
    /// been on screen (and the wait after layout passed), whichever marker reported first.
    @MainActor
    func testShortCommandEnablesStartWithoutScrolling() throws {
        let app = try editor(server: try server(), extra: ["-codeCardArmDelay", "3"])
        openSheet(app)
        tap(app, "code.server.machine.0")
        tap(app, "code.server.setUp")
        let start = element(app, "code.server.card.start")
        XCTAssertTrue(start.waitForExistence(timeout: 30))
        XCTAssertFalse(start.isEnabled, "off while the card's first wait runs")
        let command = element(app, "code.server.card.command")
        let done = element(app, "code.server.done")
        XCTAssertTrue(command.exists && done.exists)
        XCTAssertLessThan(command.frame.maxY, done.frame.minY, "the whole command is on screen above the footer")
        // Never on while the command's end is below the footer; on by itself once it is on screen and armed.
        var enabledAt: CGFloat?
        _ = waitUntil(timeout: 10) {
            if start.isEnabled { enabledAt = command.frame.maxY; return true }
            return false
        }
        let at = try XCTUnwrap(enabledAt, "on without any scrolling")
        XCTAssertLessThan(at, done.frame.minY)
        shot(app, "ios-server-start-card-short")
        XCTAssertEqual(runs().count, 0, "nothing ran before the tap")
    }

    /// A login PATH with an empty entry: the plan is refused and the card says which kind of entry, and where to fix it.
    @MainActor
    func testRefusedStartExplainsBadPath() throws {
        try profile(":" + cleanPath)
        let app = try editor(server: try server())
        openSheet(app)
        tap(app, "code.server.machine.0")
        tap(app, "code.server.setUp")
        let refused = element(app, "code.server.card.refused.badPath")
        XCTAssertTrue(refused.waitForExistence(timeout: 30))
        XCTAssertTrue(refused.label.contains("empty entry"), refused.label)
        XCTAssertTrue(refused.label.contains("shell profile"), refused.label)
        XCTAssertTrue(element(app, "code.server.card.checkAgain").exists, "an icon and label action: Check again")
        XCTAssertFalse(element(app, "code.server.card.start").exists, "nothing to start")
        shot(app, "ios-server-refused-badpath")
        XCTAssertEqual(runs().count, 0)
        // Fixed on the machine: Check again (the person's tap) plans again.
        try profile(cleanPath)
        tap(app, "code.server.card.checkAgain")
        XCTAssertTrue(element(app, "code.server.card.start").waitForExistence(timeout: 30), "planned again by the tap")
        XCTAssertEqual(runs().count, 0, "and nothing started")
    }

    /// A server that exits at once: relaunched up to the limit, then the chip says Stopped, the sheet offers the log and
    /// a new start, and typing still reaches the file.
    @MainActor
    func testCrashLoopShowsStoppedChip() throws {
        try script("crash-on-start.json")
        let app = try editor(server: try server())
        openSheet(app)
        tap(app, "code.server.machine.0")
        tap(app, "code.server.setUp")
        let start = element(app, "code.server.card.start")
        XCTAssertTrue(start.waitForExistence(timeout: 30))
        reveal(app, start)
        XCTAssertTrue(waitUntil(timeout: 5) { start.isEnabled })
        start.tap()
        let state = element(app, "code.server.state")
        XCTAssertTrue(waitUntil(timeout: 90) { state.label.contains("Stopped") }, state.label)
        XCTAssertTrue(element(app, "code.server.stopReason").label.contains("kept crashing"), element(app, "code.server.stopReason").label)
        XCTAssertEqual(runs().count, 4, "the first start and three relaunches, then no more")
        XCTAssertTrue(element(app, "code.server.log").exists)
        XCTAssertTrue(element(app, "code.server.startAgain").exists, "a new start is a new tap")
        tap(app, "code.server.done")
        let chip = element(app, "code.status.server")
        XCTAssertTrue(chip.waitForExistence(timeout: 10))
        XCTAssertTrue(chip.label.contains("Stopped"), chip.label)
        let text = element(app, "code.editor.text")
        text.tap()
        app.typeText("zz")
        XCTAssertTrue(waitUntil(timeout: 10) { ((text.value as? String) ?? "").contains("zz") }, "typing still updates the buffer")
        Thread.sleep(forTimeInterval: 2)
        XCTAssertEqual(runs().count, 4)
    }

    /// No machine: typing identifier characters lists the open buffers' words under the caret; a tap puts one in.
    @MainActor
    func testNoServerUsesWordCompletion() throws {
        let app = try editor(server: nil)
        let chip = element(app, "code.status.server")
        XCTAssertTrue(chip.waitForExistence(timeout: 20))
        let text = element(app, "code.editor.text")
        // Under the last line: the caret goes to the file's end, wherever the editor's middle is.
        text.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.9)).tap()
        app.typeText("\npri")
        let words = element(app, "code.completion.words")
        let shown = words.waitForExistence(timeout: 10)
        if !shown { shot(app, "ios-server-word-completion-missing", wait: 0) }
        XCTAssertTrue(shown, "words without a server")
        let rows = app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH 'code.completion.word.'"))
        XCTAssertTrue(waitUntil(timeout: 5) { rows.count > 0 })
        let pick = rows.matching(NSPredicate(format: "label CONTAINS 'print_value'")).firstMatch
        XCTAssertTrue(pick.exists, "print_value from this file")
        shot(app, "ios-server-word-completion")
        pick.tap()
        XCTAssertTrue(waitUntil(timeout: 10) { ((text.value as? String) ?? "").contains("print_value\n") || ((text.value as? String) ?? "").hasSuffix("print_value") })
        XCTAssertFalse(words.exists)
    }

    /// No machine: the outline comes from the file's grammar on the device; a row moves the caret there.
    @MainActor
    func testOutlineWithoutServer() throws {
        let app = try editor(server: nil)
        openSheet(app)
        tap(app, "code.server.outline")
        let rows = element(app, "code.outline.rows")
        XCTAssertTrue(rows.waitForExistence(timeout: 15))
        let shape = app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH 'code.outline.row.' AND label CONTAINS 'Shape'")).firstMatch
        XCTAssertTrue(shape.exists)
        XCTAssertTrue(app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH 'code.outline.row.' AND label CONTAINS 'printer'")).firstMatch.exists)
        shot(app, "ios-server-outline")
        tap(app, "code.outline.row.3")
        XCTAssertTrue(rows.waitForNonExistence(timeout: 10))
    }

    /// Closing the project stops its server on the machine; reopening it starts nothing until a new tap.
    @MainActor
    func testProjectCloseStopsServerAndReopenAsksAgain() throws {
        let app = try editor(server: try server())
        openSheet(app)
        tap(app, "code.server.machine.0")
        tap(app, "code.server.setUp")
        let start = element(app, "code.server.card.start")
        XCTAssertTrue(start.waitForExistence(timeout: 30))
        reveal(app, start)
        XCTAssertTrue(waitUntil(timeout: 5) { start.isEnabled })
        start.tap()
        XCTAssertTrue(waitUntil(timeout: 60) { self.element(app, "code.server.state").label.contains("Ready") })
        let pid = try XCTUnwrap(runs().first)
        XCTAssertEqual(kill(pid, 0), 0, "the server runs")
        tap(app, "code.server.done")
        tap(app, "code.workspace.close")
        XCTAssertTrue(waitUntil(timeout: 15) { kill(pid, 0) != 0 }, "the project's close ended the server")
        // Reopened: the chosen machine is remembered, the server is not started.
        tap(app, "code.project.\(projectName)", timeout: 30)
        tap(app, "code.tab.code")
        let chip = element(app, "code.status.server")
        XCTAssertTrue(chip.waitForExistence(timeout: 20))
        XCTAssertTrue(waitUntil(timeout: 5) { chip.label.contains("Not started") }, chip.label)
        Thread.sleep(forTimeInterval: 2)
        XCTAssertEqual(runs().count, 1, "nothing starts on open")
    }

    // MARK: Helpers

    private var projectName = ""

    @MainActor
    private func editor(server: Server?, extra: [String] = []) throws -> XCUIApplication {
        let app = XCUIApplication()
        projectName = "lsp-" + UUID().uuidString.prefix(6).lowercased()
        var arguments = ["-AppleLanguages", "(en)", "-AppleLocale", "en_US", "-launchScreen", "3",
                         "-permissionWelcomeCompletedV2", "YES", "-cloudSync.v2.enabled", "NO",
                         "-codeTestFolder", UUID().uuidString, "-codeTestSeed", projectName, "-codeServerSeed", "YES"]
        if let server {
            arguments += ["-codeTestDeviceSeed", server.deviceSeed, "-codeRunMachine", "\(server.port),\(server.fingerprintA)"]
        }
        app.launchArguments += arguments + extra
        app.launch()
        let production = app.buttons["home.production"]
        XCTAssertTrue(production.waitForExistence(timeout: 30))
        production.tap()
        tap(app, "production.tab.code")
        tap(app, "code.project.\(projectName)", timeout: 30)
        XCTAssertTrue(app.buttons["code.workspace.title"].waitForExistence(timeout: 20))
        tap(app, "code.tab.code")
        return app
    }

    @MainActor
    private func openSheet(_ app: XCUIApplication) {
        let chip = element(app, "code.status.server")
        XCTAssertTrue(chip.waitForExistence(timeout: 20))
        chip.tap()
        XCTAssertTrue(element(app, "code.server.done").waitForExistence(timeout: 10))
    }

    @MainActor
    private func reveal(_ app: XCUIApplication, _ target: XCUIElement, tries: Int = 10) {
        for _ in 0..<tries {
            if target.exists && target.isHittable { break }
            let window = app.windows.firstMatch
            window.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.75))
                .press(forDuration: 0.05, thenDragTo: window.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.3)))
            Thread.sleep(forTimeInterval: 0.4)
        }
        // One more swipe, so the command's end has certainly been on screen.
        let window = app.windows.firstMatch
        window.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.75))
            .press(forDuration: 0.05, thenDragTo: window.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.45)))
        Thread.sleep(forTimeInterval: 1.2)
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
        if !target.isHittable { reveal(app, target, tries: 6) }
        target.tap()
    }
}
