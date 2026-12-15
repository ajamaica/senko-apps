package com.usesenko.app.ui.chat.core

import com.usesenko.app.data.ContextPolicy
import com.usesenko.app.data.model.AgentContentPart
import com.usesenko.app.data.model.LLMMessage
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** The lead kept ahead of a compact summary; the same cases as iOS `CompactionMathTests` (planLead). */
class CompactLeadTest {

    private fun user(text: String) = LLMMessage(LLMMessage.Role.USER, text)
    private fun assistant(text: String) = LLMMessage(LLMMessage.Role.ASSISTANT, text)
    private fun toolResult(id: String) = LLMMessage(
        LLMMessage.Role.USER, "",
        contentParts = listOf(AgentContentPart.ToolResult(id = id, name = "t", content = "ok", isError = false)),
    )

    private fun plan(
        history: List<LLMMessage>,
        anchor: Int,
        turns: Int = 3,
        cap: Int = 100,
        budget: Int = Int.MAX_VALUE,
        cost: (Int) -> Int = { 10 },
    ) = CompactLead.plan(history, anchor, turns, cap, budget, cost)

    @Test
    fun `within every limit the lead is the last three user turns`() {
        val history = listOf(user("1"), assistant("a"), user("2"), assistant("b"), user("3"), assistant("c"), user("4"), assistant("d"))
        assertEquals(CompactLead.Plan(null, null, 2, "userTextTargetMet"), plan(history, 7))
        assertEquals(CompactLead.Plan(null, null, 0, "reachedStart"), plan(history.take(4), 3))
        val capped = listOf(user("1"), assistant("a"), assistant("b"), user("2"), assistant("c"))
        assertEquals(CompactLead.Plan(null, null, 3, "messageCapWouldExceed"), plan(capped, 4, cap = 3))
        assertEquals("invalidAnchor", plan(listOf(user("1")), 5).stopReason)
        assertEquals(CompactLead.Plan(null, null, 1, "noRoundStart"), plan(listOf(assistant("a")), 0))
    }

    @Test
    fun `older turns over the token budget stay out`() {
        val history = listOf(user("1"), assistant("a"), user("2"), assistant("b"), user("3"), assistant("c"))
        // Each message costs 10: two turns (40) fit a budget of 45, three (60) do not.
        assertEquals(CompactLead.Plan(null, null, 2, "tokenBudgetWouldExceed"), plan(history, 5, budget = 45))
    }

    @Test
    fun `a long run keeps the request and its newest rounds`() {
        val history = mutableListOf(user("old"), assistant("answer"), user("do the work"))
        repeat(6) { history += listOf(assistant("call $it"), toolResult("t$it")) }
        // 13 messages in the turn at 10 each; a budget of 60 leaves 50 after the request: five messages, cut back to an assistant start.
        val lead = plan(history, history.lastIndex, budget = 60)
        assertEquals(2, lead.pinned)
        assertNull(lead.pinnedCharacterLimit)
        assertEquals(history.size - 4, lead.start)
        assertEquals(LLMMessage.Role.ASSISTANT, history[lead.start].role)
        assertEquals("tokenBudgetWouldExceed+latestTurnCut", lead.stopReason)
    }

    @Test
    fun `past the message cap the request is kept too`() {
        val history = mutableListOf(user("do the work"))
        repeat(10) { history += listOf(assistant("call $it"), toolResult("t$it")) }
        val lead = plan(history, 20, cap = 6)
        assertEquals(0, lead.pinned)
        assertEquals(17, lead.start)
        assertEquals("messageCapWouldExceed+latestTurnCut", lead.stopReason)
    }

    @Test
    fun `a huge request is cut to half the budget`() {
        val history = listOf(user("pasted"), assistant("answer"))
        assertEquals(
            CompactLead.Plan(0, 1_750, 1, "tokenBudgetWouldExceed+latestTurnCut"),
            plan(history, 1, budget = 1_000) { if (it == 0) 50_000 else 10 },
        )
        val cut = CompactLead.cutText("a".repeat(3_000) + "END", 1_750)
        assertTrue(cut.startsWith("a".repeat(1_166) + "\n[… 1253 characters of this message left out"))
        assertTrue(cut.endsWith("END"))
        assertEquals("short", CompactLead.cutText("short", 1_750))
        val message = LLMMessage(
            LLMMessage.Role.USER, "x".repeat(40),
            contentParts = listOf(AgentContentPart.Text("y".repeat(40))),
        )
        val cutMessage = CompactLead.cuttingText(message, 9)
        assertTrue(cutMessage.content.startsWith("xxxxxx\n[… 31 characters"))
        assertTrue((cutMessage.contentParts.single() as AgentContentPart.Text).text.endsWith("yyy"))
    }

