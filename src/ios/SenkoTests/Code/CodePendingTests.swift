import XCTest
@testable import Senko

/// Code's lock (Phase 3 Task 7) on a real engine: an edit of a file the person is typing in (within 10 s, or with unsaved
/// changes) waits as a suggestion and the buffer stays theirs; a keystroke between the check and the write makes the
/// engine refuse it, and it waits too; Accept matches it again (or finds it out of date), Reject leaves the file; typing
/// is never paused. Android twin: code/senko/CodePendingTest.kt.
@MainActor
final class CodePendingTests: XCTestCase {
    private typealias S = AgentScript
    private var fx: CodeSenkoFixture!
    private var harness: AgentLoopHarness?

    override func setUp() async throws {
        fx = try CodeSenkoFixture(name: "CodePendingTests", guestVisible: false)
    }

    override func tearDown() async throws {
        CodeFileTools.beforeApplyForTests = nil
        CodeFileTools.beforeSaveForTests = nil
        await fx.tearDown()
        fx = nil
        EditorDocumentCatalog.reset()
        await harness?.stop()
        harness = nil
    }

    private func call(_ host: CodeEditorHost, _ name: String, _ args: [String: Any], id: String = "t1") async -> EditorHostToolResult {
        await EditorToolCall.$id.withValue(id) { await host.handle(name: name, argumentsJSON: codeArgs(args)) }
    }

    private func buffer(_ model: CodeWorkspaceModel, _ path: String) throws -> UInt64 {
        try XCTUnwrap(model.tabs.first { $0.path == path }?.buffer)
    }

    /// The person types `text` at `line`, `col` of `path` (an editor command, as the keyboard sends it).
    @discardableResult
    private func type(_ host: CodeEditorHost, _ buffer: UInt64, _ text: String, line: UInt32 = 0, col: UInt32 = 0) throws -> CodeCommandResult {
        let info = try host.session.info(buffer: buffer)
        return try host.session.command(CodeCommandRequest(buffer: buffer, revision: info.revision,
                                                           selections: [CodeSel(caret: CodePos(line: line, col: col))],
                                                           command: .insert(text)))
    }

    private func save(_ host: CodeEditorHost, _ buffer: UInt64) async throws {
        let session = host.session
        _ = try await CodeWorkspaceModel.offMain { try session.save(buffer: buffer, force: true) }.get()
    }

    // MARK: The rule

    /// Typed 9 s ago (saved): the edit waits; the buffer is the person's.
    func testRecentTypingMakesEditPending() async throws {
        let recent = try await fx.project("Recent", ["a.txt": "one\ntwo\n"])
        let (model, host) = try await fx.workspace(recent, open: ["a.txt"])
        let b = try buffer(model, "a.txt")
        try type(host, b, "x")
        try await save(host, b)
        host.pending.now = { .now + .seconds(9) }
        let edit = await call(host, "file_edit", ["path": "a.txt", "old_string": "two", "new_string": "TWO"])
        XCTAssertTrue(edit.text.hasPrefix("pending_suggestion: The user is editing a.txt."), edit.text)
        XCTAssertEqual(try host.session.wholeText(buffer: b), "xone\ntwo\n", "the buffer is unchanged")
        XCTAssertEqual(host.pending.pending(path: "a.txt").count, 1)
        XCTAssertEqual(host.cards.latest(forProvider: "t1")?.diff?.state, .pending)
        XCTAssertEqual(host.cards.latest(forProvider: "t1")?.diff?.added, 1)
        let note = await host.contextNote()
        XCTAssertTrue(note.contains("Waiting suggestions: 1"), "the note says how many wait")
    }

    /// Typed 11 s ago and saved: the edit lands.
    func testOldTypingAppliesDirectly() async throws {
        let recent = try await fx.project("Old", ["a.txt": "one\ntwo\n"])
        let (model, host) = try await fx.workspace(recent, open: ["a.txt"])
        let b = try buffer(model, "a.txt")
        try type(host, b, "x")
        try await save(host, b)
        host.pending.now = { .now + .seconds(11) }
        let edit = await call(host, "file_edit", ["path": "a.txt", "old_string": "two", "new_string": "TWO"])
        XCTAssertTrue(edit.success && edit.text.hasPrefix("Edited a.txt"), edit.text)
        XCTAssertEqual(try host.session.wholeText(buffer: b), "xone\nTWO\n")
        XCTAssertTrue(host.pending.all.isEmpty)
        XCTAssertEqual(host.cards.latest(forProvider: "t1")?.diff?.state, .applied)
    }

