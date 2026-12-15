package com.usesenko.app.ui.chat.core

import com.usesenko.app.data.model.AgentContentPart
import com.usesenko.app.data.model.LLMMessage

/**
 * The messages up to a compact marker's anchor that go out verbatim ahead of
 * the summary. Mirrors iOS `CompactionMath.planLead`.
 */
internal object CompactLead {

    /**
     * @property pinned the latest request, kept on its own ahead of a gap,
     *   when its turn does not fit whole; null when the lead is one unbroken range.
     * @property pinnedCharacterLimit characters the pinned request's text is cut to; null to keep it whole.
     * @property start first index of the unbroken part, which runs to the anchor; anchor + 1 when there is none.
     * @property stopReason "userTextTargetMet", "reachedStart", "messageCapWouldExceed",
     *   "tokenBudgetWouldExceed", "invalidAnchor" or "noRoundStart"; a cut latest turn appends "+latestTurnCut".
     */
    data class Plan(val pinned: Int?, val pinnedCharacterLimit: Int?, val start: Int, val stopReason: String)

    /**
     * A user message that starts a round: it carries no tool result. A
     * tool-result row is the second half of an assistant call, so a lead
     * starting there would keep the result and drop its call, which
     * OpenAI-compatible APIs reject with a 400 on every retry
     * [T-android-compact-orphan-toolcall].
     */
    fun isRoundStart(message: LLMMessage): Boolean =
        message.role == LLMMessage.Role.USER && message.contentParts.none { it is AgentContentPart.ToolResult }

    /** A user message the user typed: it has text. */
    fun isUserText(message: LLMMessage): Boolean =
        message.role == LLMMessage.Role.USER &&
            (message.content.isNotBlank() || message.contentParts.any { it is AgentContentPart.Text && it.text.isNotBlank() })

    /**
     * A user message that asks for something new: text the user typed (or an
     * attachment), not a tool result and not a reminder the app wrote
     * (`<system-reminder>`, a browser-takeover note). After a compaction, one
     * of these means the summary is background for it; without one the run
     * that compacted is still going. Mirrors iOS `CompactionMath.isNewUserRequest`.
     */
    fun isNewUserRequest(message: LLMMessage): Boolean {
        if (message.role != LLMMessage.Role.USER) return false
        fun written(text: String): Boolean? = text.trim().let {
            if (it.isEmpty()) null else !(it.startsWith("<system-reminder>") || it.startsWith("[Browser takeover]"))
        }
        if (message.contentParts.isEmpty()) return written(message.content) == true
        var typed = false
        var injected = false
        var attachment = false
        for (part in message.contentParts) {
            when (part) {
                is AgentContentPart.Text -> when (written(part.text)) { true -> typed = true; false -> injected = true; null -> Unit }
                is AgentContentPart.ImageData -> attachment = true
                else -> Unit
            }
        }
        return typed || (attachment && !injected)
    }

    /**
     * [postAnchor] (the messages after a compact marker's anchor) with the
     * wrapped summary in its first user message, or appended as a user
     * message of its own when there is none. [wrapped] gives the envelope
     * text, framed as work in progress when `continuing`.
     *
     * The summary goes in as a content part whenever the message has parts:
     * the provider encoders send the parts and ignore `content` then. After
     * tool results rather than before them — Anthropic wants a turn's
     * results first — and ahead of anything else.
     *
     * It is background only once the user has said something new after the
     * anchor. Until then the run that compacted is still going: with no user
     * message at all the summary ends the request, and after that run's next
     * tool round it rides in the round's results, in both cases framed as
     * work in progress. Framed as background there, the model was told not
     * to resume the old plan one round after being told to carry on.
     */
    fun withSummary(postAnchor: List<LLMMessage>, wrapped: (continuing: Boolean) -> String): List<LLMMessage> {
        val firstUser = postAnchor.indexOfFirst { it.role == LLMMessage.Role.USER }
        if (firstUser < 0) return postAnchor + LLMMessage(role = LLMMessage.Role.USER, content = wrapped(true))
        val text = wrapped(postAnchor.none(::isNewUserRequest))
        val target = postAnchor[firstUser]
        val parts = when {
            target.contentParts.isEmpty() -> target.contentParts
            target.contentParts.any { it is AgentContentPart.ToolResult } -> target.contentParts + AgentContentPart.Text(text)
            else -> listOf(AgentContentPart.Text(text)) + target.contentParts
        }
        return postAnchor.toMutableList().also {
            it[firstUser] = target.copy(content = text + "\n\n" + target.content, contentParts = parts)
        }
    }

