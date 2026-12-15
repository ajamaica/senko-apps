import XCTest

/// Phase 4 Task 7a: Settings › Build machines in the app, against the loopback build machine
/// `scripts/tests/code_ssh_test_server.sh` starts on the Mac (the engine's example `code_ssh_test_server`, a russh server
/// on 127.0.0.1 that authorizes one test key): run the class through that script, which hands its state folder to the
/// tests as `CODE_SSH_SERVER`. The app runs with that test key (`-codeTestDeviceSeed`, DEBUG only, kept in memory: the
/// device's own Keychain item is never written) and a test store of its own (`-codeTestFolder`, so its pinned host keys
/// start empty). No test leaves the Mac. Screenshots go to `$CODE_GATE_SHOTS` when the run sets it.
/// Android twin: androidTest code/run/BuildMachinesScreenTest.kt.
final class BuildMachinesUITests: XCTestCase {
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

    /// `switch` (host key B from the next connection) or `reset` (host key A).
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

    @MainActor
    func testAddMachineShowsPublicKeyWithCopy() throws {
        let server = try server()
        let app = openBuildMachines(seed: server.deviceSeed)
        XCTAssertTrue(element(app, "code.machines.empty").waitForExistence(timeout: 10))
        shot(app, "ios-empty-list")
        tap(app, "code.machines.add")
        fill(app, name: "Test Mac", host: "127.0.0.1", port: server.port, user: "me")
        shot(app, "ios-add-machine")
        tap(app, "code.machines.save")
        let key = element(app, "code.machines.publicKey")
        XCTAssertTrue(reveal(app, key))
        let line = key.label
        XCTAssertTrue(line.hasPrefix("ssh-ed25519 AAAA"), line)
        XCTAssertFalse(line.contains(server.deviceSeed), "only the public half shows")
        tap(app, "code.machines.copyKey")
        XCTAssertTrue(element(app, "code.machines.copied").waitForExistence(timeout: 5))
        shot(app, "ios-public-key")
        XCTAssertEqual(pasted(app, into: app.textFields["code.machines.field.name"]), line,
                       "Copy puts the public key's line on the clipboard")

        // The list shows the machine with its address.
        goBack(app)
        let row = element(app, "code.machines.row.Test Mac")
        XCTAssertTrue(row.waitForExistence(timeout: 10))
        XCTAssertTrue(row.label.contains("me@127.0.0.1:\(server.port)"), row.label)
    }

    @MainActor
    func testWorkFolderWarning() throws {
        let server = try server()
        let app = openBuildMachines(seed: server.deviceSeed)
        tap(app, "code.machines.add")
        let warning = element(app, "code.machines.mirrorWarning")
        XCTAssertTrue(reveal(app, warning))
        // The path is isolated (FSI…PDI) so it keeps its order in right-to-left text; compare without the marks.
        let shown = warning.label.replacingOccurrences(of: "\u{2068}", with: "").replacingOccurrences(of: "\u{2069}", with: "")
        XCTAssertTrue(shown.contains("Senko Code replaces the contents of ~/senko-builds/<project> on every run. Keep your own work somewhere else."),
                      warning.label)
        XCTAssertTrue(warning.label.contains("project’s code"), "it says commands run the project's code: \(warning.label)")
        // An unsafe folder is refused before anything is saved.
        replace(app, app.textFields["code.machines.field.workFolder"], with: "~/")
        dismissKeyboard(app)
        tap(app, "code.machines.save")
        XCTAssertTrue(reveal(app, element(app, "code.machines.issue.workFolderUnsafe")), "the folder's rule shows")
        shot(app, "ios-add-machine-issues")
        XCTAssertFalse(element(app, "code.machines.test").exists, "not saved")
    }

    @MainActor
    func testNoPasswordField() throws {
        let server = try server()
        let app = openBuildMachines(seed: server.deviceSeed)
        tap(app, "code.machines.add")
        XCTAssertTrue(app.textFields["code.machines.field.host"].waitForExistence(timeout: 10))
        XCTAssertEqual(app.secureTextFields.count, 0, "the device key is the only credential")
        XCTAssertFalse(app.staticTexts.containing(NSPredicate(format: "label CONTAINS[c] 'password'")).count > 0)
    }

    @MainActor
    func testFirstConnectShowsFingerprint() throws {
        let server = try server()
        let app = openBuildMachines(seed: server.deviceSeed)
        addMachine(app, server: server)
        tap(app, "code.machines.test")
        let sheet = element(app, "code.machines.hostKey")
        XCTAssertTrue(sheet.waitForExistence(timeout: 30))
        let fingerprint = element(app, "code.machines.hostKey.fingerprint")
        XCTAssertTrue(fingerprint.waitForExistence(timeout: 5))
        XCTAssertEqual(fingerprint.label, server.fingerprintA)
        XCTAssertTrue(element(app, "code.machines.trust").exists)
        XCTAssertTrue(element(app, "code.machines.cancel").exists)
        XCTAssertTrue(element(app, "code.machines.hostKey.close").exists, "the sheet's ✕")
        shot(app, "ios-host-key")
        tap(app, "code.machines.trust")
        let result = element(app, "code.machines.result")
        XCTAssertTrue(result.waitForExistence(timeout: 30))
        XCTAssertTrue(waitUntil(timeout: 20) { result.label.contains("Connected") }, result.label)
        let uname = element(app, "code.machines.uname")
        XCTAssertTrue(uname.exists)
        XCTAssertFalse(uname.label.isEmpty)
        _ = reveal(app, uname)
        shot(app, "ios-test-passed")
    }

