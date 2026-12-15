@testable import Senko

/// Expected transcripts for AgentLoopCharacterisationTests, recorded from the
/// agent loop as it was before the chat-core PR 6 rewrite. Display names carry
/// random model ids, so they are written as `<model0>` / `<model1>`.
enum Golden {
    static let plainText = #"""
    UI
    [0] user content="hi"
    [1] assistant usage=10/5/2/3/15
        text "Hello world."
    HISTORY
    [0] user [text("hi")]
    [1] assistant [text("Hello world.")] db=row0
    ROWS
    row0 assistant [{"type":"text","value":"Hello world."}] usage={"cacheCreationTokens":2,"cacheReadTokens":3,"inputTokens":10,"latestContextTokens":15,"outputTokens":5} model=entry0
    REQUESTS p0
    req0: user{text}
    STATE canResume=false committed=1 session=10/5/2/3 snapshots=0 fallbackTrigger=0
    """#

    static let thinkingThenText = #"""
    UI
    [0] user content="hi"
    [1] assistant usage=0/0/0/0/0
        thinking "Let me think."
        text "Answer"
    HISTORY
    [0] user [text("hi")]
    [1] assistant [text("Answer")] reasoning="Let me think." db=row0
    ROWS
    row0 assistant [{"type":"text","value":"Answer"}] usage={"cacheCreationTokens":0,"cacheReadTokens":0,"inputTokens":0,"latestContextTokens":0,"outputTokens":0} reasoning="Let me think." model=entry0
    REQUESTS p0
    req0: user{text}
    STATE canResume=false committed=2 session=0/0/0/0 snapshots=0 fallbackTrigger=0
    """#

    static let thinkingOnly = #"""
    UI
    [0] user content="hi"
    [1] assistant usage=0/0/0/0/0
        thinking "Only thinking"
    HISTORY
    [0] user [text("hi")]
    ROWS

    REQUESTS p0
    req0: user{text}
    STATE canResume=false committed=1 session=0/0/0/0 snapshots=0 fallbackTrigger=0
    """#

    static let whitespaceOnly = #"""
    UI
    [0] user content="hi"
    [1] assistant usage=0/0/0/0/0
        text "  \n "
    HISTORY
    [0] user [text("hi")]
    [1] assistant [text("  \n ")] db=row0
    ROWS
    row0 assistant [{"type":"text","value":"  \n "}] usage={"cacheCreationTokens":0,"cacheReadTokens":0,"inputTokens":0,"latestContextTokens":0,"outputTokens":0} model=entry0
    REQUESTS p0
    req0: user{text}
    STATE canResume=false committed=1 session=0/0/0/0 snapshots=0 fallbackTrigger=0
    """#

    static let maxTokens = #"""
    UI
    [0] user content="hi"
    [1] assistant error="Response truncated (max tokens reached)" usage=0/0/0/0/0
        text "Cut"
    HISTORY
    [0] user [text("hi")]
    [1] assistant [text("Cut")] db=row0
    ROWS
    row0 assistant [{"type":"text","value":"Cut"}] usage={"cacheCreationTokens":0,"cacheReadTokens":0,"inputTokens":0,"latestContextTokens":0,"outputTokens":0} error="Response truncated (max tokens reached)" model=entry0
    REQUESTS p0
    req0: user{text}
    STATE canResume=true committed=1 session=0/0/0/0 snapshots=0 fallbackTrigger=0
    """#

    static let noStopReason = #"""
    UI
    [0] user content="hi"
    [1] assistant error="The connection dropped — this reply may be incomplete. Tap Resume to continue." usage=0/0/0/0/0
        text "Partial"
    HISTORY
    [0] user [text("hi")]
    [1] assistant [text("Partial")] db=row0
    ROWS
    row0 assistant [{"type":"text","value":"Partial"}] usage={"cacheCreationTokens":0,"cacheReadTokens":0,"inputTokens":0,"latestContextTokens":0,"outputTokens":0} error="The connection dropped — this reply may be incomplete. Tap Resume to continue." model=entry0
    REQUESTS p0
    req0: user{text}
    STATE canResume=true committed=1 session=0/0/0/0 snapshots=0 fallbackTrigger=0
    """#

    static let refusal = #"""
    UI
    [0] user content="hi"
    [1] assistant error="The model declined to respond to this request. Try rephrasing, or switch to a different model." usage=0/0/0/0/0
    HISTORY
    [0] user [text("hi")]
    ROWS

