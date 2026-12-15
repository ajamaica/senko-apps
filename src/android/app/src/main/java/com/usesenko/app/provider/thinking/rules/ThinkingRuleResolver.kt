package com.usesenko.app.provider.thinking

import com.usesenko.app.data.model.ThinkingLevel
import org.json.JSONObject

data class ThinkingResolveContext(
    val modelId: String,
    val instanceId: String? = null,
    val supportsReasoning: Boolean?,
    val declaredEffortValues: List<String>?,
    val declaresNoEffortTiers: Boolean = false,
    val level: ThinkingLevel,
    val maxTokens: Int,
    val isOpenRouter: Boolean,
    val usesUnifiedReasoningEffort: Boolean,
    val isMistral: Boolean,
    val isDashScope: Boolean,
    val isXAI: Boolean = false,
    val offEffort: String?,
)

data class ThinkingResolveTrace(
    val matchedRuleLabel: String,
    val matchedRuleKind: ThinkingRule.Kind,
    val formatSource: String,
    val emittedKeys: List<String>,
    val clampedFrom: String? = null,
    val clampedTo: String? = null,
) {
    val logLine: String get() {
        val clamp = if (clampedFrom != null && clampedTo != null && clampedFrom != clampedTo) " clamp=$clampedFrom->$clampedTo" else ""
        return "rule=$matchedRuleLabel kind=$matchedRuleKind src=$formatSource$clamp keys=[${emittedKeys.sorted().joinToString(",")}]"
    }
}

object ThinkingRuleResolver {
    @Volatile private var customRules: Map<String, List<ThinkingRule>> = emptyMap()

    @Synchronized fun setAllCustomRules(byInstance: Map<String, List<ThinkingRule>>) { customRules = byInstance }
    @Synchronized fun setCustomRules(instanceId: String, rules: List<ThinkingRule>) { customRules = customRules + (instanceId to rules) }
    fun customRulesFor(instanceId: String?): List<ThinkingRule> = customRules[instanceId] ?: emptyList()
    fun builtInRules(ctx: ThinkingResolveContext): List<ThinkingRule> = BuiltInThinkingRules.list(ctx)

    fun apply(body: JSONObject, ctx: ThinkingResolveContext): ThinkingResolveTrace {
        val selected = customRulesFor(ctx.instanceId).firstOrNull { it.scope.matches(ctx.modelId) } ?: BuiltInThinkingRules.first(ctx)
        val format = selected.wireFormat ?: ThinkingWireFormat.ReasoningEffort(ctx.offEffort)
        val previous = body.keys().asSequence().toSet()
        val plan = ThinkingRequestPolicy.openAI(format, ctx)
        plan.applyTo(body)
        return ThinkingResolveTrace(
            selected.label, selected.kind, if (selected.wireFormat == null) "providerTypeDefault" else "rule",
            body.keys().asSequence().filter { it !in previous }.toList(),
            plan.requestedEffort, plan.emittedEffort,
        )
    }

    fun geminiThinkingConfig(modelId: String, level: ThinkingLevel): JSONObject? =
        ThinkingRequestPolicy.gemini(modelId, level)?.let(::JSONObject)

    fun anthropicThinkingShape(modelId: String, supportsReasoning: Boolean?, level: ThinkingLevel, maxTokens: Int): Map<String, Any> =
        ThinkingRequestPolicy.anthropic(modelId, supportsReasoning, level, maxTokens)

    fun wireEffort(level: ThinkingLevel): String = ThinkingRequestPolicy.wireEffort(level)
    fun clampEffortForModel(effort: String, lid: String): String = ThinkingRequestPolicy.clampForModel(effort, lid)
    fun clampEffort(effort: String, values: List<String>?): String = ThinkingRequestPolicy.clamp(effort, values)
}
