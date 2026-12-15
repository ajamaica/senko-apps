package com.usesenko.app.provider.thinking

import com.usesenko.app.data.model.ThinkingLevel
import org.json.JSONObject
import org.junit.After
import org.junit.Assert.*
import org.junit.Test

class ThinkingRequestPolicyTest {
    private fun context(model: String = "generic") = ThinkingResolveContext(
        modelId = model, supportsReasoning = true, declaredEffortValues = null,
        level = ThinkingLevel.HIGH, maxTokens = 8192, isOpenRouter = false,
        usesUnifiedReasoningEffort = false, isMistral = false, isDashScope = false, offEffort = null,
    )

    @After fun clearCustomRules() { ThinkingRuleResolver.setAllCustomRules(emptyMap()) }

    @Test fun `registry preserves displayed order scopes identities and contextual off values`() {
        val ctx = context().copy(isMistral = true, isOpenRouter = true, isDashScope = true,
            usesUnifiedReasoningEffort = true, offEffort = "none")
        val rules = ThinkingRuleResolver.builtInRules(ctx)
        assertEquals(listOf("mistral-official", "openrouter", "openai-native", "openai-native",
            "qwen-dashscope", "qwen-dashscope", "unified-gateway(ark|azure|venice)",
            "deepseek-v4-official", "openai-compatible-default"), rules.map { it.label })
        assertEquals(rules.size, rules.map { it.stableId }.toSet().size)
        assertEquals(listOf("o*", "gpt-5*", "*qwen*", "*deepseek-v4*"),
            rules.mapNotNull { (it.scope as? ThinkingRule.Scope.ModelPattern)?.pattern })
        assertTrue(rules.mapNotNull { it.wireFormat as? ThinkingWireFormat.ReasoningEffort }.all { it.offValue == "none" })
        assertEquals(ThinkingRule.Kind.PROVIDER_TYPE_DEFAULT, rules.last().kind)
        assertEquals(ReasoningEchoPolicy.Timing.NEVER, rules.first().reasoningEcho?.timing)
        assertEquals(ReasoningEchoPolicy.Timing.AFTER_TOOL_USE_ONLY, rules[rules.lastIndex - 1].reasoningEcho?.timing)
    }

    @Test fun `intersecting vendor flags preserve selection priority`() {
        val examples = listOf(
            context("qwen").copy(isMistral = true, isOpenRouter = true) to "mistral-official",
            context("deepseek-v4").copy(isOpenRouter = true, usesUnifiedReasoningEffort = true) to "openrouter",
            context("gpt-5").copy(isDashScope = true) to "openai-native",
            context("qwen").copy(usesUnifiedReasoningEffort = true) to "qwen-dashscope",
            context("deepseek-v4").copy(usesUnifiedReasoningEffort = true) to "unified-gateway(ark|azure|venice)",
            context("deepseek-v4") to "deepseek-v4-official",
        )
        for ((ctx, expected) in examples) {
            assertEquals(expected, ThinkingRuleResolver.apply(JSONObject(), ctx).matchedRuleLabel)
        }
    }

    @Test fun `plans can be replayed without sharing mutable JSON between requests`() {
        val plan = ThinkingRequestPolicy.openAI(ThinkingWireFormat.QwenDual, context("qwen"))
        assertEquals(mapOf("enable_thinking" to true, "thinking_budget" to 6144), plan.fields["extra_body"])
        val first = JSONObject()
        val second = JSONObject()
        plan.applyTo(first)
        plan.applyTo(second)
        first.getJSONObject("extra_body").put("thinking_budget", 1)
        assertEquals(6144, second.getJSONObject("extra_body").getInt("thinking_budget"))
        assertEquals(mapOf("enable_thinking" to true, "thinking_budget" to 6144), plan.fields["extra_body"])
    }

    @Test fun `trace includes new keys only while existing values are replaced`() {
        val preserved = JSONObject().put("opaque", "keep")
        val body = JSONObject().put("reasoning_effort", "old").put("metadata", preserved)
        val trace = ThinkingRuleResolver.apply(body, context().copy(declaredEffortValues = listOf("low")))
        assertEquals("low", body.getString("reasoning_effort"))
        assertSame(preserved, body.getJSONObject("metadata"))
        assertTrue(trace.emittedKeys.isEmpty())
        assertEquals("high", trace.clampedFrom)
        assertEquals("low", trace.clampedTo)
        val qwen = JSONObject().put("extra_body", JSONObject().put("old", true))
        val qwenTrace = ThinkingRuleResolver.apply(qwen, context("qwen"))
        assertEquals(setOf("enable_thinking", "thinking_budget"), qwenTrace.emittedKeys.toSet())
        assertFalse(qwen.getJSONObject("extra_body").has("old"))
    }

