package com.usesenko.app.ui.chat.engine.context

import com.usesenko.app.data.model.AgentContentPart
import com.usesenko.app.data.model.LLMMessage

/**
 * Keeping tool calls and tool results paired. Providers reject a request with
 * a result whose call is missing, or a call that no result answers, so both
 * the history and each outgoing request are repaired with placeholder results.
 */
internal object ToolPairing {

    /** The content of a placeholder result standing in for one that never arrived. */
    const val PLACEHOLDER_RESULT = "Tool execution was interrupted by an unexpected error."

    fun placeholderFor(call: AgentContentPart.ToolUse): AgentContentPart.ToolResult =
        AgentContentPart.ToolResult(id = call.id, name = call.name, content = PLACEHOLDER_RESULT, isError = true)

    private fun placeholderMessage(calls: List<AgentContentPart.ToolUse>): LLMMessage =
        LLMMessage(role = LLMMessage.Role.USER, content = "", contentParts = calls.map(::placeholderFor))

    private fun calls(message: LLMMessage) = message.contentParts.filterIsInstance<AgentContentPart.ToolUse>()

    private fun resultIds(message: LLMMessage) =
        message.contentParts.filterIsInstance<AgentContentPart.ToolResult>().mapTo(HashSet()) { it.id }

    /**
     * An outgoing request with its pairing repaired: results without a call
     * dropped, placeholders after each assistant message whose calls nothing
     * answers (the ids of a trailing assistant message's calls are still
     * being run, so no call with one of them gets a placeholder). Returns [messages] itself when nothing needs repair.
     */
    fun repairRequest(messages: List<LLMMessage>): List<LLMMessage> {
        val callIds = messages.flatMapTo(HashSet()) { message -> calls(message).map { it.id } }
        val answered: MutableSet<String> = messages.flatMapTo(HashSet()) { resultIds(it) }
        // The trailing assistant message's calls are being run: their ids count as answered everywhere.
        val inFlight = messages.lastOrNull()?.takeIf { it.role == LLMMessage.Role.ASSISTANT }?.let { last -> calls(last).map { it.id } }.orEmpty()
        answered += inFlight

        var changed = false
        val out = ArrayList<LLMMessage>(messages.size + 1)
        messages.forEach { message ->
            var current = message
            if (message.contentParts.any { it is AgentContentPart.ToolResult && it.id !in callIds }) {
                val kept = message.contentParts.filterNot { it is AgentContentPart.ToolResult && it.id !in callIds }
                changed = true
                if (kept.isEmpty()) return@forEach
                current = message.copy(contentParts = kept)
            }
            out += current
            if (current.role != LLMMessage.Role.ASSISTANT) return@forEach
            val unanswered = calls(current).filter { it.id !in answered }
            if (unanswered.isNotEmpty()) {
                out += placeholderMessage(unanswered)
                changed = true
            }
        }
        return if (changed) out else messages
    }

    /**
     * The history repaired in place before a model call: calls the next
     * message does not answer get placeholder results (in that message when
     * it carries results, else in a message of their own), then results with
     * no call anywhere are removed from user messages, and user messages left
     * without parts and without text go.
     */
    fun sanitize(history: List<LLMMessage>): List<LLMMessage> {
        val filled = ArrayList<LLMMessage>(history.size + 1)
        var index = 0
        while (index < history.size) {
            val message = history[index]
            filled += message
            val made = calls(message)
            if (message.role != LLMMessage.Role.ASSISTANT || made.isEmpty()) {
                index++
                continue
            }
            val next = history.getOrNull(index + 1)
            val answered = next?.let(::resultIds).orEmpty()
            val missing = made.filter { it.id !in answered }
            when {
                missing.isEmpty() -> index++
                next != null && next.role == LLMMessage.Role.USER && answered.isNotEmpty() -> {
                    filled += next.copy(contentParts = next.contentParts + missing.map(::placeholderFor))
                    index += 2
                }
                else -> {
                    filled += placeholderMessage(missing)
                    index++
                }
            }
        }

        val callIds = filled.flatMapTo(HashSet()) { message -> calls(message).map { it.id } }
        return filled.mapNotNull { message ->
            if (message.role != LLMMessage.Role.USER) return@mapNotNull message
            val kept = message.contentParts.filterNot { it is AgentContentPart.ToolResult && it.id !in callIds }
            when {
                kept.isEmpty() && message.content.isBlank() -> null
                kept.size == message.contentParts.size -> message
                else -> message.copy(contentParts = kept)
            }
        }
    }
}
