import XCTest
import Foundation
import UIKit
@testable import Senko

/// Phase 5 iOS-C (Task 7b): go to definition and find references in the editor, this window's back and forward, the
/// locations panel and the read-only peek of a file outside the project. The workspace runs on the real engine with the
/// server side scripted (`FakeEditsBackend`): one location opens with its range selected and a step in the history,
/// several show the panel, an outside location opens read-only by the person's tap (typing in it changes nothing, and
/// nothing of it reaches Senko), an answer for a moved buffer is dropped quietly, no server means each command says so,
/// and nothing here plans, starts or stops a server. Android twin: androidTest code/CodeNavigationTest.kt.
@MainActor
final class CodeNavigationTests: XCTestCase {
    private var harness: CodeSenkoFixture!

    override func tearDown() async throws {
        await harness?.tearDown()
        harness = nil
    }

    static let machine = BuildMachine(id: UUID(uuidString: "6F1F3C1E-0000-4000-8000-000000000003")!, name: "Test Mac",
                                      host: "127.0.0.1", port: 2222, user: "me")

    static let files = ["app.py": "from lib.util import helper\n\nhelper()\nhelper()\n",
                        "lib/util.py": "def helper():\n    return 1\n"]

    func workspace(_ fake: FakeEditsBackend, files: [String: String] = CodeNavigationTests.files, open: String = "app.py",
                   running: Bool = true) async throws -> (CodeWorkspaceModel, CodeTextView, CodeCommands) {
        let made = try await codeEditsWorkspace(self, fake, files: files, open: open, running: running)
        harness = made.harness
        return (made.model, made.view, made.commands)
    }

    func caret(_ view: CodeTextView, _ line: UInt32, _ col: UInt32) {
        view.selectedTextRange = view.textRange(from: CodeTextPosition(line: line, col: col), to: CodeTextPosition(line: line, col: col))
    }

    func waitFor(_ timeout: TimeInterval = 5, _ condition: @escaping () -> Bool) async -> Bool {
        let end = Date().addingTimeInterval(timeout)
        while Date() < end {
            if condition() { return true }
            try? await Task.sleep(for: .milliseconds(20))
        }
        return condition()
    }

    static func range(_ line: Int, _ start: Int, _ end: Int) -> String {
        "{\"start\":{\"line\":\(line),\"character\":\(start)},\"end\":{\"line\":\(line),\"character\":\(end)}}"
    }

    static let oneDefinition = "{\"locations\":[{\"path\":\"lib/util.py\",\"range\":\(range(0, 4, 10)),\"preview\":\"def helper():\"}],\"truncated\":false,\"dropped\":0}"

    // MARK: The history (pure)

    func testHistoryGoesBackAndForwardAndForgetsForwardOnANewJump() {
        var history = CodeNavigationHistory()
        let a = CodeNavigationStep(path: "a.py", selection: CodeSel(caret: CodePos(line: 1, col: 0)), scrollLine: 0)
        let b = CodeNavigationStep(path: "b.py", selection: CodeSel(caret: CodePos(line: 2, col: 0)), scrollLine: 0)
        let c = CodeNavigationStep(path: "c.py", selection: CodeSel(caret: CodePos(line: 3, col: 0)), scrollLine: 0)
        history.leave(a)
        XCTAssertEqual(history.goBack(from: b), a)
        XCTAssertTrue(history.canGoForward)
        XCTAssertEqual(history.goForward(from: a), b)
        XCTAssertEqual(history.goBack(from: b), a)
        history.leave(c)
        XCTAssertFalse(history.canGoForward, "a new jump forgets Forward")
        for index in 0..<(CodeNavigationHistory.limit + 10) {
            history.leave(CodeNavigationStep(path: "f\(index).py", selection: CodeSel(caret: CodePos(line: 0, col: 0)), scrollLine: 0))
        }
        XCTAssertEqual(history.back.count, CodeNavigationHistory.limit, "bounded")
        history.renamed(from: "f59.py", to: "g.py")
        XCTAssertEqual(history.back.last?.path, "g.py")
    }

