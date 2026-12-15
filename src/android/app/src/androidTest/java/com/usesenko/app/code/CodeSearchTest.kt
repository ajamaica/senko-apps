package com.usesenko.app.code

import android.app.Application
import android.os.SystemClock
import android.view.KeyEvent
import androidx.compose.ui.semantics.SemanticsProperties
import androidx.compose.ui.semantics.getOrNull
import androidx.compose.ui.test.assertIsNotEnabled
import androidx.compose.ui.test.hasTestTag
import androidx.compose.ui.test.isFocused
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.test.onAllNodesWithTag
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performTextInput
import androidx.lifecycle.Lifecycle
import androidx.test.core.app.ActivityScenario
import androidx.test.core.app.ApplicationProvider
import androidx.test.platform.app.InstrumentationRegistry
import com.usesenko.app.code.core.CodeCommandID
import com.usesenko.app.code.core.CodeCoordinator
import com.usesenko.app.code.core.CodeKeyboardBarLayout
import com.usesenko.app.code.core.CodePos
import com.usesenko.app.code.core.CodeProjectId
import com.usesenko.app.code.core.CodeProjectLocation
import com.usesenko.app.code.core.CodeProjectState
import com.usesenko.app.code.core.CodeQuery
import com.usesenko.app.code.core.CodeReplaceReport
import com.usesenko.app.code.core.CodeSearchError
import com.usesenko.app.code.core.CodeSel
import com.usesenko.app.code.core.CodeShortcutTable
import com.usesenko.app.code.core.CodeStore
import com.usesenko.app.code.core.CodeTabState
import com.usesenko.app.code.ui.CodeActivity
import com.usesenko.app.code.ui.CodeCommands
import com.usesenko.app.code.core.CodePhoneTab
import com.usesenko.app.code.ui.CodeWorkspaceModel
import com.usesenko.app.office.editor.OfficeHardwareKeyboardOverride
import java.io.File
import java.util.UUID
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.delay
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.withTimeout
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Rule
import org.junit.Test

/**
 * In-file find and project search with the replace preview on the real engine (Phase 2 Task 10): find on the live
 * buffer with highlights at UTF-16 columns, replace all as one undo step, the find field keeping focus with shortcuts
 * working from it, project search flushing dirty tabs first, a project replace skipping files that moved on since the
 * preview, and Search from the Files tab opening a match. iOS twin: SenkoTests/Code/CodeSearchTests.swift and
 * SenkoUITests/CodeUITests.swift (testProjectSearchFindsAndOpensMatch).
 */
class CodeSearchTest {
    @get:Rule val compose = createComposeRule()

    private val app = ApplicationProvider.getApplicationContext<Application>()
    private val instrumentation = InstrumentationRegistry.getInstrumentation()
    private val coordinator = CodeCoordinator.shared(app)
    private val base = File(app.filesDir, "code-search-test-${UUID.randomUUID()}")
    private val ownCoordinators = mutableListOf<CodeCoordinator>()
    private val models = mutableListOf<CodeWorkspaceModel>()
    private lateinit var folder: File

    @After
    fun tearDown() = runBlocking(Dispatchers.Main) {
        OfficeHardwareKeyboardOverride.attached = null
        models.forEach { it.close() }
        ownCoordinators.forEach { it.closeAll(); it.shutdown() }
        base.deleteRecursively()
        Unit
    }

    // Fixtures