    @Test fun `null custom format defers to provider default without consulting a second rule`() {
        ThinkingRuleResolver.setCustomRules("instance", listOf(
            ThinkingRule(ThinkingRule.Kind.CUSTOM, ThinkingRule.Scope.AllModels, null, label = "custom-default"),
            ThinkingRule(ThinkingRule.Kind.CUSTOM, ThinkingRule.Scope.AllModels, ThinkingWireFormat.OmitEverything, label = "later"),
        ))
        val body = JSONObject()
        val trace = ThinkingRuleResolver.apply(body, context().copy(instanceId = "instance", isMistral = true))
        assertEquals("high", body.getString("reasoning_effort"))
        assertEquals("custom-default", trace.matchedRuleLabel)
        assertEquals(ThinkingRule.Kind.CUSTOM, trace.matchedRuleKind)
        assertEquals("providerTypeDefault", trace.formatSource)
    }

    @Test fun `omission leaves existing fields and unsupported custom formats fail before mutation`() {
        val body = JSONObject().put("reasoning_effort", "keep")
        ThinkingRuleResolver.apply(body, context().copy(isMistral = true))
        assertEquals("keep", body.getString("reasoning_effort"))
        ThinkingRuleResolver.setCustomRules("instance", listOf(
            ThinkingRule(ThinkingRule.Kind.CUSTOM, ThinkingRule.Scope.AllModels,
                ThinkingWireFormat.BooleanToggle("thinking"), label = "unsupported"),
        ))
        val before = body.toString()
        assertThrows(IllegalStateException::class.java) {
            ThinkingRuleResolver.apply(body, context().copy(instanceId = "instance"))
        }
        assertEquals(before, body.toString())
    }

    @Test fun `off requests never clamp upward and retain native and self reasoning exceptions`() {
        val off = context().copy(level = ThinkingLevel.OFF, offEffort = "none")
        val examples = listOf(
            off.copy(modelId = "gpt-5", supportsReasoning = false, declaredEffortValues = listOf("high")) to "none",
            off.copy(supportsReasoning = false) to null,
            off.copy(modelId = "glm", supportsReasoning = false, declaredEffortValues = listOf("none")) to "none",
            off.copy(modelId = "glm", supportsReasoning = false, usesUnifiedReasoningEffort = true) to "none",
            off.copy(modelId = "glm", declaredEffortValues = listOf("high")) to null,
            off.copy(declaredEffortValues = listOf("high", "max")) to null,
            off.copy(modelId = "mimo", usesUnifiedReasoningEffort = true) to null,
        )
        for ((ctx, expected) in examples) {
            val plan = ThinkingRequestPolicy.openAI(ThinkingWireFormat.ReasoningEffort("ignored-format-off"), ctx)
            assertEquals(ctx.toString(), expected, plan.fields["reasoning_effort"])
            assertEquals(expected, plan.requestedEffort)
            assertEquals(expected, plan.emittedEffort)
        }
    }

    @Test fun `xai empty-tier suppression stays scoped and declared tiers take priority`() {
        val ctx = context("grok").copy(isXAI = true, declaresNoEffortTiers = true, declaredEffortValues = emptyList())
        val examples = listOf(
            ctx to null,
            ctx.copy(isXAI = false) to "high",
            ctx.copy(usesUnifiedReasoningEffort = true) to "high",
            ctx.copy(declaredEffortValues = listOf("low")) to "low",
            ctx.copy(modelId = "gpt-5") to "high",
        )
        for ((input, expected) in examples) {
            assertEquals(expected, ThinkingRequestPolicy.openAI(ThinkingWireFormat.ReasoningEffort(null), input).fields["reasoning_effort"])
        }
    }

    @Test fun `scope normalization does not broaden native emitter classification`() {
        val normal = context("gpt-5").copy(declaredEffortValues = listOf("low"))
        val dotted = normal.copy(modelId = "gpt.5")
        val normalBody = JSONObject()
        val dottedBody = JSONObject()
        assertEquals("openai-native", ThinkingRuleResolver.apply(normalBody, normal).matchedRuleLabel)
        assertEquals("openai-native", ThinkingRuleResolver.apply(dottedBody, dotted).matchedRuleLabel)
        assertEquals("high", normalBody.getString("reasoning_effort"))
        assertEquals("low", dottedBody.getString("reasoning_effort"))
    }

