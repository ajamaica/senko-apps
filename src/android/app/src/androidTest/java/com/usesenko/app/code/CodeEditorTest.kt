package com.usesenko.app.code

import android.app.Application
import android.view.KeyEvent as NativeKeyEvent
import android.view.View
import androidx.compose.ui.input.key.Key
import androidx.compose.ui.test.ExperimentalTestApi
import androidx.compose.ui.test.assertTextContains
import androidx.compose.ui.test.hasTestTag
import androidx.compose.ui.test.isFocused
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.test.onAllNodesWithTag
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performKeyInput
import androidx.compose.ui.test.performTouchInput
import androidx.compose.ui.test.pressKey
import androidx.compose.ui.test.swipeLeft
import androidx.compose.ui.test.swipeUp
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.LifecycleOwner
import androidx.lifecycle.LifecycleRegistry
import androidx.test.core.app.ActivityScenario
import androidx.test.core.app.ApplicationProvider
import com.usesenko.app.R
import com.usesenko.app.code.core.CodeCoordinator
import com.usesenko.app.code.core.CodePos
import com.usesenko.app.code.core.CodeProjectState
import com.usesenko.app.code.core.CodeSel
import com.usesenko.app.code.core.CodeStore
import com.usesenko.app.code.core.CodeTabState
import com.usesenko.app.code.ui.CodeActivity
import com.usesenko.app.code.ui.CodeCloseRequest
import com.usesenko.app.code.ui.CodeEditor
import com.usesenko.app.code.ui.CodeEditorState
import com.usesenko.app.code.ui.CodeInputConnection
import com.usesenko.app.code.ui.CodeNotice
import com.usesenko.app.code.ui.CodeUnsavedChoice
import com.usesenko.app.code.ui.CodeWorkspaceModel
import com.usesenko.app.code.ui.keepMine
import com.usesenko.app.code.ui.reload
import com.usesenko.app.ui.theme.SenkoTheme
import java.io.File
import java.util.UUID
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.CoroutineStart
import kotlinx.coroutines.launch
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.async
import kotlinx.coroutines.awaitAll
import kotlinx.coroutines.runBlocking
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Rule
import org.junit.Test

/**
 * The Android editor on the real engine (Phase 2 Task 7): [CodeInputConnection] typing through [CodeWorkspaceModel]
 * into SE_COMMAND, IME composition kept local, autosave and ON_STOP, files changed on disk, unsaved edits on close,
 * read-only, binary and minified files, and the workspace activity end to end. Model calls run on the main thread, as
 * in the app. iOS twin: SenkoTests/Code/CodeEditorTests.swift (+ CodeUITests.testTypeSaveAndReopen).
 */
class CodeEditorTest {
    @get:Rule val compose = createComposeRule()

    private val app = ApplicationProvider.getApplicationContext<Application>()
    private val base = File(app.filesDir, "code-editor-test-${UUID.randomUUID()}")
    private val store = CodeStore(library = File(base, "Library"), appData = File(base, "AppData"), trash = File(base, "Trash"))
    private val coordinators = mutableListOf<CodeCoordinator>()
    private val models = mutableListOf<CodeWorkspaceModel>()

    @After
    fun tearDown() = runBlocking(Dispatchers.Main) {
        models.forEach { it.close() }
        coordinators.forEach { it.closeAll(); it.shutdown() }
        File(base, "Library/demo/sub").setWritable(true)
        base.deleteRecursively()
        Unit
    }

    // Fixtures

    private fun <T> main(block: suspend CoroutineScope.() -> T): T = runBlocking(Dispatchers.Main) { block() }

    private class Workspace(val model: CodeWorkspaceModel, val ime: CodeInputConnection) {
        val editor: CodeEditorState get() = model.editor
    }

