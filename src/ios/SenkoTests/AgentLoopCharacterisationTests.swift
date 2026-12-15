import XCTest
@testable import Senko

/// Characterisation of the agent loop (`runAgentLoop`), the stream consumer and
/// tool dispatch, driven through a real view model with scripted providers.
///
/// Each test compares one canonical transcript — what is on screen, the model
/// history, the stored rows (parts_json, token_usage, statuses, attribution) and
/// what every request carried — against the output of the code before the
/// chat-core PR 6 rewrite.
@MainActor
final class AgentLoopCharacterisationTests: XCTestCase {
    private typealias S = AgentScript
    private var h: AgentLoopHarness!

    override func setUp() async throws {
        h = AgentLoopHarness()
    }

    override func tearDown() async throws {
        await h.stop()
        h = nil
    }

    private func transcript(redact: Set<String> = []) async -> String {
        let rows = await h.rows()
        let vm = h.vm!
        var out = "UI\n" + AgentTranscript.ui(vm, redact: redact)
        out += "\nHISTORY\n" + AgentTranscript.history(vm, rows: rows, redact: redact)
        out += "\nROWS\n" + AgentTranscript.rows(rows, entries: h.entries, redact: redact)
        for (i, p) in h.providers.enumerated() {
            out += "\nREQUESTS p\(i)\n" + AgentTranscript.requests(p)
        }
        out += "\nSTATE canResume=\(vm.canResume) committed=\(vm.committedBlockCount)"
        out += " session=\(vm.sessionInputTokens)/\(vm.sessionOutputTokens)/\(vm.sessionCacheWriteTokens)/\(vm.sessionCacheReadTokens)"
        out += " snapshots=\(vm.toolSnapshots.count) fallbackTrigger=\(vm.fallbackTrigger)"
        for (i, entry) in h.entries.enumerated() {
            out = out.replacingOccurrences(of: entry.model.id, with: "<model\(i)>")
        }
        return out
    }

    private func check(_ name: String, _ expected: String, redact: Set<String> = [],
                       file: StaticString = #filePath, line: UInt = #line) async {
        let actual = await transcript(redact: redact)
        XCTAssertEqual(actual, expected, file: file, line: line)
        XCTAssertEqual(h.providers.map(\.unplayedSteps), h.providers.map { _ in 0 }, "every scripted step is used",
                       file: file, line: line)
    }

    // MARK: Plain replies

    func testPlainTextReply() async throws {
        await h.start()
        h.seedUserTurn()
        h.provider.script(.reply(S.text("Hello ", "world.") + [S.usage(10, 5, create: 2, read: 3), S.endTurn]))
        try await h.vm.runAgentLoop()
        await check("plainText", Golden.plainText)
    }

    func testThinkingThenTextKeepsReasoning() async throws {
        await h.start()
        h.seedUserTurn()
        h.provider.script(.reply(S.thinking("Let me ", "think.") + [.reasoningContent("Let me think.")]
                                 + S.text("Answer") + [S.endTurn]))
        try await h.vm.runAgentLoop()
        await check("thinkingThenText", Golden.thinkingThenText)
    }

    func testThinkingOnlyReplyWithReasoningIsNotEmpty() async throws {
        await h.start()
        h.seedUserTurn()
        h.provider.script(.reply(S.thinking("Only thinking") + [.reasoningContent("Only thinking"), S.endTurn]))
        try await h.vm.runAgentLoop()
        await check("thinkingOnly", Golden.thinkingOnly)
    }

    func testWhitespaceOnlyReply() async throws {
        await h.start()
        h.seedUserTurn()
        h.provider.script(.reply(S.text("  \n ") + [S.endTurn]))
        try await h.vm.runAgentLoop()
        await check("whitespaceOnly", Golden.whitespaceOnly)
    }

    func testMaxTokensWithoutToolsIsResumable() async throws {
        await h.start()
        h.seedUserTurn()
        h.provider.script(.reply(S.text("Cut") + [.done(stopReason: .maxTokens)]))
        try await h.vm.runAgentLoop()
        await check("maxTokens", Golden.maxTokens)
    }

    func testMissingStopReasonMarksPartialReply() async throws {
        await h.start()
        h.seedUserTurn()
        h.provider.script(.reply(S.text("Partial")))
        try await h.vm.runAgentLoop()
        await check("noStopReason", Golden.noStopReason)
    }

    func testRefusalSurfacesWithoutRetry() async throws {
        await h.start()
        h.seedUserTurn()
        h.provider.script(.reply([.done(stopReason: .refusal)]))
        try await h.vm.runAgentLoop()
        await check("refusal", Golden.refusal)
    }

