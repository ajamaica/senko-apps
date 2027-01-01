package com.usesenko.app.code

import android.app.Application
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.requiredSize
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.semantics.SemanticsProperties
import androidx.compose.ui.semantics.getOrNull
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.test.onAllNodesWithTag
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.performClick
import androidx.compose.ui.unit.DpSize
import androidx.compose.ui.unit.dp
import androidx.test.core.app.ApplicationProvider
import com.usesenko.app.code.core.CodeCoordinator
import com.usesenko.app.code.core.CodeLayoutMode
import com.usesenko.app.code.core.CodePhoneTab
import com.usesenko.app.code.core.CodeStore
import com.usesenko.app.code.senko.CodeAskLaunch
import com.usesenko.app.code.ui.CodeWorkspaceModel
import com.usesenko.app.code.ui.CodeWorkspaceScreen
import com.usesenko.app.code.ui.rename
import com.usesenko.app.ui.theme.SenkoTheme
import java.io.File
import java.util.UUID
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.runBlocking
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test

/**
 * Code in the studio app shell: the modes and Senko's panel over them, one button for each command, and what the Project
 * menu leaves with. The screen is laid out in a box of its own. iOS twin: SenkoTests/Code/CodeShellTests.swift.
 */
class CodeShellTest {
    @get:Rule val compose = createComposeRule()

    private val app = ApplicationProvider.getApplicationContext<Application>()
    private val base = File(app.filesDir, "code-shell-test-${UUID.randomUUID()}")
    private val store = CodeStore(library = File(base, "Library"), appData = File(base, "AppData"), trash = File(base, "Trash"))
    private val coordinators = mutableListOf<CodeCoordinator>()
    private val models = mutableListOf<CodeWorkspaceModel>()
    private var closed by mutableStateOf(false)

    @After
    fun tearDown() = runBlocking(Dispatchers.Main) {
        models.forEach { it.close() }
        coordinators.forEach { it.closeAll(); it.shutdown() }
        base.deleteRecursively()
        Unit
    }

    private fun <T> main(block: suspend CoroutineScope.() -> T): T = runBlocking(Dispatchers.Main) { block() }

