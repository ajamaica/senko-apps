import XCTest
import Foundation
import UIKit
@testable import Senko

/// Phase 5 iOS-B (Task 5b): completion and signature help from a running server in the editor. The shared model cases
/// (src/shared/code/completion-cases.json); the workspace on the real engine with the server side scripted
/// (`FakeIntelligenceBackend`): an accept is one SE_EDIT at the list's revision, a moved buffer drops it and asks again,
/// an older answer never replaces a newer list, Return and Tab are the editor's own with no list, typing never waits for a
/// slow server, and nothing here plans, starts or stops a server. Android twin: test code/core/CodeCompletionModelTest.kt
/// and androidTest code/CodeCompletionTest.kt.
@MainActor
final class CodeCompletionTests: XCTestCase {
    // MARK: The shared cases

    private func shared(_ path: String) throws -> [String: Any] {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("shared/code/\(path)")
        return try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
    }

    private func decode<T: Decodable>(_ type: T.Type, _ value: Any) throws -> T {
        try JSONDecoder().decode(T.self, from: JSONSerialization.data(withJSONObject: value, options: [.fragmentsAllowed]))
    }

    func testModelMatchesSharedCases() throws {
        let cases = try shared("completion-cases.json")
        let filter = try XCTUnwrap(cases["filter"] as? [[String: Any]])
        XCTAssertFalse(filter.isEmpty)
        for entry in filter {
            let name = entry["name"] as? String ?? "?"
            let items = try decode([CodeCompletionItem].self, try XCTUnwrap(entry["items"]))
            var model = CodeCompletionModel()
            model.update(items: items, requestedAt: 1, prefix: "")
            let prefix = try XCTUnwrap(entry["prefix"] as? String)
            XCTAssertEqual(model.filtered(prefix: prefix).map(\.label), entry["expect"] as? [String], name)
        }
        let edits = try XCTUnwrap(cases["edits"] as? [[String: Any]])
        XCTAssertFalse(edits.isEmpty)
        for entry in edits {
            let name = entry["name"] as? String ?? "?"
            let item = try decode(CodeCompletionItem.self, try XCTUnwrap(entry["item"]))
            let caret = try decode(CodePos.self, try XCTUnwrap(entry["caret"]))
            let found = CodeCompletionModel.edits(for: item, caret: caret, revision: try XCTUnwrap(entry["revision"] as? UInt64),
                                                  listRevision: try XCTUnwrap(entry["listRevision"] as? UInt64),
                                                  line: try XCTUnwrap(entry["line"] as? String))
            if entry["expect"] is NSNull {
                XCTAssertNil(found, name)
            } else {
                XCTAssertEqual(found, try decode([CodeTextEdit].self, try XCTUnwrap(entry["expect"])), name)
            }
            if let selection = entry["selection"], !(selection is NSNull), let found {
                XCTAssertEqual(CodeCompletionModel.selection(for: item, edits: found), try decode(CodeSel.self, selection), name)
            }
        }
        for entry in try XCTUnwrap(cases["typing"] as? [[String: Any]]) {
            let typed = try XCTUnwrap(entry["typed"] as? String)
            XCTAssertEqual(CodeCompletionModel.keeps(afterTyping: typed), entry["keeps"] as? Bool, "typed \(typed.debugDescription)")
        }
        for entry in try XCTUnwrap(cases["prefix"] as? [[String: Any]]) {
            let line = try XCTUnwrap(entry["line"] as? String)
            let found = CodeCompletionModel.prefix(in: line, col: try XCTUnwrap(entry["col"] as? UInt32))
            XCTAssertEqual(found.start, entry["start"] as? UInt32, line)
            XCTAssertEqual(found.text, entry["prefix"] as? String, line)
        }
    }

    // MARK: The workspace

    private var harness: CodeSenkoFixture!

    override func tearDown() async throws {
        await harness?.tearDown()
        harness = nil
    }

    private let machine = BuildMachine(id: UUID(uuidString: "6F1F3C1E-0000-4000-8000-000000000002")!, name: "Test Mac",
                                       host: "127.0.0.1", port: 2222, user: "me")

