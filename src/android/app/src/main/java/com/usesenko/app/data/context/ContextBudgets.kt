package com.usesenko.app.data

import com.usesenko.app.data.model.AgentToolDefinition

data class ContextPolicy(
    val offloadThreshold: Int,
    val offloadTarget: Int,
    val compactThreshold: Int,
) {
    enum class CheckResult { OK, NEEDS_COMPACT }
    fun check(estimatedTokens: Int): CheckResult =
        if (compactThreshold > 0 && estimatedTokens >= compactThreshold) CheckResult.NEEDS_COMPACT else CheckResult.OK
    fun shouldOffload(estimatedTokens: Int): Boolean = offloadThreshold > 0 && estimatedTokens >= offloadThreshold

    companion object {
        /**
         * Compaction is due while the reply still has room: `OutputTokenBudget`
         * gives a request what the window has left after the prompt and an
         * eighth of it more, so a threshold of window − reserve alone left that
         * at its floor well before compaction fired (from about 178K on a 200K
         * window, and from 889K to 980K on a 1M one). The threshold is the
         * lower of the reserve line and [promptCeiling] for the tier's
         * [outputRoom]; offloading keeps its distance below it.
         *
         * Every window compacts. Windows under 64K used to have no
         * auto-compact (and under 32K no compaction at all): an on-device
         * model's 8K or a local server's 32K filled up and the chat could
         * only be abandoned for a new one. Their lines follow the same rule
         * with a reserve and an output room in proportion to the window.
         * Same numbers as iOS `ContextPolicy`.
         */
        fun forContextWindow(contextWindow: Int): ContextPolicy {
            if (contextWindow <= 0) return ContextPolicy(0, 0, 0)
            val reserve = reserve(contextWindow)
            val line = minOf(contextWindow - reserve, promptCeiling(contextWindow, outputRoom(contextWindow)))
            return ContextPolicy(line - reserve, line - reserve * 2, line)
        }

        /**
         * The distance kept from the window's end, and between the offload
         * and compact lines: 20,000 from 128K, 10,000 from 64K, 5,000 from
         * 32K, and an eighth of a smaller window.
         */
        fun reserve(contextWindow: Int): Int = when {
            contextWindow >= 128_000 -> 20_000
            contextWindow >= 64_000 -> 10_000
            contextWindow >= 32_000 -> 5_000
            else -> contextWindow / 8
        }

        /**
         * Output tokens a request keeps until compaction is due: 8,192, or
         * 4,096 under 128K, where output caps are small too (the Senko
         * gateway's is 4,096 on its 64K window), and never more than a
         * quarter of the window (2,048 of an on-device model's 8K).
         */
        fun outputRoom(contextWindow: Int): Int = if (contextWindow < 128_000) minOf(4_096, contextWindow / 4) else 8_192

        /**
         * The largest prompt that still leaves [output] tokens under
         * `OutputTokenBudget`'s rule: prompt + prompt / 8 ≤ window − output.
         */
        fun promptCeiling(window: Int, output: Int): Int = maxOf(0, ((window - output).toLong() * 8 / 9).toInt())

        /**
         * Tokens the recent turns kept verbatim ahead of a compact summary
         * may take: an eighth of the window, between 4,000 and 24,000 — or,
         * under 32K, the bare eighth (1,000 at least), since 4,000 is half
         * of an 8K window. With the prompt, the tool schemas and a summary
         * beside it, the compacted request then sits under the compact
         * threshold. Same as iOS `ContextPolicy.leadTokenBudget`.
         */
        fun leadTokenBudget(contextWindow: Int): Int =
            if (contextWindow < 32_000) maxOf(1_000, contextWindow / 8) else (contextWindow / 8).coerceIn(4_000, 24_000)

        fun requestOverheadTokens(systemPrompt: String?, tools: List<AgentToolDefinition>): Int {
            val characters = (systemPrompt?.length ?: 0) + tools.sumOf { tool ->
                284 + tool.name.length + tool.description.length + tool.parameters.entries.sumOf { (key, value) ->
                    40 + key.length + value.description.length + (value.enumValues?.joinToString(" | ")?.length ?: 0)
                }
            }
            return 512 + (characters / 3.5).toInt()
        }
    }
}
