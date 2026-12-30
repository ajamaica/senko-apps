import XCTest

/// Phase 5 iOS-B: completion, signature help, diagnostics, Problems, the chip for Senko and hover from a running server,
/// in the app. The build machine is the loopback test machine `scripts/tests/code_ssh_test_server.sh` starts on the Mac
/// with `CODE_SSH_LSP=1`; its server plays `src/shared/code/lsp-fixtures/intelligence.json` on the seeded app.py
/// (`-codeServerSeed YES`). The server is started the only way there is: the person's taps on the chip's sheet and its
/// start card. No test leaves the Mac. Screenshots go to `$CODE_GATE_SHOTS` when set. Android twin: androidTest
/// code/CodeIntelligenceTest.kt.
final class CodeIntelligenceUITests: XCTestCase {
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

    override func setUpWithError() throws {
        continueAfterFailure = false
        guard serverFolder != nil else { return }
        let home = URL(fileURLWithPath: try machine().home, isDirectory: true)
        try Data("PATH=\"$HOME/tools:/usr/bin:/bin:/usr/sbin:/sbin\"\nexport PATH\n".utf8).write(to: home.appendingPathComponent(".profile"))
        let target = home.appendingPathComponent("lsp-script.json")
        try? FileManager.default.removeItem(at: target)
        try FileManager.default.copyItem(at: URL(fileURLWithPath: try machine().fixtures).appendingPathComponent("intelligence.json"), to: target)
    }

    // MARK: Completion and signature help

    /// Typing an identifier lists the server's items with their detail lines; a tap puts one in.
    @MainActor
    func testServerCompletionShowsDetailAndAccepts() throws {
        let app = try running()
        let text = element(app, "code.editor.text")
        text.tap()
        caretToEnd(app)
        app.typeText("pri")
        let popup = element(app, "code.completion.popup")
        XCTAssertTrue(popup.waitForExistence(timeout: 15), "the server's list")
        XCTAssertTrue(element(app, "code.completion.detail.0").waitForExistence(timeout: 5), "with a detail line")
        XCTAssertTrue(element(app, "code.completion.item.0").label.contains("print_value"), element(app, "code.completion.item.0").label)
        XCTAssertFalse(element(app, "code.completion.words").exists, "not the device's words beside it")
        shot(app, "ios-intel-completion")
        element(app, "code.completion.item.0").tap()
        XCTAssertTrue(waitUntil(timeout: 10) { ((text.value as? String) ?? "").contains("print_value") || !popup.exists })
        XCTAssertFalse(popup.exists)
    }

    /// `(` shows the signature, its first parameter bold; `)` hides it.
    @MainActor
    func testSignatureHelpBanner() throws {
        let app = try running()
        element(app, "code.editor.text").tap()
        caretToEnd(app)
        app.typeText("print_value(")
        let banner = element(app, "code.signature.banner")
        XCTAssertTrue(banner.waitForExistence(timeout: 15), "signature help on (")
        XCTAssertTrue(banner.label.contains("print_value(value, sep=' ')"), banner.label)
        XCTAssertEqual(banner.value as? String, "value", "the active parameter")
        shot(app, "ios-intel-signature")
        app.typeText("1)")
        XCTAssertTrue(banner.waitForNonExistence(timeout: 10), "hidden on )")
    }

    // MARK: Diagnostics

    /// The server's diagnostics: counts in the status line; an inserted line moves them with the text (Problems says
    /// the new line).
    @MainActor
    func testUnderlinesFollowEdits() throws {
        let app = try running()
        let counts = element(app, "code.status.problems")
        XCTAssertTrue(counts.waitForExistence(timeout: 20), "the counts")
        shot(app, "ios-intel-underlines")
        counts.tap()
        XCTAssertTrue(element(app, "code.problems.row.0").waitForExistence(timeout: 10))
        XCTAssertTrue(element(app, "code.problems.row.0").label.contains("Ln 11"), element(app, "code.problems.row.0").label)
        tap(app, "code.problems.close")
        // A line above everything: the engine moves the diagnostics; the editor reads them again.
        element(app, "code.editor.text").tap()
        caretToStart(app)
        app.typeText("\n")
        tap(app, "code.keys.hideKeyboard")
        XCTAssertTrue(counts.waitForExistence(timeout: 5))
        counts.tap()
        let row = element(app, "code.problems.row.0")
        XCTAssertTrue(row.waitForExistence(timeout: 10))
        XCTAssertTrue(waitUntil(timeout: 10) { row.label.contains("Ln 12") }, row.label)
    }

