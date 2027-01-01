package com.usesenko.app.code

import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.compose.runtime.snapshots.Snapshot
import com.usesenko.app.code.core.CodeFold
import com.usesenko.app.code.core.CodeLayout
import com.usesenko.app.code.core.CodeLayoutMode
import com.usesenko.app.code.core.CodePanes
import com.usesenko.app.code.core.CodePhoneTab
import com.usesenko.app.code.core.CodeProjectState
import com.usesenko.app.code.core.CodeRect
import com.usesenko.app.code.core.CodeStateSaver
import com.usesenko.app.code.core.CodeStore
import com.usesenko.app.code.core.CodeTabs
import com.usesenko.app.decks.office.SlidesSharedCases
import java.io.IOException
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.launch
import kotlinx.coroutines.test.advanceTimeBy
import kotlinx.coroutines.test.runCurrent
import kotlinx.coroutines.test.runTest
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * The workspace's layout rule (Phase 2 Task 11) against src/shared/code/ui/layout-cases.json, which iOS's
 * CodeLayoutTests reads too; folds kept clear of controls; the state saver's debounce and its wait for the load; tab
 * recency and the Git branch. iOS twin: SenkoTests/Code/CodeLayoutTests.swift.
 */
class CodeLayoutTest {
    private class Case(val name: String, val width: Float, val height: Float, val accessibility: Boolean, val fold: CodeFold?,
                       val filesOpen: Boolean, val files: Float?, val senko: Float?, val expect: JSONObject)

    /** The shared cases Android runs: every one but the iPad idiom's (an iOS window class). */
    private fun cases(): List<Case> {
        val rows = SlidesSharedCases.read("shared/code/ui/layout-cases.json").getJSONArray("cases")
        return (0 until rows.length()).map { rows.getJSONObject(it) }.filter { it.optString("idiom") != "pad" }.map { row ->
            val fold = row.optJSONObject("fold")?.let { f ->
                CodeFold(CodeRect(f.getDouble("left").toFloat(), f.getDouble("top").toFloat(), f.getDouble("right").toFloat(),
                    f.getDouble("bottom").toFloat()), vertical = f.getBoolean("vertical"), halfOpened = f.getBoolean("halfOpened"))
            }
            Case(row.getString("name"), row.getDouble("width").toFloat(), row.getDouble("height").toFloat(), row.getBoolean("accessibility"),
                fold, row.optBoolean("filesOpen", true), if (row.has("filesWidth")) row.getDouble("filesWidth").toFloat() else null,
                if (row.has("senkoWidth")) row.getDouble("senkoWidth").toFloat() else null, row.getJSONObject("expect"))
        }
    }

    @Test
    fun layoutMatchesSharedCases() {
        val all = cases()
        assertTrue("the Pixel, Fold, tablet and Duo cases", all.size >= 24)
        for (row in all) {
            val mode = CodeLayout.mode(row.width, row.height, row.accessibility, row.fold)
            assertEquals(row.name, row.expect.getString("mode"), mode.name.lowercase())
            if (mode != CodeLayoutMode.WIDE) continue
            val columns = CodeLayout.columns(row.width, row.filesOpen, row.files, row.senko, row.fold)
            assertEquals("${row.name}: files", row.expect.getDouble("files").toFloat(), columns.files, 0.001f)
            assertEquals("${row.name}: editor", row.expect.getDouble("editor").toFloat(), columns.editor, 0.001f)
            assertEquals("${row.name}: senko", row.expect.getDouble("senko").toFloat(), columns.senko, 0.001f)
            val used = columns.files + columns.filesGap + columns.editor + if (columns.senko > 0) columns.senkoGap + columns.senko else 0f
            assertEquals("${row.name}: the panes fill the width", row.width, used, 0.001f)
            if (row.fold == null) assertTrue("${row.name}: the editor keeps its room", columns.editor >= CodeLayout.EDITOR_MIN)
        }
        assertEquals(260f, CodeLayout.columns(1600f, true).files)
        assertEquals(533f, CodeLayout.columns(1600f, true).senko)
        assertEquals(200f, CodeLayout.columns(1600f, true, files = 120f).files)
        assertEquals(360f, CodeLayout.columns(1600f, true, files = 900f).files)
    }

