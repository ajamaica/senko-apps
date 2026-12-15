package com.usesenko.app.ui.components

import androidx.activity.ComponentActivity
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.runtime.*
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.SemanticsActions
import androidx.compose.ui.test.*
import androidx.compose.ui.test.junit4.createAndroidComposeRule
import androidx.compose.ui.text.TextLayoutResult
import androidx.compose.ui.unit.Density
import androidx.compose.ui.unit.dp
import androidx.room.Room
import androidx.test.ext.junit.runners.AndroidJUnit4
import com.usesenko.app.R
import com.usesenko.app.data.db.ProviderDatabase
import com.usesenko.app.data.model.*
import com.usesenko.app.data.repository.ProviderRepository
import com.usesenko.app.ui.settings.AddAgentLoopModelsScreen
import com.usesenko.app.ui.settings.AddModelsToGroupScreen
import com.usesenko.app.ui.theme.SenkoTheme
import java.util.UUID
import org.junit.Assert.*
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith

@RunWith(AndroidJUnit4::class)
class ModelEntryPickerUiTest {
    @get:Rule val compose = createAndroidComposeRule<ComponentActivity>()
    private val vendor = ProviderInstance("fixture", "Fixture vendor", ProviderType.openAI, ProviderCredential.apiKey)
    private fun entry(id: String, label: String = id, provider: String = vendor.id,
        inputs: List<String>? = null, outputs: List<String>? = null) = ModelEntry(provider,
        LLMModel(id, label, "fixture", inputModalities = inputs, outputModalities = outputs), uuid = "$provider/$id")
    private fun text(id: Int) = compose.activity.getString(id)
    private fun row(entry: ModelEntry) = compose.onNodeWithTag("model-picker:entry:${entry.id}")
    private fun search(value: String) = compose.onNodeWithTag("model-picker:search").performTextReplacement(value)

    private fun show(choices: List<ModelEntry>, collapsed: MutableState<Set<String>> = mutableStateOf(emptySet()),
        selected: MutableState<Set<String>> = mutableStateOf(emptySet()),
        query: MutableState<String> = mutableStateOf(""), filter: PickerModalityFilter? = null,
        excluded: Set<String> = emptySet(), test: ((ModelEntry) -> Unit)? = null,
        narrow: Boolean = false) {
        compose.setContent {
            val density = LocalDensity.current
            CompositionLocalProvider(LocalDensity provides Density(density.density, if (narrow) 2f else density.fontScale)) {
                SenkoTheme {
                    LazyColumn(Modifier.width(if (narrow) 230.dp else 390.dp).height(500.dp).testTag("picker-list")) {
                        modelEntryPickerItems(listOf(vendor), choices, selected.value,
                            { id -> selected.value = if (id in selected.value) selected.value - id else selected.value + id },
                            query, collapsed, R.string.add_models_to_group_all_in_group,
                            R.string.add_models_to_group_no_match, R.string.add_models_to_group_search_models,
                            R.string.add_models_to_group_clear, test, filter, excluded, "Local system")
                    }
                }
            }
        }
    }

    @Test fun projectionHonorsOrderingOverridesAndCallerEligibility() {
        val disabled = vendor.copy(id = "off", isEnabled = false)
        val second = vendor.copy(id = "two", label = "Second")
        val hidden = entry("original", "Old").copy(isHidden = true,
            overrides = ModelOverrides(displayName = "中文 Voice", inputModalities = listOf("AUDIO_INPUT")))
        val choices = listOf(entry("orphan", provider = "missing"), entry("disabled", provider = "off"),
            entry("other", provider = "two", inputs = listOf("audio")), hidden, entry("text"))
        fun sections(query: String = "", filter: PickerModalityFilter? = null) = modelEntrySections(
            listOf(second, disabled, vendor), choices, query, setOf(vendor.id), filter, emptySet(), "Local system")
        assertEquals(listOf("two", "fixture"), sections().map { it.provider.id })
        assertEquals(listOf(hidden.id, "fixture/text"), sections().last().choices.map { it.id })
        assertTrue(sections().last().collapsed)
        assertEquals(hidden.id, sections("中文 vOiCe").single().choices.single().id)
        assertFalse(sections("ORIGINAL").single().collapsed)
        assertTrue(sections(" Voice ").isEmpty())
        assertEquals(sections(), sections("  "))
        assertEquals(listOf("Local system", "Second", "Fixture vendor"),
            sections(filter = PickerModalityFilter.AUDIO_INPUT).map { it.provider.label })
        assertTrue(sections(filter = PickerModalityFilter.IMAGE_INPUT).isEmpty())
    }

