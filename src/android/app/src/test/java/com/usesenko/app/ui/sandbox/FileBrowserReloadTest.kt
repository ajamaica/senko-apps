package com.usesenko.app.ui.sandbox

import androidx.lifecycle.viewModelScope
import java.io.File
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicBoolean
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.job
import kotlinx.coroutines.test.UnconfinedTestDispatcher
import kotlinx.coroutines.test.resetMain
import kotlinx.coroutines.test.setMain
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder

/** A deleted row leaves the list at once, and a re-read that was overtaken does not bring it back. */
@OptIn(ExperimentalCoroutinesApi::class)
class FileBrowserReloadTest {
    @get:Rule val tmp = TemporaryFolder()
    private lateinit var root: File

    private val holdNext = AtomicBoolean(false)
    private val held = CountDownLatch(1)
    private val release = CountDownLatch(1)

    @Before fun setUp() {
        Dispatchers.setMain(UnconfinedTestDispatcher())
        root = tmp.newFolder("files")
        listOf("a", "b", "c").forEach { File(root, it).writeText(it) }
    }

    @After fun tearDown() {
        release.countDown()
        Dispatchers.resetMain()
    }

    /** Lists the folder as it is when asked; the armed read hands that back only when released. */
    private fun model() = FileBrowserViewModel(root, listHost = { folder ->
        val listed = folder.listFiles().orEmpty().mapNotNull(FileItem::from)
        if (holdNext.compareAndSet(true, false)) {
            held.countDown()
            release.await(10, TimeUnit.SECONDS)
        }
        listed
    })

    private fun FileBrowserViewModel.running() = viewModelScope.coroutineContext.job.children.toList()

    private fun FileBrowserViewModel.names() = uiState.value.items.map { it.name }

    private fun waitFor(condition: () -> Boolean) {
        repeat(500) { if (condition()) return else Thread.sleep(10) }
        assertTrue("timed out", condition())
    }

    private fun FileBrowserViewModel.delete(name: String) = deleteItem(uiState.value.items.first { it.name == name })

    @Test fun aDeletedRowIsGoneBeforeTheFolderIsReadAgain() {
        val model = model()
        waitFor { model.names().size == 3 }
        holdNext.set(true)
        model.delete("a")
        assertTrue(held.await(10, TimeUnit.SECONDS))
        assertEquals(listOf("b", "c"), model.names())
    }

    @Test fun anOvertakenReadDoesNotBringARowBack() {
        val model = model()
        waitFor { model.names().size == 3 }
        holdNext.set(true)
        model.delete("a")
        assertTrue(held.await(10, TimeUnit.SECONDS))
        model.delete("b")
        // The newer read has landed: only the held one is left, so nothing can put right what it does.
        waitFor { model.running().size == 1 }
        assertEquals(listOf("c"), model.names())
        release.countDown()
        waitFor { model.running().isEmpty() }
        assertEquals(listOf("c"), model.names())
    }

    @Test fun aDeleteThatFailsKeepsTheRowAndSaysSo() {
        val model = model()
        waitFor { model.names().size == 3 }
        // A folder that is not empty in the file's place: a plain delete of it fails for every user. A read-only parent
        // would not do, because root deletes from it.
        val file = File(root, "a")
        assertTrue(file.delete())
        assertTrue(File(file, "inside").mkdirs())
        model.delete("a")
        waitFor { model.uiState.value.errorMessage != null }
        waitFor { model.running().isEmpty() }
        assertNotNull(model.uiState.value.errorMessage)
        assertEquals(listOf("a", "b", "c"), model.names())
    }
}
