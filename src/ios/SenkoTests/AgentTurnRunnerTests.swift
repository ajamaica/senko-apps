import XCTest
@testable import Senko

/// `AgentTurnRunner` with a scripted provider and a fake tool executor, plus
/// its pure helpers.
@MainActor
final class AgentTurnRunnerTests: XCTestCase {
    private typealias S = AgentScript
    private var h: AgentLoopHarness!

    /// Marks each call's block and answers it, recording what it was given.
    private final class FakeExecutor: ToolCallExecuting {
        let vm: AIChatViewModel
        var cancel = false
        private(set) var batches: [(ids: [String], blocks: [Int], msgIdx: Int)] = []

        init(vm: AIChatViewModel) { self.vm = vm }

        func execute(_ calls: [TurnStreamResult.ToolEntry], msgIdx: Int,
                     tools: [AgentToolDefinition]) async -> ToolBatchResult {
            batches.append((calls.map(\.id), calls.map(\.blockIdx), msgIdx))
            var batch = ToolBatchResult()
            for call in calls {
                let block = vm.messages[msgIdx].blocks[call.blockIdx]
                block.content = "ran \(call.name)"
                block.toolStatus = cancel ? .cancelled : .success
                batch.parts.append(.toolResult(id: call.id, name: call.name, content: "ok \(call.id)", isError: false))
                let shot = ToolSnapshot(type: .text, text: "shot \(call.id)", mediaRef: nil, duration: nil)
                batch.snapshots[call.id] = (call.name, shot)
                batch.snapshotItems.append(ToolSnapshotItem(id: call.id, toolName: call.name, snapshot: shot,
                                                            mediaResolver: { _ in URL(fileURLWithPath: "/dev/null") }))
            }
            batch.cancelled = cancel
            return batch
        }
    }

    override func setUp() async throws {
        h = AgentLoopHarness()
        await h.start()
        h.seedUserTurn()
    }

    override func tearDown() async throws {
        await h.stop()
        h = nil
    }

    func testExecutorResultsArePersistedWithTheBlockStatuses() async throws {
        let fake = FakeExecutor(vm: h.vm)
        h.vm.toolCallExecutorOverride = fake
        h.provider.script(
            .reply(S.text("Two calls.") + S.tool("x1", "anything", ["a": 1]) + S.tool("x2", "other", [:]) + [S.toolUse]),
            .reply(S.text("Done.") + [S.endTurn])
        )
        try await h.vm.runAgentLoop()

        XCTAssertEqual(fake.batches.count, 1)
        XCTAssertEqual(fake.batches[0].ids, ["x1", "x2"])
        XCTAssertEqual(fake.batches[0].blocks, [1, 2])
        XCTAssertEqual(fake.batches[0].msgIdx, 1)
        XCTAssertEqual(h.vm.toolSnapshots.suffix(2).map(\.id), ["x1", "x2"])

        let rows = await h.rows()
        XCTAssertEqual(rows.count, 3)
        guard case .toolResult(let first)? = rows[1].parts.first else { return XCTFail("tool results expected") }
        XCTAssertEqual(first.output, "ok x1")
        XCTAssertEqual(first.status, "success")
        XCTAssertEqual(first.snapshot?.text, "shot x1")
        XCTAssertEqual(AgentTranscript.requests(h.provider).components(separatedBy: "\n").last,
                       "req1: user{text} assistant{text,use:x1,use:x2} user{result:x1,result:x2}")
        XCTAssertEqual(h.vm.messages[1].blocks.map(\.content), ["Two calls.", "ran anything", "ran other", "Done."])
    }

