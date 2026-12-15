package com.usesenko.app.provider.thinking

import com.usesenko.app.data.model.ThinkingLevel
import com.usesenko.app.provider.anthropic.AnthropicProvider
import org.json.JSONObject

/** A decision can be inspected without mutating a request or allocating JSON objects. */
internal data class ThinkingRequestPlan(
    val fields: Map<String, Any> = emptyMap(),
    val requestedEffort: String? = null,
    val emittedEffort: String? = requestedEffort,
) {
    fun applyTo(body: JSONObject) {
        for ((key, value) in fields) body.put(key, if (value is Map<*, *>) JSONObject(value) else value)
    }
}

internal object ThinkingRequestPolicy {
    private val noFields = ThinkingRequestPlan()
    private val effortLadder = listOf("none", "minimal", "low", "medium", "high", "xhigh", "max")
    private val selfReasoningFamilies = listOf("deepseek", "glm", "kimi", "minimax")
    private val excludedGeminiModalities = listOf("-tts", "-image", "-embedding", "-vision")
    private val geminiMinorVersion = Regex("""gemini-3\.(\d+)""")

    fun openAI(format: ThinkingWireFormat, context: ThinkingResolveContext): ThinkingRequestPlan = when (format) {
        ThinkingWireFormat.OmitEverything -> noFields
        is ThinkingWireFormat.ReasoningEffort -> rootEffort(context)
        is ThinkingWireFormat.ReasoningEffortNested -> if (context.level.isEnabled) {
            val effort = wireEffort(context.level)
            ThinkingRequestPlan(mapOf("reasoning" to mapOf("effort" to effort)), effort)
        } else noFields
        ThinkingWireFormat.DeepSeekSibling -> {
            val fields = linkedMapOf<String, Any>(
                "thinking" to mapOf("type" to if (context.level.isEnabled) "enabled" else "disabled"),
            )
            if (context.level.isEnabled) {
                val requested = wireEffort(context.level)
                val actual = clamp(requested, context.declaredEffortValues)
                fields["reasoning_effort"] = actual
                ThinkingRequestPlan(fields, requested, actual)
            } else ThinkingRequestPlan(fields)
        }
        ThinkingWireFormat.QwenDual -> qwen(context)
        else -> error("ThinkingWireFormat $format is not emitted on the OpenAI path in Phase 1")
    }

    private fun rootEffort(context: ThinkingResolveContext): ThinkingRequestPlan {
        val model = context.modelId.lowercase()
        val native = model.startsWith("o") || model.startsWith("gpt-5")
        val selfReasoning = selfReasoningFamilies.any(model::contains)
        val declared = context.declaredEffortValues
        val unified = context.usesUnifiedReasoningEffort
        if (!context.level.isEnabled) {
            // OFF must never be clamped upward into an enabled tier.
            val off = context.offEffort?.takeUnless { strictEnum(model) } ?: return noFields
            val allowed = when {
                native -> true
                selfReasoning -> unified || declared?.contains(off) == true
                else -> context.supportsReasoning != false && declared?.contains(off) != false
            }
            return if (allowed) effort(off) else noFields
        }
        val requested = clampForModel(wireEffort(context.level), model)
        if (native) return effort(requested)
        val noDeclaredTiers = declared.isNullOrEmpty()
        val omit = context.supportsReasoning == false ||
            (!unified && noDeclaredTiers && (selfReasoning || (context.isXAI && context.declaresNoEffortTiers)))
        return if (omit) noFields else effort(requested, clamp(requested, declared))
    }

    private fun effort(requested: String, actual: String = requested) =
        ThinkingRequestPlan(mapOf("reasoning_effort" to actual), requested, actual)

