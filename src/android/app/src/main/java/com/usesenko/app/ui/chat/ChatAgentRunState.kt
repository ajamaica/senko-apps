package com.usesenko.app.ui.chat

import com.usesenko.app.agent.AgentRunJournal
import com.usesenko.app.data.model.FallbackStrategy
import com.usesenko.app.data.model.ThinkingLevel
import com.usesenko.app.provider.LLMProvider
import com.usesenko.app.ui.chat.core.InLoopCompactionRules

/**
 * What one agent run keeps between its iterations. It lives in the
 * [runAgentLoop] call, never on the view model, so a run still finishing
 * after a Stop cannot touch the next run's state.
 *
 * [blocks] is the current bubble's block list, handed on as it is (tools
 * write into it). [inputs] maps a call id to its arguments as sent, for the
 * stored turn rows. [inputRings] keeps each call's last streamed argument
 * snapshots for the repair.
 */
internal class AgentRunState(
    var provider: LLMProvider,
    val systemPrompt: String?,
    val fallbacks: MutableList<ChatViewModel.FallbackCandidate>,
    val strategy: FallbackStrategy,
    val journal: AgentRunJournal,
    val editor: EditorRunState,
    val startThinkingLevel: ThinkingLevel,
    var bubbleId: String,
) {
    var accumulatedText = ""
    val blocks = mutableListOf<AssistantBlock>()
    val inputs = mutableMapOf<String, String>()
    val inputRings = HashMap<String, ArrayDeque<String>>()
    val guard = InLoopCompactionRules.RunState()

    /** The provider rejected the last request as too large: the next guard check is forced. */
    var forceContextCheck = false

    /** The FS1 reminder went out in this run. */
    var emptyReplyReminderSent = false

    /** The first text of the run stopped the previous reply's read-aloud. */
    var readAloudStopped = false

    /** One line per model given up on in this run. */
    val fallbackTrail = mutableListOf<String>()

    /** Starts the next bubble: the run's per-bubble lists are emptied in place. */
    fun moveToBubble(id: String) {
        bubbleId = id
        accumulatedText = ""
        blocks.clear()
        inputs.clear()
        inputRings.clear()
    }

    fun rememberInput(id: String, accumulated: String, max: Int) {
        val ring = inputRings.getOrPut(id) { ArrayDeque() }
        ring.addLast(accumulated)
        while (ring.size > max) ring.removeFirst()
    }
}
