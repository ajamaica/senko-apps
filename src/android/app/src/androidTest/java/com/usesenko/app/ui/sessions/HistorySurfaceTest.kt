package com.usesenko.app.ui.sessions

import android.content.Context
import android.content.ContextWrapper
import androidx.activity.ComponentActivity
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.runtime.mutableStateOf
import androidx.compose.ui.Modifier
import androidx.compose.ui.test.*
import androidx.compose.ui.test.junit4.createAndroidComposeRule
import androidx.lifecycle.ViewModelStore
import androidx.room.Room
import androidx.test.ext.junit.runners.AndroidJUnit4
import com.usesenko.app.R
import com.usesenko.app.data.db.AppDatabase
import com.usesenko.app.data.db.ChatSessionEntity
import com.usesenko.app.data.db.FolderEntity
import com.usesenko.app.data.db.ProviderDatabase
import com.usesenko.app.data.repository.ChatRepository
import com.usesenko.app.data.repository.ProviderRepository
import com.usesenko.app.ui.theme.SenkoTheme
import java.util.UUID
import kotlinx.coroutines.runBlocking
import org.junit.Assert.*
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith

/** Exercise the live History after removal of the unrelated legacy accordion. */
@RunWith(AndroidJUnit4::class)
class HistorySurfaceTest {
    @get:Rule val compose = createAndroidComposeRule<ComponentActivity>()
    private fun label(id: Int) = compose.activity.getString(id)
    private fun row(title: String) = compose.onNodeWithText(title)
    private fun reveal(title: String): SemanticsNodeInteraction {
        compose.onNode(hasScrollToIndexAction()).performScrollToNode(hasText(title))
        return row(title)
    }
    private fun filters() = compose.onNodeWithContentDescription(label(R.string.history_filters)).performClick()
    private fun choose(title: String) = compose.onNode(hasText(title) and hasAnyAncestor(isPopup()))
        .performScrollTo().performClick()
    private fun clearFilters() = compose.onNodeWithContentDescription(label(R.string.history_clear_filters)).performClick()
    private fun session(id: String, folder: String? = null, pin: Long? = null) =
        ChatSessionEntity(id = id, title = id, modelId = "fixture", createdAt = 1,
            updatedAt = 10, folderId = folder, pinnedAt = pin)

    private fun history(check: (SessionListViewModel, MutableList<String>) -> Unit) {
        val names = mutableSetOf<String>()
        val prefix = "history-fixture-${UUID.randomUUID()}-"
        val context = object : ContextWrapper(compose.activity) {
            override fun getSharedPreferences(name: String, mode: Int) =
                super.getSharedPreferences(prefix + name, mode).also { names += prefix + name }
        }
        val chatDb = Room.inMemoryDatabaseBuilder(context, AppDatabase::class.java).build()
        val providerDb = Room.inMemoryDatabaseBuilder(context, ProviderDatabase::class.java).build()
        val repository = ChatRepository(chatDb.chatDao())
        val providers = ProviderRepository(context, context.getSharedPreferences("providers", Context.MODE_PRIVATE),
            providerDb.providerConfigDao(), false)
        runBlocking {
            chatDb.chatDao().insertFolder(FolderEntity("work", "Fixture work", createdAt = 1, updatedAt = 1))
            chatDb.chatDao().insertFolder(FolderEntity("empty", "Fixture empty", createdAt = 1, updatedAt = 1))
            listOf(session("Filed alpha", "work"), session("Pinned beta", pin = 9),
                session("Loose gamma"), session("Orphan delta", "missing")).forEach { chatDb.chatDao().insertSession(it) }
        }
        val owner = ViewModelStore()
        lateinit var vm: SessionListViewModel
        compose.runOnUiThread {
            vm = SessionListViewModel(repository, providers, context)
            owner.put("fixture", vm)
        }
        val visible = mutableStateOf(true)
        val opened = mutableListOf<String>()
        compose.setContent { SenkoTheme {
            if (visible.value) SenkoHistory(vm, repository, { opened += it }, {}, Modifier.fillMaxSize())
        } }
        try {
            compose.waitUntil(10_000) { vm.isInitialLoadComplete.value && vm.displayedSessions.value.size == 4 && vm.folders.value.size == 2 }
            check(vm, opened)
        } finally {
            compose.runOnIdle { visible.value = false }
            compose.runOnIdle { owner.clear() }
            chatDb.close(); providerDb.close()
            names.forEach(context::deleteSharedPreferences)
        }
    }