    func testLocationsAnswerReadsCapsAndCountsWhatItDrops() throws {
        let json = """
        {"locations":[{"path":"a.py","range":\(Self.range(0, 0, 1)),"preview":"x = 1"},{"external":"tok","name":"os.py","range":\(Self.range(3, 0, 2))},
        {"path":"","range":\(Self.range(0, 0, 1))},{"nothing":1},{"path":"b.py"}],"truncated":false,"dropped":2}
        """
        let answer = try JSONDecoder().decode(CodeLocationsAnswer.self, from: Data(json.utf8))
        XCTAssertEqual(answer.locations.count, 2)
        XCTAssertEqual(answer.dropped, 5, "the engine's two plus three that don't read")
        let groups = CodeLocationsShown(kind: .references, client: 9, answer: answer).groups
        XCTAssertEqual(groups.map(\.name), ["a.py", "os.py"])
        XCTAssertNil(groups[1].path, "outside the project")
        let many = "{\"locations\":[" + Array(repeating: "{\"path\":\"a.py\",\"range\":\(Self.range(0, 0, 1))}", count: 2_001).joined(separator: ",")
            + "],\"truncated\":false,\"dropped\":0}"
        let capped = try JSONDecoder().decode(CodeLocationsAnswer.self, from: Data(many.utf8))
        XCTAssertEqual(capped.locations.count, 2_000)
        XCTAssertTrue(capped.truncated)
    }

    // MARK: Definition

    func testF12OpensDefinitionAndBackReturns() async throws {
        let fake = FakeEditsBackend()
        fake.answers["definition"] = { _ in Self.oneDefinition }
        let (model, view, commands) = try await workspace(fake)
        defer { withExtendedLifetime(view) {} }
        let keys = CodeKeyCommands.commands(for: commands)
        let f12 = try XCTUnwrap(keys.first { $0.input == UIKeyCommand.f12 && $0.modifierFlags.isEmpty })
        XCTAssertFalse(f12.attributes.contains(.disabled), "F12 runs now")
        commands.perform(key: f12)
        // The tab shows before the jump ends (open still rescans the folder); its range and Back step come after.
        let opened = await waitFor { model.active?.path == "lib/util.py" && commands.canRun(.navigateBack) }
        XCTAssertTrue(opened, "one location opens it")
        XCTAssertEqual(model.active?.selections, [CodeSel(anchor: CodePos(line: 0, col: 4), head: CodePos(line: 0, col: 10))],
                       "with its range selected")
        XCTAssertEqual(fake.kinds, ["definition"])
        XCTAssertTrue(commands.canRun(.navigateBack))
        commands.run(.navigateBack)
        // Each step moves to the other list in the same turn its caret is set, after its file opened.
        let back = await waitFor { model.active?.path == "app.py" && commands.canRun(.navigateForward) }
        XCTAssertTrue(back, "Back returns")
        XCTAssertEqual(model.active?.selections.first?.head, CodePos(line: 2, col: 2), "to where the caret was")
        commands.run(.navigateForward)
        let forward = await waitFor { model.active?.path == "lib/util.py" && commands.canRun(.navigateBack) }
        XCTAssertTrue(forward, "and Forward goes there again")
        // ⇧F12 is find references (the shared table).
        XCTAssertEqual(CodeShortcuts.match(key: "f12", modifiers: [.shift], platform: "ios"), .findReferences)
    }

    func testKeyboardBarDefinitionButton() async throws {
        let fake = FakeEditsBackend()
        fake.answers["definition"] = { _ in Self.oneDefinition }
        let (model, view, commands) = try await workspace(fake)
        defer { withExtendedLifetime(view) {} }
        let bar = CodeKeyboardBar(commands: commands)
        XCTAssertTrue(bar.keyIDs.contains("definition"), "Go to definition is on the bar")
        let key = try XCTUnwrap(bar.button(for: "definition"))
        XCTAssertTrue(key.isEnabled)
        XCTAssertEqual(key.accessibilityLabel, "Go to definition")
        XCTAssertNotNil(key.menu, "a long press offers Back and Forward")
        XCTAssertEqual(key.accessibilityCustomActions?.map(\.name), ["Go back", "Go forward"])
        key.sendActions(for: .primaryActionTriggered)
        // The tab shows before the jump ends (open still rescans the folder); its Back step is recorded after.
        let opened = await waitFor { model.active?.path == "lib/util.py" && commands.canRun(.navigateBack) }
        XCTAssertTrue(opened)
        XCTAssertEqual(key.accessibilityCustomActions?.first?.actionHandler?(key.accessibilityCustomActions![0]), true, "Back by its action")
        let back = await waitFor { model.active?.path == "app.py" }
        XCTAssertTrue(back)
    }