    /// Unsaved changes, typed 30 s ago: the edit waits.
    func testUnsavedEditsMakeEditPending() async throws {
        let recent = try await fx.project("Unsaved", ["a.txt": "one\ntwo\n"])
        let (model, host) = try await fx.workspace(recent, open: ["a.txt"])
        let b = try buffer(model, "a.txt")
        try type(host, b, "x")
        host.pending.now = { .now + .seconds(30) }
        XCTAssertTrue(try host.session.info(buffer: b).dirty)
        let write = await call(host, "file_write", ["path": "a.txt", "content": "replaced\n"])
        XCTAssertTrue(write.text.hasPrefix("pending_suggestion"), write.text)
        XCTAssertEqual(try host.session.wholeText(buffer: b), "xone\ntwo\n")
        XCTAssertEqual(fx.text(recent, "a.txt"), "one\ntwo\n", "nothing reached the disk")
    }

    /// Review Focus 2: a keystroke between the check and the write. The engine refuses the stale edit, it waits, and the
    /// typed character is in the buffer at the person's revision.
    func testTypingDuringApplyBecomesPending() async throws {
        let recent = try await fx.project("Race", ["a.txt": "one\ntwo\n"])
        let (model, host) = try await fx.workspace(recent, open: ["a.txt"])
        let b = try buffer(model, "a.txt")
        var typed: CodeCommandResult?
        CodeFileTools.beforeApplyForTests = { [weak self] buffer in
            guard typed == nil, let self else { return }
            typed = try? self.type(host, buffer, "Z")
        }
        let edit = await call(host, "file_edit", ["path": "a.txt", "old_string": "two", "new_string": "TWO"])
        let mine = try XCTUnwrap(typed, "the person typed between the check and the write")
        XCTAssertTrue(edit.text.hasPrefix("pending_suggestion: The user is editing a.txt. Your change is waiting for them to accept or reject; don't repeat it."), edit.text)
        XCTAssertEqual(try host.session.wholeText(buffer: b), "Zone\ntwo\n", "the typing is intact, Senko's edit isn't in")
        XCTAssertEqual(try host.session.info(buffer: b).revision, mine.revision, "the revision is the person's")
        XCTAssertEqual(host.pending.all.count, 1)
        XCTAssertEqual(host.cards.latest(forProvider: "t1")?.diff?.state, .pending)

        // Accept puts it in on top of the typing.
        let id = try XCTUnwrap(host.pending.all.first?.id)
        guard case .applied = await host.pending.accept(id) else { return XCTFail("accept applies") }
        XCTAssertEqual(try host.session.wholeText(buffer: b), "Zone\nTWO\n")
    }

    // MARK: Accept and reject

    func testAcceptAppliesAndRejectLeavesFile() async throws {
        let recent = try await fx.project("Accept", ["a.txt": "one\ntwo\nthree\n"])
        let (model, host) = try await fx.workspace(recent, open: ["a.txt"])
        let b = try buffer(model, "a.txt")
        try type(host, b, "x")
        _ = await call(host, "file_edit", ["path": "a.txt", "old_string": "two", "new_string": "TWO"], id: "e1")
        _ = await call(host, "file_edit", ["path": "a.txt", "old_string": "three", "new_string": "THREE"], id: "e2")
        XCTAssertEqual(host.pending.all.map { host.cards.record($0.cardID)?.providerID }, ["e1", "e2"])

        let first = try XCTUnwrap(host.pending.all.first?.id)
        let before = try host.session.info(buffer: b).revision
        guard case .applied(let revision) = await host.pending.accept(first) else { return XCTFail("accept applies") }
        XCTAssertEqual(revision, before + 1, "one edit")
        XCTAssertEqual(try host.session.wholeText(buffer: b), "xone\nTWO\nthree\n")
        XCTAssertEqual(fx.text(recent, "a.txt"), "xone\nTWO\nthree\n", "saved")
        XCTAssertEqual(host.cards.latest(forProvider: "e1")?.diff?.state, .accepted)

        let second = try XCTUnwrap(host.pending.all.first?.id)
        host.pending.reject(second)
        XCTAssertEqual(try host.session.wholeText(buffer: b), "xone\nTWO\nthree\n", "reject writes nothing")
        XCTAssertEqual(host.cards.latest(forProvider: "e2")?.diff?.state, .rejected)
        XCTAssertTrue(host.pending.all.isEmpty)
    }