    @Test fun appsMenuOpensSeparatelyFromHomeAndDismissesOnSelection() {
        val opened = mutableListOf<String>()
        val files = HomeTool(R.string.home_files_title, R.string.home_files_subtitle, R.drawable.home_files) { opened += "files" }
        compose.setContent { SenkoTheme {
            SidebarHomeRow(true, { opened += "home" }, listOf(files))
        } }
        row(label(R.string.home_title)).assertIsSelected().performClick()
        row(label(R.string.home_files_title)).assertDoesNotExist()
        compose.onNodeWithContentDescription(label(R.string.history_show_apps)).performClick()
        compose.runOnIdle { assertEquals(listOf("home"), opened) }
        choose(label(R.string.home_files_title))
        row(label(R.string.home_files_title)).assertDoesNotExist()
        compose.runOnIdle { assertEquals(listOf("home", "files"), opened) }
    }

    @Test fun groupAndPinnedFiltersKeepOrphansAndEmptyGroupsReachable() = history { _, _ ->
        filters()
        choose(label(R.string.history_ungrouped))
        row("Filed alpha").assertDoesNotExist()
        row("Orphan delta").assertIsDisplayed()
        row("Loose gamma").assertIsDisplayed()
        filters()
        choose(label(R.string.history_pinned_only))
        choose(label(R.string.done))
        row("Pinned beta").assertIsDisplayed()
        row("Loose gamma").assertDoesNotExist()
        filters()
        choose("Fixture work")
        row(label(R.string.history_no_matches)).assertIsDisplayed()
        clearFilters()
        filters()
        choose("Fixture work")
        row("Filed alpha").assertIsDisplayed()
        row("Pinned beta").assertDoesNotExist()
        filters()
        choose("Fixture empty")
        row(label(R.string.history_no_matches)).assertIsDisplayed()
        row(label(R.string.history_clear_filters)).performClick()
        row("Filed alpha").assertIsDisplayed()
        row("Orphan delta").assertIsDisplayed()
    }

    @Test fun openingAndSelectionDispatchExactSessionIds() = history { vm, opened ->
        row("Filed alpha").performClick()
        compose.runOnIdle { assertEquals(listOf("Filed alpha"), opened) }
        row("Loose gamma").performTouchInput { longClick() }
        compose.runOnIdle { assertTrue(vm.isSelecting.value); assertEquals(setOf("Loose gamma"), vm.selectedIds.value) }
        reveal("Orphan delta").performClick()
        compose.runOnIdle { assertEquals(setOf("Loose gamma", "Orphan delta"), vm.selectedIds.value); assertEquals(1, opened.size) }
        reveal(label(R.string.done)).performClick()
        compose.runOnIdle { assertFalse(vm.isSelecting.value); assertTrue(vm.selectedIds.value.isEmpty()) }
    }

    @Test fun repositorySearchAndClearKeepHistoryUsable() = history { vm, _ ->
        compose.onNode(hasSetTextAction()).performTextInput("gamma")
        compose.waitUntil(10_000) { !vm.isSearching.value && vm.displayedSessions.value.map { it.id } == listOf("Loose gamma") }
        filters()
        choose(label(R.string.history_pinned_only))
        choose(label(R.string.done))
        row(label(R.string.history_no_matches)).assertIsDisplayed()
        clearFilters()
        compose.runOnIdle { assertEquals("gamma", vm.searchQuery.value) }
        row("Loose gamma").assertIsDisplayed()
        row("Filed alpha").assertDoesNotExist()
        compose.onNodeWithContentDescription(label(R.string.history_clear_search)).performClick()
        compose.waitUntil(10_000) { vm.displayedSessions.value.size == 4 }
        row("Orphan delta").assertIsDisplayed()
    }

    @Test fun nativePickerFilesAndUnfilesThroughTheRealRepository() = history { vm, _ ->
        compose.runOnIdle { vm.requestGroupPicker("Loose gamma") }
        val pickerList = compose.onNodeWithTag("group-picker-list")
        pickerList.performScrollToNode(hasTestTag("group-picker-folder:work"))
        compose.onNodeWithTag("group-picker-folder:work").performClick()
        compose.waitUntil(10_000) {
            vm.groupPickerRequest.value == null &&
                vm.displayedSessions.value.first { it.id == "Loose gamma" }.folderId == "work"
        }
        compose.runOnIdle { vm.requestGroupPicker("Loose gamma") }
        compose.onNodeWithTag("group-picker-list").performScrollToNode(hasTestTag("group-picker-remove"))
        compose.onNodeWithTag("group-picker-remove").performClick()
        compose.waitUntil(10_000) {
            vm.groupPickerRequest.value == null &&
                vm.displayedSessions.value.first { it.id == "Loose gamma" }.folderId == null
        }
    }

}
