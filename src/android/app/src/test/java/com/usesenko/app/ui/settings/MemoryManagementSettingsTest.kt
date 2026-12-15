package com.usesenko.app.ui.settings

import com.usesenko.app.data.repository.MemoryRepository
import java.io.File
import java.util.concurrent.CountDownLatch
import java.util.concurrent.Executors
import java.util.concurrent.TimeUnit
import kotlin.coroutines.CoroutineContext
import kotlinx.coroutines.CoroutineStart
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.asCoroutineDispatcher
import kotlinx.coroutines.launch
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.test.StandardTestDispatcher
import kotlinx.coroutines.test.TestScope
import kotlinx.coroutines.test.advanceUntilIdle
import kotlinx.coroutines.test.runTest
import kotlinx.coroutines.withContext
import org.junit.After
import org.junit.Assert.*
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder

class MemoryManagementSettingsTest {
    @get:Rule val temporary = TemporaryFolder()

    private val pool = Executors.newCachedThreadPool()
    private val blockingIo: CoroutineContext = pool.asCoroutineDispatcher()

    @After fun stopPool() { pool.shutdownNow() }

    private fun TestScope.io() = StandardTestDispatcher(testScheduler)
    private fun row(name: String, global: Boolean = false) =
        MemoryRepository.MemoryFileInfo(name, global, "", "1 B", "")
    private suspend fun await(latch: CountDownLatch) = withContext(Dispatchers.IO) {
        assertTrue(latch.await(10, TimeUnit.SECONDS))
    }

    @Test fun repositoryRulesAndDeleteScopeStayIntact() = runTest {
        val dir = temporary.newFolder()
        val repository = MemoryRepository(dir)
        File(dir, "notes.md").writeText("<!-- header -->\n\n" + "好".repeat(110))
        File(dir, "2026-10-19.md").writeText("daily")
        File(dir, ".hidden.md").writeText("hidden")
        File(dir, "keep.txt").writeText("unrelated")
        val state = MemorySettingsState(repository::listAllFiles, repository::deleteFile, true, io()) {}
        state.load()
        assertEquals(listOf("GLOBAL.md", "notes.md", "2026-10-19.md", ".hidden.md"), state.files.map { it.name })
        assertEquals("", state.files.first().modifiedDate)
        assertEquals("0 B", state.files.first().fileSize)
        assertFalse(File(dir, "GLOBAL.md").exists())
        assertEquals("好".repeat(100), state.files[1].preview)
        assertEquals("${File(dir, "notes.md").length()} B", state.files[1].fileSize)
        assertTrue(state.files[1].modifiedDate.matches(Regex("\\d{4}-\\d{2}-\\d{2} \\d{2}:\\d{2}")))
        val siblings = listOf("2026-10-19.md", ".hidden.md", "keep.txt").associateWith { File(dir, it).readBytes() }
        state.requestDelete("GLOBAL.md")
        assertNull(state.pendingDelete)
        state.requestDelete("notes.md")
        state.pendingDelete = null // Confirmation cancel.
        assertTrue(File(dir, "notes.md").exists())
        state.requestDelete("notes.md")
        state.confirmDelete()
        assertFalse(File(dir, "notes.md").exists())
        siblings.forEach { (name, bytes) -> assertArrayEquals(bytes, File(dir, name).readBytes()) }
    }

    @Test fun newChatDefaultChangesOnlyItsInjectedPreferenceOwner() {
        val writes = mutableListOf<Boolean>()
        val state = MemorySettingsState({ emptyList() }, { false }, true, persistDefault = writes::add)
        assertTrue(state.enabled)
        state.setDefault(false)
        assertFalse(state.enabled)
        assertEquals(listOf(false), writes)
    }

    @Test fun exactEditorSaveAndFailureRetainTheDraft() = runTest {
        val dir = temporary.newFolder()
        val repository = MemoryRepository(dir)
        val editor = MemorySettingsEditor("GLOBAL.md", repository::readFile, repository::saveFile, io())
        editor.load()
        editor.draft = "temporary"
        assertTrue(editor.isDirty)
        editor.draft = ""
        assertFalse(editor.isDirty)
        editor.draft = "Exact\n\n日本語\t🙂\n"
        assertTrue(editor.save())
        assertArrayEquals(editor.draft.toByteArray(Charsets.UTF_8), File(dir, "GLOBAL.md").readBytes())
        assertNull(editor.error)
        assertFalse(editor.isDirty)
        val reopened = MemorySettingsEditor("GLOBAL.md", repository::readFile, repository::saveFile, io())
        reopened.load()
        assertEquals(editor.draft, reopened.draft)
        assertTrue(editor.save())
        var effects = 0
        val failing = MemorySettingsEditor("GLOBAL.md", { "loaded" }, { _, _ -> error("Fixture write failed") }, io())
        failing.load()
        failing.draft = "keep this"
        if (failing.save()) effects++
        assertEquals(0, effects)
        assertEquals("keep this", failing.draft)
        assertTrue(failing.isDirty)
        assertEquals("Fixture write failed", failing.error)
        failing.draft = "loaded"
        assertFalse(failing.isDirty)
    }

