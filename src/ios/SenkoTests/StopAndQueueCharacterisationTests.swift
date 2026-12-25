import XCTest
@testable import Senko

/// Stop (`cancel()`) and its cleanup cases, and the prompt queue (enqueue,
/// withdraw, drain after Stop, drain errors, attachments and source notes),
/// driven through real sends with scripted providers and compared against
/// transcripts recorded before the view-model PR 4d rewrite.
@MainActor
final class StopAndQueueCharacterisationTests: XCTestCase {
    private typealias S = AgentScript
    private var h: AgentLoopHarness!
    private var scratch: URL!

    override func setUp() async throws {
        h = AgentLoopHarness()
        await h.start()
        h.vm.kernelStatus = .booted
        scratch = FileManager.default.temporaryDirectory.appendingPathComponent("vm4d-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
        h.provider.script(.reply(S.text("Answer one.") + [S.usage(10, 3), S.endTurn]))
        await send("first")
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: scratch)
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
        h.vm.inputText = text
        h.vm.send()
        await settle()
    }

    /// Starts a send whose stream stalls, waits until `ready`, then returns (still running).
    private func startStalled(_ text: String, until ready: @escaping (AIChatViewModel) -> Bool) async {
        let vm = h.vm!
        vm.inputText = text
        vm.send()
        _ = await h.waitUntil(timeout: 20) { ready(vm) }
        try? await Task.sleep(nanoseconds: 300_000_000)
    }

    private func enqueue(_ text: String, attachments: [InputAttachment] = []) {
        h.vm.inputText = text
        h.vm.attachments = attachments
        h.vm.enqueuePrompt()
    }

