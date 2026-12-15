package com.usesenko.app.ui.settings

import androidx.activity.ComponentActivity
import androidx.activity.compose.BackHandler
import androidx.compose.ui.test.assertIsEnabled
import androidx.compose.ui.test.assertIsNotEnabled
import androidx.compose.ui.test.assertIsOff
import androidx.compose.ui.test.assertTextContains
import androidx.compose.ui.test.hasSetTextAction
import androidx.compose.ui.test.hasAnyAncestor
import androidx.compose.ui.test.hasText
import androidx.compose.ui.test.isDialog
import androidx.compose.ui.test.junit4.createAndroidComposeRule
import androidx.compose.ui.test.onNodeWithContentDescription
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.onAllNodesWithText
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performScrollTo
import androidx.compose.ui.test.performTextReplacement
import androidx.test.ext.junit.runners.AndroidJUnit4
import com.usesenko.app.data.MountedFoldersStore
import com.usesenko.app.ui.theme.SenkoTheme
import java.io.File
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.CoroutineStart
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.launch
import kotlinx.coroutines.withTimeout
import java.util.concurrent.atomic.AtomicInteger
import java.util.concurrent.ConcurrentLinkedQueue
import kotlinx.serialization.decodeFromString
import kotlinx.serialization.encodeToString
import kotlinx.serialization.json.Json
import org.junit.Assert.*
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith

@RunWith(AndroidJUnit4::class)
class FoldersSettingsTest {
    @get:Rule val compose = createAndroidComposeRule<ComponentActivity>()

    private fun store(write: suspend (File, String) -> Unit = { target, text -> target.writeText(text) }): MountedFoldersStore {
        val file = File.createTempFile("folders-ui-", ".json", compose.activity.cacheDir)
        file.writeText(Json.encodeToString(listOf(
            MountedFoldersStore.Entry(id = "vault", name = "Vault A", sourceDisplayName = "Original",
                treeUri = "content://fixture/Vault", resolvedHostPath = "/fixture/Vault"),
            MountedFoldersStore.Entry(id = "other", name = "Other", sourceDisplayName = "Other",
                treeUri = "content://fixture/Other", resolvedHostPath = null),
        )))
        return MountedFoldersStore(file, { "/fixture/Vault" }, { "Original" }, { true }, {}, write)
    }

    @Test fun duplicateNameRetainsDraftAndDoesNotDismissOrMutate() {
        val store = store()
        var dismissed = 0
        var changes = 0
        store.onChange = { changes++ }
        compose.setContent {
            SenkoTheme { MountDetailScreen(store, "vault", onBack = { dismissed++ }, onBrowseFiles = {}) }
        }
        compose.onNode(hasSetTextAction()).performScrollTo().performTextReplacement(" other ")
        compose.onNodeWithText("A connected folder already uses this name.").assertExists()
        compose.onNodeWithText("Save").assertIsNotEnabled()
        compose.runOnIdle {
            assertEquals(0, dismissed)
            assertEquals(0, changes)
            assertEquals("Vault A", store.entries.value.first().name)
        }
        compose.onNode(hasSetTextAction()).assertTextContains(" other ")
    }

    @Test fun ownerPublicationDoesNotReplaceDraftAndSaveUsesCurrentEntry() {
        val store = store()
        var dismissed = 0
        val snapshots = mutableListOf<String>()
        store.onChange = { snapshots += store.entries.value.first().name }
        compose.setContent {
            SenkoTheme { MountDetailScreen(store, "vault", onBack = { dismissed++ }, onBrowseFiles = {}) }
        }
        compose.onNode(hasSetTextAction()).performScrollTo().performTextReplacement("My draft")
        runBlocking { store.rename("vault", "Renamed elsewhere") }
        compose.waitForIdle()
        compose.onNode(hasSetTextAction()).assertTextContains("My draft")
        compose.onNodeWithText("Save").assertIsEnabled().performClick()
        compose.waitUntil { dismissed == 1 }
        compose.runOnIdle {
            assertEquals("My draft", store.entries.value.first().name)
            assertEquals(listOf("Renamed elsewhere", "My draft"), snapshots)
        }
    }

    @Test fun systemBackWaitsForRenameAndPermissionSaveToFinish() {
        assertBackWaitsForSave(systemBack = true)
    }

    @Test fun toolbarBackWaitsForRenameAndPermissionSaveToFinish() {
        assertBackWaitsForSave(systemBack = false)
    }

