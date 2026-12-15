import XCTest
@testable import Senko

/// No chat text reaches the log ring that crash and diagnostic reports carry: not a prompt, a queued prompt,
/// a reply, nor a provider's error text. Fixed after the rewrite (known bugs 2, 3 and 7 of
/// `docs/cleanroom/ios/chat-view-model-holes.md`). Every turn runs on a scripted provider.
@MainActor
final class ChatLogPrivacyTests: XCTestCase {
    private typealias S = AgentScript
    private var h: AgentLoopHarness!
    private var vm: AIChatViewModel { h.vm }
    private var tap: LogTap!

    override func setUp() async throws {
        h = AgentLoopHarness()
        await h.start()
        h.vm.kernelStatus = .booted
        h.provider.script(.reply(S.text("Answer one.") + [S.usage(10, 3), S.endTurn]))
        await send("first")
        tap = LogTap()
    }

    override func tearDown() async throws {
        tap.stop()
        vm.cancel()
        vm.releasePostStopSyncHold(reason: "test end")
        await h.stop()
        h = nil
    }

    private func settle() async {
        let vm = h.vm!
        _ = await h.waitUntil(timeout: 20) { !vm.isProcessing }
        try? await Task.sleep(nanoseconds: 600_000_000)
        _ = await h.waitUntil(timeout: 20) { !vm.isProcessing }
        try? await Task.sleep(nanoseconds: 300_000_000)
    }

    private func send(_ text: String) async {
        vm.inputText = text
        vm.send()
        await settle()
    }

    /// Every line logged since this test's set-up, whatever the shared ring kept.
    private var ring: [String] { tap.lines }

    private func assertNoSecret(_ lines: [String], file: StaticString = #filePath, line: UInt = #line) {
        let leaks = lines.filter { $0.contains("Zebra") }
        XCTAssertEqual(leaks, [], "chat text in the log", file: file, line: line)
    }

    func testTheQueueSnapshotLogsNoChatText() {
        let prompt = QueuedPrompt(text: "Zebra queued prompt", attachments: [])
        let bubble = ChatMessage(role: .user, content: "Zebra queued prompt", isQueued: true)
        bubble.queuedPromptId = prompt.id
        vm.messages.append(ChatMessage(role: .user, content: "Zebra typed words"))
        vm.messages.append(bubble)
        vm.promptQueue = [prompt]
        vm.dumpQueueSnapshot("privacy")
        let lines = ring.filter { $0.contains("QueueDiag") && $0.contains("privacy") }
        XCTAssertEqual(lines.count, 1, "the snapshot was logged")
        assertNoSecret(lines)
        vm.promptQueue.removeAll()
        vm.messages.removeAll { $0.isQueued || $0.content.contains("Zebra") }
    }

    func testTheStopDiagnosticsLogNoReplyText() {
        let reply = ChatMessage(role: .assistant, content: "", blocks: [])
        let text = AssistantBlock(kind: .text, content: "Zebra reply text")
        let tool = AssistantBlock(kind: .shellTool(command: "cat Zebra.txt"), content: "Zebra tool output")
        reply.blocks = [text, tool]
        vm.messages.append(reply)
        vm.dumpCandidateState("privacy")
        let lines = ring.filter { $0.contains("StopDiag") && $0.contains("block[") }
        XCTAssertEqual(lines.count, 2, "one line per block")
        assertNoSecret(lines)
        vm.messages.removeLast()
    }

    /// Fix round 1: the error line keeps what triage needs (the case, an underlying domain and code, an HTTP
    /// status) and nothing a provider or the user wrote.
    func testTheErrorKindNamesTheCaseCodeAndStatusOnly() {
        typealias E = Senko.LLMError
        XCTAssertEqual(AIChatViewModel.loggedErrorKind(E.rateLimited), "LLMError.rateLimited")
        XCTAssertEqual(AIChatViewModel.loggedErrorKind(E.cancelled), "LLMError.cancelled")
        XCTAssertEqual(AIChatViewModel.loggedErrorKind(E.networkError(underlying: URLError(.timedOut))),
                       "LLMError.networkError (NSURLErrorDomain -1001)")
        XCTAssertEqual(AIChatViewModel.loggedErrorKind(E.providerError(message: "HTTP 429: Zebra quota for zebra@example.com")),
                       "LLMError.providerError HTTP 429")
        XCTAssertEqual(AIChatViewModel.loggedErrorKind(E.transientError(message: "Zebra (status: 503) at https://zebra.example")),
                       "LLMError.transientError HTTP 503")
        XCTAssertEqual(AIChatViewModel.loggedErrorKind(E.providerError(message: "Zebra said no 1234")), "LLMError.providerError")
        XCTAssertEqual(AIChatViewModel.loggedErrorKind(E.invalidAPIKey(detail: "Zebra key")), "LLMError.invalidAPIKey")
        XCTAssertEqual(AIChatViewModel.loggedErrorKind(E.unknown(underlying: nil)), "LLMError.unknown")
        XCTAssertEqual(AIChatViewModel.loggedErrorKind(CocoaError(.fileNoSuchFile)), "NSCocoaErrorDomain 4")
        XCTAssertEqual(AIChatViewModel.loggedErrorKind(URLError(.notConnectedToInternet)), "NSURLErrorDomain -1009")
    }

    func testAFailedTurnLogsNoProviderText() async {
        h.provider.script(.refuse(Senko.LLMError.providerError(message: "Zebra error body quoting the prompt")))
        await send("second")
        let lines = ring
        XCTAssertNotNil(vm.messages.last?.error ?? vm.errorMessage, "the failure is shown")
        XCTAssertTrue(lines.contains { $0.contains("Agent loop error") }, "the failure was logged")
        assertNoSecret(lines)
    }

    func testAFailedQueuedTurnLogsNoProviderText() async {
        var queued = false
        h.provider.onRequest = { [weak self] number in
            guard let self, !queued else { return }
            queued = true
            self.vm.inputText = "follow-up"
            self.vm.enqueuePrompt()
        }
        // A failed turn hands its queued prompt to the drain, whose own failure is the queued one.
        h.provider.script(.breakOff(S.text("Par"), Senko.LLMError.providerError(message: "boom")),
                          .refuse(Senko.LLMError.providerError(message: "Zebra queued error body")))
        await send("second")
        h.provider.onRequest = nil
        let lines = ring
        XCTAssertTrue(lines.contains { $0.contains("queued-drain") }, "the queued failure was logged")
        assertNoSecret(lines)
    }
}
