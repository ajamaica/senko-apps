package com.usesenko.app.code

import android.app.Application
import android.view.View
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.requiredSize
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.unit.Density
import androidx.compose.foundation.layout.wrapContentSize
import androidx.compose.ui.Alignment
import androidx.compose.ui.semantics.SemanticsProperties
import androidx.compose.ui.semantics.getOrNull
import androidx.compose.ui.test.SemanticsMatcher
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.LifecycleOwner
import androidx.lifecycle.LifecycleRegistry
import androidx.test.platform.app.InstrumentationRegistry
import com.usesenko.app.images.ImagesFold
import com.usesenko.app.images.ImagesLayout
import com.usesenko.app.images.ui.ImagesWindowFold
import org.junit.Assert.assertFalse
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.test.onAllNodesWithTag
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performTouchInput
import androidx.compose.ui.test.swipeLeft
import androidx.compose.ui.unit.DpSize
import androidx.compose.ui.unit.dp
import androidx.test.core.app.ApplicationProvider
import com.usesenko.app.code.core.CodeCoordinator
import com.usesenko.app.code.core.CodeLayoutMode
import com.usesenko.app.code.core.CodePanes
import com.usesenko.app.code.core.CodePos
import com.usesenko.app.code.core.CodeProjectState
import com.usesenko.app.code.core.CodeSel
import com.usesenko.app.code.core.CodeStore
import com.usesenko.app.code.core.CodeTabState
import com.usesenko.app.code.ui.CodeInputConnection
import com.usesenko.app.code.core.CodePhoneTab
import com.usesenko.app.code.ui.CodeWorkspaceModel
import com.usesenko.app.code.ui.CodeWorkspaceScreen
import com.usesenko.app.ui.theme.SenkoTheme
import java.io.File
import java.util.UUID
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.launch
import kotlinx.coroutines.runBlocking
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test

/**
 * The workspace's layouts on the device (Phase 2 Task 11): a fold mid-typing keeps the text, the tabs and the caret and
 * never sends the composition; a process restart restores the tabs, cursors, scroll line and panes (a tab whose file is
 * gone is dropped with a notice); the wide panes hide Files and resize it. The screen is laid out at a foldable's sizes
 * in a box of its own (an unfolded Pixel Fold is 841 × 701 dp, folded 411 × 797). iOS twin:
 * SenkoTests/Code/CodeLayoutTests.swift and SenkoUITests/CodeUITests.swift (testWidePanesCollapseAndResize).
 */
class CodeWideLayoutTest {
    @get:Rule val compose = createComposeRule()

    private val app = ApplicationProvider.getApplicationContext<Application>()
    private val base = File(app.filesDir, "code-wide-test-${UUID.randomUUID()}")
    private val store = CodeStore(library = File(base, "Library"), appData = File(base, "AppData"), trash = File(base, "Trash"))
    private val coordinators = mutableListOf<CodeCoordinator>()
    private val models = mutableListOf<CodeWorkspaceModel>()

    @After
    fun tearDown() = runBlocking(Dispatchers.Main) {
        models.forEach { it.close() }
        coordinators.forEach { it.closeAll(); it.shutdown() }
        base.deleteRecursively()
        Unit
    }

    private fun <T> main(block: suspend CoroutineScope.() -> T): T = runBlocking(Dispatchers.Main) { block() }

    private fun folder() = File(store.library, "demo")

    private fun disk(rel: String) = File(folder(), rel).readText()

    /** A project holding [files], and a workspace model on a coordinator of its own (not loaded). */
    private suspend fun project(files: Map<String, String>, coordinator: CodeCoordinator = CodeCoordinator(store).also { coordinators += it }):
        Pair<CodeCoordinator, com.usesenko.app.code.core.CodeRecent> {
        val recent = coordinator.create("demo")
        for ((rel, text) in files) File(folder(), rel).apply { parentFile?.mkdirs(); writeText(text) }
        return coordinator to recent
    }

