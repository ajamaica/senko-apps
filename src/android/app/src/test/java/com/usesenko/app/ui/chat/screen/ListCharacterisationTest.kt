package com.usesenko.app.ui.chat.screen

import com.usesenko.app.data.model.ThinkingLevel
import com.usesenko.app.ui.chat.AssistantBlock
import com.usesenko.app.ui.chat.FlatChatItem
import com.usesenko.app.ui.chat.screen.ChatScreenCharacterisationAdapter as A
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * The message list's rows and the screen's routing, recorded on the pre-rewrite ChatScreen: the
 * extra items around the rows, dimming, which actions each row offers, the markdown image gallery,
 * where a tapped file opens, the flatten pipeline's split and prewarm, and small lifecycle gates.
 */
class ListCharacterisationTest {

    @Test fun `compact progress and resume sit below the rows, load-older above`() {
        val ok = listOf(Fx.user("u"), Fx.assistant("a"))
        assertEquals(listOf("<rows>"), A.listKeys(false, false, false, null, ok, false))
        assertEquals(listOf("__compact_progress__", "__resume_banner__", "<rows>", "__load_older_messages__"), A.listKeys(true, true, false, null, ok, true))
        assertEquals(listOf("<rows>"), A.listKeys(false, true, true, null, ok, false))
        assertEquals(listOf("<rows>"), A.listKeys(false, true, false, "boom", ok, false))
        val failed = listOf(Fx.assistant("a0"), Fx.user("u"), Fx.assistant("a", error = "rate limit"))
        assertEquals(listOf("<rows>"), A.listKeys(false, true, false, null, failed, false))
        val blankError = listOf(Fx.assistant("a", error = "  "))
        assertEquals(listOf("__resume_banner__", "<rows>"), A.listKeys(false, true, false, null, blankError, false))
        val olderFailed = listOf(Fx.assistant("a", error = "x"), Fx.user("u"))
        assertEquals(listOf("<rows>"), A.listKeys(false, true, false, null, olderFailed, false))
    }

    @Test fun `compacted messages dim every row of theirs except info and typing`() {
        val msgs = listOf(Fx.user("u", compacted = true), Fx.assistant("a", compacted = true), Fx.assistant("b"))
        val block = AssistantBlock(id = "k", kind = "text", content = "x")
        val rows = listOf(
            FlatChatItem.UserBubble(Fx.user("u", compacted = true)) to 0.4f,
            FlatChatItem.AssistantHeader("a") to 0.4f,
            FlatChatItem.AssistantHeader("a#2") to 0.4f,
            FlatChatItem.AssistantText("a", block, false, "x") to 0.4f,
            FlatChatItem.AssistantMarkdownBlock("a", "k", "x", 0, true, false, "x") to 0.4f,
            FlatChatItem.AssistantThinking("a", block, true, false) to 0.4f,
            FlatChatItem.AssistantToolUse("a", block, emptyList()) to 0.4f,
            FlatChatItem.AssistantInfo("a", block) to 1f,
            FlatChatItem.AssistantTyping("a") to 1f,
            FlatChatItem.AssistantError("a", "e") to 0.4f,
            FlatChatItem.AssistantLegacyContent("a", "x", false) to 0.4f,
            FlatChatItem.AssistantHeader("b") to 1f,
            FlatChatItem.AssistantHeader("zz") to 1f,
        )
        for ((row, alpha) in rows) assertEquals(row.key, alpha, A.rowAlpha(row, msgs))
    }

    @Test fun `hang diagnostics measure user text and whole-text rows from 50 000 chars`() {
        assertEquals(5, A.hangDiagLength(FlatChatItem.UserBubble(Fx.user("u", text = "hello"))))
        assertEquals(3, A.hangDiagLength(FlatChatItem.AssistantText("a", Fx.text("b", "xyzw"), false, "xyz")))
        assertEquals(0, A.hangDiagLength(FlatChatItem.AssistantLegacyContent("a", "long", false)))
        assertTrue(A.hangDiagLogs(50_000))
        assertFalse(A.hangDiagLogs(49_999))
    }