    @MainActor
    func testCountsInStatusBar() throws {
        let app = try running()
        let counts = element(app, "code.status.problems")
        XCTAssertTrue(counts.waitForExistence(timeout: 20))
        XCTAssertTrue(waitUntil(timeout: 10) { counts.label.contains("1 error") && counts.label.contains("1 warning") }, counts.label)
    }

    /// Problems: grouped by file, worst first; a tap shows the file at the problem.
    @MainActor
    func testProblemsListGroupsAndJumps() throws {
        let app = try running()
        let counts = element(app, "code.status.problems")
        XCTAssertTrue(counts.waitForExistence(timeout: 20))
        counts.tap()
        XCTAssertTrue(element(app, "code.problems.file.0").waitForExistence(timeout: 10))
        XCTAssertTrue(element(app, "code.problems.file.0").label.contains("app.py"))
        XCTAssertTrue(element(app, "code.problems.row.0").label.contains("Error"), element(app, "code.problems.row.0").label)
        XCTAssertTrue(element(app, "code.problems.row.1").label.contains("Warning"))
        XCTAssertTrue(element(app, "code.problems.row.2").label.contains("Hint"))
        shot(app, "ios-intel-problems")
        tap(app, "code.problems.row.0")
        XCTAssertTrue(element(app, "code.problems.list").waitForNonExistence(timeout: 10), "the sheet closes")
        // The status line steps aside while the keyboard is up.
        let hide = element(app, "code.keys.hideKeyboard")
        if hide.waitForExistence(timeout: 2) { hide.tap() }
        let status = element(app, "code.editor.status.caret")
        XCTAssertTrue(waitUntil(timeout: 10) { status.label.contains("Ln 11, Col 5") }, status.label)
    }

    /// "Ask Senko to fix" puts the problem on the conversation's chip and shows Senko.
    @MainActor
    func testAskSenkoAttachesDiagnosticChip() throws {
        let app = try running()
        let counts = element(app, "code.status.problems")
        XCTAssertTrue(counts.waitForExistence(timeout: 20))
        counts.tap()
        let row = element(app, "code.problems.row.0")
        XCTAssertTrue(row.waitForExistence(timeout: 10))
        row.swipeLeft()
        tap(app, "code.problems.ask.0")
        let chip = app.descendants(matching: .any).matching(NSPredicate(format: "identifier ENDSWITH '.chip'")).firstMatch
        XCTAssertTrue(chip.waitForExistence(timeout: 15), "the chip")
        XCTAssertTrue(chip.label.contains("Error on line 11") || app.staticTexts["Error on line 11"].exists, chip.label)
        shot(app, "ios-intel-chip")
    }

    // MARK: Hover

    /// The keyboard bar's Info key: the card at the caret, with the server's text and its code part.
    @MainActor
    func testHoverFromKeyboardBar() throws {
        let app = try running()
        element(app, "code.editor.text").tap()
        caretToEnd(app)
        app.typeText("print_value")
        let key = element(app, "code.keys.hover")
        XCTAssertTrue(key.waitForExistence(timeout: 10), "the Info key on the bar")
        key.tap()
        let card = element(app, "code.hover.card")
        XCTAssertTrue(card.waitForExistence(timeout: 15))
        XCTAssertTrue(element(app, "code.hover.part.1").waitForExistence(timeout: 15), "the code part")
        XCTAssertTrue(element(app, "code.hover.part.1").label.contains("def print_value(value) -> None"))
        shot(app, "ios-intel-hover")
        tap(app, "code.hover.close")
        XCTAssertTrue(card.waitForNonExistence(timeout: 5))
    }