    func testManyDefinitionsShowPanel() async throws {
        let fake = FakeEditsBackend()
        fake.answers["definition"] = { _ in
            "{\"locations\":[{\"path\":\"lib/util.py\",\"range\":\(Self.range(0, 4, 10)),\"preview\":\"def helper():\"},"
                + "{\"path\":\"app.py\",\"range\":\(Self.range(0, 21, 27)),\"preview\":\"from lib.util import helper\"}],\"truncated\":true,\"dropped\":3}"
        }
        let (model, view, commands) = try await workspace(fake)
        defer { withExtendedLifetime(view) {} }
        commands.run(.goToDefinition)
        let shown = await waitFor { model.locations != nil }
        XCTAssertTrue(shown, "several definitions show the panel")
        let panel = try XCTUnwrap(model.locations)
        XCTAssertEqual(panel.kind, .definitions)
        XCTAssertEqual(panel.groups.map(\.name), ["lib/util.py", "app.py"], "grouped by file")
        XCTAssertTrue(panel.answer.truncated)
        XCTAssertEqual(panel.answer.dropped, 3)
        XCTAssertEqual(model.active?.path, "app.py", "nothing opened by itself")
        XCTAssertEqual(CodeLocationsPanel.preview(panel.answer.locations[0]), "def helper():")
    }

    func testReferencesPanelJumps() async throws {
        let fake = FakeEditsBackend()
        fake.answers["references"] = { _ in
            "{\"locations\":[{\"path\":\"app.py\",\"range\":\(Self.range(2, 0, 6)),\"preview\":\"helper()\"},"
                + "{\"path\":\"app.py\",\"range\":\(Self.range(3, 0, 6)),\"preview\":\"helper()\"},"
                + "{\"path\":\"lib/util.py\",\"range\":\(Self.range(0, 4, 10)),\"preview\":\"def helper():\"}],\"truncated\":false,\"dropped\":0}"
        }
        let (model, view, commands) = try await workspace(fake)
        defer { withExtendedLifetime(view) {} }
        commands.run(.findReferences)
        let shown = await waitFor { model.locations != nil }
        XCTAssertTrue(shown)
        let panel = try XCTUnwrap(model.locations)
        XCTAssertEqual(panel.kind, .references)
        XCTAssertEqual(panel.groups.map { $0.rows.count }, [2, 1])
        XCTAssertTrue(fake.requests.contains { $0.contains("\"includeDeclaration\":true") })
        await model.navigate(to: panel.answer.locations[2], client: panel.client)
        XCTAssertEqual(model.active?.path, "lib/util.py")
        XCTAssertEqual(model.active?.selections.first, CodeSel(anchor: CodePos(line: 0, col: 4), head: CodePos(line: 0, col: 10)))
        await model.travel(back: true)
        XCTAssertEqual(model.active?.path, "app.py")
    }

    func testBackToADeletedFileDropsItsStep() async throws {
        let fake = FakeEditsBackend()
        fake.answers["definition"] = { _ in Self.oneDefinition }
        let (model, view, commands) = try await workspace(fake)
        defer { withExtendedLifetime(view) {} }
        commands.run(.goToDefinition)
        let opened = await waitFor { model.active?.path == "lib/util.py" }
        XCTAssertTrue(opened)
        // app.py is closed and deleted on disk: Back can't open it.
        let appTab = try XCTUnwrap(model.tabs.first { $0.path == "app.py" })
        await model.removeTab(appTab.id)
        let found = await model.coordinator.root(model.project.id)
        let root = try XCTUnwrap(found)
        try FileManager.default.removeItem(at: root.appendingPathComponent("app.py"))
        model.error = nil
        await model.travel(back: true)
        XCTAssertEqual(model.active?.path, "lib/util.py", "still where the person is")
        XCTAssertNotNil(model.error, "the usual notice says why")
        XCTAssertFalse(model.navigation.canGoBack, "a step whose file is gone is dropped, so Back reaches older steps")
        XCTAssertFalse(model.navigation.canGoForward, "Forward isn't filled with where the person already is")
    }

