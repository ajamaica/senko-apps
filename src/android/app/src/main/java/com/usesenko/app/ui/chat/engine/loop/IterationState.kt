package com.usesenko.app.ui.chat.engine.loop

import com.usesenko.app.data.model.AgentContentPart
import com.usesenko.app.data.model.LLMMessage
import com.usesenko.app.data.model.LLMUsage
import org.json.JSONObject

/** A tool call the stream completed, under its renamed id. [args] is the chunk's own object. */
internal class CompletedCall(
    val id: String,
    val name: String,
    val args: JSONObject,
    val thoughtSignature: String?,
)

/**
 * What one iteration (one request and its stream, retries included) has
 * gathered. [start] is the size of the run's block list when it began.
 */
internal class IterationState(val index: Int, val start: Int, startedAt: Long = 0L) {

    /** Elapsed-realtime of the iteration's start or of its last partial-response checkpoint. */
    var lastCheckpointAt = startedAt

    /** This iteration's text, which the bubble shows after the run's earlier text. */
    val text = StringBuilder()

    /** Length of [text] at the last publish. */
    var publishedLength = 0

    val openText = OpenText()
    val thinking = StringBuilder()
    val calls = mutableListOf<CompletedCall>()

    /** The provider's opaque reasoning; the last one wins, an empty one included. */
    var reasoningBlob: String? = null
    var finishReason: String? = null
    var lastUsage: LLMUsage? = null

    /** Retries spent; the count belongs to the iteration, not to a model (spec known bug 1). */
    var retries = 0

    val ids = CallIds()
    val textGate = TextGate()
    val inputGate = InputGate()

    /**
     * Forgets a failed attempt's stream: its text, open block, thinking and
     * calls. The id counts, the blob, the finish reason and the usage stay.
     */
    fun forgetAttempt() {
        text.setLength(0)
        publishedLength = 0
        openText.reset()
        thinking.setLength(0)
        calls.clear()
    }

    fun resetGates() {
        textGate.reset()
        inputGate.reset()
    }

    /** The reasoning stored with the iteration: the blob when one came, else the thinking text. */
    fun reasoning(): String? = reasoningBlob ?: thinking.toString().ifEmpty { null }

    /** The iteration as a history entry: its text, then its calls in completion order. */
    fun historyEntry(): LLMMessage {
        val said = text.toString()
        val parts = ArrayList<AgentContentPart>(calls.size + 1)
        if (said.isNotEmpty()) parts += AgentContentPart.Text(said)
        for (call in calls) parts += AgentContentPart.ToolUse(call.id, call.name, call.args, call.thoughtSignature)
        return LLMMessage(
            role = LLMMessage.Role.ASSISTANT,
            content = said,
            contentParts = parts,
            reasoningContent = reasoning(),
        )
    }

    companion object {
        /** The context size a usage report gives: its latest count, else input plus cache reads and writes. */
        fun reportedContext(usage: LLMUsage): Int = when {
            usage.latestContextTokens > 0 -> usage.latestContextTokens
            usage.inputTokens > 0 -> usage.inputTokens + (usage.cacheReadInputTokens ?: 0) + (usage.cacheCreationInputTokens ?: 0)
            else -> 0
        }
    }
}
