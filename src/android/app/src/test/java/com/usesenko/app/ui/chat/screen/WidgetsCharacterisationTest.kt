package com.usesenko.app.ui.chat.screen

import com.usesenko.app.data.model.ThinkingLevel
import com.usesenko.app.ui.chat.ToolBlockStatus
import com.usesenko.app.ui.chat.screen.ChatScreenCharacterisationAdapter as A
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * The composer's popups and widgets, recorded on the pre-rewrite ChatScreenComposer /
 * ChatComposerWidgets / ChatScreen: popup placement, the slash and mention rows, the picker band
 * height, the scrollbar thumb, the floating tool bar, the tool thumbnail's text, the thinking
 * capsules and the mic and circle looks.
 */
class WidgetsCharacterisationTest {

    @Test fun `popups centre on the composer, clamp to the window and sit above it`() {
        val anchor = Box4(100, 800, 900, 1000)
        assertEquals(200 to 488, A.popupPosition(anchor, windowWidth = 1080, contentWidth = 600, contentHeight = 300, gap = 12))
        assertEquals(0 to 494, A.popupPosition(Box4(-200, 800, 100, 900), 1080, 600, 300, 6))
        assertEquals(480 to 0, A.popupPosition(Box4(900, 100, 1300, 200), 1080, 600, 300, 12))
        assertEquals(0 to 0, A.popupPosition(Box4(0, 0, 100, 50), 300, 600, 300, 12))
    }

    private val rows = listOf("compact" to false, "thinking" to false, "memory" to false, "skillA" to true, "skillB" to true)

    @Test fun `slash rows`() {
        assertEquals(SlashRowLook(false, "/compact", "primaryText", "secondaryText", "primaryText", "execute", ""),
            A.slashRow(rows, 0, "Compact", thinkingEnabled = false, thinkingSupported = true, memoryOn = false))
        assertEquals(SlashRowLook(false, "/thinking", "sendButton", "sendButton@0.7", "sendButton", "thinking=OFF", "picker"),
            A.slashRow(rows, 1, "Thinking", true, true, false))
        assertEquals(SlashRowLook(false, "/thinking", "primaryText", "secondaryText", "primaryText", "thinking=MEDIUM", "picker"),
            A.slashRow(rows, 1, "Thinking", false, true, false))
        assertEquals(SlashRowLook(false, "/thinking", "primaryText", "secondaryText", "primaryText", "none", ""),
            A.slashRow(rows, 1, "Thinking", true, false, false))
        assertEquals(SlashRowLook(false, "/memory", "primaryText", "secondaryText", "primaryText", "execute", "check"),
            A.slashRow(rows, 2, "Memory", false, false, true))
        assertEquals("block", A.slashRow(rows, 2, "Memory", false, false, false).trailing)
        assertEquals(SlashRowLook(true, "/my skill", "primaryText", "secondaryText", "primaryText", "execute+focus", ""),
            A.slashRow(rows, 3, "My Skill", false, false, false))
        assertFalse(A.slashRow(rows, 4, "B", false, false, false).dividerAbove)
        assertFalse(A.slashRow(listOf("s" to true), 0, "S", false, false, false).dividerAbove)
    }

    @Test fun `mention popup texts and selection scrolling`() {
        assertEquals("mention_scanning", A.mentionEmptyText(true))
        assertEquals("mention_no_match", A.mentionEmptyText(false))
        assertTrue(A.mentionSpinner(true))
        assertEquals("gdrive", A.mentionBadge("gdrive", "workspace"))
        assertEquals("workspace", A.mentionBadge(null, "workspace"))
        assertEquals(2, A.mentionScrollTarget(2, 3))
        assertNull(A.mentionScrollTarget(3, 3))
        assertNull(A.mentionScrollTarget(-1, 3))
    }

    @Test fun `the picker band keeps 240 dp at default scale and grows with the text up to 280`() {
        assertEquals(240f, A.pickerHeightDp(1f, 99f, 99f, 10f, 18f))
        assertEquals(240f, A.pickerHeightDp(0.85f, 99f, 99f, 10f, 18f))
        assertEquals(240f, A.pickerHeightDp(1.1f, 16.5f, 14.3f, 10f, 18f))
        assertEquals(((18f + 15f) * 1.2f + 20f) * 4 + 8f, A.pickerHeightDp(1.2f, 18f, 15f, 10f, 18f), 0.001f)
        assertEquals(280f, A.pickerHeightDp(1.5f, 22.5f, 19.5f, 10f, 18f))
        assertEquals(280f, A.pickerHeightDp(2f, 30f, 26f, 10f, 18f))
        assertEquals(((5f + 5f) * 1.2f).coerceAtLeast(18f).let { (it + 4f) * 4 + 8f }.coerceIn(240f, 280f), A.pickerHeightDp(1.3f, 5f, 5f, 2f, 18f))
    }

