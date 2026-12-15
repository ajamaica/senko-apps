package com.usesenko.app.ui.settings

import androidx.activity.ComponentActivity
import androidx.compose.runtime.mutableStateOf
import androidx.compose.ui.test.*
import androidx.compose.ui.test.junit4.createAndroidComposeRule
import androidx.room.Room
import androidx.test.ext.junit.runners.AndroidJUnit4
import com.usesenko.app.R
import com.usesenko.app.data.db.ProviderDatabase
import com.usesenko.app.data.model.ModelGroup
import com.usesenko.app.data.repository.ProviderRepository
import com.usesenko.app.ui.theme.SenkoTheme
import java.util.UUID
import kotlinx.coroutines.launch
import org.junit.Assert.*
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith

@RunWith(AndroidJUnit4::class)
class ModelGroupSettingsUiTest {
    @get:Rule val compose = createAndroidComposeRule<ComponentActivity>()

    private fun repository(check: (ProviderRepository, androidx.compose.runtime.MutableState<Boolean>) -> Unit) {
        val context = compose.activity
        val name = "model-group-ui-" + UUID.randomUUID()
        val database = Room.inMemoryDatabaseBuilder(context, ProviderDatabase::class.java).build()
        val repo = ProviderRepository(context, context.getSharedPreferences(name, 0), database.providerConfigDao(), false)
        val visible = mutableStateOf(true)
        try { check(repo, visible) }
        finally {
            compose.runOnIdle { visible.value = false }
            database.close(); context.deleteSharedPreferences(name)
        }
    }

    @Test fun actualScreenRestoresLegacyContextAndReflectsExternalUpdate() = repository { repo, visible ->
        val group = ModelGroup(id = UUID.randomUUID().toString(), name = "Context fixture", contextLimitTokens = 350_000)
        repo.addGroup(group)
        compose.setContent { SenkoTheme { if (visible.value) ModelGroupDetailScreen(group.id, repo, {}, {}) } }
        val toggle = compose.activity.getString(R.string.model_group_detail_limit_context_window)
        compose.onNode(hasScrollToIndexAction()).performScrollToNode(hasText(toggle))
        compose.onNodeWithText(toggle).performClick()
        compose.runOnIdle { assertNull(repo.group(group.id)?.contextLimitTokens) }
        compose.onNodeWithText(toggle).performClick()
        compose.onNodeWithText("350K").performScrollTo().assertExists()
        compose.runOnIdle {
            assertEquals(350_000, repo.group(group.id)?.contextLimitTokens)
            repo.updateGroup(repo.group(group.id)!!.copy(contextLimitTokens = 64_000))
        }
        compose.onNodeWithText("64K").assertExists()
    }

    @Test fun firstGroupInEmptyConfigurationBecomesPrimary() = repository { repo, visible ->
        assertTrue(repo.config.value.modelGroups.isEmpty())
        assertNull(repo.defaultPrimaryGroupId)
        val name = "First group ${UUID.randomUUID()}"
        var created: String? = null
        compose.setContent { SenkoTheme { if (visible.value) ModelGroupsScreen(repo, {}, { created = it }) } }
        compose.onNodeWithContentDescription(compose.activity.getString(R.string.model_groups_new_group)).performClick()
        compose.onNodeWithText(compose.activity.getString(R.string.model_groups_group_name)).performTextInput(name)
        compose.onNodeWithText(compose.activity.getString(R.string.model_groups_create)).performClick()
        compose.runOnIdle {
            assertNotNull(created)
            assertEquals(name, repo.group(created!!)?.name)
            // The handler reads the updated collected config after addGroup.
            assertEquals(created, repo.defaultPrimaryGroupId)
        }
    }

    // Seen in a screenshot: the member count of a group row was English in every language.

    @Test fun aGroupRowCountsItsModelsInTheAppLanguage() = repository { repo, visible ->
        repo.addGroup(ModelGroup(id = UUID.randomUUID().toString(), name = "Arabic fixture"))
        val configuration = android.content.res.Configuration(compose.activity.resources.configuration)
            .apply { setLocale(java.util.Locale.forLanguageTag("ar")) }
        val arabic = compose.activity.createConfigurationContext(configuration)
        compose.setContent {
            androidx.compose.runtime.CompositionLocalProvider(
                androidx.compose.ui.platform.LocalContext provides arabic,
                androidx.compose.ui.platform.LocalConfiguration provides configuration,
            ) { SenkoTheme { if (visible.value) ModelGroupsScreen(repo, {}, {}) } }
        }
        val none = arabic.resources.getQuantityString(R.plurals.model_picker_models_count, 0, 0)
        compose.onNode(hasText(none, substring = true)).assertExists()
        assertEquals(0, compose.onAllNodes(hasText("0 models", substring = true)).fetchSemanticsNodes().size)
    }

    // Fixed after the rewrite (settings-models-holes.md, known bug 6): the New group dialog.

    @Test fun theNewGroupNameOutlivesRecreationAndTheKeyboardsDoneCreatesIt() = repository { repo, visible ->
        val restoration = androidx.compose.ui.test.junit4.StateRestorationTester(compose)
        var created: String? = null
        restoration.setContent { SenkoTheme { if (visible.value) ModelGroupsScreen(repo, {}, { created = it }) } }
        compose.onNodeWithContentDescription(compose.activity.getString(R.string.model_groups_new_group)).performClick()
        val field = compose.onNodeWithText(compose.activity.getString(R.string.model_groups_group_name))
        field.performTextInput("Pasted\nname")
        restoration.emulateSavedInstanceStateRestore()
        // The dialog is back with the name, its line break turned into a space.
        compose.onNode(hasSetTextAction() and hasText("Pasted name")).assertExists()
        compose.onNode(hasSetTextAction()).performImeAction()
        compose.runOnIdle {
            assertNotNull(created)
            assertEquals("Pasted name", repo.group(created!!)?.name)
        }
    }