    /**
     * Chooses the lead under three limits: [maxUserTextTurns] user turns,
     * [maxMessages] messages and [tokenBudget] tokens ([cost] prices a
     * message as it would be sent).
     *
     * Whole turns are taken newest first while they fit. When even the latest
     * turn does not fit — a long run of tool rounds, or one huge pasted
     * message — its request is still kept, cut to half the budget if need be,
     * followed by as many of the turn's newest messages as the rest allows,
     * starting on an assistant message so no result is kept without its
     * call. Counting turns and messages alone kept such a run whole (a
     * compaction then relieved almost nothing) or, past the message cap,
     * dropped the user's request from the context altogether.
     */
    fun plan(
        history: List<LLMMessage>,
        anchorIdx: Int,
        maxUserTextTurns: Int,
        maxMessages: Int,
        tokenBudget: Int,
        cost: (Int) -> Int,
    ): Plan {
        if (anchorIdx !in history.indices) return Plan(null, null, anchorIdx + 1, "invalidAnchor")
        // Round starts, newest first, back to the nth user-text one.
        val starts = mutableListOf<Int>()
        var turns = 0
        for (index in anchorIdx downTo 0) {
            if (!isRoundStart(history[index])) continue
            starts.add(index)
            if (isUserText(history[index])) turns++
            if (turns >= maxUserTextTurns) break
        }
        val latest = starts.firstOrNull() ?: return Plan(null, null, anchorIdx + 1, "noRoundStart")

        var start = anchorIdx + 1
        var spent = 0
        var reason = if (turns >= maxUserTextTurns) "userTextTargetMet" else "reachedStart"
        for (turnStart in starts) {
            if (anchorIdx - turnStart + 1 > maxMessages) {
                reason = "messageCapWouldExceed"
                break
            }
            val turnCost = (turnStart until start).sumOf { cost(it) }
            if (turnCost > tokenBudget - spent) {
                reason = "tokenBudgetWouldExceed"
                break
            }
            spent += turnCost
            start = turnStart
        }
        if (start <= anchorIdx) return Plan(null, null, start, reason)

        // The latest turn alone is too much: its request, then its newest messages.
        val half = tokenBudget / 2
        val requestCost = cost(latest)
        val remaining = tokenBudget - minOf(requestCost, half)
        var tail = anchorIdx + 1
        var tailCost = 0
        for (index in anchorIdx downTo latest + 1) {
            // One of the messages is the pinned request.
            if (anchorIdx - index + 2 > maxMessages) break
            tailCost += cost(index)
            if (tailCost > remaining) break
            if (history[index].role == LLMMessage.Role.ASSISTANT) tail = index
        }
        return Plan(latest, if (requestCost > half) (half * 3.5).toInt() else null, tail, "$reason+latestTurnCut")
    }

    /** Whether a request under [plan] carries the history entry at [index]: the pinned request, or anything from the lead's start on. */
    fun carries(plan: Plan, index: Int): Boolean = index == plan.pinned || index >= plan.start

    /**
     * [text] cut to its first two thirds and last third of [limit]
     * characters, with a note between saying how much is missing; unchanged
     * when it fits. What a pinned request over half the lead budget is sent
     * as; the summary covers the rest. Same text as iOS.
     */
    fun cutText(text: String, limit: Int): String {
        if (limit <= 0 || text.length <= limit) return text
        val head = limit * 2 / 3
        val tail = limit - head
        return text.take(head) +
            "\n[… ${text.length - limit} characters of this message left out to save context; the summary covers them …]\n" +
            text.takeLast(tail)
    }

    /** [message] with its text ([LLMMessage.content] and every text part) cut by [cutText]. */
    fun cuttingText(message: LLMMessage, limit: Int): LLMMessage = message.copy(
        content = cutText(message.content, limit),
        contentParts = message.contentParts.map { if (it is AgentContentPart.Text) it.copy(text = cutText(it.text, limit)) else it },
    )
}
