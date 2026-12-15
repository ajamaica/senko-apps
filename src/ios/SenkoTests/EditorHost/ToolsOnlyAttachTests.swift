import XCTest
@testable import Senko

/// The lighter attach a chat-opened browser uses: the host's tools, prompt
/// section and note join the owning chat's requests, but the chat stays a
/// normal chat (not embedded, no `documentRef`) and a detach leaves its run going.
@MainActor
final class ToolsOnlyAttachTests: XCTestCase {
    private typealias S = AgentScript
    private var h: AgentLoopHarness!
    private var host: FakeEditorHost!

    private static let note = "Tab 2 of 3"

    override func setUp() async throws {
        h = AgentLoopHarness()
        await h.start()
        h.seedUserTurn()
        host = FakeEditorHost(documentRef: DocumentRef(kind: "browser", id: "home", name: "Browser"))
        host.tools = [AgentToolDefinition(name: "senko_test", description: "Test editor tool.",
                                          parameters: ["x": AgentToolParam(type: .integer, description: "A number.")],
                                          required: [])]
        host.promptSection = "You are in the user's browser with the senko_test tool."
        host.note = Self.note
    }

    override func tearDown() async throws {
        await h.stop()
        h = nil
        host = nil
    }

    private func texts(_ message: AgentMessage) -> [String] {
        message.parts.compactMap { if case .text(let t) = $0 { return t } else { return nil } }
    }

    func testToolsOnlyAddsToolsPromptAndNote() async throws {
        h.vm.attach(host, mode: .toolsOnly)
        XCTAssertFalse(h.vm.isEmbedded)
        XCTAssertNil(h.vm.documentRef)
        XCTAssertEqual(h.vm.editorAttachMode, .toolsOnly)
        XCTAssertFalse(AIChatViewModel.embeddedViewModels.contains { $0.vm === h.vm },
                       "a tools-only attach doesn't register as an editor's chat")

        h.provider.script(.reply(S.tool("t1", "senko_test", ["x": 1]) + [S.toolUse]),
                          .reply(S.text("done") + [S.endTurn]))
        try await h.vm.runAgentLoop()

        let first = try XCTUnwrap(h.provider.requests.first)
        XCTAssertTrue(first.toolNames.contains("senko_test"))
        XCTAssertTrue(try XCTUnwrap(first.systemPrompt).contains(host.promptSection))
        let lastUser = try XCTUnwrap(first.messages.last { $0.role == .user })
        XCTAssertTrue(texts(lastUser).contains { $0.contains(EditorContextNote.open) && $0.contains(Self.note) })
        XCTAssertEqual(host.handled.map(\.name), ["senko_test"])
        XCTAssertEqual(host.ends, [.completed])
        XCTAssertFalse(h.vm.isEmbedded)
        XCTAssertNil(h.vm.documentRef)
    }

    /// A Code conversation never takes a tools-only host: attach itself refuses it, whoever calls it.
    func testCodeConversationRefusesAToolsOnlyAttach() {
        let code = DocumentRef(kind: "code", id: UUID().uuidString, name: "Project")
        h.vm.documentRef = code
        h.vm.attach(host, mode: .toolsOnly)
        XCTAssertNil(h.vm.editorHost, "no lent host")
        XCTAssertEqual(h.vm.documentRef, code)
        XCTAssertFalse(h.vm.editorToolNames.contains("senko_test"))
        // An ordinary chat still takes it (control).
        h.vm.documentRef = nil
        h.vm.attach(host, mode: .toolsOnly)
        XCTAssertEqual(h.vm.editorAttachMode, .toolsOnly)
        h.vm.detach()
    }

    func testToolsOnlyDetachKeepsRunGoing() async throws {
        h.vm.kernelStatus = .booted
        h.vm.attach(host, mode: .toolsOnly)
        h.provider.script(.reply(S.tool("t1", "senko_test", ["x": 1]) + [S.toolUse]),
                          .stall(S.text("done") + [S.endTurn]))
        h.vm.inputText = "open the second tab"
        h.vm.send()
        let second = await h.waitUntil(timeout: 20) { self.h.provider.requests.count >= 2 }
        XCTAssertTrue(second)
        try? await Task.sleep(nanoseconds: 300_000_000)

        h.vm.detach()
        XCTAssertNil(h.vm.editorHost)
        XCTAssertNil(h.vm.editorAttachMode)
        try? await Task.sleep(nanoseconds: 300_000_000)
        XCTAssertTrue(h.vm.isProcessing, "a tools-only detach doesn't stop the run")
        XCTAssertEqual(host.ends, [])

        h.provider.releaseStalls()
        let finished = await h.waitUntil(timeout: 20) { !self.h.vm.isProcessing }
        XCTAssertTrue(finished)
        XCTAssertEqual(host.ends, [.completed])
        XCTAssertTrue(AgentTranscript.history(h.vm).contains("done"))
        XCTAssertNil(h.vm.messages.last?.error)
        XCTAssertEqual(h.vm.messages.last?.role, .assistant)
    }