    /// A workspace on the real engine whose server side is `fake`, with app.py open and a Pyright client running (as a
    /// tapped start would leave it); `files` hold app.py's text.
    func workspace(_ fake: FakeIntelligenceBackend, files: [String: String], open: String = "app.py",
                   running: Bool = true) async throws -> (CodeWorkspaceModel, CodeTextView) {
        harness = try CodeSenkoFixture(name: "CodeIntel", guestVisible: false)
        let recent = try await harness.project("Intel", files)
        let model = CodeWorkspaceModel(project: recent, coordinator: harness.coordinator, autosaveDelay: .seconds(60))
        model.languageBackendForTests = { session in fake.attach(CodeSessionLspBackend(session: session)) }
        let machines = [machine]
        model.languageMachinesForTests = { machines }
        model.senkoLoadVM = { _ in AIChatViewModel() }
        addTeardownBlock { await model.close(answered: true) }
        await model.load()
        await model.open(open)
        let view = CodeTextView(frame: CGRect(x: 0, y: 0, width: 390, height: 600))
        model.connect(view)
        if running { model.language?.adoptRunningClientForTests(9, server: "pyright", machine: machine) }
        return (model, view)
    }

    func waitFor(_ timeout: TimeInterval = 5, _ condition: @escaping () -> Bool) async -> Bool {
        let end = Date().addingTimeInterval(timeout)
        while Date() < end {
            if condition() { return true }
            try? await Task.sleep(for: .milliseconds(20))
        }
        return condition()
    }

    /// A server list shows, made for the tab's revision now (one an accept applies).
    func current(_ model: CodeWorkspaceModel) -> Bool {
        guard let list = model.completion, let tab = model.active else { return false }
        return list.model.requestedAt == tab.revision && !list.shown.isEmpty
    }

    private func caret(_ view: CodeTextView, _ line: UInt32, _ col: UInt32) {
        view.selectedTextRange = view.textRange(from: CodeTextPosition(line: line, col: col), to: CodeTextPosition(line: line, col: col))
    }

    private func text(_ model: CodeWorkspaceModel) throws -> String {
        let session = try XCTUnwrap(model.session)
        return try session.wholeText(buffer: try XCTUnwrap(model.active).buffer)
    }

    static let printItems = #"{"incomplete":false,"items":[{"label":"print","kind":3,"detail":"print(*values)","insert":"print","snippet":false},{"label":"property","kind":10,"insert":"property","snippet":false}]}"#

    func testServerListShowsAndAcceptGoesInAsOneEdit() async throws {
        let fake = FakeIntelligenceBackend()
        fake.completion = { _ in Self.printItems }
        let (model, view) = try await workspace(fake, files: ["app.py": "x = 1\n"])
        caret(view, 1, 0)
        view.insertText("p")
        view.insertText("r")
        let shown = await waitFor { self.current(model) }
        XCTAssertTrue(shown, "a running server's list after two identifier characters")
        XCTAssertEqual(model.completion?.shown.map(\.label), ["print", "property"])
        XCTAssertNil(model.words, "the device's words don't show beside a server's list")
        XCTAssertEqual(fake.kinds, ["completion"], "asked once, after the debounce")
        model.acceptCompletion(0)
        XCTAssertNil(model.completion)
        XCTAssertEqual(try text(model), "x = 1\nprint")
        XCTAssertEqual(view.selections.first?.head, CodePos(line: 1, col: 5))
        XCTAssertTrue(model.undo())
        XCTAssertEqual(try text(model), "x = 1\npr", "the accept was one undo step of its own")
    }

    func testStaleCompletionNeverInsertsAtOldRange() async throws {
        let fake = FakeIntelligenceBackend()
        // The list's item replaces columns 0–2 of the line it was asked on (line 1).
        fake.completion = { request in
            let line = request.pos.line
            return #"{"incomplete":false,"items":[{"label":"print","insert":"print","snippet":false,"range":{"start":{"line":\#(line),"character":0},"end":{"line":\#(line),"character":2}}}]}"#
        }
        let (model, view) = try await workspace(fake, files: ["app.py": "x = 1\n"])
        caret(view, 1, 0)
        view.insertText("p")
        view.insertText("r")
        let shown = await waitFor { self.current(model) }
        XCTAssertTrue(shown)
        let listRevision = try XCTUnwrap(model.completion?.model.requestedAt)
        // The person presses Return on the software keyboard's other half: the caret is on line 2 now. The list closes
        // (Return isn't an identifier character); an accept of the old row now must apply nothing.
        let old = try XCTUnwrap(model.completion)
        model.dismissPopups()
        view.selectedTextRange = view.textRange(from: CodeTextPosition(line: 1, col: 2), to: CodeTextPosition(line: 1, col: 2))
        model.perform(.newLine)
        XCTAssertNotEqual(model.active?.revision, listRevision)
        model.completion = old
        let requests = fake.kinds.count
        model.acceptCompletion(0)
        XCTAssertEqual(try text(model), "x = 1\npr\n", "nothing was inserted at the old range")
        let asked = await waitFor { fake.kinds.count > requests }
        XCTAssertTrue(asked, "the list is asked again for the new revision")
    }

