package com.usesenko.app.provider.thinking

import com.usesenko.app.data.db.ProviderThinkingRuleEntity
import com.usesenko.app.data.model.ThinkingLevel
import org.json.JSONObject

/** Keeps the existing persisted JSON tags, coercions, and missing-value defaults. */
object ThinkingRuleCoding {
    fun encodeWireFormat(fmt: ThinkingWireFormat?): String? {
        if (fmt == null) return null
        fun tagged(type: String, vararg fields: Pair<String, Any?>): JSONObject =
            JSONObject().put("type", type).also { out -> fields.forEach { (key, value) -> out.put(key, value) } }
        val encoded = when (fmt) {
            ThinkingWireFormat.OmitEverything -> tagged("omit_everything")
            is ThinkingWireFormat.ReasoningEffort -> tagged("reasoning_effort", "offValue" to fmt.offValue)
            is ThinkingWireFormat.ReasoningEffortNested -> tagged("reasoning_effort_nested", "offValue" to fmt.offValue)
            ThinkingWireFormat.DeepSeekSibling -> tagged("deepseek_sibling")
            ThinkingWireFormat.QwenDual -> tagged("qwen_dual")
            is ThinkingWireFormat.AnthropicThinking -> tagged("anthropic_thinking", "style" to fmt.style.name)
            is ThinkingWireFormat.GeminiBudget -> tagged("gemini_budget", "floor" to fmt.floor, "canDisable" to fmt.canDisable)
            ThinkingWireFormat.GeminiThinkingLevel -> tagged("gemini_thinking_level")
            is ThinkingWireFormat.BooleanToggle -> tagged("boolean_toggle", "path" to fmt.path)
            is ThinkingWireFormat.ExtraBodyToggle -> tagged("extra_body_toggle", "path" to fmt.path)
            is ThinkingWireFormat.CustomPath -> tagged("custom_path", "path" to fmt.path,
                "offValue" to fmt.offValue,
                "values" to JSONObject().apply { fmt.values.forEach { (level, value) -> put(level.name, value) } })
        }
        return encoded.toString()
    }

    fun decodeWireFormat(json: String?): ThinkingWireFormat? {
        val value = objectOrNull(json) ?: return null
        val off = value.optString("offValue").takeIf { it.isNotEmpty() }
        return when (value.optString("type")) {
            "omit_everything" -> ThinkingWireFormat.OmitEverything
            "reasoning_effort" -> ThinkingWireFormat.ReasoningEffort(off)
            "reasoning_effort_nested" -> ThinkingWireFormat.ReasoningEffortNested(off)
            "deepseek_sibling" -> ThinkingWireFormat.DeepSeekSibling
            "qwen_dual" -> ThinkingWireFormat.QwenDual
            "anthropic_thinking" -> ThinkingWireFormat.AnthropicThinking(
                AnthropicThinkingStyle.entries.find { it.name == value.optString("style") } ?: AnthropicThinkingStyle.ADAPTIVE
            )
            "gemini_budget" -> ThinkingWireFormat.GeminiBudget(value.optInt("floor", 128), value.optBoolean("canDisable", true))
            "gemini_thinking_level" -> ThinkingWireFormat.GeminiThinkingLevel
            "boolean_toggle" -> ThinkingWireFormat.BooleanToggle(value.optString("path", "thinking"))
            "extra_body_toggle" -> ThinkingWireFormat.ExtraBodyToggle(value.optString("path", "thinking.enabled"))
            "custom_path" -> {
                val values = linkedMapOf<ThinkingLevel, String>()
                value.optJSONObject("values")?.let { encoded ->
                    encoded.keys().forEach { key ->
                        ThinkingLevel.entries.find { it.name == key }?.let { level -> values[level] = encoded.optString(key) }
                    }
                }
                ThinkingWireFormat.CustomPath(value.optString("path"), values, off)
            }
            else -> null
        }
    }

    fun encodeEcho(echo: ReasoningEchoPolicy?): String? = echo?.let {
        JSONObject().put("fieldName", it.fieldName).put("timing", it.timing.name).toString()
    }

    fun decodeEcho(json: String?): ReasoningEchoPolicy? {
        val value = objectOrNull(json) ?: return null
        return ReasoningEchoPolicy(
            value.optString("fieldName", "reasoning_content"),
            ReasoningEchoPolicy.Timing.entries.find { it.name == value.optString("timing") } ?: ReasoningEchoPolicy.Timing.EVERY_TURN,
        )
    }

    fun toEntity(rule: ThinkingRule, id: String, instanceId: String, sortOrder: Int): ProviderThinkingRuleEntity {
        val pattern = (rule.scope as? ThinkingRule.Scope.ModelPattern)?.pattern
        return ProviderThinkingRuleEntity(
            id = id, providerInstanceId = instanceId, label = rule.label,
            scopeKind = if (rule.scope is ThinkingRule.Scope.ModelPattern) "modelPattern" else "allModels",
            scopePattern = pattern, wireFormatJson = encodeWireFormat(rule.wireFormat),
            reasoningEchoJson = encodeEcho(rule.reasoningEcho), sortOrder = sortOrder,
        )
    }

    fun toRule(e: ProviderThinkingRuleEntity): ThinkingRule = ThinkingRule(
        kind = ThinkingRule.Kind.CUSTOM,
        scope = if (e.scopeKind == "modelPattern") ThinkingRule.Scope.ModelPattern(e.scopePattern ?: "*") else ThinkingRule.Scope.AllModels,
        wireFormat = decodeWireFormat(e.wireFormatJson), reasoningEcho = decodeEcho(e.reasoningEchoJson), label = e.label,
    )

    private fun objectOrNull(json: String?): JSONObject? = json?.let { runCatching { JSONObject(it) }.getOrNull() }
}
