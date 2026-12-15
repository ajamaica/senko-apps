import XCTest
@testable import Senko

/// Retry after a failed reply, resume after Stop, and resume on a user turn
/// that never got a reply, driven through real sends with scripted providers
/// and compared against transcripts recorded before the view-model PR 4b rewrite.
@MainActor
final class RetryResumeCharacterisationTests: XCTestCase {
    private typealias S = AgentScript
    private var h: AgentLoopHarness!

    override func setUp() async throws {
        h = AgentLoopHarness()
        await h.start()
        h.vm.kernelStatus = .booted
        h.provider.script(.reply(S.text("Answer one.") + [S.usage(10, 3), S.endTurn]))
        await send("first")
    }

    override func tearDown() async throws {
        await h.stop()
        h = nil
    }

    private func send(_ text: String) async {
        h.vm.inputText = text
        h.vm.send()
        await settle()
    }

    private func settle() async {
        let vm = h.vm!
        _ = await h.waitUntil(timeout: 20) { !vm.isProcessing }
        try? await Task.sleep(nanoseconds: 400_000_000)
    }

    /// Sends, waits for the stalled stream to show text, then stops it.
    private func sendAndStop(_ text: String) async {
        let vm = h.vm!
        vm.inputText = text
        vm.send()
        _ = await h.waitUntil(timeout: 20) { vm.messages.last?.role == .assistant && vm.messages.last?.blocks.contains { !$0.content.isEmpty && $0.toolUseId == nil } == true }
        try? await Task.sleep(nanoseconds: 300_000_000)
        vm.cancel()
        await settle()
    }

    private func transcript() async -> String {
        let rows = await h.rows()
        let vm = h.vm!
        var out = "UI\n" + AgentTranscript.ui(vm)
        out += "\nHISTORY\n" + AgentTranscript.history(vm, rows: rows)
        out += "\nROWS\n" + AgentTranscript.rows(rows, entries: h.entries)
        out += "\nREQUESTS\n" + AgentTranscript.requests(h.provider)
        out += "\nSTATE processing=\(vm.isProcessing) canResume=\(vm.canResume) committed=\(vm.committedBlockCount)"
        out += " error=\(vm.errorMessage ?? "nil") retryStarted=\(vm.turnStartedByRetry) autoRetry=\(vm.autoRetryAttempt)/\(vm.autoRetryCountdown)"
        for (i, entry) in h.entries.enumerated() {
            out = out.replacingOccurrences(of: entry.model.id, with: "<model\(i)>")
        }
        return out
    }

    private func check(_ name: String, _ expected: String, file: StaticString = #filePath, line: UInt = #line) async {
        let actual = await transcript()
        XCTAssertEqual(actual, expected, "golden \(name)", file: file, line: line)
        XCTAssertEqual(h.provider.unplayedSteps, 0, "every scripted step is used", file: file, line: line)
    }

    // MARK: Retry

    func testRetryAfterAFailureMidToolTurn() async {
        h.provider.script(
            .reply(S.text("Working.") + S.tool("p1", "char_probe", ["q": 1]) + [S.usage(20, 4), S.toolUse]),
            .breakOff(S.text("Half an"), Senko.LLMError.providerError(message: "bad request"))
        )
        await send("second")
        let failed = await transcript()
        h.provider.script(.reply(S.text("Recovered.") + [S.usage(30, 2), S.endTurn]))
        h.vm.retry()
        await settle()
        await check("retryMidTool", Self.retryMidToolGolden)
        XCTAssertEqual(failed, Self.failedMidToolGolden, "golden failedMidTool")
    }

    func testRetryAfterAFailedFirstReplyAndRetryingAgain() async {
        h.provider.script(.breakOff(S.text("Half"), Senko.LLMError.providerError(message: "bad request")))
        await send("second")
        h.provider.script(.refuse(Senko.LLMError.providerError(message: "still bad")))
        h.vm.retry()
        await settle()
        h.provider.script(.reply(S.text("Third time.") + [S.endTurn]))
        h.vm.retry()
        await settle()
        await check("retryTwice", Self.retryTwiceGolden)
    }

    func testRetryNeedsAnAssistantTail() async {
        h.vm.messages.append(ChatMessage(role: .user, content: "dangling"))
        h.vm.retry()
        h.vm.resume()
        await settle()
        await check("retryIgnored", Self.retryIgnoredGolden)
    }

