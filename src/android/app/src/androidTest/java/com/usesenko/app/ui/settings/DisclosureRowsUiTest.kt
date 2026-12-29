package com.usesenko.app.ui.settings

import androidx.activity.ComponentActivity
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.ui.Modifier
import androidx.compose.ui.semantics.SemanticsActions
import androidx.compose.ui.semantics.getOrNull
import androidx.compose.ui.test.*
import androidx.compose.ui.test.junit4.createAndroidComposeRule
import androidx.compose.ui.unit.dp
import androidx.test.ext.junit.runners.AndroidJUnit4
import com.usesenko.app.R
import java.util.UUID
import com.usesenko.app.ui.chat.ModelPickerSheet
import com.usesenko.app.data.repository.ProviderRepository
import com.usesenko.app.data.db.ProviderDatabase
import androidx.room.Room
import com.usesenko.app.data.db.ChatDao
import com.usesenko.app.data.db.UsageRecord
import com.usesenko.app.data.model.*
import com.usesenko.app.ui.chat.ChatOptionsSection
import com.usesenko.app.ui.theme.LocalReduceMotion
import com.usesenko.app.ui.theme.SenkoMotion
import com.usesenko.app.ui.theme.SenkoTheme
import java.lang.reflect.Proxy
import org.junit.Assert.*
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith

/** Rows that open in place: the detail is revealed, and closed it is not there. */
@RunWith(AndroidJUnit4::class)
class DisclosureRowsUiTest {
    @get:Rule val compose = createAndroidComposeRule<ComponentActivity>()

    private fun text(id: Int) = compose.activity.getString(id)

    /** A row, the detail it opens, and what follows: its top tells how much of the detail is showing. */
    private class Site(val row: String, val detail: String, val after: String)

    private fun show(reduceMotion: Boolean, content: @Composable () -> Unit) = compose.setContent {
        SenkoTheme { CompositionLocalProvider(LocalReduceMotion provides reduceMotion, content = content) }
    }

    private fun providerRow(reduceMotion: Boolean): Site {
        val effects = ProviderSetupSession.Effects(login = { _, _ -> error("No live login") }, discard = {}, save = {})
        show(reduceMotion) {
            ProviderSetupForm(ProviderType.openAI, ProviderCredential.apiKey, emptyList(), effects, onBack = {}, onSaved = {})
        }
        return Site(text(R.string.add_provider_connection_options), text(R.string.add_provider_custom_api_base_optional),
            text(R.string.provider_list_add_provider))
    }

    private fun optionsSection(reduceMotion: Boolean): Site {
        show(reduceMotion) {
            Column(Modifier.verticalScroll(rememberScrollState())) {
                ChatOptionsSection("Options fixture") { Text("Inside", Modifier.height(200.dp)) }
                Text("Following")
            }
        }
        return Site("Options fixture", "Inside", "Following")
    }

    private fun usageRow(reduceMotion: Boolean): Site {
        fun usage(name: String, input: Int) = UsageRecord(modelId = name, modelDisplayName = name, providerType = null,
            hasSnapshot = true, tokenUsage = """{"inputTokens":$input,"outputTokens":0}""", createdAt = 0, sessionId = "fixture")
        // The busier model is listed first, so the other one is what follows it.
        val rows = listOf(usage("Model fixture", 100), usage("Model following", 1))
        val dao = Proxy.newProxyInstance(ChatDao::class.java.classLoader, arrayOf(ChatDao::class.java)) { _, method, _ ->
            if (method.name == "allUsageRecords") rows else error("Not used: ${method.name}")
        } as ChatDao
        show(reduceMotion) { UsageStatsScreen(dao, providerConfig = null, onBack = {}) }
        // The page adds its records up on a background thread, which a busy machine can hold back for seconds.
        compose.waitUntil(30_000) { compose.onAllNodesWithText("Model fixture").fetchSemanticsNodes().isNotEmpty() }
        return Site("Model fixture", text(R.string.usage_detail_input), "Model following")
    }

    private fun row(site: Site) = compose.onNode(hasText(site.row) and hasClickAction())
    private fun followingTop(site: Site) = compose.onNodeWithText(site.after).getUnclippedBoundsInRoot().top.value
    private fun detail(site: Site) = compose.onAllNodesWithText(site.detail, useUnmergedTree = true).fetchSemanticsNodes().size
    private fun clickLabel(site: Site) = row(site).fetchSemanticsNode().config.getOrNull(SemanticsActions.OnClick)?.label

    private fun movement(site: Site) {
        row(site).performScrollTo()
        val closed = followingTop(site)
        assertEquals("closed content is not there", 0, detail(site))
        val closedLabel = clickLabel(site)
        row(site).performClick()
        compose.waitForIdle()
        val full = followingTop(site)
        assertTrue("$full dp open, $closed dp closed", full > closed)
        val openLabel = clickLabel(site)
        row(site).performClick()
        compose.waitForIdle()
        assertEquals(closed, followingTop(site), 0.5f)

        compose.mainClock.autoAdvance = false
        row(site).performClick()
        repeat(3) { compose.mainClock.advanceTimeByFrame() }
        val started = followingTop(site)
        assertTrue("$started dp just after opening, between $closed and $full", started > closed && started < full)
        compose.mainClock.advanceTimeBy(SenkoMotion.EMPHASIZED + 32L)
        assertEquals(full, followingTop(site), 0.5f)

        row(site).performClick()
        val closing = SenkoMotion.exitOf(SenkoMotion.EMPHASIZED)
        compose.mainClock.advanceTimeBy(closing - 48L)
        assertTrue("still closing", detail(site) > 0)
        compose.mainClock.advanceTimeBy(96L)
        assertEquals("closed after $closing ms", 0, detail(site))
        assertEquals(closed, followingTop(site), 0.5f)

        assertEquals(text(R.string.show), closedLabel)
        assertEquals(text(R.string.hide), openLabel)
    }