    func testCancelledBatchStopsAfterPersistingTheResults() async throws {
        let fake = FakeExecutor(vm: h.vm)
        fake.cancel = true
        h.vm.toolCallExecutorOverride = fake
        h.provider.script(.reply(S.tool("c1", "anything", [:]) + [S.usage(8, 2), S.toolUse]))
        try await h.vm.runAgentLoop()

        XCTAssertEqual(h.provider.requests.count, 1)
        let rows = await h.rows()
        XCTAssertEqual(rows.count, 2)
        guard case .toolResult(let result)? = rows[1].parts.first else { return XCTFail("tool result expected") }
        XCTAssertEqual(result.status, "cancelled")
        let message = h.vm.messages[1]
        XCTAssertFalse(message.isAwaitingModelResponse)
        XCTAssertEqual(message.usage?.inputTokens, 8)
        XCTAssertEqual(h.vm.committedBlockCount, 1)
        XCTAssertFalse(h.vm.canResume)
    }

    func testFallbackGroupRules() {
        let store = ProviderConfigStore.shared
        let inside = h.entries[0]
        let sid = h.sid
        XCTAssertEqual(AgentTurnRunner.fallbackGroup(for: inside, sessionId: sid), h.groupId,
                       "no binding: the default group when the entry is a member")
        XCTAssertEqual(AgentTurnRunner.fallbackGroup(for: inside, sessionId: nil), h.groupId)
        let outsider = ProviderGraph.entry(ProviderGraph.instance("Elsewhere"), model: "outside")
        XCTAssertNil(AgentTurnRunner.fallbackGroup(for: outsider, sessionId: sid))

        store.setBinding(SessionModelBinding(sessionId: sid, primarySource: .directEntry(modelEntryId: inside.id),
                                             subModelSource: nil), for: sid)
        XCTAssertNil(AgentTurnRunner.fallbackGroup(for: inside, sessionId: sid), "a direct pin never falls back")
        store.setBinding(SessionModelBinding(sessionId: sid, primarySource: .group(groupId: "g-x", resolvedEntryId: inside.id),
                                             subModelSource: nil), for: sid)
        XCTAssertEqual(AgentTurnRunner.fallbackGroup(for: outsider, sessionId: sid), "g-x")
    }

    func testEmptyReplyAndUnspokenTail() {
        var r = TurnStreamResult()
        r.stopReason = .endTurn
        XCTAssertTrue(r.isEmptyReply)
        r.stopReason = nil
        XCTAssertTrue(r.isEmptyReply, "no stop reason and no content is empty too")
        for reason in [AgentStopReason.maxTokens, .refusal] {
            r.stopReason = reason
            XCTAssertFalse(r.isEmptyReply)
        }
        r.stopReason = .endTurn
        r.reasoningContent = "thought"
        XCTAssertFalse(r.isEmptyReply)
        r.reasoningContent = ""
        r.assistantText = "Hello there. Rest "
        r.spokenTextOffset = 13
        XCTAssertFalse(r.isEmptyReply)
        XCTAssertEqual(r.unspokenTail, "Rest")
        r.spokenTextOffset = r.assistantText.count
        XCTAssertEqual(r.unspokenTail, "")
    }

    func testSystemPromptEndsWithTheMemoryStatus() throws {
        let vm = h.vm!
        vm.memoryEnabled = false
        let off = vm.agentSystemPrompt(for: h.entries[0].model)
        XCTAssertTrue(off.hasPrefix(vm.baseSystemPrompt))
        XCTAssertTrue(off.contains("Memory status: DISABLED for this session."))
        vm.memoryEnabled = true
        // The memory status closes the instructions; only the runtime line (local time, languages) follows it.
        let on = vm.agentSystemPrompt(for: h.entries[0].model)
        let status = try XCTUnwrap(on.range(of: "memory_get / memory_write are in your tool list."))
        let tail = on[status.upperBound...]
        XCTAssertTrue(tail.isEmpty || tail.hasPrefix("\n\nApproximate local time: "), String(tail))
    }

    func testImageBudgetReminderNamesTheLimit() {
        XCTAssertEqual(ToolCallExecutor.imageBudgetReminder(stripped: 2),
                       "<system-reminder>2 image(s) from read_image were replaced with text placeholders because the context image limit (20) was reached. Summarize your findings so far, then use read_image again to view the remaining images in a new batch.</system-reminder>")
    }
}
