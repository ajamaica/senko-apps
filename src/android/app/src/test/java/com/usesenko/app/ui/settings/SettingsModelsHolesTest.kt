package com.usesenko.app.ui.settings

import com.usesenko.app.R
import com.usesenko.app.data.model.FallbackStrategy
import com.usesenko.app.data.model.LLMModel
import com.usesenko.app.data.model.ModelEntry
import com.usesenko.app.data.model.ModelGroup
import com.usesenko.app.data.model.ModelOverrides
import com.usesenko.app.data.model.ProviderConfig
import com.usesenko.app.data.model.ProviderCredential
import com.usesenko.app.data.model.ProviderInstance
import com.usesenko.app.data.model.ProviderType
import com.usesenko.app.data.model.RoutingStrategy
import com.usesenko.app.data.model.SystemVoiceEntries
import com.usesenko.app.data.model.ThinkingLevel
import com.usesenko.app.data.repository.ProviderCatalogEdits
import com.usesenko.app.data.repository.ProviderConfigOrder
import com.usesenko.app.provider.ModelEditorAdapter
import com.usesenko.app.provider.ModelEditorPolicy
import com.usesenko.app.provider.thinking.plainHighThinkingContext
import com.usesenko.app.provider.thinking.ThinkingRule
import com.usesenko.app.provider.thinking.ThinkingWireFormat
import com.usesenko.app.ui.components.PickerModalityFilter
import com.usesenko.app.ui.components.modelEntrySections
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Test

/**
 * Contract for the model settings holes described in
 * docs/cleanroom/android/settings-models-holes.md.
 *
 * Tests named `holeN_...` call code that lives inside hole N. Tests named
 * `contract_...` pin the state owners the composable holes call into: the
 * rules a fill must not replace with its own.
 */
class SettingsModelsHolesTest {

    // Fixtures: made-up providers and models only.

    private fun provider(id: String, enabled: Boolean = true) =
        ProviderInstance(id, "Provider $id", ProviderType.openAI, ProviderCredential.apiKey, isEnabled = enabled)

    private fun entry(
        id: String,
        provider: String = "p",
        name: String = "Model $id",
        inputs: List<String>? = null,
        outputs: List<String>? = null,
        custom: Boolean = false,
        hidden: Boolean = false,
    ) = ModelEntry(
        providerInstanceId = provider,
        baseModel = LLMModel(id, name, "Stub", inputModalities = inputs, outputModalities = outputs),
        isCustom = custom,
        isHidden = hidden,
        uuid = "uuid-$id",
    )

    private fun group(id: String, vararg members: String, name: String = "Group $id") =
        ModelGroup(id = id, name = name, memberEntryIds = members.toMutableList())

    private fun config(
        entries: List<ModelEntry> = emptyList(),
        groups: List<ModelGroup> = emptyList(),
        providers: List<ProviderInstance> = listOf(provider("p")),
    ) = ProviderConfig(
        instances = providers.toMutableList(),
        modelEntries = entries.toMutableList(),
        modelGroups = groups.toMutableList(),
    )

    // Hole 3: a group row's member preview and its two default marks

    @Test fun hole3_upToThreeMemberNamesAreListedInGroupOrder() {
        val entries = listOf(entry("a", name = "Alpha"), entry("b", name = "Beta"), entry("c", name = "Gamma"))
        fun preview(vararg members: String) = GroupRowSummary(group("g", *members), config(entries)).preview
        assertEquals("", preview())
        assertEquals("Alpha", preview("uuid-a"))
        assertEquals("Beta, Alpha", preview("uuid-b", "uuid-a"))
        assertEquals("Gamma, Alpha, Beta", preview("uuid-c", "uuid-a", "uuid-b"))
    }

    @Test fun hole3_aFourthNameBecomesAPlusCount() {
        val entries = (1..6).map { entry("m$it", name = "M$it") }
        val four = GroupRowSummary(group("g", "uuid-m1", "uuid-m2", "uuid-m3", "uuid-m4"), config(entries))
        assertEquals("M1, M2, M3 +1", four.preview)
        val six = GroupRowSummary(group("g", *entries.map { it.id }.toTypedArray()), config(entries))
        assertEquals("M1, M2, M3 +3", six.preview)
    }

    @Test fun hole3_membersThatNoLongerResolveAreLeftOutOfThePreviewAndItsCount() {
        val entries = (1..4).map { entry("m$it", name = "M$it") }
        val summary = GroupRowSummary(
            group("g", "gone-1", "uuid-m1", "uuid-m2", "gone-2", "uuid-m3", "uuid-m4", "uuid-m1"),
            config(entries),
        )
        assertEquals("M1, M2, M3 +1", summary.preview)
        assertEquals(6, summary.totalMembers)
    }

    @Test fun hole3_thePreviewUsesTheNameTheUserGaveAModel() {
        val renamed = entry("a", name = "Reported").copy(overrides = ModelOverrides(displayName = "Mine"))
        assertEquals("Mine", GroupRowSummary(group("g", renamed.id), config(listOf(renamed))).preview)
    }

