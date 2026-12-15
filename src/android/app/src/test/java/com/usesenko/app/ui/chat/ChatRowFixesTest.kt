package com.usesenko.app.ui.chat

import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.snapshots.Snapshot
import com.usesenko.app.ui.chat.messages.BoundedBitmap
import com.usesenko.app.ui.chat.messages.CopyCheck
import com.usesenko.app.ui.chat.messages.RevealGeneration
import com.usesenko.app.ui.chat.messages.ThinkingRules
import com.usesenko.app.ui.chat.messages.ToolOutputReveal
import com.usesenko.app.ui.chat.messages.UserAttachments
import com.usesenko.app.ui.chat.messages.thinkingFollowTicks
import com.usesenko.app.ui.chat.screen.ThumbnailInput
import com.usesenko.app.ui.chat.screen.ToolBar
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.launch
import kotlinx.coroutines.test.UnconfinedTestDispatcher
import kotlinx.coroutines.test.advanceTimeBy
import kotlinx.coroutines.test.runCurrent
import kotlinx.coroutines.test.runTest
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertNotSame
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** Pins the behaviour fixes of chat slice C4. */
@OptIn(ExperimentalCoroutinesApi::class)
class ChatRowFixesTest {

    // ── reveal window ──

    private fun lines(count: Int, from: Int = 1) = (from until from + count).joinToString("\n") { "line $it" }

    @Test fun outputThatGrowsKeepsItsGeneration() {
        val generations = RevealGeneration()
        val id = generations.of("")
        assertEquals(id, generations.of("one"))
        assertEquals(id, generations.of("one\ntwo"))
    }

    @Test fun differentTextStartsANewGeneration() {
        val generations = RevealGeneration()
        val id = generations.of("one\ntwo")
        assertNotEquals(id, generations.of("three"))
    }

    @Test fun aRevealedWindowSurvivesATick() {
        val before = ToolOutputReveal.of(lines(600))
        val widened = before.next(before.initial)
        val after = ToolOutputReveal.of(lines(601))
        assertEquals(widened, after.window(widened))
        assertEquals(before.shown(widened), after.shown(after.window(widened)))
    }

    @Test fun shortOutputThatGrowsReachesTheFirstWindow() {
        val short = ToolOutputReveal.of("one line")
        val grown = ToolOutputReveal.of(lines(400))
        assertEquals(1, short.initial)
        assertEquals(ToolOutputReveal.INITIAL_CHUNKS, grown.window(short.initial))
    }

    // ── copy check ──

    @Test fun anOlderCopyCannotClearANewerCheck() = runTest {
        val check = CopyCheck(2_000)
        check.copied(this)
        advanceTimeBy(1_500)
        check.copied(this)
        advanceTimeBy(1_000)
        runCurrent()
        assertTrue("the first tap's wait must not end the second check", check.shown)
        advanceTimeBy(1_001)
        runCurrent()
        assertFalse(check.shown)
    }

    // ── bitmaps ──

    @Test fun samplingKeepsTheImageAtLeastTheWantedSize() {
        assertEquals(4, BoundedBitmap.sampleSize(1200, 800, 300, 195))
        assertEquals(1, BoundedBitmap.sampleSize(300, 195, 300, 195))
        assertEquals(2, BoundedBitmap.sampleSize(2160, 40_000, 1080, 1))
    }

    @Test fun samplingAcceptsUnknownSizes() {
        assertEquals(1, BoundedBitmap.sampleSize(-1, -1, 300, 195))
        assertEquals(1, BoundedBitmap.sampleSize(1200, 800, 0, 0))
        assertEquals(1 shl 30, BoundedBitmap.sampleSize(Int.MAX_VALUE, Int.MAX_VALUE, 1, 1))
    }

    @Test fun aLargerDecodeIsANewRequest() {
        val small = BoundedBitmap.Request(listOf("/a.png"), 1080, 1)
        assertEquals(small, BoundedBitmap.Request(listOf("/a.png"), 1080, 1))
        assertNotEquals(small, BoundedBitmap.Request(listOf("/a.png"), 2160, 1))
        assertNotEquals(small, BoundedBitmap.Request(listOf("/a.png"), 1080, 2))
        assertNotEquals(small, BoundedBitmap.Request(listOf("/b.png"), 1080, 1))
    }

    // ── user attachments ──

    @Test fun anOpenViewerIsClampedToTheImagesLeft() {
        assertNull(UserAttachments.viewerIndex(null, 3))
        assertEquals(1, UserAttachments.viewerIndex(1, 3))
        assertEquals(1, UserAttachments.viewerIndex(4, 2))
        assertNull(UserAttachments.viewerIndex(0, 0))
    }

    // ── thinking follow ──

    @Test fun followWaitsForAReaderAtRest() {
        assertTrue(ThinkingRules.followsBottom(awayFromBottom = false, scrollInProgress = false))
        assertFalse(ThinkingRules.followsBottom(awayFromBottom = true, scrollInProgress = false))
        assertFalse(ThinkingRules.followsBottom(awayFromBottom = false, scrollInProgress = true))
    }