    func testNoConfiguredModelAppendsErrorMessage() async throws {
        await h.start()
        h.seedUserTurn()
        h.vm.sessionId = nil
        let original = ProviderConfigStore.shared.config
        ProviderConfigStore.shared.applyConfig(ProviderGraph.config(instances: [], entries: []))
        defer { ProviderConfigStore.shared.applyConfig(original) }
        try await h.vm.runAgentLoop()
        XCTAssertEqual(AgentTranscript.ui(h.vm), "[0] user content=\"hi\"\n[1] assistant error=\"No model configured. Add a provider in Settings.\"")
        XCTAssertTrue(h.provider.requests.isEmpty)
    }

    // MARK: Tools

    func testToolRoundThenFinalText() async throws {
        await h.start()
        h.seedUserTurn()
        h.provider.script(
            .reply(S.text("Checking.") + S.tool("tu1", "char_probe", ["q": "a", "tool_title": "Probe A"], signature: "sig-1")
                   + [S.usage(100, 10, create: 5, read: 50), S.toolUse]),
            .reply(S.text("Done.") + [S.usage(150, 20, read: 90), S.endTurn])
        )
        try await h.vm.runAgentLoop()
        await check("toolRound", Golden.toolRound)
    }

    func testParallelToolsOneFailingWithDuplicateIds() async throws {
        await h.start(memory: true)
        h.seedUserTurn()
        h.provider.script(
            .reply(S.tool("dup", "memory_get", ["keywords": "zz-no-such-memory-term", "tool_title": "Look"])
                   + S.tool("dup", "char_missing", ["x": 1]) + [S.toolUse]),
            .reply(S.text("Both ran.") + [S.endTurn])
        )
        try await h.vm.runAgentLoop()
        await check("parallelTools", Golden.parallelTools, redact: ["dup"])
    }

    func testThreeRoundsWithThinkingBetweenTools() async throws {
        await h.start()
        h.seedUserTurn()
        h.provider.script(
            .reply(S.thinking("plan") + S.tool("r1", "char_a", ["n": 1]) + [S.toolUse]),
            .reply(S.thinking("again") + S.text("Step two.") + S.tool("r2", "char_b", ["n": 2]) + [S.toolUse]),
            .reply(S.thinking("wrap") + S.text("All done.") + [S.endTurn])
        )
        try await h.vm.runAgentLoop()
        await check("threeRounds", Golden.threeRounds)
    }

    func testToolCallWithEndTurnStopsAfterTools() async throws {
        await h.start()
        h.seedUserTurn()
        h.provider.script(.reply(S.text("Calling.") + S.tool("e1", "char_end", ["k": "v"]) + [S.endTurn]))
        try await h.vm.runAgentLoop()
        await check("toolThenEndTurn", Golden.toolThenEndTurn)
    }

    func testToolCallWithMaxTokensStopsAfterToolsWithError() async throws {
        await h.start()
        h.seedUserTurn()
        h.provider.script(.reply(S.tool("m1", "char_max", ["k": "v"]) + [.done(stopReason: .maxTokens)]))
        try await h.vm.runAgentLoop()
        await check("toolThenMaxTokens", Golden.toolThenMaxTokens)
    }

    func testEmptyReplyAfterToolResultGetsOneReminderRound() async throws {
        await h.start()
        h.seedUserTurn()
        h.provider.script(
            .reply(S.tool("t1", "char_probe", ["q": 1]) + [S.toolUse]),
            .reply([S.endTurn]),
            .reply(S.text("Recovered after nudge.") + [S.endTurn])
        )
        try await h.vm.runAgentLoop()
        await check("emptyAfterToolReminder", Golden.emptyAfterToolReminder)
    }

    func testQueuedPromptInterruptsAfterToolRound() async throws {
        await h.start()
        h.seedUserTurn()
        let queued = QueuedPrompt(text: "also this", attachments: [])
        let bubble = ChatMessage(role: .user, content: "also this", isQueued: true)
        bubble.queuedPromptId = queued.id
        h.vm.messages.append(bubble)
        h.vm.promptQueue = [queued]
        h.provider.script(
            .reply(S.text("Working.") + S.tool("q1", "char_probe", ["q": 1]) + [S.usage(9, 1), S.toolUse]),
            .reply(S.text("Answering the queued one.") + [S.usage(12, 4), S.endTurn])
        )
        try await h.vm.runAgentLoop()
        XCTAssertFalse(bubble.isQueued)
        XCTAssertTrue(h.vm.promptQueue.isEmpty)
        await check("queuedAfterTool", Golden.queuedAfterTool)
    }

