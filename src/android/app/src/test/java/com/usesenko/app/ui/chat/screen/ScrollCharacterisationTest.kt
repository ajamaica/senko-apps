package com.usesenko.app.ui.chat.screen

import com.usesenko.app.ui.chat.FlatChatItem
import com.usesenko.app.ui.chat.ScrollFollowKey
import com.usesenko.app.ui.chat.ToolBlockStatus
import com.usesenko.app.ui.chat.screen.ChatScreenCharacterisationAdapter as A
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * The message list's scroll-follow rules, recorded on the pre-rewrite ChatScreen / ChatScreenEffects:
 * the at-bottom test, user-intent bookkeeping, every programmatic pin's gate and source name, the
 * streaming glide, the floating buttons and the up-button's turn walk.
 */
class ScrollCharacterisationTest {

    @Test fun `near bottom is index 0 within the threshold, truncated to whole pixels`() {
        assertTrue(A.isNearBottom(0, 0, 32f))
        assertTrue(A.isNearBottom(0, 32, 32.9f))
        assertFalse(A.isNearBottom(0, 33, 32.9f))
        assertFalse(A.isNearBottom(1, 0, 84f))
        assertTrue(A.isNearBottom(0, 84, 84f))
    }

    @Test fun `content overflows when it can scroll, hides items or is taller than the viewport`() {
        assertFalse(A.contentOverflows(false, false, 2, listOf(100, 100), 0, 500))
        assertTrue(A.contentOverflows(true, false, 2, listOf(100, 100), 0, 500))
        assertTrue(A.contentOverflows(false, true, 2, listOf(100, 100), 0, 500))
        assertTrue(A.contentOverflows(false, false, 3, listOf(100, 100), 0, 500))
        assertTrue(A.contentOverflows(false, false, 2, listOf(300, 250), 0, 500))
        assertFalse(A.contentOverflows(false, false, 2, listOf(300, 200), 0, 500))
        assertTrue(A.contentOverflows(false, false, 2, listOf(300, 200), 100, 500))
        assertFalse(A.contentOverflows(false, false, 0, emptyList(), 0, 0))
    }

    @Test fun `the average item size is an integer mean, zero when nothing was seen`() {
        assertEquals(0, A.avgItemSize(emptyList()))
        assertEquals(33, A.avgItemSize(listOf(10, 40, 50)))
        assertEquals(7, A.avgItemSize(listOf(7)))
    }

    @Test fun `drag end and returning to the bottom decide the scrolled-away intent`() {
        assertTrue(A.awayAfterDragStop(near = false))
        assertFalse(A.awayAfterDragStop(near = true))
        assertFalse(A.awayAfterNearBottomChange(near = true, away = true, now = 2_500, lastInterrupt = 1_000))
        assertTrue(A.awayAfterNearBottomChange(near = true, away = true, now = 2_501, lastInterrupt = 1_000))
        assertFalse(A.awayAfterNearBottomChange(near = false, away = false, now = 0, lastInterrupt = 0))
        assertTrue(A.awayAfterNearBottomChange(near = false, away = true, now = 0, lastInterrupt = 0))
        assertFalse(A.awayAfterImeChange(away = true, near = true))
        assertTrue(A.awayAfterImeChange(away = true, near = false))
        assertFalse(A.awayAfterImeChange(away = false, near = false))
    }

    // ── streaming auto-follow ───────────────────────────────────────────