    // MARK: Resume

    func testResumeAfterStopMidStream() async {
        h.provider.script(.stall(S.text("Partial ", "answer")))
        await sendAndStop("second")
        let stopped = await transcript()
        h.provider.script(.reply(S.text("...continued.") + [S.usage(40, 3), S.endTurn]))
        h.vm.resume()
        await settle()
        await check("resumeMidStream", Self.resumeMidStreamGolden)
        XCTAssertEqual(stopped, Self.stoppedMidStreamGolden, "golden stoppedMidStream")
    }

    func testResumeAfterStopInTheSecondRound() async {
        h.provider.script(
            .reply(S.text("Checking.") + S.tool("p1", "char_probe", ["q": 1]) + [S.usage(20, 4), S.toolUse]),
            .stall(S.text("Then "))
        )
        await sendAndStop("second")
        h.provider.script(.reply(S.text("finished.") + [S.endTurn]))
        h.vm.resume()
        await settle()
        await check("resumeSecondRound", Self.resumeSecondRoundGolden)
    }

    func testResumeOnAnUnansweredUserTurn() async {
        // The process died after the user turn was stored, before any reply.
        h.vm.messages.append(ChatMessage(role: .user, content: "unanswered"))
        h.vm.agentHistory.append(AgentMessage(role: .user, parts: [.text("unanswered")]))
        h.vm.canResume = true
        h.provider.script(.reply(S.text("Answering now.") + [S.endTurn]))
        h.vm.resume()
        await settle()
        await check("resumeUnanswered", Self.resumeUnansweredGolden)
    }

    func testUnansweredResumeThatFails() async {
        h.vm.messages.append(ChatMessage(role: .user, content: "unanswered"))
        h.vm.agentHistory.append(AgentMessage(role: .user, parts: [.text("unanswered")]))
        h.vm.canResume = true
        h.provider.script(.breakOff(S.text("Par"), Senko.LLMError.providerError(message: "nope")))
        h.vm.resume()
        await settle()
        await check("resumeUnansweredFails", Self.resumeUnansweredFailsGolden)
    }

    func testResumeNeedsCanResume() async {
        h.vm.canResume = false
        h.vm.resume()
        await settle()
        await check("resumeIgnored", Self.resumeIgnoredGolden)
    }

    // MARK: Goldens (recorded on the code before the view-model PR 4b rewrite)

