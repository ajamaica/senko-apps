#if DEBUG
import XCTest
@testable import Senko

/// The DEBUG chat-panel playground: its fake document host drives `EditorPanelState`, and its scripted provider answers
/// a question with text and an edit request with a `senko_playground` call, then a closing line.
@MainActor
final class EditorChatPlaygroundTests: XCTestCase {
    private func makeHost() -> PlaygroundEditorHost {
        PlaygroundEditorHost(documentRef: DocumentRef(kind: "playground", id: "test-\(UUID().uuidString)", name: "Launch plan"),
                             editDelay: 0)
    }

    private func setLine(_ index: Int, _ text: String) -> String {
        AgentTranscript.json(["action": "set_line", "index": index, "text": text])
    }

    // MARK: Host

    func testStartsOnLineThreeWithEightLines() {
        let host = makeHost()
        XCTAssertEqual(host.lines.count, 8)
        XCTAssertEqual(host.selected, 3)
        XCTAssertEqual(host.state.contextLine, "Line 3 of 8")
        XCTAssertNil(host.state.chip)
        XCTAssertEqual(host.state.undo, EditorPanelUndo.none)
    }

    func testSelectAndPin() {
        let host = makeHost()
        host.select(5)
        XCTAssertEqual(host.state.contextLine, "Line 5 of 8")
        XCTAssertNil(host.state.chip)
        host.pin(6)
        XCTAssertEqual(host.selected, 6)
        XCTAssertEqual(host.state.contextLine, "Line 6 of 8")
        XCTAssertEqual(host.state.chip, EditorPanelChip(label: "Line 6"))
        host.state.onRemoveChip()
        XCTAssertNil(host.state.chip)
    }

    func testSetLineEditsAndOffersUndo() async {
        let host = makeHost()
        let before = host.lines[2]
        host.beginMessage()
        let result = await host.handle(name: PlaygroundEditorHost.toolName, argumentsJSON: setLine(3, "Shorter."))
        XCTAssertTrue(result.success)
        XCTAssertEqual(host.lines[2], "Shorter.")
        XCTAssertTrue(host.state.senkoEditing)
        XCTAssertEqual(host.state.undo, EditorPanelUndo.available)
        host.endMessage(.completed)
        XCTAssertFalse(host.state.senkoEditing)
        XCTAssertEqual(host.state.undo, EditorPanelUndo.available)

        host.state.onUndo()
        XCTAssertEqual(host.lines[2], before)
        XCTAssertEqual(host.state.undo, EditorPanelUndo.none)
    }