    @Test fun `user bubbles hide mutating actions while streaming and offer withdraw when queued`() {
        assertEquals(listOf("copy", "retry", "deleteFromHere", "edit"), A.userBubbleActions(streaming = false, queued = false))
        assertEquals(listOf("copy"), A.userBubbleActions(true, false))
        assertEquals(listOf("copy", "retry", "deleteFromHere", "withdraw"), A.userBubbleActions(false, true))
        assertEquals(listOf("copy", "withdraw"), A.userBubbleActions(true, true))
    }

    @Test fun `tool pills offer retry on the last cancelled call only when idle and not resumable`() {
        assertEquals(listOf("retry", "stop", "rerun", "copyDetails"), A.toolPillActions(isLastCancelled = true, streaming = false, canResume = false))
        assertEquals(listOf("stop", "rerun", "copyDetails"), A.toolPillActions(true, false, true))
        assertEquals(listOf("stop", "copyDetails"), A.toolPillActions(true, true, false))
        assertEquals(listOf("stop", "rerun", "copyDetails"), A.toolPillActions(false, false, false))
        assertTrue(A.infoRevertible("compact"))
        assertFalse(A.infoRevertible("fallback"))
        assertFalse(A.infoRevertible(""))
    }

    @Test fun `thinking rows follow the reply's snapshot level, else the chat's`() {
        assertEquals(true to true, A.thinkingRow(ThinkingLevel.HIGH, ThinkingLevel.OFF, true, true))
        assertEquals(false to false, A.thinkingRow(ThinkingLevel.OFF, ThinkingLevel.HIGH, false, false))
        assertEquals(true to false, A.thinkingRow(null, ThinkingLevel.LOW, true, false))
        assertEquals(false to true, A.thinkingRow(null, ThinkingLevel.OFF, true, true))
        assertEquals(true to false, A.thinkingRow(ThinkingLevel.MAX, ThinkingLevel.OFF, false, true))
    }

    // ── markdown image gallery ──────────────────────────────────────────

    @Test fun `the gallery collects still images across replies and starts at the tap`() {
        val msgs = listOf(
            Fx.assistant("a1", text = "![one](senko://a/1.png) and ![](https://x.y/p/two.jpg?w=1#f)"),
            Fx.user("u", text = "![mine](u.png)"),
            Fx.assistant("a2", text = "![clip](v.mp4) ![song](s.M4A?x) ![one](senko://a/1.png) ![](https://h/)"),
            Fx.assistant("a3", text = ""),
        )
        val (items, start) = A.gallery(msgs, "a2", "senko://a/1.png")!!
        assertEquals(
            listOf("senko://a/1.png" to "one", "https://x.y/p/two.jpg?w=1#f" to "two.jpg", "senko://a/1.png" to "one", "https://h/" to "https://h/"),
            items,
        )
        assertEquals(2, start)
        assertEquals(0, A.gallery(msgs, "zz", "senko://a/1.png")!!.second)
        assertEquals(1, A.gallery(msgs, "zz", "https://x.y/p/two.jpg?w=1#f")!!.second)
        assertEquals(0, A.gallery(msgs, "a1", "nope")!!.second)
        assertNull(A.gallery(listOf(Fx.assistant("a", text = "no images ![v](a.webm)")), "a", "x"))
        assertNull(A.gallery(emptyList(), "a", "x"))
    }

    @Test fun `image sources stop at whitespace and a closing paren`() {
        val (items, _) = A.gallery(listOf(Fx.assistant("a", text = "![a b](x.png \"t\") ![c](y.png)")), "a", "y.png")!!
        assertEquals(listOf("y.png" to "c"), items)
    }

    // ── sandbox file routing ────────────────────────────────────────────

    @Test fun `a tapped sandbox file opens in Docs, Sheets, or by type`() {
        assertEquals("docs", A.sandboxRoute(isDocument = true, isSheet = true, isImage = true, isVideo = false, isHtml = false))
        assertEquals("sheets", A.sandboxRoute(false, true, true, false, false))
        assertEquals("gallery", A.sandboxRoute(false, false, true, true, true))
        assertEquals("video", A.sandboxRoute(false, false, false, true, true))
        assertEquals("html", A.sandboxRoute(false, false, false, false, true))
        assertEquals("preview", A.sandboxRoute(false, false, false, false, false))
    }