    private fun model(coordinator: CodeCoordinator, recent: com.usesenko.app.code.core.CodeRecent, autosave: Long = 60_000) =
        CodeWorkspaceModel(recent.id, coordinator, CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate), autosave,
            senkoChats = com.usesenko.app.code.senko.CodeAskLaunch.chats(app))
            .also { models += it }

    private fun engineText(model: CodeWorkspaceModel): String {
        val session = model.session!!
        val tab = model.active!!
        return session.wholeText(tab.buffer)
    }

    private fun waitFor(tag: String) =
        compose.waitUntil(10_000) { compose.onAllNodesWithTag(tag).fetchSemanticsNodes().isNotEmpty() }

    private fun waitGone(tag: String) =
        compose.waitUntil(10_000) { compose.onAllNodesWithTag(tag).fetchSemanticsNodes().isEmpty() }

    /** The workspace screen laid out in a window of [size] (changing it is a fold or an unfold). */
    private fun show(model: CodeWorkspaceModel, size: () -> DpSize) {
        compose.setContent {
            SenkoTheme { Box(Modifier.requiredSize(size())) { CodeWorkspaceScreen(model, "demo", onClosed = {}) } }
        }
    }

    @Test
    fun foldKeepsTabsAndCursor() {
        var size by mutableStateOf(DpSize(841.dp, 701.dp))
        val model = main {
            val (coordinator, recent) = project(mapOf("a.kt" to "val a = 1\n", "b.kt" to "val b = 2\n", "c.kt" to "val c = 3\n"))
            model(coordinator, recent).also { model ->
                model.load()
                model.open("a.kt"); model.open("b.kt"); model.open("c.kt")
                model.activate(model.tabs.first { it.path == "b.kt" }.id)
                model.phoneTab = CodePhoneTab.CODE
            }
        }
        show(model) { size }
        compose.waitUntil(10_000) { model.layout == CodeLayoutMode.WIDE }
        waitFor("code.pane.divider.files")
        waitFor("code.editor.text")

        // Type in tab 2 of 3, then start a composition; autosave waits a minute.
        val ime = main {
            model.editor.select(listOf(CodeSel.caret(CodePos(0, 9))))
            val ime = CodeInputConnection(View(app), model.editor, model::perform)
            assertTrue(ime.commitText(" + 1", 1))
            assertTrue(ime.setComposingText("にほ", 1))
            ime
        }
        assertEquals("val b = 2\n", disk("b.kt"))

        // Fold: the phone tabs, the same tabs, active tab and caret; the composition never reached the engine.
        size = DpSize(411.dp, 797.dp)
        compose.waitUntil(10_000) { model.layout == CodeLayoutMode.PHONE }
        waitFor("code.tab.code")
        compose.waitForIdle()
        main {
            assertEquals(listOf("a.kt", "b.kt", "c.kt"), model.tabs.map { it.path })
            assertEquals("b.kt", model.active?.path)
            assertNull("the composition was dropped, not sent", model.editor.composing)
            // The IME letting go of the old editor finishes its composition: there is none left to commit.
            ime.finishComposingText()
            assertEquals("val b = 2 + 1\n", engineText(model))
            assertEquals(listOf(CodeSel.caret(CodePos(0, 13))), model.active?.selections)
            // The flush (ON_STOP) puts the typed text on disk and saves the state.
            model.flush()
            model.saver.flush()
        }
        assertEquals("val b = 2 + 1\n", disk("b.kt"))
        val saved = store.state(model.project)
        assertEquals(listOf("a.kt", "b.kt", "c.kt"), saved.tabs.map { it.path })
        assertEquals(1, saved.activeTab)
        assertEquals(listOf(CodeSel.caret(CodePos(0, 13))), saved.tabs[1].selections)
        assertEquals("code", saved.phoneTab)

        // Unfold again: the wide panes, nothing lost.
        size = DpSize(841.dp, 701.dp)
        compose.waitUntil(10_000) { model.layout == CodeLayoutMode.WIDE }
        waitFor("code.pane.divider.files")
        assertEquals("b.kt", model.active?.path)
    }

    @Test
    fun processRestartRestoresState() {
        val model = main {
            val (first, recent) = project((mapOf("a.kt" to (1..200).joinToString("\n") { "line $it" }, "b.kt" to "b\n")))
            val caret = CodeSel(CodePos(120, 2), CodePos(120, 5))
            store.saveState(CodeProjectState(
                tabs = listOf(CodeTabState("a.kt", listOf(caret), 110, lastUsed = 40), CodeTabState("gone.kt", listOf(CodeSel.caret(CodePos(0, 0))), 0, 41),
                    CodeTabState("b.kt", listOf(CodeSel.caret(CodePos(0, 1))), 0, 12)),
                activeTab = 0, paneWidths = mapOf("files" to 300.0, "senko" to 400.0), phoneTab = "git", filesHidden = true), recent.id)
            // A new process: a new coordinator over the same store.
            first.closeAll()
            val restarted = CodeCoordinator(store).also { coordinators += it }
            model(restarted, recent).also { model ->
                model.load()
                assertEquals(listOf("a.kt", "b.kt"), model.tabs.map { it.path })
                assertEquals(listOf("gone.kt"), model.droppedAtRestore)
                assertEquals("a.kt", model.active?.path)
                assertEquals(listOf(caret), model.active?.selections)
                assertEquals(110, model.active?.scrollLine)
                assertEquals(CodePanes(300.0, 400.0, filesHidden = true), model.panes)
                assertEquals(CodePhoneTab.GIT, model.phoneTab)
                assertTrue("recency comes back", model.tabs[0].lastUsed > model.tabs[1].lastUsed)
            }
        }
        // The notice shows until dismissed; the Git tab shows on the phone (Phase 4: the Git tab itself, which says this
        // folder is no repository; the placeholder is only for Code off).
        show(model) { DpSize(411.dp, 797.dp) }
        waitFor("code.workspace.restoreNotice")
        waitFor("code.git.tab")
        compose.waitUntil(10_000) { model.git?.phase == com.usesenko.app.code.git.CodeGitModel.Phase.NotRepo }
        compose.onNodeWithTag("code.workspace.restoreNotice.dismiss").performClick()
        waitGone("code.workspace.restoreNotice")

        // Changes are saved on their own (debounced), and a further restart has them.
        compose.onNodeWithTag("code.tab.files").performClick()
        compose.waitUntil(5_000) { store.state(model.project).phoneTab == "files" }
        main { model.close() }
        val saved = store.state(model.project)
        assertEquals(listOf("a.kt", "b.kt"), saved.tabs.map { it.path })
        assertEquals(110, saved.tabs[0].scrollLine)
        assertTrue(saved.tabs[0].lastUsed > saved.tabs[1].lastUsed)
    }

    /** Review fix P2: an ON_STOP while `load()` is suspended after the coordinator open leaves the saved state alone. */
    @Test
    fun stopDuringLoadLeavesSavedStateAlone() = main {
        val (coordinator, recent) = project(mapOf("a.kt" to "a\n", "b.kt" to "b\n"))
        val state = CodeProjectState(tabs = listOf(CodeTabState("a.kt", listOf(CodeSel.caret(CodePos(0, 1))), 0),
            CodeTabState("b.kt", listOf(CodeSel.caret(CodePos(0, 0))), 0)), activeTab = 1, phoneTab = "code")
        store.saveState(state, recent.id)
        val owner = object : LifecycleOwner {
            val registry = LifecycleRegistry.createUnsafe(this)
            override val lifecycle: Lifecycle get() = registry
        }
        var paused = false
        lateinit var model: CodeWorkspaceModel
        model = CodeWorkspaceModel(recent.id, coordinator, CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate), 60_000,
            loadPausedForTests = {
                paused = true
                owner.registry.handleLifecycleEvent(Lifecycle.Event.ON_STOP)
                model.lifecycleJob?.join()
            }).also { models += it }
        owner.registry.addObserver(model.lifecycleObserver)
        owner.registry.currentState = Lifecycle.State.RESUMED
        model.load()
        assertTrue("load paused after the coordinator open", paused)
        assertEquals("the stop mid-load wrote nothing", state, store.state(recent.id))
        assertEquals(listOf("a.kt", "b.kt"), model.tabs.map { it.path })
        assertEquals("b.kt", model.active?.path)
    }

    /**
     * Review fix I2: in book posture (an unfolded Pixel Fold half open, the fold down the middle) no control's real bounds
     * cross the fold: the bar, the restore notice, the panes' buttons and dividers.
     */
    @Test
    fun bookPostureKeepsRealControlsOffTheFold() {
        val model = main {
            val (coordinator, recent) = project(mapOf("a.kt" to "val a = 1\n"))
            store.saveState(CodeProjectState(tabs = listOf(CodeTabState("a.kt", listOf(CodeSel.caret(CodePos(0, 0))), 0),
                CodeTabState("gone.kt", listOf(CodeSel.caret(CodePos(0, 0))), 0)), activeTab = 0, phoneTab = "code"), recent.id)
            model(coordinator, recent).also { it.load() }
        }
        val density = InstrumentationRegistry.getInstrumentation().targetContext.resources.displayMetrics.density
        val foldX = (420 * density).toInt()
        val fold = ImagesWindowFold(ImagesFold(ImagesLayout.Rect(foldX, 0, foldX, (701 * density).toInt()), halfOpened = true, horizontal = false),
            separating = false)
        compose.setContent {
            SenkoTheme {
                Box(Modifier.wrapContentSize(Alignment.TopStart, unbounded = true).requiredSize(DpSize(841.dp, 701.dp))) {
                    CodeWorkspaceScreen(model, "demo", onClosed = {}, folds = listOf(fold))
                }
            }
        }
        compose.waitUntil(10_000) { model.layout == CodeLayoutMode.WIDE }
        for (tag in listOf("code.workspace.title", "code.workspace.close", "code.workspace.more", "code.workspace.restoreNotice",
            "code.files.collapse", "code.pane.code")) waitFor(tag)
        compose.waitForIdle()
        val codeTag = SemanticsMatcher("a code control") { it.config.getOrNull(SemanticsProperties.TestTag)?.startsWith("code.") == true }
        val nodes = compose.onAllNodes(codeTag, useUnmergedTree = true).fetchSemanticsNodes()
        assertTrue(nodes.size > 6)
        val scrolled = listOf("code.files.search", "code.files.newFile", "code.files.newFolder", "code.tabs.tab.", "code.keys.")
        for (node in nodes) {
            val tag = node.config[SemanticsProperties.TestTag]
            // Rows that scroll sideways (the Files tool row, the tab strip, the keyboard bar) place their content past the
            // pane's edge, clipped and never on screen there: they are judged by their row.
            if (tag == "code.workspace" || scrolled.any { tag.startsWith(it) }) continue
            // Unclipped (the box is wider than this emulator's window): where the node really is.
            val left = node.positionInRoot.x
            val right = left + node.size.width
            if (right <= left) continue
            assertFalse("$tag at $left..$right crosses the fold at x = $foldX", left < foldX - 1 && right > foldX + 1)
        }
    }

    /**
     * Review round 2, item 2: on a Pixel Fold book with an accessibility text size the workspace is the phone layout
     * before the fold; the bar's Go to file and ⋯ keep their full 48 dp and stay off the fold.
     */
    @Test
    fun phoneOnBookKeepsBarActionsWhole() {
        val model = main {
            val (coordinator, recent) = project(mapOf("a.kt" to "val a = 1\n"))
            model(coordinator, recent).also { it.load() }
        }
        val metrics = InstrumentationRegistry.getInstrumentation().targetContext.resources.displayMetrics
        val density = metrics.density
        val foldX = (420 * density).toInt()
        val fold = ImagesWindowFold(ImagesFold(ImagesLayout.Rect(foldX, 0, foldX, (701 * density).toInt()), halfOpened = true, horizontal = false),
            separating = false)
        compose.setContent {
            CompositionLocalProvider(LocalDensity provides Density(density, fontScale = 2f)) {
                SenkoTheme {
                    Box(Modifier.wrapContentSize(Alignment.TopStart, unbounded = true).requiredSize(DpSize(841.dp, 701.dp))) {
                        CodeWorkspaceScreen(model, "a project with a long name", onClosed = {}, folds = listOf(fold))
                    }
                }
            }
        }
        waitFor("code.workspace.more")
        compose.waitForIdle()
        assertEquals(CodeLayoutMode.PHONE, model.layout)
        for (tag in listOf("code.workspace.quickOpen", "code.workspace.more", "code.workspace.close")) {
            val node = compose.onNodeWithTag(tag).fetchSemanticsNode()
            val left = node.positionInRoot.x
            val right = left + node.size.width
            assertTrue("$tag is ${node.size.width} px wide", node.size.width >= (48 * density).toInt() - 1)
            assertTrue("$tag at $left..$right sits before the fold at $foldX", right <= foldX + 1)
        }
    }

    /**
     * Review round 3, item 3: a workspace opening a project waits for another workspace of that project still closing (a
     * finished CodeActivity's onCleared, then a new CodeActivity for the same project), so it loads the state and text the
     * old one's final flush wrote and keeps buffers that close can't reach.
     */
    @Test
    fun openWaitsForAnInFlightCloseOfTheSameProject() = main {
        val (coordinator, recent) = project(mapOf("a.kt" to "val a = 1\n"))
        val first = CodeWorkspaceModel(recent.id, coordinator, CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate), 60_000,
            stateDelayMillis = 60_000).also { models += it }
        first.load()
        first.open("a.kt")
        first.editor.select(listOf(CodeSel.caret(CodePos(0, 9))))
        first.perform(com.usesenko.app.code.core.CodeCommand.Insert(" + 1"))

        // A's close starts (as onCleared starts it); B opens the same project at once.
        val closing = launch(start = kotlinx.coroutines.CoroutineStart.UNDISPATCHED) { first.close() }
        val second = model(coordinator, recent)
        second.load()
        closing.join()

        assertEquals("B restored the tabs A's close wrote", listOf("a.kt"), second.tabs.map { it.path })
        assertEquals("B reads what A's final flush saved, from a buffer A's close left alone", "val a = 1 + 1\n", engineText(second))
    }

    @Test
    fun widePanesCollapseAndResize() {
        val model = main {
            val (coordinator, recent) = project(mapOf("a.kt" to "val a = 1\n"))
            model(coordinator, recent).also { it.load() }
        }
        show(model) { DpSize(1280.dp, 800.dp) }
        waitFor("code.files.tree")
        waitFor("code.pane.divider.senko")
        // The Senko column is the project's chat on the shared panel (Phase 3), with Code's empty state.
        waitFor("code.senko.panel")
        waitFor("code.senko.empty")
        waitFor("code.terminal.slot")
        assertTrue(compose.onAllNodesWithTag("code.tab.files").fetchSemanticsNodes().isEmpty())

        compose.onNodeWithTag("code.files.collapse").performClick()
        waitGone("code.files.tree")
        assertTrue(model.panes.filesHidden)
        compose.onNodeWithTag("code.files.expand").performClick()
        waitFor("code.files.tree")

        compose.onNodeWithTag("code.pane.divider.files").performTouchInput { swipeLeft(centerX, centerX - 40.dp.toPx()) }
        compose.waitUntil(5_000) { (model.panes.files ?: 260.0) < 240.0 }
        compose.waitUntil(5_000) { (store.state(model.project).paneWidths["files"] ?: 260.0) < 240.0 }
    }
}