    @Test fun hole3_theDefaultMarksFollowTheTwoDefaultSlotsOnly() {
        val g = group("g")
        val base = config(groups = listOf(g, group("other")))
        fun marks(change: ProviderConfig.() -> Unit) = base.copy().apply(change).let { GroupRowSummary(g, it) }
            .let { it.isPrimary to it.isSub }
        assertEquals(false to false, marks { })
        assertEquals(true to false, marks { defaultPrimaryGroupId = "g" })
        assertEquals(false to true, marks { defaultSubGroupId = "g" })
        assertEquals(true to true, marks { defaultPrimaryGroupId = "g"; defaultSubGroupId = "g" })
        assertEquals(false to false, marks { defaultPrimaryGroupId = "other"; defaultSubGroupId = "other" })
        // The voice and vision slots never mark a row.
        assertEquals(false to false, marks { voiceInputGroupId = "g"; voiceOutputGroupId = "g"; visionGroupId = "g" })
    }

    @Test fun hole3_aLongGroupIsSummarisedWithoutLosingCount() {
        val entries = (1..500).map { entry("m$it", name = "M$it") }
        val summary = GroupRowSummary(group("g", *entries.map { it.id }.toTypedArray()), config(entries))
        assertEquals("M1, M2, M3 +497", summary.preview)
        assertEquals(500, summary.totalMembers)
        assertEquals(500, summary.enabledMembers)
        assertFalse(summary.allDisabled)
    }

    // Hole 9: which two modality icons follow a group's name

    private fun topModalities(group: ModelGroup, config: ProviderConfig): List<Pair<String, Boolean>> {
        val file = Class.forName("com.usesenko.app.ui.settings.ModelGroupsScreenKt")
        val method = file.getDeclaredMethod("groupTopModalities", ModelGroup::class.java, ProviderConfig::class.java)
            .apply { isAccessible = true }
        return (method.invoke(null, group, config) as List<*>).map { marker ->
            val type = marker!!.javaClass
            val kind = type.getDeclaredMethod("getKind").apply { isAccessible = true }.invoke(marker) as String
            val output = type.getDeclaredMethod("isOutput").apply { isAccessible = true }.invoke(marker) as Boolean
            kind to output
        }
    }

    private fun topOf(inputs: List<String>?, outputs: List<String>?): List<Pair<String, Boolean>> {
        val member = entry("m", inputs = inputs, outputs = outputs)
        return topModalities(group("g", member.id), config(listOf(member)))
    }

    /** Most distinctive first; `true` marks an output. */
    private val modalityOrder = listOf(
        "video" to true, "image" to true, "audio" to true,
        "audio" to false, "video" to false, "image" to false, "pdf" to false,
        "text" to true,
    )

    @Test fun hole9_everyPairOfModalitiesComesBackInPriorityOrder() {
        for (first in modalityOrder.indices) {
            for (second in first + 1 until modalityOrder.size) {
                val pair = listOf(modalityOrder[first], modalityOrder[second])
                // Give the model exactly these two; a model with outputs but no text output has no text mark.
                val inputs = pair.filter { !it.second }.map { it.first }
                val outputs = pair.filter { it.second }.map { it.first }
                if (outputs.isEmpty()) continue // no declared output counts as text output: checked below
                assertEquals("$pair", pair, topOf(inputs, outputs))
            }
        }
    }

    @Test fun hole9_onlyTheTwoMostDistinctiveAreShown() {
        val everything = topOf(listOf("text", "image", "pdf", "audio", "video"), listOf("text", "audio", "image", "video"))
        assertEquals(listOf("video" to true, "image" to true), everything)
        assertEquals(
            listOf("audio" to true, "audio" to false),
            topOf(listOf("pdf", "image", "audio"), listOf("audio", "text")),
        )
    }

    @Test fun hole9_textInputIsNeverShownAndAMissingOutputCountsAsTextOutput() {
        assertEquals(listOf("text" to true), topOf(listOf("text"), null))
        assertEquals(listOf("text" to true), topOf(null, emptyList()))
        assertEquals(listOf("image" to false, "text" to true), topOf(listOf("text", "image"), null))
        assertEquals(listOf("audio" to false, "pdf" to false), topOf(listOf("pdf", "audio"), null))
        // A model that declares only a non-text output has no text mark.
        assertEquals(listOf("image" to true), topOf(listOf("text"), listOf("image")))
    }

    @Test fun hole9_namesAreComparedInLowerCaseAndUnknownOnesAreIgnored() {
        assertEquals(listOf("image" to true, "audio" to false), topOf(listOf("AUDIO", "smell"), listOf("Image", "hologram")))
    }