    /** A new project, "demo", with a.kt open. */
    private fun workspace(): CodeWorkspaceModel = main {
        val coordinator = CodeCoordinator(store).also { coordinators += it }
        val recent = coordinator.create("demo")
        File(folder("demo"), "src").mkdirs()
        File(folder("demo"), "src/a.kt").writeText("val a = 1\n")
        CodeWorkspaceModel(recent.id, coordinator, CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate), senkoChats = CodeAskLaunch.chats(app)).also {
            models += it
            it.load()
            it.open("src/a.kt")
        }
    }

    private fun folder(name: String) = File(store.library, name)

    private fun show(model: CodeWorkspaceModel, size: () -> DpSize) = compose.setContent {
        SenkoTheme { Box(Modifier.requiredSize(size())) { if (!closed) CodeWorkspaceScreen(model, "demo", onClosed = { closed = true }) } }
    }

    private fun count(tag: String) = compose.onAllNodesWithTag(tag).fetchSemanticsNodes().size
    private fun waitFor(tag: String) = compose.waitUntil(10_000) { count(tag) > 0 }
    private fun waitGone(tag: String) = compose.waitUntil(10_000) { count(tag) == 0 }
    private fun tap(tag: String) { waitFor(tag); compose.onNodeWithTag(tag).performClick(); compose.waitForIdle() }
    private fun selected(): List<String> = MODES.filter {
        compose.onNodeWithTag(it).fetchSemanticsNode().config.getOrNull(SemanticsProperties.Selected) == true
    }

    @Test
    fun aPhoneShowsSenkoOrTheModeUnderIt() {
        val model = workspace()
        show(model) { PHONE }
        // A new project opens on Senko, over the editor: no mode is selected, and the editor's commands are off.
        waitFor("code.senko.panel")
        assertEquals(emptyList<String>(), selected())
        assertEquals(0, count("code.editor.text"))
        tap("code.tab.git")
        waitGone("code.senko.panel")
        assertEquals(listOf("code.tab.git"), selected())
        // Ask Senko goes over the mode and back to it.
        tap("code.workspace.ask")
        waitFor("code.senko.panel")
        assertEquals(CodePhoneTab.GIT, model.phoneTab)
        tap("code.workspace.ask")
        waitGone("code.senko.panel")
        assertEquals(listOf("code.tab.git"), selected())
        // Over the stage the panel has Minimize of its own.
        tap("code.workspace.ask")
        tap("code.senko.minimize")
        waitGone("code.senko.panel")
    }

    @Test
    fun theStatusLinesPathShowsTheFileInFiles() {
        val model = workspace()
        show(model) { PHONE }
        tap("code.tab.code")
        tap("code.status.path")
        waitFor("code.files.row.src/a.kt")
        assertEquals(CodePhoneTab.FILES, model.phoneTab)
    }

    @Test
    fun senkoFillsTheStageWhereItsColumnDoesNotFit() {
        val model = workspace()
        show(model) { UNFOLDED }
        compose.waitUntil(10_000) { model.layout == CodeLayoutMode.WIDE && model.senkoInMiddle }
        // Beside Files there is no room for a column of Senko's.
        waitFor("code.senko.panel")
        waitFor("code.files.tree")
        waitGone("code.editor.text")
        tap("code.tab.code")
        waitFor("code.editor.text")
        assertFalse(model.senkoOpen)
        // With Files away there is: the editor stays beside it, and choosing a mode leaves it open.
        tap("code.tab.files")
        tap("code.workspace.ask")
        waitFor("code.pane.divider.senko")
        assertEquals(1, count("code.editor.text"))
        assertEquals("a column needs no Minimize", 0, count("code.senko.minimize"))
        tap("code.tab.git")
        assertTrue(model.senkoOpen)
        assertEquals(1, count("code.senko.panel"))
    }

    /** Go to file and Search have one button each, whatever the stage and the pane show. */
    @Test
    fun goToFileAndSearchHaveOneButtonOnWide() {
        val model = workspace()
        show(model) { TABLET }
        waitFor("code.files.tree")
        for (files in listOf(true, false)) {
            for (mode in listOf("code.tab.code", "code.tab.git", "code.tab.run")) {
                tap(mode)
                assertEquals("Go to file, $mode, Files $files", 1, count("code.workspace.quickOpen"))
                assertEquals("Search, $mode, Files $files", 1, count("code.files.search"))
            }
            if (files) { tap("code.tab.files"); waitGone("code.files.tree") }
        }
        assertEquals(listOf("code.tab.run"), selected())
    }

    @Test
    fun aNewNameShowsAtOnceAndTheFolderTakesItOnceClosed() {
        val model = workspace()
        show(model) { PHONE }
        main { model.rename("trip") }
        compose.waitForIdle()
        assertEquals("trip", model.title)
        assertTrue("the open folder keeps its name", folder("demo").isDirectory)
        tap("code.workspace.close")
        compose.waitUntil(10_000) { closed }
        assertTrue(File(folder("trip"), "src/a.kt").isFile)
        assertFalse(folder("demo").exists())
    }

    @Test
    fun deleteAsksThenRemovesTheProjectOnceItIsLetGo() {
        val model = workspace()
        show(model) { PHONE }
        tap("code.workspace.title")
        tap("code.workspace.menu.delete")
        tap("code.workspace.delete.cancel")
        assertFalse(closed)
        tap("code.workspace.title")
        tap("code.workspace.menu.delete")
        tap("code.workspace.delete.confirm")
        compose.waitUntil(10_000) { closed }
        assertFalse(folder("demo").exists())
        assertEquals(null, main { model.coordinator.recent(model.project) })
    }

    private companion object {
        val PHONE = DpSize(411.dp, 797.dp)
        /** An unfolded Pixel Fold. */
        val UNFOLDED = DpSize(841.dp, 701.dp)
        val TABLET = DpSize(1280.dp, 800.dp)
        val MODES = listOf("code.tab.files", "code.tab.code", "code.tab.git", "code.tab.run")
    }
}
