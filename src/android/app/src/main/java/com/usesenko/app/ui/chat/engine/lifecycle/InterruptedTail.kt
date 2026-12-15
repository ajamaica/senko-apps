package com.usesenko.app.ui.chat.engine.lifecycle

import com.usesenko.app.data.model.AgentContentPart
import com.usesenko.app.data.model.LLMMessage

/**
 * Whether a chat's stored history ends in the middle of a turn, so the
 * opened chat can offer Resume. Only an assistant reply without tool calls
 * counts as a finished turn.
 */
internal object InterruptedTail {

    /** Text the stop reminder row carries (matched case-sensitively). */
    const val STOP_REMINDER = "The user stopped the previous response"

    enum class Shape(val label: String) {
        TOOL_RESULTS("tool results without a reply"),
        TOOL_CALL("assistant turn with a tool call"),
        STOP_REMINDER("stop reminder"),
        UNANSWERED_USER("user turn without a reply"),
    }

    /** The kind of cut-off turn [last] is, or null when it is a finished reply. */
    fun shapeOf(last: LLMMessage): Shape? {
        val parts = last.contentParts
        return when (last.role) {
            LLMMessage.Role.ASSISTANT ->
                if (parts.any { it is AgentContentPart.ToolUse }) Shape.TOOL_CALL else null
            LLMMessage.Role.USER -> when {
                parts.isNotEmpty() && parts.all { it is AgentContentPart.ToolResult } -> Shape.TOOL_RESULTS
                isStopReminder(parts) -> Shape.STOP_REMINDER
                else -> Shape.UNANSWERED_USER
            }
        }
    }

    private fun isStopReminder(parts: List<AgentContentPart>): Boolean {
        val only = parts.singleOrNull() as? AgentContentPart.Text ?: return false
        return STOP_REMINDER in only.text
    }
}