    @Test fun hole9_theMarksCoverEveryMemberAndAnEmptyGroupHasNone() {
        val speaker = entry("s", outputs = listOf("audio"))
        val reader = entry("r", inputs = listOf("pdf"))
        val all = config(listOf(speaker, reader))
        assertEquals(listOf("audio" to true, "pdf" to false), topModalities(group("g", reader.id, speaker.id, "gone"), all))
        assertEquals(emptyList<Pair<String, Boolean>>(), topModalities(group("g"), all))
        assertEquals(emptyList<Pair<String, Boolean>>(), topModalities(group("g", "gone"), all))
    }

    // Hole 18: the request a rule's preview describes

    private fun rule(
        format: ThinkingWireFormat? = ThinkingWireFormat.ReasoningEffort(null),
        scope: ThinkingRule.Scope = ThinkingRule.Scope.AllModels,
        label: String = "rule",
        id: String = "id-$label",
        kind: ThinkingRule.Kind = ThinkingRule.Kind.CUSTOM,
    ) = ThinkingRule(kind, scope, format, label = label, id = id)

    @Test fun hole18_thePreviewRequestIsHighOnAPlainEndpointForASampleModel() {
        assertEquals(plainHighThinkingContext("sample-model"), thinkingPreviewContext(rule()))
    }

    @Test fun hole18_aScopedRulePreviewsForAModelItsPatternMatches() {
        fun modelFor(pattern: String) = thinkingPreviewContext(rule(scope = ThinkingRule.Scope.ModelPattern(pattern))).modelId
        assertEquals("deepseek-v4", modelFor("deepseek-v4"))
        assertEquals("xqwenx3x", modelFor("*qwen*3*"))
        assertEquals("x", modelFor("*"))
        // Nothing else is changed: not trimmed, not lower-cased, and empty stays empty.
        assertEquals(" Qwen.x ", modelFor(" Qwen.* "))
        assertEquals("", modelFor(""))
        for (pattern in listOf("deepseek-v4", "*qwen*3*", "*", "Qwen.*")) {
            assertTrue(pattern, ThinkingRule.Scope.ModelPattern(pattern).matches(modelFor(pattern)))
        }
        // Only the model differs from the unscoped preview.
        assertEquals(
            thinkingPreviewContext(rule()),
            thinkingPreviewContext(rule(scope = ThinkingRule.Scope.ModelPattern("a*"))).copy(modelId = "sample-model"),
        )
    }

    // Contract: group order and reordering (hole 1 hands the order it built to these)

    @Test fun contract_aDragMovesOneKeyedRowToTheOtherRowsSlot() {
        val ids = listOf("a", "b", "c", "d")
        assertEquals(listOf("b", "c", "a", "d"), moved(ids, "group:a", "group:c", "group:"))
        assertEquals(listOf("d", "a", "b", "c"), moved(ids, "group:d", "group:a", "group:"))
        assertEquals(ids, moved(ids, "group:b", "group:b", "group:"))
        assertEquals(listOf("b", "a"), moved(listOf("a", "b"), "agent_group:a", "agent_group:b", "agent_group:"))
    }

    @Test fun contract_aDragAcrossZonesFindsNoRowSoNothingMoves() {
        // A key from another zone keeps its own prefix, so it names no row of this list.
        assertNull(moved(listOf("a", "b"), "agent_group:a", "group:b", "group:"))
        assertNull(moved(listOf("a", "b"), "group:a", "agent_entry:b", "group:"))
        assertNull(moved(listOf("a", "b"), "group:a", "group:gone", "group:"))
        assertNull(moved(emptyList(), "group:a", "group:b", "group:"))
    }

    @Test fun contract_aSavedGroupOrderPutsNamedGroupsFirstAndKeepsTheRest() {
        val groups = listOf(group("a"), group("b"), group("c"), group("d"))
        fun order(vararg ids: String) = ProviderConfigOrder.reorder(groups, ids.toList()) { it.id }?.map { it.id }
        assertEquals(listOf("d", "c", "b", "a"), order("d", "c", "b", "a"))
        assertEquals(listOf("c", "a", "b", "d"), order("c"))
        assertEquals(listOf("b", "a", "c", "d"), order("gone", "b", "a"))
        // An order that changes nothing is not written.
        assertNull(order("a", "b", "c", "d"))
        assertNull(order())
        assertNull(order("gone"))
    }

    @Test fun contract_aMemberDragOverALongGroupKeepsEveryMemberOnce() {
        val members = (1..400).map { "m$it" }
        val order = reorderedMembers(members + members.take(5), "m400", "m1")!!
        assertEquals(400, order.size)
        assertEquals(members.toSet(), order.toSet())
        assertEquals(listOf("m400", "m1", "m2"), order.take(3))
        var saved: ModelGroup? = group("g", *members.toTypedArray())
        assertTrue(editModelGroup("g", ModelGroupEdit.Order(order), { saved }, { saved = it }))
        assertEquals(order, saved?.memberEntryIds)
    }

    // Contract: default and fallback selection

    private val edits = ProviderCatalogEdits { 1234L }

