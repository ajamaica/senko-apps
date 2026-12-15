import XCTest

/// Phase 5 iOS-C: go to definition, references, the peek of a file outside the project, rename with its preview, code
/// actions and Format, in the app, by touch. The build machine is the loopback test machine
/// `scripts/tests/code_ssh_test_server.sh` starts on the Mac with `CODE_SSH_LSP=1`; its server plays
/// `src/shared/code/lsp-fixtures/navigation.json` (with a test's own changes) on the `-codeServerSeed nav` project
/// (app.py, other.py). The server is started the only way there is: the person's taps on the chip's sheet and its start
/// card. No test leaves the Mac. Screenshots go to `$CODE_GATE_SHOTS` when set. Android twin: androidTest
/// code/CodeNavigationTest.kt.
final class CodeNavigationUITests: XCTestCase {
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
    }

    /// The machine's script: navigation.json, its file outside the project put in place, `change` applied to its rules.
    private func writeScript(_ change: (inout [String: Any]) -> Void = { _ in }) throws {
        let home = URL(fileURLWithPath: try machine().home, isDirectory: true)
        try Data("PATH=\"$HOME/tools:/usr/bin:/bin:/usr/sbin:/sbin\"\nexport PATH\n".utf8).write(to: home.appendingPathComponent(".profile"))
        // A file outside the project on the machine (outside its mirror): the references' last location.
        let outside = home.appendingPathComponent("stdlib", isDirectory: true)
        try FileManager.default.createDirectory(at: outside, withIntermediateDirectories: true)
        let stub = outside.appendingPathComponent("os_stub.py")
        try Data("# A module outside the project\ndef getcwd():\n    return \"/\"  # \u{202E}txet\u{202C} shown, never applied\n".utf8).write(to: stub)
        let fixtures = URL(fileURLWithPath: try machine().fixtures)
        var text = try String(contentsOf: fixtures.appendingPathComponent("navigation.json"), encoding: .utf8)
        text = text.replacingOccurrences(of: "__OUTSIDE_URI__", with: stub.absoluteString)
        var script = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any])
        var on = try XCTUnwrap(script["on"] as? [String: Any])
        change(&on)
        script["on"] = on
        let target = home.appendingPathComponent("lsp-script.json")
        try? FileManager.default.removeItem(at: target)
        try JSONSerialization.data(withJSONObject: script).write(to: target)
    }

    // MARK: Definition

    /// The keyboard bar's key (touch only): the definition opens with its range selected; a long press on the key goes
    /// back.
    @MainActor
    func testDefinitionByTouchOnly() throws {
        try writeScript()
        let app = try running()
        let status = element(app, "code.editor.status.caret")
        element(app, "code.editor.text").tap()
        caretToStart(app)
        let key = element(app, "code.keys.definition")
        XCTAssertTrue(key.waitForExistence(timeout: 10), "Go to definition is on the bar")
        key.tap()
        XCTAssertTrue(waitUntil(timeout: 15) { status.label.contains("Ln 5,") }, status.label)
        key.press(forDuration: 1.2)
        let back = app.buttons["Go back"].firstMatch
        XCTAssertTrue(back.waitForExistence(timeout: 5), "a long press offers Go back")
        back.tap()
        XCTAssertTrue(waitUntil(timeout: 10) { status.label.contains("Ln 1,") }, status.label)
    }

    @MainActor
    func testManyDefinitionsShowPanel() throws {
        try writeScript { on in
            on["textDocument/definition"] = ["result": [
                ["uri": "{{uri}}", "range": ["start": ["line": 4, "character": 4], "end": ["line": 4, "character": 15]]],
                ["uri": "{{root}}/other.py", "range": ["start": ["line": 0, "character": 0], "end": ["line": 0, "character": 3]]],
            ]]
        }
        let app = try running()
        element(app, "code.editor.text").tap()
        caretToStart(app)
        tap(app, "code.keys.definition")
        XCTAssertTrue(element(app, "code.locations").waitForExistence(timeout: 15), "several definitions show the panel")
        XCTAssertTrue(element(app, "code.locations.file.0").label.contains("app.py"))
        XCTAssertTrue(element(app, "code.locations.file.1").label.contains("other.py"))
        tap(app, "code.locations.row.1")
        XCTAssertTrue(element(app, "code.tabs.tab.other.py").waitForExistence(timeout: 10), "a row opens its file")
    }

    // MARK: References and the peek

    /// Find references from the palette: the panel groups by file with a preview line each (the outside file with a
    /// lock); its row opens the read-only peek by the person's tap; ✕ closes it and its text is gone.
    @MainActor
    func testReferencesPanelJumpsAndOutsideFileOpensReadOnly() throws {
        try writeScript()
        let app = try running()
        element(app, "code.editor.text").tap()
        caretToStart(app)
        palette(app, "references", row: "findReferences")
        XCTAssertTrue(element(app, "code.locations").waitForExistence(timeout: 15))
        XCTAssertTrue(element(app, "code.locations.row.0").label.contains("old = 1"), element(app, "code.locations.row.0").label)
        let outside = element(app, "code.locations.file.2")
        XCTAssertTrue(outside.label.contains("os_stub.py"), outside.label)
        XCTAssertFalse(outside.label.contains("/"), "the file name only, never the machine's path")
        shot(app, "ios-nav-locations")
        tap(app, "code.locations.row.3")
        XCTAssertTrue(element(app, "code.peek.tab").waitForExistence(timeout: 10), "its own tab, with a lock")
        XCTAssertTrue(element(app, "code.peek.text").waitForExistence(timeout: 30), "read from the machine by the tap")
        XCTAssertTrue(element(app, "code.peek.header").label.contains("os_stub.py"))
        shot(app, "ios-nav-peek")
        tap(app, "code.peek.close")
        XCTAssertTrue(element(app, "code.peek.tab").waitForNonExistence(timeout: 5))
        XCTAssertTrue(element(app, "code.editor.text").waitForExistence(timeout: 5), "the project's tab again")
    }

    // MARK: Rename

    @MainActor
    func testRenameShowsPreviewAndApplies() throws {
        try writeScript()
        let app = try running()
        element(app, "code.editor.text").tap()
        caretToStart(app)
        palette(app, "rename", row: "rename")
        let field = element(app, "code.rename.field")
        XCTAssertTrue(field.waitForExistence(timeout: 15))
        XCTAssertTrue(element(app, "code.rename.current").label.contains("old"), "the buffer's name")
        field.tap()
        field.typeText("_v2")
        tap(app, "code.rename.preview")
        XCTAssertTrue(element(app, "code.edit.totals").waitForExistence(timeout: 15))
        XCTAssertTrue(element(app, "code.edit.totals").label.contains("2"), element(app, "code.edit.totals").label)
        shot(app, "ios-rename-preview", wait: 1.5)
        let apply = element(app, "code.rename.apply")
        reveal(app, element(app, "code.edit.file.1"))
        XCTAssertTrue(waitUntil(timeout: 8) { apply.isEnabled }, "on once the list's end was seen and a second passed")
        apply.tap()
        XCTAssertTrue(element(app, "code.rename").waitForNonExistence(timeout: 15), "the sheet closes")
        let text = element(app, "code.editor.text")
        XCTAssertTrue(waitUntil(timeout: 10) { ((text.value as? String) ?? "").hasPrefix("renamed") }, (text.value as? String) ?? "")
    }

    /// A long change scrolls in its own box and Rename stays off until the list's end has been on screen.
    @MainActor
    func testLongRenamePreviewKeepsRenameOffUntilTheEnd() throws {
        let long = "renamed" + (1...80).map { "\n# line \($0) of a long new text" }.joined()
        try writeScript { on in
            on["textDocument/rename"] = ["result": ["changes": [
                "{{uri}}": [["range": ["start": ["line": 0, "character": 0], "end": ["line": 0, "character": 3]], "newText": long]],
                "{{root}}/other.py": [["range": ["start": ["line": 0, "character": 0], "end": ["line": 0, "character": 3]], "newText": long]],
            ]]]
        }
        let app = try running()
        element(app, "code.editor.text").tap()
        caretToStart(app)
        palette(app, "rename", row: "rename")
        let field = element(app, "code.rename.field")
        XCTAssertTrue(field.waitForExistence(timeout: 15))
        field.tap()
        field.typeText("_v2")
        tap(app, "code.rename.preview")
        XCTAssertTrue(element(app, "code.edit.totals").waitForExistence(timeout: 15))
        let apply = element(app, "code.rename.apply")
        Thread.sleep(forTimeInterval: 2.5)
        XCTAssertFalse(apply.isEnabled, "off: the list's end hasn't been on screen")
        XCTAssertTrue(element(app, "code.edit.more").exists, "Scroll to read all of it.")
        shot(app, "ios-rename-preview-long")
        // Scrolled to the list's end: on (a second after it was laid out has long passed).
        let window = app.windows.firstMatch
        for _ in 0..<30 where !apply.isEnabled {
            window.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.7))
                .press(forDuration: 0.05, thenDragTo: window.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.2)))
            Thread.sleep(forTimeInterval: 0.3)
        }
        XCTAssertTrue(waitUntil(timeout: 8) { apply.isEnabled }, "on once the end was seen")
        XCTAssertFalse(element(app, "code.edit.more").exists, "the hint goes once the end was seen")
        tap(app, "code.rename.cancel")
    }

    /// other.py saved after the server's copy was made: the preview refuses `stale`, names it, says Sync and restart
    /// updates the machine's copy, and offers Try again.
    @MainActor
    func testRenameStaleShowsTryAgain() throws {
        try writeScript()
        let app = try running()
        // other.py changed and saved here after the server started (its copy on the machine is older).
        tap(app, "code.workspace.quickOpen")
        let find = element(app, "code.quickOpen.field")
        XCTAssertTrue(find.waitForExistence(timeout: 10))
        find.typeText("other")
        tap(app, "code.quickOpen.result")
        XCTAssertTrue(element(app, "code.tabs.tab.other.py").waitForExistence(timeout: 10))
        element(app, "code.editor.text").tap()
        caretToStart(app)
        app.typeText("# ")
        Thread.sleep(forTimeInterval: 3.5)
        tap(app, "code.tabs.close")
        tap(app, "code.tabs.tab.app.py")
        element(app, "code.editor.text").tap()
        caretToStart(app)
        palette(app, "rename", row: "rename")
        let field = element(app, "code.rename.field")
        XCTAssertTrue(field.waitForExistence(timeout: 15))
        field.tap()
        field.typeText("_v2")
        tap(app, "code.rename.preview")
        let refused = element(app, "code.edit.refused.stale")
        XCTAssertTrue(refused.waitForExistence(timeout: 15), "stale")
        XCTAssertTrue(refused.label.contains("other.py"), refused.label)
        XCTAssertTrue(refused.label.contains("Sync and restart"), refused.label)
        XCTAssertTrue(element(app, "code.rename.tryAgain").exists)
        shot(app, "ios-rename-stale")
    }

    // MARK: Code actions and Format

    /// ⌘.'s list by touch: the quick fix first, the command-only action disabled with its reason; the quick fix's
    /// preview applies.
    @MainActor
    func testQuickFixByTouchOnly() throws {
        try writeScript()
        let app = try running()
        element(app, "code.editor.text").tap()
        caretToStart(app)
        palette(app, "code actions", row: "codeActions")
        let first = element(app, "code.actions.row.0")
        XCTAssertTrue(first.waitForExistence(timeout: 15))
        XCTAssertTrue(first.label.contains("Insert missing import"), first.label)
        let command = element(app, "code.actions.row.1")
        XCTAssertTrue(command.label.contains("Run the fake fix"), command.label)
        XCTAssertFalse(command.isEnabled, "a command-only action is never run")
        XCTAssertTrue(command.label.contains("never runs"), command.label)
        shot(app, "ios-code-actions")
        first.tap()
        let apply = element(app, "code.actions.apply")
        XCTAssertTrue(apply.waitForExistence(timeout: 15))
        reveal(app, element(app, "code.edit.file.0"))
        XCTAssertTrue(waitUntil(timeout: 8) { apply.isEnabled })
        apply.tap()
        XCTAssertTrue(element(app, "code.actions").waitForNonExistence(timeout: 15))
        let text = element(app, "code.editor.text")
        XCTAssertTrue(waitUntil(timeout: 10) { ((text.value as? String) ?? "").hasPrefix("import os") }, (text.value as? String) ?? "")
    }

    /// The gutter's lightbulb: the caret's line has a quick fix, the cue shows beside it; a tap opens the actions list.
    @MainActor
    func testLightbulbOpensCodeActions() throws {
        try writeScript()
        let app = try running()
        element(app, "code.editor.text").tap()
        caretToStart(app)
        let bulb = element(app, "code.editor.lightbulb")
        XCTAssertTrue(bulb.waitForExistence(timeout: 15), "the lightbulb beside the caret's line")
        XCTAssertEqual(bulb.label, "Code actions for line 1")
        // In the gutter's own lane, at the editor's leading edge.
        XCTAssertTrue(bulb.frame.minX < element(app, "code.editor.text").frame.minX + 50, "in the gutter's lane")
        tap(app, "code.keys.hideKeyboard")
        shot(app, "ios-lightbulb")
        bulb.tap()
        XCTAssertTrue(element(app, "code.actions.row.0").waitForExistence(timeout: 15), "the same list ⌘. opens")
        tap(app, "code.actions.cancel")
    }

    @MainActor
    func testFormatDocument() throws {
        try writeScript()
        let app = try running()
        element(app, "code.editor.text").tap()
        caretToStart(app)
        // The caret on line 11 (`x=1`): the editor's accessibility value is the caret's line.
        let status = element(app, "code.editor.status.caret")
        for _ in 0..<12 where !status.label.contains("Ln 11,") { element(app, "code.keys.down").tap() }
        XCTAssertTrue(status.label.contains("Ln 11,"), status.label)
        palette(app, "format", row: "formatDocument")
        let text = element(app, "code.editor.text")
        let notice = element(app, "code.notice.message")
        XCTAssertTrue(waitUntil(timeout: 15) { ((text.value as? String) ?? "").contains("x = 1") },
                      "\((text.value as? String) ?? "nil") | notice: \(notice.exists ? notice.label : "none")")
        XCTAssertFalse(element(app, "code.rename").exists || element(app, "code.actions").exists, "no sheet")
        // The keyboard down (if it came back after the palette), so the formatted line shows.
        let hide = element(app, "code.keys.hideKeyboard")
        if hide.waitForExistence(timeout: 3) { hide.tap() }
        shot(app, "ios-format")
    }

    // MARK: Helpers

    /// The app on the seeded project with the server started by the person's taps and Ready.
    @MainActor
    private func running() throws -> XCUIApplication {
        let server = try server()
        let app = XCUIApplication()
        let name = "nav-" + UUID().uuidString.prefix(6).lowercased()
        app.launchArguments += ["-AppleLanguages", "(en)", "-AppleLocale", "en_US", "-launchScreen", "3",
                                "-permissionWelcomeCompletedV2", "YES", "-cloudSync.v2.enabled", "NO",
                                "-codeTestFolder", UUID().uuidString, "-codeTestSeed", name, "-codeServerSeed", "nav",
                                "-codeTestDeviceSeed", server.deviceSeed, "-codeRunMachine", "\(server.port),\(server.fingerprintA)"]
        app.launch()
        let production = app.buttons["home.production"]
        XCTAssertTrue(production.waitForExistence(timeout: 30))
        production.tap()
        tap(app, "production.tab.code")
        tap(app, "code.project.\(name)", timeout: 30)
        XCTAssertTrue(app.staticTexts["code.workspace.title"].waitForExistence(timeout: 20))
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

    /// The palette from the toolbar's ⋯, `query` typed, `row` run.
    @MainActor
    private func palette(_ app: XCUIApplication, _ query: String, row: String) {
        tap(app, "code.workspace.more")
        tap(app, "code.workspace.more.palette")
        let field = app.textFields["code.palette.field"]
        XCTAssertTrue(field.waitForExistence(timeout: 10))
        if !waitUntil({ (field.value(forKey: "hasKeyboardFocus") as? Bool) == true }) { field.tap() }
        field.typeText(query)
        tap(app, "code.palette.row.\(row)")
    }

    /// The caret at the start of the file.
    @MainActor
    private func caretToStart(_ app: XCUIApplication) {
        let up = element(app, "code.keys.up"), left = element(app, "code.keys.left")
        XCTAssertTrue(up.waitForExistence(timeout: 10))
        let status = element(app, "code.editor.status.caret")
        for _ in 0..<16 where !status.label.contains("Ln 1,") { up.tap() }
        for _ in 0..<20 where !status.label.contains("Ln 1, Col 1") { left.tap() }
        XCTAssertTrue(status.label.contains("Ln 1, Col 1"), status.label)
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
            .press(forDuration: 0.05, thenDragTo: window.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.3)))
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