    @Test fun `qwen budgets preserve small unlimited and extreme token limits`() {
        val limits = mapOf(Int.MIN_VALUE to 65536, -1 to 65536, 0 to 65536, 1 to null,
            2 to 1, 2048 to 1, 16384 to 14336, Int.MAX_VALUE to 65536)
        for ((limit, expected) in limits) {
            val plan = ThinkingRequestPolicy.openAI(ThinkingWireFormat.QwenDual,
                context("qwen").copy(level = ThinkingLevel.ULTRA, maxTokens = limit))
            assertEquals("maxTokens=$limit", expected, plan.fields["thinking_budget"])
            assertEquals(plan.fields - "extra_body", plan.fields["extra_body"])
        }
        assertTrue(ThinkingRequestPolicy.openAI(ThinkingWireFormat.QwenDual,
            context("qwen").copy(level = ThinkingLevel.OFF)).fields.isEmpty())
    }

    @Test fun `gemini modality exclusions case and minor-version floors retain Android policy`() {
        assertNull(ThinkingRequestPolicy.gemini("gemini-3.7-flash-TTS-preview", ThinkingLevel.HIGH))
        assertNull(ThinkingRequestPolicy.gemini("GEMINI-3.7-FLASH", ThinkingLevel.HIGH))
        assertNull(ThinkingRequestPolicy.gemini("gemini-3/gemini-2.5-flash-lite", ThinkingLevel.HIGH))
        assertNull(ThinkingRequestPolicy.gemini("gemini-flash-latest", ThinkingLevel.HIGH))
        assertEquals(mapOf("thinkingLevel" to "minimal"), ThinkingRequestPolicy.gemini("gemini-3.6-flash", ThinkingLevel.OFF))
        assertEquals(mapOf("thinkingLevel" to "low"), ThinkingRequestPolicy.gemini("gemini-3.7-flash", ThinkingLevel.OFF))
        assertEquals(mapOf("thinkingLevel" to "minimal"), ThinkingRequestPolicy.gemini("gemini-3.999999999999-flash", ThinkingLevel.OFF))
        assertEquals(mapOf("thinkingBudget" to 128), ThinkingRequestPolicy.gemini("gemini-2.5-pro", ThinkingLevel.OFF))
        assertEquals(mapOf("thinkingLevel" to "high", "includeThoughts" to true),
            ThinkingRequestPolicy.gemini("gemini-3-pro", ThinkingLevel.ULTRA))
    }

    @Test fun `anthropic disables adaptive thinking explicitly and omits unsupported legacy thinking`() {
        assertEquals(mapOf("disabled" to true), ThinkingRequestPolicy.anthropic("claude-opus-4-8", true, ThinkingLevel.OFF, 8192))
        assertEquals(mapOf("disabled" to true), ThinkingRequestPolicy.anthropic("claude-opus-4-8", false, ThinkingLevel.HIGH, 8192))
        assertEquals(emptyMap<String, Any>(), ThinkingRequestPolicy.anthropic("claude-sonnet-4-5", false, ThinkingLevel.HIGH, 8192))
        assertEquals(mapOf("budget_tokens" to 8191), ThinkingRequestPolicy.anthropic("claude-sonnet-4-5", null, ThinkingLevel.LOW, 8192))
    }

    @Test fun `sparse clamping prefers a lower tier over a closer higher one`() {
        assertEquals("low", ThinkingRuleResolver.clampEffort("xhigh", listOf("max", "low", "low", "unknown")))
        assertEquals("high", ThinkingRuleResolver.clampEffort("low", listOf("max", "high")))
        assertEquals("medium", ThinkingRuleResolver.clampEffort("medium", listOf("unknown", "HIGH")))
        assertEquals("custom", ThinkingRuleResolver.clampEffort("custom", listOf("high")))
        assertEquals("high", ThinkingRuleResolver.clampEffortForModel("xhigh", "mimo"))
        assertEquals("xhigh", ThinkingRuleResolver.clampEffortForModel("xhigh", "MIMO"))
        assertEquals("max", ThinkingRuleResolver.wireEffort(ThinkingLevel.ULTRA))
    }
}