    @MainActor
    func testCancelTrustsNothing() throws {
        let server = try server()
        let app = openBuildMachines(seed: server.deviceSeed)
        addMachine(app, server: server)
        tap(app, "code.machines.test")
        XCTAssertTrue(element(app, "code.machines.hostKey").waitForExistence(timeout: 30))
        tap(app, "code.machines.cancel")
        XCTAssertTrue(element(app, "code.machines.hostKey").waitForNonExistence(timeout: 10))
        // Asked again on the next test: nothing was pinned.
        tap(app, "code.machines.test")
        XCTAssertTrue(element(app, "code.machines.hostKey").waitForExistence(timeout: 30))
    }

    @MainActor
    func testChangedHostKeyBlocksAndExplains() throws {
        let server = try server()
        let app = openBuildMachines(seed: server.deviceSeed)
        addMachine(app, server: server)
        tap(app, "code.machines.test")
        XCTAssertTrue(element(app, "code.machines.hostKey").waitForExistence(timeout: 30))
        tap(app, "code.machines.trust")
        XCTAssertTrue(waitUntil(timeout: 30) { self.connected(app) })

        try control("switch")
        tap(app, "code.machines.test")
        let changed = element(app, "code.machines.hostKeyChanged")
        XCTAssertTrue(changed.waitForExistence(timeout: 30))
        XCTAssertEqual(element(app, "code.machines.hostKeyChanged.expected").label, server.fingerprintA)
        XCTAssertEqual(element(app, "code.machines.hostKeyChanged.actual").label, server.fingerprintB)
        XCTAssertEqual(element(app, "code.machines.hostKeyChanged.explanation").label,
                       "The build machine’s identity changed. This can mean it was reinstalled, or that someone is intercepting the connection. Senko didn’t connect.")
        XCTAssertTrue(element(app, "code.machines.hostKeyChanged.forget").exists)
        XCTAssertTrue(element(app, "code.machines.hostKeyChanged.close").exists)
        XCTAssertFalse(element(app, "code.machines.trust").exists, "no Trust for a changed key")
        XCTAssertFalse(app.buttons.containing(NSPredicate(format: "label CONTAINS[c] 'anyway'")).count > 0, "no Connect anyway")
        shot(app, "ios-host-key-changed")
        tap(app, "code.machines.hostKeyChanged.close")
        XCTAssertTrue(changed.waitForNonExistence(timeout: 10))
        XCTAssertTrue(reveal(app, element(app, "code.machines.failure")), "the page says why it didn't connect")

        // Forgetting the saved key is its own step; the next test asks about the new key, which Trust then pins.
        tap(app, "code.machines.forgetKey")
        XCTAssertTrue(element(app, "code.machines.note.keyForgotten").waitForExistence(timeout: 10))
        tap(app, "code.machines.test")
        let fingerprint = element(app, "code.machines.hostKey.fingerprint")
        XCTAssertTrue(fingerprint.waitForExistence(timeout: 30))
        XCTAssertEqual(fingerprint.label, server.fingerprintB)
        tap(app, "code.machines.trust")
        XCTAssertTrue(waitUntil(timeout: 30) { self.connected(app) })
        shot(app, "ios-machine-detail")
    }

    @MainActor
    func testConnectionFailureExplains() throws {
        let server = try server()
        let app = openBuildMachines(seed: server.deviceSeed)
        // Port 9 on the loopback: nothing listens there, so the connection is refused at once.
        addMachine(app, server: server, port: 9)
        tap(app, "code.machines.test")
        let failure = element(app, "code.machines.failure")
        XCTAssertTrue(failure.waitForExistence(timeout: 30))
        XCTAssertTrue(failure.label.contains("Couldn’t reach"), failure.label)
        XCTAssertFalse(element(app, "code.machines.hostKey").exists)
        _ = reveal(app, failure)
        shot(app, "ios-test-failed")
        goBack(app)
        let row = element(app, "code.machines.row.Test Mac")
        XCTAssertTrue(row.waitForExistence(timeout: 10))
        XCTAssertTrue(row.label.contains("Couldn’t connect"), row.label)
    }

    // MARK: Helpers

