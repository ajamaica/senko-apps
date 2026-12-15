import UIKit
import XCTest
@testable import Senko

/// Code's cards and Undo (Phase 3 Task 7) on a real engine: a diff card's Undo (the engine's own at Senko's revision,
/// otherwise by its hunks, keeping the person's typing elsewhere and refusing where they typed into Senko's change), the
/// panel's one Undo per message (all files or none, only the latest message), the cards kept per project and drawn by
/// tool-use id only while the project's host is attached, and every card button with an icon. Android twin:
/// code/senko/cards/CodeCardsTest.kt.
@MainActor
final class CodeCardsTests: XCTestCase {
    private typealias S = AgentScript
    private var fx: CodeSenkoFixture!
    private var harness: AgentLoopHarness?

    override func setUp() async throws {
        fx = try CodeSenkoFixture(name: "CodeCardsTests", guestVisible: false)
    }

    override func tearDown() async throws {
        await fx.tearDown()
        fx = nil
        EditorDocumentCatalog.reset()
        await harness?.stop()
        harness = nil
    }

    private func call(_ host: CodeEditorHost, _ name: String, _ args: [String: Any], id: String) async -> EditorHostToolResult {
        await EditorToolCall.$id.withValue(id) { await host.handle(name: name, argumentsJSON: codeArgs(args)) }
    }

    private func buffer(_ model: CodeWorkspaceModel, _ path: String) throws -> UInt64 {
        try XCTUnwrap(model.tabs.first { $0.path == path }?.buffer)
    }

    @discardableResult
    private func type(_ host: CodeEditorHost, _ buffer: UInt64, _ text: String, line: UInt32, col: UInt32 = 0) throws -> CodeCommandResult {
        let info = try host.session.info(buffer: buffer)
        return try host.session.command(CodeCommandRequest(buffer: buffer, revision: info.revision,
                                                           selections: [CodeSel(caret: CodePos(line: line, col: col))],
                                                           command: .insert(text)))
    }

    /// Fifty lines, `line1` … `line50`.
    private static let fifty = (1...50).map { "line\($0)" }.joined(separator: "\n") + "\n"

    private func lines(_ host: CodeEditorHost, _ buffer: UInt64) throws -> [String] {
        try host.session.wholeText(buffer: buffer).components(separatedBy: "\n")
    }

    /// One message's edits, through the host as the chat drives it (begin, the calls, end), and the panel's Undo worked out.
    private func message(_ host: CodeEditorHost, outcome: EditorMessageOutcome = .completed,
                         _ calls: [(String, [String: Any], String)]) async {
        host.beginMessage()
        for (name, args, id) in calls {
            let result = await call(host, name, args, id: id)
            XCTAssertTrue(result.success, result.text)
        }
        host.endMessage(outcome)
        await host.messageUndoCheck?.value
    }

    // MARK: A card's Undo

    func testUndoAtSameRevisionUsesEngineUndo() async throws {
        let recent = try await fx.project("Engine", ["a.txt": Self.fifty])
        let (model, host) = try await fx.workspace(recent, open: ["a.txt"])
        let b = try buffer(model, "a.txt")
        let edit = await call(host, "file_edit", ["path": "a.txt", "old_string": "line10\n", "new_string": "TEN\n"], id: "e1")
        XCTAssertTrue(edit.success, edit.text)
        let card = try XCTUnwrap(host.cards.latest(forProvider: "e1")?.diff)
        XCTAssertEqual(card.state, .applied)
        XCTAssertEqual(card.revisionAfter, try host.session.info(buffer: b).revision)
        XCTAssertEqual(card.added, 1)
        XCTAssertEqual(card.removed, 1)
        await host.undoCard(host.cards.keys(forProvider: "e1").last ?? "")
        XCTAssertEqual(host.engineUndosForTests, 1, "the engine's own undo")
        XCTAssertEqual(try host.session.wholeText(buffer: b), Self.fifty)
        XCTAssertEqual(fx.text(recent, "a.txt"), Self.fifty, "saved")
        XCTAssertEqual(host.cards.latest(forProvider: "e1")?.diff?.state, .undone)
    }

