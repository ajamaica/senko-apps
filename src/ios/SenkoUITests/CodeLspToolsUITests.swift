import XCTest

/// Phase 5 Task 10a on screen: Senko's language-server question (the scripted chat calls `lsp_diagnostics` on the seeded
/// app.py, `-codeServerSeed YES`). While no server runs the call's row shows the server's start card, idle until the
/// person opens it; the person's taps (Show how it would start, read the whole command, Start) start it; asked again,
/// the row shows the lookup card with Senko's counts. The build machine is the loopback test machine
/// `scripts/tests/code_ssh_test_server.sh` starts with `CODE_SSH_LSP=1`, its server playing
/// `src/shared/code/lsp-fixtures/intelligence.json`. No test leaves the Mac. Screenshots go to `$CODE_GATE_SHOTS`.
/// Android twin: androidTest code/senko/CodeLspToolsTest.kt.
final class CodeLspToolsUITests: XCTestCase {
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

    override func setUpWithError() throws {
        continueAfterFailure = false
        let folder = try XCTUnwrap(serverFolder, "run through scripts/tests/code_ssh_test_server.sh with CODE_SSH_LSP=1")
        let machine = try JSONDecoder().decode(Machine.self, from: Data(contentsOf: folder.appendingPathComponent("lsp.json")))
        let home = URL(fileURLWithPath: machine.home, isDirectory: true)
        try Data("PATH=\"$HOME/tools:/usr/bin:/bin:/usr/sbin:/sbin\"\nexport PATH\n".utf8).write(to: home.appendingPathComponent(".profile"))
        let target = home.appendingPathComponent("lsp-script.json")
        try? FileManager.default.removeItem(at: target)
        try FileManager.default.copyItem(at: URL(fileURLWithPath: machine.fixtures).appendingPathComponent("intelligence.json"), to: target)
    }

    /// No server: the call's row shows the start card and nothing is asked of the machine; the person opens it, reads
    /// it and taps Start; asked again, Senko's question gets the server's answer (the lookup card's counts).
    @MainActor
    func testQuestionRaisesTheStartCardAndAnswersOnceStarted() throws {
        let folder = try XCTUnwrap(serverFolder)
        let server = try JSONDecoder().decode(Server.self, from: Data(contentsOf: folder.appendingPathComponent("server.json")))
        let app = XCUIApplication()
        let name = "lspt-" + UUID().uuidString.prefix(6).lowercased()
        app.launchArguments += ["-AppleLanguages", "(en)", "-AppleLocale", "en_US", "-launchScreen", "3",
                                "-permissionWelcomeCompletedV2", "YES", "-cloudSync.v2.enabled", "NO", "-codeAskFake", "YES",
                                "-codeTestFolder", UUID().uuidString, "-codeTestSeed", name, "-codeServerSeed", "YES",
                                "-codeTestDeviceSeed", server.deviceSeed, "-codeRunMachine", "\(server.port),\(server.fingerprintA)"]
        app.launch()
        let production = app.buttons["home.production"]
        XCTAssertTrue(production.waitForExistence(timeout: 30))
        production.tap()
        tap(app, "production.tab.code")
        tap(app, "code.project.\(name)", timeout: 30)
        XCTAssertTrue(app.staticTexts["code.workspace.title"].waitForExistence(timeout: 20))
        // The person chooses the machine for Python (choosing starts nothing) and closes the sheet.
        tap(app, "code.tab.code")
        tap(app, "code.status.server", timeout: 20)
        tap(app, "code.server.machine.0")
        tap(app, "code.server.done")

        tap(app, "code.tab.senko")
        send(app, "Check app.py for problems #lsp")
        let review = element(app, "code.server.card.review")
        XCTAssertTrue(review.waitForExistence(timeout: 30), "the start card on the call's row")
        XCTAssertTrue(scroll(app, to: element(app, "code.card.serverStart.why"), towardsEnd: false))
        XCTAssertFalse(element(app, "code.server.card.command").exists, "nothing asked of the machine yet")
        XCTAssertTrue(waitUntil(timeout: 20) { self.element(app, "code.senko.send").exists }, "the call answered without a tap")
        shot(app, "ios10-start-card")

        // The person opens it, reads the whole command top first, and starts it.
        _ = scroll(app, to: review, towardsEnd: true)
        review.tap()
        let start = element(app, "code.server.card.start")
        XCTAssertTrue(start.waitForExistence(timeout: 30), "the plan is shown")
        XCTAssertTrue(scroll(app, to: element(app, "code.server.card.title"), towardsEnd: false))
        XCTAssertTrue(scroll(app, to: start, towardsEnd: true))
        XCTAssertTrue(waitUntil(timeout: 10) { start.isEnabled }, "on once read and armed")
        start.tap()
        XCTAssertTrue(element(app, "code.server.card.started").waitForExistence(timeout: 60), "started by the tap")

        // Asked again: the server's answer, as Senko's counts.
        send(app, "Check it again #lsp")
        // (The card's own container has no element of its own in the tree; its lines carry ids.)
        let counts = element(app, "code.card.lookup.line.0")
        XCTAssertTrue(counts.waitForExistence(timeout: 60), "the lookup card")
        XCTAssertTrue(scroll(app, to: counts, towardsEnd: true))
        XCTAssertTrue(app.staticTexts["Check Problems"].exists, "its title")
        XCTAssertTrue(waitUntil(timeout: 10) { counts.label.contains("1 error") && counts.label.contains("1 warning") }, counts.label)
        shot(app, "ios10-tool-result")
    }