    @Test
    fun noControlSitsOnTheHinge() {
        val folded = cases().filter { it.fold != null }
        assertTrue("Fold and Duo cases, book and tabletop", folded.size >= 6)
        for (row in folded) {
            val fold = row.fold!!
            val mode = CodeLayout.mode(row.width, row.height, row.accessibility, fold)
            val columns = CodeLayout.columns(row.width, row.filesOpen, row.files, row.senko, fold)
            val controls = CodeLayout.controls(mode, columns, row.width, row.height, fold)
            assertTrue(controls.isNotEmpty())
            for (control in controls) {
                val across = if (fold.vertical) control.left < fold.rect.right && control.right > fold.rect.left
                else control.top < fold.rect.bottom && control.bottom > fold.rect.top
                assertFalse("${row.name}: $control sits on the fold ${fold.rect}", across)
            }
            if (fold.isBook && mode == CodeLayoutMode.WIDE) {
                assertFalse("${row.name}: the divider at the fold doesn't drag", if (row.filesOpen) columns.filesDrags else columns.senkoDrags)
            }
            if (fold.isTabletop) assertEquals("${row.name}: tabletop keeps the phone tabs", CodeLayoutMode.PHONE, mode)
        }
    }

    /** The studio shell's panes: nothing in the place of a hidden Files, and no column for a closed Senko. iOS twin: CodeLayoutTests. */
    @Test
    fun studioColumnsGiveTheStageWhatIsHidden() {
        val both = CodeLayout.studioColumns(1200f, filesOpen = true)
        assertEquals(260f, both.files)
        assertEquals(400f, both.senko)
        assertEquals("the panes fill the width", 1200f, both.files + both.filesGap + both.editor + both.senkoGap + both.senko, 0.001f)
        val alone = CodeLayout.studioColumns(1200f, filesOpen = false, senkoOpen = false)
        assertEquals("nothing left of Files", 0f, alone.files + alone.filesGap)
        assertEquals(0f, alone.senko)
        assertEquals(1200f, alone.editor)
        assertFalse(alone.senkoDrags)
        // 781 (an unfolded Pixel Fold beside the mode column) has no room for three: Senko is in the middle, or Files is away.
        assertEquals(0f, CodeLayout.studioColumns(781f, filesOpen = true).senko)
        assertTrue(CodeLayout.studioColumns(781f, filesOpen = false).senko > 0f)
    }

    /** A book fold keeps every pane on one side; with Files hidden the page after it is Senko's, blank while it is closed. */
    @Test
    fun studioColumnsKeepToTheSidesOfABookFold() {
        val fold = CodeFold(CodeRect(360f, 0f, 360f, 700f), vertical = true, halfOpened = true)
        for (open in listOf(true, false)) {
            val columns = CodeLayout.studioColumns(781f, filesOpen = false, fold = fold, senkoOpen = open)
            assertEquals("senkoOpen $open", 360f, columns.editor, 0.001f)
            assertTrue("senkoOpen $open", columns.senko > 0f)
        }
        val files = CodeLayout.studioColumns(781f, filesOpen = true, fold = fold)
        assertEquals("Files has the page before it", 360f, files.files, 0.001f)
        assertFalse(files.filesDrags)
    }

    @OptIn(ExperimentalCoroutinesApi::class)
    @Test
    fun stateSaverWaitsForLoadAndDebounces() = runTest {
        var tab by mutableStateOf("senko")
        val written = mutableListOf<String?>()
        val saver = CodeStateSaver(backgroundScope, 500, snapshot = { CodeProjectState(phoneTab = tab) }, write = { written += it.phoneTab })
        // Before the saved tabs are back nothing is written, a flush included.
        tab = "files"
        Snapshot.sendApplyNotifications()
        saver.flush()
        assertTrue(written.isEmpty())

        saver.start(CodeProjectState(phoneTab = "files"))
        runCurrent()
        advanceTimeBy(600)
        runCurrent()
        assertTrue("the loaded state isn't written back", written.isEmpty())
        tab = "code"
        Snapshot.sendApplyNotifications()
        runCurrent()
        advanceTimeBy(300)
        tab = "git"
        Snapshot.sendApplyNotifications()
        runCurrent()
        advanceTimeBy(400)
        runCurrent()
        assertTrue("500 ms after the last change", written.isEmpty())
        advanceTimeBy(200)
        runCurrent()
        assertEquals(listOf<String?>("git"), written)
        // A flush (ON_STOP) writes at once; then nothing more after stop.
        tab = "run"
        Snapshot.sendApplyNotifications()
        saver.flush()
        assertEquals(listOf<String?>("git", "run"), written)
        saver.stop()
        tab = "code"
        Snapshot.sendApplyNotifications()
        advanceTimeBy(1_000)
        runCurrent()
        assertEquals(listOf<String?>("git", "run"), written)
    }

