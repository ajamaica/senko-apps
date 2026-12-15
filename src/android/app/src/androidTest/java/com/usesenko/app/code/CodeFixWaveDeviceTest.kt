package com.usesenko.app.code

import android.app.Application
import android.view.KeyCharacterMap
import android.view.KeyEvent
import android.view.View
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.LifecycleOwner
import androidx.lifecycle.LifecycleRegistry
import androidx.test.core.app.ApplicationProvider
import com.usesenko.app.R
import com.usesenko.app.code.core.CodeCommandID
import com.usesenko.app.code.core.CodeCoordinator
import com.usesenko.app.code.core.CodeFailure
import com.usesenko.app.code.core.CodeFailureException
import com.usesenko.app.code.core.CodeKeyboardBarLayout
import com.usesenko.app.code.core.CodeLiveWorkspaces
import com.usesenko.app.code.core.CodePos
import com.usesenko.app.code.core.CodeProjectId
import com.usesenko.app.code.core.CodeSel
import com.usesenko.app.code.core.CodeShortcutTable
import com.usesenko.app.code.core.CodeStore
import com.usesenko.app.code.ui.CodeCommands
import com.usesenko.app.code.ui.CodeEditorActions
import com.usesenko.app.code.ui.CodeInputConnection
import com.usesenko.app.code.ui.CodeKeys
import com.usesenko.app.code.ui.CodeNotice
import com.usesenko.app.code.ui.CodeUnsavedChoice
import com.usesenko.app.code.ui.CodeWorkspaceModel
import com.usesenko.app.code.ui.codeDeadKeyText
import com.usesenko.app.code.ui.deleteEntry
import com.usesenko.app.code.ui.keepMine
import com.usesenko.app.code.ui.reload
import com.usesenko.app.code.ui.renameEntry
import java.io.File
import java.util.UUID
import java.util.concurrent.atomic.AtomicInteger
import kotlin.coroutines.CoroutineContext
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.CoroutineDispatcher
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.CoroutineStart
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.withTimeout
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Test

/**
 * The final-review fix wave on the real engine: the large copy (C1), IME deletes past the window (I3), saves that close
 * tabs (I4), a reload that can't open (I5), recovery copies and their four data-loss paths (I8, N1–N4), the edits an
 * unanswered close keeps, one workspace per project (I9), the hardware keyboard's editing keys (I1, I2). Model calls run
 * on the main thread, as in the app. iOS twin: SenkoTests/Code/CodeFixWaveTests.swift.
 */
class CodeFixWaveDeviceTest {
    private val app = ApplicationProvider.getApplicationContext<Application>()
    private val base = File(app.filesDir, "code-fixwave-test-${UUID.randomUUID()}")
    private val store = CodeStore(library = File(base, "Library"), appData = File(base, "AppData"), trash = File(base, "Trash"))
    private val coordinators = mutableListOf<CodeCoordinator>()
    private val models = mutableListOf<CodeWorkspaceModel>()

    @After
    fun tearDown() = runBlocking(Dispatchers.Main) {
        models.forEach { runCatching { it.close(answered = true) } }
        coordinators.forEach { it.closeAll(); it.shutdown() }
        base.walkTopDown().forEach { it.setReadable(true); it.setWritable(true) }
        base.deleteRecursively()
        Unit
    }

    private fun <T> main(block: suspend CoroutineScope.() -> T): T = runBlocking(Dispatchers.Main) { block() }

    private fun coordinator() = CodeCoordinator(store).also { coordinators += it }

    private fun folder() = File(store.library, "demo")

    private fun disk(rel: String) = File(folder(), rel).readText()

    private suspend fun project(files: Map<String, String>): Pair<CodeCoordinator, CodeProjectId> {
        val coordinator = coordinator()
        val id = coordinator.create("demo").id
        for ((rel, text) in files) File(folder(), rel).apply { parentFile?.mkdirs(); writeText(text) }
        return coordinator to id
    }

