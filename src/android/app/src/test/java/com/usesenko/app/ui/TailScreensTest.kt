package com.usesenko.app.ui

import com.usesenko.app.ui.terminal.emulator.TerminalEmulator
import com.usesenko.app.ui.terminal.emulator.TerminalFrame
import com.usesenko.app.ui.terminal.emulator.TerminalNative
import com.usesenko.app.ui.terminal.emulator.TerminalPalette
import com.usesenko.app.ui.terminal.emulator.TextAttributes
import android.content.ContextWrapper
import android.content.SharedPreferences
import com.usesenko.app.data.db.ChatDao
import com.usesenko.app.data.db.FolderEntity
import com.usesenko.app.data.repository.ChatRepository
import com.usesenko.app.data.repository.ProviderRepository
import com.usesenko.app.data.repository.ProviderConfigStorageFixture
import com.usesenko.app.testing.MemoryPreferences
import com.usesenko.app.ui.sessions.GroupChoice
import com.usesenko.app.ui.sessions.SessionListViewModel
import java.lang.reflect.Proxy
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.flow.flowOf
import kotlinx.coroutines.test.resetMain
import kotlinx.coroutines.test.setMain
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * Contract for the screen holes of `docs/cleanroom/android/tail-screens.md` that a JVM test reaches
 * (the terminal model). The holes that only draw are measured by the instrumented
 * `TailScreensHolesUiTest`.
 */
class TailScreensTest {

    /** The lines on show, each without the blanks it ends with. */
    private fun TerminalEmulator.lines(): List<String> = (0 until rows).map { row -> getSelectedText(0, row, cols - 1, row) }
    private fun TerminalEmulator.type(text: String) { feed(text.toByteArray()) }

    // --- Hole 80: what scrolling up keeps ---------------------------------------------------------

    @Test fun scrollingUpKeepsTheTopLineInTheHistory() {
        val terminal = TerminalEmulator(cols = 3, rows = 3)
        terminal.type("a\r\nb\r\nc")
        terminal.scrollOffset = 1
        assertEquals("nothing has scrolled off yet", 0, terminal.scrollOffset)
        terminal.type("\r\nd")
        assertEquals(listOf("b", "c", "d"), terminal.lines())
        terminal.scrollOffset = 5
        assertEquals(1, terminal.scrollOffset)
        assertEquals(listOf("a", "b", "c"), terminal.lines())
        terminal.scrollOffset = -2
        assertEquals(listOf("b", "c", "d"), terminal.lines())
    }

    @Test fun theHistoryKeepsOnlyTheNewestLinesUpToItsLimit() {
        val terminal = TerminalEmulator(cols = 4, rows = 1)
        terminal.type((0..2100).joinToString("\r\n"))
        assertEquals(listOf("2100"), terminal.lines())
        terminal.scrollOffset = Int.MAX_VALUE
        assertEquals(2000, terminal.scrollOffset)
        assertEquals(listOf("100"), terminal.lines())
    }

    @Test fun theAlternateScreenKeepsNothingAndShowsItsOwnLines() {
        val terminal = TerminalEmulator(cols = 3, rows = 2)
        terminal.type("a\r\nb\r\nc")
        terminal.scrollOffset = 1
        assertEquals(listOf("a", "b"), terminal.lines())
        terminal.type("\u001b[?1049hx\r\ny\r\nz")
        assertTrue(terminal.isAlternateActive)
        assertEquals("a program's own screen is shown from its last line", listOf("y", "z"), terminal.lines())
        terminal.scrollOffset = 3
        assertEquals(0, terminal.scrollOffset)
        terminal.type("\u001b[?1049l")
        assertEquals(listOf("b", "c"), terminal.lines())
        terminal.scrollOffset = 3
        assertEquals(listOf("a", "b"), terminal.lines())
        // A reset empties the history with the screen.
        terminal.type("\u001bc")
        assertEquals(listOf("", ""), terminal.lines())
        assertEquals(0, terminal.scrollOffset)
    }

    // --- Hole 81: a cell in the current pen -------------------------------------------------------

    @Test fun aCellTakesThePensColoursAndAttributes() {
        val terminal = TerminalEmulator(cols = 6, rows = 1)
        terminal.type("\u001b[1;33;48;2;1;2;3mx\u001b[0m中y")
        val frame = TerminalFrame().also(terminal::read)
        assertEquals(listOf('x'.code, (1 shl 24) or 3, (2 shl 24) or 0x010203, TextAttributes.BOLD), frame.cells.slice(0 until 4))
        assertEquals("a wide character says so on its left half", 0x4E2D or TerminalNative.WIDE, frame.cells[frame.index(0, 1)])
        assertEquals("and its right half holds no character", TerminalNative.TRAILER, frame.cells[frame.index(0, 2)])
        assertEquals(listOf('y'.code, 0, 0, 0), frame.cells.slice(frame.index(0, 3) until frame.index(0, 4)))
        assertEquals("x中y", terminal.getSelectedText(0, 0, 5, 0))
        assertEquals(0 to 4, frame.cursorRow to frame.cursorCol)
    }