    func testAcceptOnAMovedBufferIsDropped() async throws {
        let fake = FakeIntelligenceBackend()
        fake.completion = { _ in Self.printItems }
        let (model, view) = try await workspace(fake, files: ["app.py": "x = 1\n"])
        caret(view, 1, 0)
        view.insertText("p")
        view.insertText("r")
        let shown = await waitFor { self.current(model) }
        XCTAssertTrue(shown)
        // Senko (or a project replace) changes the buffer under the list.
        let session = try XCTUnwrap(model.session)
        let tab = try XCTUnwrap(model.active)
        let edited = try session.edit(buffer: tab.buffer, revision: tab.revision,
                                      edits: [CodeTextEdit(start: CodePos(line: 0, col: 0), end: CodePos(line: 0, col: 0), text: "# ")],
                                      origin: .senko)
        model.engineEdited(buffer: tab.buffer, edited)
        let requests = fake.kinds.count
        model.acceptCompletion(0)
        XCTAssertEqual(try text(model), "# x = 1\npr", "the accept on a moved buffer applied nothing")
        let asked = await waitFor { fake.kinds.count > requests }
        XCTAssertTrue(asked, "and the list is asked again")
    }

    func testAcceptWithAutoImportIsOneUndoStep() async throws {
        let fake = FakeIntelligenceBackend()
        fake.completion = { _ in
            #"{"incomplete":false,"items":[{"label":"import_me","insert":"import_me","snippet":false,"additional":[{"range":{"start":{"line":0,"character":0},"end":{"line":0,"character":0}},"newText":"import x\n"}]}]}"#
        }
        let (model, view) = try await workspace(fake, files: ["app.py": "x = 1\n"])
        caret(view, 1, 0)
        view.insertText("i")
        view.insertText("m")
        let shown = await waitFor { self.current(model) }
        XCTAssertTrue(shown)
        model.acceptCompletion(0)
        XCTAssertEqual(try text(model), "import x\nx = 1\nimport_me")
        XCTAssertEqual(view.selections.first?.head, CodePos(line: 2, col: 9), "the caret after the insert, where it landed")
        XCTAssertTrue(model.undo())
        XCTAssertEqual(try text(model), "x = 1\nim", "the import and the insert went in as one step")
    }