    /**
     * Review fix P1: a debounced write and an ON_STOP flush in flight together land in order (the newest last), and a write
     * that failed is retried by the next flush.
     */
    @OptIn(ExperimentalCoroutinesApi::class)
    @Test
    fun stateSaverWritesNewestLastAndRetriesAFailedWrite() = runTest {
        var tab by mutableStateOf("a")
        val written = mutableListOf<String?>()
        val hold = CompletableDeferred<Unit>()
        var failNext = false
        val saver = CodeStateSaver(backgroundScope, 60_000, snapshot = { CodeProjectState(phoneTab = tab) }, write = { state ->
            if (state.phoneTab == "b") hold.await()
            if (failNext) { failNext = false; throw IOException("disk full") }
            written += state.phoneTab
        })
        saver.start(CodeProjectState(phoneTab = "a"))
        tab = "b"
        Snapshot.sendApplyNotifications()
        val first = launch { saver.flush() }
        runCurrent()
        tab = "c"
        Snapshot.sendApplyNotifications()
        val second = launch { saver.flush() }
        runCurrent()
        assertTrue("the second flush waits for the first write", written.isEmpty())
        hold.complete(Unit)
        first.join()
        second.join()
        assertEquals("the newest state lands last", listOf<String?>("b", "c"), written)

        failNext = true
        tab = "d"
        Snapshot.sendApplyNotifications()
        saver.flush()
        assertEquals(listOf<String?>("b", "c"), written)
        saver.flush()
        assertEquals("the failed write is retried", listOf<String?>("b", "c", "d"), written)
    }

    @Test
    fun snapshotRoundTripsPanesPhoneTabAndRecency() {
        val tabs = CodeTabs()
        tabs.open("a.kt", preview = false)
        tabs.open("b.kt", preview = false)
        val state = CodeStateSaver.snapshot(tabs.open, 1, CodePhoneTab.GIT, senkoOpen = false, CodePanes(300.0, null, filesHidden = true),
            listOf("src"), listOf("b.kt"))
        assertEquals("git", state.phoneTab)
        assertEquals(mapOf("files" to 300.0), state.paneWidths)
        assertEquals(CodePanes(300.0, null, true), CodeStateSaver.panes(state))
        assertEquals(CodePhoneTab.GIT, CodeStateSaver.phoneTab(state))
        assertFalse(CodeStateSaver.senkoOpen(state))
        // A new project opens on Senko, over the editor; so does a state saved before the panel was kept beside the mode.
        for (first in listOf(CodeProjectState(), CodeProjectState(phoneTab = "senko"))) {
            assertEquals(CodePhoneTab.CODE, CodeStateSaver.phoneTab(first))
            assertTrue(CodeStateSaver.senkoOpen(first))
        }
        assertFalse("an earlier state on another tab", CodeStateSaver.senkoOpen(CodeProjectState(phoneTab = "git")))
        // Recency comes back: the least recent tab is the one the limit would close.
        val restored = CodeTabs()
        restored.open("a.kt", preview = false)
        restored.open("b.kt", preview = false)
        restored.restoreUse(mapOf("a.kt" to 40L, "b.kt" to 12L))
        assertTrue(restored.open[0].lastUsed > restored.open[1].lastUsed)
        restored.open("c.kt", preview = false)
        assertTrue("the next use is the newest", restored.open[2].lastUsed > 40L)
    }

    @Test
    fun gitHeadNamesTheBranch() {
        assertEquals("main", CodeStore.branch("ref: refs/heads/main\n"))
        assertEquals("feat/x", CodeStore.branch("ref: refs/heads/feat/x"))
        assertEquals("1a2b3c4", CodeStore.branch("1a2b3c4d5e6f7a8b9c0d1e2f3a4b5c6d7e8f9a0b\n"))
        assertNull(CodeStore.branch("garbage"))
    }
}