    @Test fun `the scrollbar thumb`() {
        assertNull(A.scrollbar(0, emptyList(), 500f, 300f, 6f))
        assertNull(A.scrollbar(3, listOf(Row(0, "a", 0, 100), Row(1, "b", 100, 100), Row(2, "c", 200, 100)), 500f, 300f, 6f))
        assertNull(A.scrollbar(4, listOf(Row(0, "a", 0, 100), Row(1, "b", 100, 100)), 500f, 300f, 6f))
        val thumb = A.scrollbar(10, listOf(Row(2, "a", -30, 100), Row(3, "b", 70, 100), Row(4, "c", 170, 100)), 250f, 300f, 6f)!!
        assertEquals(62.5f, thumb.height, 0.001f)
        assertEquals((230f / 750f) * 187.5f, thumb.top, 0.001f)
        assertEquals(293f, thumb.left, 0.001f)
        assertEquals(6f, thumb.width, 0.001f)
        val tiny = A.scrollbar(1000, listOf(Row(500, "a", 0, 10)), 100f, 50f, 3f)!!
        assertEquals(24f, tiny.height, 0.001f)
        assertNull(A.scrollbar(10, listOf(Row(0, "a", 0, 0)), 100f, 50f, 3f))
        val offTop = A.scrollbar(5, listOf(Row(0, "a", 10, 100), Row(4, "e", 110, 100)), 150f, 50f, 3f)!!
        assertEquals(0f, offTop.top, 0.001f)
    }

    // ── floating tool bar ───────────────────────────────────────────────

    @Test fun `the bar follows the newest tool unless the shown one is still running`() {
        val s = ToolBlockStatus.SUCCESS
        val r = ToolBlockStatus.RUNNING
        assertEquals(2, A.statusBarPage(listOf(s, s, r), current = 0))
        assertEquals(1, A.statusBarPage(listOf(s, r, r), current = 1))
        assertEquals(0, A.statusBarPage(listOf(ToolBlockStatus.PENDING, s), current = 0))
        assertEquals(0, A.statusBarPage(listOf(ToolBlockStatus.STREAMING, s), current = 0))
        assertEquals(1, A.statusBarPage(listOf(ToolBlockStatus.FAILED, s), current = 0))
        assertEquals(1, A.statusBarPage(listOf(s, s), current = 5))
        assertEquals(0, A.statusBarPage(emptyList(), current = 0))
    }

    @Test fun `status glyphs, titles and pagination`() {
        for (st in listOf(ToolBlockStatus.RUNNING, ToolBlockStatus.STREAMING, ToolBlockStatus.PENDING)) assertEquals("spinner", A.statusGlyph(st))
        assertEquals("CheckCircle/ToolCheckColor/overlay_completion_completed", A.statusGlyph(ToolBlockStatus.SUCCESS))
        assertEquals("Error/ToolErrorColor/overlay_completion_failed", A.statusGlyph(ToolBlockStatus.FAILED))
        assertEquals("Error/ToolErrorColor/overlay_completion_failed", A.statusGlyph(ToolBlockStatus.TIMEOUT))
        assertEquals("Close/ToolCancelColor/overlay_completion_cancelled", A.statusGlyph(ToolBlockStatus.CANCELLED))
        assertEquals("Build/onSurfaceVariant/null", A.statusGlyph(null))
        assertEquals("Run tests", A.statusTitle(Fx.tool("t", name = "shell_execute", title = "Run tests")))
        assertEquals("shell_execute", A.statusTitle(Fx.tool("t", name = "shell_execute")))
        assertNull(A.pagination(0, 1))
        assertEquals(Triple(false, "1/3", true), A.pagination(0, 3))
        assertEquals(Triple(true, "3/3", false), A.pagination(2, 3))
        assertEquals(118f, A.barStartPaddingDp(true))
        assertEquals(12f, A.barStartPaddingDp(false))
        assertEquals(27f, A.barTopPaddingDp(true))
        assertEquals(0f, A.barTopPaddingDp(false))
    }

    @Test fun `a browser step without a screenshot borrows the previous one`() {
        val shot1 = Fx.tool("b1", name = "browser_use", image = "/s/1.png")
        val shell = Fx.tool("s1", name = "shell_execute", image = "/s/x.png")
        val read = Fx.tool("b2", name = "browser_use")
        val own = Fx.tool("b3", name = "browser_use", image = "/s/3.png")
        val blocks = listOf(shot1, shell, read, own)
        assertEquals("/s/1.png", A.browserFallback(blocks, read))
        assertNull(A.browserFallback(blocks, own))
        assertNull(A.browserFallback(blocks, shell))
        assertNull(A.browserFallback(listOf(read), read))
        assertNull(A.browserFallback(listOf(Fx.tool("b0", name = "browser_use"), read), read))
        assertNull(A.browserFallback(listOf(shot1), Fx.tool("zz", name = "browser_use")))
    }

    // ── tool thumbnail text ─────────────────────────────────────────────