    func testQueuedPromptStartsNewTurnAfterFinalReply() async throws {
        await h.start()
        h.seedUserTurn()
        let queued = QueuedPrompt(text: "next question", attachments: [])
        h.vm.promptQueue = [queued]
        h.provider.script(
            .reply(S.text("First answer.") + [S.endTurn]),
            .reply(S.text("Second answer.") + [S.endTurn])
        )
        try await h.vm.runAgentLoop()
        await check("queuedAfterFinal", Golden.queuedAfterFinal)
    }

    // MARK: Cancellation

    func testCancelMidStreamFlushesTextAndPersistsNothing() async throws {
        await h.start()
        h.seedUserTurn()
        h.provider.script(.stall(S.text("Partial ", "answer")))
        let vm = h.vm!
        let task = Task { @MainActor in try await vm.runAgentLoop() }
        let started = await h.waitUntil { vm.messages.last?.blocks.first?.content.isEmpty == false }
        XCTAssertTrue(started)
        try? await Task.sleep(nanoseconds: 300_000_000)
        task.cancel()
        do {
            try await task.value
            XCTFail("expected cancellation")
        } catch is CancellationError {
        }
        await check("cancelMidStream", Golden.cancelMidStream)
    }

    func testCancelDuringToolExecutionCommitsPairedHistory() async throws {
        await h.start()
        h.seedUserTurn()
        h.provider.script(.reply(S.text("Waiting.")
                                 + S.tool("w1", "shell_execute", ["command": "echo hi", "delay": 30, "tool_title": "Wait"])
                                 + [S.toolUse]))
        let vm = h.vm!
        let task = Task { @MainActor in try await vm.runAgentLoop() }
        let waiting = await h.waitUntil { vm.messages.last?.blocks.last?.content.hasPrefix("⏳") == true }
        XCTAssertTrue(waiting)
        vm.userDidCancel = true
        task.cancel()
        try await task.value
        vm.userDidCancel = false
        await check("cancelDuringTool", Golden.cancelDuringTool)
    }

    // MARK: Errors, retries and fallback

    func testMidStreamTransientErrorRetriesAndCountsInterrupt() async throws {
        await h.start()
        h.seedUserTurn()
        h.provider.script(
            .breakOff(S.text("lost"), Senko.LLMError.transientError(message: "boom")),
            .reply(S.text("Recovered") + [S.usage(7, 3), S.endTurn])
        )
        try await h.vm.runAgentLoop()
        await check("midStreamRetry", Golden.midStreamRetry)
    }

    func testErrorDuringToolInputClearsStreamingToolBlock() async throws {
        await h.start()
        h.seedUserTurn()
        h.provider.script(
            .breakOff(S.text("Let me run") + [.contentBlockStart(.toolUse(id: "p1", name: "char_probe")),
                                               .toolInputDelta(name: "char_probe", accumulated: "{\"q\":")],
                      Senko.LLMError.networkError(underlying: URLError(.networkConnectionLost))),
            .reply(S.text("Answer without tool.") + [S.endTurn])
        )
        try await h.vm.runAgentLoop()
        await check("errorDuringToolInput", Golden.errorDuringToolInput)
    }

    func testRetryAfterCommittedRoundKeepsCommittedBlocks() async throws {
        await h.start()
        h.seedUserTurn()
        h.provider.script(
            .reply(S.text("First.") + S.tool("c1", "char_probe", ["q": 1]) + [S.toolUse]),
            .breakOff(S.text("half"), Senko.LLMError.transientError(message: "drop")),
            .reply(S.text("Second.") + [S.endTurn])
        )
        try await h.vm.runAgentLoop()
        await check("retryKeepsCommitted", Golden.retryKeepsCommitted)
    }

    func testEmptyResponseIsRetriedOnceOnTheSameModel() async throws {
        await h.start()
        h.seedUserTurn()
        h.provider.script(
            .reply([S.endTurn]),
            .reply(S.text("Now it works.") + [S.endTurn])
        )
        try await h.vm.runAgentLoop()
        await check("emptyRetried", Golden.emptyRetried)
    }

    func testPersistentlyEmptyRepliesEndWithEmptyResponseError() async throws {
        await h.start()
        h.seedUserTurn()
        h.provider.script(.reply([S.endTurn]), .reply([S.endTurn]), .reply([S.endTurn]))
        try await h.vm.runAgentLoop()
        await check("persistentlyEmpty", Golden.persistentlyEmpty)
    }