    func testAFailedPeekAddsNoBackStep() async throws {
        let fake = FakeEditsBackend()
        fake.answers["definition"] = { _ in
            "{\"locations\":[{\"external\":\"tok-1\",\"name\":\"os_stub.py\",\"range\":\(Self.range(1, 4, 10))}],\"truncated\":false,\"dropped\":0}"
        }
        fake.peekRefusal = "limit"
        let (model, view, commands) = try await workspace(fake)
        defer { withExtendedLifetime(view) {} }
        commands.run(.goToDefinition)
        let failed = await waitFor { if case .failed = model.peek?.state { return true } else { return false } }
        XCTAssertTrue(failed)
        XCTAssertFalse(model.navigation.canGoBack, "a peek that couldn't be read is no place to go back from")
    }

    // MARK: The peek

    static let peekText = "# os stub PEEK-MARK\ndef getcwd():\n    return \"/\" # \u{202E}evil\u{202C}\n"

    func testExternalDefinitionOpensReadOnly() async throws {
        let fake = FakeEditsBackend()
        fake.answers["definition"] = { _ in
            "{\"locations\":[{\"external\":\"tok-1\",\"name\":\"os_stub.py\",\"range\":\(Self.range(1, 4, 10))}],\"truncated\":false,\"dropped\":0}"
        }
        fake.peekText = Self.peekText
        let (model, view, commands) = try await workspace(fake)
        defer { withExtendedLifetime(view) {} }
        let before = try XCTUnwrap(model.session).wholeText(buffer: try XCTUnwrap(model.active).buffer)
        commands.run(.goToDefinition)
        let ready = await waitFor { if case .ready = model.peek?.state { return true } else { return false } }
        XCTAssertTrue(ready, "the file outside the project is read by the tap")
        XCTAssertTrue(model.peekShown)
        let peeks = fake.peeks.compactMap { try? JSONSerialization.jsonObject(with: Data($0.utf8)) as? NSDictionary }
        XCTAssertEqual(peeks, [["client": 9, "token": "tok-1"] as NSDictionary], "by the location's token, from the client that answered")
        guard case .ready(let lines, let selection) = model.peek?.state else { return XCTFail() }
        XCTAssertEqual(lines[0], "# os stub PEEK-MARK")
        XCTAssertFalse(lines[2].contains("\u{202E}"), "a bidi override is drawn as an escape, never applied")
        XCTAssertTrue(lines[2].contains("\\u{202E}"), lines[2])
        XCTAssertEqual(selection, CodeSel(anchor: CodePos(line: 1, col: 4), head: CodePos(line: 1, col: 10)))
        XCTAssertFalse(commands.canRun(.toggleComment), "no editing command acts while the peek shows")
        // Typing in the peek's text view changes nothing.
        let peekView = CodePeekTextHost.textView(lines: lines, selection: selection)
        XCTAssertTrue(peekView.readOnly)
        XCTAssertNil(peekView.commandHost, "connected to no command, no Ask Senko")
        peekView.insertText("x")
        peekView.deleteBackward()
        XCTAssertEqual(peekView.cache?.line(1)?.text, "def getcwd():")
        XCTAssertEqual(peekView.cache?.line(0)?.text, "# os stub PEEK-MARK")
        XCTAssertTrue(peekView.codeMenuItems().isEmpty && peekView.askSenkoMenuItems().isEmpty)
        XCTAssertEqual(try XCTUnwrap(model.session).wholeText(buffer: try XCTUnwrap(model.active).buffer), before)
        XCTAssertFalse(model.tabs.contains { $0.path.contains("os_stub") }, "never a project tab")
        // The project tab again, then the peek's ✕: its text is gone.
        model.activate(try XCTUnwrap(model.activeTab))
        XCTAssertFalse(model.peekShown)
        XCTAssertNotNil(model.peek)
        model.closePeek()
        XCTAssertNil(model.peek)
    }

