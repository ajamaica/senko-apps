package com.usesenko.app.ui.sandbox

import androidx.activity.ComponentActivity
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.junit4.createAndroidComposeRule
import androidx.compose.ui.test.onNodeWithText
import androidx.lifecycle.ViewModelStore
import androidx.test.ext.junit.runners.AndroidJUnit4
import com.usesenko.app.R
import com.usesenko.app.ui.theme.LocalReduceMotion
import com.usesenko.app.ui.theme.SenkoMotion
import com.usesenko.app.ui.theme.SenkoTheme
import java.io.File
import java.util.UUID
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.cancel
import kotlinx.coroutines.launch
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith

/** A file deleted in Files: the list stays on screen and the rows below close up. */
@RunWith(AndroidJUnit4::class)
class FileBrowserRowMotionTest {
    @get:Rule val compose = createAndroidComposeRule<ComponentActivity>()

    private fun top(name: String) = compose.onNodeWithText(name).fetchSemanticsNode().positionInRoot.y

    /** A list longer than the screen keeps its first row by key, so a file sorting above it must not land out of sight. */
    @Test fun aPastedFileThatSortsFirstIsDisplayed() = files { model, _ ->
        val source = File(compose.activity.cacheDir, "row-motion-source-${UUID.randomUUID()}").apply { mkdirs() }
        val root = model.uiState.value.items.first().file.parentFile!!
        try {
            (10..49).forEach { File(root, "file$it").writeText("x") }
            val pasted = File(source, "aaa").apply { writeText("x") }
            compose.mainClock.autoAdvance = true
            compose.runOnUiThread { model.setShowHidden(false) }
            compose.waitUntil(10_000) { !model.uiState.value.isLoading && model.uiState.value.items.size == 43 }
            compose.waitForIdle()
            compose.mainClock.autoAdvance = false
            compose.runOnUiThread { model.prepareTransfer(listOf(FileItem.from(pasted)!!), false); model.pasteTransfer() }
            compose.waitUntil(10_000) { !model.uiState.value.isLoading && model.uiState.value.items.size == 44 }
            compose.mainClock.autoAdvance = true
            compose.waitForIdle()
            compose.onNodeWithText("aaa").assertIsDisplayed()
        } finally {
            source.deleteRecursively()
        }
    }

    private fun files(reduceMotion: Boolean = false, check: (FileBrowserViewModel, () -> Boolean) -> Unit) {
        val root = File(compose.activity.cacheDir, "row-motion-${UUID.randomUUID()}").apply { mkdirs() }
        listOf("alpha", "beta", "gamma").forEach { File(root, it).writeText(it) }
        val owner = ViewModelStore()
        lateinit var model: FileBrowserViewModel
        compose.runOnUiThread { model = FileBrowserViewModel(root); owner.put("fixture", model) }
        compose.setContent { SenkoTheme {
            CompositionLocalProvider(LocalReduceMotion provides reduceMotion) { FileBrowserScreen(model, {}, {}) }
        } }
        val watch = CoroutineScope(Dispatchers.Unconfined)
        try {
            compose.waitUntil(10_000) { model.uiState.value.items.size == 3 }
            compose.waitForIdle()
            compose.mainClock.autoAdvance = false
            // A spinner in place of the list would leave nothing to close up.
            var reloaded = false
            watch.launch { model.uiState.collect { if (it.isLoading) reloaded = true } }
            check(model) { reloaded }
        } finally {
            watch.cancel()
            compose.runOnUiThread { owner.clear() }
            root.deleteRecursively()
        }
    }

    private fun delete(model: FileBrowserViewModel, name: String) {
        val left = model.uiState.value.items.size - 1
        compose.runOnUiThread { model.deleteItem(model.uiState.value.items.first { it.name == name }) }
        compose.waitUntil(10_000) { model.uiState.value.items.size == left }
        compose.mainClock.advanceTimeByFrame()
        compose.waitForIdle()
    }

    @Test fun rowsBelowADeletedFileMoveUp() = files { model, reloaded ->
        val target = top("beta")
        val start = top("gamma")
        delete(model, "beta")
        assertFalse(reloaded())
        compose.onNodeWithText("beta").assertDoesNotExist()
        compose.mainClock.advanceTimeByFrame()
        assertTrue("${top("gamma")} px has already reached $target", top("gamma") > target + 1f)
        assertTrue(top("gamma") <= start)
        compose.mainClock.advanceTimeBy(SenkoMotion.EMPHASIZED + 32L)
        assertEquals(target, top("gamma"), 1f)
    }

    @Test fun underReduceMotionFilesIsAlreadyClosedUp() = files(reduceMotion = true) { model, _ ->
        val target = top("beta")
        delete(model, "beta")
        compose.mainClock.advanceTimeByFrame()
        assertEquals(target, top("gamma"), 1f)
    }

    @Test fun twoDeletesInARowLeaveTheOtherFile() = files { model, _ ->
        val target = top("alpha")
        delete(model, "alpha")
        delete(model, "beta")
        compose.mainClock.advanceTimeBy(SenkoMotion.EMPHASIZED * 2 + 32L)
        compose.onNodeWithText("alpha").assertDoesNotExist()
        compose.onNodeWithText("beta").assertDoesNotExist()
        assertEquals(target, top("gamma"), 1f)
    }

    @Test fun deletingTheLastFileShowsTheEmptyState() = files { model, _ ->
        delete(model, "alpha")
        delete(model, "beta")
        delete(model, "gamma")
        compose.mainClock.advanceTimeBy(SenkoMotion.EMPHASIZED + 32L)
        compose.onNodeWithText("gamma").assertDoesNotExist()
        compose.onNodeWithText(compose.activity.getString(R.string.filebrowser_empty_folder)).assertIsDisplayed()
    }
}

