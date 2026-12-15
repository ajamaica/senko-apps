package com.usesenko.app.ui.chat.messages

import com.usesenko.app.R
import com.usesenko.app.ui.chat.AssistantBlock
import com.usesenko.app.ui.chat.ToolBlockStatus
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.util.Locale

/** Unit tests of the slice C2 pure types themselves (the old/new parity lives in MessageViewsCharacterisationTest). */
class MessageViewTypesTest {

    private fun call(name: String = "file_read", args: String = "", content: String = "", status: ToolBlockStatus? = ToolBlockStatus.SUCCESS, id: String = "t") =
        AssistantBlock(id = id, kind = "tool_use", content = content, toolStatus = status, toolName = name, toolArgs = args)

    @Test fun `tool args read parsed fields, then partial input, else empty`() {
        assertEquals("a", ToolArgs("""{"k":"a"}""").text("k"))
        assertEquals("par", ToolArgs("""{"k":"par""").text("k"))
        assertEquals("", ToolArgs("""{"k":1}""").text("missing"))
        assertEquals("1", ToolArgs("""{"k":1}""").text("k"))
        assertEquals(0, ToolArgs("not json").json.length())
        assertNull(ToolArgs.parse(""))
    }

    @Test fun `pill model gathers the status look and the menu`() {
        val pill = ToolPillModel.of(call(status = ToolBlockStatus.RUNNING).copy(durationMs = 900), canStop = true, canRerun = true, canCopyDetails = false)
        assertTrue(pill.isLive)
        assertTrue(pill.showsStop)
        assertNull(pill.duration)
        assertEquals(ToolStatusLook.Tint.ACCENT, pill.tint)
        assertEquals(R.string.backup_history_running, pill.stateLabel)
        assertEquals(listOf(MessageMenuItem.RERUN_FROM_HERE), pill.menu)
        assertTrue(pill.longPressOpensMenu)
        assertEquals("1,5s", ToolPillModel.pillDuration(1_500, Locale.GERMANY))
        assertEquals("1.5s", ToolPillModel.pillDuration(1_500, Locale.US))
    }

    @Test fun `sheet action outcomes are typed`() {
        val shell = call("shell_execute", """{"command":"make"}""")
        assertEquals(ToolSheetAction.Tap.OpenTerminal("make"), ToolSheetAction.tap(shell, listOf(shell), ToolArgs(shell.toolArgs)))
        val other = call(content = "x")
        assertEquals(ToolSheetAction.Tap.Copy("x"), ToolSheetAction.tap(other, listOf(other), ToolArgs("")))
        assertEquals(ToolSheetAction.Tap.Nothing, ToolSheetAction.tap(call(), emptyList(), ToolArgs("")))
    }

    @Test fun `diff lines mark added rows`() {
        assertEquals(
            listOf(DiffLines.Line("- a", false), DiffLines.Line("+ b", true), DiffLines.Line("+ c", true)),
            DiffLines.of("a", "b\nc"),
        )
        assertEquals(emptyList<DiffLines.Line>(), DiffLines.of("", ""))
    }

    @Test fun `file edit footer needs a stopped call and something to show`() {
        val edit = ToolSheetBody.FileEdit("", "", "", "", null)
        assertFalse(edit.showsFooter(live = false))
        assertTrue(edit.copy(path = "p").showsFooter(live = false))
        assertFalse(edit.copy(path = "p").showsFooter(live = true))
        assertTrue(edit.copy(resultDetail = "(x)").showsFooter(live = false))
        assertEquals(3, edit.copy(removed = "é", added = "a").byteCount)
    }

    @Test fun `reveal window grows to the end and never past it`() {
        val r = ToolOutputReveal.of((1..450).joinToString("\n"))
        assertEquals(12, r.total)
        var shown = r.initial
        val steps = mutableListOf(shown)
        while (r.hasMore(shown)) { shown = r.next(shown); steps += shown }
        assertEquals(listOf(5, 10, 12), steps)
        assertEquals(80, r.moreLines(10))
        assertEquals(0, r.remainingLines(12))
        assertEquals(0, ToolOutputReveal.of("").total)
        assertFalse(ToolOutputReveal.of("").hasMore(0))
    }

    @Test fun `thinking window keeps short text whole`() {
        val w = ThinkingRules.window("short")
        assertEquals("short", w.text)
        assertFalse(w.truncated)
        assertEquals(0 to 0, w.hintArgs(5))
    }

    @Test fun `menu entries map to labels and glyphs`() {
        for (item in MessageMenuItem.entries) {
            assertTrue(MessageIcons.menuLabel(item) != 0)
            assertEquals(item == MessageMenuItem.DELETE_FROM_HERE, MessageIcons.menuIsDestructive(item))
        }
        assertEquals("Filled.Refresh", MessageIcons.menuIcon(MessageMenuItem.RERUN_FROM_HERE).name)
    }

    @Test fun `sheet status of each stopped state`() {
        assertEquals(ToolStatusLook.SheetGlyph.CLOCK, ToolStatusLook.sheetStatus(ToolBlockStatus.TIMEOUT).glyph)
        assertEquals(ToolStatusLook.Tint.ERROR, ToolStatusLook.sheetStatus(ToolBlockStatus.TIMEOUT).tint)
        assertEquals(ToolStatusLook.SheetGlyph.CHECK_CIRCLE, ToolStatusLook.sheetStatus(null).glyph)
        assertTrue(ToolStatusLook.isFailure(ToolBlockStatus.FAILED))
        assertFalse(ToolStatusLook.isFailure(ToolBlockStatus.CANCELLED))
    }

    @Test fun `attachments keep order and generic uri type`() {
        val a = UserAttachments.of(listOf(1, 2), listOf("a", "b", "c"), listOf(9))
        assertEquals(listOf(UserAttachments.Image(1, "a"), UserAttachments.Image(2, "b")), a.images)
        assertEquals(listOf(UserAttachments.File("c", 9)), a.files)
    }

    @Test fun `user menu always starts with copy`() {
        assertEquals(MessageMenuItem.COPY, UserBubbleRules.menu(true, true, true).first())
        assertEquals(MessageMenuItem.DELETE_FROM_HERE, UserBubbleRules.menu(true, true, true).last())
    }

    @Test fun `info divider rules never go negative`() {
        val l = InfoDivider.layout(50, 200, 8)
        assertEquals(0, l.ruleWidth)
        assertEquals(8, l.labelX)
        assertEquals(50, l.secondRuleX)
        assertEquals(40, InfoDivider.labelMaxWidth(50))
    }

    @Test fun `swipe hint hidden until the drag starts`() {
        assertNull(SwipeHintLook.of(0f, 0.8f, false))
        assertEquals(R.string.composer_swipe_release_to_queue, SwipeHintLook.of(0.01f, 0.8f, true)!!.label)
    }

    @Test fun `assistant plan error comes last`() {
        val m = com.usesenko.app.ui.chat.ChatMessage(
            "m", "assistant", "", toolBlocks = listOf(AssistantBlock("x", "text", "hi")), error = "e",
        )
        val rows = AssistantMessagePlan.rows(m)
        assertEquals(AssistantRow.Error("e"), rows.last())
        assertEquals(2, rows.size)
    }
}