    func testOlderAnswerNeverReplacesNewerList() async throws {
        let fake = FakeIntelligenceBackend()
        // The first request (for "pr") answers late; the second (for "pri") answers at once.
        fake.completion = { request in request.number == 1 ? Self.printItems : #"{"incomplete":false,"items":[{"label":"private","insert":"private","snippet":false}]}"# }
        fake.delay = { request in request.number == 1 ? 0.8 : 0 }
        let (model, view) = try await workspace(fake, files: ["app.py": "x = 1\n"])
        caret(view, 1, 0)
        view.insertText("p")
        view.insertText("r")
        let first = await waitFor { fake.kinds.count == 1 }
        XCTAssertTrue(first)
        view.insertText("i")
        let second = await waitFor { model.completion?.shown.map(\.label) == ["private"] }
        XCTAssertTrue(second, "the newer list shows")
        try await Task.sleep(for: .milliseconds(1_200))
        XCTAssertEqual(model.completion?.shown.map(\.label), ["private"], "the older, slower answer never replaced it")
        XCTAssertGreaterThanOrEqual(fake.cancelled.count, 1, "the older request was cancelled")
    }

    func testReturnAndTabUnchangedWithoutPopup() async throws {
        let fake = FakeIntelligenceBackend()
        let (model, view) = try await workspace(fake, files: ["app.py": "x = 1\n"])
        caret(view, 0, 5)
        XCTAssertFalse(model.popupShowing)
        model.perform(.newLine)
        XCTAssertEqual(try text(model), "x = 1\n\n", "Return breaks the line")
        model.perform(.insertTab)
        XCTAssertTrue(try text(model).hasPrefix("x = 1\n "), "Tab indents")
        let keys = CodeKeyCommands.commands(for: CodeCommands(model: model)).filter { $0.modifierFlags.isEmpty }.compactMap(\.input)
        XCTAssertFalse(keys.contains(UIKeyCommand.inputUpArrow), "no list: the plain arrows are the caret's")
        XCTAssertFalse(keys.contains(UIKeyCommand.inputDownArrow))
        XCTAssertFalse(keys.contains(UIKeyCommand.inputEscape))
    }

    func testReturnAndTabAcceptWhileTheListShows() async throws {
        let fake = FakeIntelligenceBackend()
        fake.completion = { _ in Self.printItems }
        let (model, view) = try await workspace(fake, files: ["app.py": "x = 1\n"])
        caret(view, 1, 0)
        view.insertText("p")
        view.insertText("r")
        let shown = await waitFor { self.current(model) }
        XCTAssertTrue(shown)
        view.insertText("\n")
        XCTAssertEqual(try text(model), "x = 1\nprint", "Return took the selected row, no line break")
        view.insertText(".")
        view.insertText("p")
        view.insertText("r")
        let again = await waitFor { self.current(model) }
        XCTAssertTrue(again)
        model.moveSelection(by: 1)
        model.perform(.insertTab)
        XCTAssertEqual(try text(model), "x = 1\nprint.property", "Tab took the row the arrow moved to")
    }

    func testHardwareKeysNavigatePopup() async throws {
        let fake = FakeIntelligenceBackend()
        fake.completion = { _ in Self.printItems }
        let (model, view) = try await workspace(fake, files: ["app.py": "x = 1\n"])
        let commands = CodeCommands(model: model)
        commands.connect(view)
        caret(view, 1, 0)
        view.insertText("p")
        view.insertText("r")
        let shown = await waitFor { self.current(model) }
        XCTAssertTrue(shown)
        let keys = CodeKeyCommands.commands(for: commands)
        let down = try XCTUnwrap(keys.first { $0.input == UIKeyCommand.inputDownArrow && $0.modifierFlags.isEmpty })
        let up = try XCTUnwrap(keys.first { $0.input == UIKeyCommand.inputUpArrow && $0.modifierFlags.isEmpty })
        let escape = try XCTUnwrap(keys.first { $0.input == UIKeyCommand.inputEscape })
        XCTAssertTrue(down.wantsPriorityOverSystemBehavior)
        commands.perform(key: down)
        XCTAssertEqual(model.completion?.selected, 1)
        commands.perform(key: down)
        XCTAssertEqual(model.completion?.selected, 1, "the last row stays selected")
        commands.perform(key: up)
        XCTAssertEqual(model.completion?.selected, 0)
        commands.perform(key: escape)
        XCTAssertNil(model.completion, "Esc closes the list")
        XCTAssertEqual(try text(model), "x = 1\npr")
    }

    func testResolveEvictedHandleAsksForTheListAgain() async throws {
        let fake = FakeIntelligenceBackend()
        fake.completion = { _ in #"{"incomplete":false,"items":[{"label":"print","insert":"print","snippet":false,"resolve":"h1"}]}"# }
        fake.resolveRefusal = "badRequest"
        let (model, view) = try await workspace(fake, files: ["app.py": "x = 1\n"])
        caret(view, 1, 0)
        view.insertText("p")
        view.insertText("r")
        let shown = await waitFor { self.current(model) }
        XCTAssertTrue(shown)
        let before = fake.kinds.filter { $0 == "completion" }.count
        model.acceptCompletion(0)
        let asked = await waitFor { fake.kinds.filter { $0 == "completion" }.count > before }
        XCTAssertTrue(asked, "an evicted handle asks for the list again")
        XCTAssertTrue(fake.kinds.contains("completionResolve"), "the item was resolved by its handle")
        XCTAssertEqual(try text(model), "x = 1\npr", "nothing went in")
    }

    func testResolveTheServerDoesNotOfferAppliesTheItemAsListed() async throws {
        let fake = FakeIntelligenceBackend()
        fake.completion = { _ in #"{"incomplete":false,"items":[{"label":"print","insert":"print","snippet":false,"resolve":"h1"}]}"# }
        fake.resolveRefusal = "noServer"
        let (model, view) = try await workspace(fake, files: ["app.py": "x = 1\n"])
        caret(view, 1, 0)
        view.insertText("p")
        view.insertText("r")
        let shown = await waitFor { self.current(model) }
        XCTAssertTrue(shown)
        model.acceptCompletion(0)
        let applied = await waitFor { (try? self.text(model)) == "x = 1\nprint" }
        XCTAssertTrue(applied, "a server that doesn't resolve: the item as listed goes in")
    }

    // MARK: Fix round 1: a pending accept is bound to where the list was made

    static let resolvable = #"{"incomplete":false,"items":[{"label":"print","insert":"print","snippet":false,"resolve":"h1"}]}"#

    /// Types "pr" on line 1 of "x = 1\n" with a running server whose resolve answers after `resolveDelay`, and accepts.
    private func acceptWithPendingResolve(_ fake: FakeIntelligenceBackend, resolveDelay: TimeInterval,
                                          files: [String: String] = ["app.py": "x = 1\n"],
                                          timeout: Duration? = nil) async throws -> (CodeWorkspaceModel, CodeTextView) {
        fake.completion = { _ in Self.resolvable }
        fake.delay = { request in request.kind == "completionResolve" ? resolveDelay : 0 }
        let (model, view) = try await workspace(fake, files: files)
        caret(view, 1, 0)
        view.insertText("p")
        view.insertText("r")
        let shown = await waitFor { self.current(model) }
        XCTAssertTrue(shown)
        if let timeout { model.language?.requestTimeout = timeout }
        model.acceptCompletion(0)
        let asked = await waitFor { fake.kinds.contains("completionResolve") }
        XCTAssertTrue(asked, "the item is being resolved")
        return (model, view)
    }

    /// Final fix wave (ruling 4): the list's refilter for the typing runs off the main thread with the same safety rules
    /// as Android: a list being refiltered can't be accepted (Return closes it and does what it always does), and a late
    /// refilter never lands on a newer list.
    func testOffMainRefilterIsNeverAcceptedNorLandsOnANewerList() async throws {
        let fake = FakeIntelligenceBackend()
        let newer = #"{"incomplete":false,"items":[{"label":"prism","insert":"prism","snippet":false}]}"#
        fake.completion = { $0.ordinal == 1 ? Self.printItems : newer }
        let (model, view) = try await workspace(fake, files: ["app.py": "x = 1\n"])
        defer { CodeWorkspaceModel.refilterDelayForTests = nil }
        caret(view, 1, 0)
        view.insertText("p")
        view.insertText("r")
        let listed = await waitFor { model.completion != nil }
        XCTAssertTrue(listed)
        let first = try XCTUnwrap(model.completion?.list)
        CodeWorkspaceModel.refilterDelayForTests = .milliseconds(700)
        view.insertText("i")
        XCTAssertEqual(model.completion?.refiltering, true, "the old rows stay while it refilters")
        // The newer answer (asked after the debounce) comes before the late refilter lands.
        let replaced = await waitFor { (model.completion?.list ?? first) != first }
        XCTAssertTrue(replaced, "the newer list shows")
        XCTAssertEqual(model.completion?.shown.map(\.label), ["prism"])
        try await Task.sleep(for: .milliseconds(900))
        XCTAssertEqual(model.completion?.shown.map(\.label), ["prism"], "the late refilter of the older list never landed")
        XCTAssertEqual(model.completion?.refiltering, false)
        // Typing again, then Return while the refilter runs: nothing is accepted; the key does what it always does.
        view.insertText("s")
        XCTAssertEqual(model.completion?.refiltering, true)
        XCTAssertFalse(model.acceptSelected(), "a list being refiltered is never accepted")
        XCTAssertNil(model.completion)
        XCTAssertEqual(try text(model), "x = 1\npris")
    }

    func testPendingAcceptIsDroppedWhenTheCaretMoves() async throws {
        let fake = FakeIntelligenceBackend()
        let (model, view) = try await acceptWithPendingResolve(fake, resolveDelay: 0.6)
        // A tap elsewhere while the resolve is out.
        caret(view, 0, 1)
        try await Task.sleep(for: .milliseconds(1_200))
        XCTAssertEqual(try text(model), "x = 1\npr", "nothing goes in where the caret went")
    }

    func testPendingAcceptIsDroppedAfterTheTimeoutWhenTheCaretMoved() async throws {
        let fake = FakeIntelligenceBackend()
        fake.completion = { _ in Self.resolvable }
        let (model, view) = try await acceptWithPendingResolve(fake, resolveDelay: 5, files: ["app.py": "x = 1\n"],
                                                               timeout: .milliseconds(400))
        caret(view, 0, 1)
        try await Task.sleep(for: .milliseconds(1_000))
        XCTAssertEqual(try text(model), "x = 1\npr", "a resolve that timed out never applies at a moved caret")
    }

    func testPendingAcceptIsDroppedByATabSwitch() async throws {
        let fake = FakeIntelligenceBackend()
        let (model, view) = try await acceptWithPendingResolve(fake, resolveDelay: 0.6, files: ["app.py": "x = 1\n", "other.py": "y = 2\n"])
        defer { withExtendedLifetime(view) {} }
        let app = try XCTUnwrap(model.activeTab)
        await model.open("other.py")
        model.activate(app)
        try await Task.sleep(for: .milliseconds(1_200))
        XCTAssertEqual(try text(model), "x = 1\npr", "another tab (and back) cancels the accept")
    }

    func testResolvedItemIsApplied() async throws {
        let fake = FakeIntelligenceBackend()
        fake.resolve = { _ in #"{"label":"print","insert":"print_resolved","snippet":false}"# }
        let (model, view) = try await acceptWithPendingResolve(fake, resolveDelay: 0.2)
        defer { withExtendedLifetime(view) {} }
        _ = await waitFor { (try? self.text(model)) == "x = 1\nprint_resolved" }
        XCTAssertEqual(try text(model), "x = 1\nprint_resolved", "nothing moved: the resolved item goes in")
    }

    func testReturnOnAnOutOfDateListIsTheEditorsReturn() async throws {
        let fake = FakeIntelligenceBackend()
        fake.completion = { _ in Self.printItems }
        let (model, view) = try await workspace(fake, files: ["app.py": "x = 1\n"])
        caret(view, 1, 0)
        view.insertText("p")
        view.insertText("r")
        let shown = await waitFor { self.current(model) }
        XCTAssertTrue(shown)
        // The buffer moves under the list (another edit): the list is out of date.
        let session = try XCTUnwrap(model.session)
        let tab = try XCTUnwrap(model.active)
        let edited = try session.edit(buffer: tab.buffer, revision: tab.revision,
                                      edits: [CodeTextEdit(start: CodePos(line: 0, col: 0), end: CodePos(line: 0, col: 0), text: "#")],
                                      origin: .senko)
        model.engineEdited(buffer: tab.buffer, edited)
        view.insertText("\n")
        XCTAssertEqual(try text(model), "#x = 1\npr\n", "Return breaks the line; the old list closed")
        XCTAssertNil(model.completion)
    }

    func testARestingPointerNeverClosesTheList() async throws {
        let fake = FakeIntelligenceBackend()
        fake.completion = { _ in Self.printItems }
        let (model, view) = try await workspace(fake, files: ["app.py": "x = 1\n"])
        caret(view, 1, 0)
        view.insertText("p")
        view.insertText("r")
        let shown = await waitFor { self.current(model) }
        XCTAssertTrue(shown)
        model.showHover(at: CodePos(line: 0, col: 0), pointer: true)
        XCTAssertNotNil(model.completion, "the list stays")
        XCTAssertNil(model.hover)
    }

    func testSignatureBannerBoldsActiveParameter() async throws {
        let fake = FakeIntelligenceBackend()
        fake.signature = { _ in #"{"signatures":[{"label":"f(alpha, beta)","parameters":[{"label":"alpha","start":2,"end":7},{"label":"beta","start":9,"end":13}]}],"activeSignature":0,"activeParameter":1}"# }
        let (model, view) = try await workspace(fake, files: ["app.py": "x = 1\n"])
        caret(view, 1, 0)
        view.insertText("f")
        view.insertText("(")
        let shown = await waitFor { model.signature != nil }
        XCTAssertTrue(shown, "signature help on (")
        let help = try XCTUnwrap(model.signature?.help.shown)
        let parts = CodeSignatureBanner.parts(help.signature.label, parameter: help.parameter)
        XCTAssertEqual(parts.before, "f(alpha, ")
        XCTAssertEqual(parts.bold, "beta")
        XCTAssertEqual(parts.after, ")")
        // Offsets inside a surrogate pair, past the end, or reversed never split a character or bold nothing wrongly.
        let odd = CodeSignatureBanner.parts("g(😀x)", parameter: .init(label: "x", start: 3, end: 99))
        XCTAssertEqual(odd.before + odd.bold + odd.after, CodeServerText.shown("g(😀x)", bytes: 1_024), "nothing lost or split")
        XCTAssertEqual(odd.before, "g(", "an offset inside a surrogate pair moves to the pair's start")
        // Hidden characters in a server's label are shown, not obeyed.
        let hostile = CodeSignatureBanner.parts("f(\u{202E}x)", parameter: nil)
        XCTAssertTrue(hostile.before.contains("\\u{202E}"))
        view.insertText(")")
        XCTAssertNil(model.signature, "hidden on )")
    }

    func testNoServerKeepsWordsAndHasNoSignatureHelp() async throws {
        let fake = FakeIntelligenceBackend()
        let (model, view) = try await workspace(fake, files: ["app.py": "print_value = 1\n"], running: false)
        caret(view, 1, 0)
        view.insertText("p")
        view.insertText("r")
        let words = await waitFor { model.words != nil }
        XCTAssertTrue(words, "no server: the device's words")
        view.insertText("(")
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertNil(model.signature)
        XCTAssertNil(model.completion)
        XCTAssertEqual(fake.kinds, [], "no server is asked anything")
    }

    func testNothingPlansStartsOrStopsAServer() async throws {
        let fake = FakeIntelligenceBackend()
        fake.completion = { _ in Self.printItems }
        fake.hover = { _ in #"{"parts":[{"text":"doc"}]}"# }
        fake.signature = { _ in #"{"signatures":[{"label":"f(a)","parameters":[{"label":"a","start":2,"end":3}]}]}"# }
        let (model, view) = try await workspace(fake, files: ["app.py": "x = 1\n"])
        caret(view, 1, 0)
        for character in "pr(" { view.insertText(String(character)) }
        _ = await waitFor { model.signature != nil }
        model.showHover()
        _ = await waitFor { model.hover?.loading == false }
        model.refreshDiagnostics()
        try await Task.sleep(for: .milliseconds(300))
        await model.close(answered: true)
        XCTAssertEqual(fake.lifecycle.filter { $0 != .lspStop }, [], "no plan, start or sync-and-restart")
        XCTAssertEqual(fake.lifecycle.filter { $0 == .lspStop }.count, 1, "only the project's close stops the server")
    }

    /// Measured locally on the `Senko Code Tests` simulator (not CI). Final fix wave (ruling 4): the keys come 200 ms
    /// apart (longer than the 150 ms debounce), so each one lands while the previous key's completion request waits on
    /// the slow server (5 s), and a 2,000-item list from the first answer follows the typing meanwhile. The test asserts
    /// that a request was waiting and the list was showing at the keys, then that each key reaches the buffer and returns
    /// within a frame. Android twin: CodeCompletionTest.typingDuringSlowCompletionStaysFast.
    func testTypingDuringSlowCompletionStaysFast() async throws {
        let fake = FakeIntelligenceBackend()
        let word = "print_value_and_more_letters_x"
        let items = (0..<2_000).map { "{\"label\":\"\(word)\($0)\",\"insert\":\"\(word)\($0)\",\"snippet\":false}" }
        fake.completion = { _ in "{\"incomplete\":true,\"items\":[\(items.joined(separator: ","))]}" }
        fake.delay = { $0.kind == "completion" && $0.ordinal > 1 ? 5 : 0 }
        let (model, view) = try await workspace(fake, files: ["app.py": "x = 1\n"])
        caret(view, 1, 0)
        view.insertText("p")
        view.insertText("r")
        let listed = await waitFor { model.completion != nil }
        XCTAssertTrue(listed, "the first answer's list shows")
        // Where a key's time could go: refiltering the 2,000 items alone, on the main thread.
        if let listModel = model.completion?.model {
            let filters = (2...word.count).map { n -> Double in
                let start = CFAbsoluteTimeGetCurrent()
                _ = listModel.filtered(prefix: String(word.prefix(n)))
                return (CFAbsoluteTimeGetCurrent() - start) * 1_000
            }.sorted()
            print("CODE-METRIC refilter 2000 items p95 \(String(format: "%.2f", filters[Int(Double(filters.count - 1) * 0.95)])) ms")
        }
        var times: [Double] = []
        var inFlight = 0
        var listShowing = 0
        for character in word.dropFirst(2) {
            try await Task.sleep(for: .milliseconds(200))
            if fake.waitingCompletions > 0 { inFlight += 1 }
            if model.completion != nil { listShowing += 1 }
            let start = CFAbsoluteTimeGetCurrent()
            view.insertText(String(character))
            times.append((CFAbsoluteTimeGetCurrent() - start) * 1_000)
        }
        let sorted = times.sorted()
        let p95 = sorted[Int(Double(sorted.count - 1) * 0.95)]
        print("CODE-METRIC typing p95 \(String(format: "%.2f", p95)) ms, max \(String(format: "%.2f", sorted.last ?? 0)) ms over \(times.count) keystrokes, request waiting at \(inFlight), list showing at \(listShowing)")
        XCTAssertEqual(try text(model), "x = 1\n\(word)", "every character reached the buffer")
        XCTAssertGreaterThanOrEqual(inFlight, times.count - 2, "a completion request was waiting on the slow server at the keys")
        XCTAssertGreaterThanOrEqual(listShowing, times.count - 2, "the list followed the typing")
        XCTAssertGreaterThanOrEqual(fake.kinds.filter { $0 == "completion" }.count, 10, "requests were sent during the loop")
        XCTAssertLessThan(p95, 16, "each keystroke reaches the buffer within a frame")
    }
}

/// The server side of the engine, scripted: a running Pyright row, SE_LSP_REQUEST tickets answered through the wait loop
/// with what `completion` / `signature` / `hover` give (after `delay`), SE_LSP_DIAGNOSTICS with `diagnosticsJSON`; the
/// device's own actions (words, outline, the stop on close) go to the real engine. Records every request's kind, every
/// cancel and every plan/start/stop.
final class FakeIntelligenceBackend: CodeLspBackend, @unchecked Sendable {
    struct Request {
        let number: Int
        /// This request's place among the requests of its kind (1 for the first completion).
        var ordinal = 1
        let kind: String
        let pos: CodePos
        let revision: UInt64
    }

    private let lock = NSLock()
    private var real: CodeLspBackend?
    private var queued: [String] = []
    private var ticket: UInt64 = 0
    private(set) var kinds: [String] = []
    private(set) var cancelled: [UInt64] = []
    private(set) var lifecycle: [CodeAction] = []
    private(set) var diagnosticsReads = 0
    /// Slow completion requests not answered yet.
    private var slowCompletions: Set<UInt64> = []
    /// Completion requests waiting on the slow server now (neither answered nor cancelled).
    var waitingCompletions: Int { lock.withLock { slowCompletions.subtracting(cancelled).count } }
    var completion: (Request) -> String = { _ in #"{"incomplete":false,"items":[]}"# }
    var signature: (Request) -> String = { _ in "null" }
    var hover: (Request) -> String = { _ in "null" }
    var resolve: (Request) -> String = { _ in "null" }
    var delay: (Request) -> TimeInterval = { _ in 0 }
    /// A refusal for every resolve (an evicted handle is `badRequest`).
    var resolveRefusal: String?
    var diagnosticsJSON = #"{"diagnostics":[],"truncated":false}"#
    /// How long each diagnostics read takes (seconds).
    var diagnosticsDelay: TimeInterval = 0

    func attach(_ real: CodeLspBackend) -> FakeIntelligenceBackend {
        lock.withLock { self.real = real }
        return self
    }

    func push(_ event: String) { lock.withLock { queued.append(event) } }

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
            let object = (try? JSONSerialization.jsonObject(with: json) as? [String: Any]) ?? [:]
            lock.withLock { cancelled.append((object["ticket"] as? NSNumber)?.uint64Value ?? 0) }
            return Data()
        case .lspDiagnostics:
            let wait = lock.withLock { () -> TimeInterval in
                diagnosticsReads += 1
                return diagnosticsDelay
            }
            // A slow read holds its engine thread, as a real one does.
            if wait > 0 { Thread.sleep(forTimeInterval: wait) }
            return lock.withLock { Data(diagnosticsJSON.utf8) }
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
        let pos = object["pos"] as? [String: Any] ?? [:]
        let revision = (object["revision"] as? NSNumber)?.uint64Value ?? 0
        let (number, ordinal, ticket) = lock.withLock { () -> (Int, Int, UInt64) in
            kinds.append(kind)
            self.ticket += 1
            return (kinds.count, kinds.filter { $0 == kind }.count, self.ticket)
        }
        let request = Request(number: number, ordinal: ordinal, kind: kind, pos: CodePos(line: (pos["line"] as? NSNumber)?.uint32Value ?? 0,
                                                                       col: (pos["col"] as? NSNumber)?.uint32Value ?? 0),
                              revision: revision)
        if kind == "completionResolve", let refusal = resolveRefusal {
            throw CodeNative.BridgeError(status: CodeNative.Status.invalid, code: refusal, message: "x")
        }
        let result: String
        switch kind {
        case "completion": result = completion(request)
        case "signatureHelp": result = signature(request)
        case "hover": result = hover(request)
        case "completionResolve": result = resolve(request)
        default: result = "null"
        }
        let wait = delay(request)
        let event = "{\"type\":\"result\",\"client\":9,\"ticket\":\(ticket),\"revision\":\(revision),\"stale\":false,\"result\":\(result)}"
        if wait > 0, kind == "completion" { lock.withLock { _ = slowCompletions.insert(ticket) } }
        DispatchQueue.global().asyncAfter(deadline: .now() + wait) { [weak self] in
            guard let self else { return }
            let gone = self.lock.withLock { () -> Bool in
                self.slowCompletions.remove(ticket)
                return self.cancelled.contains(ticket)
            }
            if !gone { self.push(event) }
        }
        return Data("{\"ticket\":\(ticket)}".utf8)
    }
}