    /// Review Focus 4: Senko changes line 10, the person then types on line 40; Undo takes back line 10 only, the typing
    /// stays, in one new revision.
    func testUndoAfterUserTypingRevertsOnlySenko() async throws {
        let recent = try await fx.project("Typed", ["a.txt": Self.fifty])
        let (model, host) = try await fx.workspace(recent, open: ["a.txt"])
        let b = try buffer(model, "a.txt")
        _ = await call(host, "file_edit", ["path": "a.txt", "old_string": "line10\n", "new_string": "TEN\n"], id: "e1")
        try type(host, b, "typed ", line: 39)
        let revision = try host.session.info(buffer: b).revision
        await host.undoCard(host.cards.keys(forProvider: "e1").last ?? "")
        let now = try lines(host, b)
        XCTAssertEqual(now[9], "line10", "Senko's change is back")
        XCTAssertEqual(now[39], "typed line40", "the typing stays")
        XCTAssertEqual(try host.session.info(buffer: b).revision, revision + 1, "one new revision")
        XCTAssertEqual(host.engineUndosForTests, 0)
        XCTAssertEqual(host.cards.latest(forProvider: "e1")?.diff?.state, .undone)
    }

    /// The person typed inside Senko's change: Undo is refused and nothing changes.
    func testUndoInsideTypedHunkIsRefused() async throws {
        let recent = try await fx.project("Inside", ["a.txt": Self.fifty])
        let (model, host) = try await fx.workspace(recent, open: ["a.txt"])
        let b = try buffer(model, "a.txt")
        _ = await call(host, "file_edit", ["path": "a.txt", "old_string": "line10\n", "new_string": "TEN\n"], id: "e1")
        try type(host, b, "X", line: 9, col: 1) // "TXEN"
        let text = try host.session.wholeText(buffer: b)
        let revision = try host.session.info(buffer: b).revision
        await host.undoCard(host.cards.keys(forProvider: "e1").last ?? "")
        XCTAssertEqual(host.cards.latest(forProvider: "e1")?.diff?.state, .undoRefused)
        XCTAssertEqual(try host.session.wholeText(buffer: b), text, "nothing written")
        XCTAssertEqual(try host.session.info(buffer: b).revision, revision)
    }

    /// A deleted line has no new lines to find: its context finds it, and the line comes back.
    func testUndoOfDeletionHunkUsesContext() async throws {
        let recent = try await fx.project("Deletion", ["a.txt": Self.fifty])
        let (model, host) = try await fx.workspace(recent, open: ["a.txt"])
        let b = try buffer(model, "a.txt")
        _ = await call(host, "file_edit", ["path": "a.txt", "old_string": "line10\n", "new_string": ""], id: "e1")
        let card = try XCTUnwrap(host.cards.latest(forProvider: "e1")?.diff)
        XCTAssertEqual(card.hunks.first?.new, [])
        XCTAssertEqual(card.hunks.first?.old, ["line10"])
        try type(host, b, "typed ", line: 38)
        await host.undoCard(host.cards.keys(forProvider: "e1").last ?? "")
        let now = try lines(host, b)
        XCTAssertEqual(now[9], "line10")
        XCTAssertEqual(now[39], "typed line40")
        XCTAssertEqual(now.count, 51)
    }

    // MARK: The panel's Undo

    func testMessageUndoRevertsEveryFile() async throws {
        let recent = try await fx.project("Message", ["a.txt": Self.fifty, "b.txt": "b1\nb2\n"])
        let (model, host) = try await fx.workspace(recent, open: ["a.txt", "b.txt"])
        let a = try buffer(model, "a.txt"), b = try buffer(model, "b.txt")
        await message(host, [("file_edit", ["path": "a.txt", "old_string": "line10", "new_string": "TEN"], "e1"),
                             ("file_edit", ["path": "b.txt", "old_string": "b2", "new_string": "B2"], "e2")])
        XCTAssertEqual(host.state.undo, .available)
        let ra = try host.session.info(buffer: a).revision, rb = try host.session.info(buffer: b).revision
        host.state.onUndo()
        let undone = await waitUntil { host.cards.latest(forProvider: "e2")?.diff?.state == .undone }
        XCTAssertTrue(undone)
        XCTAssertEqual(try host.session.wholeText(buffer: a), Self.fifty)
        XCTAssertEqual(try host.session.wholeText(buffer: b), "b1\nb2\n")
        XCTAssertEqual(try host.session.info(buffer: a).revision, ra + 1, "one revision each")
        XCTAssertEqual(try host.session.info(buffer: b).revision, rb + 1)
        XCTAssertEqual(host.state.undo, .none)
    }