    @Test fun `the follow key reads the last reply merged with the live stream`() {
        val t1 = Fx.tool("t1", status = ToolBlockStatus.RUNNING, content = "abc")
        val msgs = listOf(Fx.user("u1"), Fx.assistant("a1", text = "hello", blocks = listOf(t1), awaiting = true), Fx.user("u2"))
        val key = A.followKey(msgs, emptyMap())!!
        assertEquals(2, key.lastIndex)
        assertEquals(8L, key.growth)
        assertEquals(1, key.toolBlockCount)
        assertTrue(key.awaiting)
        var sig = 1469598103934665603L
        for (part in listOf("t1".hashCode().toLong(), "tool_use".hashCode().toLong(), ToolBlockStatus.RUNNING.ordinal.toLong(), 3L)) {
            sig = sig xor part
            sig *= 1099511628211L
        }
        assertEquals(sig, key.blockSig)
        val live = A.followKey(msgs, mapOf("a1" to Fx.delta("hello world", listOf(t1.copy(toolStatus = ToolBlockStatus.SUCCESS)))))!!
        assertEquals(11L + 3L, live.growth)
        assertFalse(live.awaiting)
        assertNotEquals(key.blockSig, live.blockSig)
        assertNull(A.followKey(listOf(Fx.user("u")), emptyMap()))
        val noTools = A.followKey(listOf(Fx.assistant("a", text = "")), emptyMap())
        assertEquals(ScrollFollowKey(0, 0L, 0, false, 1469598103934665603L), noTools)
        val statusless = A.followKey(listOf(Fx.assistant("a", text = "", blocks = listOf(Fx.text("x", "yy")))), emptyMap())!!
        var s2 = 1469598103934665603L
        for (part in listOf("x".hashCode().toLong(), "text".hashCode().toLong(), -1L, 2L)) { s2 = s2 xor part; s2 *= 1099511628211L }
        assertEquals(s2, statusless.blockSig)
    }

    @Test fun `following needs a stream, no intent away, no scroll and a quiet second after a drag`() {
        assertTrue(A.followAllowed(streaming = true, away = false, scrolling = false, now = 2_000, lastInterrupt = 1_000))
        assertFalse(A.followAllowed(true, false, false, 1_999, 1_000))
        assertFalse(A.followAllowed(false, false, false, 9_000, 0))
        assertFalse(A.followAllowed(true, true, false, 9_000, 0))
        assertFalse(A.followAllowed(true, false, true, 9_000, 0))
    }

    @Test fun `off the bottom the follow glides, or snaps while sizes are unknown`() {
        assertEquals("none", A.followAction(0, 0, 0))
        assertEquals("cold", A.followAction(0, 5, 0))
        assertEquals("glide", A.followAction(2, 0, 100))
        assertEquals("glide", A.followAction(0, 1, 1))
    }

    @Test fun `each glide frame moves a fifth of the distance between a floor and a ceiling`() {
        assertEquals(14f, A.glideStep(0, 10, 100))
        assertEquals(40f, A.glideStep(5, 0, 100))
        assertEquals(28f, A.glideStep(3, 0, 50))
        assertEquals(80f, A.glideStep(9, 0, 400))
        assertEquals(0.22f * 120f, A.glideStep(0, 120, 300), 0.0001f)
        assertEquals(14f, A.glideStep(1, 0, 0))
    }

    // ── one-shot pins ───────────────────────────────────────────────────

    @Test fun `the stream-end pins wait for quiet and the late pin only fixes a moved anchor`() {
        assertTrue(A.streamEndFirstPin(away = false, scrolling = false, now = 2_000, lastInterrupt = 1_000))
        assertFalse(A.streamEndFirstPin(false, false, 1_999, 1_000))
        assertFalse(A.streamEndFirstPin(true, false, 9_000, 0))
        assertFalse(A.streamEndFirstPin(false, true, 9_000, 0))
        assertTrue(A.streamEndLatePin(away = false, scrolling = false, firstIdx = 1, now = 2_501, lastInterrupt = 1_000))
        assertFalse(A.streamEndLatePin(false, false, 1, 2_500, 1_000))
        assertFalse(A.streamEndLatePin(false, false, 0, 9_000, 0))
        assertFalse(A.streamEndLatePin(true, false, 3, 9_000, 0))
    }