    func testPeekTextNeverReachesSenko() async throws {
        let fake = FakeEditsBackend()
        fake.answers["references"] = { _ in
            "{\"locations\":[{\"external\":\"tok-2\",\"name\":\"peeked_marker.py\",\"range\":\(Self.range(0, 0, 2))}],\"truncated\":false,\"dropped\":0}"
        }
        fake.peekText = Self.peekText
        let (model, view, commands) = try await workspace(fake)
        defer { withExtendedLifetime(view) {} }
        let host = try XCTUnwrap(model.senko)
        commands.run(.findReferences)
        let shown = await waitFor { model.locations != nil }
        XCTAssertTrue(shown)
        let panel = try XCTUnwrap(model.locations)
        await model.navigate(to: panel.answer.locations[0], client: panel.client)
        let ready = await waitFor { if case .ready = model.peek?.state { return true } else { return false } }
        XCTAssertTrue(ready)
        // What Senko reads: the prompt section and the per-message note hold nothing of it.
        let note = await host.contextNote()
        for text in [host.promptSection, note] {
            XCTAssertFalse(text.contains("PEEK-MARK"), "the peek's text in \(text.prefix(200))")
            XCTAssertFalse(text.contains("peeked_marker"), "the peek's name in \(text.prefix(200))")
            XCTAssertFalse(text.contains("tok-2"), "the token in \(text.prefix(200))")
        }
        // Senko's file and search tools, asked for it by name and by its text: they don't find it (they echo the query,
        // nothing of the file).
        let read = await host.handle(name: "file_read", argumentsJSON: codeArgs(["path": "peeked_marker.py"])).text
        XCTAssertTrue(read.contains("not_found"), read)
        let search = await host.handle(name: "file_search", argumentsJSON: codeArgs(["pattern": "PEEK-MARK"])).text
        XCTAssertTrue(search.hasPrefix("No matches"), search)
        let other = await host.handle(name: "file_search", argumentsJSON: codeArgs(["pattern": "getcwd"])).text
        XCTAssertTrue(other.hasPrefix("No matches"), other)
        let listing = await host.handle(name: "file_list", argumentsJSON: codeArgs(["path": ""])).text
        XCTAssertFalse(listing.contains("peeked_marker"), listing)
        // Nothing of it is in the engine's buffers (the tools' input): no buffer was opened for it.
        XCTAssertFalse(model.tabs.contains { $0.path.contains("peeked") })
    }

    // MARK: Rules

    func testResultForAMovedBufferIsDropped() async throws {
        let fake = FakeEditsBackend()
        fake.answers["definition"] = { _ in Self.oneDefinition }
        fake.delay = { _ in 0.4 }
        let (model, view, commands) = try await workspace(fake)
        defer { withExtendedLifetime(view) {} }
        commands.run(.goToDefinition)
        try await Task.sleep(for: .milliseconds(50))
        view.insertText("x")
        try await Task.sleep(for: .milliseconds(800))
        XCTAssertEqual(fake.kinds.first, "definition")
        XCTAssertEqual(model.active?.path, "app.py", "an answer for an older revision is dropped quietly")
        XCTAssertNil(model.locations)
        XCTAssertNil(model.intelligenceNotice, "quietly: no notice")
        XCTAssertFalse(model.navigation.canGoBack)
    }

    func testWithNoServerEachCommandSaysItIsUnavailable() async throws {
        let fake = FakeEditsBackend()
        let (model, view, commands) = try await workspace(fake, running: false)
        defer { withExtendedLifetime(view) {} }
        let offered = CodeNavigationTests.serverCommands.filter(CodeShortcuts.isAvailable)
        XCTAssertTrue(offered.contains(.goToDefinition) && offered.contains(.findReferences), "this phase's commands run")
        for id in offered {
            model.dismissIntelligenceNotice()
            XCTAssertTrue(commands.canRun(id), "\(id) is offered")
            commands.run(id)
            let notice = try XCTUnwrap(model.intelligenceNotice, "\(id) says why it did nothing")
            XCTAssertTrue(notice.offersServer, "\(id) offers the server sheet")
            XCTAssertEqual(notice.title, CodeShortcuts.title(id))
            XCTAssertTrue(notice.message.contains("Language server"), notice.message)
        }
        XCTAssertEqual(fake.kinds, [], "nothing was asked")
        XCTAssertEqual(fake.lifecycle, [], "and nothing planned or started")
    }