    private fun assertBackWaitsForSave(systemBack: Boolean) {
        val writeStarted = CompletableDeferred<Unit>()
        val finishWrite = CompletableDeferred<Unit>()
        val writes = AtomicInteger()
        val callbacks = AtomicInteger()
        val exits = AtomicInteger()
        val parentBacks = AtomicInteger()
        val events = ConcurrentLinkedQueue<String>()
        val persisted = ConcurrentLinkedQueue<String>()
        val store = store { file, text ->
            val write = writes.incrementAndGet()
            if (write == 1) {
                writeStarted.complete(Unit)
                finishWrite.await()
            }
            file.writeText(text)
            persisted.add(file.readText())
            events.add("persisted$write")
        }
        store.onChange = { events.add("changed${callbacks.incrementAndGet()}") }
        compose.setContent {
            SenkoTheme {
                BackHandler { parentBacks.incrementAndGet() }
                MountDetailScreen(store, "vault",
                    onBack = { exits.incrementAndGet(); events.add("exit") }, onBrowseFiles = {})
            }
        }
        try {
            compose.onNode(hasSetTextAction()).performScrollTo().performTextReplacement("Saved draft")
            compose.onNodeWithText("Allow changes").performScrollTo().performClick().assertIsOff()
            compose.onNodeWithText("Save").assertIsEnabled().performClick()
            runBlocking { withTimeout(5_000) { writeStarted.await() } }
            compose.waitForIdle()
            compose.runOnIdle {
                // The store publishes a change only once it is written: while the rename's write is
                // held, the list still holds the stored name, and the permission change waits behind it.
                val current = store.entries.value.first { it.id == "vault" }
                assertEquals("Vault A", current.name)
                assertTrue("Permission mutation must still be pending", current.userAllowWrite)
                assertEquals(0, callbacks.get())
            }
            if (systemBack) {
                compose.runOnIdle { compose.activity.onBackPressedDispatcher.onBackPressed() }
            } else {
                compose.onNodeWithContentDescription("Back").performClick()
            }
            compose.waitForIdle()
            compose.runOnIdle {
                assertEquals("System Back must not reach parent navigation during Save", 0, parentBacks.get())
                assertEquals("Toolbar Back must not exit during Save", 0, exits.get())
                assertEquals(0, callbacks.get())
                assertTrue(events.isEmpty())
            }
            finishWrite.complete(Unit)
            compose.waitUntil(timeoutMillis = 5_000) { callbacks.get() == 2 && exits.get() >= 1 }
            compose.waitForIdle()
            compose.runOnIdle {
                assertEquals(0, parentBacks.get())
                assertEquals(1, exits.get())
                assertEquals(2, writes.get())
                assertEquals(listOf("persisted1", "changed1", "persisted2", "changed2", "exit"), events.toList())
                val current = store.entries.value.first { it.id == "vault" }
                assertEquals("Saved draft", current.name)
                assertFalse(current.userAllowWrite)
                val disk = Json.decodeFromString<List<MountedFoldersStore.Entry>>(persisted.last())
                    .first { it.id == "vault" }
                assertEquals("Saved draft", disk.name)
                assertFalse(disk.userAllowWrite)
            }
        } finally {
            finishWrite.complete(Unit)
        }
    }

    @Test fun unavailablePathDisablesBrowseWithoutPretendingItIsWritable() {
        val store = store()
        var browsed = false
        compose.setContent {
            SenkoTheme { MountDetailScreen(store, "other", onBack = {}, onBrowseFiles = { browsed = true }) }
        }
        compose.onNodeWithText("Unavailable", substring = true).assertExists()
        compose.onNodeWithText("Browse files").performScrollTo().assertIsNotEnabled()
        compose.runOnIdle { assertFalse(browsed) }
    }

    @Test fun collisionQueuedAheadOfSaveKeepsDraftAndWriteIntentAfterRenameReturnsFalse() {
        val writeStarted = CompletableDeferred<Unit>()
        val finishWrite = CompletableDeferred<Unit>()
        val writes = AtomicInteger()
        val callbacks = AtomicInteger()
        val store = store { file, text ->
            if (writes.incrementAndGet() == 1) {
                writeStarted.complete(Unit)
                finishWrite.await()
            }
            file.writeText(text)
        }
        store.onChange = { callbacks.incrementAndGet() }
        var dismissed = 0
        val scope = CoroutineScope(SupervisorJob() + Dispatchers.Default)
        try {
            compose.setContent {
                SenkoTheme { MountDetailScreen(store, "vault", onBack = { dismissed++ }, onBrowseFiles = {}) }
            }
            compose.onNode(hasSetTextAction()).performScrollTo().performTextReplacement("My draft")
            compose.onNodeWithText("Allow changes").performScrollTo().performClick().assertIsOff()

            // Hold the actual store mutex without changing the preflight name list.
            val holding = scope.launch(start = CoroutineStart.UNDISPATCHED) { store.rename("other", "Other") }
            runBlocking { writeStarted.await() }
            // UNDISPATCHED runs to the locked mutex, establishing queue order.
            val collision = scope.launch(start = CoroutineStart.UNDISPATCHED) { store.rename("other", "My draft") }
            compose.onNodeWithText("Save").assertIsEnabled().performClick()
            compose.onNodeWithText("Save").assertIsNotEnabled()
            finishWrite.complete(Unit)
            runBlocking { holding.join(); collision.join() }

            val message = "Could not save these changes. Check the name and try again."
            compose.waitUntil {
                compose.onAllNodesWithText(message).fetchSemanticsNodes().isNotEmpty()
            }
            compose.onNodeWithText(message).performScrollTo().assertExists()
            compose.onNode(hasSetTextAction()).assertTextContains("My draft")
            compose.onNodeWithText("Allow changes").performScrollTo().assertIsOff()
            compose.runOnIdle {
                assertEquals(0, dismissed)
                assertEquals("Vault A", store.entries.value.first { it.id == "vault" }.name)
                assertTrue(store.entries.value.first { it.id == "vault" }.userAllowWrite)
                assertEquals("My draft", store.entries.value.first { it.id == "other" }.name)
                assertEquals(2, writes.get())
                assertEquals(2, callbacks.get())
            }
        } finally {
            finishWrite.complete(Unit)
            scope.cancel()
        }
    }