    @Test fun systemScopesExclusionsAndBadgeContracts() {
        fun system(filter: PickerModalityFilter, excluded: Set<String> = emptySet(), query: String = "") =
            modelEntrySections(emptyList(), emptyList(), query, emptySet(), filter, excluded, "System").flatMap { it.choices }
        assertEquals(listOf(SystemVoiceEntries.asrOnline, SystemVoiceEntries.asrOffline), system(PickerModalityFilter.AUDIO_INPUT))
        assertEquals(listOf(SystemVoiceEntries.asrOffline), system(PickerModalityFilter.AUDIO_INPUT, setOf(SystemVoiceEntries.asrOnline.id)))
        assertEquals(listOf(SystemVoiceEntries.tts), system(PickerModalityFilter.AUDIO_OUTPUT))
        assertTrue(system(PickerModalityFilter.IMAGE_INPUT).isEmpty())
        assertEquals(listOf(SystemVoiceEntries.asrOffline), system(PickerModalityFilter.AUDIO_INPUT, query = "OFFLINE"))
        val model = entry("all", inputs = listOf("PDF", "AUDIO_INPUT", "image", "image", "video", "text"),
            outputs = listOf("PDF", "VIDEO_OUTPUT", "audio", "IMAGE_OUTPUT")).model
        assertEquals(listOf("img", "audio", "video", "pdf", "img-out", "audio-out", "video-out"), modalityBadges(model))
        assertTrue(modalityBadges(entry("text").model).isEmpty())
        assertEquals(providerDotColor(ProviderType.openAI), providerDotColor(ProviderType.openAIResponses))
        assertEquals(providerDotColor(null), providerDotColor(ProviderType.unsupported))
    }

    @Test fun searchExpandsWithoutLosingCollapseOrSelection() {
        val first = entry("alpha", "Alpha")
        val second = entry("beta", "中文 Beta")
        val collapsed = mutableStateOf(setOf(vendor.id))
        val selected = mutableStateOf(emptySet<String>())
        show(listOf(first, second), collapsed, selected)
        row(first).assertIsOff().performClick().assertIsOn()
        row(second).assertDoesNotExist()
        compose.onNodeWithText(compose.activity.resources.getQuantityString(R.plurals.model_picker_models_count, 2, 2)).assertExists()
        search("BETA")
        row(second).assertIsOff().performClick().assertIsOn()
        compose.runOnIdle { assertEquals(setOf(vendor.id), collapsed.value); assertEquals(setOf(first.id, second.id), selected.value) }
        compose.onNodeWithContentDescription(text(R.string.add_models_to_group_clear)).performClick()
        row(first).assertIsOn()
        row(second).assertDoesNotExist()
        compose.onNodeWithTag("model-picker:provider:${vendor.id}").performClick()
        row(second).assertIsOn()
        search("unmatched")
        compose.onNodeWithText(text(R.string.add_models_to_group_no_match)).assertExists()
    }

    @Test fun quickTestIsSeparateAndSystemRowsHaveNone() {
        val cloud = entry("voice", "Cloud voice", inputs = listOf("audio"))
        val selected = mutableStateOf(emptySet<String>())
        var tested: ModelEntry? = null
        show(listOf(cloud), selected = selected, filter = PickerModalityFilter.AUDIO_INPUT, test = { tested = it })
        compose.onNodeWithTag("model-picker:test:${SystemVoiceEntries.asrOnline.id}").assertDoesNotExist()
        row(SystemVoiceEntries.asrOnline).performClick().assertIsOn()
        compose.onNodeWithTag("picker-list").performScrollToKey("model-picker:entry:${cloud.id}")
        compose.onNodeWithTag("model-picker:test:${cloud.id}").performClick()
        compose.runOnIdle { assertEquals(cloud, tested); assertEquals(setOf(SystemVoiceEntries.asrOnline.id), selected.value) }
        row(cloud).assertIsOff().performClick().assertIsOn()
    }

    @Test fun thousandModelCatalogUsesIndependentLazyRows() {
        val choices = (0 until 1000).map { entry("model-$it", "Model $it") }
        val selected = mutableStateOf(emptySet<String>())
        show(choices, selected = selected)
        row(choices.first()).assertExists()
        row(choices.last()).assertDoesNotExist()
        compose.onNodeWithTag("picker-list").performScrollToKey("model-picker:entry:${choices.last().id}")
        row(choices.last()).assertIsDisplayed().performClick().assertIsOn()
        row(choices.first()).assertDoesNotExist()
        compose.runOnIdle { assertEquals(setOf(choices.last().id), selected.value) }
    }

