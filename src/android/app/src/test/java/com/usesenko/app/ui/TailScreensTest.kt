package com.usesenko.app.ui

import com.usesenko.app.ui.terminal.emulator.CursorStyle
import com.usesenko.app.ui.terminal.emulator.TerminalBuffer
import com.usesenko.app.ui.terminal.emulator.TerminalCell
import com.usesenko.app.ui.terminal.emulator.TerminalColor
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
import org.junit.Assert.assertSame
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * Contract for the screen holes of `docs/cleanroom/android/tail-screens.md` that a JVM test reaches
 * (the terminal model). The holes that only draw are measured by the instrumented
 * `TailScreensHolesUiTest`.
 */
class TailScreensTest {

    private fun TerminalBuffer.write(row: Int, char: Char) {
        grid[row][0] = TerminalCell(char.code)
    }

    private fun TerminalBuffer.firstChars(): String = (0 until rows).joinToString("") { r ->
        grid[r][0].char.toChar().toString()
    }

    // --- Hole 80: what scrolling up keeps ---------------------------------------------------------

    @Test fun scrollingUpKeepsTheTopLineInTheHistory() {
        val page = TerminalBuffer(cols = 3, rows = 3)
        page.write(0, 'a'); page.write(1, 'b'); page.write(2, 'c')
        val top = page.grid[0]
        page.scrollUp(1)
        assertEquals(1, page.scrollback.size)
        assertSame(top, page.scrollback.last())
        assertEquals("bc ", page.firstChars())
        page.scrollUp(2)
        assertEquals(listOf('a', 'b', 'c'), page.scrollback.map { it[0].char.toChar() })
        assertEquals("   ", page.firstChars())
    }

    @Test fun theHistoryKeepsOnlyTheNewestLinesUpToItsLimit() {
        val page = TerminalBuffer(cols = 1, rows = 1, maxScrollback = 2)
        for (char in "wxyz") { page.write(0, char); page.scrollUp(1) }
        assertEquals(listOf('y', 'z'), page.scrollback.map { it[0].char.toChar() })
        val none = TerminalBuffer(cols = 1, rows = 1, maxScrollback = 0)
        none.write(0, 'q'); none.scrollUp(1)
        assertTrue(none.scrollback.isEmpty())
    }

    @Test fun aRegionOrAPageWithoutHistoryKeepsNothing() {
        val alternate = TerminalBuffer(cols = 1, rows = 2).apply { scrollbackEnabled = false }
        alternate.write(0, 'a'); alternate.write(1, 'b')
        alternate.scrollUp(1)
        assertTrue(alternate.scrollback.isEmpty())
        assertEquals("b ", alternate.firstChars())
        // Inside a scroll region the region's top line is what goes to the history.
        val region = TerminalBuffer(cols = 1, rows = 3)
        region.write(0, 'a'); region.write(1, 'b'); region.write(2, 'c')
        region.scrollTop = 1
        region.scrollUp(1)
        assertEquals(listOf('b'), region.scrollback.map { it[0].char.toChar() })
        assertEquals("ac ", region.firstChars())
        region.scrollUp(0); region.scrollUp(-3)
        assertEquals(1, region.scrollback.size)
    }

    // --- Hole 81: a cell in the current pen -------------------------------------------------------

    @Test fun aCellTakesThePensColoursAndAttributes() {
        val pen = CursorStyle(TerminalColor.Indexed(3), TerminalColor.Rgb(1, 2, 3), TextAttributes(TextAttributes.BOLD))
        assertEquals(
            TerminalCell(char = 'x'.code, foreground = TerminalColor.Indexed(3), background = TerminalColor.Rgb(1, 2, 3),
                attributes = TextAttributes(TextAttributes.BOLD), width = 1, isWideTrailer = false),
            pen.makeCell('x'.code),
        )
        assertEquals(2, pen.makeCell(0x4E2D, 2).width)
        assertEquals(false, pen.makeCell(0x4E2D, 2).isWideTrailer)
        assertEquals(TerminalCell.BLANK, CursorStyle().makeCell(32))
        pen.foreground = TerminalColor.Default
        assertEquals(TerminalColor.Default, pen.makeCell('y'.code).foreground)
    }

    // --- Hole 107: the blank cell ------------------------------------------------------------------

    @Test fun theBlankCellIsASpaceInTheDefaultColours() {
        val blank = TerminalCell.BLANK
        assertEquals(32, blank.char)
        assertEquals(TerminalColor.Default, blank.foreground)
        assertEquals(TerminalColor.Default, blank.background)
        assertEquals(0, blank.attributes.bits)
        assertEquals(1, blank.width)
        assertEquals(false, blank.isWideTrailer)
        assertEquals(blank.copy(char = 'a'.code), TerminalCell(char = 'a'.code))
        assertEquals(blank, TerminalCell())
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