    /** A workspace on a store of its own with [open] open in the Code tab, and its commands. */
    private suspend fun workspace(files: Map<String, String>, open: String?): Pair<CodeWorkspaceModel, CodeCommands> {
        val store = CodeStore(library = File(base, "Library"), appData = File(base, "AppData"), trash = File(base, "Trash"))
        val own = CodeCoordinator(store).also { ownCoordinators += it }
        val recent = own.create("demo")
        folder = File(store.library, "demo")
        // Dated a minute back, out of the 2 s margin a search gives files written while it starts.
        for ((rel, text) in files) File(folder, rel).apply { parentFile?.mkdirs(); writeText(text); setLastModified(System.currentTimeMillis() - 60_000) }
        // Autosave waits a minute: only the search's flush saves.
        val model = CodeWorkspaceModel(recent.id, own, CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate), autosaveDelayMillis = 60_000)
        models += model
        model.load()
        open?.let { model.open(it) }
        model.phoneTab = CodePhoneTab.CODE
        val commands = CodeCommands(model, CodeShortcutTable.shared(app), CodeKeyboardBarLayout.shared(app))
        return model to commands
    }

    /** A library project holding [files] with [open] open in its one tab, for the activity; deleted afterwards. */
    private fun seeded(files: Map<String, String>, open: String, block: (CodeProjectId) -> Unit) {
        val recent = runBlocking {
            coordinator.create("t10-${UUID.randomUUID().toString().take(8)}").also { recent ->
                coordinator.open(recent.id)
                for (path in files.keys) coordinator.createEntry(path, dir = false, project = recent.id)
                coordinator.close(recent.id)
                val caret = listOf(CodeSel.caret(CodePos(0, 0)))
                coordinator.saveState(CodeProjectState(tabs = listOf(CodeTabState(open, caret, 0)), activeTab = 0), recent.id)
            }
        }
        val folder = File(CodeStore.application(app).library, (recent.location as CodeProjectLocation.Library).name)
        for ((path, text) in files) File(folder, path).writeText(text)
        try {
            block(recent.id)
        } finally {
            runBlocking {
                val deadline = System.currentTimeMillis() + 10_000
                while (runCatching { coordinator.deleteProject(recent.id) }.isFailure) {
                    if (System.currentTimeMillis() > deadline) fail("the project stayed held")
                    delay(100)
                }
            }
        }
    }

    private fun engineText(model: CodeWorkspaceModel): String {
        val session = model.session!!
        val tab = model.active!!
        return session.wholeText(tab.buffer)
    }

    private fun type(model: CodeWorkspaceModel, at: CodePos, text: String) {
        model.editor.select(listOf(CodeSel.caret(at)))
        model.perform(com.usesenko.app.code.core.CodeCommand.Insert(text))
    }

    /** Runs the project search for [pattern] and waits for its last page. */
    private suspend fun search(commands: CodeCommands, pattern: String, regex: Boolean = false) {
        commands.search.query = CodeQuery(pattern, regex = regex)
        commands.search.run()
        withTimeout(20_000) { while (commands.search.running) delay(20) }
    }

    private fun waitFor(tag: String, timeout: Long = 10_000) =
        compose.waitUntil(timeout) { compose.onAllNodesWithTag(tag).fetchSemanticsNodes().isNotEmpty() }

    private fun tap(tag: String) {
        waitFor(tag)
        compose.onNodeWithTag(tag).performClick()
    }

    private fun focused(tag: String) = compose.onAllNodes(hasTestTag(tag) and isFocused()).fetchSemanticsNodes().isNotEmpty()

    private fun press(keyCode: Int, meta: Int) {
        val down = SystemClock.uptimeMillis()
        instrumentation.sendKeySync(KeyEvent(down, down, KeyEvent.ACTION_DOWN, keyCode, 0, meta))
        instrumentation.sendKeySync(KeyEvent(down, SystemClock.uptimeMillis(), KeyEvent.ACTION_UP, keyCode, 0, meta))
        compose.waitForIdle()
    }

    private fun editorText(): String = compose.onNodeWithTag("code.editor.text").fetchSemanticsNode()
        .config.getOrNull(SemanticsProperties.Text)?.joinToString("\n") { it.text }.orEmpty()

    private val ctrl = KeyEvent.META_CTRL_ON or KeyEvent.META_CTRL_LEFT_ON

    // In-file find

    @Test
    fun findHighlightsUnsavedText() {
        val (model, commands) = runBlocking(Dispatchers.Main) {
            workspace(mapOf("a.txt" to "😀 needle\n日本 needle\nمرحبا needle\nhay"), open = "a.txt")
        }
        compose.setContent { com.usesenko.app.ui.theme.SenkoTheme { com.usesenko.app.code.ui.CodeEditor(model.editor, model::perform) } }
        compose.runOnIdle {
            // Typed, not saved: find reads the live buffer.
            type(model, CodePos(3, 3), " needle")
            assertTrue(model.active!!.dirty)
            assertFalse(File(folder, "a.txt").readText().contains("hay needle"))
            commands.run(CodeCommandID.FIND)
            val find = commands.find
            assertTrue(find.isOpen)
            assertFalse(find.showsReplace)
            find.query = "needle"
            runBlocking { find.refresh() }
            assertNull(find.error)
            assertEquals(listOf(CodePos(0, 3), CodePos(1, 3), CodePos(2, 6), CodePos(3, 4)), find.matches.map { it.start })
            assertEquals(4, model.editor.findMatches.size)
            // Each highlight covers exactly "needle" after the emoji (a surrogate pair), CJK and Arabic: both sides
            // count UTF-16 units.
            for (match in find.matches) {
                assertEquals("needle", model.editor.text(match.start, match.end))
                val box = model.editor.findHighlightBox(match)
                assertEquals(model.editor.xOf(match.start.line, model.editor.displayCol(match.start)), box.first, 1f)
                assertEquals(model.editor.xOf(match.end.line, model.editor.displayCol(match.end)), box.second, 1f)
                assertTrue(box.first > model.editor.xOf(match.start.line, 0))
            }
            find.next()
            assertEquals(1, find.current)
            assertEquals(listOf(CodeSel(CodePos(1, 3), CodePos(1, 9))), model.editor.selections)
            find.previous()
            find.previous()
            assertEquals("previous wraps to the last", 3, find.current)
            type(model, CodePos(3, 0), "needle ")
            runBlocking { find.refresh() }
            assertEquals(5, find.matches.size)
            find.close()
            assertFalse(find.isOpen)
            assertTrue(model.editor.findMatches.isEmpty())
        }
    }

    @Test
    fun findReplaceAllIsOneUndo() {
        val (model, commands) = runBlocking(Dispatchers.Main) { workspace(mapOf("a.kt" to "val fetchA = 1\nval fetchB = fetchA"), open = "a.kt") }
        runBlocking(Dispatchers.Main) {
            commands.run(CodeCommandID.REPLACE)
            val find = commands.find
            assertTrue(find.showsReplace)
            find.regex = true
            find.query = "fetch(\\w)"
            find.replacement = "load$1"
            find.refresh()
            assertEquals(listOf("loadA", "loadB", "loadA"), find.matches.map { it.replacement })
            find.replaceOne()
            assertEquals("val loadA = 1\nval fetchB = fetchA", engineText(model))
            assertEquals(2, find.matches.size)
            model.undo()
            assertEquals("one replace is one undo step", "val fetchA = 1\nval fetchB = fetchA", engineText(model))
            find.refresh()
            find.replaceAll()
            assertEquals("val loadA = 1\nval loadB = loadA", engineText(model))
            assertTrue(find.matches.isEmpty())
            assertTrue(model.active!!.dirty)
            assertEquals("val loadB = loadA", model.editor.engineText(1))
            model.undo()
            assertEquals("replace all is one undo step", "val fetchA = 1\nval fetchB = fetchA", engineText(model))
        }
    }

    @Test
    fun findFieldKeepsFocus() = seeded(mapOf("a.kt" to "val needle = 1\nneedle()\n"), open = "a.kt") { id ->
        OfficeHardwareKeyboardOverride.attached = true
        ActivityScenario.launch<CodeActivity>(CodeActivity.intent(app, id)).use { scenario ->
            // A project opens on the Senko tab.
            tap("code.tab.code")
            waitFor("code.editor.text")
            compose.onNodeWithTag("code.editor.text").performClick()
            compose.waitUntil(5_000) { focused("code.editor.text") }
            // Ctrl+F: the find field takes focus and keeps it while typing (the workspace root never takes it back).
            press(KeyEvent.KEYCODE_F, ctrl)
            compose.waitUntil(5_000) { focused("code.find.query") }
            compose.onNodeWithTag("code.find.query").performTextInput("need")
            Thread.sleep(800)
            compose.waitForIdle()
            assertTrue("typing keeps the find field focused", focused("code.find.query"))
            compose.waitUntil(5_000) { count() == app.getString(com.usesenko.app.R.string.code_find_count, 1, 2) }
            // Shortcuts from the field: Ctrl+F again keeps it, Enter steps, Shift+Enter steps back, Escape closes.
            press(KeyEvent.KEYCODE_F, ctrl)
            assertTrue(focused("code.find.query"))
            press(KeyEvent.KEYCODE_ENTER, 0)
            compose.waitUntil(5_000) { count() == app.getString(com.usesenko.app.R.string.code_find_count, 2, 2) }
            press(KeyEvent.KEYCODE_ENTER, KeyEvent.META_SHIFT_ON or KeyEvent.META_SHIFT_LEFT_ON)
            compose.waitUntil(5_000) { count() == app.getString(com.usesenko.app.R.string.code_find_count, 1, 2) }
            press(KeyEvent.KEYCODE_P, ctrl)
            waitFor("code.quickOpen.field")
            tap("code.quickOpen.close")
            compose.waitUntil(5_000) { compose.onAllNodesWithTag("code.quickOpen.field").fetchSemanticsNodes().isEmpty() }
            compose.onNodeWithTag("code.find.query").performClick()
            compose.waitUntil(5_000) { focused("code.find.query") }
            // The IME takes the first Escape while its keyboard is up (it hides it); the next one reaches the field.
            press(KeyEvent.KEYCODE_ESCAPE, 0)
            Thread.sleep(500)
            if (compose.onAllNodesWithTag("code.find").fetchSemanticsNodes().isNotEmpty()) press(KeyEvent.KEYCODE_ESCAPE, 0)
            compose.waitUntil(5_000) { compose.onAllNodesWithTag("code.find").fetchSemanticsNodes().isEmpty() }
            assertTrue("the workspace stays open", compose.onAllNodesWithTag("code.workspace.title").fetchSemanticsNodes().isNotEmpty())
            // Ctrl+Alt+F (on this layout Alt types nothing) opens find with replace.
            compose.onNodeWithTag("code.editor.text").performClick()
            press(KeyEvent.KEYCODE_F, ctrl or KeyEvent.META_ALT_ON or KeyEvent.META_ALT_LEFT_ON)
            waitFor("code.find.replace")
            tap("code.workspace.close")
            compose.waitUntil(10_000) { scenario.state == Lifecycle.State.DESTROYED }
        }
    }

    /** The find bar's "n of m". */
    private fun count(): String? = compose.onAllNodesWithTag("code.find.count").fetchSemanticsNodes().firstOrNull()
        ?.config?.getOrNull(SemanticsProperties.Text)?.joinToString { it.text }

    // Project search

    @Test
    fun projectSearchFlushesDirtyTabsFirst() = runBlocking(Dispatchers.Main) {
        val (model, commands) = workspace(mapOf("a.txt" to "hay\n", "b.txt" to "nothing\n"), open = "a.txt")
        type(model, CodePos(0, 3), " needle")
        assertTrue(model.active!!.dirty)
        assertFalse("autosave hasn't run yet", File(folder, "a.txt").readText().contains("needle"))
        search(commands, "needle")
        assertEquals(listOf("a.txt"), commands.search.results.map { it.path })
        assertEquals("hay needle", commands.search.results.single().matches.single().preview)
        assertEquals("hay needle\n", File(folder, "a.txt").readText())
        assertFalse(model.active!!.dirty)
    }

    @Test
    fun badRegexShowsInlineError() = runBlocking(Dispatchers.Main) {
        val (_, commands) = workspace(mapOf("a.txt" to "x(y"), open = "a.txt")
        commands.run(CodeCommandID.FIND)
        commands.find.regex = true
        commands.find.query = "x("
        commands.find.refresh()
        assertEquals(CodeSearchError.BAD_PATTERN, commands.find.error)
        assertTrue(commands.find.matches.isEmpty())
        commands.find.regex = false
        commands.find.refresh()
        assertNull(commands.find.error)
        assertEquals(1, commands.find.matches.size)
        search(commands, "x(", regex = true)
        assertEquals(CodeSearchError.BAD_PATTERN, commands.search.error)
        assertTrue(commands.search.results.isEmpty())
        search(commands, "x(")
        assertNull(commands.search.error)
        assertEquals(1, commands.search.results.size)
    }

    @Test
    fun truncatedNotice() {
        val (_, commands) = runBlocking(Dispatchers.Main) {
            workspace(mapOf("many.txt" to "a ".repeat(10_050)), open = null).also { search(it.second, "a") }
        }
        val search = commands.search
        assertTrue(search.truncated)
        assertEquals(10_000, search.matchCount)
        compose.setContent {
            com.usesenko.app.ui.theme.SenkoTheme {
                val plan = search.plan
                if (plan != null) com.usesenko.app.code.ui.CodeReplacePreview(search, plan)
                else com.usesenko.app.code.ui.CodeSearchPane(search, onOpen = {}, onClose = {})
            }
        }
        waitFor("code.search.summary")
        val summary = compose.onNodeWithTag("code.search.summary").fetchSemanticsNode().config.getOrNull(SemanticsProperties.Text)
            ?.joinToString { it.text }
        assertEquals(app.getString(com.usesenko.app.R.string.code_search_truncated), summary)
        // The preview opens with its notice, and Replace stays off: the query must be narrowed first.
        compose.runOnIdle { search.openPreview() }
        waitFor("code.replace.truncated")
        compose.onNodeWithTag("code.replace.apply").assertIsNotEnabled()
        assertTrue(runBlocking(Dispatchers.Main) { runCatching { search.apply(search.plan!!) }.isFailure })
        assertEquals("a ".repeat(10_050), File(folder, "many.txt").readText())
    }

    // Fix round 1

    @Test
    fun replaceSkipsReadOnlyAndVanishedClosedFiles() = runBlocking(Dispatchers.Main) {
        val long = "needle " + "x".repeat(70_000) + "\n"
        val (model, commands) = workspace(mapOf("a.txt" to "needle a\n", "b.txt" to "needle b\n", "long.txt" to long,
            "gone.txt" to "needle g\n"), open = "a.txt")
        search(commands, "needle")
        assertEquals(listOf("a.txt", "b.txt", "gone.txt", "long.txt"), commands.search.results.map { it.path })
        val plan = commands.search.preview("pin")
        File(folder, "gone.txt").delete()
        val report = commands.search.apply(plan)
        assertEquals(listOf("a.txt", "b.txt"), report.replaced)
        assertEquals(listOf("gone.txt", "long.txt"), report.skipped)
        assertEquals("pin b\n", File(folder, "b.txt").readText())
        assertEquals("the read-only file is untouched", long, File(folder, "long.txt").readText())
        assertEquals("pin a\n", engineText(model))
    }

    @Test
    fun replaceOneUsesTheReplacementJustTypedAndTheLiveBuffer() = runBlocking(Dispatchers.Main) {
        val (model, commands) = workspace(mapOf("a.kt" to "val fetchA = 1\nval fetchB = 2"), open = "a.kt")
        commands.run(CodeCommandID.REPLACE)
        val find = commands.find
        find.regex = true
        find.query = "fetch(\\w)"
        find.refresh()
        assertEquals("", find.matches.first().replacement)
        find.replacement = "load$1"
        find.replaceOne()
        assertEquals("val loadA = 1\nval fetchB = 2", engineText(model))
        type(model, CodePos(1, 0), "x ")
        find.replaceOne()
        assertEquals("val loadA = 1\nx val loadB = 2", engineText(model))
    }

    @Test
    fun fileChangedDuringSearchIsSkipped() = runBlocking(Dispatchers.Main) {
        val (_, commands) = workspace(mapOf("a.txt" to "needle a\n", "c.txt" to "needle c\n"), open = null)
        assertTrue(File(folder, "c.txt").setLastModified(System.currentTimeMillis() + 60_000))
        search(commands, "needle")
        val plan = commands.search.preview("pin")
        assertNotNull(plan.files["a.txt"]?.disk)
        assertNull("changed during the search", plan.files["c.txt"]?.disk)
        assertEquals(CodeReplaceReport(listOf("a.txt"), listOf("c.txt")), commands.search.apply(plan))
        assertEquals("needle c\n", File(folder, "c.txt").readText())
    }

    @Test
    fun projectSearchReloadsACleanTabChangedOnDisk() = runBlocking(Dispatchers.Main) {
        val (model, commands) = workspace(mapOf("a.txt" to "needle old\n"), open = "a.txt")
        File(folder, "a.txt").writeText("needle new, longer\n")
        search(commands, "needle")
        assertEquals("the tab was read again", "needle new, longer\n", engineText(model))
        assertEquals("needle new, longer", commands.search.results.single().matches.single().preview)
        assertEquals(listOf("a.txt"), commands.search.apply(commands.search.preview("pin")).replaced)
        assertEquals("pin new, longer\n", engineText(model))
    }

    @Test
    fun failedFlushShowsNoticeAndSearchesDisk() = runBlocking(Dispatchers.Main) {
        val (model, commands) = workspace(mapOf("dir/a.txt" to "needle disk\n"), open = "dir/a.txt")
        type(model, CodePos(0, 0), "needle typed ")
        val dir = File(folder, "dir")
        assertTrue(dir.setWritable(false, false))
        try {
            search(commands, "needle")
            assertTrue("the save-failed notice shows", model.active!!.notice == com.usesenko.app.code.ui.CodeNotice.SaveFailed)
            assertEquals("the search read the file on disk", listOf("needle disk"),
                commands.search.results.single().matches.map { it.preview })
            assertNull("an unsaved tab is never replaced", commands.search.preview("pin").files["dir/a.txt"]?.revision)
        } finally {
            dir.setWritable(true, false)
        }
    }

    @Test
    fun fileChangedJustBeforeSearchIsSkipped() = runBlocking(Dispatchers.Main) {
        val (_, commands) = workspace(mapOf("a.txt" to "needle a\n", "c.txt" to "needle c\n"), open = null)
        // Inside the 2 s margin: this file system keeps whole seconds, so a write during the search can read as up to a
        // second before it started.
        assertTrue(File(folder, "c.txt").setLastModified(System.currentTimeMillis()))
        search(commands, "needle")
        val plan = commands.search.preview("pin")
        assertNotNull(plan.files["a.txt"]?.disk)
        assertNull(plan.files["c.txt"]?.disk)
        assertEquals(CodeReplaceReport(listOf("a.txt"), listOf("c.txt")), commands.search.apply(plan))
    }

    @Test
    fun replaceCannotBeCancelledAndAlwaysReports() {
        val gate = kotlinx.coroutines.CompletableDeferred<Unit>()
        lateinit var search: com.usesenko.app.code.core.CodeSearchModel
        val model = runBlocking(Dispatchers.Main) {
            val (model, _) = workspace(mapOf("a.txt" to "needle a\n", "b.txt" to "needle b\n"), open = "a.txt")
            val real = model.coordinator
            // The closed-file step waits for the test, as a long one would.
            val held = object : com.usesenko.app.code.core.CodeSearchBackend by real {
                override suspend fun replaceAll(query: CodeQuery, replacement: String, files: Map<String, com.usesenko.app.code.core.CodeDiskStamp>,
                                                project: CodeProjectId, openNow: suspend (String) -> com.usesenko.app.code.core.CodeOpenFile?) =
                    gate.await().let { real.replaceAll(query, replacement, files, project, openNow) }
            }
            search = com.usesenko.app.code.core.CodeSearchModel(model, held, model.scope)
            search.query = CodeQuery("needle")
            search.run()
            kotlinx.coroutines.withTimeout(20_000) { while (search.running) delay(20) }
            search.replacement = "pin"
            search.openPreview()
            model
        }
        val shown = androidx.compose.runtime.mutableStateOf(true)
        compose.setContent {
            com.usesenko.app.ui.theme.SenkoTheme {
                val plan = search.plan
                if (shown.value && plan != null) com.usesenko.app.code.ui.CodeReplacePreview(search, plan)
            }
        }
        tap("code.replace.apply")
        compose.waitUntil(5_000) { search.applying }
        compose.onNodeWithTag("code.replace.cancel").assertIsNotEnabled()
        compose.runOnIdle {
            search.cancelPreview()
            search.hide()
            assertNotNull("nothing closes the preview while it replaces", search.plan)
            // The screen goes away anyway (another tab, the activity): the replace still finishes and reports.
            shown.value = false
        }
        compose.waitForIdle()
        gate.complete(Unit)
        compose.waitUntil(10_000) { search.report != null }
        assertEquals(CodeReplaceReport(listOf("a.txt", "b.txt"), emptyList()), search.report)
        assertEquals("pin b\n", File(folder, "b.txt").readText())
        compose.runOnIdle { assertEquals("pin a\n", engineText(model)); assertFalse(search.applying) }
    }

    // Project replace

    @Test
    fun replaceSkipsFilesChangedSincePreview() = runBlocking(Dispatchers.Main) {
        val (model, commands) = workspace(mapOf("A.txt" to "needle a\n", "B.txt" to "needle b\n", "C.txt" to "needle c\n",
            "D.txt" to "needle d\n"), open = "A.txt")
        search(commands, "needle")
        assertEquals(listOf("A.txt", "B.txt", "C.txt", "D.txt"), commands.search.results.map { it.path })
        val plan = commands.search.preview("pin")
        assertNotNull("an open file is stamped with its revision", plan.files["A.txt"]?.revision)
        assertNotNull("a closed file with its time and size", plan.files["B.txt"]?.disk)
        // After the preview: A is typed in, C rewritten on disk, D deleted.
        type(model, CodePos(0, 8), "!")
        File(folder, "C.txt").writeText("needle c, rewritten\n")
        File(folder, "D.txt").delete()
        val report = commands.search.apply(plan)
        assertEquals(listOf("B.txt"), report.replaced)
        assertEquals(listOf("A.txt", "C.txt", "D.txt"), report.skipped)
        assertEquals("pin b\n", File(folder, "B.txt").readText())
        assertEquals("needle c, rewritten\n", File(folder, "C.txt").readText())
        assertFalse(File(folder, "D.txt").exists())
        assertEquals("needle a!\n", engineText(model))
        // A's undo stack is unchanged: one undo takes back the typing, not a replace.
        model.undo()
        assertEquals("needle a\n", engineText(model))
    }

    @Test
    fun replaceInOpenFileIsOneUndo() = runBlocking(Dispatchers.Main) {
        val (model, commands) = workspace(mapOf("a.txt" to "needle 1\nneedle 2\n", "b.txt" to "needle 3\n"), open = "a.txt")
        search(commands, "needle")
        val report = commands.search.apply(commands.search.preview("pin").including(setOf("a.txt")))
        assertEquals(CodeReplaceReport(listOf("a.txt"), emptyList()), report)
        assertEquals("pin 1\npin 2\n", engineText(model))
        assertEquals("an unchecked file is left alone", "needle 3\n", File(folder, "b.txt").readText())
        assertTrue("an open file changes as unsaved edits", model.active!!.dirty)
        assertEquals("pin 2", model.editor.engineText(1))
        model.undo()
        assertEquals("needle 1\nneedle 2\n", engineText(model))
        assertEquals("needle 1", model.editor.engineText(0))
    }

    @Test
    fun projectSearchFindsAndOpensMatch() = seeded(mapOf("README.md" to "# demo\n", "b.md" to "other\n"), open = "b.md") { id ->
        OfficeHardwareKeyboardOverride.attached = true
        ActivityScenario.launch<CodeActivity>(CodeActivity.intent(app, id)).use { scenario ->
            tap("code.tab.files")
            tap("code.files.search")
            waitFor("code.search.query")
            compose.waitUntil(5_000) { focused("code.search.query") }
            compose.onNodeWithTag("code.search.query").performTextInput("demo")
            waitFor("code.search.file.README.md")
            // The field keeps focus while the results come in under it.
            Thread.sleep(800)
            compose.waitForIdle()
            assertTrue("the search field keeps focus", focused("code.search.query"))
            compose.waitUntil(10_000) {
                compose.onAllNodesWithTag("code.search.summary").fetchSemanticsNodes().firstOrNull()
                    ?.config?.getOrNull(SemanticsProperties.Text)?.joinToString()?.contains("1") == true
            }
            tap("code.search.match")
            waitFor("code.tabs.tab.README.md")
            compose.waitUntil(5_000) { editorText().contains("# demo") }
            assertTrue("search closed on the phone", compose.onAllNodesWithTag("code.search.query").fetchSemanticsNodes().isEmpty())
            tap("code.workspace.close")
            compose.waitUntil(10_000) { scenario.state == Lifecycle.State.DESTROYED }
        }
    }
}