    /// The machine's key isn't trusted yet (`-codeRunMachine` given no fingerprint to pin): the conversation's card,
    /// opened by the person, is refused for the key and offers Check the key, which opens the host-key sheet with the
    /// fingerprint (fix round 1, I1: it used to do nothing there). Trust pins exactly the key shown; Check again then
    /// shows how the server would start.
    @MainActor
    func testUnknownKeyInTheConversationOpensTheKeySheet() throws {
        let folder = try XCTUnwrap(serverFolder)
        let server = try JSONDecoder().decode(Server.self, from: Data(contentsOf: folder.appendingPathComponent("server.json")))
        let app = XCUIApplication()
        let name = "lspk-" + UUID().uuidString.prefix(6).lowercased()
        app.launchArguments += ["-AppleLanguages", "(en)", "-AppleLocale", "en_US", "-launchScreen", "3",
                                "-permissionWelcomeCompletedV2", "YES", "-cloudSync.v2.enabled", "NO", "-codeAskFake", "YES",
                                "-codeTestFolder", UUID().uuidString, "-codeTestSeed", name, "-codeServerSeed", "YES",
                                "-codeTestDeviceSeed", server.deviceSeed, "-codeRunMachine", "\(server.port),none"]
        app.launch()
        let production = app.buttons["home.production"]
        XCTAssertTrue(production.waitForExistence(timeout: 30))
        production.tap()
        tap(app, "production.tab.code")
        tap(app, "code.project.\(name)", timeout: 30)
        XCTAssertTrue(app.staticTexts["code.workspace.title"].waitForExistence(timeout: 20))
        tap(app, "code.tab.code")
        tap(app, "code.status.server", timeout: 20)
        tap(app, "code.server.machine.0")
        tap(app, "code.server.done")
        tap(app, "code.tab.senko")
        send(app, "Check app.py for problems #lsp")
        let review = element(app, "code.server.card.review")
        XCTAssertTrue(review.waitForExistence(timeout: 30))
        _ = scroll(app, to: review, towardsEnd: true)
        review.tap()
        let checkKey = element(app, "code.server.card.checkKey")
        XCTAssertTrue(checkKey.waitForExistence(timeout: 30), "a key refusal offers Check the key")
        _ = scroll(app, to: checkKey, towardsEnd: true)
        checkKey.tap()
        let unknown = element(app, "code.machines.hostKey")
        let changed = element(app, "code.machines.hostKeyChanged")
        XCTAssertTrue(waitUntil(timeout: 15) { unknown.exists || changed.exists }, "the host-key sheet opens")
        XCTAssertTrue(element(app, "code.machines.hostKey.fingerprint").exists || changed.exists, "with the fingerprint")
        shot(app, "ios10-key-sheet")
        guard unknown.exists else { return }
        tap(app, "code.machines.trust")
        XCTAssertTrue(unknown.waitForNonExistence(timeout: 10))
        let checkAgain = element(app, "code.server.card.checkAgain")
        XCTAssertTrue(checkAgain.waitForExistence(timeout: 10), "Check again, the person's tap, plans anew")
        _ = scroll(app, to: checkAgain, towardsEnd: true)
        checkAgain.tap()
        XCTAssertTrue(element(app, "code.server.card.start").waitForExistence(timeout: 30), "the plan, now the key is trusted")
    }

    // MARK: Helpers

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

    /// Scrolls the transcript until `target` is hittable: towards the end (newer rows) or the start.
    @MainActor
    private func scroll(_ app: XCUIApplication, to target: XCUIElement, towardsEnd: Bool, tries: Int = 12) -> Bool {
        if app.keyboards.count > 0 { app.typeKey(XCUIKeyboardKey.escape, modifierFlags: []) }
        let transcript = element(app, "code.senko.transcript")
        for _ in 0..<tries {
            if target.exists && target.isHittable { return true }
            guard transcript.exists else { return false }
            let from = transcript.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: towardsEnd ? 0.7 : 0.35))
            let to = transcript.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: towardsEnd ? 0.4 : 0.65))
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