    @Test fun `thumbnail text keeps the last lines`() {
        val many = (1..15).joinToString("\n") { "l$it" }
        assertEquals((4..15).joinToString("\n") { "l$it" }, A.lastLines(many))
        assertEquals("", A.lastLines(""))
        assertEquals("a\n", A.lastLines("a\n"))
        assertEquals(listOf("- 3", "- 4", "- 5", "- 6", "- 7", "+ x"), A.diffLines((1..7).joinToString("\n"), "x"))
        assertEquals(listOf("+ a", "+ "), A.diffLines("", "a\n"))
        assertEquals(emptyList<String>(), A.diffLines("", ""))
    }

    @Test fun `file and memory thumbnails pick their header and body`() {
        assertEquals("b.txt", A.fileHeader("/a/b.txt", "file_read"))
        assertEquals("b.txt", A.fileHeader("b.txt", "file_write"))
        assertEquals("@chat_tool_write_file", A.fileHeader("", "file_write"))
        assertEquals("@chat_tool_read_file", A.fileHeader("/a/", "file_read"))
        assertEquals("args", A.fileBody("file_write", "args", "partial", "out"))
        assertEquals("partial", A.fileBody("file_write", "", "partial", "out"))
        assertEquals("out", A.fileBody("file_write", "", null, "out"))
        assertEquals("out", A.fileBody("file_read", "args", "partial", "out"))
        assertEquals("saved", A.memoryBody("memory_write", "saved", null, "out", "k"))
        assertEquals("@keywords(cats)\nfound", A.memoryBody("memory_get", "x", null, "found", "cats"))
        assertEquals("found", A.memoryBody("memory_get", "x", null, "found", ""))
        assertEquals("secondaryBg", A.thumbnailBackground("file_read"))
        assertEquals("secondaryBg", A.thumbnailBackground("file_write"))
        assertEquals("codeBlockBg", A.thumbnailBackground("file_edit"))
        assertEquals("codeBlockBg", A.thumbnailBackground("browser_use"))
        assertTrue(A.shellRibbon("shell_execute", ToolBlockStatus.PENDING))
        assertFalse(A.shellRibbon("shell_execute", ToolBlockStatus.SUCCESS))
        assertFalse(A.shellRibbon("file_read", ToolBlockStatus.RUNNING))
    }

    // ── thinking capsules ───────────────────────────────────────────────

    @Test fun `thinking capsules highlight the level, or the cap in orange when clamped`() {
        val upToXHigh = listOf(ThinkingLevel.LOW, ThinkingLevel.MEDIUM, ThinkingLevel.HIGH, ThinkingLevel.XHIGH)
        assertEquals(
            listOf(Capsule("LOW", false, false), Capsule("MEDIUM", true, false), Capsule("HIGH", false, false), Capsule("XHIGH", false, false)),
            A.thinkingCapsules(ThinkingLevel.MEDIUM, upToXHigh),
        )
        assertEquals(
            listOf(Capsule("LOW", false, false), Capsule("MEDIUM", false, false), Capsule("HIGH", false, false), Capsule("XHIGH", true, true)),
            A.thinkingCapsules(ThinkingLevel.ULTRA, upToXHigh),
        )
        assertEquals(upToXHigh.map { Capsule(it.name, false, false) }, A.thinkingCapsules(ThinkingLevel.OFF, upToXHigh))
        assertEquals(listOf(Capsule("OFF", true, false)), A.thinkingCapsules(ThinkingLevel.OFF, listOf(ThinkingLevel.OFF)))
        assertEquals(emptyList<Capsule>(), A.thinkingCapsules(ThinkingLevel.HIGH, emptyList()))
        assertEquals(ThinkingLevel.OFF, A.thinkingTap(ThinkingLevel.HIGH, highlighted = true))
        assertEquals(ThinkingLevel.HIGH, A.thinkingTap(ThinkingLevel.HIGH, highlighted = false))
    }

    // ── circles ─────────────────────────────────────────────────────────

    @Test fun `mic and circle looks`() {
        assertEquals(listOf("inputIconBg", "onSurfaceVariant", "inputIconBorder", "Mic", "voiceLabel"), A.micLook(false, true, false))
        assertEquals(listOf("primary@0.15", "primary", "transparent", "Mic", "chat_composer_stop_recording"), A.micLook(true, false, false))
        assertEquals(listOf("inputIconBg", "onSurfaceVariant@0.38", "inputIconBorder", "Keyboard", "keyboardLabel"), A.micLook(false, false, true))
        assertEquals(listOf("primary@0.15", "primary", "transparent", "Keyboard", "keyboardLabel"), A.micLook(true, true, true))
        assertEquals(listOf("sendButton@0.12", "sendButton"), A.circleLook(true))
        assertEquals(listOf("inputIconBg", "inputIconBorder"), A.circleLook(false))
        assertEquals(listOf("inputIconBg", "inputIconBorder"), A.circleLook(null))
    }
}
