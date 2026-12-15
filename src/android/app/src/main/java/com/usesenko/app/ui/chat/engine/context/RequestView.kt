package com.usesenko.app.ui.chat.engine.context

import com.usesenko.app.data.ContextPolicy
import com.usesenko.app.data.db.CompactMarkerEntity
import com.usesenko.app.data.model.AgentContentPart
import com.usesenko.app.data.model.LLMMessage
import com.usesenko.app.logging.AppLogger
import com.usesenko.app.ui.chat.ChatViewModel
import com.usesenko.app.ui.chat.compactSummaryWrappedText
import com.usesenko.app.ui.chat.core.CompactLead

/**
 * What a request carries under a compact marker. The model history keeps
 * every turn; a request swaps the compacted part for its summary.
 *
 * - Version 2 markers name the last entry the summary covers (the anchor).
 *   The request is the lead (the latest turns up to the anchor, within a
 *   token budget, without large tool results), then everything after the
 *   anchor with the summary in its first user message.
 * - Version 1 markers name the first entry kept, or only the last entry
 *   folded; the request is the summary followed by the kept entries.
 *
 * A marker without a summary changes nothing. [window] is read only when a
 * version 2 marker needs the lead's budget.
 */
internal object RequestView {

    /** Tool results longer than this are left out of the lead, with every call and result sharing their id. */
    const val LARGE_RESULT_CHARS = 1_000

    private const val MAX_LEAD_MESSAGES = 100

    /** The lead's token budget for [window]; no limit when the window is unknown. */
    fun leadBudget(window: Int?): Int =
        if (window == null || window <= 0) Int.MAX_VALUE else ContextPolicy.leadTokenBudget(window)

    /** The request history under [marker] and [summary], before the outgoing pairing repair. Always a new list. */
    fun build(
        history: List<LLMMessage>,
        marker: CompactMarkerEntity?,
        summary: String?,
        window: () -> Int?,
        imageTokens: (ByteArray) -> Int,
    ): List<LLMMessage> {
        if (marker == null || summary.isNullOrBlank()) return history.toList()
        val head = LLMMessage(role = LLMMessage.Role.USER, content = compactSummaryWrappedText(summary, false))
        return when (val cut = MarkerCut.of(history, marker)) {
            is MarkerCut.AfterAnchor -> underAnchor(history, cut.anchor, summary, window, imageTokens)
            is MarkerCut.FromKept -> listOf(head) + history.subList(cut.from, history.size)
            is MarkerCut.AfterFolded -> listOf(head) + history.subList(cut.folded + 1, history.size)
            is MarkerCut.Unresolved -> {
                AppLogger.warning(ChatViewModel.TAG, "[Compact] marker ${marker.id} (v${marker.version}): ${cut.id} not in history, sending it whole")
                history.toList()
            }
        }
    }

    /** The request when [anchor] is the last entry the [summary] covers (version 2). */
    fun underAnchor(
        history: List<LLMMessage>,
        anchor: Int,
        summary: String,
        window: () -> Int?,
        imageTokens: (ByteArray) -> Int,
    ): List<LLMMessage> {
        val plan = leadPlan(history, anchor, window, imageTokens)
        val after = history.subList(anchor + 1, history.size).toList()
        return lead(history, anchor, plan) + CompactLead.withSummary(after) { continuing -> compactSummaryWrappedText(summary, continuing) }
    }

    /**
     * Whether the offloader may touch a part: only what a request under the
     * marker carries counts, and under a version 2 marker no result or call
     * with the id of a large result up to the anchor, wherever it is carried.
     */
    fun offloadable(
        history: List<LLMMessage>,
        marker: CompactMarkerEntity?,
        summary: String?,
        window: () -> Int?,
        imageTokens: (ByteArray) -> Int,
    ): (Int, AgentContentPart) -> Boolean {
        val everything = { _: Int, _: AgentContentPart -> true }
        if (marker == null || summary.isNullOrBlank()) return everything
        return when (val cut = MarkerCut.of(history, marker)) {
            is MarkerCut.AfterAnchor -> carriedUnderAnchor(history, cut.anchor, window, imageTokens)
            is MarkerCut.FromKept -> { index, _ -> index >= cut.from }
            is MarkerCut.AfterFolded -> { index, _ -> index > cut.folded }
            is MarkerCut.Unresolved -> everything
        }
    }

    private fun carriedUnderAnchor(
        history: List<LLMMessage>,
        anchor: Int,
        window: () -> Int?,
        imageTokens: (ByteArray) -> Int,
    ): (Int, AgentContentPart) -> Boolean {
        val leftOut = largeResultIds(history.subList(0, anchor + 1))
        val plan = leadPlan(history, anchor, window, imageTokens, leftOut)
        return { index, part -> (index > anchor || CompactLead.carries(plan, index)) && toolId(part) !in leftOut }
    }

    /** [largeUpToAnchor]: the large-result ids of entries 0..anchor when the caller has them already; collected here only when the budget needs them. */
    private fun leadPlan(
        history: List<LLMMessage>,
        anchor: Int,
        window: () -> Int?,
        imageTokens: (ByteArray) -> Int,
        largeUpToAnchor: Set<String>? = null,
    ): CompactLead.Plan {
        val budget = leadBudget(window())
        val large = if (budget == Int.MAX_VALUE) emptySet() else largeUpToAnchor ?: largeResultIds(history.subList(0, anchor + 1))
        return CompactLead.plan(
            history, anchor,
            maxUserTextTurns = ChatViewModel.COMPACT_KEEP_RECENT_USER_TURNS,
            maxMessages = MAX_LEAD_MESSAGES,
            tokenBudget = budget,
        ) { index ->
            if (budget == Int.MAX_VALUE) 0 else withoutIds(history[index], large)?.let { HistoryTokens.estimate(listOf(it), imageTokens) } ?: 0
        }
    }

    /** The pinned request (cut when the plan says so), then the plan's range to the anchor, large-result pairs removed. */
    private fun lead(history: List<LLMMessage>, anchor: Int, plan: CompactLead.Plan): List<LLMMessage> {
        val picked = ArrayList<LLMMessage>()
        plan.pinned?.let { pinned ->
            val request = history[pinned]
            picked += plan.pinnedCharacterLimit?.let { CompactLead.cuttingText(request, it) } ?: request
        }
        for (index in plan.start..anchor) picked += history[index]
        val large = largeResultIds(picked)
        return picked.mapNotNull { withoutIds(it, large) }.dropWhile { it.role != LLMMessage.Role.USER }
    }

    /** Ids of the tool results in [messages] longer than [LARGE_RESULT_CHARS]. */
    private fun largeResultIds(messages: List<LLMMessage>): Set<String> = messages.flatMapTo(HashSet()) { message ->
        message.contentParts.filterIsInstance<AgentContentPart.ToolResult>()
            .filter { it.content.length > LARGE_RESULT_CHARS }
            .map { it.id }
    }

    private fun toolId(part: AgentContentPart): String? = when (part) {
        is AgentContentPart.ToolResult -> part.id
        is AgentContentPart.ToolUse -> part.id
        else -> null
    }

    /** [message] without the results and calls whose id is in [ids]; null when that empties a message that had parts. */
    private fun withoutIds(message: LLMMessage, ids: Set<String>): LLMMessage? {
        if (message.contentParts.isEmpty() || ids.isEmpty()) return message
        val kept = message.contentParts.filterNot { part -> toolId(part)?.let { it in ids } == true }
        return when {
            kept.isEmpty() -> null
            kept.size == message.contentParts.size -> message
            else -> message.copy(contentParts = kept)
        }
    }
}