    REQUESTS p0
    req0: user{text}
    STATE canResume=true committed=0 session=0/0/0/0 snapshots=0 fallbackTrigger=0
    """#

    static let toolRound = #"""
    UI
    [0] user content="hi"
    [1] assistant usage=150/20/0/90/240
        text "Checking."
        shellTool(command: "char_probe") "Tool: char_probe" status=failed(Error: Unknown tool 'char_probe') id=tu1 summary="Probe A" args={"q":"a","tool_title":"Probe A"} <dur>
        text "Done."
    HISTORY
    [0] user [text("hi")]
    [1] assistant [text("Checking."), use(tu1,char_probe,{"q":"a","tool_title":"Probe A"})] db=row0
    [2] user [result(tu1,error,"Error: Unknown tool \'char_probe\'")] db=row1
    [3] assistant [text("Done.")] db=row2
    ROWS
    row0 assistant [{"type":"text","value":"Checking."},{"type":"toolUse","value":{"description":"Probe A","input":"{\"q\":\"a\",\"tool_title\":\"Probe A\"}","name":"char_probe","thoughtSignature":"sig-1","toolUseId":"tu1"}}]
    row1 user [{"type":"toolResult","value":{"output":"Error: Unknown tool 'char_probe'","snapshot":{"duration":-1,"text":"Error: Unknown tool 'char_probe'","type":"text"},"status":"failed","success":false,"toolUseId":"tu1"}}]
    row2 assistant [{"type":"text","value":"Done."}] usage={"cacheCreationTokens":0,"cacheReadTokens":90,"inputTokens":150,"latestContextTokens":240,"outputTokens":20} model=entry0
    REQUESTS p0
    req0: user{text}
    req1: user{text} assistant{text,use:tu1} user{result:tu1!}
    STATE canResume=false committed=3 session=250/30/5/140 snapshots=1 fallbackTrigger=0
    """#

    static let parallelTools = #"""
    UI
    [0] user content="hi"
    [1] assistant usage=0/0/0/0/0
        memoryTool(action: "memory_get") "<redacted>" status=<redacted> id=dup summary="Look" args={"keywords":"zz-no-such-memory-term","tool_title":"Look"} <dur>
        shellTool(command: "char_missing") "Tool: char_missing" status=failed(Error: Unknown tool 'char_missing') id=dup-2 args={"x":1} <dur>
        text "Both ran."
    HISTORY
    [0] user [text("hi")]
    [1] assistant [use(dup,memory_get,{"keywords":"zz-no-such-memory-term","tool_title":"Look"}), use(dup-2,char_missing,{"x":1})] db=row0
    [2] user [result(dup,ok,<redacted>), result(dup-2,error,"Error: Unknown tool \'char_missing\'")] db=row1
    [3] assistant [text("Both ran.")] db=row2
    ROWS
    row0 assistant [{"type":"toolUse","value":{"description":"Look","input":"{\"keywords\":\"zz-no-such-memory-term\",\"tool_title\":\"Look\"}","name":"memory_get","toolUseId":"dup"}},{"type":"toolUse","value":{"input":"{\"x\":1}","name":"char_missing","toolUseId":"dup-2"}}]
    row1 user [{"type":"toolResult","value":{"output":"<redacted>","snapshot":{"duration":-1,"text":"<redacted>","type":"text"},"status":"success","success":true,"toolUseId":"dup"}},{"type":"toolResult","value":{"output":"Error: Unknown tool 'char_missing'","snapshot":{"duration":-1,"text":"Error: Unknown tool 'char_missing'","type":"text"},"status":"failed","success":false,"toolUseId":"dup-2"}}]
    row2 assistant [{"type":"text","value":"Both ran."}] usage={"cacheCreationTokens":0,"cacheReadTokens":0,"inputTokens":0,"latestContextTokens":0,"outputTokens":0} model=entry0
    REQUESTS p0
    req0: user{text}
    req1: user{text} assistant{use:dup,use:dup-2} user{result:dup,result:dup-2!}
    STATE canResume=false committed=3 session=0/0/0/0 snapshots=2 fallbackTrigger=0
    """#

    static let threeRounds = #"""
    UI
    [0] user content="hi"
    [1] assistant usage=0/0/0/0/0
        thinking "plan"
        shellTool(command: "char_a") "Tool: char_a" status=failed(Error: Unknown tool 'char_a') id=r1 args={"n":1} <dur>
        thinking "again"
        text "Step two."
        shellTool(command: "char_b") "Tool: char_b" status=failed(Error: Unknown tool 'char_b') id=r2 args={"n":2} <dur>
        thinking "wrap"
        text "All done."
    HISTORY
    [0] user [text("hi")]
    [1] assistant [use(r1,char_a,{"n":1})] db=row0
    [2] user [result(r1,error,"Error: Unknown tool \'char_a\'")] db=row1
    [3] assistant [text("Step two."), use(r2,char_b,{"n":2})] db=row2
    [4] user [result(r2,error,"Error: Unknown tool \'char_b\'")] db=row3
    [5] assistant [text("All done.")] db=row4
    ROWS
    row0 assistant [{"type":"toolUse","value":{"input":"{\"n\":1}","name":"char_a","toolUseId":"r1"}}]
    row1 user [{"type":"toolResult","value":{"output":"Error: Unknown tool 'char_a'","snapshot":{"duration":-1,"text":"Error: Unknown tool 'char_a'","type":"text"},"status":"failed","success":false,"toolUseId":"r1"}}]
    row2 assistant [{"type":"text","value":"Step two."},{"type":"toolUse","value":{"input":"{\"n\":2}","name":"char_b","toolUseId":"r2"}}]
    row3 user [{"type":"toolResult","value":{"output":"Error: Unknown tool 'char_b'","snapshot":{"duration":-1,"text":"Error: Unknown tool 'char_b'","type":"text"},"status":"failed","success":false,"toolUseId":"r2"}}]
    row4 assistant [{"type":"text","value":"All done."}] usage={"cacheCreationTokens":0,"cacheReadTokens":0,"inputTokens":0,"latestContextTokens":0,"outputTokens":0} model=entry0
    REQUESTS p0
    req0: user{text}
    req1: user{text} assistant{use:r1} user{result:r1!}
    req2: user{text} assistant{use:r1} user{result:r1!} assistant{text,use:r2} user{result:r2!}
    STATE canResume=false committed=7 session=0/0/0/0 snapshots=2 fallbackTrigger=0
    """#

    static let toolThenEndTurn = #"""
    UI
    [0] user content="hi"
    [1] assistant usage=0/0/0/0/0
        text "Calling."
        shellTool(command: "char_end") "Tool: char_end" status=failed(Error: Unknown tool 'char_end') id=e1 args={"k":"v"} <dur>
    HISTORY
    [0] user [text("hi")]
    [1] assistant [text("Calling."), use(e1,char_end,{"k":"v"})] db=row0
    [2] user [result(e1,error,"Error: Unknown tool \'char_end\'")] db=row1
    ROWS
    row0 assistant [{"type":"text","value":"Calling."},{"type":"toolUse","value":{"input":"{\"k\":\"v\"}","name":"char_end","toolUseId":"e1"}}]
    row1 user [{"type":"toolResult","value":{"output":"Error: Unknown tool 'char_end'","snapshot":{"duration":-1,"text":"Error: Unknown tool 'char_end'","type":"text"},"status":"failed","success":false,"toolUseId":"e1"}}]
    REQUESTS p0
    req0: user{text}
    STATE canResume=false committed=2 session=0/0/0/0 snapshots=1 fallbackTrigger=0
    """#

    static let toolThenMaxTokens = #"""
    UI
    [0] user content="hi"
    [1] assistant error="Response truncated (max tokens reached)" usage=0/0/0/0/0
        shellTool(command: "char_max") "Tool: char_max" status=failed(Error: Unknown tool 'char_max') id=m1 args={"k":"v"} <dur>
    HISTORY
    [0] user [text("hi")]
    [1] assistant [use(m1,char_max,{"k":"v"})] db=row0
    [2] user [result(m1,error,"Error: Unknown tool \'char_max\'")] db=row1
    ROWS
    row0 assistant [{"type":"toolUse","value":{"input":"{\"k\":\"v\"}","name":"char_max","toolUseId":"m1"}}]
    row1 user [{"type":"toolResult","value":{"output":"Error: Unknown tool 'char_max'","snapshot":{"duration":-1,"text":"Error: Unknown tool 'char_max'","type":"text"},"status":"failed","success":false,"toolUseId":"m1"}}]
    REQUESTS p0
    req0: user{text}
    STATE canResume=true committed=1 session=0/0/0/0 snapshots=1 fallbackTrigger=0
    """#

    static let emptyAfterToolReminder = #"""
    UI
    [0] user content="hi"
    [1] assistant usage=0/0/0/0/0
        shellTool(command: "char_probe") "Tool: char_probe" status=failed(Error: Unknown tool 'char_probe') id=t1 args={"q":1} <dur>
        text "Recovered after nudge."
    HISTORY
    [0] user [text("hi")]
    [1] assistant [use(t1,char_probe,{"q":1})] db=row0
    [2] user [result(t1,error,"Error: Unknown tool \'char_probe\'")] db=row1
    [3] assistant [text("Recovered after nudge.")] db=row2
    ROWS
    row0 assistant [{"type":"toolUse","value":{"input":"{\"q\":1}","name":"char_probe","toolUseId":"t1"}}]
    row1 user [{"type":"toolResult","value":{"output":"Error: Unknown tool 'char_probe'","snapshot":{"duration":-1,"text":"Error: Unknown tool 'char_probe'","type":"text"},"status":"failed","success":false,"toolUseId":"t1"}}]
    row2 assistant [{"type":"text","value":"Recovered after nudge."}] usage={"cacheCreationTokens":0,"cacheReadTokens":0,"inputTokens":0,"latestContextTokens":0,"outputTokens":0} model=entry0
    REQUESTS p0
    req0: user{text}
    req1: user{text} assistant{use:t1} user{result:t1!}
    req2: user{text} assistant{use:t1} user{result:t1!+reminder}
    STATE canResume=false committed=2 session=0/0/0/0 snapshots=1 fallbackTrigger=0
    """#

    static let queuedAfterTool = #"""
    UI
    [0] user content="hi"
    [1] user content="also this"
    [2] assistant usage=9/1/0/0/9
        text "Working."
        shellTool(command: "char_probe") "Tool: char_probe" status=failed(Error: Unknown tool 'char_probe') id=q1 args={"q":1} <dur>
    [3] assistant usage=12/4/0/0/12
        text "Answering the queued one."
    HISTORY
    [0] user [text("hi")]
    [1] assistant [text("Working."), use(q1,char_probe,{"q":1})] db=row0
    [2] user [result(q1,error,"Error: Unknown tool \'char_probe\'")] db=row1
    [3] assistant [text("(Interrupted mid-task by a new user message. Decide based on the new message and overall context whether the prior task should continue — do not forget or abandon it unless the user explicitly says to stop, or the new message makes clear it is no longer needed.)")] db=row2
    [4] user [text("also this")] db=row3
    [5] assistant [text("Answering the queued one.")] db=row4
    ROWS
    row0 assistant [{"type":"text","value":"Working."},{"type":"toolUse","value":{"input":"{\"q\":1}","name":"char_probe","toolUseId":"q1"}}]
    row1 user [{"type":"toolResult","value":{"output":"Error: Unknown tool 'char_probe'","snapshot":{"duration":-1,"text":"Error: Unknown tool 'char_probe'","type":"text"},"status":"failed","success":false,"toolUseId":"q1"}}]
    row2 assistant [{"type":"text","value":"(Interrupted mid-task by a new user message. Decide based on the new message and overall context whether the prior task should continue — do not forget or abandon it unless the user explicitly says to stop, or the new message makes clear it is no longer needed.)"}]
    row3 user [{"type":"text","value":"also this"}]
    row4 assistant [{"type":"text","value":"Answering the queued one."}] usage={"cacheCreationTokens":0,"cacheReadTokens":0,"inputTokens":12,"latestContextTokens":12,"outputTokens":4} model=entry0
    REQUESTS p0
    req0: user{text}
    req1: user{text} assistant{text,use:q1} user{result:q1!} assistant{text} user{text}
    STATE canResume=false committed=1 session=21/5/0/0 snapshots=1 fallbackTrigger=0
    """#

    static let queuedAfterFinal = #"""
    UI
    [0] user content="hi"
    [1] assistant usage=0/0/0/0/0
        text "First answer."
    [2] assistant usage=0/0/0/0/0
        text "Second answer."
    HISTORY
    [0] user [text("hi")]
    [1] assistant [text("First answer.")] db=row0
    [2] user [text("next question")] db=row1
    [3] assistant [text("Second answer.")] db=row2
    ROWS
    row0 assistant [{"type":"text","value":"First answer."}] usage={"cacheCreationTokens":0,"cacheReadTokens":0,"inputTokens":0,"latestContextTokens":0,"outputTokens":0} model=entry0
    row1 user [{"type":"text","value":"next question"}]
    row2 assistant [{"type":"text","value":"Second answer."}] usage={"cacheCreationTokens":0,"cacheReadTokens":0,"inputTokens":0,"latestContextTokens":0,"outputTokens":0} model=entry0
    REQUESTS p0
    req0: user{text}
    req1: user{text} assistant{text} user{text}
    STATE canResume=false committed=1 session=0/0/0/0 snapshots=0 fallbackTrigger=0
    """#

    static let cancelMidStream = #"""
    UI
    [0] user content="hi"
    [1] assistant
        text "Partial answer"
    HISTORY
    [0] user [text("hi")]
    ROWS

