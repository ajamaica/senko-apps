package com.usesenko.app.agent

import com.usesenko.app.agent.InterruptedTailShape.ASSISTANT_TOOL_USE
import com.usesenko.app.agent.InterruptedTailShape.CONTINUE_REMINDER
import com.usesenko.app.agent.InterruptedTailShape.NONE
import com.usesenko.app.agent.InterruptedTailShape.TOOL_RESULT_TAIL
import com.usesenko.app.agent.InterruptedTailShape.UNANSWERED_USER_TURN
import com.usesenko.app.data.model.AgentContentPart
import com.usesenko.app.data.model.LLMMessage
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class InterruptedTailDetectorTest {
    private fun user(vararg parts: AgentContentPart) = LLMMessage(LLMMessage.Role.USER, "", contentParts = parts.toList())
    private fun assistant(vararg parts: AgentContentPart) = LLMMessage(LLMMessage.Role.ASSISTANT, "", contentParts = parts.toList())
    private fun text(value: String) = AgentContentPart.Text(value)
    private fun result(id: String = "t1") = AgentContentPart.ToolResult(id = id, name = "shell_execute", content = "ok")
    private fun toolUse() = AgentContentPart.ToolUse("t1", "shell_execute", JSONObject())

    private fun expect(shape: InterruptedTailShape, message: LLMMessage?) =
        assertEquals(message.toString(), shape, InterruptedTailDetector.classify(message))

    @Test
    fun userTextWaitingForAnAnswer() {
        expect(UNANSWERED_USER_TURN, user(text("what is 2+2?")))
        expect(UNANSWERED_USER_TURN, user(text("look at this"), text("and this")))
        expect(UNANSWERED_USER_TURN, user(result(), text("also, explain why")))
    }

    @Test
    fun toolResultsAtTheEnd() {
        expect(TOOL_RESULT_TAIL, user(result("a"), result("b")))
        expect(TOOL_RESULT_TAIL, user(result()))
    }

    @Test
    fun continueReminder() {
        val reminder = "<system-reminder>${InterruptedTailDetector.CONTINUE_REMINDER_MARKER} but now wants to continue.</system-reminder>"
        expect(CONTINUE_REMINDER, user(text(reminder)))
    }

    @Test
    fun assistantStoppedAtAToolCall() {
        expect(ASSISTANT_TOOL_USE, assistant(text("running…"), toolUse()))
    }

    @Test
    fun finishedOrEmptyHistoryIsNotInterrupted() {
        listOf(user(), assistant(text("4")), null).forEach { message ->
            expect(NONE, message)
            assertFalse(InterruptedTailDetector.isInterrupted(message))
        }
    }

    @Test
    fun isInterruptedAgreesWithClassify() {
        listOf(
            user(text("hi")) to true,
            user(result()) to true,
            assistant(toolUse()) to true,
            assistant(text("done")) to false,
        ).forEach { (message, interrupted) ->
            assertEquals(message.toString(), interrupted, InterruptedTailDetector.isInterrupted(message))
            assertEquals(message.toString(), interrupted, InterruptedTailDetector.classify(message) != NONE)
        }
    }
}