    @Test fun contract_deletingAGroupClearsEverySlotAndPinThatNamedIt() {
        val source = config(groups = listOf(group("g"), group("keep"))).apply {
            defaultPrimaryGroupId = "g"; defaultSubGroupId = "g"; voiceInputGroupId = "g"
            voiceOutputGroupId = "g"; visionGroupId = "g"
            agentLoopGroupIds += listOf("keep", "g")
        }
        val after = edits.removeGroup(source, "g")
        assertEquals(listOf("keep"), after.modelGroups.map { it.id })
        assertNull(after.defaultPrimaryGroupId)
        assertNull(after.defaultSubGroupId)
        assertNull(after.voiceInputGroupId)
        assertNull(after.voiceOutputGroupId)
        assertNull(after.visionGroupId)
        assertEquals(listOf("keep"), after.agentLoopGroupIds)
        // No other group is promoted into the emptied slots.
        val other = edits.removeGroup(source.copy().apply { defaultPrimaryGroupId = "keep" }, "g")
        assertEquals("keep", other.defaultPrimaryGroupId)
    }

    @Test fun contract_deletingTheSameGroupTwiceRemovesNothingMore() {
        val source = config(groups = listOf(group("g"), group("keep"))).apply { defaultPrimaryGroupId = "keep" }
        val once = edits.removeGroup(source, "g")
        val twice = edits.removeGroup(once, "g")
        assertEquals(listOf("keep"), twice.modelGroups.map { it.id })
        assertEquals("keep", twice.defaultPrimaryGroupId)
    }

    @Test fun contract_routingAndFallbackEditsTouchOnlyTheirOwnField() {
        var saved: ModelGroup? = group("g", "a", "b").copy(defaultThinkingLevel = ThinkingLevel.HIGH, contextLimitTokens = 64_000)
        fun edit(change: ModelGroupEdit) = assertTrue(editModelGroup("g", change, { saved }, { saved = it }))
        assertEquals(RoutingStrategy.fallback, saved?.strategy)
        assertEquals(FallbackStrategy.default, saved?.fallbackStrategy)
        edit(ModelGroupEdit.Fallback(FallbackStrategy.always))
        edit(ModelGroupEdit.Strategy(RoutingStrategy.loadBalance))
        // The trigger is kept while load balancing hides it, and is back when fallback returns.
        assertEquals(FallbackStrategy.always, saved?.fallbackStrategy)
        edit(ModelGroupEdit.Strategy(RoutingStrategy.fallback))
        assertEquals(FallbackStrategy.always, saved?.fallbackStrategy)
        assertEquals(listOf("a", "b"), saved?.memberEntryIds)
        assertEquals(ThinkingLevel.HIGH, saved?.defaultThinkingLevel)
        assertEquals(64_000, saved?.contextLimitTokens)
    }

    // Contract: names of groups (Review Focus 1)

    @Test fun contract_groupsMayShareANameAndALongNameIsKeptWhole() {
        val long = "n".repeat(5_000)
        val first = ModelGroup(name = "Same")
        val second = ModelGroup(name = "Same")
        var current = edits.addGroup(config(), first)
        current = edits.addGroup(current, second)
        current = edits.addGroup(current, ModelGroup(name = long))
        assertEquals(listOf("Same", "Same", long), current.modelGroups.map { it.name })
        assertEquals(3, current.modelGroups.map { it.id }.toSet().size)
        // A new group is added last and takes no slot by itself.
        assertNull(current.defaultPrimaryGroupId)
    }

    @Test fun contract_aRenameIsStoredAsTypedSpacesAndLineBreaksIncluded() {
        var saved: ModelGroup? = group("g", name = "Before")
        assertTrue(editModelGroup("g", ModelGroupEdit.Name("  New\nname  "), { saved }, { saved = it }))
        assertEquals("  New\nname  ", saved?.name)
        // The edit itself does not refuse a blank name; the page does, before calling it.
        assertTrue(editModelGroup("g", ModelGroupEdit.Name(" "), { saved }, { saved = it }))
        assertEquals(" ", saved?.name)
    }

    // Contract: removing members (Review Focus 3)

    @Test fun contract_removingAMemberTwiceLeavesTheOthersAndNeverTouchesAManagedGroup() {
        var saved: ModelGroup? = group("g", "a", "b", "a", "c")
        var writes = 0
        fun remove() = editModelGroup("g", ModelGroupEdit.Remove(setOf("a")), { saved }, { saved = it; writes++ })
        assertTrue(remove())
        assertEquals(listOf("b", "c"), saved?.memberEntryIds)
        assertTrue(remove())
        assertEquals(listOf("b", "c"), saved?.memberEntryIds)
        assertEquals(2, writes)
        val managed = group("senko-managed-x", "a")
        assertFalse(editModelGroup(managed.id, ModelGroupEdit.Remove(setOf("a")), { managed }, { fail("read-only") }))
    }