    /** A project with [files] (relative path: bytes), its workspace loaded with [open] open, and an IME connection to it. */
    private suspend fun workspace(files: Map<String, ByteArray>, open: String, autosaveDelay: Long = 2_000): Workspace {
        val coordinator = CodeCoordinator(store).also { coordinators += it }
        val recent = coordinator.create("demo")
        for ((rel, bytes) in files) File(File(store.library, "demo"), rel).apply { parentFile?.mkdirs(); writeBytes(bytes) }
        val model = CodeWorkspaceModel(recent.id, coordinator, CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate), autosaveDelay)
        models += model
        model.editor.longLineMarker = "  … " + app.getString(R.string.code_editor_line_too_long)
        model.load()
        model.open(open)
        val ime = CodeInputConnection(View(app), model.editor, model::perform)
        model.editor.input = ime
        return Workspace(model, ime)
    }

    private fun disk(rel: String) = File(File(store.library, "demo"), rel).readText()

    private fun rewrite(rel: String, text: String) = File(File(store.library, "demo"), rel).writeText(text)

    /** The active buffer's text as the engine has it. */
    private fun engineText(model: CodeWorkspaceModel): String {
        val session = model.session!!
        val tab = model.active!!
        return session.wholeText(tab.buffer)
    }

    private fun Workspace.caret(line: Int, col: Int) = editor.select(listOf(CodeSel.caret(CodePos(line, col))))

    private fun caretAt(line: Int, col: Int) = listOf(CodeSel.caret(CodePos(line, col)))

    /** A lifecycle the model follows, moved to RESUMED. */
    private fun lifecycle(model: CodeWorkspaceModel): LifecycleRegistry {
        val owner = object : LifecycleOwner {
            val registry = LifecycleRegistry.createUnsafe(this)
            override val lifecycle: Lifecycle get() = registry
        }
        owner.registry.addObserver(model.lifecycleObserver)
        owner.registry.currentState = Lifecycle.State.RESUMED
        return owner.registry
    }

    /** ON_STOP, and the save it starts. */
    private suspend fun stop(registry: LifecycleRegistry, model: CodeWorkspaceModel) {
        registry.handleLifecycleEvent(Lifecycle.Event.ON_STOP)
        model.lifecycleJob?.join()
    }

    // Tests

    @Test
    fun closingConnectionDoesNotCommitPendingComposition() = main {
        val w = workspace(mapOf("a.txt" to "abc".toByteArray()), open = "a.txt", autosaveDelay = 3_600_000)
        w.caret(0, 3)
        w.ime.setComposingText("にほ", 1)
        w.ime.closeConnection()
        assertFalse(w.ime.active)
        assertEquals("abc", engineText(w.model))
        assertEquals("にほ", w.editor.composing)
        // A late finish from the old IME connection must not turn the draft into an engine edit either.
        assertTrue(w.ime.finishComposingText())
        assertEquals("abc", engineText(w.model))
        assertEquals("abc", disk("a.txt"))
    }

    @Test
    fun compositionIsNeverSaved() = main {
        val w = workspace(mapOf("a.txt" to "abc".toByteArray(), "b.txt" to "other".toByteArray()), open = "a.txt", autosaveDelay = 3_600_000)
        val registry = lifecycle(w.model)
        w.caret(0, 3)
        assertTrue(w.ime.commitText("d", 1))
        assertEquals("abcd", engineText(w.model))
        assertEquals("abcd", w.editor.displayedText(0))

        // A composition, then ON_STOP: the engine and the disk have the committed text only.
        assertTrue(w.ime.setComposingText("にほ", 1))
        assertEquals("にほ", w.editor.composing)
        assertEquals("abcdにほ", w.editor.displayedText(0))
        assertEquals("abcdにほ", w.ime.getTextBeforeCursor(100, 0).toString())
        stop(registry, w.model)
        assertEquals("abcd", engineText(w.model))
        assertEquals("abcd", disk("a.txt"))
        assertEquals("a stop leaves the composition alone", "にほ", w.editor.composing)

        // A tab switch drops it; nothing reaches the engine.
        val first = w.model.activeTab!!
        w.model.open("b.txt")
        assertNull(w.editor.composing)
        w.model.activate(first)
        assertNull(w.editor.composing)
        assertEquals("abcd", engineText(w.model))
        assertFalse(disk("a.txt").contains("にほ"))

        // A finished composition commits once, as one undo step.
        w.caret(0, 4)
        w.ime.setComposingText("にほ", 1)
        w.ime.setComposingText("日本", 1)
        assertEquals("abcd", engineText(w.model))
        w.ime.commitText("日本", 1)
        assertNull(w.editor.composing)
        assertEquals("abcd日本", engineText(w.model))
        assertEquals(caretAt(0, 6), w.editor.selections)
        assertTrue(w.model.undo())
        assertEquals("abcd", engineText(w.model))

        // Arabic, a right-to-left script: columns stay UTF-16 units; a surrogate pair is two columns.
        w.caret(0, 4)
        w.ime.commitText("مرحبا", 1)
        assertEquals("abcdمرحبا", engineText(w.model))
        assertEquals(caretAt(0, 9), w.editor.selections)
        w.ime.commitText("😀", 1)
        assertEquals(caretAt(0, 11), w.editor.selections)
        assertEquals("abcdمرحبا😀", engineText(w.model))
        // The IME's offsets are the same UTF-16 units, and never land inside the pair.
        assertEquals("abcdمرحبا😀", w.ime.getTextBeforeCursor(100, 0).toString())
        assertEquals("😀", w.ime.getTextBeforeCursor(2, 0).toString())
        assertEquals("a cut that would split the pair drops its half", "", w.ime.getTextBeforeCursor(1, 0).toString())
        w.ime.setSelection(10, 10)
        assertEquals(caretAt(0, 9), w.editor.selections)
        w.ime.setSelection(11, 11)
        // Backspace as the IME sends it for an emoji: the whole pair goes.
        w.ime.deleteSurroundingText(2, 0)
        assertEquals("abcdمرحبا", engineText(w.model))
        assertEquals(caretAt(0, 9), w.editor.selections)
    }

    @Test
    fun stopFlushesAutosave() = main {
        val w = workspace(mapOf("notes.md" to "# notes\n".toByteArray()), open = "notes.md", autosaveDelay = 3_600_000)
        val registry = lifecycle(w.model)
        w.caret(1, 0)
        w.ime.commitText("k", 1)
        assertEquals("autosave waits", "# notes\n", disk("notes.md"))
        assertEquals(true, w.model.active?.dirty)
        // ON_STOP saves off the main thread, a recovery copy first (CodeFixWaveDeviceTest checks the order).
        stop(registry, w.model)
        assertEquals("# notes\nk", disk("notes.md"))
        assertEquals(false, w.model.active?.dirty)
    }

    /** ✕ or ON_STOP while the load still waits for the project never records empty tabs over the saved ones. */
    @Test
    fun closeDuringLoadKeepsTheSavedTabs() = main {
        val coordinator = CodeCoordinator(store).also { coordinators += it }
        val recent = coordinator.create("demo")
        File(File(store.library, "demo"), "a.txt").writeText("one\n")
        val saved = CodeProjectState(tabs = listOf(CodeTabState("a.txt", caretAt(0, 2), 0)), activeTab = 0)
        coordinator.saveState(saved, recent.id)
        val model = CodeWorkspaceModel(recent.id, coordinator, CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate))
        models += model
        val registry = lifecycle(model)
        // Main.immediate: the load runs until it waits on the coordinator's worker, then ON_STOP and ✕ arrive.
        val loading = launch(start = CoroutineStart.UNDISPATCHED) { model.load() }
        assertTrue(model.loading)
        stop(registry, model)
        model.close()
        loading.join()
        assertEquals(saved, store.state(recent.id))
        // The hold the load took was given back: a new open is the only holder.
        assertEquals(1, coordinator.open(recent.id).first.holders)
        coordinator.close(recent.id)
    }

    /** Discard never writes a tab whose save failed, even once a save would succeed. */
    @Test
    fun discardNeverSavesAFailedSave() = main {
        val w = workspace(mapOf("sub/a.txt" to "one\n".toByteArray()), open = "sub/a.txt", autosaveDelay = 3_600_000)
        val folder = File(store.library, "demo/sub")
        val file = File(folder, "a.txt")
        w.caret(0, 0)
        w.ime.commitText("X", 1)
        file.setWritable(false)
        folder.setWritable(false)
        try {
            runCatching { w.model.flush() }
            assertTrue("the save should fail, got ${w.model.notice}", w.model.notice == CodeNotice.SaveFailed)
            assertFalse(w.model.requestClose())
            assertEquals(CodeCloseRequest.Project, w.model.unsaved)
        } finally {
            folder.setWritable(true)
            file.setWritable(true)
        }
        assertTrue(w.model.resolveUnsaved(CodeUnsavedChoice.DISCARD))
        assertEquals("one\n", disk("sub/a.txt"))
    }

    /** Scrolling through a long file keeps laid-out lines near the screen only. */
    @Test
    fun layoutsStayNearTheScreen() {
        val text = (0 until 120_000).joinToString("\n") { "line $it" }
        val w = main { workspace(mapOf("big.txt" to text.toByteArray()), open = "big.txt") }
        compose.setContent { SenkoTheme { CodeEditor(w.model.editor, onCommand = w.model::perform) } }
        compose.waitForIdle()
        val state = w.editor
        val page = state.cache!!.page
        var most = 0
        repeat(60) {
            compose.runOnIdle { state.scrollByY(state.lineHeight * 1_900) }
            compose.waitForIdle()
            compose.runOnIdle {
                most = maxOf(most, state.layouts.size)
                assertTrue(state.layouts.keys.all { it in (state.visibleLines.first - page)..(state.visibleLines.last + page) })
            }
        }
        assertTrue("scrolled far: ${state.firstVisibleLine}", state.firstVisibleLine > 100_000)
        val bound = state.visibleLines.count() + 2 * page
        assertTrue("kept $most layouts (bound $bound)", most in 1..bound)
        assertTrue("kept ${state.cache!!.cachedLines} lines", state.cache!!.cachedLines <= state.cache!!.keepLimit + page)
    }

    @Test
    fun autosaveSavesAfterTheDelay() = main {
        val w = workspace(mapOf("a.txt" to "".toByteArray()), open = "a.txt", autosaveDelay = 200)
        w.ime.commitText("x", 1)
        val deadline = System.currentTimeMillis() + 10_000
        while (disk("a.txt") != "x" && System.currentTimeMillis() < deadline) kotlinx.coroutines.delay(50)
        assertEquals("x", disk("a.txt"))
        assertEquals(false, w.model.active?.dirty)
    }

    @Test
    fun diskChangeWhileDirtyAsks() = main {
        // A long autosave delay: no timed save may land before `foregrounded` on a slow emulator.
        val w = workspace(mapOf("a.txt" to "one\n".toByteArray(), "c.txt" to "l0\nl1\nl2\n".toByteArray()), open = "a.txt",
            autosaveDelay = 3_600_000)
        // Dirty, then the file changes under it: ask, and leave the disk alone.
        w.caret(0, 0)
        w.ime.commitText("X", 1)
        rewrite("a.txt", "two two\n")
        w.model.foregrounded()
        assertEquals(CodeNotice.DiskChanged, w.model.notice)
        assertEquals("two two\n", disk("a.txt"))
        assertEquals("Xone\n", engineText(w.model))

        // Keep mine writes the buffer.
        w.model.keepMine()
        assertNull(w.model.notice)
        assertEquals("Xone\n", disk("a.txt"))
        assertEquals(false, w.model.active?.dirty)

        // Dirty again, changed again: Reload brings back the disk's text.
        w.caret(0, 0)
        w.ime.commitText("Y", 1)
        rewrite("a.txt", "three\n")
        w.model.foregrounded()
        assertEquals(CodeNotice.DiskChanged, w.model.notice)
        w.model.reload()
        assertNull(w.model.notice)
        assertEquals("three\n", engineText(w.model))
        assertEquals(false, w.model.active?.dirty)
        assertEquals("three\n", disk("a.txt"))

        // A clean buffer reloads without asking and keeps the cursor's line.
        w.model.open("c.txt")
        w.caret(2, 1)
        rewrite("c.txt", "n0\nn1\nn2\nn3\n")
        w.model.foregrounded()
        assertNull(w.model.notice)
        assertEquals("n0\nn1\nn2\nn3\n", engineText(w.model))
        assertEquals(2, w.editor.selections.first().head.line)
    }

    @Test
    fun readOnlyAndBinaryNotices() {
        val big = (String(CharArray(99) { 'x' }) + "\n").repeat(17 * 1024 * 1024 / 100 + 1024)
        val minified = "var a=1;" + "function f(b){return b+1};".repeat(5 * 1024 * 1024 / 26)
        val w = main {
            workspace(mapOf("bin.dat" to byteArrayOf(0x89.toByte(), 0x50, 0x00, 0x01, 0x00, 0x02), "big.log" to big.toByteArray(),
                "min.js" to minified.toByteArray()), open = "bin.dat")
        }
        main {
            // Binary: the empty state, no editor.
            assertEquals(CodeNotice.Binary, w.model.notice)
            assertEquals("code.editor.binary", w.model.notice?.tag)
            assertFalse(w.model.showsEditor)

            // Over 16 MiB: read-only, with its reason, and typing changes nothing.
            w.model.open("big.log")
            val notice = w.model.notice
            assertTrue("big.log is read-only, got $notice", notice is CodeNotice.ReadOnly)
            assertEquals(CodeNotice.Reason.TOO_LARGE, (notice as CodeNotice.ReadOnly).reason)
            assertEquals("code.editor.readOnly", notice.tag)
            assertTrue(w.model.showsEditor)
            assertTrue(w.editor.readOnly)
            val before = w.model.active!!.revision
            w.caret(0, 0)
            assertFalse(w.ime.commitText("z", 1))
            assertFalse(w.ime.setComposingText("z", 1))
            assertFalse(w.ime.deleteSurroundingText(1, 0))
            w.ime.sendKeyEvent(NativeKeyEvent(NativeKeyEvent.ACTION_DOWN, NativeKeyEvent.KEYCODE_Z))
            assertEquals(before, w.model.active!!.revision)
            assertEquals(String(CharArray(99) { 'x' }), w.model.session!!.lines(w.model.active!!.buffer, 0, 1).first().text)
            assertEquals(false, w.model.active?.dirty)
        }

        // A 5 MiB single line: the engine opens it in under a second (timed around the engine call alone; the model's
        // open then gets the same buffer back); drawn cut short with the marker, it scrolls sideways.
        val start = System.nanoTime()
        w.model.session!!.open("min.js")
        val opened = (System.nanoTime() - start) / 1_000_000
        main { w.model.open("min.js") }
        compose.setContent { SenkoTheme { CodeEditor(w.model.editor, onCommand = w.model::perform) } }
        compose.waitForIdle()
        val elapsed = (System.nanoTime() - start) / 1_000_000
        android.util.Log.i("CodeEditorTest", "minified: engine open $opened ms, open and first frame $elapsed ms")
        assertTrue("the engine took $opened ms to open the minified file", opened < 1_000)
        // Emulator timing, not a product number: the first frame lays out only the drawn 10,000 units.
        assertTrue("opening and drawing the minified file took $elapsed ms", elapsed < 5_000)
        main {
            val notice = w.model.notice
            assertTrue("a line over 64 KiB opens read-only", notice is CodeNotice.ReadOnly)
            assertEquals(CodeNotice.Reason.LONG_LINE, (notice as CodeNotice.ReadOnly).reason)
            val shown = w.editor.displayedText(0)
            assertTrue(shown.startsWith(minified.take(100)))
            assertTrue(shown.endsWith(w.editor.longLineMarker))
            assertEquals(CodeEditorState.MAX_DRAWN_COLUMNS + w.editor.longLineMarker.length, shown.length)
        }
        compose.onNodeWithTag("code.editor.text").performTouchInput { swipeLeft() }
        compose.waitForIdle()
        assertTrue("scrolled sideways: ${w.editor.scrollX}", w.editor.scrollX > 0f)
        compose.onNodeWithTag("code.editor.text").performTouchInput { swipeUp() }
        compose.waitForIdle()
        assertEquals("one line: nothing to scroll down to", 0, w.editor.firstVisibleLine)
    }

    /**
     * A line the engine cut at 10,000 units (it never splits a surrogate pair there: bridge test `lines_cut_at_max_cols`)
     * is drawn with the marker, and keeps its whole length for Select all.
     */
    @Test
    fun cutLinesShowTheMarkerAndTheirWholeLength() {
        val state = CodeEditorState().apply { longLineMarker = "…" }
        val cut = "a".repeat(CodeEditorState.MAX_DRAWN_COLUMNS - 1)
        state.cache = com.usesenko.app.code.core.CodeLineCache(1) { _, _ ->
            listOf(com.usesenko.app.code.core.CodeStyledLine(cut, emptyList(), length = 80_001))
        }
        assertEquals(cut + "…", state.displayedText(0))
        assertTrue(state.isCut(0))
        assertEquals(80_001, state.fullLength(0))
    }

    /**
     * ✕ with a tab changed on disk under unsaved edits: nothing closes until asked. Cancel keeps it all, Save my version
     * writes the buffer and closes.
     */
    @Test
    fun closeWithUnsavedEditsAsks() = main {
        val w = workspace(mapOf("a.txt" to "one\n".toByteArray()), open = "a.txt", autosaveDelay = 3_600_000)
        w.caret(0, 0)
        w.ime.commitText("X", 1)
        rewrite("a.txt", "theirs\n")
        w.model.foregrounded()
        assertEquals(CodeNotice.DiskChanged, w.model.notice)
        val session = w.model.session!!
        val buffer = w.model.active!!.buffer

        assertFalse(w.model.requestClose())
        assertEquals(CodeCloseRequest.Project, w.model.unsaved)
        session.info(buffer) // the buffer stays open
        assertEquals("theirs\n", disk("a.txt"))

        assertFalse(w.model.resolveUnsaved(CodeUnsavedChoice.CANCEL))
        assertNull(w.model.unsaved)
        assertEquals("Xone\n", engineText(w.model))

        w.model.requestClose()
        assertTrue(w.model.resolveUnsaved(CodeUnsavedChoice.SAVE_MINE))
        assertEquals("Xone\n", disk("a.txt"))
        assertTrue("closed after saving", runCatching { session.info(buffer) }.isFailure)
        assertEquals(0, session.holders)
    }

    @Test
    fun discardOnCloseLeavesTheDisk() = main {
        val w = workspace(mapOf("a.txt" to "one\n".toByteArray()), open = "a.txt", autosaveDelay = 3_600_000)
        w.caret(0, 0)
        w.ime.commitText("X", 1)
        rewrite("a.txt", "theirs\n")
        w.model.foregrounded()
        val session = w.model.session!!
        val buffer = w.model.active!!.buffer
        assertFalse(w.model.requestClose())
        assertTrue(w.model.resolveUnsaved(CodeUnsavedChoice.DISCARD))
        assertEquals("theirs\n", disk("a.txt"))
        assertTrue(runCatching { session.info(buffer) }.isFailure)
    }

    /**
     * A tab whose save fails isn't closed: Save my version that fails again keeps it, with its banner; once the folder
     * can be written, Save my version writes it and closes the tab.
     */
    @Test
    fun closeTabWithAFailedSaveAsks() = main {
        val w = workspace(mapOf("sub/a.txt" to "one\n".toByteArray()), open = "sub/a.txt", autosaveDelay = 3_600_000)
        val folder = File(store.library, "demo/sub")
        val file = File(folder, "a.txt")
        w.caret(0, 0)
        w.ime.commitText("X", 1)
        file.setWritable(false)
        folder.setWritable(false)
        try {
            runCatching { w.model.flush() }
            assertTrue("the save should fail, got ${w.model.notice}", w.model.notice == CodeNotice.SaveFailed)
            val id = w.model.activeTab!!

            assertFalse(w.model.closeTab(id))
            assertEquals(CodeCloseRequest.Tab(id), w.model.unsaved)
            assertFalse(w.model.resolveUnsaved(CodeUnsavedChoice.SAVE_MINE))
            assertEquals(1, w.model.tabs.size)
            assertTrue("the banner stays", w.model.notice == CodeNotice.SaveFailed)
            assertEquals("Xone\n", engineText(w.model))

            folder.setWritable(true)
            file.setWritable(true)
            // The failed save stayed pending: the close's flush saves it now, and nothing is left to ask about.
            assertTrue(w.model.closeTab(id))
            assertNull(w.model.unsaved)
            assertTrue(w.model.tabs.isEmpty())
            assertEquals("Xone\n", disk("sub/a.txt"))
        } finally {
            folder.setWritable(true)
            file.setWritable(true)
        }
    }

    /** Composition or a recreated activity can run the load twice: one hold is taken, and closing gives it back. */
    @Test
    fun concurrentLoadsTakeOneHold() = main {
        val coordinator = CodeCoordinator(store).also { coordinators += it }
        val recent = coordinator.create("twice")
        val model = CodeWorkspaceModel(recent.id, coordinator, CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate))
        listOf(async { model.load() }, async { model.load() }).awaitAll()
        assertEquals(1, model.session?.holders)
        model.close()
        assertEquals(0, model.session?.holders)
        coordinator.renameProject(recent.id, "renamed")
    }

    @Test
    fun emptyFileAndLastLineWithoutNewline() = main {
        val w = workspace(mapOf("empty.txt" to ByteArray(0), "tail.txt" to "a\nb".toByteArray()), open = "empty.txt")
        assertEquals(1, w.editor.lineCount)
        w.ime.commitText("\n", 1)
        assertEquals("\n", engineText(w.model))
        assertEquals(caretAt(1, 0), w.editor.selections)
        w.ime.commitText("x", 1)
        assertEquals("x", w.editor.displayedText(1))
        assertEquals("", w.editor.displayedText(0))
        // Backspace at a line's start joins it to the line above.
        w.ime.deleteSurroundingText(1, 0)
        w.ime.deleteSurroundingText(1, 0)
        assertEquals("", engineText(w.model))

        w.model.open("tail.txt")
        w.caret(1, 1)
        assertEquals("a\nb", w.ime.getTextBeforeCursor(100, 0).toString())
        assertEquals("", w.ime.getTextAfterCursor(100, 0).toString())
        assertEquals("a\nb", w.ime.getExtractedText(null, 0)?.text.toString())
        w.ime.commitText("c", 1)
        assertEquals("a\nbc", engineText(w.model))
    }

    /** The IME reads a bounded window: on a 150,000-line file, nothing near the start is read for a caret near the end. */
    @Test
    fun imeReadsStayNearTheCaret() = main {
        val text = (0 until 150_000).joinToString("\n") { "line $it" }
        val w = workspace(mapOf("big.txt" to text.toByteArray()), open = "big.txt")
        val cache = w.editor.cache!!
        w.caret(149_990, 3)
        w.editor.input = w.ime
        w.ime.getTextBeforeCursor(CodeInputConnection.MAX_CONTEXT * 4, 0)
        val extracted = w.ime.getExtractedText(null, 0)!!
        val before = cache.fetches
        assertTrue(extracted.text.startsWith("line ${149_990 - CodeInputConnection.WINDOW_LINES}"))
        assertEquals(CodeInputConnection.WINDOW_LINES * ("line 149990".length + 1) + 3, extracted.selectionStart)
        assertTrue(w.ime.getTextBeforeCursor(CodeInputConnection.MAX_CONTEXT * 4, 0).length <= CodeInputConnection.MAX_CONTEXT)
        assertEquals(before, cache.fetches)
        assertTrue("kept ${cache.cachedLines}", cache.cachedLines <= cache.keepLimit + cache.page)
        // Typing there edits there.
        w.ime.commitText("!", 1)
        assertEquals("lin!e 149990", w.model.session!!.lines(w.model.active!!.buffer, 149_990, 1).first().text)
    }

    /** Open a README, type "hello", let autosave save it, ✕, open the project again: "hello" is there. */
    @OptIn(ExperimentalTestApi::class)
    @Test
    fun typeSaveAndReopen() {
        val coordinator = CodeCoordinator.shared(app)
        val recent = runBlocking {
            coordinator.create("t7-${UUID.randomUUID().toString().take(8)}").also { recent ->
                coordinator.open(recent.id)
                coordinator.createEntry("README.md", dir = false, project = recent.id)
                coordinator.saveState(CodeProjectState(tabs = listOf(CodeTabState("README.md", caretAt(0, 0), 0)), activeTab = 0), recent.id)
                coordinator.close(recent.id)
            }
        }
        val readme = File(runBlocking { store(coordinator, recent.id) }, "README.md")
        try {
            ActivityScenario.launch<CodeActivity>(CodeActivity.intent(app, recent.id)).use { scenario ->
                // A project opens on the Senko tab.
                compose.waitUntil(10_000) { compose.onAllNodesWithTag("code.tab.code").fetchSemanticsNodes().isNotEmpty() }
                compose.onNodeWithTag("code.tab.code").performClick()
                compose.waitUntil(10_000) { compose.onAllNodesWithTag("code.editor.text").fetchSemanticsNodes().isNotEmpty() }
                compose.onNodeWithTag("code.editor.text").performClick()
                // A tap waits out the double-tap timeout before it focuses the editor.
                compose.waitUntil(5_000) { compose.onAllNodes(hasTestTag("code.editor.text") and isFocused()).fetchSemanticsNodes().isNotEmpty() }
                compose.onNodeWithTag("code.editor.text").performKeyInput {
                    for (c in "hello") pressKey(Key(NativeKeyEvent.KEYCODE_A + (c - 'a')))
                }
                compose.onNodeWithTag("code.editor.text").assertTextContains("hello", substring = true)
                // Autosave, 2 s after the last key.
                compose.waitUntil(10_000) { readme.readText() == "hello" }
                compose.onNodeWithTag("code.workspace.close").performClick()
                compose.waitUntil(10_000) { scenario.state == Lifecycle.State.DESTROYED }
            }
            ActivityScenario.launch<CodeActivity>(CodeActivity.intent(app, recent.id)).use { scenario ->
                // It reopens on the tab it had (Code).
                compose.waitUntil(10_000) { compose.onAllNodesWithTag("code.editor.text").fetchSemanticsNodes().isNotEmpty() }
                compose.onNodeWithTag("code.editor.text").assertTextContains("hello", substring = true)
                compose.onNodeWithTag("code.workspace.close").performClick()
                compose.waitUntil(10_000) { scenario.state == Lifecycle.State.DESTROYED }
            }
            assertEquals("hello", readme.readText())
        } finally {
            runBlocking {
                // The workspace gives its hold back as it finishes; delete once nobody holds the project.
                val deadline = System.currentTimeMillis() + 10_000
                while (true) {
                    if (runCatching { coordinator.deleteProject(recent.id) }.isSuccess) break
                    if (System.currentTimeMillis() > deadline) fail("the project stayed held")
                    kotlinx.coroutines.delay(100)
                }
            }
        }
    }

    /** The folder a library project lives in. */
    private suspend fun store(coordinator: CodeCoordinator, id: com.usesenko.app.code.core.CodeProjectId): File {
        val recent = coordinator.recents().first { it.id == id }
        return File(CodeStore.application(app).library, (recent.location as com.usesenko.app.code.core.CodeProjectLocation.Library).name)
    }
}
