package com.usesenko.app.ui.settings

import com.usesenko.app.R
import com.usesenko.app.data.model.LLMModel
import com.usesenko.app.data.model.ModelEntry
import com.usesenko.app.data.model.ModelGroup
import com.usesenko.app.data.model.ProviderConfig
import com.usesenko.app.data.model.ProviderCredential
import com.usesenko.app.data.model.ProviderInstance
import com.usesenko.app.data.model.ProviderType
import com.usesenko.app.data.model.ThinkingLevel
import com.usesenko.app.provider.thinking.AnthropicThinkingStyle
import com.usesenko.app.provider.thinking.ThinkingRule
import com.usesenko.app.provider.thinking.ThinkingRuleResolver
import com.usesenko.app.provider.thinking.ThinkingWireFormat
import java.io.File
import java.nio.file.Files
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Test

class ProviderSettingsBehaviourTest {
    private fun rule(
        format: ThinkingWireFormat?,
        scope: ThinkingRule.Scope = ThinkingRule.Scope.AllModels,
        label: String = "rule",
    ) = ThinkingRule(ThinkingRule.Kind.CUSTOM, scope, format, label = label, id = "id-$label")

    private val text: RuleText = { id, args -> "<$id${args.joinToString("") { "|$it" }}>" }
    private fun word(id: Int, vararg args: Any) = text(id, args.toList())

    // Stale rule rows

    @Test fun ruleRowsStopActingAfterAFailedRead() {
        assertEquals("id-rule", actionableRuleId(rule(null), readFailed = false))
        assertNull(actionableRuleId(rule(null), readFailed = true))
        assertNull(actionableRuleId(rule(null).copy(id = " "), readFailed = false))
    }

    @Test fun aFailedDeleteOrMoveMarksTheListUnreadable() {
        val shown = ThinkingRulesSnapshot(custom = listOf(rule(null)))
        val after = shown.afterMutation({ error("read failed") }, { fail("must not reload"); shown })
        assertTrue(after.readFailed)
        assertEquals(shown.custom, after.custom)
        assertNull(actionableRuleId(after.custom.single(), after.readFailed))
    }

    @Test fun aSuccessfulMutationReloadsAndRetryClearsTheFailure() {
        val fresh = ThinkingRulesSnapshot(custom = listOf(rule(null, label = "fresh")))
        assertEquals(fresh, ThinkingRulesSnapshot(readFailed = true).afterMutation({}, { fresh }))
        assertEquals(fresh, ThinkingRulesSnapshot(readFailed = true).reloaded { fresh })
        assertTrue(fresh.afterMutation({}, { error("read failed") }).readFailed)
    }

    // Dragging group members

    @Test fun draggingSavesTheOrderThePageShows() {
        val saved = listOf("a", "a", "b", "c")
        val order = reorderedMembers(saved, "a", "b")!!
        assertEquals(listOf("b", "a", "c"), order)
        val group = ModelGroup(id = "group", name = "Duplicates", memberEntryIds = saved.toMutableList())
        var written: ModelGroup? = null
        editModelGroup("group", ModelGroupEdit.Order(order), { group }, { written = it })
        assertEquals(listOf("b", "a", "c"), written?.memberEntryIds)
    }

    @Test fun draggingIgnoresAMissingMember() {
        assertNull(reorderedMembers(listOf("a", "b"), "gone", "b"))
        assertNull(reorderedMembers(listOf("a", "b"), "a", "gone"))
    }

    @Test fun agentLoopDragsSaveTheOrderThePageShows() {
        assertEquals(
            listOf("b", "a", "c"),
            moved(listOf("a", "a", "b", "c"), "agent_entry:a", "agent_entry:b", "agent_entry:"),
        )
        assertNull(moved(listOf("a", "b"), "agent_entry:gone", "agent_entry:b", "agent_entry:"))
    }

    // Duplicate saved members

    private val provider = ProviderInstance("p", "Provider", ProviderType.openAI, ProviderCredential.apiKey)
    private val one = ModelEntry("p", LLMModel("one", "One", "Provider"))
    private val two = ModelEntry("p", LLMModel("two", "Two", "Provider"))
    private val config = ProviderConfig(
        instances = mutableListOf(provider),
        modelEntries = mutableListOf(one, two),
    )
    private val duplicated = ModelGroup(
        id = "group",
        name = "Duplicates",
        memberEntryIds = mutableListOf(one.id, one.id, two.id, "stale", "stale"),
    )

    @Test fun groupRowCountsEachMemberOnce() {
        val summary = GroupRowSummary(duplicated, config)
        assertEquals(3, summary.totalMembers)
        assertEquals(2, summary.enabledMembers)
        assertEquals(1, summary.disabledCount)
        assertEquals("One, Two", summary.preview)
    }