    @Test fun contract_addingNothingStillWritesAndAddingKeepsOrder() {
        var saved: ModelGroup? = group("g", "a")
        var writes = 0
        assertTrue(editModelGroup("g", ModelGroupEdit.Add(emptySet()), { saved }, { saved = it; writes++ }))
        assertEquals(listOf("a"), saved?.memberEntryIds)
        assertTrue(editModelGroup("g", ModelGroupEdit.Add(linkedSetOf("c", "a", "b")), { saved }, { saved = it; writes++ }))
        assertEquals(listOf("a", "c", "b"), saved?.memberEntryIds)
        assertEquals(2, writes)
    }

    // Contract: the custom-model form's write (hole 16 holds its two fields)

    @Test fun contract_aCustomModelMayRepeatAnIdAndAListedModelMayNot() {
        val listed = entry("stub-1")
        val source = config(listOf(listed))
        val custom = ModelEntry("p", LLMModel("stub-1", "Stub one", "Stub"), isCustom = true)
        val withCustom = edits.addEntry(source, custom)!!
        assertEquals(listOf("stub-1", "stub-1"), withCustom.modelEntries.map { it.baseModel.id })
        val again = edits.addEntry(withCustom, custom.copy(uuid = "another"))!!
        assertEquals(3, again.modelEntries.size)
        // The same id from the provider's own list is refused, but only for the same provider.
        assertNull(edits.addEntry(source, ModelEntry("p", LLMModel("stub-1", "Stub one", "Stub"))))
        assertNotNull(edits.addEntry(source, ModelEntry("q", LLMModel("stub-1", "Stub one", "Stub"))))
    }

    @Test fun fix6_aLineBreakPastedIntoANewGroupsNameBecomesOneSpace() {
        assertEquals("Fast models", singleLineName("Fast models"))
        assertEquals("Fast models", singleLineName("Fast\nmodels"))
        assertEquals("Fast models", singleLineName("Fast \r\n\n models"))
        assertEquals(" Fast ", singleLineName("\nFast\n"))
        assertEquals("two  spaces", singleLineName("two  spaces"))
    }

    @Test fun fix11_theCustomModelFormRefusesAnIdWithSpacesInsideOrOneTheProviderHas() {
        val existing = listOf("stub-1", "stub-2")
        assertNull(customModelIdProblem("  stub-3 \n", existing))
        assertNull(customModelIdProblem("", existing))
        assertEquals(R.string.add_custom_model_error_spaces, customModelIdProblem("stub 3", existing))
        assertEquals(R.string.add_custom_model_error_spaces, customModelIdProblem(" stub\t3 ", existing))
        assertEquals(R.string.add_custom_model_error_duplicate, customModelIdProblem(" stub-1 ", existing))
    }

    @Test fun contract_aCustomModelIsStoredAsGivenWithNoLengthLimit() {
        val long = "m".repeat(4_000)
        val added = edits.addEntry(config(), ModelEntry("p", LLMModel(long, " spaced name ", "Stub"), isCustom = true))!!
        assertEquals(long, added.modelEntries.single().baseModel.id)
        assertEquals(" spaced name ", added.modelEntries.single().model.displayName)
        assertTrue(added.modelEntries.single().isUserModified)
    }

    // Contract: the model page's draft (the page that edits a custom model after it is added)

    private fun editorSave(entry: ModelEntry, change: (ModelEditorPolicy.Draft) -> ModelEditorPolicy.Draft): ModelEntry {
        val snapshot = ModelEditorAdapter.snapshot(entry)
        val draft = change(ModelEditorPolicy.evaluate("seed", snapshot).draft)
        return ModelEditorAdapter.apply(ModelEditorPolicy.evaluate("save", snapshot, draft).patch!!, entry)
    }

    @Test fun contract_theModelPageTrimsTheNameAndKeepsACustomIdAsTyped() {
        val custom = entry("stub-1", name = "Stub", custom = true)
        val saved = editorSave(custom) { it.copy(modelId = "  stub-2\n", displayName = "  Pasted name\n") }
        assertEquals("  stub-2\n", saved.baseModel.id)
        assertEquals("Pasted name", saved.model.displayName)
        // A blank name, or the reported name, clears the override.
        assertNull(editorSave(custom) { it.copy(displayName = "   ") }.overrides.displayName)
        assertNull(editorSave(custom) { it.copy(displayName = " Stub ") }.overrides.displayName)
        // A listed model's id cannot be changed through the draft.
        val listed = entry("stub-1")
        assertEquals("stub-1", editorSave(listed) { it.copy(modelId = "other") }.baseModel.id)
    }