    /// The person typed inside one file's change: the panel's Undo is off and writes nothing; the other file's card Undo
    /// still works.
    func testMessageUndoOffWhenOneFileCantUndo() async throws {
        let recent = try await fx.project("MessageOff", ["a.txt": Self.fifty, "b.txt": "b1\nb2\n"])
        let (model, host) = try await fx.workspace(recent, open: ["a.txt", "b.txt"])
        let a = try buffer(model, "a.txt"), b = try buffer(model, "b.txt")
        host.beginMessage()
        _ = await call(host, "file_edit", ["path": "a.txt", "old_string": "line10", "new_string": "TEN"], id: "e1")
        _ = await call(host, "file_edit", ["path": "b.txt", "old_string": "b2", "new_string": "B2"], id: "e2")
        try type(host, a, "X", line: 9, col: 1)
        host.endMessage(.completed)
        await host.messageUndoCheck?.value
        XCTAssertEqual(host.state.undo, .unavailable("You changed a file Senko edited. Undo it file by file."))
        let textA = try host.session.wholeText(buffer: a), textB = try host.session.wholeText(buffer: b)
        await host.undoMessage()
        XCTAssertEqual(try host.session.wholeText(buffer: a), textA, "nothing written")
        XCTAssertEqual(try host.session.wholeText(buffer: b), textB, "nothing written, also in the file that could")
        await host.undoCard(host.cards.keys(forProvider: "e2").last ?? "")
        XCTAssertEqual(try host.session.wholeText(buffer: b), "b1\nb2\n", "the other card's Undo works")
    }

    func testOnlyLatestMessageOffersUndo() async throws {
        let recent = try await fx.project("Latest", ["a.txt": "a1\n", "b.txt": "b1\n"])
        let (model, host) = try await fx.workspace(recent, open: ["a.txt", "b.txt"])
        let a = try buffer(model, "a.txt"), b = try buffer(model, "b.txt")
        await message(host, [("file_edit", ["path": "a.txt", "old_string": "a1", "new_string": "A1"], "e1")])
        XCTAssertEqual(host.state.undo, .available)
        await message(host, [("file_edit", ["path": "b.txt", "old_string": "b1", "new_string": "B1"], "e2")])
        await host.undoMessage()
        XCTAssertEqual(try host.session.wholeText(buffer: b), "b1\n", "the latest message is taken back")
        XCTAssertEqual(try host.session.wholeText(buffer: a), "A1\n", "the earlier one isn't")
        XCTAssertEqual(host.cards.latest(forProvider: "e1")?.diff?.state, .applied, "its card still offers its own Undo")
        // A message that changed nothing offers none.
        await message(host, [("file_read", ["path": "a.txt"], "r1")])
        XCTAssertEqual(host.state.undo, .none)
    }

