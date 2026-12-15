package com.usesenko.app.provider.thinking

import com.usesenko.app.data.model.ThinkingLevel
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class XAIEmptyEffortTiersTest {

    private fun resolve(
        modelId: String,
        noTiers: Boolean = false,
        declared: List<String>? = null,
        xai: Boolean = false,
        unified: Boolean = false,
        reasoning: Boolean = true,
    ): JSONObject = JSONObject().also { body ->
        ThinkingRuleResolver.apply(
            body,
            ThinkingResolveContext(
                modelId = modelId,
                supportsReasoning = reasoning,
                declaredEffortValues = declared,
                declaresNoEffortTiers = noTiers,
                level = ThinkingLevel.HIGH,
                maxTokens = 4096,
                isOpenRouter = false,
                usesUnifiedReasoningEffort = unified,
                isMistral = false,
                isDashScope = false,
                isXAI = xai,
                offEffort = null,
            ),
        )
    }

    @Test
    fun `xAI reasoning models without effort tiers get no reasoning_effort`() {
        for (id in listOf("grok-build-0.1", "grok-4.20-0309-reasoning")) {
            assertFalse(id, resolve(id, noTiers = true, xai = true).has("reasoning_effort"))
        }
    }

    @Test
    fun `the same model on another endpoint still sends the effort`() {
        assertTrue(resolve("grok-build-0.1", noTiers = true, xai = false).has("reasoning_effort"))
    }

    @Test
    fun `catalog silence is not the same as declaring no tiers`() {
        assertTrue(resolve("grok-some-future-model", xai = true).has("reasoning_effort"))
    }

    @Test
    fun `declared tiers on xAI still send the effort`() {
        val body = resolve("grok-4.5", declared = listOf("low", "medium", "high"), xai = true)
        assertEquals("high", body.optString("reasoning_effort"))
    }

    @Test
    fun `a declared list wins over a contradictory no-tiers flag`() {
        assertTrue(resolve("grok-weird", noTiers = true, declared = listOf("low", "high"), xai = true).has("reasoning_effort"))
    }

    @Test
    fun `unified effort gateways are exempt from the skip`() {
        assertTrue(resolve("grok-build-0.1", noTiers = true, xai = true, unified = true).has("reasoning_effort"))
    }

    @Test
    fun `self-reasoning families keep their own skip`() {
        for (id in listOf("deepseek-chat", "glm-4.5-air", "kimi-k2", "minimax-m2")) {
            assertFalse(id, resolve(id).has("reasoning_effort"))
        }
    }

    @Test
    fun `non-reasoning models send nothing`() {
        assertFalse(resolve("grok-4.20-0309-non-reasoning", reasoning = false).has("reasoning_effort"))
    }
}