    static let failedMidToolGolden = """
        UI
        [0] user content="first"
        [1] assistant usage=10/3/0/0/10
            text "Answer one."
        [2] user content="second"
        [3] assistant error="Provider error: bad request" interrupts=1
            text "Working."
            shellTool(command: "char_probe") "Tool: char_probe" status=failed(Error: Unknown tool 'char_probe') id=p1 args={"q":1} <dur>
            text "Half an"
        HISTORY
        [0] user [text("first")] db=row0
        [1] assistant [text("Answer one.")] db=row1
        [2] user [text("second")] db=row2
        [3] assistant [text("Working."), use(p1,char_probe,{"q":1})] db=row3
        [4] user [result(p1,error,"Error: Unknown tool \\'char_probe\\'")] db=row4
        ROWS
        row0 user [{"type":"text","value":"first"}]
        row1 assistant [{"type":"text","value":"Answer one."}] usage={"cacheCreationTokens":0,"cacheReadTokens":0,"inputTokens":10,"latestContextTokens":10,"outputTokens":3} model=entry0
        row2 user [{"type":"text","value":"second"}]
        row3 assistant [{"type":"text","value":"Working."},{"type":"toolUse","value":{"input":"{\\"q\\":1}","name":"char_probe","toolUseId":"p1"}}] error="Provider error: bad request"
        row4 user [{"type":"toolResult","value":{"output":"Error: Unknown tool 'char_probe'","snapshot":{"duration":-1,"text":"Error: Unknown tool 'char_probe'","type":"text"},"status":"failed","success":false,"toolUseId":"p1"}}]
        REQUESTS
        req0: user{text}
        req1: user{text} assistant{text} user{text}
        req2: user{text} assistant{text} user{text} assistant{text,use:p1} user{result:p1!}
        STATE processing=false canResume=true committed=2 error=nil retryStarted=false autoRetry=0/0
        """
    static let retryMidToolGolden = """
        UI
        [0] user content="first"
        [1] assistant usage=10/3/0/0/10
            text "Answer one."
        [2] user content="second"
        [3] assistant usage=30/2/0/0/30
            text "Working."
            shellTool(command: "char_probe") "Tool: char_probe" status=failed(Error: Unknown tool 'char_probe') id=p1 args={"q":1} <dur>
            text "Recovered."
        HISTORY
        [0] user [text("first")] db=row0
        [1] assistant [text("Answer one.")] db=row1
        [2] user [text("second")] db=row2
        [3] assistant [text("Working."), use(p1,char_probe,{"q":1})] db=row3
        [4] user [result(p1,error,"Error: Unknown tool \\'char_probe\\'")] db=row4
        [5] assistant [text("Recovered.")] db=row5
        ROWS
        row0 user [{"type":"text","value":"first"}]
        row1 assistant [{"type":"text","value":"Answer one."}] usage={"cacheCreationTokens":0,"cacheReadTokens":0,"inputTokens":10,"latestContextTokens":10,"outputTokens":3} model=entry0
        row2 user [{"type":"text","value":"second"}]
        row3 assistant [{"type":"text","value":"Working."},{"type":"toolUse","value":{"input":"{\\"q\\":1}","name":"char_probe","toolUseId":"p1"}}]
        row4 user [{"type":"toolResult","value":{"output":"Error: Unknown tool 'char_probe'","snapshot":{"duration":-1,"text":"Error: Unknown tool 'char_probe'","type":"text"},"status":"failed","success":false,"toolUseId":"p1"}}]
        row5 assistant [{"type":"text","value":"Recovered."}] usage={"cacheCreationTokens":0,"cacheReadTokens":0,"inputTokens":30,"latestContextTokens":30,"outputTokens":2} model=entry0
        REQUESTS
        req0: user{text}
        req1: user{text} assistant{text} user{text}
        req2: user{text} assistant{text} user{text} assistant{text,use:p1} user{result:p1!}
        req3: user{text} assistant{text} user{text} assistant{text,use:p1} user{result:p1!}
        STATE processing=false canResume=false committed=3 error=nil retryStarted=true autoRetry=0/0
        """
    static let retryTwiceGolden = """
        UI
        [0] user content="first"
        [1] assistant usage=10/3/0/0/10
            text "Answer one."
        [2] user content="second"
        [3] assistant usage=0/0/0/0/0
            text "Third time."
        HISTORY
        [0] user [text("first")] db=row0
        [1] assistant [text("Answer one.")] db=row1
        [2] user [text("second")] db=row2
        [3] assistant [text("Third time.")] db=row3
        ROWS
        row0 user [{"type":"text","value":"first"}]
        row1 assistant [{"type":"text","value":"Answer one."}] usage={"cacheCreationTokens":0,"cacheReadTokens":0,"inputTokens":10,"latestContextTokens":10,"outputTokens":3} model=entry0
        row2 user [{"type":"text","value":"second"}]
        row3 assistant [{"type":"text","value":"Third time."}] usage={"cacheCreationTokens":0,"cacheReadTokens":0,"inputTokens":0,"latestContextTokens":0,"outputTokens":0} model=entry0
        REQUESTS
        req0: user{text}
        req1: user{text} assistant{text} user{text}
        req2: user{text} assistant{text} user{text}
        req3: user{text} assistant{text} user{text}
        STATE processing=false canResume=false committed=1 error=nil retryStarted=true autoRetry=0/0
        """
    static let retryIgnoredGolden = """
        UI
        [0] user content="first"
        [1] assistant usage=10/3/0/0/10
            text "Answer one."
        [2] user content="dangling"
        HISTORY
        [0] user [text("first")] db=row0
        [1] assistant [text("Answer one.")] db=row1
        ROWS
        row0 user [{"type":"text","value":"first"}]
        row1 assistant [{"type":"text","value":"Answer one."}] usage={"cacheCreationTokens":0,"cacheReadTokens":0,"inputTokens":10,"latestContextTokens":10,"outputTokens":3} model=entry0
        REQUESTS
        req0: user{text}
        STATE processing=false canResume=false committed=1 error=nil retryStarted=false autoRetry=0/0
        """
    static let stoppedMidStreamGolden = """
        UI
        [0] user content="first"
        [1] assistant usage=10/3/0/0/10
            text "Answer one."
        [2] user content="second"
        [3] assistant
            text "Partial answer"
        HISTORY
        [0] user [text("first")] db=row0
        [1] assistant [text("Answer one.")] db=row1
        [2] user [text("second")] db=row2
        [3] assistant [text("Partial answer"), text("<system-reminder>The user stopped this response. Content may be incomplete.</system-reminder>")] db=row3
        ROWS
        row0 user [{"type":"text","value":"first"}]
        row1 assistant [{"type":"text","value":"Answer one."}] usage={"cacheCreationTokens":0,"cacheReadTokens":0,"inputTokens":10,"latestContextTokens":10,"outputTokens":3} model=entry0
        row2 user [{"type":"text","value":"second"}]
        row3 assistant [{"type":"text","value":"Partial answer"},{"type":"text","value":"<system-reminder>The user stopped this response. Content may be incomplete.<\\/system-reminder>"}]
        REQUESTS
        req0: user{text}
        req1: user{text} assistant{text} user{text}
        STATE processing=false canResume=true committed=1 error=nil retryStarted=false autoRetry=0/0
        """
    static let resumeMidStreamGolden = """
        UI
        [0] user content="first"
        [1] assistant usage=10/3/0/0/10
            text "Answer one."
        [2] user content="second"
        [3] assistant usage=40/3/0/0/40
            text "Partial answer"
            text "...continued."
        HISTORY
        [0] user [text("first")] db=row0
        [1] assistant [text("Answer one.")] db=row1
        [2] user [text("second")] db=row2
        [3] assistant [text("Partial answer"), text("<system-reminder>The user stopped this response. Content may be incomplete.</system-reminder>")] db=row3
        [4] user [text("<system-reminder>The user stopped the previous response but now wants to continue. Pick up exactly where you left off.</system-reminder>")] db=row4
        [5] assistant [text("...continued.")] db=row5
        ROWS
        row0 user [{"type":"text","value":"first"}]
        row1 assistant [{"type":"text","value":"Answer one."}] usage={"cacheCreationTokens":0,"cacheReadTokens":0,"inputTokens":10,"latestContextTokens":10,"outputTokens":3} model=entry0
        row2 user [{"type":"text","value":"second"}]
        row3 assistant [{"type":"text","value":"Partial answer"},{"type":"text","value":"<system-reminder>The user stopped this response. Content may be incomplete.<\\/system-reminder>"}]
        row4 user [{"type":"text","value":"<system-reminder>The user stopped the previous response but now wants to continue. Pick up exactly where you left off.<\\/system-reminder>"}]
        row5 assistant [{"type":"text","value":"...continued."}] usage={"cacheCreationTokens":0,"cacheReadTokens":0,"inputTokens":40,"latestContextTokens":40,"outputTokens":3} model=entry0
        REQUESTS
        req0: user{text}
        req1: user{text} assistant{text} user{text}
        req2: user{text} assistant{text} user{text} assistant{text,text+reminder} user{text+reminder}
        STATE processing=false canResume=false committed=2 error=nil retryStarted=true autoRetry=0/0
        """
    static let resumeSecondRoundGolden = """
        UI
        [0] user content="first"
        [1] assistant usage=10/3/0/0/10
            text "Answer one."
        [2] user content="second"
        [3] assistant usage=0/0/0/0/0
            text "Checking."
            shellTool(command: "char_probe") "Tool: char_probe" status=failed(Error: Unknown tool 'char_probe') id=p1 args={"q":1} <dur>
            text "Then "
            text "finished."
        HISTORY
        [0] user [text("first")] db=row0
        [1] assistant [text("Answer one.")] db=row1
        [2] user [text("second")] db=row2
        [3] assistant [text("Checking."), use(p1,char_probe,{"q":1})] db=row3
        [4] user [result(p1,error,"Error: Unknown tool \\'char_probe\\'")] db=row4
        [5] assistant [text("Then "), text("<system-reminder>The user stopped this response. Content may be incomplete.</system-reminder>")] db=row5
        [6] user [text("<system-reminder>The user stopped the previous response but now wants to continue. Pick up exactly where you left off.</system-reminder>")] db=row6
        [7] assistant [text("finished.")] db=row7
        ROWS
        row0 user [{"type":"text","value":"first"}]
        row1 assistant [{"type":"text","value":"Answer one."}] usage={"cacheCreationTokens":0,"cacheReadTokens":0,"inputTokens":10,"latestContextTokens":10,"outputTokens":3} model=entry0
        row2 user [{"type":"text","value":"second"}]
        row3 assistant [{"type":"text","value":"Checking."},{"type":"toolUse","value":{"input":"{\\"q\\":1}","name":"char_probe","toolUseId":"p1"}}]
        row4 user [{"type":"toolResult","value":{"output":"Error: Unknown tool 'char_probe'","snapshot":{"duration":-1,"text":"Error: Unknown tool 'char_probe'","type":"text"},"status":"failed","success":false,"toolUseId":"p1"}}]
        row5 assistant [{"type":"text","value":"Then "},{"type":"text","value":"<system-reminder>The user stopped this response. Content may be incomplete.<\\/system-reminder>"}]
        row6 user [{"type":"text","value":"<system-reminder>The user stopped the previous response but now wants to continue. Pick up exactly where you left off.<\\/system-reminder>"}]
        row7 assistant [{"type":"text","value":"finished."}] usage={"cacheCreationTokens":0,"cacheReadTokens":0,"inputTokens":0,"latestContextTokens":0,"outputTokens":0} model=entry0
        REQUESTS
        req0: user{text}
        req1: user{text} assistant{text} user{text}
        req2: user{text} assistant{text} user{text} assistant{text,use:p1} user{result:p1!}
        req3: user{text} assistant{text} user{text} assistant{text,use:p1} user{result:p1!} assistant{text,text+reminder} user{text+reminder}
        STATE processing=false canResume=false committed=4 error=nil retryStarted=true autoRetry=0/0
        """
    static let resumeUnansweredGolden = """
        UI
        [0] user content="first"
        [1] assistant usage=10/3/0/0/10
            text "Answer one."
        [2] user content="unanswered"
        [3] assistant usage=0/0/0/0/0
            text "Answering now."
        HISTORY
        [0] user [text("first")] db=row0
        [1] assistant [text("Answer one.")] db=row1
        [2] user [text("unanswered")]
        [3] assistant [text("Answering now.")] db=row2
        ROWS
        row0 user [{"type":"text","value":"first"}]
        row1 assistant [{"type":"text","value":"Answer one."}] usage={"cacheCreationTokens":0,"cacheReadTokens":0,"inputTokens":10,"latestContextTokens":10,"outputTokens":3} model=entry0
        row2 assistant [{"type":"text","value":"Answering now."}] usage={"cacheCreationTokens":0,"cacheReadTokens":0,"inputTokens":0,"latestContextTokens":0,"outputTokens":0} model=entry0
        REQUESTS
        req0: user{text}
        req1: user{text} assistant{text} user{text}
        STATE processing=false canResume=false committed=1 error=nil retryStarted=true autoRetry=0/0
        """
    static let resumeUnansweredFailsGolden = """
        UI
        [0] user content="first"
        [1] assistant usage=10/3/0/0/10
            text "Answer one."
        [2] user content="unanswered"
        [3] assistant error="Provider error: nope" interrupts=1
            text "Par"
        HISTORY
        [0] user [text("first")] db=row0
        [1] assistant [text("Answer one.")] db=row1
        [2] user [text("unanswered")]
        ROWS
        row0 user [{"type":"text","value":"first"}]
        row1 assistant [{"type":"text","value":"Answer one."}] usage={"cacheCreationTokens":0,"cacheReadTokens":0,"inputTokens":10,"latestContextTokens":10,"outputTokens":3} error="Provider error: nope" model=entry0
        REQUESTS
        req0: user{text}
        req1: user{text} assistant{text} user{text}
        STATE processing=false canResume=true committed=0 error=nil retryStarted=true autoRetry=0/0
        """
    static let resumeIgnoredGolden = """
        UI
        [0] user content="first"
        [1] assistant usage=10/3/0/0/10
            text "Answer one."
        HISTORY
        [0] user [text("first")] db=row0
        [1] assistant [text("Answer one.")] db=row1
        ROWS
        row0 user [{"type":"text","value":"first"}]
        row1 assistant [{"type":"text","value":"Answer one."}] usage={"cacheCreationTokens":0,"cacheReadTokens":0,"inputTokens":10,"latestContextTokens":10,"outputTokens":3} model=entry0
        REQUESTS
        req0: user{text}
        STATE processing=false canResume=false committed=1 error=nil retryStarted=false autoRetry=0/0
        """
}