    @Test fun failedDeleteReloadsAndKeepsTheVisibleFile() = runTest {
        val dir = temporary.newFolder()
        val repository = MemoryRepository(dir)
        // File.delete returns false for a nonempty directory, without filesystem permission assumptions.
        val blocked = File(dir, "notes.md").apply { mkdir() }
        File(blocked, "keep.txt").writeText("keep")
        var reads = 0
        val state = MemorySettingsState({ reads++; repository.listAllFiles() }, repository::deleteFile, true, io()) {}
        state.load()
        val before = state.files
        state.requestDelete("notes.md")
        state.confirmDelete()
        assertEquals(before, state.files)
        assertEquals("keep", File(blocked, "keep.txt").readText())
        assertNull(state.pendingDelete)
        assertEquals(2, reads) // Load plus reload.
    }

    @Test fun constructionTouchesNoFilesAndStartsLoading() = runTest {
        var reads = 0
        val state = MemorySettingsState({ reads++; listOf(row("GLOBAL.md", true)) }, { false }, true, io()) {}
        val editor = MemorySettingsEditor("notes.md", { reads++; "text" }, { _, _ -> }, io())
        assertEquals(0, reads)
        assertTrue(state.isLoading)
        assertTrue(state.files.isEmpty())
        assertFalse(editor.isLoaded)
        assertEquals("", editor.draft)
        state.load()
        editor.load()
        assertFalse(state.isLoading)
        assertTrue(editor.isLoaded)
        assertEquals("text", editor.draft)
    }

    @Test fun defaultContextReadsWritesAndDeletesOffTheCallingThread() = runBlocking {
        val caller = Thread.currentThread()
        val seen = mutableListOf<Thread>()
        val state = MemorySettingsState({ seen += Thread.currentThread(); listOf(row("a.md")) },
            { seen += Thread.currentThread(); true }, true) {}
        val editor = MemorySettingsEditor("a.md", { seen += Thread.currentThread(); "" },
            { _, _ -> seen += Thread.currentThread() })
        state.load()
        state.requestDelete("a.md")
        state.confirmDelete()
        editor.load()
        editor.save()
        assertEquals(5, seen.size)
        assertTrue(seen.none { it === caller })
    }

    @Test fun loadResultIsDroppedWhenADeleteRanSince() = runBlocking {
        val inFirstList = CountDownLatch(1)
        val finishFirstList = CountDownLatch(1)
        val calls = java.util.concurrent.atomic.AtomicInteger()
        val deleted = mutableListOf<String>()
        val state = MemorySettingsState({
            if (calls.getAndIncrement() == 0) {
                inFirstList.countDown()
                finishFirstList.await()
                listOf(row("GLOBAL.md", true), row("gone.md"))
            } else listOf(row("GLOBAL.md", true))
        }, { deleted += it; true }, true, blockingIo) {}
        val stale = launch(Dispatchers.Unconfined) { state.load() }
        await(inFirstList)
        state.pendingDelete = "gone.md" // A dialog open before this load began.
        state.confirmDelete()
        assertEquals(listOf("GLOBAL.md"), state.files.map { it.name })
        finishFirstList.countDown()
        stale.join()
        assertEquals(listOf("GLOBAL.md"), state.files.map { it.name })
        assertFalse(state.isBusy)
        assertEquals(listOf("gone.md"), deleted)
    }

    @Test fun cancelledLoadPublishesNothing() = runBlocking {
        val inList = CountDownLatch(1)
        val finishList = CountDownLatch(1)
        val state = MemorySettingsState({
            inList.countDown()
            finishList.await()
            listOf(row("late.md"))
        }, { false }, true, blockingIo) {}
        val load = launch(Dispatchers.Unconfined) { state.load() }
        await(inList)
        load.cancel()
        finishList.countDown()
        load.join()
        assertTrue(state.files.isEmpty())
    }

    @Test fun doubleConfirmDeletesOnce() = runTest {
        var deletes = 0
        val state = MemorySettingsState({ listOf(row("a.md")) }, { deletes++; true }, true, io()) {}
        state.load()
        state.requestDelete("a.md")
        launch { state.confirmDelete() }
        launch { state.confirmDelete() }
        advanceUntilIdle()
        assertEquals(1, deletes)
        assertNull(state.pendingDelete)
    }

    @Test fun confirmClearsTheRequestBeforeTheDeleteRuns() = runTest {
        val state = MemorySettingsState({ listOf(row("a.md")) }, { true }, true, io()) {}
        state.load()
        state.requestDelete("a.md")
        val running = launch(start = CoroutineStart.UNDISPATCHED) { state.confirmDelete() }
        assertNull(state.pendingDelete)
        assertTrue(state.isDeleting)
        running.join()
        assertFalse(state.isDeleting)
    }

