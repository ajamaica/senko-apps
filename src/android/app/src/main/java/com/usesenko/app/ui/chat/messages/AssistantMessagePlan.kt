package com.usesenko.app.ui.chat.messages

import com.usesenko.app.data.model.ThinkingLevel
import com.usesenko.app.ui.chat.AssistantBlock
import com.usesenko.app.ui.chat.ChatMessage

/**
 * The rows of a whole assistant message rendered in one piece (the pre-flat-list
 * renderer, AssistantMessageView): blocks in stream order, then the typing
 * indicator, the legacy body and the error banner.
 */
internal sealed interface AssistantRow {
    /** [streaming] only while it is the message's last block of any kind. */
    data class Thinking(val block: AssistantBlock, val streaming: Boolean, val isLast: Boolean) : AssistantRow
    data class Info(val block: AssistantBlock) : AssistantRow
    /** Only the last text block is still streaming; earlier ones are frozen. */
    data class Text(val block: AssistantBlock, val streaming: Boolean) : AssistantRow
    data class Tool(val block: AssistantBlock) : AssistantRow
    data object Typing : AssistantRow
    /** Sessions saved before text blocks existed keep their reply in the message body. */
    data class Legacy(val content: String, val streaming: Boolean) : AssistantRow
    data class Error(val message: String) : AssistantRow
}

internal object AssistantMessagePlan {

    /** Thinking blocks show when the message's thinking level (default MEDIUM) is on. */
    fun rows(message: ChatMessage): List<AssistantRow> {
        val blocks = message.toolBlocks
        val lastId = blocks.lastOrNull()?.id
        val lastThinkingId = blocks.lastOrNull { it.kind == "thinking" }?.id
        val lastTextIndex = blocks.indexOfLast { it.kind == "text" }
        val thinkingShown = (message.thinkingLevel ?: ThinkingLevel.MEDIUM).isEnabled
        val rows = ArrayList<AssistantRow>(blocks.size + 3)
        blocks.forEachIndexed { index, block ->
            when (block.kind) {
                "thinking" -> if (thinkingShown) {
                    rows += AssistantRow.Thinking(block, block.id == lastId && message.isStreaming, block.id == lastThinkingId)
                }
                "info" -> rows += AssistantRow.Info(block)
                "text" -> if (block.content.isNotEmpty()) {
                    rows += AssistantRow.Text(block, message.isStreaming && index == lastTextIndex)
                }
                else -> rows += AssistantRow.Tool(block)
            }
        }
        if (message.isStreaming && message.content.isEmpty() && blocks.all { it.kind == "info" }) rows += AssistantRow.Typing
        if (lastTextIndex < 0 && message.content.isNotEmpty()) rows += AssistantRow.Legacy(message.content, message.isStreaming)
        message.error?.let { rows += AssistantRow.Error(it) }
        return rows
    }

    /** The calls the pill's detail sheet pages through: every tool_use block. */
    fun toolCalls(message: ChatMessage): List<AssistantBlock> = message.toolBlocks.filter { it.kind == "tool_use" }
}