    @Test fun contract_theModelPageKeepsOnlyPositiveNumbersThatFit() {
        val listed = entry("stub-1").let { it.copy(baseModel = it.baseModel.copy(maxOutputTokens = 1_000)) }
        fun tokens(text: String) = editorSave(listed) { it.copy(maxTokensText = text, contextWindowText = text) }.overrides
        assertEquals(2_000, tokens(" 2000 ").maxOutputTokens)
        assertEquals(2_000, tokens("2000").contextWindow)
        for (text in listOf("", "0", "-5", "12 34", "99999999999999999999", "1e3")) {
            assertNull(text, tokens(text).maxOutputTokens)
            assertNull(text, tokens(text).contextWindow)
        }
        fun warns(text: String): Boolean {
            val snapshot = ModelEditorAdapter.snapshot(listed)
            val draft = ModelEditorPolicy.evaluate("seed", snapshot).draft.copy(maxTokensText = text)
            return ModelEditorPolicy.evaluate("review", snapshot, draft).exceedsLimit
        }
        // Above the reported limit warns and still saves.
        assertTrue(warns("1001"))
        assertFalse(warns("1000"))
        assertFalse(warns(""))
        assertFalse(warns("99999999999999999999"))
        assertEquals(1_001, tokens("1001").maxOutputTokens)
    }

    // Contract: the models offered to a group (holes 14 and 15 feed this list)

    @Test fun contract_theGroupSlotDecidesWhichModelsMatch() {
        val plain = LLMModel("plain", "Plain", "Stub")
        val listens = LLMModel("listens", "Listens", "Stub", inputModalities = listOf("text", "audio"))
        val speaks = LLMModel("speaks", "Speaks", "Stub", outputModalities = listOf("audio"))
        val sees = LLMModel("sees", "Sees", "Stub", inputModalities = listOf("image"))
        val all = listOf(plain, listens, speaks, sees)
        assertEquals(listOf(listens), all.filter(PickerModalityFilter.AUDIO_INPUT::matches))
        assertEquals(listOf(speaks), all.filter(PickerModalityFilter.AUDIO_OUTPUT::matches))
        assertEquals(listOf(sees), all.filter(PickerModalityFilter.IMAGE_INPUT::matches))
        assertEquals(
            listOf(SystemVoiceEntries.asrOnline, SystemVoiceEntries.asrOffline),
            PickerModalityFilter.AUDIO_INPUT.systemEntries(),
        )
        assertEquals(listOf(SystemVoiceEntries.tts), PickerModalityFilter.AUDIO_OUTPUT.systemEntries())
        assertEquals(emptyList<ModelEntry>(), PickerModalityFilter.IMAGE_INPUT.systemEntries())
    }

    private fun sections(
        providers: List<ProviderInstance>,
        choices: List<ModelEntry>,
        query: String = "",
        collapsed: Set<String> = emptySet(),
        modality: PickerModalityFilter? = null,
        excluded: Set<String> = emptySet(),
    ) = modelEntrySections(providers, choices, query, collapsed, modality, excluded, "System label")

    @Test fun contract_hundredsOfModelsEachAppearOnceUnderTheirProvider() {
        val providers = listOf(provider("p"), provider("q"), provider("off", enabled = false), provider("empty"))
        val choices = (1..300).map { entry("p$it", "p") } + (1..300).map { entry("q$it", "q") } +
            (1..10).map { entry("off$it", "off") }
        val shown = sections(providers, choices, collapsed = setOf("p", "q", "off", "empty"))
        assertEquals(listOf("p", "q"), shown.map { it.provider.id })
        assertTrue(shown.all { it.collapsed })
        val ids = shown.flatMap { section -> section.choices.map { it.id } }
        assertEquals(600, ids.size)
        assertEquals(600, ids.toSet().size)
        assertEquals(choices.take(300).map { it.id }, shown[0].choices.map { it.id })
    }

    @Test fun contract_anEmptyOfferAndAnEmptySearchHaveNoSections() {
        assertEquals(0, sections(listOf(provider("p")), emptyList()).size)
        assertEquals(0, sections(emptyList(), listOf(entry("a"))).size)
        assertEquals(0, sections(listOf(provider("p")), listOf(entry("a")), query = "no such model").size)
    }

    @Test fun contract_aSearchOpensItsSectionsAndMatchesNameOrIdInAnyCase() {
        val choices = listOf(entry("alpha-1", name = "First"), entry("beta-2", name = "Second ALPHA"), entry("gamma", name = "Third"))
        val found = sections(listOf(provider("p")), choices, query = "ALPha", collapsed = setOf("p"))
        assertEquals(listOf("uuid-alpha-1", "uuid-beta-2"), found.single().choices.map { it.id })
        assertFalse(found.single().collapsed)
        // A query of spaces is no search.
        assertTrue(sections(listOf(provider("p")), choices, query = "  ", collapsed = setOf("p")).single().collapsed)
    }

    @Test fun contract_aVoiceSlotOffersTheSystemChoicesFirstExceptThoseAlreadyInTheGroup() {
        val listens = entry("listens", inputs = listOf("audio"))
        val plain = entry("plain")
        val offered = sections(
            listOf(provider("p")), listOf(listens, plain),
            modality = PickerModalityFilter.AUDIO_INPUT, excluded = setOf(SystemVoiceEntries.asrOnline.id),
        )
        assertEquals(2, offered.size)
        assertEquals("System label", offered[0].provider.label)
        assertEquals(listOf(SystemVoiceEntries.asrOffline.id), offered[0].choices.map { it.id })
        assertEquals(listOf(listens.id), offered[1].choices.map { it.id })
        // Without a slot there are no system choices.
        assertEquals(listOf("p"), sections(listOf(provider("p")), listOf(listens, plain)).map { it.provider.id })
    }

