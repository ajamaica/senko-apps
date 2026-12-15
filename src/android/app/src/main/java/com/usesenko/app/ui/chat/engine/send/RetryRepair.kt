package com.usesenko.app.ui.chat.engine.send

import com.usesenko.app.data.model.AgentContentPart
import com.usesenko.app.data.model.LLMMessage
import com.usesenko.app.ui.chat.AssistantBlock
import com.usesenko.app.ui.chat.ToolBlockStatus

/** How Retry puts a failed turn back into a state the model can answer again. */
internal object RetryRepair {

    /** The failed bubble's blocks without the calls that never got a result. */
    fun finishedBlocks(blocks: List<AssistantBlock>, inFlight: Set<ToolBlockStatus>): List<AssistantBlock> =
        blocks.filterNot { it.toolStatus in inFlight }

    /**
     * Drops a trailing assistant entry, then tool results whose call is no
     * longer in [history]; a user entry left with no parts goes too. Returns
     * true when a trailing assistant entry was dropped.
     */
    fun repairHistory(history: MutableList<LLMMessage>): Boolean {
        val droppedReply = history.lastOrNull()?.role == LLMMessage.Role.ASSISTANT
        if (droppedReply) history.removeAt(history.lastIndex)

        val callIds = history.flatMapTo(HashSet()) { entry ->
            entry.contentParts.filterIsInstance<AgentContentPart.ToolUse>().map { it.id }
        }
        for (i in history.indices.reversed()) {
            val entry = history[i]
            if (entry.role != LLMMessage.Role.USER || entry.contentParts.isEmpty()) continue
            val kept = entry.contentParts.filterNot { it is AgentContentPart.ToolResult && it.id !in callIds }
            when {
                kept.size == entry.contentParts.size -> Unit
                kept.isEmpty() -> history.removeAt(i)
                else -> history[i] = entry.copy(contentParts = kept)
            }
        }
        return droppedReply
    }
}