    @Test fun `the layout safety net only corrects a bottom row pushed below the viewport`() {
        assertEquals(listOf("LAYOUT-DRIFT-SNAP", "LAYOUT-DRIFT-CLIP(-12.0)"), A.layoutDrift(false, false, true, -40, -12))
        assertEquals(listOf("LAYOUT-DRIFT-SNAP"), A.layoutDrift(false, false, true, -40, 0))
        assertEquals(listOf("LAYOUT-DRIFT-SNAP"), A.layoutDrift(false, false, true, -40, null))
        assertEquals(emptyList<String>(), A.layoutDrift(false, false, true, 0, -3))
        assertEquals(emptyList<String>(), A.layoutDrift(false, false, true, null, -3))
        assertEquals(emptyList<String>(), A.layoutDrift(true, false, true, -40, -12))
        assertEquals(emptyList<String>(), A.layoutDrift(false, true, true, -40, -12))
        assertEquals(emptyList<String>(), A.layoutDrift(false, false, false, -40, -12))
    }

    @Test fun `a scroll ending re-pins while streaming and re-arms after a fling away`() {
        assertEquals(true to false, A.settleAfterScrollEnd(inProgress = false, away = false, near = true, streaming = true))
        assertEquals(false to false, A.settleAfterScrollEnd(false, false, true, false))
        assertEquals(false to true, A.settleAfterScrollEnd(false, false, false, true))
        assertEquals(false to true, A.settleAfterScrollEnd(false, true, false, true))
        assertEquals(false to false, A.settleAfterScrollEnd(true, false, false, true))
        assertEquals(false to true, A.settleAfterScrollEnd(false, true, true, true))
    }

    @Test fun `leaving the bottom arms the intent unless content growth explains it`() {
        assertEquals("ARMED" to true, A.armOnLeavingBottom(near = false, away = false, streaming = false, now = 9_000, lastStreamEnd = 0))
        assertEquals("ARMED" to true, A.armOnLeavingBottom(false, false, false, 9_000, 7_499))
        assertEquals("SUPPRESSED:stream-end reflow (+1500ms)" to false, A.armOnLeavingBottom(false, false, false, 9_000, 7_500))
        assertEquals("SUPPRESSED:streaming content growth" to false, A.armOnLeavingBottom(false, false, true, 9_000, 0))
        assertEquals("SUPPRESSED:streaming content growth" to true, A.armOnLeavingBottom(false, true, true, 9_000, 0))
        assertEquals("NONE" to true, A.armOnLeavingBottom(false, true, false, 9_000, 0))
        assertEquals("NONE" to false, A.armOnLeavingBottom(true, false, true, 9_000, 0))
    }

    @Test fun `the trailing row pin follows new tool, typing and queued rows once each`() {
        val tool = FlatChatItem.AssistantToolUse("a", Fx.tool("t"), emptyList())
        val typing = FlatChatItem.AssistantTyping("a")
        val queued = FlatChatItem.UserBubble(Fx.user("q", queued = true))
        val plain = FlatChatItem.UserBubble(Fx.user("u"))
        val header = FlatChatItem.AssistantHeader("a")
        fun pin(item: FlatChatItem?, last: String? = null, away: Boolean = false, scrolling: Boolean = false,
                now: Long = 10_000, interrupt: Long = 0, append: Long = 9_000, streaming: Boolean = false) =
            A.trailingPin(item, last, away, scrolling, now, interrupt, append, streaming)
        assertEquals("trailing-row/tool", pin(tool))
        assertEquals("trailing-row/typing", pin(typing))
        assertEquals("trailing-row/user", pin(queued))
        assertNull(pin(plain))
        assertNull(pin(header))
        assertNull(pin(null))
        assertNull(pin(tool, last = "tool:a:t"))
        assertNull(pin(tool, away = true, streaming = true))
        assertNull(pin(tool, scrolling = true))
        assertNull(pin(tool, interrupt = 9_001))
        assertEquals("trailing-row/tool", pin(tool, interrupt = 9_000))
        assertEquals("trailing-row/tool", pin(tool, append = 8_000))
        assertNull(pin(tool, append = 7_999))
        assertNull(pin(tool, append = 0))
        assertEquals("trailing-row/tool", pin(tool, append = 0, streaming = true))
    }