    @Test fun deleteIsRefusedDuringALoadAndDuringADelete() = runTest {
        val state = MemorySettingsState({ listOf(row("a.md"), row("b.md")) }, { true }, true, io()) {}
        state.load()
        val reload = launch(start = CoroutineStart.UNDISPATCHED) { state.load() }
        assertTrue(state.isBusy)
        state.requestDelete("a.md")
        assertNull(state.pendingDelete)
        reload.join()
        state.requestDelete("a.md")
        val deleting = launch(start = CoroutineStart.UNDISPATCHED) { state.confirmDelete() }
        state.requestDelete("b.md")
        assertNull(state.pendingDelete)
        deleting.join()
    }

    @Test fun throwingListAndDeleteKeepTheRowsAndFinish() = runTest {
        var failing = false
        val state = MemorySettingsState({
            if (failing) error("Fixture list failed")
            listOf(row("a.md"))
        }, { error("Fixture delete failed") }, true, io()) {}
        state.load()
        failing = true
        state.requestDelete("a.md")
        state.confirmDelete()
        assertEquals(listOf("a.md"), state.files.map { it.name })
        assertFalse(state.isBusy)
    }

    @Test fun leavingDuringADeleteStillDeletes() = runBlocking {
        val inDelete = CountDownLatch(1)
        val finishDelete = CountDownLatch(1)
        val finished = CountDownLatch(1)
        val state = MemorySettingsState({ listOf(row("a.md")) }, {
            inDelete.countDown()
            finishDelete.await()
            finished.countDown()
            true
        }, true, blockingIo) {}
        state.load()
        state.requestDelete("a.md")
        val job = launch(Dispatchers.Unconfined) { state.confirmDelete() }
        await(inDelete)
        job.cancel()
        finishDelete.countDown()
        await(finished)
        job.join()
        assertFalse(state.isDeleting)
    }

    @Test fun saveBeforeLoadCannotEraseTheFile() = runTest {
        val writes = mutableListOf<String>()
        val editor = MemorySettingsEditor("notes.md", { "existing" }, { _, text -> writes += text }, io())
        assertFalse(editor.canSave)
        assertFalse(editor.save())
        assertTrue(writes.isEmpty())
        editor.load()
        assertTrue(editor.canSave)
        assertTrue(editor.save())
        assertEquals(listOf("existing"), writes)
    }

    @Test fun failedLoadReportsAndNeverEnablesSave() = runTest {
        val writes = mutableListOf<String>()
        val editor = MemorySettingsEditor("notes.md", { error("Fixture read failed") }, { _, text -> writes += text }, io())
        editor.load()
        assertEquals("Fixture read failed", editor.error)
        assertFalse(editor.isLoaded)
        assertFalse(editor.canSave)
        assertFalse(editor.save())
        assertTrue(writes.isEmpty())
    }

    @Test fun cancelledEditorLoadLeavesSaveDisabled() = runBlocking {
        val inRead = CountDownLatch(1)
        val finishRead = CountDownLatch(1)
        val editor = MemorySettingsEditor("notes.md", {
            inRead.countDown()
            finishRead.await()
            "late"
        }, { _, _ -> }, blockingIo)
        val load = launch(Dispatchers.Unconfined) { editor.load() }
        await(inRead)
        load.cancel()
        finishRead.countDown()
        load.join()
        assertEquals("", editor.draft)
        assertFalse(editor.canSave)
    }

    @Test fun loadDoesNotReplaceADraftOnceLoaded() = runTest {
        var reads = 0
        val editor = MemorySettingsEditor("notes.md", { reads++; "disk" }, { _, _ -> }, io())
        editor.load()
        editor.draft = "typing"
        editor.load()
        assertEquals("typing", editor.draft)
        assertEquals(1, reads)
    }

    @Test fun doubleSaveWritesOnce() = runTest {
        var writes = 0
        val editor = MemorySettingsEditor("notes.md", { "text" }, { _, _ -> writes++ }, io())
        editor.load()
        val first = launch(start = CoroutineStart.UNDISPATCHED) { editor.save() }
        assertTrue(editor.isSaving)
        assertFalse(editor.canSave)
        assertFalse(editor.save())
        first.join()
        assertEquals(1, writes)
        assertFalse(editor.isSaving)
    }

    @Test fun leavingDuringASaveKeepsTheWriteAndSkipsTheConfirmation() = runBlocking {
        val inWrite = CountDownLatch(1)
        val finishWrite = CountDownLatch(1)
        val wrote = CountDownLatch(1)
        var written: String? = null
        var confirmed = 0
        val editor = MemorySettingsEditor("notes.md", { "" }, { _, text ->
            inWrite.countDown()
            finishWrite.await()
            written = text
            wrote.countDown()
        }, blockingIo)
        editor.load()
        editor.draft = "keep me"
        val saving = launch(Dispatchers.Unconfined) { if (editor.save()) confirmed++ }
        await(inWrite)
        saving.cancel()
        finishWrite.countDown()
        await(wrote)
        saving.join()
        assertEquals("keep me", written)
        assertEquals(0, confirmed)
        assertFalse(editor.isSaving)
    }
}