    REQUESTS p0
    req0: user{text}
    STATE canResume=false committed=0 session=0/0/0/0 snapshots=0 fallbackTrigger=0
    """#

    static let cancelDuringTool = #"""
    UI
    [0] user content="hi"
    [1] assistant usage=0/0/0/0/0
        text "Waiting."
        shellTool(command: "echo hi") "⏳ Waiting 30s before executing..." status=cancelled id=w1 summary="Wait" args={"command":"echo hi","delay":30,"tool_title":"Wait"} <dur>
    HISTORY
    [0] user [text("hi")]
    [1] assistant [text("Waiting."), use(w1,shell_execute,{"command":"echo hi","delay":30,"tool_title":"Wait"})] db=row0
    [2] user [result(w1,error,"⏳ Waiting 30s before executing...\n<system-reminder>The user cancelled this operation. The returned result may be incomplete.</system-reminder>")] db=row1
    ROWS
    row0 assistant [{"type":"text","value":"Waiting."},{"type":"toolUse","value":{"description":"Wait","input":"{\"command\":\"echo hi\",\"delay\":30,\"tool_title\":\"Wait\"}","name":"shell_execute","toolUseId":"w1"}}]
    row1 user [{"type":"toolResult","value":{"output":"⏳ Waiting 30s before executing...\n<system-reminder>The user cancelled this operation. The returned result may be incomplete.<\/system-reminder>","snapshot":{"duration":-1,"text":"⏳ Waiting 30s before executing...\n<system-reminder>The user cancelled this operation. The returned result may be incomplete.<\/system-reminder>","type":"text"},"status":"cancelled","success":false,"toolUseId":"w1"}}]
    REQUESTS p0
    req0: user{text}
    STATE canResume=false committed=2 session=0/0/0/0 snapshots=1 fallbackTrigger=0
    """#

    static let midStreamRetry = #"""
    UI
    [0] user content="hi"
    [1] assistant interrupts=1 usage=7/3/0/0/7
        text "Recovered"
    HISTORY
    [0] user [text("hi")]
    [1] assistant [text("Recovered")] db=row0
    ROWS
    row0 assistant [{"type":"text","value":"Recovered"}] usage={"cacheCreationTokens":0,"cacheReadTokens":0,"inputTokens":7,"latestContextTokens":7,"outputTokens":3} interrupts=1 model=entry0
    REQUESTS p0
    req0: user{text}
    req1: user{text}
    STATE canResume=false committed=1 session=7/3/0/0 snapshots=0 fallbackTrigger=0
    """#

    static let errorDuringToolInput = #"""
    UI
    [0] user content="hi"
    [1] assistant interrupts=1 usage=0/0/0/0/0
        text "Answer without tool."
    HISTORY
    [0] user [text("hi")]
    [1] assistant [text("Answer without tool.")] db=row0
    ROWS
    row0 assistant [{"type":"text","value":"Answer without tool."}] usage={"cacheCreationTokens":0,"cacheReadTokens":0,"inputTokens":0,"latestContextTokens":0,"outputTokens":0} interrupts=1 model=entry0
    REQUESTS p0
    req0: user{text}
    req1: user{text}
    STATE canResume=false committed=1 session=0/0/0/0 snapshots=0 fallbackTrigger=0
    """#

    static let retryKeepsCommitted = #"""
    UI
    [0] user content="hi"
    [1] assistant interrupts=1 usage=0/0/0/0/0
        text "First."
        shellTool(command: "char_probe") "Tool: char_probe" status=failed(Error: Unknown tool 'char_probe') id=c1 args={"q":1} <dur>
        text "Second."
    HISTORY
    [0] user [text("hi")]
    [1] assistant [text("First."), use(c1,char_probe,{"q":1})] db=row0
    [2] user [result(c1,error,"Error: Unknown tool \'char_probe\'")] db=row1
    [3] assistant [text("Second.")] db=row2
    ROWS
    row0 assistant [{"type":"text","value":"First."},{"type":"toolUse","value":{"input":"{\"q\":1}","name":"char_probe","toolUseId":"c1"}}]
    row1 user [{"type":"toolResult","value":{"output":"Error: Unknown tool 'char_probe'","snapshot":{"duration":-1,"text":"Error: Unknown tool 'char_probe'","type":"text"},"status":"failed","success":false,"toolUseId":"c1"}}]
    row2 assistant [{"type":"text","value":"Second."}] usage={"cacheCreationTokens":0,"cacheReadTokens":0,"inputTokens":0,"latestContextTokens":0,"outputTokens":0} interrupts=1 model=entry0
    REQUESTS p0
    req0: user{text}
    req1: user{text} assistant{text,use:c1} user{result:c1!}
    req2: user{text} assistant{text,use:c1} user{result:c1!}
    STATE canResume=false committed=3 session=0/0/0/0 snapshots=1 fallbackTrigger=0
    """#

    static let emptyRetried = #"""
    UI
    [0] user content="hi"
    [1] assistant interrupts=1 usage=0/0/0/0/0
        text "Now it works."
    HISTORY
    [0] user [text("hi")]
    [1] assistant [text("Now it works.")] db=row0
    ROWS
    row0 assistant [{"type":"text","value":"Now it works."}] usage={"cacheCreationTokens":0,"cacheReadTokens":0,"inputTokens":0,"latestContextTokens":0,"outputTokens":0} interrupts=1 model=entry0
    REQUESTS p0
    req0: user{text}
    req1: user{text}
    STATE canResume=false committed=1 session=0/0/0/0 snapshots=0 fallbackTrigger=0
    """#

    static let persistentlyEmpty = #"""
    UI
    [0] user content="hi"
    [1] assistant error="Model returned an empty response. Please try again or switch models." interrupts=2 usage=0/0/0/0/0
    HISTORY
    [0] user [text("hi")]
    ROWS