    /// Done, Stop, an error, a limit, and the chat letting go mid-run: Senko is no longer editing and Undo is worked out.
    func testEndMessageOnEveryOutcome() async throws {
        let recent = try await fx.project("Outcomes", ["a.txt": "a1\n"])
        let (_, host) = try await fx.workspace(recent, open: ["a.txt"])
        for (index, outcome) in [EditorMessageOutcome.completed, .stopped, .failed, .limit].enumerated() {
            let id = "e\(index)"
            host.beginMessage()
            let flip = index % 2 == 0 ? ("a1", "A1") : ("A1", "a1")
            _ = await call(host, "file_edit", ["path": "a.txt", "old_string": flip.0, "new_string": flip.1], id: id)
            XCTAssertTrue(host.state.senkoEditing, "\(outcome): editing after the first change")
            host.endMessage(outcome)
            XCTAssertFalse(host.state.senkoEditing, "\(outcome)")
            await host.messageUndoCheck?.value
            XCTAssertEqual(host.state.undo, .available, "\(outcome)")
        }

        // The chat lets go mid-run (the panel closing, the app going to the background).
        let h = AgentLoopHarness()
        await h.start()
        harness = h
        let other = try await fx.project("Detach", ["b.txt": "b1\n"])
        let (_, detaching) = try await fx.workspace(other, loadVM: { _ in h.vm }, open: ["b.txt"])
        h.provider.script(.reply(S.tool("d1", "file_edit", ["tool_title": "e", "path": "b.txt", "old_string": "b1", "new_string": "B1"]) + [S.toolUse]),
                          .stall([]))
        h.vm.inputText = "edit"
        h.vm.send()
        let edited = await h.waitUntil(timeout: 20) { detaching.state.senkoEditing }
        XCTAssertTrue(edited)
        let stalled = await h.waitUntil(timeout: 20) { h.provider.requests.count >= 2 }
        XCTAssertTrue(stalled)
        h.vm.detach()
        let ended = await h.waitUntil(timeout: 20) { !detaching.outcomesForTests.isEmpty }
        XCTAssertTrue(ended)
        XCTAssertFalse(detaching.state.senkoEditing)
        await detaching.messageUndoCheck?.value
        XCTAssertEqual(detaching.state.undo, .available)
    }

    // MARK: Cards by tool-use id

    /// A relaunch (the workspace opened again on the same store) shows the same card state, by tool-use id.
    func testCardsPersistAndRenderByToolUseID() async throws {
        let recent = try await fx.project("Persist", ["a.txt": "a1\na2\n"])
        let (model, host) = try await fx.workspace(recent, open: ["a.txt"])
        _ = await call(host, "file_edit", ["path": "a.txt", "old_string": "a2", "new_string": "A2"], id: "keep-me")
        host.keepCard(host.cards.keys(forProvider: "keep-me").last ?? "")
        let card = try XCTUnwrap(host.cards.latest(forProvider: "keep-me")?.diff)
        XCTAssertEqual(card.state, .kept)
        XCTAssertNotNil(host.card(toolUseID: "keep-me", family: "edit", rank: 0))
        let folder = try XCTUnwrap(host.cards.folder)
        XCTAssertEqual(folder.lastPathComponent, recent.id.raw.uuidString, "in the project's app-data folder")
        // Final fix wave I7: written in the background once a burst of changes ends.
        await host.cards.flush()
        XCTAssertTrue(FileManager.default.fileExists(atPath: folder.appendingPathComponent("cards.json").path))

        await model.close(answered: true)
        let (_, again) = try await fx.workspace(recent)
        XCTAssertEqual(again.cards.latest(forProvider: "keep-me")?.diff, card, "the same card after a relaunch")
        XCTAssertNotNil(again.card(toolUseID: "keep-me", family: "edit", rank: 0))
    }

    /// A row whose id the store doesn't have is today's tool row.
    func testMissingCardFallsBackToToolBlock() async throws {
        let recent = try await fx.project("Missing", ["a.txt": "a1\n"])
        let vm = AIChatViewModel()
        let (_, host) = try await fx.workspace(recent, loadVM: { _ in vm })
        XCTAssertTrue(vm.editorHost === host)
        _ = await call(host, "file_edit", ["path": "a.txt", "old_string": "a1", "new_string": "A1"], id: "known")
        let lookup = EditorToolCardLookup.of(vm)
        XCTAssertNil(lookup.find(AssistantBlock(kind: .fileEditTool(path: "a.txt"), content: "", toolUseId: "unknown")), "no card: today's row")
        XCTAssertNil(lookup.find(AssistantBlock(kind: .fileReadTool(path: "a.txt"), content: "", toolUseId: "r-read")))
        XCTAssertNotNil(lookup.find(AssistantBlock(kind: .fileEditTool(path: "a.txt"), content: "", toolUseId: "known")))
    }