    @Test fun followTicksOnEveryToken() = runTest(UnconfinedTestDispatcher()) {
        val block = mutableStateOf(AssistantBlock("t", "thinking", content = "a"))
        val max = mutableStateOf(0)
        val seen = mutableListOf<Pair<Int, Int>>()
        val follow = launch { thinkingFollowTicks(block) { max.value }.collect { seen += it } }
        for (update in listOf<() -> Unit>(
            { block.value = block.value.copy(content = "ab") },
            { max.value = 40 },
            { block.value = block.value.copy(content = "abc") },
        )) {
            update()
            Snapshot.sendApplyNotifications()
            runCurrent()
        }
        follow.cancel()
        assertEquals(listOf(1 to 0, 2 to 0, 2 to 40, 3 to 40), seen)
    }

    // ── tool bar and thumbnail ──

    @Test fun pagerArrowsStayInsideTheList() {
        assertEquals(0, ToolBar.step(0, -1, 3))
        assertEquals(2, ToolBar.step(2, 1, 3))
        assertEquals(1, ToolBar.step(0, 1, 3))
        assertEquals(0, ToolBar.step(0, 1, 0))
    }

    @Test fun streamingInputIsNotParsed() {
        assertFalse(ThumbnailInput.parses(ToolBlockStatus.STREAMING))
        assertTrue(ThumbnailInput.parses(ToolBlockStatus.RUNNING))
        assertTrue(ThumbnailInput.parses(null))
    }

    @Test fun thumbnailReadsPartialAndFinishedInputTheSameWay() {
        val partial = ThumbnailInput.unparsed("""{"path":"/a/b.txt","content":"hel""")
        assertEquals("/a/b.txt", partial.text("path"))
        assertEquals("hel", partial.text("content"))
        assertEquals("", partial.text("keywords"))
        assertEquals(0, partial.json.length())
        val whole = ThumbnailInput.parsed("""{"path":"/a/b.txt","content":"hello"}""")
        assertEquals("hello", whole.text("content"))
        assertEquals("/a/b.txt", whole.json.optString("path"))
    }

    @Test fun aParseStaysValidForEqualInputInAnotherString() {
        val raw = """{"command":"printf 'a\\\\nb'"}"""
        val sameText = String(raw.toCharArray())
        assertNotSame(raw, sameText)
        val parsed = ThumbnailInput.parsed(raw)
        assertTrue(parsed.isFor(sameText))
        assertFalse(parsed.isFor("$raw "))
        assertEquals("printf 'a\\\\nb'", parsed.json.optString("command"))
    }

    @Test fun thumbnailSurvivesInputThatNeverParses() {
        assertEquals("x", ThumbnailInput.parsed("""not json "content":"x"""").text("content"))
    }

    // ── row models ──

    private val block = AssistantBlock("b", "text", content = "body")

    @Test fun rowKeysAndTypesKeepTheirFormats() {
        val rows = listOf<Pair<FlatChatItem, Pair<String, String>>>(
            FlatChatItem.UserBubble(ChatMessage("m", "user", "hi")) to ("user:m" to "user"),
            FlatChatItem.AssistantHeader("m") to ("header:m" to "header"),
            FlatChatItem.AssistantText("m", block, false, "md") to ("text:m:b" to "text"),
            FlatChatItem.AssistantMarkdownBlock("m", "b", "raw", 3, true, true, "md") to ("mdblock:m:b:3" to "mdblock"),
            FlatChatItem.AssistantThinking("m", block, true, false) to ("thinking:m:b" to "thinking"),
            FlatChatItem.AssistantToolUse("m", block, listOf(block)) to ("tool:m:b" to "tool"),
            FlatChatItem.AssistantInfo("m", block) to ("info:m:b" to "info"),
            FlatChatItem.AssistantTyping("m") to ("typing:m" to "typing"),
            FlatChatItem.AssistantError("m", "boom") to ("error:m" to "error"),
            FlatChatItem.AssistantLegacyContent("m", "old", false) to ("legacy:m" to "legacy"),
        )
        for ((row, expected) in rows) assertEquals(expected, row.key to row.contentType)
    }

    @Test fun copiedRowsRebuildTheirKey() {
        assertEquals("typing:n", FlatChatItem.AssistantTyping("m").copy(messageId = "n").key)
    }

    @Test fun fragmentStreamsOnlyAsTheLiveTail() {
        fun fragment(last: Boolean, streaming: Boolean) =
            FlatChatItem.AssistantMarkdownBlock("m", "b", "raw", 0, last, streaming, "md").isStreaming
        assertTrue(fragment(last = true, streaming = true))
        assertFalse(fragment(last = false, streaming = true))
        assertFalse(fragment(last = true, streaming = false))
    }

    @Test fun textRowsCompareLengthsNotText() {
        fun fragment(raw: String) = FlatChatItem.AssistantMarkdownBlock("m", "b", raw, 0, true, true, "md")
        assertEquals(fragment("abc"), fragment("xyz"))
        assertEquals(fragment("abc").hashCode(), fragment("xyz").hashCode())
        assertNotEquals(fragment("abc"), fragment("abcd"))
    }
}