    @Test fun aCellsColoursAreThePalettes() {
        assertEquals(TerminalPalette.defaultForegroundArgb, TerminalPalette.argb(0, isForeground = true))
        assertEquals(TerminalPalette.defaultBackgroundArgb, TerminalPalette.argb(0, isForeground = false))
        assertEquals(0xffcd0000.toInt(), TerminalPalette.argb((1 shl 24) or 1, isForeground = true))
        assertEquals("bold text in a named colour takes its bright twin", 0xffff0000.toInt(), TerminalPalette.argb((1 shl 24) or 1, isForeground = true, bold = true))
        assertEquals("a background does not", 0xffcd0000.toInt(), TerminalPalette.argb((1 shl 24) or 1, isForeground = false, bold = true))
        assertEquals(0xffff0000.toInt(), TerminalPalette.argb((1 shl 24) or 196, isForeground = true))
        assertEquals(0xff5f87af.toInt(), TerminalPalette.argb((1 shl 24) or 67, isForeground = true))
        assertEquals(0xff080808.toInt(), TerminalPalette.argb((1 shl 24) or 232, isForeground = true))
        assertEquals(0xffeeeeee.toInt(), TerminalPalette.argb((1 shl 24) or 255, isForeground = true))
        assertEquals(0xff010203.toInt(), TerminalPalette.argb((2 shl 24) or 0x010203, isForeground = false))
    }

    // --- Hole 107: the blank cell ------------------------------------------------------------------

    @Test fun theBlankCellIsEmptyAndReadsAsASpace() {
        val terminal = TerminalEmulator(cols = 4, rows = 2)
        terminal.type("a  b")
        val frame = TerminalFrame().also(terminal::read)
        assertEquals("a space and a cell never written are the same cell", List(8) { 0 }, frame.cells.slice(frame.index(0, 1) until frame.index(0, 3)))
        assertEquals(List(16) { 0 }, frame.cells.slice(frame.index(1, 0) until frame.index(1, 0) + 16))
        assertEquals("a  b", terminal.getSelectedText(0, 0, 3, 0))
        assertEquals("a  b\n", terminal.getSelectedText(0, 0, 3, 1))
    }

    // --- What the terminal tells its host ---------------------------------------------------------

    @Test fun repliesModesAndChangesReachTheHost() {
        val terminal = TerminalEmulator(cols = 10, rows = 4)
        val replies = mutableListOf<String>()
        var changes = 0
        terminal.onResponse = { replies += String(it) }
        terminal.onChange = { changes++ }
        terminal.type("ab\u001b[6n\u001b[5n")
        assertEquals(listOf("\u001b[1;3R", "\u001b[0n"), replies)
        assertEquals(1, changes)
        assertEquals(listOf(false, false, true, true), listOf(terminal.applicationCursorKeys, terminal.bracketedPaste, terminal.autoWrap, terminal.cursorVisible))
        terminal.type("\u001b[?1h\u001b[?2004h\u001b[?25l\u001b=")
        assertEquals(listOf(true, true, false, true), listOf(terminal.applicationCursorKeys, terminal.bracketedPaste, terminal.cursorVisible, terminal.applicationKeypad))
        terminal.resize(10, 4)
        assertEquals("the size it already has changes nothing", 2, changes)
        terminal.resize(0, 9000)
        assertEquals("a size is at least one cell and no more than a screen", 1 to 512, terminal.cols to terminal.rows)
        assertEquals(3, changes)
        val frame = TerminalFrame().also(terminal::read)
        assertEquals(1 to 512, frame.cols to frame.rows)
        assertEquals(false, frame.cursorVisible)
    }

    // --- Hole 79: applying a group choice ---------------------------------------------------------

    private class GroupRun(val vm: SessionListViewModel, val folders: MutableList<FolderEntity>, val moves: MutableList<Pair<String, String?>>)

    private fun groupRun(failFolders: Boolean = false): GroupRun {
        val folders = mutableListOf<FolderEntity>()
        val moves = mutableListOf<Pair<String, String?>>()
        val dao = Proxy.newProxyInstance(ChatDao::class.java.classLoader, arrayOf(ChatDao::class.java)) { _, method, raw ->
            val a = raw ?: emptyArray()
            when (method.name) {
                "observeSessions", "observeFolders" -> flowOf(emptyList<Any>())
                "insertFolder" -> { if (failFolders) error("disk full"); folders += a[0] as FolderEntity; Unit }
                "setSessionFolder" -> { moves += (a[0] as String) to (a[1] as String?); Unit }
                "toString" -> "FakeChatDao"
                "hashCode" -> 0
                "equals" -> false
                else -> error("unexpected ChatDao.${method.name}")
            }
        } as ChatDao
        val preferences = MemoryPreferences()
        val context = object : ContextWrapper(null) {
            override fun getSharedPreferences(name: String?, mode: Int): SharedPreferences = preferences
        }
        val providers = ProviderRepository(context, MemoryPreferences(), ProviderConfigStorageFixture().dao, false) { MemoryPreferences() }
        return GroupRun(SessionListViewModel(ChatRepository(dao), providers, context), folders, moves)
    }