    @Test
    fun `a tool result row never starts a round`() {
        val history = listOf(user("1"), assistant("call"), toolResult("t"), assistant("done"))
        assertEquals(CompactLead.Plan(null, null, 0, "reachedStart"), plan(history, 3))
    }

    /** What the offloader may touch: the pinned request and everything from the lead's start, not the gap between. */
    @Test
    fun `a request carries the pinned request and everything from the lead's start`() {
        val plan = CompactLead.Plan(pinned = 2, pinnedCharacterLimit = null, start = 11, stopReason = "tokenBudgetWouldExceed+latestTurnCut")
        assertEquals(listOf(2, 11, 12, 13, 14), (0..14).filter { CompactLead.carries(plan, it) })
        assertEquals(listOf(3, 4), (0..4).filter { CompactLead.carries(CompactLead.Plan(null, null, 3, "userTextTargetMet"), it) })
    }

    @Test
    fun `the lead budget follows the window`() {
        assertEquals(2_000, ContextPolicy.leadTokenBudget(16_000))
        assertEquals(8_192, ContextPolicy.leadTokenBudget(65_536))
        assertEquals(16_000, ContextPolicy.leadTokenBudget(128_000))
        assertEquals(24_000, ContextPolicy.leadTokenBudget(1_000_000))
    }

    private fun toolCall(id: String) = LLMMessage(
        LLMMessage.Role.ASSISTANT, "",
        contentParts = listOf(AgentContentPart.ToolUse(id = id, name = "t", input = org.json.JSONObject())),
    )
    private fun typed(text: String) = LLMMessage(LLMMessage.Role.USER, text, contentParts = listOf(AgentContentPart.Text(text)))
    private val wrapped = { continuing: Boolean -> if (continuing) "S+continue" else "S" }
    private fun texts(message: LLMMessage) = message.contentParts.map { (it as? AgentContentPart.Text)?.text ?: "result" }

    /** A message with content parts is sent as its parts: the summary must be one of them, not only in `content`. */
    @Test
    fun `the summary goes into the next user message as a part`() {
        val sent = CompactLead.withSummary(listOf(assistant("a"), typed("next"), assistant("b"))) { wrapped(it) }
        assertEquals(3, sent.size)
        assertEquals(listOf("S", "next"), texts(sent[1]))
        assertEquals("S\n\nnext", sent[1].content)
        // A message without parts is sent as its content.
        val plain = CompactLead.withSummary(listOf(user("next"))) { wrapped(it) }
        assertEquals("S\n\nnext", plain[0].content)
        assertTrue(plain[0].contentParts.isEmpty())
    }

    @Test
    fun `a run going on past its compaction keeps the summary framed as work in progress`() {
        // Nothing after the anchor yet: the summary ends the request.
        val bare = CompactLead.withSummary(emptyList()) { wrapped(it) }
        assertEquals(listOf("S+continue"), bare.map { it.content })
        // After the run's next tool round it rides in the results, after them.
        val round = CompactLead.withSummary(listOf(toolCall("1"), toolResult("1"), toolCall("2"), toolResult("2"))) { wrapped(it) }
        assertEquals(listOf("result", "S+continue"), texts(round[1]))
        assertEquals(listOf("result"), texts(round[3]))
        // A resume reminder is the app's, not a new request.
        val resumed = CompactLead.withSummary(listOf(toolCall("1"), toolResult("1"), typed("<system-reminder>go on</system-reminder>"))) { wrapped(it) }
        assertEquals(listOf("result", "S+continue"), texts(resumed[1]))
        // Once the user says something new, the summary is background.
        val asked = CompactLead.withSummary(listOf(toolCall("1"), toolResult("1"), assistant("done"), typed("now this"))) { wrapped(it) }
        assertEquals(listOf("result", "S"), texts(asked[1]))
        assertEquals(listOf("now this"), texts(asked[3]))
    }

    @Test
    fun `only what the user typed or attached is a new request`() {
        assertTrue(CompactLead.isNewUserRequest(user("hi")))
        assertTrue(CompactLead.isNewUserRequest(typed("hi")))
        assertTrue(!CompactLead.isNewUserRequest(toolResult("1")))
        assertTrue(!CompactLead.isNewUserRequest(typed("  <system-reminder>x</system-reminder>")))
        assertTrue(!CompactLead.isNewUserRequest(user("[Browser takeover] done")))
        assertTrue(!CompactLead.isNewUserRequest(assistant("hi")))
        assertTrue(!CompactLead.isNewUserRequest(user("  ")))
    }
}