    /// The person changed the lines the suggestion's old_string matched: Accept is out of date and writes nothing.
    func testAcceptAfterConflictingTypingIsOutOfDate() async throws {
        let recent = try await fx.project("Conflict", ["a.txt": "one\ntwo\n"])
        let (model, host) = try await fx.workspace(recent, open: ["a.txt"])
        let b = try buffer(model, "a.txt")
        try type(host, b, "x")
        _ = await call(host, "file_edit", ["path": "a.txt", "old_string": "two", "new_string": "TWO"])
        try type(host, b, "!", line: 1, col: 1) // "t!wo"
        let text = try host.session.wholeText(buffer: b)
        let revision = try host.session.info(buffer: b).revision
        let id = try XCTUnwrap(host.pending.all.first?.id)
        let outcome = await host.pending.accept(id)
        XCTAssertEqual(outcome, .outOfDate)
        XCTAssertEqual(try host.session.wholeText(buffer: b), text, "nothing written")
        XCTAssertEqual(try host.session.info(buffer: b).revision, revision)
        XCTAssertEqual(host.cards.latest(forProvider: "t1")?.diff?.state, .outOfDate)
        XCTAssertTrue(host.pending.all.isEmpty)
    }

    // MARK: Never paused

    /// During a turn that edits two files, the person's commands in a third file and in an edited file's untouched lines
    /// land at once: nothing refuses them.
    func testTypingIsNeverPaused() async throws {
        let h = AgentLoopHarness()
        await h.start()
        harness = h
        let recent = try await fx.project("Paused", ["a.txt": "a1\na2\na3\n", "b.txt": "b1\n", "c.txt": "c1\n"])
        let (model, host) = try await fx.workspace(recent, loadVM: { _ in h.vm }, open: ["a.txt", "b.txt", "c.txt"])
        let a = try buffer(model, "a.txt"), c = try buffer(model, "c.txt")
        var landed: [UInt64] = []
        var refused: [Error] = []
        var sawEditing = false
        CodeFileTools.beforeSaveForTests = { [weak self] _ in
            guard let self else { return }
            sawEditing = sawEditing || host.state.senkoEditing
            for (buffer, line) in [(c, UInt32(0)), (a, UInt32(2))] {
                do { landed.append(try self.type(host, buffer, "k", line: line).revision) } catch { refused.append(error) }
            }
        }
        h.provider.script(
            .reply(S.tool("e1", "file_edit", ["tool_title": "e", "path": "a.txt", "old_string": "a1", "new_string": "A1"]) + [S.toolUse]),
            .reply(S.tool("e2", "file_edit", ["tool_title": "e", "path": "b.txt", "old_string": "b1", "new_string": "B1"]) + [S.toolUse]),
            .reply(S.text("done") + [S.endTurn]))
        h.vm.inputText = "edit"
        h.vm.send()
        let ended = await h.waitUntil(timeout: 30) { !host.outcomesForTests.isEmpty }
        XCTAssertTrue(ended)
        XCTAssertTrue(refused.isEmpty, "no keystroke was refused: \(refused)")
        XCTAssertEqual(landed.count, 4, "every keystroke landed")
        XCTAssertTrue(sawEditing, "Senko was editing meanwhile")
        XCTAssertEqual(try host.session.wholeText(buffer: c), "kkc1\n")
        XCTAssertEqual(try host.session.wholeText(buffer: a), "A1\na2\nkka3\n")
        XCTAssertFalse(host.state.senkoEditing)
    }
}
