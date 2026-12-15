import XCTest
@testable import Senko

/// Agent-loop bugs that the characterisation suite pinned, now fixed. Each
/// test failed on the loop as it was before the fix.
@MainActor
final class AgentLoopRegressionTests: XCTestCase {
    private typealias S = AgentScript
    private var h: AgentLoopHarness!

    override func setUp() async throws {
        h = AgentLoopHarness()
    }

    override func tearDown() async throws {
        await h.stop()
        h = nil
    }

    // MARK: 0. A context the provider rejects and nothing can fold

    /// The provider rejects the context, the forced compaction finds nothing
    /// stored to fold, and the loop stops with the exhausted notice instead of
    /// repeating the rejected request and surfacing its raw error.
    func testContextRejectionWithNothingToFoldStopsWithTheExhaustedNotice() async throws {
        await h.start()
        h.seedUserTurn()
        h.provider.script(.refuse(Senko.LLMError.providerError(message: "[400] context_too_large")),
                          .refuse(Senko.LLMError.providerError(message: "[400] context_too_large")))
        try await h.vm.runAgentLoop()
        XCTAssertEqual(h.provider.requests.count, 1, "the rejected request is not repeated unchanged")
        XCTAssertEqual(h.provider.unplayedSteps, 1)
        XCTAssertTrue(h.vm.messages.contains { $0.role == .systemInfo && $0.content.hasPrefix("Context is full") })
        XCTAssertTrue(h.vm.canResume)
    }

    // MARK: 1. A reply cut off for good is an interrupted, resumable turn

    func testStreamFailingAfterOutputMarksTheReplyInterrupted() async throws {
        await h.start()
        h.seedUserTurn()
        h.provider.script(.breakOff(S.text("Half an ans"), Senko.LLMError.providerError(message: "bad request")))
        do {
            try await h.vm.runAgentLoop()
            XCTFail("expected the provider error")
        } catch is Senko.LLMError {}
        let reply = try XCTUnwrap(h.vm.messages.last)
        XCTAssertEqual(reply.blocks.map(\.content), ["Half an ans"], "the partial text stays on screen")
        XCTAssertEqual(reply.streamInterruptCount, 1)
        XCTAssertTrue(h.vm.canResume, "the session offers Resume, as a reload of it would")
        XCTAssertEqual(h.vm.agentHistory.count, 1, "the partial reply never enters the history")
    }

    func testExhaustedRetryLadderAfterOutputMarksTheReplyInterrupted() async throws {
        await h.start()
        h.seedUserTurn()
        h.provider.script(
            .breakOff(S.text("one"), Senko.LLMError.transientError(message: "a")),
            .breakOff(S.text("two"), Senko.LLMError.transientError(message: "b")),
            .breakOff(S.text("three"), Senko.LLMError.transientError(message: "c"))
        )
        do {
            try await h.vm.runAgentLoop()
            XCTFail("expected the transient error")
        } catch is Senko.LLMError {}
        let reply = try XCTUnwrap(h.vm.messages.last)
        XCTAssertEqual(reply.blocks.map(\.content), ["three"])
        XCTAssertEqual(reply.streamInterruptCount, 3, "two retried failures plus the final one")
        XCTAssertTrue(h.vm.canResume)
        XCTAssertEqual(h.provider.requests.count, 3, "the retry and fallback decisions are unchanged")
    }

    func testFailureBeforeAnyOutputIsNotMarked() async throws {
        await h.start()
        h.seedUserTurn()
        h.provider.script(.refuse(Senko.LLMError.invalidAPIKey()))
        do {
            try await h.vm.runAgentLoop()
            XCTFail("expected the key error")
        } catch is Senko.LLMError {}
        XCTAssertEqual(h.vm.messages.last?.streamInterruptCount, 0)
        XCTAssertFalse(h.vm.canResume)
    }

    // MARK: 2. No empty assistant messages in the history