    REQUESTS p0
    req0: user{text}
    req1: user{text}
    req2: user{text}
    STATE canResume=true committed=0 session=0/0/0/0 snapshots=0 fallbackTrigger=0
    """#

    static let nonRetryable = #"""
    UI
    [0] user content="hi"
    [1] assistant interrupts=1
        text "x"
    HISTORY
    [0] user [text("hi")]
    ROWS

    REQUESTS p0
    req0: user{text}
    STATE canResume=true committed=0 session=0/0/0/0 snapshots=0 fallbackTrigger=0
    """#

    static let fallbackAtOpen = #"""
    UI
    [0] user content="hi"
    [1] assistant usage=4/2/0/0/4
        info "⚠️ Display <model0> (Loop0): Rate limited\nSwitched to Display <model1> (Loop1)"
        text "From backup."
    HISTORY
    [0] user [text("hi")]
    [1] assistant [text("From backup.")] db=row0
    ROWS
    row0 assistant [{"type":"text","value":"From backup."}] usage={"cacheCreationTokens":0,"cacheReadTokens":0,"inputTokens":4,"latestContextTokens":4,"outputTokens":2} model=entry1
    REQUESTS p0
    req0: user{text}
    REQUESTS p1
    req0: user{text}
    STATE canResume=false committed=2 session=4/2/0/0 snapshots=0 fallbackTrigger=1
    """#

    static let midStreamFallback = #"""
    UI
    [0] user content="hi"
    [1] assistant interrupts=2 usage=0/0/0/0/0
        info "⚠️ Display <model0> (Loop0): Error\n⚠️ Display <model0> (Loop0): Rate limited\nSwitched to Display <model1> (Loop1)"
        text "Backup answer."
    HISTORY
    [0] user [text("hi")]
    [1] assistant [text("Backup answer.")] db=row0
    ROWS
    row0 assistant [{"type":"text","value":"Backup answer."}] usage={"cacheCreationTokens":0,"cacheReadTokens":0,"inputTokens":0,"latestContextTokens":0,"outputTokens":0} interrupts=2 model=entry1
    REQUESTS p0
    req0: user{text}
    req1: user{text}
    req2: user{text}
    REQUESTS p1
    req0: user{text}
    STATE canResume=false committed=2 session=0/0/0/0 snapshots=0 fallbackTrigger=1
    """#

    static let alwaysStrategy = #"""
    UI
    [0] user content="hi"
    [1] assistant interrupts=1 usage=0/0/0/0/0
        info "⚠️ Display <model0> (Loop0): Error\n⚠️ Display <model0> (Loop0): Error\nSwitched to Display <model1> (Loop1)"
        text "Backup answer."
    HISTORY
    [0] user [text("hi")]
    [1] assistant [text("Backup answer.")] db=row0
    ROWS
    row0 assistant [{"type":"text","value":"Backup answer."}] usage={"cacheCreationTokens":0,"cacheReadTokens":0,"inputTokens":0,"latestContextTokens":0,"outputTokens":0} interrupts=1 model=entry1
    REQUESTS p0
    req0: user{text}
    req1: user{text}
    REQUESTS p1
    req0: user{text}
    STATE canResume=false committed=2 session=0/0/0/0 snapshots=0 fallbackTrigger=1
    """#

    static let messageRemoved = #"""
    UI
    [0] user content="hi"
    HISTORY
    [0] user [text("hi")]
    [1] assistant [text("Round one."), use(g1,char_probe,{"q":1})] db=row0
    [2] user [result(g1,error,"Error: Unknown tool \'char_probe\'")] db=row1
    ROWS
    row0 assistant [{"type":"text","value":"Round one."},{"type":"toolUse","value":{"input":"{\"q\":1}","name":"char_probe","toolUseId":"g1"}}]
    row1 user [{"type":"toolResult","value":{"output":"Error: Unknown tool 'char_probe'","snapshot":{"duration":-1,"text":"Error: Unknown tool 'char_probe'","type":"text"},"status":"failed","success":false,"toolUseId":"g1"}}]
    REQUESTS p0
    req0: user{text}
    req1: user{text} assistant{text,use:g1} user{result:g1!}
    STATE canResume=false committed=2 session=0/0/0/0 snapshots=1 fallbackTrigger=0
    """#

    static let messageRebuilt = #"""
    UI
    [0] user content="hi"
    [1] assistant usage=0/0/0/0/0
        text "One."
        shellTool(command: "char_a") "Tool: char_a" status=failed(Error: Unknown tool 'char_a') id=a1
        text "Two."
        shellTool(command: "char_b") "Tool: char_b" status=failed(Error: Unknown tool 'char_b') id=a2 args={"n":2} <dur>
        text "Three."
    HISTORY
    [0] user [text("hi")]
    [1] assistant [text("One."), use(a1,char_a,{"n":1})] db=row0
    [2] user [result(a1,error,"Error: Unknown tool \'char_a\'")] db=row1
    [3] assistant [text("Two."), use(a2,char_b,{"n":2})] db=row2
    [4] user [result(a2,error,"Error: Unknown tool \'char_b\'")] db=row3
    [5] assistant [text("Three.")] db=row4
    ROWS
    row0 assistant [{"type":"text","value":"One."},{"type":"toolUse","value":{"input":"{\"n\":1}","name":"char_a","toolUseId":"a1"}}]
    row1 user [{"type":"toolResult","value":{"output":"Error: Unknown tool 'char_a'","snapshot":{"duration":-1,"text":"Error: Unknown tool 'char_a'","type":"text"},"status":"failed","success":false,"toolUseId":"a1"}}]
    row2 assistant [{"type":"text","value":"Two."},{"type":"toolUse","value":{"input":"{\"n\":2}","name":"char_b","toolUseId":"a2"}}]
    row3 user [{"type":"toolResult","value":{"output":"Error: Unknown tool 'char_b'","snapshot":{"duration":-1,"text":"Error: Unknown tool 'char_b'","type":"text"},"status":"failed","success":false,"toolUseId":"a2"}}]
    row4 assistant [{"type":"text","value":"Three."}] usage={"cacheCreationTokens":0,"cacheReadTokens":0,"inputTokens":0,"latestContextTokens":0,"outputTokens":0} model=entry0
    REQUESTS p0
    req0: user{text}
    req1: user{text} assistant{text,use:a1} user{result:a1!}
    req2: user{text} assistant{text,use:a1} user{result:a1!} assistant{text,use:a2} user{result:a2!}
    STATE canResume=false committed=5 session=0/0/0/0 snapshots=2 fallbackTrigger=0
    """#

    static let resume = #"""
    UI
    [0] user content="hi"
    [1] assistant usage=0/0/0/0/0
        text "Earlier."
        shellTool(command: "char_old") "old" status=success id=o1
        text "Picking up."
    HISTORY
    [0] user [text("hi")]
    [1] assistant [text("Earlier."), use(o1,char_old,{})]
    [2] user [result(o1,ok,"old")]
    [3] assistant [text("Picking up.")] db=row0
    ROWS
    row0 assistant [{"type":"text","value":"Picking up."}] usage={"cacheCreationTokens":0,"cacheReadTokens":0,"inputTokens":0,"latestContextTokens":0,"outputTokens":0} model=entry0
    REQUESTS p0
    req0: user{text} assistant{text,use:o1} user{result:o1}
    STATE canResume=false committed=3 session=0/0/0/0 snapshots=0 fallbackTrigger=0
    """#

    static let interruptedDropped = #"""
    UI
    [0] user content="hi"
    [1] assistant usage=0/0/0/0/0
        text "Clean."
    HISTORY
    [0] user [text("hi")]
    [1] assistant [text("Clean.")] db=row0
    ROWS
    row0 assistant [{"type":"text","value":"Clean."}] usage={"cacheCreationTokens":0,"cacheReadTokens":0,"inputTokens":0,"latestContextTokens":0,"outputTokens":0} model=entry0
    REQUESTS p0
    req0: user{text}
    STATE canResume=false committed=1 session=0/0/0/0 snapshots=0 fallbackTrigger=0
    """#
}