    @Test fun `a reserve change pins near the bottom or inside the send grace`() {
        assertEquals("reserve-change/near-bottom", A.reservePin(away = false, near = true, now = 10_000, lastUserAppend = 0))
        assertEquals("reserve-change/send-grace", A.reservePin(false, false, 10_000, 8_000))
        assertNull(A.reservePin(false, false, 10_000, 7_999))
        assertNull(A.reservePin(false, false, 10_000, 10_001))
        assertNull(A.reservePin(false, false, 10_000, 0))
        assertNull(A.reservePin(true, true, 10_000, 9_999))
    }

    // ── floating tool bar and reserve ───────────────────────────────────

    @Test fun `floating tools are the replies' tool calls with a status, live ones included`() {
        val done = Fx.tool("t1")
        val think = Fx.tool("th", kind = "thinking", status = ToolBlockStatus.SUCCESS)
        val info = Fx.tool("in", kind = "info", status = ToolBlockStatus.SUCCESS)
        val statusless = Fx.tool("ns", status = null)
        val msgs = listOf(Fx.user("u", text = "x"), Fx.assistant("a1", blocks = listOf(done, think, info, statusless)), Fx.assistant("a2"))
        assertEquals(listOf("t1"), A.floatingToolBlocks(msgs, emptyMap()))
        val live = mapOf("a2" to Fx.delta("…", listOf(Fx.tool("t2", status = ToolBlockStatus.RUNNING))))
        assertEquals(listOf("t1", "t2"), A.floatingToolBlocks(msgs, live))
        assertTrue(A.hasFloatingTools(msgs, emptyMap(), isStreaming = true))
        assertFalse(A.hasFloatingTools(msgs, emptyMap(), isStreaming = false))
        val onlyLive = listOf(Fx.assistant("a2"))
        assertFalse(A.hasFloatingTools(onlyLive, emptyMap(), true))
        assertTrue(A.hasFloatingTools(onlyLive, live, true))
        assertEquals(79f, A.bottomReserveDp(true))
        assertEquals(20f, A.bottomReserveDp(false))
        assertTrue(A.toolBarShown(isStreaming = true, toolBlocks = 1))
        assertFalse(A.toolBarShown(isStreaming = true, toolBlocks = 0))
        assertFalse(A.toolBarShown(isStreaming = false, toolBlocks = 3))
    }

    // ── floating buttons ────────────────────────────────────────────────

    @Test fun `the up button shows off the bottom, the down button on intent with overflow`() {
        assertTrue(A.upButtonShown(hasMessages = true, near = false))
        assertFalse(A.upButtonShown(true, true))
        assertFalse(A.upButtonShown(false, false))
        assertTrue(A.downButtonShown(away = true, overflows = true, hasMessages = true))
        assertFalse(A.downButtonShown(true, false, true))
        assertFalse(A.downButtonShown(false, true, true))
        assertFalse(A.downButtonShown(true, true, false))
        assertEquals(8f, A.buttonBottomDp(hasToolBlocks = false, up = false))
        assertEquals(80f, A.buttonBottomDp(true, false))
        assertEquals(54f, A.buttonBottomDp(false, true))
        assertEquals(126f, A.buttonBottomDp(true, true))
        assertEquals(12f, A.buttonEndDp(411f))
        assertEquals(12f, A.buttonEndDp(900f))
        assertEquals(62f, A.buttonEndDp(1000f))
    }

    // ── up-button turn walk ─────────────────────────────────────────────

    private val convo = listOf(
        Fx.user("u1"), Fx.assistant("a1"), Fx.user("u2"), Fx.assistant("a2"), Fx.user("u3"), Fx.assistant("a3"),
    )

    @Test fun `the first tap lands on the turn at the top, repeats walk back to the first turn`() {
        val top = listOf(Row(9, "mdblock:a3:b:0", 100, 300), Row(8, "header:a3", 400, 40))
        assertEquals("u3", A.upTarget(convo, top, 0, 1000, null))
        assertEquals("u2", A.upTarget(convo, top, 0, 1000, "u3"))
        assertEquals("u1", A.upTarget(convo, top, 0, 1000, "u2"))
        assertEquals("u1", A.upTarget(convo, top, 0, 1000, "u1"))
    }