    private func transcript() async -> String {
        let rows = await h.rows()
        let vm = h.vm!
        var out = "UI\n" + AgentTranscript.ui(vm)
        for message in vm.messages where message.role == .user {
            out += "\n  bubble \(message.content.debugDescription) queued=\(message.isQueued) attachments=\(message.attachments.map(\.path)) input=\(message.inputAttachments.map(\.fileName))"
        }
        out += "\nHISTORY\n" + AgentTranscript.history(vm, rows: rows)
        out += "\nROWS\n" + AgentTranscript.rows(rows, entries: h.entries)
        out += "\nREQUESTS\n" + AgentTranscript.requests(h.provider)
        out += "\nSTATE processing=\(vm.isProcessing) canResume=\(vm.canResume) cancelled=\(vm.userDidCancel) committed=\(vm.committedBlockCount)/\(vm.prevCommittedBlockCount)"
        out += " queue=\(vm.promptQueue.map(\.text)) input=\(vm.inputText.debugDescription) attachments=\(vm.attachments.map(\.fileName)) error=\(vm.errorMessage ?? "nil")"
        for (i, entry) in h.entries.enumerated() { out = out.replacingOccurrences(of: entry.model.id, with: "<model\(i)>") }
        return out.replacingOccurrences(of: #"modified=\\?"[0-9T:Z-]+\\?""#, with: "modified=<t>", options: .regularExpression)
    }

    private func check(_ name: String, _ expected: String, file: StaticString = #filePath, line: UInt = #line) async {
        let actual = await transcript()
        XCTAssertEqual(actual, expected, "golden \(name)", file: file, line: line)
        XCTAssertEqual(h.provider.unplayedSteps, 0, "every scripted step is used", file: file, line: line)
    }

    // MARK: Stop cases

    func testStopBeforeTheFirstChunkDropsThePlaceholder() async {
        h.provider.script(.stall([]))
        await startStalled("second") { $0.messages.last?.role == .assistant }
        h.vm.cancel()
        await settle()
        await check("stopBeforeChunk", Self.stopBeforeChunkGolden)
    }

    func testStopWhileAToolCallStreamsDropsTheToolBlock() async {
        h.provider.script(.stall(S.text("Let me ") + [.contentBlockStart(.toolUse(id: "s1", name: "char_probe")),
                                                       .toolInputDelta(name: "char_probe", accumulated: "{\"q\":")]))
        await startStalled("second") { $0.messages.last?.blocks.contains { $0.toolUseId == "s1" } == true }
        h.vm.cancel()
        await settle()
        await check("stopStreamingTool", Self.stopStreamingToolGolden)
    }

    func testStopAfterAToolRoundKeepsThePostToolText() async {
        h.provider.script(
            .reply(S.text("Checking.") + S.tool("p1", "char_probe", ["q": 1]) + [S.usage(20, 4), S.toolUse]),
            .stall(S.text("Found ", "it"))
        )
        await startStalled("second") { vm in vm.messages.last?.blocks.last?.content.contains("Found") == true }
        h.vm.cancel()
        await settle()
        await check("stopAfterTool", Self.stopAfterToolGolden)
    }

    /// Since the fix of known bug 10 (chat-view-model-holes.md), an idle Stop leaves no cancellation behind.
    func testStopWhenIdleChangesNothing() async {
        h.vm.cancel()
        await settle()
        await check("stopIdle", Self.stopIdleGolden)
    }

    // MARK: Queue

    /// Since fix round 1 each queued prompt is stored as its own user message, in order.
    func testQueuedPromptsRunAfterStop() async {
        h.provider.script(.stall(S.text("Long ", "answer")))
        await startStalled("second") { $0.messages.last?.blocks.first?.content.isEmpty == false }
        enqueue("queued one")
        enqueue("queued two")
        let withdrawn = h.vm.messages.last!.id
        enqueue("never mind")
        h.vm.withdrawQueuedMessage(withdrawn)
        h.vm.withdrawQueuedMessage(h.vm.messages.first { $0.role == .user }!.id)
        h.provider.script(.reply(S.text("Both queued answered.") + [S.usage(30, 4), S.endTurn]))
        h.vm.cancel()
        await settle()
        await check("queueAfterStop", Self.queueAfterStopGolden)
    }

    func testQueuedPromptWithAttachmentAndSourceNote() async throws {
        let file = scratch.appendingPathComponent("q.txt")
        try "queued file".write(to: file, atomically: true, encoding: .utf8)
        h.provider.script(.stall(S.text("Busy")))
        await startStalled("second") { $0.messages.last?.blocks.first?.content.isEmpty == false }
        h.vm.inputText = "with file"
        h.vm.attachments = [InputAttachment(fileName: "q.txt", cacheURL: file, kind: .document)]
        h.vm.enqueuePrompt()
        h.vm.promptQueue[0].sourceNote = "<system-reminder>from share</system-reminder>"
        h.provider.script(.reply(S.text("File read.") + [S.endTurn]))
        h.vm.cancel()
        await settle()
        await check("queueAttachment", Self.queueAttachmentGolden)
    }

    func testQueuedPromptThatFails() async {
        h.provider.script(.stall(S.text("Busy")))
        await startStalled("second") { $0.messages.last?.blocks.first?.content.isEmpty == false }
        enqueue("will fail")
        h.provider.script(.breakOff(S.text("Par"), Senko.LLMError.providerError(message: "queued boom")))
        h.vm.cancel()
        await settle()
        await check("queueFails", Self.queueFailsGolden)
    }

    func testStopDuringCompactionRestoresTheQueuedText() async throws {
        let file = scratch.appendingPathComponent("c.txt")
        try "c".write(to: file, atomically: true, encoding: .utf8)
        let vm = h.vm!
        vm.isCompacting = true
        let first = QueuedPrompt(text: "older", attachments: [])
        let last = QueuedPrompt(text: "newest", attachments: [InputAttachment(fileName: "c.txt", cacheURL: file, kind: .document)])
        for prompt in [first, last] {
            let bubble = ChatMessage(role: .user, content: prompt.text, isQueued: true)
            bubble.queuedPromptId = prompt.id
            vm.messages.append(bubble)
        }
        vm.promptQueue = [first, last]
        vm.cancel()
        vm.isCompacting = false
        await settle()
        await check("stopCompacting", Self.stopCompactingGolden)
    }

    func testEnqueueNeedsARunningTurnAndContent() async {
        enqueue("idle")
        var lines = "idle enqueue → queue=\(h.vm.promptQueue.count) input=\(h.vm.inputText.debugDescription)\n"
        h.provider.script(.stall(S.text("Busy")))
        await startStalled("second") { $0.messages.last?.blocks.first?.content.isEmpty == false }
        enqueue("   ")
        lines += "blank enqueue → queue=\(h.vm.promptQueue.count)\n"
        h.provider.script(.reply(S.text("Ok.") + [S.endTurn]))
        enqueue("real")
        lines += "real enqueue → queue=\(h.vm.promptQueue.map(\.text)) input=\(h.vm.inputText.debugDescription)\n"
        h.provider.releaseStalls()
        h.vm.cancel()
        await settle()
        let state = await transcript()
        XCTAssertEqual(lines + state, Self.enqueueGolden, "golden enqueue")
    }

    // MARK: Goldens (recorded on the code before the view-model PR 4d rewrite)

    static let stopBeforeChunkGolden = """
        UI
        [0] user content="first"
        [1] assistant usage=10/3/0/0/10
            text "Answer one."
        [2] user content="second"
          bubble "first" queued=false attachments=[] input=[]
          bubble "second" queued=false attachments=[] input=[]
        HISTORY
        [0] user [text("first")] db=row0
        [1] assistant [text("Answer one.")] db=row1
        [2] user [text("second")] db=row2
        ROWS
        row0 user [{"type":"text","value":"first"}]
        row1 assistant [{"type":"text","value":"Answer one."}] usage={"cacheCreationTokens":0,"cacheReadTokens":0,"inputTokens":10,"latestContextTokens":10,"outputTokens":3} model=entry0
        row2 user [{"type":"text","value":"second"}]
        REQUESTS
        req0: user{text}
        req1: user{text} assistant{text} user{text}
        STATE processing=false canResume=false cancelled=false committed=0/0 queue=[] input="" attachments=[] error=nil
        """
    static let stopStreamingToolGolden = """
        UI
        [0] user content="first"
        [1] assistant usage=10/3/0/0/10
            text "Answer one."
        [2] user content="second"
        [3] assistant
            text "Let me "
          bubble "first" queued=false attachments=[] input=[]
          bubble "second" queued=false attachments=[] input=[]
        HISTORY
        [0] user [text("first")] db=row0
        [1] assistant [text("Answer one.")] db=row1
        [2] user [text("second")] db=row2
        [3] assistant [text("Let me "), text("<system-reminder>The user stopped this response. Content may be incomplete.</system-reminder>")] db=row3
        ROWS
        row0 user [{"type":"text","value":"first"}]
        row1 assistant [{"type":"text","value":"Answer one."}] usage={"cacheCreationTokens":0,"cacheReadTokens":0,"inputTokens":10,"latestContextTokens":10,"outputTokens":3} model=entry0
        row2 user [{"type":"text","value":"second"}]
        row3 assistant [{"type":"text","value":"Let me "},{"type":"text","value":"<system-reminder>The user stopped this response. Content may be incomplete.<\\/system-reminder>"}]
        REQUESTS
        req0: user{text}
        req1: user{text} assistant{text} user{text}
        STATE processing=false canResume=true cancelled=false committed=1/0 queue=[] input="" attachments=[] error=nil
        """
    static let stopAfterToolGolden = """
        UI
        [0] user content="first"
        [1] assistant usage=10/3/0/0/10
            text "Answer one."
        [2] user content="second"
        [3] assistant
            text "Checking."
            shellTool(command: "char_probe") "Tool: char_probe" status=failed(Error: Unknown tool 'char_probe') id=p1 args={"q":1} <dur>
            text "Found it"
          bubble "first" queued=false attachments=[] input=[]
          bubble "second" queued=false attachments=[] input=[]
        HISTORY
        [0] user [text("first")] db=row0
        [1] assistant [text("Answer one.")] db=row1
        [2] user [text("second")] db=row2
        [3] assistant [text("Checking."), use(p1,char_probe,{"q":1})] db=row3
        [4] user [result(p1,error,"Error: Unknown tool \\'char_probe\\'")] db=row4
        [5] assistant [text("Found it"), text("<system-reminder>The user stopped this response. Content may be incomplete.</system-reminder>")] db=row5
        ROWS
        row0 user [{"type":"text","value":"first"}]
        row1 assistant [{"type":"text","value":"Answer one."}] usage={"cacheCreationTokens":0,"cacheReadTokens":0,"inputTokens":10,"latestContextTokens":10,"outputTokens":3} model=entry0
        row2 user [{"type":"text","value":"second"}]
        row3 assistant [{"type":"text","value":"Checking."},{"type":"toolUse","value":{"input":"{\\"q\\":1}","name":"char_probe","toolUseId":"p1"}}]
        row4 user [{"type":"toolResult","value":{"output":"Error: Unknown tool 'char_probe'","snapshot":{"duration":-1,"text":"Error: Unknown tool 'char_probe'","type":"text"},"status":"failed","success":false,"toolUseId":"p1"}}]
        row5 assistant [{"type":"text","value":"Found it"},{"type":"text","value":"<system-reminder>The user stopped this response. Content may be incomplete.<\\/system-reminder>"}]
        REQUESTS
        req0: user{text}
        req1: user{text} assistant{text} user{text}
        req2: user{text} assistant{text} user{text} assistant{text,use:p1} user{result:p1!}
        STATE processing=false canResume=true cancelled=false committed=3/2 queue=[] input="" attachments=[] error=nil
        """
    static let stopIdleGolden = """
        UI
        [0] user content="first"
        [1] assistant usage=10/3/0/0/10
            text "Answer one."
          bubble "first" queued=false attachments=[] input=[]
        HISTORY
        [0] user [text("first")] db=row0
        [1] assistant [text("Answer one.")] db=row1
        ROWS
        row0 user [{"type":"text","value":"first"}]
        row1 assistant [{"type":"text","value":"Answer one."}] usage={"cacheCreationTokens":0,"cacheReadTokens":0,"inputTokens":10,"latestContextTokens":10,"outputTokens":3} model=entry0
        REQUESTS
        req0: user{text}
        STATE processing=false canResume=false cancelled=false committed=1/0 queue=[] input="" attachments=[] error=nil
        """
    static let queueAfterStopGolden = """
        UI
        [0] user content="first"
        [1] assistant usage=10/3/0/0/10
            text "Answer one."
        [2] user content="second"
        [3] assistant
            text "Long answer"
        [4] user content="queued one"
        [5] user content="never mind"
        [6] assistant usage=30/4/0/0/30
            text "Both queued answered."
          bubble "first" queued=false attachments=[] input=[]
          bubble "second" queued=false attachments=[] input=[]
          bubble "queued one" queued=false attachments=[] input=[]
          bubble "never mind" queued=false attachments=[] input=[]
        HISTORY
        [0] user [text("first")] db=row0
        [1] assistant [text("Answer one.")] db=row1
        [2] user [text("second")] db=row2
        [3] assistant [text("Long answer"), text("<system-reminder>The user stopped this response. Content may be incomplete.</system-reminder>")] db=row3
        [4] user [text("queued one")] db=row4
        [5] user [text("never mind")] db=row5
        [6] assistant [text("Both queued answered.")] db=row6
        ROWS
        row0 user [{"type":"text","value":"first"}]
        row1 assistant [{"type":"text","value":"Answer one."}] usage={"cacheCreationTokens":0,"cacheReadTokens":0,"inputTokens":10,"latestContextTokens":10,"outputTokens":3} model=entry0
        row2 user [{"type":"text","value":"second"}]
        row3 assistant [{"type":"text","value":"Long answer"},{"type":"text","value":"<system-reminder>The user stopped this response. Content may be incomplete.<\\/system-reminder>"}]
        row4 user [{"type":"text","value":"queued one"}]
        row5 user [{"type":"text","value":"never mind"}]
        row6 assistant [{"type":"text","value":"Both queued answered."}] usage={"cacheCreationTokens":0,"cacheReadTokens":0,"inputTokens":30,"latestContextTokens":30,"outputTokens":4} model=entry0
        REQUESTS
        req0: user{text}
        req1: user{text} assistant{text} user{text}
        req2: user{text} assistant{text} user{text} assistant{text,text+reminder} user{text}
        STATE processing=false canResume=false cancelled=false committed=1/0 queue=[] input="" attachments=[] error=nil
        """
    static let queueAttachmentGolden = """
        UI
        [0] user content="first"
        [1] assistant usage=10/3/0/0/10
            text "Answer one."
        [2] user content="second"
        [3] assistant
            text "Busy"
        [4] user content="with file"
        [5] assistant usage=0/0/0/0/0
            text "File read."
          bubble "first" queued=false attachments=[] input=[]
          bubble "second" queued=false attachments=[] input=[]
          bubble "with file" queued=false attachments=["/var/senko/attachments/uploads/q.txt"] input=[]
        HISTORY
        [0] user [text("first")] db=row0
        [1] assistant [text("Answer one.")] db=row1
        [2] user [text("second")] db=row2
        [3] assistant [text("Busy"), text("<system-reminder>The user stopped this response. Content may be incomplete.</system-reminder>")] db=row3
        [4] user [text("<system-reminder>from share</system-reminder>"), text("<user-attached-files>\\n  <file path=\\"/var/senko/attachments/uploads/q.txt\\" url=\\"senko://attachments/uploads/q.txt\\" size=\\"11\\" modified=<t> />\\n</user-attached-files>"), text("with file")] db=row4
        [5] assistant [text("File read.")] db=row5
        ROWS
        row0 user [{"type":"text","value":"first"}]
        row1 assistant [{"type":"text","value":"Answer one."}] usage={"cacheCreationTokens":0,"cacheReadTokens":0,"inputTokens":10,"latestContextTokens":10,"outputTokens":3} model=entry0
        row2 user [{"type":"text","value":"second"}]
        row3 assistant [{"type":"text","value":"Busy"},{"type":"text","value":"<system-reminder>The user stopped this response. Content may be incomplete.<\\/system-reminder>"}]
        row4 user [{"type":"text","value":"<system-reminder>from share<\\/system-reminder>"},{"type":"text","value":"<user-attached-files>\\n  <file path=\\"\\/var\\/senko\\/attachments\\/uploads\\/q.txt\\" url=\\"senko:\\/\\/attachments\\/uploads\\/q.txt\\" size=\\"11\\" modified=<t> \\/>\\n<\\/user-attached-files>"},{"type":"text","value":"with file"}]
        row5 assistant [{"type":"text","value":"File read."}] usage={"cacheCreationTokens":0,"cacheReadTokens":0,"inputTokens":0,"latestContextTokens":0,"outputTokens":0} model=entry0
        REQUESTS
        req0: user{text}
        req1: user{text} assistant{text} user{text}
        req2: user{text} assistant{text} user{text} assistant{text,text+reminder} user{text+reminder,text,text}
        STATE processing=false canResume=false cancelled=false committed=1/0 queue=[] input="" attachments=[] error=nil
        """
    static let queueFailsGolden = """
        UI
        [0] user content="first"
        [1] assistant usage=10/3/0/0/10
            text "Answer one."
        [2] user content="second"
        [3] assistant
            text "Busy"
        [4] user content="will fail"
        [5] assistant error="Provider error: queued boom" interrupts=1
            text "Par"
          bubble "first" queued=false attachments=[] input=[]
          bubble "second" queued=false attachments=[] input=[]
          bubble "will fail" queued=false attachments=[] input=[]
        HISTORY
        [0] user [text("first")] db=row0
        [1] assistant [text("Answer one.")] db=row1
        [2] user [text("second")] db=row2
        [3] assistant [text("Busy"), text("<system-reminder>The user stopped this response. Content may be incomplete.</system-reminder>")] db=row3
        [4] user [text("will fail")] db=row4
        ROWS
        row0 user [{"type":"text","value":"first"}]
        row1 assistant [{"type":"text","value":"Answer one."}] usage={"cacheCreationTokens":0,"cacheReadTokens":0,"inputTokens":10,"latestContextTokens":10,"outputTokens":3} model=entry0
        row2 user [{"type":"text","value":"second"}]
        row3 assistant [{"type":"text","value":"Busy"},{"type":"text","value":"<system-reminder>The user stopped this response. Content may be incomplete.<\\/system-reminder>"}] error="Provider error: queued boom"
        row4 user [{"type":"text","value":"will fail"}]
        REQUESTS
        req0: user{text}
        req1: user{text} assistant{text} user{text}
        req2: user{text} assistant{text} user{text} assistant{text,text+reminder} user{text}
        STATE processing=false canResume=true cancelled=false committed=0/0 queue=[] input="" attachments=[] error=nil
        """
    static let stopCompactingGolden = """
        UI
        [0] user content="first"
        [1] assistant usage=10/3/0/0/10
            text "Answer one."
          bubble "first" queued=false attachments=[] input=[]
        HISTORY
        [0] user [text("first")] db=row0
        [1] assistant [text("Answer one.")] db=row1
        ROWS
        row0 user [{"type":"text","value":"first"}]
        row1 assistant [{"type":"text","value":"Answer one."}] usage={"cacheCreationTokens":0,"cacheReadTokens":0,"inputTokens":10,"latestContextTokens":10,"outputTokens":3} model=entry0
        REQUESTS
        req0: user{text}
        STATE processing=false canResume=false cancelled=true committed=1/0 queue=[] input="newest" attachments=["c.txt"] error=nil
        """
    static let enqueueGolden = """
        idle enqueue → queue=0 input="idle"
        blank enqueue → queue=0
        real enqueue → queue=["real"] input=""
        UI
        [0] user content="first"
        [1] assistant usage=10/3/0/0/10
            text "Answer one."
        [2] user content="second"
        [3] assistant error="The connection dropped — this reply may be incomplete. Tap Resume to continue." usage=0/0/0/0/0
            text "Busy"
        [4] user content="real"
          bubble "first" queued=false attachments=[] input=[]
          bubble "second" queued=false attachments=[] input=[]
          bubble "real" queued=false attachments=[] input=[]
        HISTORY
        [0] user [text("first")] db=row0
        [1] assistant [text("Answer one.")] db=row1
        [2] user [text("second")] db=row2
        [3] assistant [text("Busy")] db=row3
        [4] user [text("real")] db=row4
        ROWS
        row0 user [{"type":"text","value":"first"}]
        row1 assistant [{"type":"text","value":"Answer one."}] usage={"cacheCreationTokens":0,"cacheReadTokens":0,"inputTokens":10,"latestContextTokens":10,"outputTokens":3} model=entry0
        row2 user [{"type":"text","value":"second"}]
        row3 assistant [{"type":"text","value":"Busy"}] usage={"cacheCreationTokens":0,"cacheReadTokens":0,"inputTokens":0,"latestContextTokens":0,"outputTokens":0} error="The connection dropped — this reply may be incomplete. Tap Resume to continue." model=entry0
        row4 user [{"type":"text","value":"real"}]
        REQUESTS
        req0: user{text}
        req1: user{text} assistant{text} user{text}
        STATE processing=false canResume=false cancelled=false committed=0/0 queue=[] input="" attachments=[] error=nil
        """
}