    /// The commands that need a running server (their tasks' order).
    static let serverCommands: [CodeCommandID] = [.goToDefinition, .findReferences, .rename, .codeActions, .formatDocument, .organizeImports]

    func testNothingHerePlansStartsOrStopsAServer() async throws {
        let fake = FakeEditsBackend()
        fake.answers["definition"] = { _ in Self.oneDefinition }
        fake.answers["references"] = { _ in Self.oneDefinition }
        let (model, view, commands) = try await workspace(fake)
        defer { withExtendedLifetime(view) {} }
        commands.run(.goToDefinition)
        _ = await waitFor { model.active?.path == "lib/util.py" }
        commands.run(.findReferences)
        _ = await waitFor { model.locations != nil }
        commands.run(.navigateBack)
        try await Task.sleep(for: .milliseconds(200))
        XCTAssertEqual(fake.lifecycle, [], "no plan, start, sync-and-restart or stop")
    }
}

/// A workspace on the real engine whose server side is `fake`, `open` shown in the editor with the caret on `helper`
/// (line 2), a Pyright client running as a tapped start would leave it (`running`). The project closes with the test.
@MainActor
func codeEditsWorkspace(_ test: XCTestCase, _ fake: FakeEditsBackend, files: [String: String] = CodeNavigationTests.files,
                        open: String = "app.py", running: Bool = true)
    async throws -> (harness: CodeSenkoFixture, model: CodeWorkspaceModel, view: CodeTextView, commands: CodeCommands) {
    let harness = try CodeSenkoFixture(name: "CodeEdits", guestVisible: false)
    let recent = try await harness.project("Edits", files)
    let model = CodeWorkspaceModel(project: recent, coordinator: harness.coordinator, autosaveDelay: .seconds(60))
    model.languageBackendForTests = { session in fake.attach(CodeSessionLspBackend(session: session)) }
    let machines = [CodeNavigationTests.machine]
    model.languageMachinesForTests = { machines }
    model.senkoLoadVM = { _ in AIChatViewModel() }
    test.addTeardownBlock { await model.close(answered: true) }
    await model.load()
    await model.open(open)
    let view = CodeTextView(frame: CGRect(x: 0, y: 0, width: 390, height: 600))
    model.connect(view)
    model.phoneTab = .code
    let commands = CodeCommands(model: model)
    commands.connect(view)
    if running { model.language?.adoptRunningClientForTests(9, server: "pyright", machine: CodeNavigationTests.machine) }
    view.selectedTextRange = view.textRange(from: CodeTextPosition(line: 2, col: 2), to: CodeTextPosition(line: 2, col: 2))
    return (harness, model, view, commands)
}

/// The machine side for the person's edits and lookups, scripted: answers per request kind (a JSON string), the peek's
/// text, preview and apply answers or refusals. Records every request, peek, preview and apply. The device's own actions
/// go to the real engine. Plan, start, sync-and-restart and stop are recorded and refused (nothing here may call them).
final class FakeEditsBackend: CodeLspBackend, @unchecked Sendable {
    private let lock = NSLock()
    private var real: CodeLspBackend?
    private var queued: [String] = []
    private var ticket: UInt64 = 0
    private(set) var kinds: [String] = []
    private(set) var requests: [String] = []
    private(set) var peeks: [String] = []
    private(set) var previews: [String] = []
    private(set) var applies: [String] = []
    private(set) var lifecycle: [CodeAction] = []
    /// Answers by kind name ("definition", "rename", …): the result JSON.
    var answers: [String: (Data) -> String] = [:]
    /// Refusals by kind name (the request itself refused with that code).
    var refusals: [String: String] = [:]
    var delay: (String) -> TimeInterval = { _ in 0 }
    var peekText = ""
    var peekRefusal: String?
    /// Preview: the answer JSON for an edit handle, or a refusal (code, detail JSON).
    var preview: (String) -> Result<String, CodeNative.BridgeError> = { _ in .failure(CodeNative.BridgeError(status: CodeNative.Status.invalid, code: "badRequest", message: "x")) }
    var apply: (String) -> Result<String, CodeNative.BridgeError> = { _ in .success("{\"files\":[]}") }
    var applyDelay: TimeInterval = 0