    private suspend fun model(coordinator: CodeCoordinator, id: CodeProjectId, offMain: CoroutineDispatcher = Dispatchers.IO,
                              beforeStopSaves: (() -> Unit)? = null): CodeWorkspaceModel {
        val model = CodeWorkspaceModel(id, coordinator, CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate), 3_600_000,
            offMainDispatcher = offMain, stopWillSaveForTests = beforeStopSaves)
        models += model
        model.editor.longLineMarker = "  … " + app.getString(R.string.code_editor_line_too_long)
        model.load()
        return model
    }

    private fun ime(model: CodeWorkspaceModel) = CodeInputConnection(View(app), model.editor, model::perform).also { model.editor.input = it }

    private fun CodeWorkspaceModel.caret(line: Int, col: Int) = editor.select(listOf(CodeSel.caret(CodePos(line, col))))

    private fun CodeWorkspaceModel.type(text: String) = ime(this).commitText(text, 1)

    private fun text(model: CodeWorkspaceModel) = model.session!!.wholeText(model.active!!.buffer)

    private fun lifecycle(model: CodeWorkspaceModel): LifecycleRegistry {
        val owner = object : LifecycleOwner {
            val registry = LifecycleRegistry.createUnsafe(this)
            override val lifecycle: Lifecycle get() = registry
        }
        owner.registry.addObserver(model.lifecycleObserver)
        owner.registry.currentState = Lifecycle.State.RESUMED
        return owner.registry
    }

    private suspend fun stop(registry: LifecycleRegistry, model: CodeWorkspaceModel) {
        registry.handleLifecycleEvent(Lifecycle.Event.ON_STOP)
        model.lifecycleJob?.join()
    }

    /** The app going away: every engine project closed without a save, a fresh coordinator (a new process). */
    private suspend fun processDeath(model: CodeWorkspaceModel, coordinator: CodeCoordinator): CodeCoordinator {
        models -= model
        coordinator.closeAll()
        // A new process has no live workspace.
        CodeLiveWorkspaces.release(model.project)
        return coordinator()
    }

    /** A tab whose file changed on disk under its edits ([CodeNotice.DiskChanged]), then ON_STOP. */
    private suspend fun conflicted(model: CodeWorkspaceModel, path: String, edit: String, disk: String) {
        model.open(path)
        model.caret(0, 0)
        model.type(edit)
        File(folder(), path).writeText(disk)
        model.foregrounded()
        assertEquals(CodeNotice.DiskChanged, model.active!!.notice)
    }

    // C1

    @Test
    fun aCopyTooLargeForTheClipboardIsRefusedAndCutKeepsTheText() = main {
        val big = (0 until 5_000).joinToString("\n") { "x".repeat(100) }
        val (coordinator, id) = project(mapOf("big.txt" to big, "long.txt" to "y".repeat(30_000)))
        val model = model(coordinator, id)
        model.open("big.txt")
        val actions = CodeEditorActions(model.editor, app, null).also { it.onCommand = model::perform }
        actions.selectAll()
        assertFalse(actions.copy())
        assertEquals(CodeFailure.Limit, (model.error as CodeFailureException).failure)
        model.error = null
        actions.cut()
        assertEquals("a refused copy deletes nothing", big, text(model))
        assertFalse(model.active!!.dirty)
        // A line drawn cut at 10,000 units is copied whole.
        model.open("long.txt")
        assertTrue(model.editor.isCut(0))
        actions.selectAll()
        val sel = model.editor.selections.first()
        assertEquals(30_000, model.editor.copyText(sel.start, sel.end, CodeEditorActions.MAX_COPY)!!.length)
    }

    // I3

    @Test
    fun backspaceAtTheWindowsFirstLineJoinsTheLineAbove() = main {
        val (coordinator, id) = project(mapOf("a.txt" to (0 until 100).joinToString("\n") { "line $it" }))
        val model = model(coordinator, id)
        model.open("a.txt")
        val ime = ime(model)
        // The window follows the caret to line 60 (its first line is 60 - 32 = 28); then the caret goes to line 28.
        model.caret(60, 0)
        ime.editorChanged()
        model.caret(28, 0)
        assertTrue(ime.deleteSurroundingText(1, 0))
        assertEquals("line 27line 28", model.editor.engineText(27))
        assertEquals(99, model.editor.lineCount)
        // Code points: one emoji is two UTF-16 units, deleted whole.
        model.caret(0, 0)
        ime.commitText("😀", 1)
        assertTrue(ime.deleteSurroundingTextInCodePoints(1, 0))
        assertEquals("line 0", model.editor.engineText(0))
    }

    // I4

    @Test
    fun savesThatCloseAnotherTabStillSaveTheRest() = main {
        val (coordinator, id) = project(mapOf("a.txt" to "a", "b.txt" to "b", "c.txt" to "c"))
        val model = model(coordinator, id)
        model.open("c.txt")
        model.open("a.txt"); model.caret(0, 1); model.type("1")
        model.open("b.txt"); model.caret(0, 1); model.type("2")
        File(folder(), "c.txt").delete()
        // c's tab closed during a's save (its rescan found c gone); b was still saved, and nothing was left to ask about.
        assertTrue(model.requestClose())
        assertEquals("a1", disk("a.txt"))
        assertEquals("b2", disk("b.txt"))
        assertTrue(model.tabs.none { it.path == "c.txt" })
    }

    // I5

    @Test
    fun aReloadThatCannotOpenClosesTheTab() = main {
        val (coordinator, id) = project(mapOf("a.txt" to "one", "b.txt" to "two"))
        val model = model(coordinator, id)
        model.open("b.txt")
        model.open("a.txt")
        val file = File(folder(), "a.txt")
        file.writeText("changed")
        file.setReadable(false)
        model.foregrounded()
        assertTrue("the tab is gone", model.tabs.none { it.path == "a.txt" })
        assertNotNull(model.error)
        assertTrue(model.tabs.all { it.buffer != 0L })
    }

    // I8, N1

    @Test
    fun conflictedEditsSurviveTheProcessAndWaitForAnAnswer() = main {
        val (first, id) = project(mapOf("a.txt" to "disk"))
        val before = model(first, id)
        val registry = lifecycle(before)
        conflicted(before, "a.txt", edit = "mine ", disk = "theirs")
        stop(registry, before)
        assertEquals("a recovery copy", 1, store.recoveries(id).size)

        val coordinator = processDeath(before, first)
        val model = model(coordinator, id)
        val tab = model.active!!
        assertEquals("a.txt", tab.path)
        assertEquals(CodeNotice.Recovered, tab.notice)
        assertEquals("theirs", text(model))
        // N1: typing does nothing until the person answers, and nothing removes the copy meanwhile.
        assertTrue(model.editor.readOnly)
        model.type("zz")
        model.perform(com.usesenko.app.code.core.CodeCommand.Insert("zz"))
        assertEquals("theirs", text(model))
        model.flush()
        assertEquals(1, store.recoveries(id).size)
        // A change on disk reloads the clean tab: the notice and the copy stay.
        File(folder(), "a.txt").writeText("theirs again")
        model.foregrounded()
        assertEquals(CodeNotice.Recovered, model.active!!.notice)
        assertEquals(1, store.recoveries(id).size)
        // Keep mine: the edits go in, unsaved, then are saved; only then the copy goes.
        model.keepMine()
        assertEquals("mine disk", text(model))
        assertTrue(model.active!!.dirty)
        assertFalse(model.editor.readOnly)
        model.flush()
        assertEquals("mine disk", disk("a.txt"))
        assertTrue(store.recoveries(id).isEmpty())
    }

    @Test
    fun discardOnRecoveredEditsDropsTheCopyOnly() = main {
        val (first, id) = project(mapOf("a.txt" to "disk"))
        val before = model(first, id)
        val registry = lifecycle(before)
        conflicted(before, "a.txt", edit = "mine ", disk = "theirs")
        stop(registry, before)
        val model = model(processDeath(before, first), id)
        assertEquals(CodeNotice.Recovered, model.active!!.notice)
        model.reload()
        assertNull(model.active!!.notice)
        assertEquals("theirs", text(model))
        assertEquals("theirs", disk("a.txt"))
        assertTrue(store.recoveries(id).isEmpty())
    }

    // N2

    /** Once [armed], holds the [held]-th off-main call (counted from 1) until [release] completes. */
    private class Gate(private val held: Int) : CoroutineDispatcher() {
        @Volatile var armed = false
        val calls = AtomicInteger()
        val reached = CompletableDeferred<Unit>()
        val release = CompletableDeferred<Unit>()
        override fun dispatch(context: CoroutineContext, block: Runnable) {
            val call = if (armed) calls.incrementAndGet() else 0
            Dispatchers.IO.dispatch(context, Runnable {
                if (call == held) { reached.complete(Unit); runBlocking { release.await() } }
                block.run()
            })
        }
    }

    @Test
    fun aRescanNeverReloadsATabTypedInWhileAnotherReloads() = main {
        val (coordinator, id) = project(mapOf("b.txt" to "b", "z.txt" to "z"))
        val opening = model(coordinator, id)
        opening.open("b.txt")
        opening.open("z.txt")
        opening.close(answered = true)
        models -= opening
        // A fresh workspace restores both; then its off-main calls are counted: the rescan (1) passes, b's reopen (2) waits.
        val gate = Gate(held = 2)
        val model = model(coordinator, id, offMain = gate)
        assertEquals("z.txt", model.active!!.path)
        gate.armed = true
        File(folder(), "b.txt").writeText("b changed")
        File(folder(), "z.txt").writeText("z changed")
        val rescan = launch(start = CoroutineStart.UNDISPATCHED) { model.foregrounded() }
        withTimeout(10_000) { gate.reached.await() }
        // While b is being read, the person types in z (still clean when the rescan looked).
        model.caret(0, 0)
        model.type("typed ")
        gate.release.complete(Unit)
        rescan.join()
        val z = model.tabs.first { it.path == "z.txt" }
        assertEquals("no reload over the typing", CodeNotice.DiskChanged, z.notice)
        assertTrue(z.dirty)
        assertEquals("typed z", text(model))
    }

    // N3

    @Test
    fun removingAProjectWithUnsavedWorkIsKnownFirst() = main {
        val (first, id) = project(mapOf("a.txt" to "disk"))
        val model = model(first, id)
        val registry = lifecycle(model)
        conflicted(model, "a.txt", edit = "mine ", disk = "theirs")
        stop(registry, model)
        try {
            first.forget(id)
            fail("a held project is refused")
        } catch (refused: CodeFailureException) {
            assertEquals(CodeFailure.InUse, refused.failure)
        }
        // An unanswered close keeps the buffer: the library asks before removing it.
        model.close()
        models -= model
        assertTrue(first.hasUnsavedWork(id))
        first.forget(id)
        assertTrue(store.recoveries(id).isEmpty())
        assertFalse(first.hasUnsavedWork(id))
    }

    // N4

    @Test
    fun recoveredEditsOfADeletedFileSurviveRelaunches() = main {
        val (first, id) = project(mapOf("sub/a.txt" to "disk", "b.txt" to "b"))
        val before = model(first, id)
        val registry = lifecycle(before)
        before.open("sub/a.txt")
        before.caret(0, 0)
        before.type("mine ")
        File(folder(), "sub/a.txt").delete()
        before.foregrounded()
        assertEquals(CodeNotice.DeletedOnDisk, before.active!!.notice)
        stop(registry, before)
        // Two launches with no answer: the copy is offered each time.
        var coordinator = processDeath(before, first)
        var model = model(coordinator, id)
        assertEquals("sub/a.txt", model.active!!.path)
        assertEquals(CodeNotice.Recovered, model.active!!.notice)
        coordinator = processDeath(model, coordinator)
        model = model(coordinator, id)
        assertEquals(CodeNotice.Recovered, model.active!!.notice)
        assertEquals(1, store.recoveries(id).size)
        model.keepMine()
        model.flush()
        assertEquals("mine disk", disk("sub/a.txt"))
        assertTrue(store.recoveries(id).isEmpty())
    }

    // Unanswered close

    @Test
    fun anUnansweredCloseKeepsTheEditsForTheNextWorkspace() = main {
        val (coordinator, id) = project(mapOf("a.txt" to "disk"))
        val before = model(coordinator, id)
        conflicted(before, "a.txt", edit = "mine ", disk = "theirs")
        before.close()
        models -= before
        val model = model(coordinator, id)
        val tab = model.active!!
        assertTrue("the engine kept the edits", tab.dirty)
        assertEquals("mine disk", text(model))
        // The engine still had them: the copy went.
        assertTrue(store.recoveries(id).isEmpty())
        assertEquals("theirs", disk("a.txt"))
    }

    // I9

    @Test
    fun aSecondWorkspaceOfAnOpenProjectIsRefused() = main {
        val (coordinator, id) = project(mapOf("a.txt" to "a"))
        val first = model(coordinator, id)
        try {
            model(coordinator, id)
            fail("a second workspace opened")
        } catch (refused: CodeFailureException) {
            assertEquals(CodeFailure.OpenElsewhere, refused.failure)
        }
        first.close(answered = true)
        assertNotNull(model(coordinator, id).session)
    }

    // I1, I2

    @Test
    fun deadKeysAccentTheNextLetter() {
        assertEquals("á", codeDeadKeyText(0xB4, 'a'.code))
        assertEquals("´", codeDeadKeyText(0xB4, ' '.code))
        assertEquals("´q", codeDeadKeyText(0xB4, 'q'.code))
        assertEquals("a", codeDeadKeyText(0, 'a'.code))
    }

    @Test
    fun hardwareEditingKeys() = main {
        val (coordinator, id) = project(mapOf("a.txt" to "hello world"))
        val model = model(coordinator, id)
        model.open("a.txt")
        val commands = CodeCommands(model, CodeShortcutTable.shared(app), CodeKeyboardBarLayout.shared(app))
        model.editor.focused = true
        model.editor.actions = CodeEditorActions(model.editor, app, null).also { it.onCommand = model::perform }
        fun key(code: Int, meta: Int = 0) = CodeKeys.handle(KeyEvent(0, 0, KeyEvent.ACTION_DOWN, code, 0, meta, KeyCharacterMap.VIRTUAL_KEYBOARD, 0), commands)
        model.caret(0, 0)
        assertTrue(key(KeyEvent.KEYCODE_DPAD_RIGHT, KeyEvent.META_SHIFT_ON or KeyEvent.META_SHIFT_LEFT_ON))
        assertTrue(key(KeyEvent.KEYCODE_DPAD_RIGHT, KeyEvent.META_SHIFT_ON or KeyEvent.META_SHIFT_LEFT_ON))
        assertEquals(CodeSel(CodePos(0, 0), CodePos(0, 2)), model.editor.selections.first())
        assertTrue(key(KeyEvent.KEYCODE_MOVE_END, KeyEvent.META_SHIFT_ON or KeyEvent.META_SHIFT_LEFT_ON))
        assertEquals(CodeSel(CodePos(0, 0), CodePos(0, 11)), model.editor.selections.first())
        assertTrue(key(KeyEvent.KEYCODE_MOVE_HOME))
        assertEquals(CodeSel.caret(CodePos(0, 0)), model.editor.selections.first())
        assertTrue(key(KeyEvent.KEYCODE_A, KeyEvent.META_CTRL_ON or KeyEvent.META_CTRL_LEFT_ON))
        assertEquals(CodeSel(CodePos(0, 0), CodePos(0, 11)), model.editor.selections.first())
        assertTrue(key(KeyEvent.KEYCODE_X, KeyEvent.META_CTRL_ON or KeyEvent.META_CTRL_LEFT_ON))
        assertEquals("", text(model))
        assertTrue(model.active!!.dirty)
    }

    // Round 2

    /** A recovered tab, after a kill, beside the project: its copy holds "mine disk", the file "theirs". */
    private suspend fun recovered(files: Map<String, String> = mapOf("a.txt" to "disk")): Triple<CodeCoordinator, CodeProjectId, CodeWorkspaceModel> {
        val (first, id) = project(files)
        val before = model(first, id)
        val registry = lifecycle(before)
        conflicted(before, "a.txt", edit = "mine ", disk = "theirs")
        stop(registry, before)
        val coordinator = processDeath(before, first)
        val model = model(coordinator, id)
        assertEquals(CodeNotice.Recovered, model.tabs.first { it.path == "a.txt" }.notice)
        return Triple(coordinator, id, model)
    }

    private fun copyText(id: CodeProjectId, path: String) = store.recoveries(id)[path]?.readText()

    /** A: Discard on the project's dialog removes the copies of the tabs it was about, never a recovered one's. */
    @Test
    fun projectDiscardKeepsOtherTabsRecoveredCopies() = main {
        val (_, id, model) = recovered(mapOf("a.txt" to "disk", "b.txt" to "b"))
        conflicted(model, "b.txt", edit = "b edit ", disk = "b outside")
        assertFalse(model.requestClose())
        assertTrue(model.resolveUnsaved(CodeUnsavedChoice.DISCARD))
        assertEquals("mine disk", copyText(id, "a.txt"))
    }

    /** B: the find bar's Replace all, undo and commands are refused in a recovered tab, so no stop or close overwrites its copy. */
    @Test
    fun replaceAllInARecoveredTabIsRefused() = main {
        val (_, id, model) = recovered()
        val commands = CodeCommands(model, CodeShortcutTable.shared(app), CodeKeyboardBarLayout.shared(app))
        val find = commands.find
        find.open(replace = true)
        find.query = "theirs"
        find.replacement = "x"
        find.refresh()
        assertFalse(find.canReplace)
        find.replaceAll()
        assertFalse(model.undo())
        assertFalse(commands.canRun(CodeCommandID.TOGGLE_COMMENT))
        assertFalse(model.active!!.dirty)
        assertEquals("theirs", text(model))
        model.close()
        models -= model
        assertEquals("mine disk", copyText(id, "a.txt"))
    }

    /** C: copies follow a rename (Keep mine applies there) and go with an in-app delete; nothing comes back empty. */
    @Test
    fun recoveryCopiesFollowRenameAndDelete() = main {
        val (coordinator, id, model) = recovered(mapOf("a.txt" to "disk", "c.txt" to "c"))
        assertTrue(model.renameEntry("a.txt", "b.txt"))
        assertEquals(setOf("b.txt"), store.recoveries(id).keys)
        model.activate(model.tabs.first { it.path == "b.txt" }.id)
        model.keepMine()
        assertEquals("mine disk", text(model))
        model.flush()
        assertEquals("mine disk", disk("b.txt"))
        // A conflicted file with a copy, deleted in the tree: the copy goes, and the next load makes nothing.
        val registry = lifecycle(model)
        conflicted(model, "c.txt", edit = "c edit ", disk = "c outside")
        stop(registry, model)
        assertTrue(store.recoveries(id).containsKey("c.txt"))
        assertTrue(model.deleteEntry("c.txt"))
        assertTrue(store.recoveries(id).isEmpty())
        val next = model(processDeath(model, coordinator), id)
        assertFalse("not made again", File(folder(), "c.txt").exists())
        assertTrue(next.tabs.none { it.path == "c.txt" })
    }

    /** D: ON_STOP runs off the main thread as one block: a copy of every dirty tab first, then the saves. */
    @Test
    fun stopCopiesEveryDirtyTabOffTheMainThreadBeforeSaving() = main {
        val (coordinator, id) = project(mapOf("a.txt" to "a", "b.txt" to "b"))
        var seen: Map<String, String?>? = null
        var onMain: Boolean? = null
        val model = model(coordinator, id, beforeStopSaves = {
            onMain = android.os.Looper.myLooper() == android.os.Looper.getMainLooper()
            seen = store.recoveries(id).mapValues { it.value.readText() }
        })
        val registry = lifecycle(model)
        model.open("a.txt"); model.caret(0, 1); model.type("1")
        conflicted(model, "b.txt", edit = "2", disk = "b outside")
        stop(registry, model)
        assertEquals(false, onMain)
        assertEquals(mapOf("a.txt" to "a1", "b.txt" to "2b"), seen)
        // Then the saves: a's is on disk (its copy gone), b's conflict keeps its copy.
        assertEquals("a1", disk("a.txt"))
        assertEquals(setOf("b.txt"), store.recoveries(id).keys)
    }
}