    // Contract: the thinking-rule form (Review Focus 1)

    private fun newDraft(seed: ThinkingRule = rule(label = "", id = "")) =
        ThinkingRuleDraft(ThinkingRuleEditorRequest(existingId = null, seed = seed, isNew = true))

    @Test fun contract_aNewRuleCannotBeSavedWithoutANameAndAPatternWhenScoped() {
        val empty = newDraft()
        assertFalse(empty.isValid)
        assertFalse(empty.copy(label = " \n\t ").isValid)
        assertTrue(empty.copy(label = "x").isValid)
        val scoped = empty.copy(label = "x", allModels = false)
        assertFalse(scoped.isValid)
        assertFalse(scoped.copy(pattern = "   ").isValid)
        assertTrue(scoped.copy(pattern = "*").isValid)
        // Back to every model: the leftover pattern no longer matters.
        assertTrue(scoped.copy(allModels = true).isValid)
    }

    @Test fun contract_aCustomPathRuleNeedsItsPathAndTheToggleFormatsFallBackToTheirDefault() {
        val named = newDraft().copy(label = "x")
        val custom = named.replaceFormat(FormatChoice.CUSTOM_PATH)
        assertFalse(custom.isValid)
        assertFalse(custom.copy(path = "  ", pathEdited = true).isValid)
        assertTrue(custom.copy(path = "a.b", pathEdited = true).isValid)
        val toggle = named.replaceFormat(FormatChoice.BOOLEAN_TOGGLE).copy(path = " ", pathEdited = true)
        assertTrue(toggle.isValid)
        assertEquals(ThinkingWireFormat.BooleanToggle("thinking"), toggle.saveValue.wireFormat)
        val extra = named.replaceFormat(FormatChoice.EXTRA_BODY_TOGGLE).copy(path = "", pathEdited = true)
        assertEquals(ThinkingWireFormat.ExtraBodyToggle("thinking.enabled"), extra.saveValue.wireFormat)
    }

    @Test fun contract_pastedSpacesAndLineBreaksAreCutFromTheEndsOfNameAndPatternOnly() {
        val draft = newDraft().copy(label = "  My\trule \n", allModels = false, pattern = "\n deep seek* \n")
        val saved = draft.saveValue
        assertEquals("My\trule", saved.label)
        assertEquals(ThinkingRule.Scope.ModelPattern("deep seek*"), saved.scope)
        // The path, the off value and the value at High are stored as typed.
        val custom = draft.replaceFormat(FormatChoice.CUSTOM_PATH)
            .copy(path = " a.b ", pathEdited = true, highValue = " hi ", sendOffValue = true, offValue = " none ", offEdited = true)
        assertEquals(
            ThinkingWireFormat.CustomPath(" a.b ", mapOf(ThinkingLevel.HIGH to " hi "), " none "),
            custom.saveValue.wireFormat,
        )
    }

    @Test fun contract_aNewRuleIsWrittenOnceAsACustomRuleWithNoIdEvenWhenItsNameIsTaken() {
        val existing = rule(label = "Same", id = "one")
        val long = "r".repeat(3_000)
        val seedFromBuiltIn = rule(label = "Same", id = "ignored", kind = ThinkingRule.Kind.OFFICIAL_VENDOR)
        val written = mutableListOf<Pair<ThinkingRule, String?>>()
        assertTrue(commitThinkingRule(newDraft(seedFromBuiltIn), { listOf(existing) }, { value, id -> written += value to id }))
        assertTrue(commitThinkingRule(newDraft().copy(label = long), { listOf(existing) }, { value, id -> written += value to id }))
        assertEquals(2, written.size)
        assertEquals(listOf<String?>(null, null), written.map { it.second })
        assertEquals(listOf("Same", long), written.map { it.first.label })
        assertTrue(written.all { it.first.id == "" && it.first.kind == ThinkingRule.Kind.CUSTOM })
    }

    @Test fun contract_nothingIsWrittenForAnInvalidRuleOrBeforeSave() {
        var reads = 0
        val invalid = newDraft().copy(label = " ")
        assertFalse(commitThinkingRule(invalid, { reads++; emptyList() }, { _, _ -> fail("invalid rule written") }))
        assertEquals(0, reads)
        // Building and editing a draft touches nothing; only the commit reads and writes.
        newDraft().copy(label = "typed").replaceFormat(FormatChoice.QWEN_DUAL).saveValue
    }

