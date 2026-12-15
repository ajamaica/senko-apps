import XCTest
@testable import Senko

/// Ask Senko in Docs on the chat engine (phase 5 plan Task 2, Review Focus 1–4): the open document as a `ChatEditorHost`.
/// The tool and prompt; reads never lock; Senko's first change takes the history mark and the editor lock once; one Undo
/// step per message on every way out, guarded by the revision; the user's typing before the first change lands and is
/// never undone, after it is refused; Undo and Redo are refused while held (ruling R3); stale ids make Senko re-read
/// (ruling R2); a close mid-edit; `senko-docs` routing by chat; two documents. Android twin: office/docs/ask/DocsEditorHostTest.kt.
@MainActor
final class DocsEditorHostTests: XCTestCase {
    private var root: URL!
    private var documents: URL!
    private var store: DocumentStore!
    private var models: [OfficeEditorModel] = []
    private var hosts: [DocsEditorHost] = []

    override func setUp() async throws {
        try requireEnglishStrings()
        root = try OfficeFixtures.temporaryDirectory()
        documents = root.appendingPathComponent("Documents")
        try FileManager.default.createDirectory(at: documents, withIntermediateDirectories: true)
        store = DocumentStore(root: documents)
    }

    override func tearDown() async throws {
        for host in hosts { await host.settled() }
        hosts = []
        for model in models {
            OfficeOpenDocuments.unregister(model)
            model.wordcraft?.close()
        }
        models = []
        try? FileManager.default.removeItem(at: root)
    }

    // MARK: Helpers

    private func open(_ markdown: String = "One\n\nTwo\n\nThree", title: String = "Doc") async throws -> OfficeEditorModel {
        let model = try await WordCraftTestEditor.open(markdown, title: title, store: store)
        models.append(model)
        return model
    }

    private func host(_ model: OfficeEditorModel, session: String? = "chat-1") throws -> DocsEditorHost {
        let host = try XCTUnwrap(DocsEditorHost(editor: model))
        host.chatSessionID = { session }
        hosts.append(host)
        return host
    }

    private func call(_ host: DocsEditorHost, _ args: [String: Any]) async -> EditorHostToolResult {
        let data = try! JSONSerialization.data(withJSONObject: args)
        return await host.handle(name: DocsAsk.toolName, argumentsJSON: String(decoding: data, as: UTF8.self))
    }

    private func object(_ result: EditorHostToolResult) -> [String: Any] {
        (try? JSONSerialization.jsonObject(with: Data(result.text.utf8))) as? [String: Any] ?? [:]
    }

    /// The body blocks' ids, as outline gives them now.
    private func blockIDs(_ host: DocsEditorHost) async throws -> [String] {
        let outline = await call(host, ["action": "outline"])
        XCTAssertTrue(outline.success, outline.text)
        return try XCTUnwrap(object(outline)["blocks"] as? [[String: Any]]).compactMap { $0["id"] as? String }
    }

    private func replace(_ host: DocsEditorHost, _ id: String, _ markdown: String) async -> EditorHostToolResult {
        let ops = try! JSONSerialization.data(withJSONObject: [["op": "replace", "id": id, "markdown": markdown]])
        return await call(host, ["action": "edit", "ops": String(decoding: ops, as: UTF8.self)])
    }

    private func end(_ host: DocsEditorHost, _ outcome: EditorMessageOutcome = .completed) async {
        host.endMessage(outcome)
        await host.settled()
    }

    private func shown(_ model: OfficeEditorModel) async throws -> String { try await WordCraftTestEditor.markdown(model) }

    private func onDisk(_ url: URL) async throws -> String {
        let engine = try await DocsEngine(name: url.lastPathComponent, file: Data(contentsOf: url))
        let markdown = try await engine.markdown()
        try await engine.close()
        return markdown
    }

    /// The user types `text` at body block `block`'s offset `offset` (UTF-8).
    private func type(_ text: String, in model: OfficeEditorModel, block: Int, at offset: Int) async throws {
        let canvas = try XCTUnwrap(model.wordcraft)
        canvas.select(anchor: DocsPos(path: [block], off: offset), focus: DocsPos(path: [block], off: offset))
        canvas.insert(text)
        await canvas.idle()
    }

    /// `senko-docs` from chat `session`, through the app's environment (DocsOffloadBridge's routing).
    private func senkoDocs(_ args: [String], session: String?, input: String? = nil) async -> DocsCommand.Output {
        var env = DocsOffloadBridge.environment(documentsDir: documents, sessionId: session)
        env.readInput = { _ in input }
        env.showInEditor = { _ in .alreadyOpen }
        return await DocsCommand.run(args, env: env)
    }

    private func toolResults(_ vm: AIChatViewModel) -> [(content: String, isError: Bool)] {
        vm.agentHistory.flatMap(\.parts).compactMap {
            if case .toolResult(_, _, let content, let isError, _, _, _, _) = $0 { return (content, isError) }
            return nil
        }
    }

    // MARK: Tool, prompt, note

    func testToolsAreTheDocsTool() async throws {
        let model = try await open()
        let host = try host(model)
        XCTAssertEqual(host.tools.map(\.name), [DocsAsk.toolName])
        XCTAssertEqual(host.tools.first?.description, DocsAsk.tool.description)
        XCTAssertEqual(host.documentRef.kind, "docs")
        XCTAssertEqual(host.documentRef.name, "Doc")
        XCTAssertEqual(host.documentID, DocsDocumentID.stored(on: model.session.url)?.uuidString, "the file's own id")
        XCTAssertEqual(host.documentRef.id, host.documentID)
    }

