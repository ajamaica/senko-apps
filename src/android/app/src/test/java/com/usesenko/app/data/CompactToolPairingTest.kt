package com.usesenko.app.data

import com.usesenko.app.data.model.AgentContentPart
import com.usesenko.app.data.model.LLMMessage
import com.usesenko.app.ui.chat.core.CompactLead
import com.usesenko.app.ui.chat.engine.context.ToolPairing
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertSame
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * A compacted request must never carry a tool result without its call, or a call without a result
 * (except the calls still running at its end): providers reject either on every retry.
 */
class CompactToolPairingTest {
    private fun userText(text: String) = LLMMessage(role = LLMMessage.Role.USER, content = text)

    private fun calls(vararg ids: String) = LLMMessage(
        role = LLMMessage.Role.ASSISTANT, content = "",
        contentParts = ids.map { AgentContentPart.ToolUse(it, "shell_execute", JSONObject()) },
    )

    private fun results(vararg ids: String) = LLMMessage(
        role = LLMMessage.Role.USER, content = "",
        contentParts = ids.map { AgentContentPart.ToolResult(it, "shell_execute", "ok") },
    )

    private fun List<LLMMessage>.useIds() =
        flatMap { it.contentParts }.filterIsInstance<AgentContentPart.ToolUse>().map { it.id }.toSet()

    private fun List<LLMMessage>.resultIds() =
        flatMap { it.contentParts }.filterIsInstance<AgentContentPart.ToolResult>().map { it.id }.toSet()

    @Test fun onlyAPlainUserMessageStartsARound() {
        val request = userText("do the thing")
        assertTrue(CompactLead.isRoundStart(request))
        assertFalse(CompactLead.isRoundStart(calls("call_A")))
        assertFalse(CompactLead.isRoundStart(results("call_A")))
    }

    @Test fun aBalancedHistoryIsReturnedAsItIs() {
        val history = listOf(userText("hi"), calls("call_A"), results("call_A"), userText("thanks"))
        val repaired = ToolPairing.repairRequest(history)
        assertSame(history, repaired)
        assertEquals(history, repaired)
    }

    @Test fun aResultWhoseCallIsGoneIsDroppedAndTextIsKept() {
        val repaired = ToolPairing.repairRequest(listOf(results("call_M1ate3"), userText("continue")))
        assertTrue(repaired.useIds().isEmpty())
        assertTrue(repaired.resultIds().isEmpty())
        assertEquals(listOf("continue"), repaired.map { it.content })
    }

    @Test fun anUnansweredCallInTheMiddleGetsAnErrorPlaceholder() {
        val repaired = ToolPairing.repairRequest(listOf(calls("call_LOST"), userText("next question")))
        assertEquals(setOf("call_LOST"), repaired.useIds())
        assertEquals(setOf("call_LOST"), repaired.resultIds())
        val placeholder = repaired.flatMap { it.contentParts }.filterIsInstance<AgentContentPart.ToolResult>().single()
        assertTrue(placeholder.isError)
        assertEquals(ToolPairing.PLACEHOLDER_RESULT, placeholder.content)
    }

    @Test fun callsAtTheEndAreStillRunningAndGetNoPlaceholder() {
        val history = listOf(userText("run it"), calls("call_INFLIGHT"))
        val repaired = ToolPairing.repairRequest(history)
        assertEquals(history, repaired)
        assertTrue(repaired.resultIds().isEmpty())
    }

    @Test fun onlyTheTrailingCallsAreExempt() {
        val repaired = ToolPairing.repairRequest(listOf(calls("call_OLD"), userText("meanwhile"), calls("call_INFLIGHT")))
        assertTrue(repaired.useIds().containsAll(listOf("call_OLD", "call_INFLIGHT")))
        assertEquals(setOf("call_OLD"), repaired.resultIds())
    }
}