    @Test fun pinnedGroupsCountEachResolvedMemberOnce() {
        assertEquals(2, resolvedMemberCount(duplicated, config))
    }

    // Adding models to a group

    @Test fun addingModelsMergesWithTheLatestGroupWithoutDuplicates() {
        val opened = ModelGroup(id = "group", name = "Opened", memberEntryIds = mutableListOf("a"))
        val latest = opened.copy(name = "Renamed elsewhere", memberEntryIds = mutableListOf("a", "b"))
        var written: ModelGroup? = null
        assertTrue(editModelGroup("group", ModelGroupEdit.Add(setOf("b", "c")), { latest }, { written = it }))
        assertEquals("Renamed elsewhere", written?.name)
        assertEquals(listOf("a", "b", "c"), written?.memberEntryIds)
    }

    @Test fun addingModelsSkipsManagedAndMissingGroups() {
        val managed = ModelGroup(id = "senko-managed-x", name = "Managed")
        assertFalse(editModelGroup(managed.id, ModelGroupEdit.Add(setOf("a")), { managed }, { fail("read-only") }))
        assertFalse(editModelGroup("gone", ModelGroupEdit.Add(setOf("a")), { null }, { fail("missing") }))
    }

    // Provider export file

    @Test fun exportReplacesTheFileWholeAndLeavesNoTempFile() {
        val dir = Files.createTempDirectory("export-test").toFile()
        try {
            val first = replaceFile(dir, "a.json", "first")!!
            assertEquals("first", first.readText())
            assertEquals("second", replaceFile(dir, "a.json", "second")!!.readText())
            assertEquals(listOf("a.json"), dir.list()!!.toList())
        } finally {
            dir.deleteRecursively()
        }
    }

    @Test fun exportFailureLeavesTheEarlierFileAlone() {
        val dir = Files.createTempDirectory("export-test").toFile()
        try {
            File(dir, "blocked.json").mkdirs()
            File(dir, "blocked.json/child").writeText("kept")
            assertNull(replaceFile(dir, "blocked.json", "new"))
            assertEquals("kept", File(dir, "blocked.json/child").readText())
            assertEquals(listOf("blocked.json"), dir.list()!!.toList())
        } finally {
            dir.deleteRecursively()
        }
    }

    // Provider list key mask

    @Test fun keysUpToTenCharactersShowNothing() {
        assertEquals("****", maskKey("12345678"))
        assertEquals("****", maskKey("123456789"))
        assertEquals("****", maskKey("1234567890"))
    }

    @Test fun longerKeysShowTheirEnds() {
        assertEquals("123456...8901", maskKey("12345678901"))
    }

    // Request preview

    @Test fun previewLeavesTheResolverCacheAlone() {
        val installed = listOf(rule(ThinkingWireFormat.OmitEverything))
        val keys = listOf("live-instance", "__preview__")
        keys.forEach { ThinkingRuleResolver.setCustomRules(it, installed) }
        try {
            thinkingPreviewBody(rule(ThinkingWireFormat.ReasoningEffort(null)))
            keys.forEach { assertEquals(installed, ThinkingRuleResolver.customRulesFor(it)) }
        } finally {
            keys.forEach { ThinkingRuleResolver.setCustomRules(it, emptyList()) }
        }
    }

    @Test fun previewShowsWhatTheResolverSends() {
        val instance = "preview-comparison"
        val formats = listOf(
            ThinkingWireFormat.ReasoningEffort(null),
            ThinkingWireFormat.ReasoningEffortNested("none"),
            ThinkingWireFormat.DeepSeekSibling,
            ThinkingWireFormat.QwenDual,
        )
        for (format in formats) {
            val previewed = rule(format, ThinkingRule.Scope.ModelPattern("sample*"))
            ThinkingRuleResolver.setCustomRules(instance, listOf(previewed))
            try {
                val sent = JSONObject()
                ThinkingRuleResolver.apply(sent, thinkingPreviewContext(previewed).copy(instanceId = instance))
                val shown = JSONObject(thinkingPreviewBody(previewed)!!)
                assertTrue("$format: $shown vs $sent", shown.similar(sent))
            } finally {
                ThinkingRuleResolver.setCustomRules(instance, emptyList())
            }
        }
    }

    @Test fun previewContextIsHighOnAPlainEndpoint() {
        val context = thinkingPreviewContext(rule(null, ThinkingRule.Scope.ModelPattern("deep*v4*")))
        assertEquals("deepxv4x", context.modelId)
        assertEquals(ThinkingLevel.HIGH, context.level)
        assertEquals(4096, context.maxTokens)
        assertEquals(true, context.supportsReasoning)
        assertNull(context.declaredEffortValues)
        assertNull(context.offEffort)
        assertNull(context.instanceId)
    }