    func testPromptSectionHasTheTemplateAndTheName() async throws {
        let host = try host(try await open(title: "Q3 Report"))
        XCTAssertEqual(host.promptSection, DocsAsk.promptSection(name: "Q3 Report"))
        XCTAssertTrue(host.promptSection.hasPrefix("You are inside the user's document 'Q3 Report'. Change it only with senko_docs_edit"))
    }

    func testNoOpenDocumentNoHost() async throws {
        let model = try await open()
        XCTAssertTrue(model.close())
        XCTAssertNil(DocsEditorHost(editor: model), "the host is for the document open now")
    }

    func testContextNoteHasWordsTheCursorBlockAndTheChip() async throws {
        let model = try await open("# Title\n\nOne two three\n\nFour")
        let host = try host(model)
        let ids = try await blockIDs(host)
        try await WordCraftTestEditor.select(model, block: 1, from: 0, to: 7)
        let selected = await DocsEditorHost.selectionChip(for: model)
        let chip = try XCTUnwrap(selected)
        XCTAssertEqual(chip, DocsSelectionChip(text: "One two", blockIDs: [ids[1]]))
        host.setChip(selection: chip)
        XCTAssertEqual(host.state.chip?.label, "Selection · 2 words")
        let note = await host.contextNote()
        let lines = note.components(separatedBy: "\n")
        XCTAssertEqual(lines.first, "Document: Doc")
        XCTAssertTrue(lines.contains("Words: 5"), note)
        XCTAssertTrue(lines.contains("Cursor: block \(ids[1]) (Normal)"), note)
        XCTAssertTrue(lines.contains("Selected: Selection · 2 words, blocks \(ids[1]): \"One two\""), note)
        // The chip's ✕: the note leaves the selection out.
        host.state.onRemoveChip()
        XCTAssertNil(host.state.chip)
        let plain = await host.contextNote()
        XCTAssertFalse(plain.contains("Selected:"), plain)
        // The caret in the title: its style.
        try await WordCraftTestEditor.select(model, block: 0, from: 1, to: 1)
        let caret = await DocsEditorHost.selectionChip(for: model)
        XCTAssertNil(caret, "a caret has no chip")
        let atTitle = await host.contextNote()
        XCTAssertTrue(atTitle.contains("Cursor: block \(ids[0]) (Heading1)"), atTitle)
    }

    // MARK: The mark, the lock and one Undo

    func testReadingTakesNoLock() async throws {
        let model = try await open()
        let host = try host(model)
        host.beginMessage()
        let outline = await call(host, ["action": "outline"])
        XCTAssertTrue(outline.success, outline.text)
        let read = await call(host, ["action": "read"])
        XCTAssertTrue(read.success, read.text)
        XCTAssertTrue((object(read)["content"] as? String)?.contains("Two") == true, read.text)
        let second = try await blockIDs(host)[1]
        let blocks = await call(host, ["action": "read", "format": "blocks", "blocks": second])
        XCTAssertTrue(blocks.success, blocks.text)
        XCTAssertEqual(host.holds, 0)
        XCTAssertEqual(host.marks, 0)
        XCTAssertFalse(model.askHolding)
        XCTAssertFalse(host.state.senkoEditing)
        XCTAssertTrue(model.acceptsInput)
        await end(host)
        XCTAssertEqual(host.unmarks, 0, "nothing was marked")
        XCTAssertEqual(host.state.undo, .none)
    }

    func testTheFirstChangeTakesTheMarkAndTheLockOnceAndTwoEditsAreOneStep() async throws {
        let model = try await open()
        let host = try host(model)
        let before = try await shown(model)
        host.beginMessage()
        let ids = try await blockIDs(host)
        let edit = await replace(host, ids[0], "First")
        XCTAssertTrue(edit.success, edit.text)
        XCTAssertTrue(model.askHolding)
        XCTAssertTrue(host.state.senkoEditing)
        XCTAssertFalse(model.acceptsInput)
        let append = await call(host, ["action": "append", "markdown": "Four"])
        XCTAssertTrue(append.success, append.text)
        XCTAssertEqual(host.holds, 1)
        XCTAssertEqual(host.marks, 1)
        XCTAssertNil(model.agentUpdate, "the panel's own edits raise no banner")
        await end(host)
        XCTAssertEqual(host.squashes, 1)
        XCTAssertFalse(model.askHolding)
        XCTAssertFalse(host.state.senkoEditing)
        XCTAssertTrue(model.acceptsInput)
        XCTAssertEqual(host.state.undo, .available)
        let after = try await shown(model)
        XCTAssertTrue(after.contains("First") && after.contains("Four") && !after.contains("One"), after)
        let file = try await onDisk(model.session.url)
        XCTAssertTrue(file.contains("First") && file.contains("Four"), "the file has the edits: \(file)")
        XCTAssertEqual(model.session.state, .saved, "saved once after the squash")
        // The panel's Undo takes the whole message back in one step.
        XCTAssertTrue(host.canUndo)
        await host.undo()
        let undone = try await shown(model)
        XCTAssertEqual(undone, before)
        XCTAssertEqual(host.state.undo, .none)
    }

