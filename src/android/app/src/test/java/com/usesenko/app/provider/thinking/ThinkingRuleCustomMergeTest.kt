package com.usesenko.app.provider.thinking

import org.json.JSONObject
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotEquals
import org.junit.Before
import org.junit.Test

class ThinkingRuleCustomMergeTest {

    @Before fun clearBefore() = ThinkingRuleResolver.setAllCustomRules(emptyMap())
    @After fun clearAfter() = ThinkingRuleResolver.setAllCustomRules(emptyMap())

    private fun omitRule(label: String, scope: ThinkingRule.Scope = ThinkingRule.Scope.AllModels) =
        ThinkingRule(ThinkingRule.Kind.CUSTOM, scope, ThinkingWireFormat.OmitEverything, label = label)

    private fun run(modelId: String, instanceId: String): Pair<JSONObject, ThinkingResolveTrace> {
        val body = JSONObject()
        return body to ThinkingRuleResolver.apply(body, plainHighThinkingContext(modelId, instanceId))
    }

    private val ThinkingResolveTrace.rule get() = matchedRuleLabel to matchedRuleKind

    @Test
    fun `without custom rules the provider default answers`() {
        val (body, trace) = run("some-model", "inst-A")
        assertEquals("high", body.optString("reasoning_effort"))
        assertEquals("openai-compatible-default" to ThinkingRule.Kind.PROVIDER_TYPE_DEFAULT, trace.rule)
    }

    @Test
    fun `an all-models custom rule overrides the default for its instance`() {
        ThinkingRuleResolver.setCustomRules("inst-A", listOf(omitRule("my-omit")))
        val (body, trace) = run("some-model", "inst-A")
        assertEquals("nothing is sent", 0, body.length())
        assertEquals("my-omit" to ThinkingRule.Kind.CUSTOM, trace.rule)
    }

    @Test
    fun `a pattern rule only catches matching model ids`() {
        ThinkingRuleResolver.setCustomRules("inst-A", listOf(omitRule("ds-omit", ThinkingRule.Scope.ModelPattern("deepseek-v4*"))))

        val (matched, matchedTrace) = run("deepseek-v4-chat", "inst-A")
        assertEquals("ds-omit", matchedTrace.matchedRuleLabel)
        assertFalse(matched.has("reasoning_effort"))

        val (other, otherTrace) = run("gpt-4o", "inst-A")
        assertEquals("high", other.optString("reasoning_effort"))
        assertNotEquals("ds-omit", otherTrace.matchedRuleLabel)
    }

    @Test
    fun `a rule on one instance does not reach another`() {
        ThinkingRuleResolver.setCustomRules("inst-A", listOf(omitRule("a-only")))
        val (body, trace) = run("some-model", "inst-B")
        assertEquals("high", body.optString("reasoning_effort"))
        assertNotEquals("a-only", trace.matchedRuleLabel)
    }
}
