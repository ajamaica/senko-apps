package com.usesenko.app.ui.chat

import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.AnnotatedString
import androidx.compose.ui.text.SpanStyle
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import com.usesenko.app.ui.chat.text.FadeTimeline
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotSame
import org.junit.Assert.assertSame
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * What the fade shows, as a text: [base] with every fading word tinted [baseColor] at its opacity, or
 * [base] itself when nothing fades. The app paints the same words over the laid-out text instead.
 */
internal fun FadeController.overlay(base: AnnotatedString, baseColor: Color): AnnotatedString {
    var builder: AnnotatedString.Builder? = null
    forEachFading(base.length) { start, end, alpha ->
        val spans = builder ?: AnnotatedString.Builder(base).also { builder = it }
        spans.addStyle(SpanStyle(color = baseColor.copy(alpha = alpha)), start, end)
    }
    return builder?.toAnnotatedString() ?: base
}

class StreamingFadeTest {
    private val ink = Color(0xFF101010)
    private val second = 1_000_000_000L
    private val fadeNanos = FadeTimeline.DURATION_MS * 1_000_000L

    private fun AnnotatedString.alphas(): List<Float> = spanStyles.map { it.item.color.alpha }

    @Test
    fun `overlay hands back the same text when nothing fades`() {
        val text = AnnotatedString("settled")
        val controller = FadeController()
        assertSame(text, controller.overlay(text, ink))
    }

    @Test
    fun `overlay draws new words transparent until the first tick`() {
        var now = second
        val controller = FadeController { now }
        controller.ingest("one two")
        val text = AnnotatedString("one two")
        val shown = controller.overlay(text, ink)
        assertNotSame(text, shown)
        assertEquals(listOf(0f, 0f), shown.alphas())
    }

    @Test
    fun `overlay skips a word past the end of a base that lags the ingest`() {
        val controller = FadeController()
        controller.ingest("one two three")
        val shown = controller.overlay(AnnotatedString("one two"), ink)
        assertEquals(listOf(0 to 3, 4 to 7), shown.spanStyles.map { it.start to it.end })
    }

    @Test
    fun `fading words come in text order with their opacity`() {
        var now = second
        val controller = FadeController { now }
        controller.ingest("one two")
        controller.tick(now + fadeNanos / 2)
        val seen = ArrayList<Triple<Int, Int, Float>>()
        controller.forEachFading(7) { start, end, alpha -> seen += Triple(start, end, alpha) }
        assertEquals(listOf(0 to 3, 4 to 7), seen.map { it.first to it.second })
        assertTrue(seen[0].third in 0.5f..0.99f)
        assertTrue("the second word starts later", seen[1].third < seen[0].third)

        controller.tick(now + fadeNanos * 3)
        controller.forEachFading(7) { _, _, _ -> throw AssertionError("nothing fades once the fade ended") }
    }

    @Test
    fun `a drawing that reads the fade is told about every frame`() {
        var now = second
        val controller = FadeController { now }
        controller.ingest("word")
        var invalidated = false
        val observer = androidx.compose.runtime.snapshots.SnapshotStateObserver { it() }
        observer.start()
        try {
            val draw = { controller.forEachFading(4) { _, _, _ -> } }
            observer.observeReads(Unit, { invalidated = true }, draw)
            controller.tick(now + fadeNanos / 2)
            androidx.compose.runtime.snapshots.Snapshot.sendApplyNotifications()
            assertTrue(invalidated)
            invalidated = false
            observer.observeReads(Unit, { invalidated = true }, draw)
            controller.tick(now + fadeNanos * 3)
            androidx.compose.runtime.snapshots.Snapshot.sendApplyNotifications()
            assertTrue("the frame that ends the fade repaints the text at full ink", invalidated)
        } finally {
            observer.stop()
            observer.clear()
        }
    }

    @Test
    fun `erasure takes all the ink at the start and none at the end`() {
        assertEquals(1f, fadeErasure(0f), 0f)
        assertEquals(0.75f, fadeErasure(0.25f), 0f)
        assertEquals(0f, fadeErasure(1f), 0f)
        assertEquals(0f, fadeErasure(1.5f), 0f)
        assertEquals(1f, fadeErasure(-1f), 0f)
        assertEquals("a broken alpha shows the word", 0f, fadeErasure(Float.NaN), 0f)
    }

    @Test
    fun `no frame is requested while nothing fades`() {
        val controller = FadeController()
        composing({ FadeFrameDriver(controller) }) {
            assertEquals(0, clock.waiting)
            recompose()
            assertEquals(0, clock.waiting)
        }
    }

    @Test
    fun `frames run for one fade and stop when it ends`() {
        var now = second
        val controller = FadeController { now }
        composing({ FadeFrameDriver(controller) }) {
            controller.ingest("word")
            settle()
            assertEquals(1, clock.waiting)
            frame(now + fadeNanos / 2)
            assertTrue(controller.hasActiveRanges)
            assertEquals(1, clock.waiting)
            frame(now + fadeNanos * 2)
            assertFalse(controller.hasActiveRanges)
            assertEquals(0, clock.waiting)
        }
    }

    @Test
    fun `words that land in the frame the last fade ended still fade in`() {
        var now = second
        val controller = FadeController { now }
        val base = "word"
        val grown = "word next"
        composing({ FadeFrameDriver(controller) }) {
            controller.ingest(base)
            settle()
            now += fadeNanos * 2
            // The frame ends the fade and new words arrive before the driver's coroutine runs again.
            clock.frame(now)
            assertFalse(controller.hasActiveRanges)
            controller.ingest(grown)
            settle()
            assertEquals(1, clock.waiting)

            frame(now + fadeNanos * 2)
            assertFalse("the late word finished", controller.hasActiveRanges)
            val text = AnnotatedString(grown)
            assertSame("nothing is left transparent", text, controller.overlay(text, ink))
        }
    }

    @Test
    fun `a composition that reads the overlay sees every fade frame`() {
        var now = second
        val controller = FadeController { now }
        var text by mutableStateOf("")
        val seen = ArrayList<Float>()
        composing({
            controller.ingest(text)
            FadeFrameDriver(controller)
            controller.overlay(AnnotatedString(text), ink).alphas().lastOrNull()?.let { seen += it }
        }) {
            text = "word"
            recompose()
            assertEquals(listOf(0f), seen.distinct())
            frame(now + fadeNanos / 2)
            recompose()
            assertTrue(seen.last() in 0.1f..0.99f)
        }
    }

    @Test
    fun `reduced motion never fades new words`() {
        assertTrue(fadesNewWords(appendOnly = true, reduceMotion = false))
        assertFalse(fadesNewWords(appendOnly = true, reduceMotion = true))
        assertFalse(fadesNewWords(appendOnly = false, reduceMotion = false))
        assertFalse(fadesNewWords(appendOnly = false, reduceMotion = true))
    }

    @Test
    fun `sub indices grow and survive the scope`() {
        val allocator = ShardSubIndexAllocator()
        assertEquals(listOf(0, 1, 2), List(3) { allocator.next() })
    }
}
