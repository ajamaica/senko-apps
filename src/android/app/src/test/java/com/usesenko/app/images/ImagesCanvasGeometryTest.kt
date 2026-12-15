package com.usesenko.app.images

import com.usesenko.app.decks.office.SlidesSharedCases
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.delay
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.withTimeout
import java.util.concurrent.atomic.AtomicInteger
import kotlin.math.max
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.test.advanceUntilIdle
import kotlinx.coroutines.test.runTest
import org.json.JSONArray
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** Canvas geometry pinned by the shared cases file the iOS twin also reads, plus the staged-preview throttle. */
@OptIn(ExperimentalCoroutinesApi::class)
class ImagesCanvasGeometryTest {
    private fun JSONArray.nums() = (0 until length()).map { getDouble(it) }
    private fun JSONArray.rect(i: Int) = getJSONArray(i).rect()
    private fun JSONArray.rect() = nums().let { ImagesRect(it[0], it[1], it[2], it[3]) }
    private fun JSONArray.point() = nums().let { ImagesPoint(it[0], it[1]) }
    private fun near(want: Double, got: Double, label: String) = assertEquals(label, want, got, 0.01)
    private fun nearRect(want: ImagesRect, got: ImagesRect, label: String) {
        near(want.x, got.x, "$label x"); near(want.y, got.y, "$label y")
        near(want.w, got.w, "$label w"); near(want.h, got.h, "$label h")
    }

    @Test
    fun canvasGeometryMatchesSharedCases() {
        val cases = SlidesSharedCases.read("shared/images/ui/canvas-geometry-cases.json")
        assertTrue(cases.getString("_doc").isNotEmpty())
        var total = 0
        val handles = cases.getJSONArray("handles")
        for (i in 0 until handles.length()) {
            val c = handles.getJSONObject(i)
            val got = ImagesCanvasGeometry.handles(c.getJSONArray("rect").rect(), c.getDouble("angle"), c.getDouble("scale"))
            val want = c.getJSONArray("expect")
            assertEquals("handles[$i] names", (0 until want.length()).map { want.getJSONArray(it).getString(0) }, got.map { it.first.wire })
            got.forEachIndexed { k, (h, p) ->
                val w = want.getJSONArray(k)
                near(w.getDouble(1), p.x, "handles[$i] ${h.wire} x"); near(w.getDouble(2), p.y, "handles[$i] ${h.wire} y")
            }
            total++
        }
        val hits = cases.getJSONArray("hit")
        for (i in 0 until hits.length()) {
            val c = hits.getJSONObject(i)
            val got = ImagesCanvasGeometry.hit(c.getJSONArray("point").point(), c.getJSONArray("rect").rect(), c.getDouble("angle"), c.getDouble("scale"))
            assertEquals("hit[$i]", c.getString("expect"), got?.wire ?: "none")
            total++
        }
        val drags = cases.getJSONArray("drag")
        for (i in 0 until drags.length()) {
            val c = drags.getJSONObject(i)
            val name = c.getString("handle")
            val got = ImagesCanvasGeometry.drag(
                ImagesHandle.entries.firstOrNull { it.wire == name }, c.getJSONArray("from").point(), c.getJSONArray("to").point(),
                c.getJSONArray("rect").rect(), c.getDouble("angle"), c.getDouble("lock") != 0.0,
            )
            val want = c.getJSONObject("expect")
            nearRect(want.getJSONArray("rect").rect(), got.rect, "drag[$i] $name")
            near(want.getDouble("angle"), got.angle, "drag[$i] angle")
            total++
        }
        val snaps = cases.getJSONArray("snap")
        for (i in 0 until snaps.length()) {
            val c = snaps.getJSONObject(i)
            val others = c.getJSONArray("others").let { a -> (0 until a.length()).map { a.rect(it) } }
            val size = c.getJSONArray("canvas").nums()
            val got = if (c.isNull("threshold") || !c.has("threshold")) {
                ImagesCanvasGeometry.snap(c.getJSONArray("rect").rect(), size[0], size[1], others, c.getDouble("scale"))
            } else {
                ImagesCanvasGeometry.snap(c.getJSONArray("rect").rect(), size[0], size[1], others, c.getDouble("scale"), c.getDouble("threshold"))
            }
            val want = c.getJSONObject("expect")
            val delta = want.getJSONArray("delta").nums()
            near(delta[0], got.dx, "snap[$i] dx"); near(delta[1], got.dy, "snap[$i] dy")
            val guides = want.getJSONArray("guides")
            assertEquals("snap[$i] guide count", guides.length(), got.guides.size)
            got.guides.forEachIndexed { k, g ->
                val w = guides.getJSONObject(k)
                assertEquals("snap[$i] orientation", w.getDouble("vertical") != 0.0, g.vertical)
                near(w.getDouble("position"), g.position, "snap[$i] position")
                near(w.getDouble("from"), g.from, "snap[$i] from"); near(w.getDouble("to"), g.to, "snap[$i] to")
            }
            total++
        }
        val crops = cases.getJSONArray("crop")
        for (i in 0 until crops.length()) {
            val c = crops.getJSONObject(i)
            val size = c.getJSONArray("canvas").nums()
            val aspect = c.getDouble("aspect")
            val got = ImagesCanvasGeometry.crop(c.getJSONArray("rect").rect(), size[0], size[1], if (aspect > 0) aspect else null, c.getDouble("angle"), c.optInt("move") == 1)
            nearRect(c.getJSONArray("expect").rect(), got, "crop[$i]")
            if (c.getDouble("angle") != 0.0) assertRotatedFrameInside(got, c.getDouble("angle"), size[0], size[1], "crop[$i]")
            total++
        }
        val matrices = cases.getJSONArray("matrix")
        for (i in 0 until matrices.length()) {
            val c = matrices.getJSONObject(i)
            val got = ImagesCanvasGeometry.matrix(c.getJSONArray("from").rect(), c.getJSONArray("to").rect(), c.getDouble("angle"))
            val want = c.getJSONArray("expect").nums()
            assertEquals(6, got.size)
            want.forEachIndexed { k, w -> near(w, got[k], "matrix[$i][$k]") }
            total++
        }
        assertEquals("cases per section 6/20/15/10/18/5", 74, total)
    }

