package com.usesenko.app.ui.chat.engine.lifecycle

import com.usesenko.app.data.model.AgentContentPart
import com.usesenko.app.data.model.LLMUsage
import com.usesenko.app.ui.chat.AssistantBlock
import com.usesenko.app.ui.chat.core.ToolInputJson

/**
 * The `parts_json` and `token_usage` text written for a saved turn. Every
 * string goes through [ToolInputJson.quote], the escaping the chat uses for
 * all hand-assembled rows, so the decoders read these rows like any other.
 */
internal object TurnRowJson {

    /** Lines of a tool's output kept in its result snapshot. */
    private const val SNAPSHOT_LINES = 30

    private fun q(text: String) = ToolInputJson.quote(text)

    private fun textPart(text: String) = "{\"type\":\"text\",\"value\":${q(text)}}"

    /**
     * An assistant turn: text and tool calls in order. A part that is not
     * written (a tool call without a name, or any other kind of part) still
     * gets its separating comma when it is not the first one, so such a turn
     * reads back as broken JSON. Kept on purpose (spec P3).
     */
    fun assistantTurn(parts: List<AgentContentPart>, toolBlockMeta: Map<String, AssistantBlock>): String =
        parts.joinToString(separator = ",", prefix = "[", postfix = "]") { part ->
            when {
                part is AgentContentPart.Text -> textPart(part.text)
                part is AgentContentPart.ToolUse && part.name.isNotBlank() -> toolUsePart(part, toolBlockMeta[part.id])
                else -> ""
            }
        }

    private fun toolUsePart(call: AgentContentPart.ToolUse, block: AssistantBlock?): String {
        val signature = call.thoughtSignature?.let(::q) ?: "null"
        return "{\"type\":\"toolUse\",\"value\":{" +
            "\"toolUseId\":${q(call.id)}," +
            "\"name\":${q(call.name)}," +
            "\"input\":${q(call.input.toString())}," +
            "\"description\":${q(block?.toolTitle ?: "")}," +
            "\"pageURL\":${q(block?.browserURL ?: "")}," +
            "\"imageFilePath\":${q(block?.imageFilePath ?: "")}," +
            "\"thoughtSignature\":$signature}}"
    }

    /** A stopped turn: its text parts only, in order. */
    fun textOnly(parts: List<AgentContentPart>): String =
        parts.filterIsInstance<AgentContentPart.Text>()
            .joinToString(separator = ",", prefix = "[", postfix = "]") { textPart(it.text) }

    /** One user row for a batch of tool results; null when [parts] holds none. */
    fun toolResults(parts: List<AgentContentPart>): String? {
        val results = parts.filterIsInstance<AgentContentPart.ToolResult>()
        if (results.isEmpty()) return null
        return results.joinToString(separator = ",", prefix = "[", postfix = "]") { result ->
            val tail = result.content.lines().takeLast(SNAPSHOT_LINES).joinToString("\n")
            "{\"type\":\"toolResult\",\"value\":{" +
                "\"toolUseId\":${q(result.id)}," +
                "\"name\":${q(result.name)}," +
                "\"output\":${q(result.content)}," +
                "\"success\":${!result.isError}," +
                "\"snapshot\":{\"type\":\"text\",\"text\":${q(tail)}}}}"
        }
    }

    /** Token usage column text; a missing cache count is written as 0. */
    fun usage(usage: LLMUsage): String =
        "{\"inputTokens\":${usage.inputTokens}," +
            "\"outputTokens\":${usage.outputTokens}," +
            "\"cacheCreationTokens\":${usage.cacheCreationInputTokens ?: 0}," +
            "\"cacheReadTokens\":${usage.cacheReadInputTokens ?: 0}," +
            "\"latestContextTokens\":${usage.latestContextTokens}}"
}