    @Test fun badgesStayOnOneLineAtLargeFontInNarrowRow() {
        val value = entry("long-model-identifier", "Narrow model", inputs = listOf("image", "audio", "video", "pdf"),
            outputs = listOf("image", "audio", "video"))
        show(listOf(value), narrow = true)
        compose.onNodeWithTag("picker-list").performScrollToKey("model-picker:entry:${value.id}")
        for (badge in listOf("img", "audio", "video", "pdf", "img-out", "audio-out", "video-out")) {
            val layouts = mutableListOf<TextLayoutResult>()
            compose.onNodeWithText(badge, useUnmergedTree = true).performSemanticsAction(SemanticsActions.GetTextLayoutResult) { it(layouts) }
            assertEquals(1, layouts.single().lineCount)
            val layout = layouts.single()
            // Compose retains the wider measured paragraph after shrinking the
            // intrinsic Text box. Inspect painted line bounds, not paragraph width.
            assertTrue("$badge extends beyond its text box", layout.getLineRight(0) <= layout.size.width + 0.5f)
            assertTrue("$badge is clipped vertically", layout.getLineBottom(0) <= layout.size.height + 0.5f)
            assertTrue("$badge extends left of its text box", layout.getLineLeft(0) >= -0.5f)
        }
    }

    private fun withRepository(block: (ProviderRepository) -> Unit) {
        val context = compose.activity
        val name = "entry-picker-" + UUID.randomUUID()
        val db = Room.inMemoryDatabaseBuilder(context, ProviderDatabase::class.java).build()
        val repo = ProviderRepository(context, context.getSharedPreferences(name, 0), db.providerConfigDao(), false)
        try { repo.addInstance(vendor); block(repo) }
        finally { db.close(); context.deleteSharedPreferences(name) }
    }

    @Test fun groupHostPersistsExactSystemSelectionWithoutDuplicates() = withRepository { repo ->
        val group = ModelGroup("fixture-group", "Voice group", mutableListOf(SystemVoiceEntries.asrOnline.id))
        repo.addGroup(group); repo.voiceInputGroupId = group.id
        var closed = 0
        compose.setContent { SenkoTheme { AddModelsToGroupScreen(group.id, repo) { closed++ } } }
        row(SystemVoiceEntries.asrOnline).assertDoesNotExist()
        row(SystemVoiceEntries.asrOffline).performClick()
        compose.onNodeWithText(compose.activity.getString(R.string.add_models_to_group_add_count, 1)).performClick()
        compose.runOnIdle {
            assertEquals(listOf(SystemVoiceEntries.asrOnline.id, SystemVoiceEntries.asrOffline.id),
                repo.config.value.modelGroups.first { it.id == group.id }.memberEntryIds)
            assertEquals(1, closed)
        }
    }

    @Test fun agentLoopHostExcludesExistingAndAddsSelectedIdentity() = withRepository { repo ->
        val pinned = entry("pinned", "Pinned fixture")
        val grouped = entry("grouped", "Grouped fixture")
        val offered = entry("offered", "Offered fixture")
        listOf(pinned, grouped, offered).forEach(repo::addEntry)
        val group = ModelGroup("pinned-group", "Pinned group", mutableListOf(grouped.id))
        repo.addGroup(group); repo.addAgentLoopGroup(group.id); repo.addAgentLoopEntry(pinned.id)
        assertEquals(offered, repo.config.value.modelEntries.first { it.id == offered.id })
        var closed = 0
        compose.setContent { SenkoTheme { AddAgentLoopModelsScreen(repo) { closed++ } } }
        search("fixture")
        row(pinned).assertDoesNotExist(); row(grouped).assertDoesNotExist()
        compose.onNode(hasScrollToIndexAction()).performScrollToKey("model-picker:entry:${offered.id}")
        row(offered).performClick()
        compose.onNodeWithText(compose.activity.getString(R.string.add_models_to_group_add_count, 1)).performClick()
        compose.runOnIdle {
            assertTrue(offered.id in repo.config.value.agentLoopModelEntryIds)
            assertFalse(grouped.id in repo.config.value.agentLoopModelEntryIds)
            assertEquals(1, closed)
        }
    }
}
