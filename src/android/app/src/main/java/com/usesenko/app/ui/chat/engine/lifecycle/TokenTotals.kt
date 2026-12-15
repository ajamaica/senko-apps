package com.usesenko.app.ui.chat.engine.lifecycle

import com.usesenko.app.ui.chat.ChatMessage
import org.json.JSONObject

/** Totals for the Token Usage sheet, from stored usage rows and the bubbles on screen. */
internal object TokenTotals {

    data class Sums(
        val input: Long = 0,
        val output: Long = 0,
        val cacheRead: Long = 0,
        val cacheWrite: Long = 0,
        val context: Int = 0,
    )

    /** Sums of every readable usage row; context is the last positive context reading. */
    fun sum(usageRows: List<String>): Sums = usageRows.fold(Sums()) { acc, raw ->
        val usage = try {
            JSONObject(raw)
        } catch (_: Exception) {
            return@fold acc
        }
        val latest = usage.optInt("latestContextTokens", 0)
        Sums(
            input = acc.input + usage.optLong("inputTokens", 0),
            output = acc.output + usage.optLong("outputTokens", 0),
            cacheRead = acc.cacheRead + usage.optLong("cacheReadTokens", 0),
            cacheWrite = acc.cacheWrite + usage.optLong("cacheCreationTokens", 0),
            context = if (latest > 0) latest else acc.context,
        )
    }

    /**
     * Model calls in the chat as far as the bubbles show: the number of
     * assistant bubbles, or of their tool and thinking blocks when that is more.
     */
    fun loopCount(messages: List<ChatMessage>): Int {
        val replies = messages.filter { it.role == "assistant" }
        val steps = replies.sumOf { reply -> reply.toolBlocks.count { it.kind != "text" && it.kind != "info" } }
        return maxOf(replies.size, steps)
    }
}