    /// The hover's text is plain: its Markdown link and HTML are their text, and tapping them opens nothing.
    @MainActor
    func testHoverTextIsPlainAndNothingActs() throws {
        let app = try running()
        element(app, "code.editor.text").tap()
        caretToEnd(app)
        app.typeText("print_value")
        tap(app, "code.keys.hover")
        let part = element(app, "code.hover.part.0")
        XCTAssertTrue(part.waitForExistence(timeout: 15))
        XCTAssertTrue(part.label.contains("[the docs](https://example.com/docs)"), part.label)
        XCTAssertTrue(part.label.contains("<img src=x onerror=alert(1)>"), part.label)
        XCTAssertTrue(part.label.contains("**one value**"), "no Markdown")
        XCTAssertEqual(app.links.count, 0, "no link anywhere")
        part.tap()
        Thread.sleep(forTimeInterval: 2)
        XCTAssertEqual(app.state, .runningForeground, "nothing opened")
        XCTAssertNotEqual(XCUIApplication(bundleIdentifier: "com.apple.mobilesafari").state, .runningForeground)
    }

    // MARK: Helpers

    /// The app on the seeded app.py with the server started by the person's taps (chip → machine → Start on this
    /// machine… → read the card → Start) and Ready.
    @MainActor
    private func running() throws -> XCUIApplication {
        let server = try server()
        let app = XCUIApplication()
        let name = "lsp-" + UUID().uuidString.prefix(6).lowercased()
        app.launchArguments += ["-AppleLanguages", "(en)", "-AppleLocale", "en_US", "-launchScreen", "3",
                                "-permissionWelcomeCompletedV2", "YES", "-cloudSync.v2.enabled", "NO", "-officeHardwareKeyboard", "NO",
                                "-codeTestFolder", UUID().uuidString, "-codeTestSeed", name, "-codeServerSeed", "YES",
                                "-codeTestDeviceSeed", server.deviceSeed, "-codeRunMachine", "\(server.port),\(server.fingerprintA)"]
        app.launch()
        let production = app.buttons["home.production"]
        XCTAssertTrue(production.waitForExistence(timeout: 30))
        production.tap()
        tap(app, "production.tab.code")
        tap(app, "code.project.\(name)", timeout: 30)
        XCTAssertTrue(app.buttons["code.workspace.title"].waitForExistence(timeout: 20))
        tap(app, "code.tab.code")
        let chip = element(app, "code.status.server")
        XCTAssertTrue(chip.waitForExistence(timeout: 20))
        chip.tap()
        tap(app, "code.server.machine.0")
        tap(app, "code.server.setUp")
        let start = element(app, "code.server.card.start")
        XCTAssertTrue(start.waitForExistence(timeout: 30), "the plan is shown")
        reveal(app, start)
        XCTAssertTrue(waitUntil(timeout: 8) { start.isEnabled }, "on once read and armed")
        start.tap()
        let state = element(app, "code.server.state")
        XCTAssertTrue(waitUntil(timeout: 60) { state.label.contains("Ready") }, state.label)
        tap(app, "code.server.done")
        XCTAssertTrue(element(app, "code.editor.text").waitForExistence(timeout: 10))
        return app
    }

    /// The caret on the file's last line (the seeded file ends with a line break: an empty last line), moved with the
    /// keyboard bar's arrows (the keyboard is up).
    @MainActor
    private func caretToEnd(_ app: XCUIApplication) {
        let down = element(app, "code.keys.down")
        XCTAssertTrue(down.waitForExistence(timeout: 10))
        // The status line steps aside while the keyboard is up: the editor's value is the caret's line, empty on the last one.
        for _ in 0..<12 { down.tap() }
        XCTAssertTrue(waitUntil { (self.element(app, "code.editor.text").value as? String) == "" }, "the last line")
    }

    /// The caret at the start of the file.
    @MainActor
    private func caretToStart(_ app: XCUIApplication) {
        let up = element(app, "code.keys.up"), left = element(app, "code.keys.left")
        XCTAssertTrue(up.waitForExistence(timeout: 10))
        // The status line steps aside while the keyboard is up: enough steps for any place in the seeded file.
        for _ in 0..<12 { up.tap() }
        for _ in 0..<20 { left.tap() }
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