    private fun assertRotatedFrameInside(r: ImagesRect, angle: Double, w: Double, h: Double, label: String) {
        val t = Math.toRadians(angle)
        for ((dx, dy) in listOf(-1 to -1, 1 to -1, 1 to 1, -1 to 1)) {
            val lx = dx * r.w / 2; val ly = dy * r.h / 2
            val x = r.midX + lx * Math.cos(t) - ly * Math.sin(t)
            val y = r.midY + lx * Math.sin(t) + ly * Math.cos(t)
            assertTrue("$label corner ($x, $y) inside", x >= -0.01 && x <= w + 0.01 && y >= -0.01 && y <= h + 0.01)
        }
    }

    private class RenderLog(private val held: Set<Long>) {
        val log = mutableListOf<Pair<String, Long>>()
        private val gates = held.associateWith { CompletableDeferred<Unit>() }
        suspend fun record(steps: String, revision: Long): Int {
            log += steps to revision
            gates[revision]?.await()
            return revision.toInt()
        }
        fun release(revision: Long) { gates[revision]?.complete(Unit) }
    }

    @Test
    fun stagedPreviewThrottleKeepsOnlyLatest() = runTest {
        val renders = RenderLog(setOf(1))
        val preview = ImagesStagedPreview<Int>(this, { s, r -> renders.record(s, r) })
        preview.request("1", 1, 1_000, false)
        advanceUntilIdle()
        assertEquals(1, renders.log.size)
        preview.request("2", 2, 1_000, false)
        preview.request("3", 3, 1_000, false)
        renders.release(1)
        advanceUntilIdle()
        assertEquals("one in flight, newer replaces queued", listOf(1L, 3L), renders.log.map { it.second })
        assertEquals("3", renders.log.last().first)
        assertEquals(3, preview.image.value)
    }