    func testNonRetryableMidStreamErrorPropagates() async throws {
        await h.start()
        h.seedUserTurn()
        h.provider.script(.breakOff(S.text("x"), Senko.LLMError.providerError(message: "bad request")))
        do {
            try await h.vm.runAgentLoop()
            XCTFail("expected the provider error")
        } catch let error as Senko.LLMError {
            XCTAssertEqual(error.errorDescription, "Provider error: bad request")
        }
        await check("nonRetryable", Golden.nonRetryable)
    }

    func testFallbackToNextGroupMemberWhenOpenIsRateLimited() async throws {
        await h.start(models: 2)
        h.seedUserTurn()
        h.providers[0].script(.refuse(Senko.LLMError.rateLimited))
        h.providers[1].script(.reply(S.text("From backup.") + [S.usage(4, 2), S.endTurn]))
        try await h.vm.runAgentLoop()
        await check("fallbackAtOpen", Golden.fallbackAtOpen)
        let binding = ProviderConfigStore.shared.binding(for: h.sid)
        guard case .group(let gid, let resolved)? = binding?.primarySource else { return XCTFail("group binding expected") }
        XCTAssertEqual(gid, h.groupId)
        XCTAssertEqual(resolved, h.entries[1].id)
    }

    func testMidStreamFailuresFallBackAfterRetry() async throws {
        await h.start(models: 2)
        h.seedUserTurn()
        h.providers[0].script(
            .breakOff(S.text("one"), Senko.LLMError.transientError(message: "a")),
            .breakOff(S.text("two"), Senko.LLMError.transientError(message: "b")),
            .refuse(Senko.LLMError.rateLimited)
        )
        h.providers[1].script(.reply(S.text("Backup answer.") + [S.endTurn]))
        try await h.vm.runAgentLoop()
        await check("midStreamFallback", Golden.midStreamFallback)
    }

    func testAlwaysStrategySkipsRetryOnMidStreamError() async throws {
        await h.start(models: 2, fallback: .always)
        h.seedUserTurn()
        h.providers[0].script(
            .breakOff(S.text("one"), Senko.LLMError.transientError(message: "a")),
            .refuse(Senko.LLMError.transientError(message: "still down"))
        )
        h.providers[1].script(.reply(S.text("Backup answer.") + [S.endTurn]))
        try await h.vm.runAgentLoop()
        await check("alwaysStrategy", Golden.alwaysStrategy)
    }

    // MARK: Messages changed under the loop

    func testAssistantMessageRemovedDuringRequestStopsTheLoop() async throws {
        await h.start()
        h.seedUserTurn()
        let vm = h.vm!
        h.provider.onRequest = { n in
            if n == 2 { vm.messages.removeLast() }
        }
        h.provider.script(
            .reply(S.text("Round one.") + S.tool("g1", "char_probe", ["q": 1]) + [S.toolUse]),
            .reply(S.text("Into the void.") + [S.endTurn])
        )
        // The text has nowhere to go; the loop stops without an error (it used
        // to read the lost reply as empty and throw "Server returned an empty
        // response").
        try await vm.runAgentLoop()
        await check("messageRemoved", Golden.messageRemoved)
    }

    func testRebuiltMessageIsAdoptedAtTheNextRound() async throws {
        await h.start()
        h.seedUserTurn()
        let vm = h.vm!
        h.provider.onRequest = { n in
            guard n == 2 else { return }
            // What a reload from the DB does: same content, new instances.
            let old = vm.messages[1]
            let rebuilt = ChatMessage(role: .assistant, content: "", blocks: old.blocks.map {
                AssistantBlock(kind: $0.kind, content: $0.content, toolStatus: $0.toolStatus, toolUseId: $0.toolUseId)
            })
            vm.messages[1] = rebuilt
        }
        h.provider.script(
            .reply(S.text("One.") + S.tool("a1", "char_a", ["n": 1]) + [S.toolUse]),
            .reply(S.text("Two.") + S.tool("a2", "char_b", ["n": 2]) + [S.toolUse]),
            .reply(S.text("Three.") + [S.endTurn])
        )
        try await vm.runAgentLoop()
        await check("messageRebuilt", Golden.messageRebuilt)
    }

    // MARK: Resume and limits