    // Fixed after the rewrite (settings-models-holes.md, known bugs 8 and 16): removals ask first.

    @Test fun removingAStaleMemberAsksAndOnlyItsConfirmationRemoves() = repository { repo, visible ->
        val group = ModelGroup(id = UUID.randomUUID().toString(), name = "Stale fixture", memberEntryIds = mutableListOf("gone-entry"))
        repo.addGroup(group)
        compose.setContent { SenkoTheme { if (visible.value) ModelGroupDetailScreen(group.id, repo, {}, {}) } }
        val remove = compose.activity.getString(R.string.common_remove)
        compose.onNodeWithContentDescription(remove).performClick()
        compose.onNodeWithText(compose.activity.getString(R.string.model_group_detail_remove_model)).assertExists()
        compose.onNodeWithText(compose.activity.getString(R.string.common_cancel)).performClick()
        compose.runOnIdle { assertEquals(listOf("gone-entry"), repo.group(group.id)?.memberEntryIds) }
        compose.onNodeWithContentDescription(remove).performClick()
        compose.onNodeWithText(remove).performClick()
        compose.runOnIdle { assertEquals(emptyList<String>(), repo.group(group.id)?.memberEntryIds) }
    }

    @Test fun unpinningATaskGroupAsksAndOnlyItsConfirmationRemoves() = repository { repo, visible ->
        val group = ModelGroup(id = UUID.randomUUID().toString(), name = "Pinned fixture")
        repo.addGroup(group)
        repo.addAgentLoopGroup(group.id)
        compose.setContent { SenkoTheme { if (visible.value) ModelGroupsScreen(repo, {}, {}) } }
        val unpin = compose.activity.getString(R.string.agent_loop_section_remove)
        compose.onNodeWithContentDescription(unpin).performScrollTo().performClick()
        compose.onNodeWithText(compose.activity.getString(R.string.agent_loop_remove_confirm_text, group.name)).assertExists()
        compose.onNodeWithText(compose.activity.getString(R.string.common_cancel)).performClick()
        compose.runOnIdle { assertEquals(listOf(group.id), repo.config.value.agentLoopGroupIds.toList()) }
        compose.onNodeWithContentDescription(unpin).performScrollTo().performClick()
        compose.onNodeWithText(compose.activity.getString(R.string.common_remove)).performClick()
        compose.runOnIdle { assertTrue(repo.config.value.agentLoopGroupIds.isEmpty()) }
    }

    // After review: on the real screen a drag is written once, when the row is let go; a cancelled drag leaves the
    // list showing what is stored.

    @Test fun aGroupDragIsWrittenOnceOnReleaseAndACancelledDragWritesTheOrderItReached() = repository { repo, visible ->
        val names = listOf("Drag A", "Drag B", "Drag C")
        names.forEach { repo.addGroup(ModelGroup(id = UUID.randomUUID().toString(), name = it)) }
        val writes = java.util.concurrent.atomic.AtomicInteger()
        val watcher = kotlinx.coroutines.CoroutineScope(kotlinx.coroutines.Dispatchers.Unconfined).launch {
            repo.config.collect { writes.incrementAndGet() }
        }
        try {
            compose.setContent { SenkoTheme { if (visible.value) ModelGroupsScreen(repo, {}, {}) } }
            compose.waitForIdle()
            val before = writes.get()
            fun storedNames() = repo.config.value.modelGroups.map { it.name }
            // Reads the screen through the test API, so never call it inside runOnIdle.
            fun shownNames() = names.sortedBy { compose.onNodeWithText(it).getUnclippedBoundsInRoot().top.value }
            fun handle() = compose.onAllNodesWithContentDescription(compose.activity.getString(R.string.model_group_detail_drag_to_reorder))[0]
            val rowHeight = 60f // dp: a settings row; moves are scaled by the density below
            handle().performTouchInput {
                down(center)
                repeat(30) { moveBy(androidx.compose.ui.geometry.Offset(0f, rowHeight * 2.5f * density / 30)) }
            }
            compose.waitForIdle()
            assertEquals("nothing is written while the row is held", before, writes.get())
            assertEquals(names, storedNames())
            handle().performTouchInput { up() }
            compose.waitForIdle()
            assertEquals("one write when the row is let go", before + 1, writes.get())
            assertNotEquals(names, storedNames())
            assertEquals(storedNames(), shownNames())
            val afterRelease = writes.get()
            val stored = storedNames()
            // The reorder library ends a cancelled gesture as a release: the order reached is written, once.
            handle().performTouchInput {
                down(center)
                repeat(30) { moveBy(androidx.compose.ui.geometry.Offset(0f, rowHeight * 2.5f * density / 30)) }
                cancel()
            }
            compose.waitForIdle()
            assertEquals("a cancelled drag writes once", afterRelease + 1, writes.get())
            assertNotEquals(stored, storedNames())
            assertEquals(storedNames(), shownNames())
        } finally { watcher.cancel() }
    }
}
