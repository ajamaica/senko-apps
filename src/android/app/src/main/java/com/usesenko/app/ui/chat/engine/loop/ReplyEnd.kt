package com.usesenko.app.ui.chat.engine.loop

import com.usesenko.app.data.model.AgentContentPart
import com.usesenko.app.data.model.LLMMessage
import com.usesenko.app.data.model.LLMUsage
import com.usesenko.app.ui.chat.AssistantBlock

/**
 * Decisions at the end of an iteration that asked for no tools, which ends
 * the run: a reply cut off mid-stream, an empty reply and its hint, and the
 * one reminder sent when a reply after a tool result came back empty.
 */
internal object ReplyEnd {

    /** The FS1 reminder, appended to the last tool result. */
    const val EMPTY_AFTER_TOOL_REMINDER =
        "\n\n<system-reminder>The previous response was empty. A tool result was just provided and you MUST continue: " +
            "respond with the next tool call(s) if more work is needed, or a final text answer for the user. " +
            "Do not return an empty response.</system-reminder>"

    /** Share of the context window above which an empty reply is blamed on a full context. */
    private const val LARGE_CONTEXT_SHARE = 0.70

    private val CLEAN_FINISHES = setOf("stop", "end_turn")

    enum class EmptyHint { AFTER_TOOL, CONTEXT_LARGE, GENERIC }

    /** What the user can see of the run's reply. Thinking does not count. */
    fun hasVisibleContent(accumulatedText: String, blocks: List<AssistantBlock>): Boolean =
        accumulatedText.isNotBlank() || blocks.any { it.kind == "tool_use" || (it.kind == "text" && it.content.isNotBlank()) }

    /** The stream ended without a finish reason after showing something. */
    fun isCutOff(finishReason: String?, visible: Boolean): Boolean = finishReason == null && visible

    /** An empty reply that ended cleanly (or without a reason) gets a hint; other reasons show nothing. */
    fun isHintedEmpty(finishReason: String?, visible: Boolean): Boolean =
        !visible && (finishReason == null || finishReason in CLEAN_FINISHES)

    fun hint(reminderSent: Boolean, lastUsage: LLMUsage?, contextWindow: Int?): EmptyHint {
        if (reminderSent) return EmptyHint.AFTER_TOOL
        val latest = lastUsage?.latestContextTokens ?: 0
        if (latest > 0 && contextWindow != null && contextWindow > 0 && latest > contextWindow * LARGE_CONTEXT_SHARE) return EmptyHint.CONTEXT_LARGE
        return EmptyHint.GENERIC
    }

    /**
     * Applies the FS1 reminder to [history], whose last entry is the empty
     * reply: when the entry before it holds only tool results, the empty
     * entry goes and the reminder joins that entry's last result. False, and
     * [history] untouched, otherwise.
     */
    fun remindAfterToolResult(history: MutableList<LLMMessage>): Boolean {
        if (history.size < 2) return false
        val target = history[history.size - 2]
        val parts = target.contentParts
        if (parts.isEmpty() || !parts.all { it is AgentContentPart.ToolResult }) return false
        history.removeAt(history.lastIndex)
        val last = parts.lastIndex
        val reminded = parts.toMutableList()
        val result = reminded[last] as AgentContentPart.ToolResult
        reminded[last] = result.copy(content = result.content + EMPTY_AFTER_TOOL_REMINDER)
        history[history.lastIndex] = target.copy(contentParts = reminded)
        return true
    }
}