    @Test fun contract_theFormatMenuOffersTheseEightInThisOrder() {
        assertEquals(
            listOf(
                "OMIT", "REASONING_EFFORT", "REASONING_EFFORT_NESTED", "BOOLEAN_TOGGLE",
                "EXTRA_BODY_TOGGLE", "DEEPSEEK_SIBLING", "QWEN_DUAL", "CUSTOM_PATH",
            ),
            FormatChoice.entries.map { it.name },
        )
        val formats = listOf(
            ThinkingWireFormat.OmitEverything, ThinkingWireFormat.ReasoningEffort("none"),
            ThinkingWireFormat.ReasoningEffortNested(null), ThinkingWireFormat.BooleanToggle("p"),
            ThinkingWireFormat.ExtraBodyToggle("p"), ThinkingWireFormat.DeepSeekSibling,
            ThinkingWireFormat.QwenDual, ThinkingWireFormat.CustomPath("p", emptyMap(), null),
        )
        assertEquals(FormatChoice.entries.toList(), formats.map(FormatChoice::from))
        // Choosing an entry and reading it back is the identity.
        for (choice in FormatChoice.entries) assertEquals(choice, newDraft().replaceFormat(choice).choice)
    }

    // Contract: which rule a model hits (hole 19 shows this line)

    private val words: RuleText = { id, args -> "$id" + args.joinToString("") { "|$it" } }
    private fun hit(custom: List<ThinkingRule>, builtIns: List<ThinkingRule>, model: String) =
        resolveHitDescription(custom, builtIns, model, words)?.substringAfter('|')

    @Test fun contract_theFirstMatchingRuleWinsCustomRulesBeforeBuiltIns() {
        val everything = rule(label = "everything")
        val deep = rule(label = "deep", scope = ThinkingRule.Scope.ModelPattern("deep*"))
        val exact = rule(label = "exact", scope = ThinkingRule.Scope.ModelPattern("deepseek-v4"))
        val builtIn = rule(label = "built-in", scope = ThinkingRule.Scope.ModelPattern("deep*"), kind = ThinkingRule.Kind.OFFICIAL_VENDOR)
        // List order decides, not how specific a pattern is.
        assertEquals("deepseek-v4|1|deep", hit(listOf(deep, exact), listOf(builtIn), "deepseek-v4"))
        assertEquals("deepseek-v4|1|exact", hit(listOf(exact, deep), listOf(builtIn), "deepseek-v4"))
        assertEquals("deepseek-v4|1|everything", hit(listOf(everything, exact), listOf(builtIn), "deepseek-v4"))
        // A built-in is reached only when no custom rule matches, and its position counts the custom rules.
        assertEquals("deepseek-v4|3|built-in", hit(listOf(rule(label = "q", scope = ThinkingRule.Scope.ModelPattern("qwen*")), rule(label = "g", scope = ThinkingRule.Scope.ModelPattern("gpt*"))), listOf(builtIn), "deepseek-v4"))
        assertEquals("deepseek-v4|1|built-in", hit(emptyList(), listOf(builtIn, everything), "deepseek-v4"))
        assertNull(hit(emptyList(), emptyList(), "deepseek-v4"))
    }

    @Test fun contract_patternsIgnoreCaseAndTreatDotsAndHyphensAlike() {
        val dotted = rule(label = "dotted", scope = ThinkingRule.Scope.ModelPattern("Model.4*"))
        assertEquals("model-4-mini|1|dotted", hit(listOf(dotted), emptyList(), "model-4-mini"))
        assertEquals("MODEL.4|1|dotted", hit(listOf(dotted), emptyList(), "MODEL.4"))
        assertNull(hit(listOf(dotted), emptyList(), "model-5"))
        // A pattern without a star must match the whole id.
        assertNull(hit(listOf(rule(label = "whole", scope = ThinkingRule.Scope.ModelPattern("model"))), emptyList(), "model-4"))
    }

    // Contract: deleting and moving rules (Review Focus 3)

    @Test fun contract_aRuleRowActsOnlyWhileTheListIsTrusted() {
        val saved = rule(label = "a", id = "a")
        assertEquals("a", actionableRuleId(saved, readFailed = false))
        assertNull(actionableRuleId(saved, readFailed = true))
        assertNull(actionableRuleId(saved.copy(id = " "), readFailed = false))
    }

    @Test fun contract_aDeleteReloadsTheListSoASecondTapFindsNoRow() {
        val a = rule(label = "a", id = "a")
        val b = rule(label = "b", id = "b")
        val stored = mutableListOf(a, b)
        var deletes = 0
        val shown = ThinkingRulesSnapshot(custom = stored.toList())
        val after = shown.afterMutation({ stored.remove(a); deletes++ }, { ThinkingRulesSnapshot(custom = stored.toList()) })
        assertEquals(listOf(b), after.custom)
        assertFalse(after.readFailed)
        assertEquals(1, deletes)
        // A failed delete keeps the rows but stops them acting until Retry.
        val failed = shown.afterMutation({ error("storage failed") }, { fail("must not reload"); shown })
        assertEquals(listOf(a, b), failed.custom)
        assertTrue(failed.readFailed)
        assertNull(actionableRuleId(a, failed.readFailed))
    }
}