    @MainActor
    private func openBuildMachines(seed: String) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments += ["-AppleLanguages", "(en)", "-AppleLocale", "en_US", "-launchScreen", "3",
                                "-permissionWelcomeCompletedV2", "YES", "-cloudSync.v2.enabled", "NO",
                                "-codeTestFolder", UUID().uuidString, "-codeTestDeviceSeed", seed]
        app.launch()
        let settings = app.buttons["Settings"]
        XCTAssertTrue(settings.waitForExistence(timeout: 30))
        settings.tap()
        let row = element(app, "settings.buildMachines")
        XCTAssertTrue(row.waitForExistence(timeout: 10))
        if !row.isHittable { app.swipeUp() }
        row.tap()
        XCTAssertTrue(app.navigationBars["Build machines"].waitForExistence(timeout: 10))
        return app
    }

    /// Back to the list: the bar's back button, or iPhone Duo's side-rail one, or the edge swipe.
    @MainActor
    private func goBack(_ app: XCUIApplication) {
        dismissKeyboard(app)
        for candidate in [app.buttons["BackButton"], app.navigationBars.buttons["Build machines"], app.buttons["Back"],
                          app.navigationBars.buttons.firstMatch] where candidate.exists && candidate.isHittable {
            candidate.tap()
            return
        }
        let window = app.windows.firstMatch
        window.coordinate(withNormalizedOffset: CGVector(dx: 0.01, dy: 0.5))
            .press(forDuration: 0.05, thenDragTo: window.coordinate(withNormalizedOffset: CGVector(dx: 0.85, dy: 0.5)))
    }

    @MainActor
    private func addMachine(_ app: XCUIApplication, server: Server, port: Int? = nil) {
        tap(app, "code.machines.add")
        fill(app, name: "Test Mac", host: "127.0.0.1", port: port ?? server.port, user: "me")
        tap(app, "code.machines.save")
        // The page's later rows are made as they scroll into view.
        XCTAssertTrue(reveal(app, element(app, "code.machines.test")), "Test connection shows once saved")
    }

    @MainActor
    private func fill(_ app: XCUIApplication, name: String, host: String, port: Int, user: String) {
        replace(app, app.textFields["code.machines.field.name"], with: name)
        replace(app, app.textFields["code.machines.field.host"], with: host)
        replace(app, app.textFields["code.machines.field.port"], with: String(port))
        replace(app, app.textFields["code.machines.field.user"], with: user)
        dismissKeyboard(app)
    }

    /// The clipboard as the app sees it: pasted into one of its own fields (the test runner itself may not read another
    /// app's clipboard). The field is left edited and unsaved.
    @MainActor
    private func pasted(_ app: XCUIApplication, into field: XCUIElement) -> String? {
        replace(app, field, with: "")
        field.press(forDuration: 1.2)
        let paste = app.menuItems["Paste"]
        guard paste.waitForExistence(timeout: 5) else { return nil }
        paste.tap()
        _ = waitUntil(timeout: 5) { ((field.value as? String) ?? "").hasPrefix("ssh-") }
        return field.value as? String
    }

    @MainActor
    private func replace(_ app: XCUIApplication, _ field: XCUIElement, with text: String) {
        XCTAssertTrue(reveal(app, field), "field missing")
        field.tap()
        XCTAssertTrue(waitUntil { (field.value(forKey: "hasKeyboardFocus") as? Bool) == true })
        // The work folder's default equals its placeholder, so the value can't tell them apart: delete either way (an
        // empty field just ignores the deletes).
        if let prior = field.value as? String, !prior.isEmpty {
            field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: prior.count))
        }
        field.typeText(text)
    }

    @MainActor
    private func dismissKeyboard(_ app: XCUIApplication) {
        if app.keyboards.count > 0 { app.typeKey(XCUIKeyboardKey.escape, modifierFlags: []) }
        if app.keyboards.count > 0, app.buttons["code.machines.keyboard.done"].exists { app.buttons["code.machines.keyboard.done"].tap() }
    }

    /// Scrolls the screen until `target` is on screen.
    @MainActor
    private func reveal(_ app: XCUIApplication, _ target: XCUIElement, tries: Int = 8) -> Bool {
        _ = target.waitForExistence(timeout: 10)
        for attempt in 0..<(tries * 2) {
            if target.exists && target.isHittable { return true }
            let window = app.windows.firstMatch
            let from = window.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: attempt < tries ? 0.7 : 0.35))
            let to = window.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: attempt < tries ? 0.35 : 0.7))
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

    /// The page says Connected (no snapshot of an element that isn't there yet).
    @MainActor private func connected(_ app: XCUIApplication) -> Bool {
        let result = element(app, "code.machines.result")
        return result.exists && result.label.contains("Connected")
    }

    @MainActor private func element(_ app: XCUIApplication, _ id: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: id).firstMatch
    }

    @MainActor
    private func tap(_ app: XCUIApplication, _ id: String, timeout: TimeInterval = 10, file: StaticString = #filePath, line: UInt = #line) {
        let target = element(app, id)
        // A list makes its later rows only as they scroll into view.
        if !target.waitForExistence(timeout: timeout) || !target.isHittable { _ = reveal(app, target) }
        XCTAssertTrue(target.exists, "\(id) is missing", file: file, line: line)
        target.tap()
    }
}