    @Test fun `fully visible turns are skipped, a clipped one is not`() {
        val visible = listOf(Row(4, "user:u3", 10, 100), Row(3, "mdblock:a3:b:0", 110, 400), Row(5, "header:a2", -50, 40))
        assertEquals("u2", A.upTarget(convo, visible, 0, 1000, null))
        val clipped = listOf(Row(4, "user:u3", -10, 100), Row(3, "mdblock:a3:b:0", 90, 400))
        assertEquals("u3", A.upTarget(convo, clipped, 0, 1000, null))
        val allVisible = listOf(Row(1, "user:u1", 0, 50), Row(2, "user:u2", 60, 50), Row(3, "user:u3", 120, 50))
        assertEquals("u1", A.upTarget(convo, allVisible, 0, 1000, null))
        val bottomClipped = listOf(Row(4, "user:u3", 900, 200))
        assertEquals("u3", A.upTarget(convo, bottomClipped, 0, 1000, null))
    }

    @Test fun `an unloaded top row anchors on the oldest loaded turn and odd keys are ignored`() {
        assertEquals("u1", A.upTarget(convo, listOf(Row(0, "mdblock:zz:b:0", 0, 10)), 0, 1000, null))
        assertEquals("u1", A.upTarget(convo, listOf(Row(0, 42, 0, 10)), 0, 1000, null))
        assertEquals("u1", A.upTarget(convo, listOf(Row(0, "__resume_banner__", 0, 10)), 0, 1000, null))
        assertEquals("u3", A.upTarget(convo, listOf(Row(0, "mdblock:a3:b:0", 0, 10)), 0, 1000, "gone"))
        // The top row is the LOWEST visible index, whatever order the rows come in.
        assertEquals("u2", A.upTarget(convo, listOf(Row(9, "mdblock:a3:b:0", 20, 10), Row(7, "tool:a2:t", 0, 10)), 0, 1000, null))
        assertEquals("u3", A.upTarget(convo, listOf(Row(7, "mdblock:a3:b:0", 20, 10), Row(9, "tool:a2:t", 0, 10)), 0, 1000, null))
    }

    @Test fun `without user turns the button targets the oldest row, without rows it does nothing`() {
        assertEquals("__oldest__", A.upTarget(listOf(Fx.assistant("a")), listOf(Row(0, "x", 0, 1)), 0, 10, null))
        assertNull(A.upTarget(convo, emptyList(), 0, 10, null))
        val leadingReply = listOf(Fx.assistant("a0"), Fx.user("u1"))
        assertEquals("u1", A.upTarget(leadingReply, listOf(Row(3, "header:a0", 0, 10)), 0, 100, null))
    }

    @Test fun `the seek sweeps from the oldest row up and stops at the target`() {
        val (probes, found) = A.seek(total = 40, visibleNow = 0..8, target = 23) { p -> p..minOf(p + 9, 39) }
        assertEquals(listOf(0, 10, 20), probes)
        assertTrue(found)
        assertEquals(emptyList<Int>() to true, A.seek(40, 0..8, 5) { it..it + 9 })
        val (missProbes, miss) = A.seek(total = 25, visibleNow = 0..8, target = 99) { p -> p..minOf(p + 9, 24) }
        assertEquals(listOf(0, 10, 20), missProbes)
        assertFalse(miss)
        val (stalled, _) = A.seek(total = 5, visibleNow = IntRange.EMPTY, target = 99) { IntRange.EMPTY }
        assertEquals(listOf(0, 1, 2, 3, 4), stalled)
        val (capped, _) = A.seek(total = 1000, visibleNow = IntRange.EMPTY, target = 999) { it..it }
        assertEquals(200, capped.size)
        assertEquals(listOf(0) to false, A.seek(0, IntRange.EMPTY, 3) { IntRange.EMPTY })
    }

    @Test fun `the landing offset puts the bubble's top under the header`() {
        assertEquals(148 - 1646 + 174, A.landingOffset(rowSize = 148, viewportHeight = 1646, beforeContentPadding = 174))
        assertEquals(-1000, A.landingOffset(0, 1000, 0))
    }
}