    func testResumeAtExistingMessageKeepsCommittedBlocks() async throws {
        await h.start()
        let vm = h.vm!
        vm.messages.append(ChatMessage(role: .user, content: "hi"))
        let earlier = AssistantBlock(kind: .text, content: "Earlier.")
        let tool = AssistantBlock(kind: .shellTool(command: "char_old"), content: "old", toolStatus: .success, toolUseId: "o1")
        vm.messages.append(ChatMessage(role: .assistant, content: "", blocks: [earlier, tool]))
        vm.agentHistory = [
            AgentMessage(role: .user, parts: [.text("hi")]),
            AgentMessage(role: .assistant, parts: [.text("Earlier."), .toolUse(id: "o1", name: "char_old", input: [:])]),
            AgentMessage(role: .user, parts: [.toolResult(id: "o1", name: "char_old", content: "old", isError: false)]),
        ]
        h.provider.script(.reply(S.text("Picking up.") + [S.endTurn]))
        try await vm.runAgentLoop(resumingAt: 1, committedBlocks: 2)
        await check("resume", Golden.resume)
    }

    func testInterruptedTrailingAssistantIsDroppedBeforeRequest() async throws {
        await h.start()
        h.seedUserTurn()
        var broken = AgentMessage(role: .assistant, parts: [.toolUse(id: "x1", name: "char_probe", input: [:])])
        broken.isInterrupted = true
        h.vm.agentHistory.append(broken)
        h.provider.script(.reply(S.text("Clean.") + [S.endTurn]))
        try await h.vm.runAgentLoop()
        await check("interruptedDropped", Golden.interruptedDropped)
    }

    /// A queued prompt landed after a finished (tool-less) reply disarms the
    /// turn-limit notice for the rest of the run: when the queued turn then
    /// keeps calling tools until the limit, the loop stops silently.
    func testQueuedTurnExhaustingTheLimitStopsWithoutNotice() async throws {
        await h.start()
        h.seedUserTurn()
        h.vm.promptQueue = [QueuedPrompt(text: "keep going", attachments: [])]
        h.provider.script(.reply(S.text("First answer.") + [S.endTurn]))
        for i in 1..<AIChatViewModel.maxAgentTurns {
            h.provider.script(.reply(S.tool("spin\(i)", "char_spin", ["i": i]) + [S.toolUse]))
        }
        try await h.vm.runAgentLoop()
        let vm = h.vm!
        XCTAssertEqual(h.provider.requests.count, AIChatViewModel.maxAgentTurns)
        XCTAssertEqual(h.provider.unplayedSteps, 0)
        XCTAssertEqual(vm.messages.filter { $0.role == .assistant }.count, 2)
        let last = try XCTUnwrap(vm.messages.last)
        XCTAssertNil(last.error, "no turn-limit notice after a queued turn")
        XCTAssertFalse(vm.canResume)
        XCTAssertFalse(last.isAwaitingModelResponse)
        XCTAssertEqual(last.blocks.count, AIChatViewModel.maxAgentTurns - 1)
        let rows = await h.rows()
        XCTAssertEqual(rows.count, 2 + 2 * (AIChatViewModel.maxAgentTurns - 1))
        XCTAssertEqual(vm.agentHistory.count, 3 + 2 * (AIChatViewModel.maxAgentTurns - 1))
    }

    func testStopsAfterMaxAgentTurnsAsResumable() async throws {
        await h.start()
        h.seedUserTurn()
        for i in 0..<AIChatViewModel.maxAgentTurns {
            h.provider.script(.reply(S.tool("loop\(i)", "char_spin", ["i": i]) + [S.toolUse]))
        }
        try await h.vm.runAgentLoop()
        let vm = h.vm!
        XCTAssertEqual(h.provider.requests.count, AIChatViewModel.maxAgentTurns)
        XCTAssertEqual(h.provider.unplayedSteps, 0)
        let last = try XCTUnwrap(vm.messages.last)
        XCTAssertEqual(last.error, "Stopped after 200 agent turns to prevent runaway tool use. The model kept calling tools without finishing — tap Resume to continue from here, or send a new message to start over.")
        XCTAssertTrue(vm.canResume)
        XCTAssertEqual(last.blocks.count, AIChatViewModel.maxAgentTurns)
        let rows = await h.rows()
        XCTAssertEqual(rows.count, 2 * AIChatViewModel.maxAgentTurns)
        XCTAssertEqual(vm.agentHistory.count, 1 + 2 * AIChatViewModel.maxAgentTurns)
        let statuses = Set(last.blocks.compactMap { $0.toolStatus?.label })
        XCTAssertEqual(statuses, ["failed(Error: Unknown tool 'char_spin')", "failed(loop blocked)"],
                       "the loop detector starts blocking the repeated unknown tool")
        XCTAssertFalse(last.isAwaitingModelResponse)
    }
}