    @Test fun `back and the list tap-spy dismiss whichever menu is open`() {
        fun d(s: Boolean, m: Boolean) = Recorder().also { A.dismissMenus(s, m, it) }.calls
        assertEquals(listOf("setInputText(dismissSlashMenu)", "dismissMentionMenu"), d(true, true))
        assertEquals(listOf("setInputText(dismissSlashMenu)"), d(true, false))
        assertEquals(listOf("dismissMentionMenu"), d(false, true))
        assertEquals(emptyList<String>(), d(false, false))
    }

    // ── flatten pipeline ────────────────────────────────────────────────

    @Test fun `the frozen prefix ends at the first message with a live overlay`() {
        val msgs = listOf(Fx.user("u1"), Fx.assistant("a1"), Fx.user("u2"), Fx.assistant("a2"))
        assertEquals(4, A.frozenSplit(msgs, emptyMap()))
        assertEquals(3, A.frozenSplit(msgs, mapOf("a2" to Fx.delta("x"))))
        assertEquals(1, A.frozenSplit(msgs, mapOf("a2" to Fx.delta("x"), "a1" to Fx.delta("y"))))
        assertEquals(4, A.frozenSplit(msgs, mapOf("zz" to Fx.delta("x"))))
        assertEquals(0, A.frozenSplit(emptyList(), emptyMap()))
    }

    @Test fun `the cold prewarm takes the newest markdown rows up to 16 rows or 96 000 chars`() {
        fun md(i: Int, len: Int) = FlatChatItem.AssistantMarkdownBlock("m", "b", "x".repeat(len) + i, i, false, false, "")
        val rows = (0 until 20).map { md(it, 10) } + FlatChatItem.AssistantHeader("h")
        val picked = A.prewarmPick(rows)
        assertEquals(16, picked.size)
        assertTrue(picked.first().endsWith("19"))
        assertTrue(picked.last().endsWith("4"))
        val big = listOf(md(0, 10), md(1, 60_000), md(2, 50_000))
        assertEquals(2, A.prewarmPick(big).size)
        assertEquals(emptyList<String>(), A.prewarmPick(listOf(FlatChatItem.AssistantHeader("h"))))
    }

    @Test fun `full builds log their first, slow and high-row-count steps`() {
        assertEquals(listOf("buildFlatChatItems.start", "buildFlatChatItems.firstBuild"), A.buildPerfSteps(true, true, 3, 10))
        assertEquals(listOf("buildFlatChatItems.start", "buildFlatChatItems.firstBuild", "buildFlatChatItems.highRowCount"), A.buildPerfSteps(true, true, 3, 3001))
        assertEquals(listOf("buildFlatChatItems.slow"), A.buildPerfSteps(false, true, 50, 10))
        assertEquals(emptyList<String>(), A.buildPerfSteps(false, true, 49, 9999))
        assertEquals(emptyList<String>(), A.buildPerfSteps(true, false, 500, 9999))
    }

    // ── lifecycle gates ─────────────────────────────────────────────────

    @Test fun `drafts autofocus, show no wait banner, html links open only in their chat`() {
        assertTrue(A.autoFocuses("__new__abc"))
        assertFalse(A.autoFocuses("abc__new__"))
        assertFalse(A.waitBannerShown("__new__x"))
        assertTrue(A.waitBannerShown("s1"))
        assertEquals("/var/senko/tmp/a.html", A.htmlDeepLinkPath("s1", "s1", "/tmp/a.html"))
        assertNull(A.htmlDeepLinkPath("s2", "s1", "/tmp/a.html"))
    }

    @Test fun `the tool detail closes when its block disappears and docks on wide panes`() {
        assertTrue(A.closesToolDetail("t9", listOf("t1")))
        assertFalse(A.closesToolDetail("t1", listOf("t1")))
        assertFalse(A.closesToolDetail(null, emptyList()))
        assertTrue(A.docksComputer(700f))
        assertFalse(A.docksComputer(699.9f))
        assertEquals(440f, A.computerWidthDp(1000f), 0.01f)
        assertEquals(520f, A.computerWidthDp(1400f), 0.01f)
    }
}