    @Test fun disconnectWaitsForPersistenceAndCallbackThenExitsOnceWhileStillComposed() {
        val writeStarted = CompletableDeferred<Unit>()
        val finishWrite = CompletableDeferred<Unit>()
        val exits = AtomicInteger()
        val parentBacks = AtomicInteger()
        val callbacks = AtomicInteger()
        val events = ConcurrentLinkedQueue<String>()
        val store = store { file, text ->
            writeStarted.complete(Unit)
            finishWrite.await()
            file.writeText(text)
            events.add("persisted")
        }
        store.onChange = { callbacks.incrementAndGet(); events.add("changed") }
        compose.setContent {
            SenkoTheme {
                BackHandler { parentBacks.incrementAndGet() }
                MountDetailScreen(store, "vault",
                    onBack = { exits.incrementAndGet(); events.add("exit") }, onBrowseFiles = {})
            }
        }
        try {
            compose.onNodeWithText("Disconnect").performScrollTo().performClick()
            compose.onNode(hasText("Disconnect") and hasAnyAncestor(isDialog())).performClick()
            runBlocking { withTimeout(5_000) { writeStarted.await() } }
            compose.waitForIdle()
            compose.runOnIdle {
                // Published only once written: the folder is still listed while its removal is held.
                assertTrue(store.entries.value.any { it.id == "vault" })
                assertEquals("Publication must not navigate before the suspended save finishes", 0, exits.get())
                assertEquals(0, callbacks.get())
                assertTrue(events.isEmpty())
            }
            // Exercise the activity dispatcher, including fallback to a parent
            // navigation handler, while the removal is still being written.
            compose.runOnIdle { compose.activity.onBackPressedDispatcher.onBackPressed() }
            compose.waitForIdle()
            compose.runOnIdle {
                assertEquals("System Back must not reach parent navigation during persistence", 0, parentBacks.get())
                assertEquals(0, exits.get())
                assertEquals(0, callbacks.get())
                assertTrue(events.isEmpty())
            }
            finishWrite.complete(Unit)
            compose.waitUntil(timeoutMillis = 5_000) { callbacks.get() == 1 && exits.get() >= 1 }
            compose.waitForIdle()
            compose.runOnIdle {
                assertEquals(1, exits.get())
                assertEquals(1, callbacks.get())
                assertEquals(0, parentBacks.get())
                assertEquals(listOf("persisted", "changed", "exit"), events.toList())
                assertTrue(store.entries.value.none { it.id == "vault" })
            }
            // Navigation transitions can leave this screen composed for another
            // frame. Another owner publication must not enable a second exit.
            runBlocking { store.rename("other", "Renamed elsewhere") }
            compose.waitForIdle()
            compose.runOnIdle { assertEquals(1, exits.get()) }
        } finally {
            finishWrite.complete(Unit)
        }
    }

    @Test fun externallyRemovedEntryExitsOnceAcrossFurtherOwnerPublications() {
        val store = store()
        val exits = AtomicInteger()
        compose.setContent {
            SenkoTheme {
                MountDetailScreen(store, "vault", onBack = { exits.incrementAndGet() }, onBrowseFiles = {})
            }
        }
        runBlocking { store.remove("vault") }
        compose.waitUntil { exits.get() >= 1 }
        runBlocking { store.rename("other", "Renamed elsewhere") }
        compose.waitForIdle()
        compose.runOnIdle { assertEquals(1, exits.get()) }
    }

    @Test fun alreadyMissingEntryExitsOnceAcrossFurtherOwnerPublications() {
        val store = store()
        val exits = AtomicInteger()
        compose.setContent {
            SenkoTheme {
                MountDetailScreen(store, "missing", onBack = { exits.incrementAndGet() }, onBrowseFiles = {})
            }
        }
        compose.waitUntil { exits.get() >= 1 }
        runBlocking { store.rename("other", "Renamed elsewhere") }
        compose.waitForIdle()
        compose.runOnIdle { assertEquals(1, exits.get()) }
    }
}