    // MARK: Greptile r1 (P2: a closed browser isn't an unknown tool)

    private static let closedText = "The Browser is closed (test)."

    private func toolResult(_ id: String) -> String? {
        h.vm.agentHistory.flatMap(\.parts).compactMap { part -> String? in
            if case .toolResult(let rid, _, let content, _, _, _, _, _) = part, rid == id { return content }
            return nil
        }.first
    }

    /// Tools-only attach, the run starts, the panel closes mid-run: a later call of the host's tool in the same run gets
    /// the kind's closed text (not "Unknown tool"), the tool stays offered, and no document link is added. The next run
    /// has no such tool.
    func testDetachMidRunAnswersClosedThenNextRunHasNoTool() async throws {
        EditorDocumentCatalog.register(kind: "browser", stubTools: host.tools, stubText: Self.closedText) { _ in false }
        defer { EditorDocumentCatalog.reset() }
        h.vm.kernelStatus = .booted
        h.vm.attach(host, mode: .toolsOnly)
        h.provider.script(.reply(S.tool("t1", "senko_test", ["x": 1]) + [S.toolUse]),
                          .stall(S.tool("t2", "senko_test", ["x": 2]) + [S.toolUse]),
                          .reply(S.text("done") + [S.endTurn]))
        h.vm.inputText = "open the second tab"
        h.vm.send()
        let second = await h.waitUntil(timeout: 20) { self.h.provider.requests.count >= 2 }
        XCTAssertTrue(second)
        try? await Task.sleep(nanoseconds: 300_000_000)

        h.vm.detach()
        h.provider.releaseStalls()
        let finished = await h.waitUntil(timeout: 20) { !self.h.vm.isProcessing }
        XCTAssertTrue(finished)
        XCTAssertEqual(host.handled.map(\.name), ["senko_test"], "only the call before the detach reached the host")
        XCTAssertEqual(toolResult("t2"), Self.closedText)
        let third = try XCTUnwrap(h.provider.requests.dropFirst(2).first)
        XCTAssertTrue(third.toolNames.contains("senko_test"), "still offered for the rest of the run")
        XCTAssertNil(h.vm.documentRef, "no document link")

        h.provider.script(.reply(S.text("next") + [S.endTurn]))
        h.vm.inputText = "and now?"
        h.vm.send()
        let next = await h.waitUntil(timeout: 20) { self.h.provider.requests.count >= 4 && !self.h.vm.isProcessing }
        XCTAssertTrue(next)
        let fourth = try XCTUnwrap(h.provider.requests.dropFirst(3).first)
        XCTAssertFalse(fourth.toolNames.contains("senko_test"), "the next run has no senko_test")
        XCTAssertTrue(h.vm.editorTools().isEmpty)
        XCTAssertNil(h.vm.documentRef)
    }

    func testEmbeddedDetachStillCancels() async throws {
        h.vm.kernelStatus = .booted
        h.vm.attach(host)
        XCTAssertTrue(h.vm.isEmbedded)
        XCTAssertEqual(h.vm.editorAttachMode, .embedded)
        XCTAssertEqual(h.vm.documentRef, host.documentRef)
        h.provider.script(.reply(S.tool("t1", "senko_test", ["x": 1]) + [S.toolUse]), .stall([]))
        h.vm.inputText = "open the second tab"
        h.vm.send()
        let second = await h.waitUntil(timeout: 20) { self.h.provider.requests.count >= 2 }
        XCTAssertTrue(second)
        try? await Task.sleep(nanoseconds: 300_000_000)

        h.vm.detach()
        let stopped = await h.waitUntil(timeout: 20) { !self.h.vm.isProcessing && self.host.ends.count == 1 }
        XCTAssertTrue(stopped)
        XCTAssertEqual(host.ends, [.stopped])
        XCTAssertFalse(h.vm.isEmbedded)
        XCTAssertEqual(h.vm.documentRef, host.documentRef, "the chat still belongs to the document")
    }
}