    func testIndexAsString() async {
        let host = makeHost()
        let result = await host.handle(name: PlaygroundEditorHost.toolName,
                                       argumentsJSON: #"{"action":"set_line","index":"4","text":"Four."}"#)
        XCTAssertTrue(result.success)
        XCTAssertEqual(host.lines[3], "Four.")
    }

    func testBadCallsChangeNothing() async {
        let host = makeHost()
        let lines = host.lines
        for (name, json) in [(PlaygroundEditorHost.toolName, setLine(9, "x")),
                             (PlaygroundEditorHost.toolName, setLine(0, "x")),
                             (PlaygroundEditorHost.toolName, #"{"action":"delete","index":2}"#),
                             (PlaygroundEditorHost.toolName, "not json"),
                             ("other_tool", setLine(2, "x"))] {
            let result = await host.handle(name: name, argumentsJSON: json)
            XCTAssertFalse(result.success, json)
        }
        XCTAssertEqual(host.lines, lines)
        XCTAssertEqual(host.state.undo, EditorPanelUndo.none)
        XCTAssertFalse(host.state.senkoEditing)
    }

    func testNextMessageHidesPreviousUndo() async {
        let host = makeHost()
        host.beginMessage()
        _ = await host.handle(name: PlaygroundEditorHost.toolName, argumentsJSON: setLine(1, "One."))
        host.endMessage(.completed)
        host.beginMessage()
        XCTAssertEqual(host.state.undo, EditorPanelUndo.none)
    }

    func testToolAndNote() async {
        let host = makeHost()
        XCTAssertEqual(host.tools.map(\.name), ["senko_playground"])
        XCTAssertEqual(Set(host.tools[0].required), ["action", "index", "text"])
        let note = await host.contextNote()
        XCTAssertTrue(note.contains("line 3 of 8"), note)
        XCTAssertTrue(note.contains(host.lines[2]), note)
    }

    // MARK: Scripted provider

    private func text(_ events: [AgentStreamEvent]) -> String {
        events.compactMap { if case .textDelta(let t) = $0 { return t } else { return nil } }.joined()
    }

    private func call(_ events: [AgentStreamEvent]) -> (name: String, args: [String: Any])? {
        for event in events { if case .toolCallComplete(_, let name, let args, _) = event { return (name, args) } }
        return nil
    }

    private func stop(_ events: [AgentStreamEvent]) -> AgentStopReason? {
        guard case .done(let reason)? = events.last else { return nil }
        return reason
    }

    func testQuestionGetsText() {
        let events = PlaygroundScriptedProvider.plan(messages: [
            AgentMessage(role: .user, parts: [.text("What does this line say?\n\nAbout: Line 4")]),
        ])
        XCTAssertNil(call(events))
        XCTAssertEqual(stop(events), .endTurn)
        XCTAssertTrue(text(events).contains("Line 4"), text(events))
    }

    func testEditRequestCallsTool() throws {
        let events = PlaygroundScriptedProvider.plan(messages: [
            AgentMessage(role: .user, parts: [.text("Rewrite it shorter\n\nAbout: Line 5")]),
        ])
        let made = try XCTUnwrap(call(events))
        XCTAssertEqual(made.name, "senko_playground")
        XCTAssertEqual(made.args["action"] as? String, "set_line")
        XCTAssertEqual(made.args["index"] as? Int, 5)
        XCTAssertEqual(made.args["text"] as? String, PlaygroundDocument.rewrites[4])
        XCTAssertEqual(stop(events), .toolUse)
    }

    func testToolResultGetsClosingLine() {
        let events = PlaygroundScriptedProvider.plan(messages: [
            AgentMessage(role: .user, parts: [.text("Rewrite line 2")]),
            AgentMessage(role: .assistant, parts: [.toolUse(id: "p1", name: "senko_playground",
                                                            input: ["action": "set_line", "index": 2, "text": "New"])]),
            AgentMessage(role: .user, parts: [.toolResult(id: "p1", name: "senko_playground", content: "ok", isError: false)]),
            AgentMessage(role: .user, parts: [.text("\n\n\(EditorContextNote.open)\nnote\n\(EditorContextNote.close)")]),
        ])
        XCTAssertNil(call(events))
        XCTAssertEqual(stop(events), .endTurn)
        XCTAssertTrue(text(events).contains("Line 2"), text(events))
    }

    // MARK: Provider config (review fix 2)

    /// A scripted playground send runs on the in-memory pinned model: the default group, the providers and the provider
    /// file are as they were (nothing to save or sync to the developer's other devices).
    func testScriptedSendLeavesProviderConfigAlone() async throws {
        let store = ProviderConfigStore.shared
        let before = store.config
        let url = ProviderConfigStore.configFileURLForBackup
        let fileBefore = (try? String(contentsOf: url, encoding: .utf8)) ?? ""
        XCTAssertFalse(fileBefore.contains("playground-scripted"), "a previous run left the playground model behind")

        let model = EditorChatPlaygroundModel(scripted: true, demo: true)
        await model.session.open()
        let vm = try XCTUnwrap(model.session.vm)
        XCTAssertTrue(vm.isReady)
        vm.inputText = "Rewrite it shorter\n\nAbout: Line 3"
        vm.send()
        let deadline = Date().addingTimeInterval(20)
        while model.host.state.undo != .available || vm.isProcessing {
            if Date() > deadline { break }
            try await Task.sleep(nanoseconds: 50_000_000)
        }
        XCTAssertEqual(model.host.lines[2], PlaygroundDocument.rewrites[2], "the scripted send ran")

        let after = store.config
        XCTAssertEqual(after.defaultPrimaryGroupId, before.defaultPrimaryGroupId)
        XCTAssertEqual(after.instances, before.instances)
        XCTAssertEqual(after.modelEntries, before.modelEntries)
        XCTAssertEqual(after.modelGroups, before.modelGroups)
        // Saves are written straight away; give any queued write a moment.
        try await Task.sleep(nanoseconds: 300_000_000)
        let fileAfter = (try? String(contentsOf: url, encoding: .utf8)) ?? ""
        XCTAssertFalse(fileAfter.contains("playground-scripted"))
        XCTAssertEqual(Self.defaultGroup(in: fileAfter), Self.defaultGroup(in: fileBefore))

        let sid = vm.sessionId
        model.session.close()
        if let sid { await ChatStore.shared.deleteSessionLocalOnly(sid) }
    }

    private static func defaultGroup(in json: String) -> String? {
        guard let data = json.data(using: .utf8),
              let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return nil }
        return object["defaultPrimaryGroupId"] as? String
    }

    // MARK: End to end

    func testScriptedRunEditsTheDocument() async throws {
        let h = AgentLoopHarness()
        await h.start()
        let host = makeHost()
        h.vm.agentProviderOverride = { PlaygroundScriptedProvider(model: $0.model, chunkDelay: 0) }
        h.vm.attach(host)
        h.seedUserTurn("Rewrite it shorter\n\nAbout: Line 3")
        try await h.vm.runAgentLoop()

        XCTAssertEqual(host.lines[2], PlaygroundDocument.rewrites[2])
        XCTAssertEqual(host.state.undo, EditorPanelUndo.available)
        XCTAssertFalse(host.state.senkoEditing)
        let reply = h.vm.messages.last { $0.role == .assistant }
        XCTAssertNotNil(reply)
        h.vm.detach()
        EditorDocumentCatalog.reset()
        await h.stop()
    }
}
#endif