    /// Another chat's rows, and the Code chat's once its project closed, are today's rows.
    func testNoHostNoCards() async throws {
        let ordinary = AIChatViewModel()
        XCTAssertNil(EditorToolCardLookup.of(ordinary).find(AssistantBlock(kind: .fileEditTool(path: "a.txt"), content: "", toolUseId: "known")), "an ordinary chat has no cards")
        let other = FakeEditorHost(documentRef: DocumentRef(kind: "docs", id: "d1", name: "Doc"))
        ordinary.attach(other)
        XCTAssertNil(EditorToolCardLookup.of(ordinary).find(AssistantBlock(kind: .fileEditTool(path: "a.txt"), content: "", toolUseId: "known")), "another editor draws no cards")
        ordinary.detach()

        let recent = try await fx.project("Closed", ["a.txt": "a1\n"])
        let vm = AIChatViewModel()
        let (model, host) = try await fx.workspace(recent, loadVM: { _ in vm })
        _ = await call(host, "file_edit", ["path": "a.txt", "old_string": "a1", "new_string": "A1"], id: "known")
        XCTAssertNotNil(EditorToolCardLookup.of(vm).find(AssistantBlock(kind: .fileEditTool(path: "a.txt"), content: "", toolUseId: "known")))
        await model.close(answered: true)
        XCTAssertNil(EditorToolCardLookup.of(vm).find(AssistantBlock(kind: .fileEditTool(path: "a.txt"), content: "", toolUseId: "known")), "the project closed: today's row")
        XCTAssertNil(host.card(toolUseID: "known", family: "edit", rank: 0))
    }

    /// Every button a card, the suggestion bar or the banner has: an icon (an SF Symbol that exists, or the Senko mark)
    /// and a label, and its own id.
    func testEveryCardButtonHasIcon() {
        var ids = Set<String>()
        for action in CodeCardAction.allCases {
            XCTAssertFalse(action.title.isEmpty, "\(action) has a label")
            if let symbol = action.symbol {
                XCTAssertNotNil(UIImage(systemName: symbol), "\(action): \(symbol) is a symbol")
                XCTAssertFalse(symbol.contains("sparkle"), "Senko actions use the Senko mark")
            } else {
                XCTAssertTrue([.checksFix, .bannerShow].contains(action), "\(action) uses the Senko mark")
            }
            XCTAssertTrue(ids.insert(action.id).inserted, "\(action.id) is its own")
        }
    }

    /// Approvals: the card's answer binds to the request it shows; a stale or second tap does nothing.
    func testApprovalAnswerBindsToItsRequest() async throws {
        let recent = try await fx.project("Approve", ["a.txt": "a1\n"])
        let (_, host) = try await fx.workspace(recent)
        let request = CodeApprovalRequest(toolUseID: "d1", kind: .deleteFile(path: "a.txt"), detail: "a.txt")
        let stale = CodeApprovalRequest(toolUseID: "d0", kind: .deleteFile(path: "a.txt"), detail: "a.txt")
        let asked = Task { await host.agentTools.ask(request) }
        let waiting = await waitUntil { host.agentTools.broker.current == request }
        XCTAssertTrue(waiting)
        XCTAssertEqual(host.cards.record("d1")?.approval, CodeApprovalCard(request: request, decision: nil))
        host.answer(stale, allow: true)
        XCTAssertEqual(host.agentTools.broker.current, request, "an earlier card's tap does nothing")
        host.answer(request, allow: false)
        host.answer(request, allow: true)
        let allowed = await asked.value
        XCTAssertFalse(allowed, "the first answer counts; the second tap does nothing")
        XCTAssertEqual(host.cards.record("d1")?.approval?.decision, false)
    }

    private func waitUntil(timeout: TimeInterval = 10, _ condition: () -> Bool) async -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition() {
            if Date() > deadline { return false }
            try? await Task.sleep(nanoseconds: 20_000_000)
        }
        return true
    }
}
