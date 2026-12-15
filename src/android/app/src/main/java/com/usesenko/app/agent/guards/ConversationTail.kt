package com.usesenko.app.agent

import com.usesenko.app.data.model.AgentContentPart
import com.usesenko.app.data.model.LLMMessage

enum class InterruptedTailShape { TOOL_RESULT_TAIL, ASSISTANT_TOOL_USE, CONTINUE_REMINDER, UNANSWERED_USER_TURN, NONE }
object InterruptedTailDetector {
    const val CONTINUE_REMINDER_MARKER = "The user stopped the previous response"
    fun classify(lastEntry: LLMMessage?): InterruptedTailShape {
        if (lastEntry == null) return InterruptedTailShape.NONE
        val parts = lastEntry.contentParts
        if (lastEntry.role == LLMMessage.Role.ASSISTANT) {
            return if (parts.any { it is AgentContentPart.ToolUse }) InterruptedTailShape.ASSISTANT_TOOL_USE else InterruptedTailShape.NONE
        }
        if (parts.isEmpty()) return InterruptedTailShape.NONE
        if (parts.all { it is AgentContentPart.ToolResult }) return InterruptedTailShape.TOOL_RESULT_TAIL
        val only = parts.singleOrNull()
        if (only is AgentContentPart.Text && only.text.contains(CONTINUE_REMINDER_MARKER)) return InterruptedTailShape.CONTINUE_REMINDER
        return InterruptedTailShape.UNANSWERED_USER_TURN
    }
    fun isInterrupted(lastEntry: LLMMessage?): Boolean = classify(lastEntry) != InterruptedTailShape.NONE
}
