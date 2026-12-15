package com.usesenko.app.ui.chat.engine.send

import com.usesenko.app.ui.chat.AssistantBlock
import com.usesenko.app.ui.chat.ChatMessage
import com.usesenko.app.ui.chat.ToolBlockStatus

/**
 * What Stop does with the reply it interrupted: the last assistant bubble,
 * and whether the model-facing history already ends on an assistant entry.
 * Pure; the view model applies the outcome.
 */
internal object StopCleanup {

    /** Model-facing note after a reply the user stopped (stored with it). */
    const val STOP_NOTE =
        "<system-reminder>The user stopped this response. Content may be incomplete.</system-reminder>"

    /** Model-facing note Resume adds when the stopped reply is already in history. */
    const val CONTINUE_NOTE =
        "<system-reminder>The user stopped the previous response but now wants to continue. Pick up exactly where you left off.</system-reminder>"

    /** Tool-call statuses that never got a result. */
    private val UNFINISHED = setOf(ToolBlockStatus.STREAMING, ToolBlockStatus.PENDING, ToolBlockStatus.RUNNING)

    sealed interface Outcome {
        /**
         * Tool calls were cut off. [blocks] is the bubble's block list with every
         * unfinished block cancelled; [cancelledCalls] are the `tool_use` ones among
         * them, in block order, which get a cancelled result row.
         */
        data class CancelToolCalls(val blocks: List<AssistantBlock>, val cancelledCalls: List<AssistantBlock>) : Outcome

        /** Nothing arrived yet: the empty bubble goes. */
        data object RemoveEmptyReply : Outcome

        /** Text arrived: [text] is committed to history and stored with the stop note. */
        data class CommitPartial(val text: String) : Outcome

        /** History already holds the reply: only offer Resume. */
        data object OfferResume : Outcome

        /** None of the above: leave the bubble as it is. */
        data object LeaveAsIs : Outcome
    }

    fun decide(reply: ChatMessage, historyEndsWithAssistant: Boolean): Outcome {
        var changedToolCall = false
        val flipped = reply.toolBlocks.map { block ->
            if (block.toolStatus in UNFINISHED) {
                if (block.kind == "tool_use") changedToolCall = true
                block.copy(toolStatus = ToolBlockStatus.CANCELLED)
            } else {
                block
            }
        }
        if (changedToolCall) {
            val cut = reply.toolBlocks.indices.filter { i ->
                reply.toolBlocks[i].kind == "tool_use" && reply.toolBlocks[i].toolStatus in UNFINISHED
            }.map { flipped[it] }
            return Outcome.CancelToolCalls(flipped, cut)
        }
        if (historyEndsWithAssistant) return Outcome.OfferResume
        val partial = partialText(reply)
        return when {
            partial.isNotEmpty() -> Outcome.CommitPartial(partial)
            reply.toolBlocks.none { it.kind == "tool_use" } -> Outcome.RemoveEmptyReply
            else -> Outcome.LeaveAsIs
        }
    }

    /** The bubble's text, then each text block's, one per line; empty pieces are left out. */
    fun partialText(reply: ChatMessage): String {
        val pieces = listOf(reply.content) + reply.toolBlocks.filter { it.kind == "text" }.map { it.content }
        return pieces.filter { it.isNotEmpty() }.joinToString("\n")
    }
}
