package com.usesenko.app.provider

import com.usesenko.app.data.model.ThinkingLevel
import com.usesenko.app.provider.thinking.ThinkingRuleResolver
import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * Whole-matrix pin of the Gemini and Anthropic thinking shapes. A failing cell means the
 * wire shape changed: justify the change, do not paste the new output over the table.
 */
class ThinkingWireGeminiAnthropicSnapshotTest {

    private val levels = ThinkingLevel.values().toList()

    // ---- Gemini expectations -------------------------------------------------------------

    private sealed interface Gemini {
        data class Budget(val budget: Long, val thoughts: Boolean) : Gemini
        data class Level(val level: String, val thoughts: Boolean) : Gemini
        data object Absent : Gemini
    }

    private fun budgets(off: Long, vararg enabled: Long): List<Gemini> =
        listOf<Gemini>(Gemini.Budget(off, false)) + enabled.map { Gemini.Budget(it, true) }

    private fun named(off: String): List<Gemini> =
        listOf<Gemini>(Gemini.Level(off, false)) +
            listOf("low", "medium", "high", "high", "high", "high").map { Gemini.Level(it, true) }

    private val proBudgets = budgets(128, 2048, 8192, 16384, 32768, 32768, 32768)

    private val geminiRows: Map<String, List<Gemini>> = linkedMapOf(
        "gemini-2.5-pro" to proBudgets,
        "gemini-2.5-pro-exp-0827" to proBudgets,
        "gemini-2.5-flash" to budgets(0, 1024, 4096, 8192, 16384, 16384, 16384),
        "gemini-3-pro-preview" to named("low"),
        "gemini-3-flash-preview" to named("minimal"),
        "gemini-3.6-flash" to named("minimal"),
        "gemini-3.7-flash" to named("low"),
    ) + listOf(
        "gemini-2.5-flash-lite", "gemini-flash-latest", "gemini-2.0-tts", "gemini-2.5-embedding",
        "gemini-3.1-flash-tts-preview", "gemini-2.5-flash-preview-tts", "gemini-2.5-pro-preview-tts",
        "gemini-3-pro-image-preview", "unknown-gemini-model",
    ).associateWith { List(7) { Gemini.Absent } }

    private fun Gemini.toJson(): JSONObject? = when (this) {
        Gemini.Absent -> null
        is Gemini.Budget -> JSONObject().put("thinkingBudget", budget).also { if (thoughts) it.put("includeThoughts", true) }
        is Gemini.Level -> JSONObject().put("thinkingLevel", level).also { if (thoughts) it.put("includeThoughts", true) }
    }

    // ---- Anthropic expectations ----------------------------------------------------------

    private val adaptiveIds = listOf("claude-opus-4-8", "claude-opus-4.8", "claude-sonnet-4-6")
    private val budgetIds = listOf("claude-sonnet-4-5", "claude-haiku-4-5", "claude-opus-4-1", "claude-3-7-sonnet", "not-a-claude")

    private fun adaptiveShape(level: ThinkingLevel): Map<String, Any> = when (level) {
        ThinkingLevel.OFF -> mapOf("disabled" to true)
        ThinkingLevel.LOW -> mapOf("effort" to "low")
        ThinkingLevel.MEDIUM -> mapOf("effort" to "medium")
        ThinkingLevel.HIGH -> mapOf("effort" to "high")
        else -> mapOf("effort" to "max")
    }

    /** Recorded budget_tokens per level, OFF through ULTRA; null = empty shape. */
    private val budgetTable: Map<Int, List<Int?>> = mapOf(
        8192 to listOf(null, 8191, 8191, 8191, 8191, 8191, 8191),
        65536 to listOf(null, 8192, 32768, 65535, 65535, 65535, 65535),
    )

    private fun budgetShape(level: ThinkingLevel, maxTokens: Int): Map<String, Any> =
        budgetTable.getValue(maxTokens)[level.ordinal]?.let { mapOf("budget_tokens" to it) } ?: emptyMap()

    // ---- comparison ----------------------------------------------------------------------

    private fun canonical(value: Any?): Any? = when (value) {
        null, JSONObject.NULL -> null
        is JSONObject -> value.keys().asSequence().toSortedSet().associateWith { canonical(value.get(it)) }
        is JSONArray -> (0 until value.length()).map { canonical(value.get(it)) }
        is Map<*, *> -> value.entries.associate { it.key.toString() to canonical(it.value) }.toSortedMap()
        is Boolean, is String -> value
        is Number -> if (value.toDouble() % 1.0 == 0.0) value.toLong() else value.toDouble()
        else -> value.toString()
    }

    @Test
    fun `gemini and anthropic thinking shapes match the recorded matrix`() {
        val mismatches = mutableListOf<String>()
        var cells = 0

        for ((id, row) in geminiRows) {
            levels.forEachIndexed { index, level ->
                cells++
                val actual = canonical(ThinkingRuleResolver.geminiThinkingConfig(id, level))
                val expected = canonical(row[index].toJson())
                if (actual != expected) mismatches += "gemini $id @ $level: expected $expected, got $actual"
            }
        }

        for (maxTokens in listOf(8192, 65536)) {
            for (level in levels) {
                val cases = adaptiveIds.map { it to adaptiveShape(level) } + budgetIds.map { it to budgetShape(level, maxTokens) }
                for ((id, expectedShape) in cases) {
                    cells++
                    val actual = canonical(ThinkingRuleResolver.anthropicThinkingShape(id, true, level, maxTokens))
                    val expected = canonical(expectedShape)
                    if (actual != expected) mismatches += "anthropic $id @ $level max=$maxTokens: expected $expected, got $actual"
                }
            }
        }

        // 16 Gemini ids × 7 levels + 8 Anthropic ids × 7 levels × 2 budgets.
        assertTrue("matrix should hold 224 cells, held $cells", cells == 224)
        assertTrue(
            "The Gemini/Anthropic thinking wire shape changed. Justify every difference before updating the table:\n" +
                mismatches.joinToString("\n"),
            mismatches.isEmpty(),
        )
    }
}