    func attach(_ real: CodeLspBackend) -> FakeEditsBackend {
        lock.withLock { self.real = real }
        return self
    }

    func call(_ action: CodeAction, json: Data) throws -> Data {
        switch action {
        case .wordComplete, .outline:
            guard let real = lock.withLock({ real }) else { throw CodeNative.BridgeError(status: CodeNative.Status.handle, message: "x") }
            return try real.call(action, json: json)
        case .lspServers:
            return Data(#"[{"server":"pyright","displayName":"Pyright","languages":["python"],"host":"machine","rootMarkers":[],"found":[],"clients":[]}]"#.utf8)
        case .lspPlan, .lspStart, .lspSyncRestart, .lspStop:
            lock.withLock { lifecycle.append(action) }
            if action == .lspStop { return Data(#"{"closed":true}"#.utf8) }
            throw CodeNative.BridgeError(status: CodeNative.Status.invalid, code: "noServer", message: "x")
        case .lspWait:
            let events = lock.withLock { () -> [String] in defer { queued = [] }; return queued }
            if events.isEmpty { Thread.sleep(forTimeInterval: 0.02) }
            return Data("{\"events\":[\(events.joined(separator: ","))],\"more\":false}".utf8)
        case .lspCancel:
            return Data()
        case .lspDiagnostics:
            return Data(#"{"diagnostics":[],"truncated":false}"#.utf8)
        case .lspPeek:
            lock.withLock { peeks.append(String(decoding: json, as: UTF8.self)) }
            if let peekRefusal { throw CodeNative.BridgeError(status: CodeNative.Status.invalid, code: peekRefusal, message: "x") }
            let text = try JSONSerialization.data(withJSONObject: ["name": "x", "untrustedText": peekText])
            return text
        case .lspPreviewEdit:
            let body = String(decoding: json, as: UTF8.self)
            lock.withLock { previews.append(body) }
            switch preview(body) {
            case .success(let answer): return Data(answer.utf8)
            case .failure(let error): throw error
            }
        case .lspApply:
            let body = String(decoding: json, as: UTF8.self)
            lock.withLock { applies.append(body) }
            if applyDelay > 0 { Thread.sleep(forTimeInterval: applyDelay) }
            switch apply(body) {
            case .success(let answer): return Data(answer.utf8)
            case .failure(let error): throw error
            }
        case .lspRequest:
            return try request(json)
        default:
            throw CodeNative.BridgeError(status: CodeNative.Status.invalid, code: "noServer", message: "x")
        }
    }

    private func request(_ json: Data) throws -> Data {
        let object = (try JSONSerialization.jsonObject(with: json) as? [String: Any]) ?? [:]
        let kindValue = object["kind"]
        let kind = (kindValue as? String) ?? ((kindValue as? [String: Any])?.keys.first ?? "?")
        let revision = (object["revision"] as? NSNumber)?.uint64Value ?? 0
        let body = String(decoding: (try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])) ?? Data(), as: UTF8.self)
        let ticket = lock.withLock { () -> UInt64 in
            kinds.append(kind)
            requests.append(body)
            self.ticket += 1
            return self.ticket
        }
        if let code = refusals[kind] { throw CodeNative.BridgeError(status: CodeNative.Status.invalid, code: code, message: "x") }
        let result = answers[kind]?(json) ?? "null"
        let event = "{\"type\":\"result\",\"client\":9,\"ticket\":\(ticket),\"revision\":\(revision),\"stale\":false,\"result\":\(result)}"
        DispatchQueue.global().asyncAfter(deadline: .now() + delay(kind)) { [weak self] in
            self?.lock.withLock { self?.queued.append(event) }
        }
        return Data("{\"ticket\":\(ticket)}".utf8)
    }
}