    @Test fun aRuleWithNoFormatPreviewsAsReasoningEffort() {
        assertEquals(
            thinkingPreviewBody(rule(ThinkingWireFormat.ReasoningEffort(null))),
            thinkingPreviewBody(rule(null)),
        )
    }

    @Test fun previewIsIndentedByTwoSpaces() {
        val body = thinkingPreviewBody(rule(ThinkingWireFormat.DeepSeekSibling))!!
        assertTrue(body, body.contains("\n  \"reasoning_effort\": \"high\""))
    }

    @Test fun previewSeparatesNoKeyFromUnavailable() {
        assertEquals("", thinkingPreviewBody(rule(ThinkingWireFormat.OmitEverything)))
        assertNull(thinkingPreviewBody(rule(ThinkingWireFormat.BooleanToggle("thinking"))))
        assertNull(thinkingPreviewBody(rule(ThinkingWireFormat.GeminiThinkingLevel)))
    }

    // Wire format summaries

    @Test fun everyWireFormatHasASummary() {
        val expected = listOf(
            null to word(R.string.thinking_summary_no_preference),
            ThinkingWireFormat.OmitEverything to word(R.string.thinking_summary_nothing_sent),
            ThinkingWireFormat.ReasoningEffort(null) to "reasoning_effort",
            ThinkingWireFormat.ReasoningEffort("none") to word(R.string.thinking_summary_with_off, "reasoning_effort", "none"),
            ThinkingWireFormat.ReasoningEffortNested(null) to "reasoning.effort",
            ThinkingWireFormat.ReasoningEffortNested("off") to word(R.string.thinking_summary_with_off, "reasoning.effort", "off"),
            ThinkingWireFormat.DeepSeekSibling to "thinking + reasoning_effort",
            ThinkingWireFormat.QwenDual to "enable_thinking + budget",
            ThinkingWireFormat.AnthropicThinking(AnthropicThinkingStyle.ADAPTIVE) to word(R.string.thinking_summary_anthropic),
            ThinkingWireFormat.AnthropicThinking(AnthropicThinkingStyle.BUDGET_TOKENS) to word(R.string.thinking_summary_anthropic),
            ThinkingWireFormat.GeminiBudget(128, false) to "thinkingBudget ≥ 128",
            ThinkingWireFormat.GeminiThinkingLevel to "thinkingLevel",
            ThinkingWireFormat.BooleanToggle("a.b") to word(R.string.thinking_fmt_bool_title) + " · a.b",
            ThinkingWireFormat.ExtraBodyToggle("c.d") to word(R.string.thinking_fmt_extrabody_title) + " · c.d",
            ThinkingWireFormat.CustomPath("e.f", emptyMap(), null) to word(R.string.thinking_fmt_custom_title) + " · e.f",
        )
        for ((format, summary) in expected) assertEquals(summary, wireFormatSummary(format, text))
    }

    // Which rule a model hits

    private val deepseek = ThinkingRule.Scope.ModelPattern("deepseek*")
    private val qwen = ThinkingRule.Scope.ModelPattern("qwen*")

    @Test fun noMatchingRuleHasNoDescription() {
        assertNull(resolveHitDescription(listOf(rule(null, deepseek)), listOf(rule(null, qwen)), "gpt-5", text))
    }

    @Test fun aCustomHitReportsItsPosition() {
        val custom = listOf(rule(null, qwen, "first"), rule(null, deepseek, "second"))
        val builtIns = listOf(rule(null, deepseek, "built-in"))
        assertEquals(
            word(R.string.thinking_rules_hit, "deepseek-v4", 2, "second"),
            resolveHitDescription(custom, builtIns, "deepseek-v4", text),
        )
    }

    @Test fun aBuiltInHitCountsTheCustomRulesAboveIt() {
        val custom = listOf(rule(null, qwen, "first"), rule(null, qwen, "second"))
        val builtIns = listOf(rule(null, qwen, "third"), rule(null, deepseek, "fourth"))
        assertEquals(
            word(R.string.thinking_rules_hit, "deepseek-v4", 4, "fourth"),
            resolveHitDescription(custom, builtIns, "deepseek-v4", text),
        )
    }

    @Test fun aProviderLetGoWhereItBeganWritesNothing() {
        assertNull(settledOrder(listOf("a", "b", "c"), 1, 1))
        assertEquals(listOf("b", "c", "a"), settledOrder(listOf("a", "b", "c"), 0, 2))
        assertNull(settledOrder(listOf("a", "b"), 0, 5))
    }
}