    func testTheEditorsOwnUndoTakesTheMessageBackInOneStep() async throws {
        let model = try await open()
        let host = try host(model)
        let before = try await shown(model)
        host.beginMessage()
        let ids = try await blockIDs(host)
        _ = await replace(host, ids[0], "First")
        _ = try await replace(host, blockIDs(host)[2], "Third")
        await end(host)
        model.undo()
        await model.wordcraft?.idle()
        let undone = try await shown(model)
        XCTAssertEqual(undone, before, "one Undo step for the message")
    }

    func testUndoAfterAUserChangeIsUnavailable() async throws {
        let model = try await open()
        let host = try host(model)
        host.beginMessage()
        _ = try await replace(host, blockIDs(host)[0], "First")
        await end(host)
        XCTAssertEqual(host.state.undo, .available)
        try await type("!", in: model, block: 1, at: 3)
        try await waitUntil { host.state.undo != .available }
        XCTAssertEqual(host.state.undo, .unavailable(DocsEditorHost.changedSinceMessage))
        XCTAssertEqual(DocsEditorHost.changedSinceMessage, "The document changed since, so Undo is off.")
        XCTAssertFalse(host.canUndo)
        await host.undo()
        let shown = try await shown(model)
        XCTAssertTrue(shown.contains("First") && shown.contains("Two!"), "Undo never removes the user's typing: \(shown)")
    }

    func testTypingBeforeTheFirstChangeLandsAndAfterItIsRefused() async throws {
        let model = try await open()
        let host = try host(model)
        host.beginMessage()
        let stale = try await blockIDs(host)
        // Before Senko's first change the user types freely.
        try await type("A", in: model, block: 2, at: 5)
        let typed = try await shown(model)
        XCTAssertTrue(typed.contains("ThreeA"), typed)
        let edit = await replace(host, stale[0], "First")
        XCTAssertTrue(edit.success, "block 0 didn't change, so its id holds: \(edit.text)")
        // From the first change until the message ends, typing and the other edit paths are refused.
        try await type("B", in: model, block: 1, at: 3)
        model.perform(.bold)
        model.applyStyle("Heading1")
        model.wordcraft?.paste(DocsCanvasSession.Clipboard(text: "pasted"))
        model.wordcraft?.backspace()
        model.keyboardBar.refresh()
        XCTAssertFalse(model.canPerform(.bold))
        XCTAssertTrue(model.canPerform(.selectAll), "selecting stays allowed")
        XCTAssertTrue(model.canPerform(.find), "find stays allowed")
        model.findQuery = "Two"
        model.replaceAll(with: "2")
        await model.wordcraft?.idle()
        let locked = try await shown(model)
        XCTAssertFalse(locked.contains("TwoB") || locked.contains("pasted"), locked)
        XCTAssertTrue(locked.contains("Two"), locked)
        await end(host)
        try await type("C", in: model, block: 1, at: 3)
        let again = try await shown(model)
        XCTAssertTrue(again.contains("TwoC"), "typing works again after the message: \(again)")
        // The message's Undo is off now (the user changed the document), and the user's own steps stay.
        try await waitUntil { host.state.undo != .available }
        XCTAssertEqual(host.state.undo, .unavailable(DocsEditorHost.changedSinceMessage))
        model.undo()
        await model.wordcraft?.idle()
        let one = try await shown(model)
        XCTAssertTrue(one.contains("First") && !one.contains("TwoC") && one.contains("ThreeA"), one)
        model.undo()
        await model.wordcraft?.idle()
        let two = try await shown(model)
        XCTAssertTrue(two.contains("One") && two.contains("ThreeA"), "the message is one step, the user's typing another: \(two)")
    }

    /// Ruling R3: while the host holds the lock, the user's Undo and Redo and any edit.undo/edit.redo that isn't the
    /// host's own are refused, so history is never undone below the mark during a message.
    func testUndoAndRedoAreRefusedWhileHeld() async throws {
        let model = try await open()
        let host = try host(model)
        try await type("X", in: model, block: 0, at: 3)
        model.undo()
        await model.wordcraft?.idle()
        XCTAssertTrue(model.canRedo, "a redo is waiting")
        host.beginMessage()
        _ = try await replace(host, blockIDs(host)[2], "Third")
        let held = try await shown(model)
        XCTAssertFalse(model.canPerform(.undo))
        XCTAssertFalse(model.canPerform(.redo))
        model.undo()
        model.redo()
        model.perform(.undo)
        model.undoAgentEdit()
        model.wordcraft?.apply(DocsWordCraftCommand(id: "edit.undo", params: [:], edits: false))
        model.wordcraft?.apply(DocsWordCraftCommand(id: "edit.redo", params: [:], edits: false))
        await model.wordcraft?.idle()
        let still = try await shown(model)
        XCTAssertEqual(still, held, "nothing undone or redone under the message")
        XCTAssertFalse(host.canUndo, "the panel's own Undo waits too")
        await end(host)
        XCTAssertEqual(host.squashes, 1)
        XCTAssertEqual(host.state.undo, .available)
        await host.undo()
        let undone = try await shown(model)
        XCTAssertTrue(undone.contains("Three") && !undone.contains("Third") && !undone.contains("OneX"), undone)
    }