    private fun atOnce(site: Site) {
        row(site).performScrollTo()
        val closed = followingTop(site)
        row(site).performClick()
        compose.waitForIdle()
        val full = followingTop(site)
        row(site).performClick()
        compose.waitForIdle()

        compose.mainClock.autoAdvance = false
        row(site).performClick()
        repeat(2) { compose.mainClock.advanceTimeByFrame() }
        assertEquals(full, followingTop(site), 0.5f)
        row(site).performClick()
        repeat(2) { compose.mainClock.advanceTimeByFrame() }
        assertEquals(0, detail(site))
        assertEquals(closed, followingTop(site), 0.5f)
    }

    /** Closed it offers to expand and open it offers to collapse, on the node that takes the tap. */
    private fun states(toggle: () -> SemanticsNodeInteraction, detail: () -> Int) {
        fun offers(open: Boolean) {
            val config = toggle().fetchSemanticsNode().config
            assertEquals("expand, open=$open", !open, SemanticsActions.Expand in config)
            assertEquals("collapse, open=$open", open, SemanticsActions.Collapse in config)
            assertTrue("same node as the click", SemanticsActions.OnClick in config)
        }
        offers(open = false)
        toggle().performSemanticsAction(SemanticsActions.Expand)
        compose.waitForIdle()
        offers(open = true)
        assertTrue("expand opens", detail() > 0)
        toggle().performSemanticsAction(SemanticsActions.Collapse)
        compose.waitForIdle()
        offers(open = false)
        assertEquals("collapse closes", 0, detail())
    }

    private fun states(site: Site) = states({ row(site) }, { detail(site) })

    @Test fun providerOptionsStateWhetherOpen() = states(providerRow(reduceMotion = false))
    @Test fun chatOptionsSectionStatesWhetherOpen() = states(optionsSection(reduceMotion = false))
    @Test fun usageRowStatesWhetherOpen() = states(usageRow(reduceMotion = false))

    /** Two groups of one model each. A model's name shows once as its group's subtitle, twice while the group is open. */
    private fun modelPicker(check: () -> Unit) {
        val context = compose.activity
        val name = "picker-" + UUID.randomUUID()
        val db = Room.inMemoryDatabaseBuilder(context, ProviderDatabase::class.java).build()
        val repo = ProviderRepository(context, context.getSharedPreferences(name, 0), db.providerConfigDao(), false)
        val entries = listOf("Alpha model", "Beta model").map { ModelEntry("fixture", LLMModel(it, it, "Fixture")) }
        val groups = entries.zip(listOf("Alpha group", "Beta group")) { entry, group ->
            ModelGroup(name = group, memberEntryIds = mutableListOf(entry.id))
        }
        val config = ProviderConfig(modelEntries = entries.toMutableList(), modelGroups = groups.toMutableList())
        try {
            show(reduceMotion = false) {
                ModelPickerSheet(groups, selectedGroupId = null, activeEntryId = null, defaultPrimaryGroupId = null,
                    config = config, providerRepository = repo, onSelectGroup = {}, onSelectGroupEntry = { _, _ -> },
                    onSelectEntry = {}, onDismiss = {})
            }
            check()
        } finally {
            db.close(); context.deleteSharedPreferences(name)
        }
    }

    private fun shows(value: String) = compose.onAllNodesWithText(value, useUnmergedTree = true).fetchSemanticsNodes().size
    private fun firstGroupButton() = compose.onAllNodesWithContentDescription(
        compose.activity.resources.getQuantityString(R.plurals.model_picker_show_models, 1, 1))[0]

    @Test fun modelGroupButtonStatesWhetherOpen() = modelPicker {
        states({ firstGroupButton() }, { shows("Alpha model") - 1 })
    }

    @Test fun aSearchThatChangesTheFirstGroupPlaysNoReveal() = modelPicker {
        firstGroupButton().performClick()
        compose.waitForIdle()
        assertEquals(2, shows("Alpha model"))
        compose.mainClock.autoAdvance = false
        compose.onNode(hasSetTextAction()).performTextInput("Beta")
        repeat(3) {
            compose.mainClock.advanceTimeByFrame()
            assertEquals("Beta group was never opened", 1, shows("Beta model"))
        }
    }

    @Test fun providerOptionsMove() = movement(providerRow(reduceMotion = false))
    @Test fun providerOptionsLandAtOnce() = atOnce(providerRow(reduceMotion = true))
    @Test fun chatOptionsSectionMoves() = movement(optionsSection(reduceMotion = false))
    @Test fun chatOptionsSectionLandsAtOnce() = atOnce(optionsSection(reduceMotion = true))
    @Test fun usageRowMoves() = movement(usageRow(reduceMotion = false))
    @Test fun usageRowLandsAtOnce() = atOnce(usageRow(reduceMotion = true))
}
