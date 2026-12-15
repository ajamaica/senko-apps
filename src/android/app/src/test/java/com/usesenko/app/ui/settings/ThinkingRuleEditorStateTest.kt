package com.usesenko.app.ui.settings

import com.usesenko.app.data.model.ThinkingLevel
import com.usesenko.app.provider.thinking.*
import org.junit.Assert.*
import org.junit.Test

class ThinkingRuleEditorStateTest {
    private fun rule(format: ThinkingWireFormat?) = ThinkingRule(ThinkingRule.Kind.CUSTOM, ThinkingRule.Scope.ModelPattern(" original* "), format,
        ReasoningEchoPolicy("hidden", ReasoningEchoPolicy.Timing.EVERY_TURN), " original ", "existing")
    private fun draft(rule: ThinkingRule) = ThinkingRuleDraft(ThinkingRuleEditorRequest(rule.id, rule, false))

    @Test fun untouchedOfferedUnsupportedAndNullFormatsRemainExact() {
        val formats = listOf(null, ThinkingWireFormat.OmitEverything, ThinkingWireFormat.ReasoningEffort(""), ThinkingWireFormat.ReasoningEffortNested(null),
            ThinkingWireFormat.BooleanToggle(""), ThinkingWireFormat.ExtraBodyToggle("odd"), ThinkingWireFormat.DeepSeekSibling, ThinkingWireFormat.QwenDual,
            ThinkingWireFormat.GeminiThinkingLevel, ThinkingWireFormat.GeminiBudget(17, false),
            ThinkingWireFormat.AnthropicThinking(AnthropicThinkingStyle.ADAPTIVE), ThinkingWireFormat.AnthropicThinking(AnthropicThinkingStyle.BUDGET_TOKENS),
            ThinkingWireFormat.CustomPath("custom", mapOf(ThinkingLevel.LOW to "low", ThinkingLevel.HIGH to "high", ThinkingLevel.ULTRA to "hidden"), "off"))
        for (format in formats) { val original = rule(format); assertEquals(original, draft(original).patching(original)) }
        assertNull(FormatChoice.from(null))
        assertNull(FormatChoice.from(ThinkingWireFormat.GeminiThinkingLevel))
    }
    @Test fun labelEditKeepsLatestHiddenFieldsAndTrimsOnlyEditedText() {
        val original = rule(ThinkingWireFormat.ReasoningEffort("none"))
        val latest = original.copy(scope = ThinkingRule.Scope.AllModels, wireFormat = ThinkingWireFormat.GeminiThinkingLevel,
            reasoningEcho = ReasoningEchoPolicy("remote", ReasoningEchoPolicy.Timing.NEVER))
        val merged = draft(original).copy(label = " changed ").patching(latest)!!
        assertEquals("changed", merged.label)
        assertEquals(latest.scope, merged.scope)
        assertEquals(latest.wireFormat, merged.wireFormat)
        assertEquals(latest.reasoningEcho, merged.reasoningEcho)
        assertEquals(original.id, merged.id)
    }
    @Test fun customMergePreservesEveryUneditedMappingAndConflictsOnCaseChange() {
        val original = rule(ThinkingWireFormat.CustomPath("a", mapOf(ThinkingLevel.LOW to "low", ThinkingLevel.HIGH to "old"), "off"))
        val draft = draft(original).copy(highValue = "")
        val latest = original.copy(wireFormat = ThinkingWireFormat.CustomPath("remote", mapOf(ThinkingLevel.LOW to "new low", ThinkingLevel.HIGH to "remote", ThinkingLevel.MAX to "hidden"), "remote off"))
        assertEquals(ThinkingWireFormat.CustomPath("remote", mapOf(ThinkingLevel.LOW to "new low", ThinkingLevel.MAX to "hidden"), "remote off"), draft.patching(latest)?.wireFormat)
        assertNull(draft.patching(latest.copy(wireFormat = ThinkingWireFormat.QwenDual)))
        val replacement = draft.replaceFormat(FormatChoice.CUSTOM_PATH)
        assertFalse(replacement.isValid)
        assertEquals(ThinkingWireFormat.CustomPath("", emptyMap(), null), replacement.format)
        assertNotNull(replacement.copy(path = "new").patching(latest.copy(wireFormat = ThinkingWireFormat.QwenDual)))
    }
    @Test fun touchedBlankOffAndPathNormalizeButUntouchedDoNot() {
        val original = rule(ThinkingWireFormat.ReasoningEffort(""))
        assertEquals(original, draft(original).patching(original))
        assertEquals(ThinkingWireFormat.ReasoningEffort(null), draft(original).copy(offEdited = true).patching(original)?.wireFormat)
        val boolean = rule(ThinkingWireFormat.BooleanToggle(""))
        assertEquals(ThinkingWireFormat.BooleanToggle("thinking"), draft(boolean).copy(pathEdited = true).patching(boolean)?.wireFormat)
        val sameCase = draft(original).replaceFormat(FormatChoice.REASONING_EFFORT)
        assertEquals(ThinkingWireFormat.ReasoningEffort(null), sameCase.patching(original)?.wireFormat)
        assertNull(draft(original).patching(original.copy(id = "other")))
        assertNull(draft(original).patching(original.copy(kind = ThinkingRule.Kind.OFFICIAL_VENDOR)))
    }
    @Test fun commitRejectsMissingInvalidConflictAndExceptionsAndPassesNullForCopy() {
        val original = rule(ThinkingWireFormat.ReasoningEffort(null))
        assertFalse(commitThinkingRule(draft(original), { emptyList() }, { _, _ -> fail("must not resurrect") }))
        assertFalse(commitThinkingRule(draft(original).copy(label = " "), { listOf(original) }, { _, _ -> fail("invalid") }))
        assertFalse(commitThinkingRule(draft(original), { listOf(original) }, { _, _ -> error("storage failed") }))
        val copy = ThinkingRuleDraft(ThinkingRuleEditorRequest(null, original, true))
        assertTrue(commitThinkingRule(copy, { listOf(original) }, { merged, id -> assertNull(id); assertEquals(original.reasoningEcho, merged.reasoningEcho) }))
    }
    @Test fun failedSettingsReadPreventsExistingAndNewRuleWrites() {
        val original = rule(ThinkingWireFormat.ReasoningEffort(null))
        val drafts = listOf(draft(original), ThinkingRuleDraft(ThinkingRuleEditorRequest(null, original, true)))
        var writes = 0
        for (value in drafts) {
            assertFalse(commitThinkingRule(value, { error("Controlled settings read failure") }, { _, _ -> writes++ }))
        }
        assertEquals(0, writes)
    }

    @Test fun blankPersistedIdentityCannotBeCommitted() {
        val corrupted = rule(ThinkingWireFormat.ReasoningEffort(null)).copy(id = "")
        var writes = 0
        assertFalse(commitThinkingRule(draft(corrupted), { listOf(corrupted) }, { _, _ -> writes++ }))
        assertEquals(0, writes)
    }

}