    func testEveryOutcomeSquashesAndReleases() async throws {
        let model = try await open()
        let host = try host(model)
        for outcome in [EditorMessageOutcome.completed, .stopped, .failed, .limit] {
            host.beginMessage()
            let edit = try await replace(host, blockIDs(host)[0], "Step \(outcome)")
            XCTAssertTrue(edit.success, edit.text)
            await end(host, outcome)
            XCTAssertFalse(model.askHolding, "\(outcome)")
            XCTAssertFalse(host.state.senkoEditing)
            XCTAssertEqual(host.state.undo, .available, "\(outcome)")
        }
        XCTAssertEqual(host.squashes, 4)
        XCTAssertEqual(host.marks, 4)
    }

    /// The chat runs a turn's tool calls in parallel; the host's queue runs them in order with one mark.
    func testConcurrentEditsInOneTurnAreOneStep() async throws {
        let model = try await open()
        let host = try host(model)
        let before = try await shown(model)
        host.beginMessage()
        // Both calls start before either runs, as ToolCallExecutor runs a turn's calls.
        let a = Task { @MainActor in await self.call(host, ["action": "append", "markdown": "Four"]) }
        let b = Task { @MainActor in await self.call(host, ["action": "append", "markdown": "Five"]) }
        let first = await a.value, second = await b.value
        XCTAssertTrue(first.success && second.success, first.text + second.text)
        await end(host)
        XCTAssertEqual(host.marks, 1)
        XCTAssertEqual(host.holds, 1)
        await host.undo()
        let undone = try await shown(model)
        XCTAssertEqual(undone, before)
    }

    func testNothingChangedUnmarks() async throws {
        let model = try await open()
        let host = try host(model)
        host.beginMessage()
        let bad = await replace(host, "9-ffffff", "Nope")
        XCTAssertFalse(bad.success)
        XCTAssertFalse(model.askHolding, "a refused change doesn't keep the user out")
        XCTAssertFalse(host.state.senkoEditing)
        await end(host)
        XCTAssertEqual(host.squashes, 0)
        XCTAssertEqual(host.state.undo, .none)
        XCTAssertFalse(model.canUndo, "history is untouched")
        // The next message marks afresh and is one step.
        host.beginMessage()
        _ = try await replace(host, blockIDs(host)[0], "First")
        await end(host)
        XCTAssertEqual(host.state.undo, .available)
    }

    func testAPreviousMessagesUndoComesBackWhenTheNextChangesNothing() async throws {
        let model = try await open()
        let host = try host(model)
        host.beginMessage()
        _ = try await replace(host, blockIDs(host)[0], "First")
        await end(host)
        XCTAssertEqual(host.state.undo, .available)
        host.beginMessage()
        _ = await replace(host, "9-ffffff", "Nope")
        await end(host)
        XCTAssertEqual(host.state.undo, .available, "the latest change is still the first message's")
    }

    // MARK: Stale ids (ruling R2)

    func testStaleIdsAreRefusedWithReReadGuidance() async throws {
        let model = try await open()
        let host = try host(model)
        host.beginMessage()
        let stale = try await blockIDs(host)
        try await type("!", in: model, block: 1, at: 3)
        let refused = await replace(host, stale[1], "2")
        XCTAssertFalse(refused.success)
        XCTAssertEqual(object(refused)["code"] as? String, "stale_ids")
        let message = object(refused)["message"] as? String ?? ""
        XCTAssertTrue(message.contains(DocsAsk.Refusal.staleIds), message)
        XCTAssertTrue(message.contains(stale[1]), "it names the stale ids: \(message)")
        XCTAssertFalse(model.askHolding)
        let kept = try await shown(model)
        XCTAssertTrue(kept.contains("Two!"), "nothing of the user's is lost: \(kept)")
        await end(host)
        XCTAssertEqual(host.state.undo, .none)
    }