    @OptIn(ExperimentalCoroutinesApi::class)
    private fun <T> onMain(action: () -> T): T {
        Dispatchers.setMain(Dispatchers.Unconfined)
        try { return action() } finally { Dispatchers.resetMain() }
    }

    @Test fun aCreatedGroupNamedAsTheSuggestionIsTheAssistantsAndTakesTheChats() = onMain {
        val run = groupRun()
        run.vm.groupSuggestion.value = SessionListViewModel.GroupSuggestion.Create(" Work ", null)
        run.vm.groupPickerRequest.value = SessionListViewModel.GroupPickerRequest(listOf("s1", "s2"), anyFiled = false, fromMultiSelect = false)
        run.vm.applyGroupChoice(GroupChoice.Create("work", null))
        val folder = run.folders.single()
        assertEquals(FolderEntity.ORIGIN_AI, folder.origin)
        assertEquals(listOf("s1" to folder.id, "s2" to folder.id), run.moves)
        assertNull(run.vm.groupPickerRequest.value)
    }

    @Test fun aCreatedGroupWithAnotherNameIsTheUsers() = onMain {
        val run = groupRun()
        run.vm.groupSuggestion.value = SessionListViewModel.GroupSuggestion.Create("Work", null)
        run.vm.groupPickerRequest.value = SessionListViewModel.GroupPickerRequest(listOf("s3"), anyFiled = false, fromMultiSelect = false)
        run.vm.applyGroupChoice(GroupChoice.Create("Travel", null))
        val folder = run.folders.single()
        assertEquals(FolderEntity.ORIGIN_MANUAL, folder.origin)
        assertEquals(listOf("s3" to folder.id), run.moves)
        assertNull(run.vm.groupPickerRequest.value)
    }

    @Test fun withoutARequestAGroupChoiceDoesNothing() = onMain {
        val run = groupRun()
        run.vm.applyGroupChoice(GroupChoice.Create("Travel", null))
        assertTrue(run.folders.isEmpty())
        assertTrue(run.moves.isEmpty())
    }

    @OptIn(ExperimentalCoroutinesApi::class)
    @Test fun aSecondTapWhileAChoiceIsAppliedIsIgnored() {
        val main = kotlinx.coroutines.test.StandardTestDispatcher()
        Dispatchers.setMain(main)
        try {
            val run = groupRun()
            run.vm.groupPickerRequest.value = SessionListViewModel.GroupPickerRequest(listOf("s1"), anyFiled = false, fromMultiSelect = false)
            run.vm.applyGroupChoice(GroupChoice.Create("Travel", null))
            run.vm.applyGroupChoice(GroupChoice.Create("Travel", null))
            main.scheduler.advanceUntilIdle()
            assertEquals(1, run.folders.size)
            assertEquals(listOf("s1" to run.folders.single().id), run.moves)
            assertNull(run.vm.groupPickerRequest.value)
        } finally { Dispatchers.resetMain() }
    }

    @Test fun aFailedChoiceIsCaughtAndLeavesThePickerOpenForAnotherTry() = onMain {
        val run = groupRun(failFolders = true)
        val request = SessionListViewModel.GroupPickerRequest(listOf("s1"), anyFiled = false, fromMultiSelect = false)
        run.vm.groupPickerRequest.value = request
        val thread = Thread.currentThread()
        val previous = thread.uncaughtExceptionHandler
        val uncaught = mutableListOf<Throwable>()
        thread.uncaughtExceptionHandler = Thread.UncaughtExceptionHandler { _, error -> uncaught += error }
        try { run.vm.applyGroupChoice(GroupChoice.Create("Travel", null)) } finally { thread.uncaughtExceptionHandler = previous }
        assertEquals(emptyList<Throwable>(), uncaught)
        assertTrue(run.moves.isEmpty())
        assertEquals(request, run.vm.groupPickerRequest.value)
        // After review: the picker is told, so it can say the move did not happen.
        assertTrue(run.vm.groupApplyFailed.value)
        run.vm.applyGroupChoice(GroupChoice.RemoveFromGroup)
        assertEquals(false, run.vm.groupApplyFailed.value)
        assertEquals(listOf<Pair<String, String?>>("s1" to null), run.moves)
        assertNull(run.vm.groupPickerRequest.value)
    }
}