    func testThinkingOnlyReplyIsNotSentBackAsAnEmptyMessage() async throws {
        await h.start()
        h.seedUserTurn()
        h.vm.promptQueue = [QueuedPrompt(text: "and now?", attachments: [])]
        h.provider.script(
            .reply(S.thinking("hmm") + [.reasoningContent("hmm"), S.endTurn]),
            .reply(S.text("Answer.") + [S.endTurn])
        )
        try await h.vm.runAgentLoop()
        // The queued turn gets the internal bridge reply instead of an empty one.
        XCTAssertEqual(AgentTranscript.requests(h.provider).components(separatedBy: "\n").last,
                       "req1: user{text} assistant{text} user{text}")
        XCTAssertFalse(h.vm.agentHistory.contains { $0.role == .assistant && $0.parts.isEmpty })
    }

    // MARK: 3. Turn usage keeps the documented peak / latest semantics

    func testTurnUsageKeepsPeakTokensAndLatestCacheAcrossRequests() async throws {
        await h.start()
        h.seedUserTurn()
        h.provider.script(
            .reply(S.tool("u1", "char_probe", ["q": 1]) + [S.usage(100, 30, create: 5, read: 50), S.toolUse]),
            .reply(S.text("Done.") + [S.usage(90, 20, read: 80), S.endTurn])
        )
        try await h.vm.runAgentLoop()
        let usage = try XCTUnwrap(h.vm.messages.last?.usage)
        XCTAssertEqual(usage.inputTokens, 100, "peak across the turn's requests")
        XCTAssertEqual(usage.outputTokens, 30)
        XCTAssertEqual(usage.cacheCreationTokens, 0, "cache numbers are the latest request's")
        XCTAssertEqual(usage.cacheReadTokens, 80)
        XCTAssertEqual(usage.latestContextTokens, 170)
        let rows = await h.rows()
        let stored = try XCTUnwrap(rows.last?.tokenUsage)
        XCTAssertEqual(stored, StoredTokenUsage(inputTokens: 100, outputTokens: 30, cacheCreationTokens: 0,
                                                cacheReadTokens: 80, latestContextTokens: 170))
        XCTAssertEqual(h.vm.sessionInputTokens, 190, "session totals still add every request")
        XCTAssertEqual(h.vm.sessionOutputTokens, 50)
    }

    // MARK: 4. The run's message going away ends the loop quietly

    func testMessageRemovedDuringRequestStopsWithoutAnError() async throws {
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
        try await vm.runAgentLoop()
        XCTAssertEqual(h.provider.requests.count, 2, "no retry once the message is gone")
        XCTAssertEqual(vm.messages.count, 1)
        XCTAssertEqual(vm.agentHistory.count, 3, "nothing is committed for the lost reply")
        XCTAssertFalse(vm.canResume)
        let rows = await h.rows()
        XCTAssertEqual(rows.count, 2)
    }

    func testMessageRemovedBeforeAFailingStreamRetriesStopsWithoutAnError() async throws {
        await h.start()
        h.seedUserTurn()
        let vm = h.vm!
        h.provider.onRequest = { n in
            if n == 1 { vm.messages.removeLast() }
        }
        h.provider.script(.breakOff(S.text("x"), Senko.LLMError.transientError(message: "drop")))
        try await vm.runAgentLoop()
        XCTAssertEqual(h.provider.requests.count, 1)
        XCTAssertEqual(vm.messages.count, 1)
        XCTAssertFalse(vm.canResume)
    }

    // MARK: 5. Fallback streams are read by the provider that served them

    func testFallbackUntilContentRecordsSignaturesOnTheServingProvider() async throws {
        await h.start(models: 2)
        h.seedUserTurn()
        h.providers[0].script(
            .breakOff(S.text("one"), Senko.LLMError.transientError(message: "a")),
            .breakOff(S.text("two"), Senko.LLMError.transientError(message: "b")),
            .refuse(Senko.LLMError.rateLimited)
        )
        h.providers[1].script(
            .reply(S.tool("s1", "char_probe", ["q": 1], signature: "sig-backup") + [S.toolUse]),
            .reply(S.text("Done.") + [S.endTurn])
        )
        try await h.vm.runAgentLoop()
        XCTAssertEqual(h.providers[1].recordedSignatures, ["s1": "sig-backup"])
        XCTAssertEqual(h.providers[0].recordedSignatures, [:])
        XCTAssertEqual(h.providers[1].requests.count, 2, "the next request goes to the backup as well")
    }
}