    /// A scripted turn: an edit at ids read before the user typed is refused stale, Senko reads again, and its second
    /// edit (at the fresh ids) lands, as one step.
    func testAStaleRefusalMakesSenkoReadAgainAndTheSecondEditLands() async throws {
        let model = try await open()
        let host = try host(model)
        let stale = try await blockIDs(host)
        try await type("!", in: model, block: 1, at: 3)
        let fresh = try await blockIDs(host)
        XCTAssertNotEqual(stale[1], fresh[1])
        let h = AgentLoopHarness()
        await h.start()
        addTeardownBlock { await h.stop() }
        h.seedUserTurn("Make the second paragraph say 2")
        h.vm.attach(host)
        let op = { (id: String) in #"[{"op":"replace","id":"\#(id)","markdown":"2"}]"# }
        h.provider.script(.reply(AgentScript.tool("t1", DocsAsk.toolName, ["action": "edit", "ops": op(stale[1])]) + [AgentScript.toolUse]))
        h.provider.script(.reply(AgentScript.tool("t2", DocsAsk.toolName, ["action": "read"]) + [AgentScript.toolUse]))
        h.provider.script(.reply(AgentScript.tool("t3", DocsAsk.toolName, ["action": "edit", "ops": op(fresh[1])]) + [AgentScript.toolUse]))
        h.provider.script(.reply(AgentScript.text("Done.") + [AgentScript.endTurn]))
        try await h.vm.runAgentLoop()
        await host.settled()
        let results = toolResults(h.vm)
        XCTAssertEqual(results.count, 3)
        XCTAssertTrue(results[0].content.contains("stale_ids") && results[0].content.contains(DocsAsk.Refusal.staleIds), results[0].content)
        XCTAssertTrue(results[1].content.contains("Two!"), "the read sees the user's typing: \(results[1].content)")
        XCTAssertFalse(results[2].isError, results[2].content)
        let request = try XCTUnwrap(h.provider.requests.first)
        XCTAssertTrue(request.toolNames.contains(DocsAsk.toolName))
        XCTAssertTrue(request.systemPrompt?.contains("You are inside the user's document 'Doc'") == true)
        let after = try await shown(model)
        XCTAssertTrue(after.contains("2") && !after.contains("Two!"), after)
        XCTAssertEqual(host.squashes, 1)
        XCTAssertEqual(host.state.undo, .available)
        h.vm.detach()
    }

    // MARK: Close mid-edit (Review Focus 2)

    func testStoppedAfterTheEditorClosedMidEditStillSquashesAndReleases() async throws {
        let model = try await open()
        let url = model.session.url
        let host = try host(model)
        host.beginMessage()
        let edit = try await replace(host, blockIDs(host)[0], "First")
        XCTAssertTrue(edit.success, edit.text)
        XCTAssertFalse(model.close(), "a held document doesn't close under Senko's message")
        let closed = await model.closeStoppingAsk(bound: .milliseconds(50))
        XCTAssertTrue(closed)
        XCTAssertTrue(host.detached)
        XCTAssertEqual(host.squashes, 1, "squashed when the editor closed")
        XCTAssertFalse(model.askHolding)
        host.endMessage(.stopped)
        await host.settled()
        XCTAssertEqual(host.squashes, 1, "nothing left to squash")
        XCTAssertFalse(host.state.senkoEditing)
        let file = try await onDisk(url)
        XCTAssertTrue(file.contains("First"), "the file on disk has the edits: \(file)")
        let late = await replace(host, "0-000000", "Late")
        XCTAssertEqual(object(late)["code"] as? String, "closed")
        XCTAssertEqual(DocsDocumentID.stored(on: url)?.uuidString, host.documentID)
    }

    // MARK: senko-docs routing (Review Focus 3)

    func testASenkoDocsEditFromTheSameChatLandsInTheSameStep() async throws {
        let model = try await open()
        let host = try host(model, session: "chat-1")
        let before = try await shown(model)
        host.beginMessage()
        XCTAssertTrue(DocsEditorHost.messageHost(for: model.session.url, session: "chat-1") === host)
        _ = try await replace(host, blockIDs(host)[0], "First")
        let third = try await blockIDs(host)[2]
        let ops = #"[{"op":"replace","id":"\#(third)","markdown":"Third"}]"#
        let out = await senkoDocs(["edit", "Doc", "--ops", "/in/ops.json"], session: "chat-1", input: ops)
        XCTAssertEqual(out.exit, 0, out.message ?? "")
        XCTAssertNil(model.agentUpdate, "a routed write raises no Updated by Senko banner")
        XCTAssertFalse(model.showsAgentBanner)
        XCTAssertEqual(host.holds, 1)
        XCTAssertEqual(host.marks, 1)
        await end(host)
        XCTAssertEqual(host.squashes, 1)
        let both = try await shown(model)
        XCTAssertTrue(both.contains("First") && both.contains("Third"), both)
        await host.undo()
        let undone = try await shown(model)
        XCTAssertEqual(undone, before, "the shell's write is in the message's one step")
    }

    func testASenkoDocsWriteFirstTakesTheLock() async throws {
        let model = try await open()
        let host = try host(model, session: "chat-1")
        host.beginMessage()
        let out = await senkoDocs(["append", "Doc", "--markdown", "/in/more.md"], session: "chat-1", input: "Four")
        XCTAssertEqual(out.exit, 0, out.message ?? "")
        XCTAssertTrue(model.askHolding)
        XCTAssertEqual(host.marks, 1)
        await end(host)
        XCTAssertEqual(host.state.undo, .available)
        XCTAssertNil(model.agentUpdate)
    }

    func testAnotherChatsWriteWhileHeldIsRefusedBusy() async throws {
        let model = try await open()
        let host = try host(model, session: "chat-1")
        host.beginMessage()
        _ = try await replace(host, blockIDs(host)[0], "First")
        XCTAssertTrue(DocsEditorHost.isHeld(model.session.url))
        XCTAssertNil(DocsEditorHost.messageHost(for: model.session.url, session: "chat-2"))
        for session in ["chat-2", nil] as [String?] {
            let out = await senkoDocs(["append", "Doc", "--markdown", "/in/more.md"], session: session, input: "Other")
            XCTAssertEqual(out.code, "busy", "\(session ?? "no session"): \(out.message ?? "")")
            XCTAssertEqual(out.message, DocsAsk.Refusal.busy)
        }
        let read = await senkoDocs(["read", "Doc"], session: "chat-2")
        XCTAssertEqual(read.exit, 0, "reads are unaffected: \(read.message ?? "")")
        let unchanged = try await shown(model)
        XCTAssertFalse(unchanged.contains("Other"), unchanged)
        await end(host)
        XCTAssertFalse(DocsEditorHost.isHeld(model.session.url))
        // Unheld, another chat's write goes in as before, with its banner.
        let out = await senkoDocs(["append", "Doc", "--markdown", "/in/more.md"], session: "chat-2", input: "Other")
        XCTAssertEqual(out.exit, 0, out.message ?? "")
        XCTAssertNotNil(model.agentUpdate)
        XCTAssertTrue(model.showsAgentBanner)
        try await waitUntil { host.state.undo != .available }
        XCTAssertEqual(host.state.undo, .unavailable(DocsEditorHost.changedSinceMessage))
    }

    func testADetachedHostTakesNoWrites() async throws {
        let model = try await open()
        let host = try host(model, session: "chat-1")
        host.beginMessage()
        let ids = try await blockIDs(host)
        _ = await replace(host, ids[0], "First")
        await host.abandonHold()
        XCTAssertTrue(host.detached)
        XCTAssertFalse(model.askHolding)
        XCTAssertEqual(host.squashes, 1)
        XCTAssertNil(DocsEditorHost.messageHost(for: model.session.url, session: "chat-1"), "a detached host never takes the routing")
        let refused = await replace(host, ids[2], "Third")
        XCTAssertEqual(object(refused)["code"] as? String, "closed")
        XCTAssertFalse(model.askHolding, "nor the lock")
        // The chat's shell write goes to the editor as an unheld write (block 2 is unchanged, so its id holds).
        let third = ids[2]
        let ops = #"[{"op":"replace","id":"\#(third)","markdown":"Third"}]"#
        let out = await senkoDocs(["edit", "Doc", "--ops", "/in/ops.json"], session: "chat-1", input: ops)
        XCTAssertEqual(out.exit, 0, out.message ?? "")
        XCTAssertFalse(model.askHolding)
        host.endMessage(.stopped)
        await host.settled()
    }

    // MARK: Two documents (spec §4.7)

    func testTwoOpenDocumentsGetTwoHostsAndEachEditsOnlyItsOwn() async throws {
        let a = try await open("Alpha", title: "A")
        let b = try await open("Beta", title: "B")
        let hostA = try host(a, session: "chat-a")
        let hostB = try host(b, session: "chat-b")
        XCTAssertNotEqual(hostA.documentRef, hostB.documentRef, "two documents, two chat sessions")
        hostA.beginMessage()
        hostB.beginMessage()
        XCTAssertTrue(DocsEditorHost.messageHost(for: a.session.url, session: "chat-a") === hostA)
        XCTAssertNil(DocsEditorHost.messageHost(for: a.session.url, session: "chat-b"))
        XCTAssertTrue(DocsEditorHost.messageHost(for: b.session.url, session: "chat-b") === hostB)
        let editA = await call(hostA, ["action": "append", "markdown": "From A"])
        let editB = await call(hostB, ["action": "append", "markdown": "From B"])
        XCTAssertTrue(editA.success && editB.success, editA.text + editB.text)
        await end(hostA)
        await end(hostB)
        let shownA = try await shown(a), shownB = try await shown(b)
        XCTAssertTrue(shownA.contains("From A") && !shownA.contains("From B"), shownA)
        XCTAssertTrue(shownB.contains("From B") && !shownB.contains("From A"), shownB)
        XCTAssertEqual(hostA.state.undo, .available)
        XCTAssertEqual(hostB.state.undo, .available)
        XCTAssertTrue(hostA.promptSection.contains("'A'") && hostB.promptSection.contains("'B'"))
    }

    // MARK: Fix round 1 (review Important 1, ruling R4 M1–M4)

    /// Important 1: `senko-docs` found the host while its message ran, then the message ended before the write reached the
    /// host's queue. The write is refused busy and takes no lock: nothing would release it.
    func testARoutedWriteThatArrivesAfterTheMessageEndedTakesNoLock() async throws {
        let model = try await open()
        let host = try host(model, session: "chat-1")
        host.beginMessage()
        let routed = try XCTUnwrap(DocsEditorHost.messageHost(for: model.session.url, session: "chat-1"))
        let core = try XCTUnwrap(routed.coreSession)
        host.endMessage(.stopped)
        let url = model.session.url
        do {
            _ = try await core.appendAgentMarkdown("Late") { try OfficeDocumentID.docs.write($0, to: url) }
            XCTFail("a write after the message ended is refused")
        } catch let error as DocsCoreError {
            XCTAssertEqual(error.code, "busy")
        }
        await host.settled()
        XCTAssertFalse(model.askHolding, "no lock without a message to release it")
        XCTAssertTrue(model.acceptsInput)
        XCTAssertEqual(host.marks, 0)
        let shown = try await shown(model)
        XCTAssertFalse(shown.contains("Late"), shown)
    }

    /// M1: an outside change of the file while Senko holds the document doesn't reload WordCraft under the message (the
    /// mark and Senko's edits stay); it is checked once the hold ends, where it becomes a conflict, so neither the
    /// user's nor Senko's text is lost. Take Theirs waits for the hold to end too.
    func testAnOutsideChangeWhileHeldWaitsForTheHoldToEnd() async throws {
        let model = try await open()
        let url = model.session.url
        let host = try host(model)
        host.beginMessage()
        _ = try await replace(host, blockIDs(host)[0], "First")
        // Another app writes the file (a later modification date).
        try await Task.sleep(for: .milliseconds(1100))
        try await WordCraftTestEditor.docx(markdown: "Theirs").write(to: url)
        model.checkForExternalChange()
        model.takeTheirs()
        XCTAssertEqual(model.errorMessage, OfficeEditorModel.askBusyMessage, "Take Theirs says why it waits")
        await model.wordcraft?.idle()
        XCTAssertTrue(model.askHolding)
        let held = try await shown(model)
        XCTAssertTrue(held.contains("First") && !held.contains("Theirs"), "no reload under the message: \(held)")
        // Senko's next write would replace the other app's version without a word: refused, the file keeps it.
        let append = await call(host, ["action": "append", "markdown": "Four"])
        XCTAssertFalse(append.success)
        XCTAssertEqual(object(append)["code"] as? String, "conflict")
        XCTAssertEqual(object(append)["message"] as? String, DocsAsk.Refusal.changedOutside)
        let outline = await call(host, ["action": "outline"])
        XCTAssertTrue(outline.success, "reads still work on the open document: \(outline.text)")
        await end(host)
        XCTAssertEqual(host.squashes, 1)
        XCTAssertFalse(model.askHolding)
        let after = try await shown(model)
        XCTAssertTrue(after.contains("First") && !after.contains("Four"), "Senko's text is kept in the editor: \(after)")
        XCTAssertEqual(model.session.state, .conflict, "the outside change is the user's to resolve")
        let file = try await onDisk(url)
        XCTAssertTrue(file.contains("Theirs"), "the other app's version is still on disk: \(file)")
        XCTAssertEqual(host.state.undo, .available)
    }

    /// Fix round 2: the file changes outside while the app stays in the foreground and nothing is unsaved. Senko's edit is
    /// refused `conflict` with nothing landed, and the refusal asks for the outside-change check, so once the message
    /// lets go the editor reloads the outside version and Senko's next message can edit it.
    func testAnOutsideChangeInTheForegroundIsCheckedAfterTheRefusal() async throws {
        let model = try await open()
        let url = model.session.url
        let host = try host(model)
        let ids = try await blockIDs(host)
        try await Task.sleep(for: .milliseconds(1100))
        try await WordCraftTestEditor.docx(markdown: "Theirs").write(to: url)
        XCTAssertEqual(model.session.state, .saved)
        host.beginMessage()
        let refused = await replace(host, ids[0], "First")
        XCTAssertEqual(object(refused)["code"] as? String, "conflict", refused.text)
        await end(host)
        XCTAssertFalse(model.askHolding)
        try await waitUntil { model.wordcraft?.isOpen == true && model.wordcraft?.loading == false }
        await model.wordcraft?.idle()
        let reloaded = try await shown(model)
        XCTAssertTrue(reloaded.contains("Theirs") && !reloaded.contains("First"), "the editor shows the outside version: \(reloaded)")
        XCTAssertFalse(model.session.fileChangedOutside)
        host.beginMessage()
        let edit = try await replace(host, blockIDs(host)[0], "Mine")
        XCTAssertTrue(edit.success, "Senko's next message can edit: \(edit.text)")
        await end(host)
        XCTAssertEqual(host.state.undo, .available)
        let file = try await onDisk(url)
        XCTAssertTrue(file.contains("Mine"), file)
    }

    /// M2: a write through the editor's own session that got past `canWrite` before the hold is refused inside its
    /// queued step once the lock is on, so it can't land after the mark and be folded into "Senko Edit".
    func testAWriteQueuedAfterTheLockIsRefusedInItsStep() async throws {
        let model = try await open()
        let host = try host(model)
        host.beginMessage()
        _ = try await replace(host, blockIDs(host)[0], "First")
        let canvas = try XCTUnwrap(model.wordcraft)
        let url = model.session.url
        do {
            _ = try await canvas.agentAppend(markdown: "Other", beforeWrite: {}, write: { try OfficeDocumentID.docs.write($0, to: url) })
            XCTFail("refused while held")
        } catch let error as DocsCoreError {
            XCTAssertEqual(error.code, "busy")
        }
        do {
            _ = try await canvas.agentApply(ops: Data(#"[{"op":"insert_after","id":"start","markdown":"Other"}]"#.utf8),
                                            beforeWrite: {}, write: { try OfficeDocumentID.docs.write($0, to: url) })
            XCTFail("refused while held")
        } catch let error as DocsCoreError {
            XCTAssertEqual(error.code, "busy")
        }
        await end(host)
        let shown = try await shown(model)
        XCTAssertFalse(shown.contains("Other"), shown)
        XCTAssertNil(model.agentUpdate)
    }

    /// M3: a host that goes away while it holds the document doesn't leave the editor locked: its changes are squashed
    /// into one step, the lock and the autosave hold go, and the editor closes.
    func testAHostThatGoesAwayWhileHoldingLetsGo() async throws {
        let model = try await open()
        let before = try await shown(model)
        var host: DocsEditorHost? = try XCTUnwrap(DocsEditorHost(editor: model))
        host?.beginMessage()
        let ids = try await blockIDs(host!)
        let edit = await replace(host!, ids[0], "First")
        XCTAssertTrue(edit.success, edit.text)
        await host?.settled()
        XCTAssertTrue(model.askHolding)
        host = nil
        try await waitUntil { !model.askHolding }
        XCTAssertTrue(model.acceptsInput, "the editor takes the user's edits again")
        XCTAssertFalse(model.session.holdsAutosave)
        model.undo()
        await model.wordcraft?.idle()
        let undone = try await shown(model)
        XCTAssertEqual(undone, before, "the orphaned message is still one step")
        let closed = await model.closeStoppingAsk(bound: .milliseconds(50))
        XCTAssertTrue(closed)
    }

    /// M3, the close path: an orphaned hold (no host) is let go before closing.
    func testCloseLetsGoOfAnOrphanedHold() async throws {
        let model = try await open()
        let owner = NSObject()
        XCTAssertTrue(model.holdForAsk(owner))
        XCTAssertFalse(model.close())
        let closed = await model.closeStoppingAsk(bound: .milliseconds(50))
        XCTAssertTrue(closed, "a hold nobody owns is let go")
        XCTAssertFalse(model.askHolding)
    }

    /// Final review I1: a reload starts WordCraft's revision over at 1, so the user's typing after it can bring the revision
    /// back to the squash's. The panel's Undo stays off: it would take back the user's own typing.
    func testThePanelUndoIsOffAfterAReloadEvenAtTheSameRevision() async throws {
        let model = try await open()
        let url = model.session.url
        let host = try host(model)
        host.beginMessage()
        _ = try await replace(host, blockIDs(host)[1], "Dos")
        await end(host)
        let after = try XCTUnwrap(host.revisionAfter)
        XCTAssertTrue(host.canUndo)
        try await Task.sleep(for: .milliseconds(1100))
        try await WordCraftTestEditor.docx(markdown: "Theirs").write(to: url)
        model.checkForExternalChange()
        let canvas = try XCTUnwrap(model.wordcraft)
        try await waitUntil { canvas.isOpen && !canvas.loading }
        await canvas.idle()
        let reloaded = try await shown(model)
        XCTAssertTrue(reloaded.contains("Theirs"), reloaded)
        var typed = 0
        while canvas.revision < after {
            try await type("x", in: model, block: 0, at: 6 + typed)
            typed += 1
        }
        XCTAssertEqual(canvas.revision, after, "the user's typing brought the revision back to the squash's")
        XCTAssertFalse(host.canUndo, "no panel Undo after a reload")
        try await waitUntil { host.state.undo != .available }
        let before = try await shown(model)
        await host.undo()
        let after2 = try await shown(model)
        XCTAssertEqual(after2, before, "the panel's Undo never takes the user's typing")
    }

    /// Final review I2: Rename would save mid-message and move the file from under Senko's queued steps: refused while
    /// held, as Delete; it works after.
    func testRenameIsRefusedWhileHeld() async throws {
        let model = try await open()
        let url = model.session.url
        let host = try host(model)
        host.beginMessage()
        _ = try await replace(host, blockIDs(host)[0], "First")
        model.rename(to: "Renamed")
        XCTAssertEqual(model.errorMessage, OfficeEditorModel.askBusyMessage)
        XCTAssertEqual(model.session.url, url)
        XCTAssertTrue(FileManager.default.fileExists(atPath: url.path))
        XCTAssertTrue(model.askHolding)
        await end(host)
        model.errorMessage = nil
        model.rename(to: "Renamed")
        XCTAssertNil(model.errorMessage)
        XCTAssertEqual(model.session.url.deletingPathExtension().lastPathComponent, "Renamed")
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
    }

    /// Final review I3: a same-chat `senko-docs` write routed into the message after the file changed outside is refused
    /// with the host's `conflict` code and message, as on Android, not as an engine failure.
    func testARoutedWriteAfterAnOutsideChangeIsRefusedConflict() async throws {
        let model = try await open()
        let url = model.session.url
        let host = try host(model, session: "chat-1")
        host.beginMessage()
        _ = try await replace(host, blockIDs(host)[0], "First")
        try await Task.sleep(for: .milliseconds(1100))
        try await WordCraftTestEditor.docx(markdown: "Theirs").write(to: url)
        let out = await senkoDocs(["append", "Doc", "--markdown", "/in/more.md"], session: "chat-1", input: "More")
        XCTAssertEqual(out.code, "conflict", out.message ?? "")
        XCTAssertEqual(out.message, DocsAsk.Refusal.changedOutside)
        await end(host)
    }

    /// M4: Delete is refused while Senko holds the document (the host would write the file again); it works after.
    func testDeleteIsRefusedWhileHeld() async throws {
        let model = try await open()
        let url = model.session.url
        let host = try host(model)
        host.beginMessage()
        _ = try await replace(host, blockIDs(host)[0], "First")
        XCTAssertFalse(model.deleteDocument())
        XCTAssertEqual(model.errorMessage, OfficeEditorModel.askBusyMessage)
        XCTAssertTrue(FileManager.default.fileExists(atPath: url.path))
        XCTAssertTrue(model.askHolding)
        await end(host)
        XCTAssertTrue(model.deleteDocument())
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
    }

    private func waitUntil(timeout: TimeInterval = 5, _ condition: () -> Bool) async throws {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition() {
            guard Date() < deadline else { XCTFail("timed out waiting"); return }
            try await Task.sleep(for: .milliseconds(20))
        }
    }
}