    private fun qwen(context: ThinkingResolveContext): ThinkingRequestPlan {
        // Android omits everything at OFF, including enable_thinking.
        if (!context.level.isEnabled) return noFields
        val requested = when (context.level) {
            ThinkingLevel.LOW -> 4096
            ThinkingLevel.MEDIUM -> 16384
            ThinkingLevel.HIGH -> 32768
            else -> 65536
        }
        val maximum = context.maxTokens
        val budget = when {
            maximum <= 0 -> requested
            maximum == 1 -> 0
            else -> minOf(requested, maxOf(1, maximum - maxOf(2048, maximum / 8)))
        }
        val controls = linkedMapOf<String, Any>("enable_thinking" to true)
        if (budget > 0) controls["thinking_budget"] = budget
        return ThinkingRequestPlan(controls + ("extra_body" to controls.toMap()))
    }

    fun gemini(model: String, level: ThinkingLevel): Map<String, Any>? {
        val lower = model.lowercase()
        if (excludedGeminiModalities.any { lower.endsWith(it) || lower.contains("$it-") }) return null
        // Family matching deliberately remains case-sensitive on Android.
        if (model.contains("gemini-2.5-flash-lite")) return null
        val fields: Map<String, Any> = when {
            model.contains("gemini-3") -> {
                val minor = geminiMinorVersion.find(lower)?.groupValues?.get(1)?.toIntOrNull()
                val off = if (model.contains("flash") && (minor == null || minor < 7)) "minimal" else "low"
                val tier = when (level) {
                    ThinkingLevel.OFF -> off
                    ThinkingLevel.LOW -> "low"
                    ThinkingLevel.MEDIUM -> "medium"
                    else -> "high"
                }
                mapOf("thinkingLevel" to tier)
            }
            model.contains("gemini-2.5-pro") -> mapOf("thinkingBudget" to budgetTier(level, 128, 2048, 8192, 16384, 32768))
            model.contains("gemini-2.5-flash") && !model.contains("lite") ->
                mapOf("thinkingBudget" to budgetTier(level, 0, 1024, 4096, 8192, 16384))
            else -> return null
        }
        return if (level.isEnabled) fields + ("includeThoughts" to true) else fields
    }

    private fun budgetTier(level: ThinkingLevel, off: Int, low: Int, medium: Int, high: Int, maximum: Int): Int =
        when (level) {
            ThinkingLevel.OFF -> off
            ThinkingLevel.LOW -> low
            ThinkingLevel.MEDIUM -> medium
            ThinkingLevel.HIGH -> high
            else -> maximum
        }

    fun anthropic(model: String, supportsReasoning: Boolean?, level: ThinkingLevel, maxTokens: Int): Map<String, Any> {
        val adaptive = AnthropicProvider.modelUsesAdaptiveThinking(model)
        return when {
            !level.isEnabled || supportsReasoning == false ->
                if (adaptive) mapOf("disabled" to true) else emptyMap()
            adaptive -> mapOf("effort" to AnthropicProvider.thinkingEffort(level))
            else -> AnthropicProvider.thinkingBudget(maxTokens, level).let { budget ->
                if (budget > 0) mapOf("budget_tokens" to budget) else emptyMap()
            }
        }
    }

    fun wireEffort(level: ThinkingLevel): String = when (level) {
        ThinkingLevel.OFF, ThinkingLevel.LOW -> "low"
        ThinkingLevel.MEDIUM -> "medium"
        ThinkingLevel.HIGH -> "high"
        ThinkingLevel.XHIGH -> "xhigh"
        ThinkingLevel.MAX, ThinkingLevel.ULTRA -> "max"
    }

    private fun strictEnum(model: String) = model.contains("mimo") || model.contains("agnes")

    fun clampForModel(effort: String, lowerModel: String): String =
        if (effort == "xhigh" && strictEnum(lowerModel)) "high" else effort

    /** Select the nearest declared tier below the request, or the lowest above it. */
    fun clamp(effort: String, declared: List<String>?): String {
        val wanted = effortLadder.indexOf(effort)
        if (declared.isNullOrEmpty() || wanted < 0 || effort in declared) return effort
        var below = -1
        var above = effortLadder.size
        for (tier in declared) {
            val index = effortLadder.indexOf(tier)
            if (index < 0) continue
            if (index <= wanted) below = maxOf(below, index)
            else above = minOf(above, index)
        }
        return effortLadder.getOrNull(if (below >= 0) below else above) ?: effort
    }
}