    @Test
    fun stagedPreviewLargeDocumentsOnlyRenderFinal() = runTest {
        val renders = RenderLog(emptySet())
        val preview = ImagesStagedPreview<Int>(this, { s, r -> renders.record(s, r) })
        preview.request("4", 4, 13_000_000, false)
        advanceUntilIdle()
        assertTrue(renders.log.isEmpty())
        assertNull(preview.image.value)
        preview.request("5", 5, 13_000_000, true)
        advanceUntilIdle()
        assertEquals(1, renders.log.size)
        assertEquals(5, preview.image.value)
    }

    /** iOS twin (Task 5): cancel also takes the shown frame away, so ✕ and an incoming edit show the live pixels. */
    @Test
    fun cancelClearsTheShownFrame() = runTest {
        val preview = ImagesStagedPreview<Int>(this, { _, r -> r.toInt() })
        preview.request("6", 6, 1_000, true)
        advanceUntilIdle()
        assertEquals(6, preview.image.value)
        preview.cancel()
        assertNull(preview.image.value)
    }

    @Test
    fun cancelWaitsForInFlightRenderAndDropsItsResult() = runTest {
        val renders = RenderLog(setOf(1, 2))
        val preview = ImagesStagedPreview<Int>(this, { s, r -> renders.record(s, r) })
        preview.request("1", 1, 1_000, false)
        advanceUntilIdle()
        assertEquals(1, renders.log.size)
        preview.cancel()
        preview.request("2", 2, 1_000, false)
        advanceUntilIdle()
        assertEquals("no second render while the cancelled one is still running", 1, renders.log.size)
        renders.release(1)
        advanceUntilIdle()
        assertEquals(2, renders.log.size)
        assertNull("the cancelled render's result never lands", preview.image.value)
        renders.release(2)
        advanceUntilIdle()
        assertEquals(2, preview.image.value)
        assertEquals("both renders ran, in order", listOf(1L, 2L), renders.log.map { it.second })
    }

    @Test
    fun failingRenderKeepsLoopAliveForNextRequest() = runTest {
        val preview = ImagesStagedPreview<Int>(this, { _, r -> if (r == 1L) error("boom") else r.toInt() })
        preview.request("1", 1, 1_000, false)
        preview.request("2", 2, 1_000, false)
        advanceUntilIdle()
        assertEquals(2, preview.image.value)
        preview.request("3", 3, 1_000, false)
        advanceUntilIdle()
        assertEquals(3, preview.image.value)
        assertTrue(preview.isIdle)
    }

    @Test
    fun cancellingScopeWhileRenderingLeavesDriverIdle() = runTest {
        val gate = CompletableDeferred<Unit>()
        val owner = Job(coroutineContext[Job])
        val preview = ImagesStagedPreview<Int>(CoroutineScope(coroutineContext + owner), { _, r -> gate.await(); r.toInt() })
        preview.request("1", 1, 1_000, false)
        advanceUntilIdle()
        assertFalse(preview.isIdle)
        owner.cancel()
        advanceUntilIdle()
        assertTrue("worker flag reset after scope cancellation", preview.isIdle)
        assertNull("cancelled render never lands", preview.image.value)
    }

    @Test
    fun neverMoreThanOneRenderInFlightOnMultiThreadedDispatcher() = runBlocking {
        val inFlight = AtomicInteger()
        val maxInFlight = AtomicInteger()
        val owner = Job()
        val preview = ImagesStagedPreview<Int>(CoroutineScope(Dispatchers.Default + owner), { _, r ->
            val now = inFlight.incrementAndGet()
            maxInFlight.updateAndGet { max(it, now) }
            Thread.yield()
            inFlight.decrementAndGet()
            r.toInt()
        })
        repeat(20_000) { preview.request("s", it.toLong(), 1_000, false); if (it % 7 == 0) Thread.yield() }
        withTimeout(10_000) { while (!preview.isIdle) delay(5) }
        owner.cancel()
        assertEquals("at most one render in flight", 1, maxInFlight.get())
    }
}
