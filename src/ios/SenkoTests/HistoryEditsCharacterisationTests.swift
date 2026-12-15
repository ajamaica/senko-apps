import XCTest
@testable import Senko

/// Retry from a message, delete from a message, re-run from a tool block,
/// edit and the input append, on a three-turn chat built with real sends and
/// scripted providers. Each test compares what is on screen, the model
/// history, the stored rows and every request against transcripts recorded
/// before the view-model PR 4a rewrite.
@MainActor
final class HistoryEditsCharacterisationTests: XCTestCase {
    private typealias S = AgentScript
    private var h: AgentLoopHarness!

    override func setUp() async throws {
        h = AgentLoopHarness()
        await h.start()
        h.vm.kernelStatus = .booted
        // Turn 1: plain. Turn 2: text, then two tool rounds. Turn 3: opens with a tool.
        h.provider.script(
            .reply(S.text("Answer one.") + [S.usage(10, 3), S.endTurn]),
            .reply(S.text("Working.") + S.tool("p1", "char_probe", ["q": 1]) + [S.usage(20, 4), S.toolUse]),
            .reply(S.text("Next.") + S.tool("p2", "char_probe", ["q": 2]) + [S.usage(30, 4), S.toolUse]),
            .reply(S.text("Done two.") + [S.usage(40, 5), S.endTurn]),
            .reply(S.tool("p3", "char_probe", ["q": 3]) + [S.usage(50, 2), S.toolUse]),
            .reply(S.text("Answer three.") + [S.usage(60, 3), S.endTurn])
        )
        for text in ["first", "second", "third"] {
            await send(text)
        }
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

    /// Until the turn (if any) has finished and the DB truncation has landed.
    private func settle() async {
        let vm = h.vm!
        _ = await h.waitUntil(timeout: 20) { !vm.isProcessing && !vm.isTruncatingForRetry }
        try? await Task.sleep(nanoseconds: 400_000_000)
    }

    private func user(_ text: String) -> UUID {
        h.vm.messages.first { $0.role == .user && $0.content == text }!.id
    }

    private func block(_ toolUseId: String) -> UUID {
        h.vm.messages.flatMap(\.blocks).first { $0.toolUseId == toolUseId }!.id
    }

    private func transcript() async -> String {
        let rows = await h.rows()
        let vm = h.vm!
        var out = "UI\n" + AgentTranscript.ui(vm)
        out += "\nHISTORY\n" + AgentTranscript.history(vm, rows: rows)
        out += "\nROWS\n" + AgentTranscript.rows(rows, entries: h.entries)
        out += "\nREQUESTS\n" + AgentTranscript.requests(h.provider)
        out += "\nSTATE processing=\(vm.isProcessing) canResume=\(vm.canResume) error=\(vm.errorMessage ?? "nil")"
        out += " snapshots=\(vm.toolSnapshots.map(\.id).sorted()) input=\(vm.inputText.debugDescription)"
        out += " editing=\(vm.editingMessageIndex.map(String.init) ?? "nil") attachments=\(vm.attachments.map(\.fileName))"
        for (i, entry) in h.entries.enumerated() {
            out = out.replacingOccurrences(of: entry.model.id, with: "<model\(i)>")
        }
        // Attached files carry their modification time.
        return out.replacingOccurrences(of: #"modified=\\?"[0-9T:Z-]+\\?""#, with: "modified=<t>", options: .regularExpression)
    }

    private func check(_ name: String, _ expected: String, file: StaticString = #filePath, line: UInt = #line) async {
        let actual = await transcript()
        XCTAssertEqual(actual, expected, "golden \(name)", file: file, line: line)
        XCTAssertEqual(h.provider.unplayedSteps, 0, "every scripted step is used", file: file, line: line)
    }

    // MARK: Retry and delete

    func testBuiltChat() async {
        await check("built", Self.builtGolden)
    }

    func testRetryFromMiddleUserMessage() async {
        h.provider.script(.reply(S.text("Second, retried.") + [S.usage(70, 3), S.endTurn]))
        h.vm.retryFromMessage(user("second"))
        await settle()
        await check("retryMiddle", Self.retryMiddleGolden)
    }

    func testRetryFromFirstMessageWithNewAttachment() async throws {
        let cache = FileManager.default.temporaryDirectory.appendingPathComponent("vm4a-\(UUID().uuidString).txt")
        try "attached notes".write(to: cache, atomically: true, encoding: .utf8)
        let attachment = InputAttachment(fileName: "notes.txt", cacheURL: cache, kind: .document)
        h.provider.script(.reply(S.text("First, with notes.") + [S.endTurn]))
        h.vm.retryFromMessage(user("first"), replacementAttachments: [attachment])
        await settle()
        await check("retryFirstAttachment", Self.retryFirstAttachmentGolden)
    }

    func testRetryIgnoresAssistantMessagesAndBusyChats() async {
        let assistant = h.vm.messages.first { $0.role == .assistant }!.id
        h.vm.retryFromMessage(assistant)
        h.vm.retryFromMessage(UUID())
        h.vm.deleteFromMessage(assistant)
        await settle()
        await check("retryIgnored", Self.retryIgnoredGolden)
    }

    func testDeleteFromMiddleUserMessage() async {
        h.vm.deleteFromMessage(user("second"))
        await settle()
        await check("deleteMiddle", Self.deleteMiddleGolden)
    }

    func testDeleteFromFirstUserMessageClearsTheChat() async {
        h.vm.deleteFromMessage(user("first"))
        await settle()
        await check("deleteFirst", Self.deleteFirstGolden)
    }

    func testDeleteWithSyntheticUserEntryInHistory() async {
        // A reminder-only user entry is not a bubble: the cut skips it.
        h.vm.agentHistory.insert(AgentMessage(role: .user, parts: [.text("<system-reminder>be brief</system-reminder>")]), at: 2)
        h.vm.deleteFromMessage(user("third"))
        await settle()
        await check("deleteSynthetic", Self.deleteSyntheticGolden)
    }

    // MARK: Re-run from a tool block

    func testRerunFromSecondToolBlockKeepsTheEarlierBlocks() async {
        h.provider.script(.reply(S.text("Rerun from p2.") + [S.usage(80, 3), S.endTurn]))
        h.vm.retryFromToolBlock(blockId: block("p2"))
        await settle()
        await check("rerunP2", Self.rerunP2Golden)
    }

    func testRerunFromFirstToolBlockAfterText() async {
        h.provider.script(.reply(S.text("Rerun from p1.") + [S.endTurn]))
        h.vm.retryFromToolBlock(blockId: block("p1"))
        await settle()
        await check("rerunP1", Self.rerunP1Golden)
    }

    func testRerunFromALeadingToolBlockRetriesTheUserMessage() async {
        h.provider.script(.reply(S.text("Third, retried.") + [S.endTurn]))
        h.vm.retryFromToolBlock(blockId: block("p3"))
        await settle()
        await check("rerunLeading", Self.rerunLeadingGolden)
    }

    func testRerunIgnoresTextBlocks() async {
        let text = h.vm.messages.flatMap(\.blocks).first { $0.toolUseId == nil }!.id
        h.vm.retryFromToolBlock(blockId: text)
        h.vm.retryFromToolBlock(blockId: UUID())
        await settle()
        await check("rerunIgnored", Self.rerunIgnoredGolden)
    }

    // MARK: Edit and input

    func testEditThenCancel() async {
        let second = h.vm.messages.first { $0.role == .user && $0.content == "second" }!
        second.content = "second\n<user-attached-files>\n<file path=\"/x\"/>\n</user-attached-files>\nmore"
        h.vm.editMessage(second.id)
        var lines = "edit → input=\(h.vm.inputText.debugDescription) editing=\(h.vm.editingMessageIndex.map(String.init) ?? "nil")\n"
        h.vm.cancelEdit()
        lines += "cancel → input=\(h.vm.inputText.debugDescription) editing=\(h.vm.editingMessageIndex.map(String.init) ?? "nil")\n"
        second.content = "unterminated <user-attached-files> tail"
        h.vm.editMessage(second.id)
        lines += "unterminated → \(h.vm.inputText.debugDescription)\n"
        h.vm.cancelEdit()
        h.vm.editMessage(h.vm.messages.first { $0.role == .assistant }!.id)
        lines += "assistant → \(h.vm.inputText.debugDescription)\n"
        let appends: [(String, String)] = [("", "quote"), ("  ", " quote "), ("draft", "quote"), ("draft ", "quote"),
                                           ("draft\n", "quote"), ("draft", "  "), ("draft", "\nmulti\nline\n")]
        for (draft, snippet) in appends {
            h.vm.inputText = draft
            h.vm.appendToInputText(snippet)
            lines += "append \(snippet.debugDescription) to \(draft.debugDescription) → \(h.vm.inputText.debugDescription)\n"
        }
        XCTAssertEqual(lines, Self.editGolden, "golden edit")
    }

    // MARK: Goldens (recorded on the code before the view-model PR 4a rewrite)

    static let builtGolden = """
        UI
        [0] user content="first"
        [1] assistant usage=10/3/0/0/10
            text "Answer one."
        [2] user content="second"
        [3] assistant usage=40/5/0/0/40
            text "Working."
            shellTool(command: "char_probe") "Tool: char_probe" status=failed(Error: Unknown tool 'char_probe') id=p1 args={"q":1} <dur>
            text "Next."
            shellTool(command: "char_probe") "Tool: char_probe" status=failed(Error: Unknown tool 'char_probe') id=p2 args={"q":2} <dur>
            text "Done two."
        [4] user content="third"
        [5] assistant usage=60/3/0/0/60
            shellTool(command: "char_probe") "Tool: char_probe" status=failed(Error: Unknown tool 'char_probe') id=p3 args={"q":3} <dur>
            text "Answer three."
        HISTORY
        [0] user [text("first")] db=row0
        [1] assistant [text("Answer one.")] db=row1
        [2] user [text("second")] db=row2
        [3] assistant [text("Working."), use(p1,char_probe,{"q":1})] db=row3
        [4] user [result(p1,error,"Error: Unknown tool \\'char_probe\\'")] db=row4
        [5] assistant [text("Next."), use(p2,char_probe,{"q":2})] db=row5
        [6] user [result(p2,error,"Error: Unknown tool \\'char_probe\\'")] db=row6
        [7] assistant [text("Done two.")] db=row7
        [8] user [text("third")] db=row8
        [9] assistant [use(p3,char_probe,{"q":3})] db=row9
        [10] user [result(p3,error,"Error: Unknown tool \\'char_probe\\'")] db=row10
        [11] assistant [text("Answer three.")] db=row11
        ROWS
        row0 user [{"type":"text","value":"first"}]
        row1 assistant [{"type":"text","value":"Answer one."}] usage={"cacheCreationTokens":0,"cacheReadTokens":0,"inputTokens":10,"latestContextTokens":10,"outputTokens":3} model=entry0
        row2 user [{"type":"text","value":"second"}]
        row3 assistant [{"type":"text","value":"Working."},{"type":"toolUse","value":{"input":"{\\"q\\":1}","name":"char_probe","toolUseId":"p1"}}]
        row4 user [{"type":"toolResult","value":{"output":"Error: Unknown tool 'char_probe'","snapshot":{"duration":-1,"text":"Error: Unknown tool 'char_probe'","type":"text"},"status":"failed","success":false,"toolUseId":"p1"}}]
        row5 assistant [{"type":"text","value":"Next."},{"type":"toolUse","value":{"input":"{\\"q\\":2}","name":"char_probe","toolUseId":"p2"}}]
        row6 user [{"type":"toolResult","value":{"output":"Error: Unknown tool 'char_probe'","snapshot":{"duration":-1,"text":"Error: Unknown tool 'char_probe'","type":"text"},"status":"failed","success":false,"toolUseId":"p2"}}]
        row7 assistant [{"type":"text","value":"Done two."}] usage={"cacheCreationTokens":0,"cacheReadTokens":0,"inputTokens":40,"latestContextTokens":40,"outputTokens":5} model=entry0
        row8 user [{"type":"text","value":"third"}]
        row9 assistant [{"type":"toolUse","value":{"input":"{\\"q\\":3}","name":"char_probe","toolUseId":"p3"}}]
        row10 user [{"type":"toolResult","value":{"output":"Error: Unknown tool 'char_probe'","snapshot":{"duration":-1,"text":"Error: Unknown tool 'char_probe'","type":"text"},"status":"failed","success":false,"toolUseId":"p3"}}]
        row11 assistant [{"type":"text","value":"Answer three."}] usage={"cacheCreationTokens":0,"cacheReadTokens":0,"inputTokens":60,"latestContextTokens":60,"outputTokens":3} model=entry0
        REQUESTS
        req0: user{text}
        req1: user{text} assistant{text} user{text}
        req2: user{text} assistant{text} user{text} assistant{text,use:p1} user{result:p1!}
        req3: user{text} assistant{text} user{text} assistant{text,use:p1} user{result:p1!} assistant{text,use:p2} user{result:p2!}
        req4: user{text} assistant{text} user{text} assistant{text,use:p1} user{result:p1!} assistant{text,use:p2} user{result:p2!} assistant{text} user{text}
        req5: user{text} assistant{text} user{text} assistant{text,use:p1} user{result:p1!} assistant{text,use:p2} user{result:p2!} assistant{text} user{text} assistant{use:p3} user{result:p3!}
        STATE processing=false canResume=false error=nil snapshots=["p1", "p2", "p3"] input="" editing=nil attachments=[]
        """
    static let retryMiddleGolden = """
        UI
        [0] user content="first"
        [1] assistant usage=10/3/0/0/10
            text "Answer one."
        [2] user content="second"
        [3] assistant usage=70/3/0/0/70
            text "Second, retried."
        HISTORY
        [0] user [text("first")] db=row0
        [1] assistant [text("Answer one.")] db=row1
        [2] user [text("second")] db=row2
        [3] assistant [text("Second, retried.")] db=row3
        ROWS
        row0 user [{"type":"text","value":"first"}]
        row1 assistant [{"type":"text","value":"Answer one."}] usage={"cacheCreationTokens":0,"cacheReadTokens":0,"inputTokens":10,"latestContextTokens":10,"outputTokens":3} model=entry0
        row2 user [{"type":"text","value":"second"}]
        row3 assistant [{"type":"text","value":"Second, retried."}] usage={"cacheCreationTokens":0,"cacheReadTokens":0,"inputTokens":70,"latestContextTokens":70,"outputTokens":3} model=entry0
        REQUESTS
        req0: user{text}
        req1: user{text} assistant{text} user{text}
        req2: user{text} assistant{text} user{text} assistant{text,use:p1} user{result:p1!}
        req3: user{text} assistant{text} user{text} assistant{text,use:p1} user{result:p1!} assistant{text,use:p2} user{result:p2!}
        req4: user{text} assistant{text} user{text} assistant{text,use:p1} user{result:p1!} assistant{text,use:p2} user{result:p2!} assistant{text} user{text}
        req5: user{text} assistant{text} user{text} assistant{text,use:p1} user{result:p1!} assistant{text,use:p2} user{result:p2!} assistant{text} user{text} assistant{use:p3} user{result:p3!}
        req6: user{text} assistant{text} user{text}
        STATE processing=false canResume=false error=nil snapshots=[] input="" editing=nil attachments=[]
        """
    static let retryFirstAttachmentGolden = """
        UI
        [0] user content="first"
        [1] assistant usage=0/0/0/0/0
            text "First, with notes."
        HISTORY
        [0] user [text("first"), text("<user-attached-files>\\n  <file path=\\"/var/senko/attachments/uploads/notes.txt\\" url=\\"senko://attachments/uploads/notes.txt\\" size=\\"14\\" modified=<t> />\\n</user-attached-files>")] db=row0
        [1] assistant [text("First, with notes.")] db=row1
        ROWS
        row0 user [{"type":"text","value":"first"}]
        row1 assistant [{"type":"text","value":"First, with notes."}] usage={"cacheCreationTokens":0,"cacheReadTokens":0,"inputTokens":0,"latestContextTokens":0,"outputTokens":0} model=entry0
        REQUESTS
        req0: user{text}
        req1: user{text} assistant{text} user{text}
        req2: user{text} assistant{text} user{text} assistant{text,use:p1} user{result:p1!}
        req3: user{text} assistant{text} user{text} assistant{text,use:p1} user{result:p1!} assistant{text,use:p2} user{result:p2!}
        req4: user{text} assistant{text} user{text} assistant{text,use:p1} user{result:p1!} assistant{text,use:p2} user{result:p2!} assistant{text} user{text}
        req5: user{text} assistant{text} user{text} assistant{text,use:p1} user{result:p1!} assistant{text,use:p2} user{result:p2!} assistant{text} user{text} assistant{use:p3} user{result:p3!}
        req6: user{text,text}
        STATE processing=false canResume=false error=nil snapshots=[] input="" editing=nil attachments=[]
        """
    static let retryIgnoredGolden = """
        UI
        [0] user content="first"
        [1] assistant usage=10/3/0/0/10
            text "Answer one."
        [2] user content="second"
        [3] assistant usage=40/5/0/0/40
            text "Working."
            shellTool(command: "char_probe") "Tool: char_probe" status=failed(Error: Unknown tool 'char_probe') id=p1 args={"q":1} <dur>
            text "Next."
            shellTool(command: "char_probe") "Tool: char_probe" status=failed(Error: Unknown tool 'char_probe') id=p2 args={"q":2} <dur>
            text "Done two."
        [4] user content="third"
        [5] assistant usage=60/3/0/0/60
            shellTool(command: "char_probe") "Tool: char_probe" status=failed(Error: Unknown tool 'char_probe') id=p3 args={"q":3} <dur>
            text "Answer three."
        HISTORY
        [0] user [text("first")] db=row0
        [1] assistant [text("Answer one.")] db=row1
        [2] user [text("second")] db=row2
        [3] assistant [text("Working."), use(p1,char_probe,{"q":1})] db=row3
        [4] user [result(p1,error,"Error: Unknown tool \\'char_probe\\'")] db=row4
        [5] assistant [text("Next."), use(p2,char_probe,{"q":2})] db=row5
        [6] user [result(p2,error,"Error: Unknown tool \\'char_probe\\'")] db=row6
        [7] assistant [text("Done two.")] db=row7
        [8] user [text("third")] db=row8
        [9] assistant [use(p3,char_probe,{"q":3})] db=row9
        [10] user [result(p3,error,"Error: Unknown tool \\'char_probe\\'")] db=row10
        [11] assistant [text("Answer three.")] db=row11
        ROWS
        row0 user [{"type":"text","value":"first"}]
        row1 assistant [{"type":"text","value":"Answer one."}] usage={"cacheCreationTokens":0,"cacheReadTokens":0,"inputTokens":10,"latestContextTokens":10,"outputTokens":3} model=entry0
        row2 user [{"type":"text","value":"second"}]
        row3 assistant [{"type":"text","value":"Working."},{"type":"toolUse","value":{"input":"{\\"q\\":1}","name":"char_probe","toolUseId":"p1"}}]
        row4 user [{"type":"toolResult","value":{"output":"Error: Unknown tool 'char_probe'","snapshot":{"duration":-1,"text":"Error: Unknown tool 'char_probe'","type":"text"},"status":"failed","success":false,"toolUseId":"p1"}}]
        row5 assistant [{"type":"text","value":"Next."},{"type":"toolUse","value":{"input":"{\\"q\\":2}","name":"char_probe","toolUseId":"p2"}}]
        row6 user [{"type":"toolResult","value":{"output":"Error: Unknown tool 'char_probe'","snapshot":{"duration":-1,"text":"Error: Unknown tool 'char_probe'","type":"text"},"status":"failed","success":false,"toolUseId":"p2"}}]
        row7 assistant [{"type":"text","value":"Done two."}] usage={"cacheCreationTokens":0,"cacheReadTokens":0,"inputTokens":40,"latestContextTokens":40,"outputTokens":5} model=entry0
        row8 user [{"type":"text","value":"third"}]
        row9 assistant [{"type":"toolUse","value":{"input":"{\\"q\\":3}","name":"char_probe","toolUseId":"p3"}}]
        row10 user [{"type":"toolResult","value":{"output":"Error: Unknown tool 'char_probe'","snapshot":{"duration":-1,"text":"Error: Unknown tool 'char_probe'","type":"text"},"status":"failed","success":false,"toolUseId":"p3"}}]
        row11 assistant [{"type":"text","value":"Answer three."}] usage={"cacheCreationTokens":0,"cacheReadTokens":0,"inputTokens":60,"latestContextTokens":60,"outputTokens":3} model=entry0
        REQUESTS
        req0: user{text}
        req1: user{text} assistant{text} user{text}
        req2: user{text} assistant{text} user{text} assistant{text,use:p1} user{result:p1!}
        req3: user{text} assistant{text} user{text} assistant{text,use:p1} user{result:p1!} assistant{text,use:p2} user{result:p2!}
        req4: user{text} assistant{text} user{text} assistant{text,use:p1} user{result:p1!} assistant{text,use:p2} user{result:p2!} assistant{text} user{text}
        req5: user{text} assistant{text} user{text} assistant{text,use:p1} user{result:p1!} assistant{text,use:p2} user{result:p2!} assistant{text} user{text} assistant{use:p3} user{result:p3!}
        STATE processing=false canResume=false error=nil snapshots=["p1", "p2", "p3"] input="" editing=nil attachments=[]
        """
    static let deleteMiddleGolden = """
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
        req1: user{text} assistant{text} user{text}
        req2: user{text} assistant{text} user{text} assistant{text,use:p1} user{result:p1!}
        req3: user{text} assistant{text} user{text} assistant{text,use:p1} user{result:p1!} assistant{text,use:p2} user{result:p2!}
        req4: user{text} assistant{text} user{text} assistant{text,use:p1} user{result:p1!} assistant{text,use:p2} user{result:p2!} assistant{text} user{text}
        req5: user{text} assistant{text} user{text} assistant{text,use:p1} user{result:p1!} assistant{text,use:p2} user{result:p2!} assistant{text} user{text} assistant{use:p3} user{result:p3!}
        STATE processing=false canResume=false error=nil snapshots=[] input="" editing=nil attachments=[]
        """
    static let deleteFirstGolden = """
        UI
        
        HISTORY
        
        ROWS
        
        REQUESTS
        req0: user{text}
        req1: user{text} assistant{text} user{text}
        req2: user{text} assistant{text} user{text} assistant{text,use:p1} user{result:p1!}
        req3: user{text} assistant{text} user{text} assistant{text,use:p1} user{result:p1!} assistant{text,use:p2} user{result:p2!}
        req4: user{text} assistant{text} user{text} assistant{text,use:p1} user{result:p1!} assistant{text,use:p2} user{result:p2!} assistant{text} user{text}
        req5: user{text} assistant{text} user{text} assistant{text,use:p1} user{result:p1!} assistant{text,use:p2} user{result:p2!} assistant{text} user{text} assistant{use:p3} user{result:p3!}
        STATE processing=false canResume=false error=nil snapshots=[] input="" editing=nil attachments=[]
        """
    static let deleteSyntheticGolden = """
        UI
        [0] user content="first"
        [1] assistant usage=10/3/0/0/10
            text "Answer one."
        [2] user content="second"
        [3] assistant usage=40/5/0/0/40
            text "Working."
            shellTool(command: "char_probe") "Tool: char_probe" status=failed(Error: Unknown tool 'char_probe') id=p1 args={"q":1} <dur>
            text "Next."
            shellTool(command: "char_probe") "Tool: char_probe" status=failed(Error: Unknown tool 'char_probe') id=p2 args={"q":2} <dur>
            text "Done two."
        HISTORY
        [0] user [text("first")] db=row0
        [1] assistant [text("Answer one.")] db=row1
        [2] user [text("<system-reminder>be brief</system-reminder>")]
        [3] user [text("second")] db=row2
        [4] assistant [text("Working."), use(p1,char_probe,{"q":1})] db=row3
        [5] user [result(p1,error,"Error: Unknown tool \\'char_probe\\'")] db=row4
        [6] assistant [text("Next."), use(p2,char_probe,{"q":2})] db=row5
        [7] user [result(p2,error,"Error: Unknown tool \\'char_probe\\'")] db=row6
        [8] assistant [text("Done two.")] db=row7
        ROWS
        row0 user [{"type":"text","value":"first"}]
        row1 assistant [{"type":"text","value":"Answer one."}] usage={"cacheCreationTokens":0,"cacheReadTokens":0,"inputTokens":10,"latestContextTokens":10,"outputTokens":3} model=entry0
        row2 user [{"type":"text","value":"second"}]
        row3 assistant [{"type":"text","value":"Working."},{"type":"toolUse","value":{"input":"{\\"q\\":1}","name":"char_probe","toolUseId":"p1"}}]
        row4 user [{"type":"toolResult","value":{"output":"Error: Unknown tool 'char_probe'","snapshot":{"duration":-1,"text":"Error: Unknown tool 'char_probe'","type":"text"},"status":"failed","success":false,"toolUseId":"p1"}}]
        row5 assistant [{"type":"text","value":"Next."},{"type":"toolUse","value":{"input":"{\\"q\\":2}","name":"char_probe","toolUseId":"p2"}}]
        row6 user [{"type":"toolResult","value":{"output":"Error: Unknown tool 'char_probe'","snapshot":{"duration":-1,"text":"Error: Unknown tool 'char_probe'","type":"text"},"status":"failed","success":false,"toolUseId":"p2"}}]
        row7 assistant [{"type":"text","value":"Done two."}] usage={"cacheCreationTokens":0,"cacheReadTokens":0,"inputTokens":40,"latestContextTokens":40,"outputTokens":5} model=entry0
        row8 user [{"type":"text","value":"third"}]
        REQUESTS
        req0: user{text}
        req1: user{text} assistant{text} user{text}
        req2: user{text} assistant{text} user{text} assistant{text,use:p1} user{result:p1!}
        req3: user{text} assistant{text} user{text} assistant{text,use:p1} user{result:p1!} assistant{text,use:p2} user{result:p2!}
        req4: user{text} assistant{text} user{text} assistant{text,use:p1} user{result:p1!} assistant{text,use:p2} user{result:p2!} assistant{text} user{text}
        req5: user{text} assistant{text} user{text} assistant{text,use:p1} user{result:p1!} assistant{text,use:p2} user{result:p2!} assistant{text} user{text} assistant{use:p3} user{result:p3!}
        STATE processing=false canResume=false error=nil snapshots=["p1", "p2"] input="" editing=nil attachments=[]
        """
    static let rerunP2Golden = """
        UI
        [0] user content="first"
        [1] assistant usage=10/3/0/0/10
            text "Answer one."
        [2] user content="second"
        [3] assistant usage=80/3/0/0/80
            text "Working."
            shellTool(command: "char_probe") "Tool: char_probe" status=failed(Error: Unknown tool 'char_probe') id=p1 args={"q":1} <dur>
            text "Next."
            text "Rerun from p2."
        HISTORY
        [0] user [text("first")] db=row0
        [1] assistant [text("Answer one.")] db=row1
        [2] user [text("second")] db=row2
        [3] assistant [text("Working."), use(p1,char_probe,{"q":1})] db=row3
        [4] user [result(p1,error,"Error: Unknown tool \\'char_probe\\'")] db=row4
        [5] assistant [text("Next.")] db=row5
        [6] assistant [text("Rerun from p2.")] db=row6
        ROWS
        row0 user [{"type":"text","value":"first"}]
        row1 assistant [{"type":"text","value":"Answer one."}] usage={"cacheCreationTokens":0,"cacheReadTokens":0,"inputTokens":10,"latestContextTokens":10,"outputTokens":3} model=entry0
        row2 user [{"type":"text","value":"second"}]
        row3 assistant [{"type":"text","value":"Working."},{"type":"toolUse","value":{"input":"{\\"q\\":1}","name":"char_probe","toolUseId":"p1"}}]
        row4 user [{"type":"toolResult","value":{"output":"Error: Unknown tool 'char_probe'","snapshot":{"duration":-1,"text":"Error: Unknown tool 'char_probe'","type":"text"},"status":"failed","success":false,"toolUseId":"p1"}}]
        row5 assistant [{"type":"text","value":"Next."}]
        row6 assistant [{"type":"text","value":"Rerun from p2."}] usage={"cacheCreationTokens":0,"cacheReadTokens":0,"inputTokens":80,"latestContextTokens":80,"outputTokens":3} model=entry0
        REQUESTS
        req0: user{text}
        req1: user{text} assistant{text} user{text}
        req2: user{text} assistant{text} user{text} assistant{text,use:p1} user{result:p1!}
        req3: user{text} assistant{text} user{text} assistant{text,use:p1} user{result:p1!} assistant{text,use:p2} user{result:p2!}
        req4: user{text} assistant{text} user{text} assistant{text,use:p1} user{result:p1!} assistant{text,use:p2} user{result:p2!} assistant{text} user{text}
        req5: user{text} assistant{text} user{text} assistant{text,use:p1} user{result:p1!} assistant{text,use:p2} user{result:p2!} assistant{text} user{text} assistant{use:p3} user{result:p3!}
        req6: user{text} assistant{text} user{text} assistant{text,use:p1} user{result:p1!} assistant{text}
        STATE processing=false canResume=false error=nil snapshots=["p1"] input="" editing=nil attachments=[]
        """
    static let rerunP1Golden = """
        UI
        [0] user content="first"
        [1] assistant usage=10/3/0/0/10
            text "Answer one."
        [2] user content="second"
        [3] assistant usage=0/0/0/0/0
            text "Working."
            text "Rerun from p1."
        HISTORY
        [0] user [text("first")] db=row0
        [1] assistant [text("Answer one.")] db=row1
        [2] user [text("second")] db=row2
        [3] assistant [text("Working.")] db=row3
        [4] assistant [text("Rerun from p1.")] db=row4
        ROWS
        row0 user [{"type":"text","value":"first"}]
        row1 assistant [{"type":"text","value":"Answer one."}] usage={"cacheCreationTokens":0,"cacheReadTokens":0,"inputTokens":10,"latestContextTokens":10,"outputTokens":3} model=entry0
        row2 user [{"type":"text","value":"second"}]
        row3 assistant [{"type":"text","value":"Working."}]
        row4 assistant [{"type":"text","value":"Rerun from p1."}] usage={"cacheCreationTokens":0,"cacheReadTokens":0,"inputTokens":0,"latestContextTokens":0,"outputTokens":0} model=entry0
        REQUESTS
        req0: user{text}
        req1: user{text} assistant{text} user{text}
        req2: user{text} assistant{text} user{text} assistant{text,use:p1} user{result:p1!}
        req3: user{text} assistant{text} user{text} assistant{text,use:p1} user{result:p1!} assistant{text,use:p2} user{result:p2!}
        req4: user{text} assistant{text} user{text} assistant{text,use:p1} user{result:p1!} assistant{text,use:p2} user{result:p2!} assistant{text} user{text}
        req5: user{text} assistant{text} user{text} assistant{text,use:p1} user{result:p1!} assistant{text,use:p2} user{result:p2!} assistant{text} user{text} assistant{use:p3} user{result:p3!}
        req6: user{text} assistant{text} user{text} assistant{text}
        STATE processing=false canResume=false error=nil snapshots=[] input="" editing=nil attachments=[]
        """
    static let rerunLeadingGolden = """
        UI
        [0] user content="first"
        [1] assistant usage=10/3/0/0/10
            text "Answer one."
        [2] user content="second"
        [3] assistant usage=40/5/0/0/40
            text "Working."
            shellTool(command: "char_probe") "Tool: char_probe" status=failed(Error: Unknown tool 'char_probe') id=p1 args={"q":1} <dur>
            text "Next."
            shellTool(command: "char_probe") "Tool: char_probe" status=failed(Error: Unknown tool 'char_probe') id=p2 args={"q":2} <dur>
            text "Done two."
        [4] user content="third"
        [5] assistant usage=0/0/0/0/0
            text "Third, retried."
        HISTORY
        [0] user [text("first")] db=row0
        [1] assistant [text("Answer one.")] db=row1
        [2] user [text("second")] db=row2
        [3] assistant [text("Working."), use(p1,char_probe,{"q":1})] db=row3
        [4] user [result(p1,error,"Error: Unknown tool \\'char_probe\\'")] db=row4
        [5] assistant [text("Next."), use(p2,char_probe,{"q":2})] db=row5
        [6] user [result(p2,error,"Error: Unknown tool \\'char_probe\\'")] db=row6
        [7] assistant [text("Done two.")] db=row7
        [8] user [text("third")] db=row8
        [9] assistant [text("Third, retried.")] db=row9
        ROWS
        row0 user [{"type":"text","value":"first"}]
        row1 assistant [{"type":"text","value":"Answer one."}] usage={"cacheCreationTokens":0,"cacheReadTokens":0,"inputTokens":10,"latestContextTokens":10,"outputTokens":3} model=entry0
        row2 user [{"type":"text","value":"second"}]
        row3 assistant [{"type":"text","value":"Working."},{"type":"toolUse","value":{"input":"{\\"q\\":1}","name":"char_probe","toolUseId":"p1"}}]
        row4 user [{"type":"toolResult","value":{"output":"Error: Unknown tool 'char_probe'","snapshot":{"duration":-1,"text":"Error: Unknown tool 'char_probe'","type":"text"},"status":"failed","success":false,"toolUseId":"p1"}}]
        row5 assistant [{"type":"text","value":"Next."},{"type":"toolUse","value":{"input":"{\\"q\\":2}","name":"char_probe","toolUseId":"p2"}}]
        row6 user [{"type":"toolResult","value":{"output":"Error: Unknown tool 'char_probe'","snapshot":{"duration":-1,"text":"Error: Unknown tool 'char_probe'","type":"text"},"status":"failed","success":false,"toolUseId":"p2"}}]
        row7 assistant [{"type":"text","value":"Done two."}] usage={"cacheCreationTokens":0,"cacheReadTokens":0,"inputTokens":40,"latestContextTokens":40,"outputTokens":5} model=entry0
        row8 user [{"type":"text","value":"third"}]
        row9 assistant [{"type":"text","value":"Third, retried."}] usage={"cacheCreationTokens":0,"cacheReadTokens":0,"inputTokens":0,"latestContextTokens":0,"outputTokens":0} model=entry0
        REQUESTS
        req0: user{text}
        req1: user{text} assistant{text} user{text}
        req2: user{text} assistant{text} user{text} assistant{text,use:p1} user{result:p1!}
        req3: user{text} assistant{text} user{text} assistant{text,use:p1} user{result:p1!} assistant{text,use:p2} user{result:p2!}
        req4: user{text} assistant{text} user{text} assistant{text,use:p1} user{result:p1!} assistant{text,use:p2} user{result:p2!} assistant{text} user{text}
        req5: user{text} assistant{text} user{text} assistant{text,use:p1} user{result:p1!} assistant{text,use:p2} user{result:p2!} assistant{text} user{text} assistant{use:p3} user{result:p3!}
        req6: user{text} assistant{text} user{text} assistant{text,use:p1} user{result:p1!} assistant{text,use:p2} user{result:p2!} assistant{text} user{text}
        STATE processing=false canResume=false error=nil snapshots=["p1", "p2"] input="" editing=nil attachments=[]
        """
    static let rerunIgnoredGolden = """
        UI
        [0] user content="first"
        [1] assistant usage=10/3/0/0/10
            text "Answer one."
        [2] user content="second"
        [3] assistant usage=40/5/0/0/40
            text "Working."
            shellTool(command: "char_probe") "Tool: char_probe" status=failed(Error: Unknown tool 'char_probe') id=p1 args={"q":1} <dur>
            text "Next."
            shellTool(command: "char_probe") "Tool: char_probe" status=failed(Error: Unknown tool 'char_probe') id=p2 args={"q":2} <dur>
            text "Done two."
        [4] user content="third"
        [5] assistant usage=60/3/0/0/60
            shellTool(command: "char_probe") "Tool: char_probe" status=failed(Error: Unknown tool 'char_probe') id=p3 args={"q":3} <dur>
            text "Answer three."
        HISTORY
        [0] user [text("first")] db=row0
        [1] assistant [text("Answer one.")] db=row1
        [2] user [text("second")] db=row2
        [3] assistant [text("Working."), use(p1,char_probe,{"q":1})] db=row3
        [4] user [result(p1,error,"Error: Unknown tool \\'char_probe\\'")] db=row4
        [5] assistant [text("Next."), use(p2,char_probe,{"q":2})] db=row5
        [6] user [result(p2,error,"Error: Unknown tool \\'char_probe\\'")] db=row6
        [7] assistant [text("Done two.")] db=row7
        [8] user [text("third")] db=row8
        [9] assistant [use(p3,char_probe,{"q":3})] db=row9
        [10] user [result(p3,error,"Error: Unknown tool \\'char_probe\\'")] db=row10
        [11] assistant [text("Answer three.")] db=row11
        ROWS
        row0 user [{"type":"text","value":"first"}]
        row1 assistant [{"type":"text","value":"Answer one."}] usage={"cacheCreationTokens":0,"cacheReadTokens":0,"inputTokens":10,"latestContextTokens":10,"outputTokens":3} model=entry0
        row2 user [{"type":"text","value":"second"}]
        row3 assistant [{"type":"text","value":"Working."},{"type":"toolUse","value":{"input":"{\\"q\\":1}","name":"char_probe","toolUseId":"p1"}}]
        row4 user [{"type":"toolResult","value":{"output":"Error: Unknown tool 'char_probe'","snapshot":{"duration":-1,"text":"Error: Unknown tool 'char_probe'","type":"text"},"status":"failed","success":false,"toolUseId":"p1"}}]
        row5 assistant [{"type":"text","value":"Next."},{"type":"toolUse","value":{"input":"{\\"q\\":2}","name":"char_probe","toolUseId":"p2"}}]
        row6 user [{"type":"toolResult","value":{"output":"Error: Unknown tool 'char_probe'","snapshot":{"duration":-1,"text":"Error: Unknown tool 'char_probe'","type":"text"},"status":"failed","success":false,"toolUseId":"p2"}}]
        row7 assistant [{"type":"text","value":"Done two."}] usage={"cacheCreationTokens":0,"cacheReadTokens":0,"inputTokens":40,"latestContextTokens":40,"outputTokens":5} model=entry0
        row8 user [{"type":"text","value":"third"}]
        row9 assistant [{"type":"toolUse","value":{"input":"{\\"q\\":3}","name":"char_probe","toolUseId":"p3"}}]
        row10 user [{"type":"toolResult","value":{"output":"Error: Unknown tool 'char_probe'","snapshot":{"duration":-1,"text":"Error: Unknown tool 'char_probe'","type":"text"},"status":"failed","success":false,"toolUseId":"p3"}}]
        row11 assistant [{"type":"text","value":"Answer three."}] usage={"cacheCreationTokens":0,"cacheReadTokens":0,"inputTokens":60,"latestContextTokens":60,"outputTokens":3} model=entry0
        REQUESTS
        req0: user{text}
        req1: user{text} assistant{text} user{text}
        req2: user{text} assistant{text} user{text} assistant{text,use:p1} user{result:p1!}
        req3: user{text} assistant{text} user{text} assistant{text,use:p1} user{result:p1!} assistant{text,use:p2} user{result:p2!}
        req4: user{text} assistant{text} user{text} assistant{text,use:p1} user{result:p1!} assistant{text,use:p2} user{result:p2!} assistant{text} user{text}
        req5: user{text} assistant{text} user{text} assistant{text,use:p1} user{result:p1!} assistant{text,use:p2} user{result:p2!} assistant{text} user{text} assistant{use:p3} user{result:p3!}
        STATE processing=false canResume=false error=nil snapshots=["p1", "p2", "p3"] input="" editing=nil attachments=[]
        """
    static let editGolden = """
        edit → input="second\\n\\nmore" editing=2
        cancel → input="" editing=nil
        unterminated → "unterminated"
        assistant → ""
        append "quote" to "" → "quote "
        append " quote " to "  " → "quote "
        append "quote" to "draft" → "draft quote "
        append "quote" to "draft " → "draft quote "
        append "quote" to "draft\\n" → "draft\\nquote "
        append "  " to "draft" → "draft"
        append "\\nmulti\\nline\\n" to "draft" → "draft multi\\nline "

        """
}
