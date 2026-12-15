package com.usesenko.app.videos

import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.geometry.Size
import com.usesenko.app.decks.office.SlidesSharedCases
import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Test

/** Preview geometry pinned by the shared cases file the iOS twin (VideoPreviewGeometryTests.swift) also reads. */
class VideoPreviewGeometryTest {
    private fun JSONArray.nums() = (0 until length()).map { getDouble(it) }
    private fun JSONArray.point() = nums().let { Offset(it[0].toFloat(), it[1].toFloat()) }
    private fun JSONArray.size() = nums().let { Size(it[0].toFloat(), it[1].toFloat()) }
    private fun JSONArray.rect() = nums().let { Rect(it[0].toFloat(), it[1].toFloat(), (it[0] + it[2]).toFloat(), (it[1] + it[3]).toFloat()) }
    private fun JSONArray.quad() = (0 until length()).map { getJSONArray(it).point() }
    private fun JSONObject.list(key: String) = optJSONArray(key)?.let { a -> (0 until a.length()).map { a.getJSONObject(it) } }.orEmpty()
    private fun near(want: Double, got: Double, label: String) = assertEquals(label, want, got, 0.01)
    private fun near(want: Any?, got: Offset?, label: String) {
        if (want == null || want == JSONObject.NULL) { assertNull(label, got); return }
        assertNotNull(label, got)
        val w = (want as JSONArray).nums()
        near(w[0], got!!.x.toDouble(), "$label x"); near(w[1], got.y.toDouble(), "$label y")
    }
    private fun nearHandles(want: JSONObject, got: Map<VideoHandle, Offset>, label: String) {
        assertEquals("$label count", VideoHandle.entries.size, got.size)
        for (h in VideoHandle.entries) near(want.getJSONArray(h.wire), got[h], "$label ${h.wire}")
    }

    /** A size that is not laid out yet (Unspecified/NaN or zero) maps nothing instead of producing NaN coordinates. */
    @Test
    fun unlaidSizesMapNothing() {
        val frame = Size(1920f, 1080f)
        for (view in listOf(Size.Unspecified, Size(Float.NaN, 300f), Size(400f, 0f), Size.Zero)) {
            val r = VideoPreviewGeometry.pictureRect(view, frame)
            assertEquals("$view w", 0f, r.width); assertEquals("$view h", 0f, r.height)
            assertTrue("$view origin", !r.left.isNaN() && !r.top.isNaN())
            assertNull("$view", VideoPreviewGeometry.toSequence(Offset(10f, 10f), view, frame))
        }
        assertEquals(0f, VideoPreviewGeometry.pictureRect(Size(400f, 300f), Size.Unspecified).width)
    }

    @Test
    fun sharedCases() {
        val file = SlidesSharedCases.read("shared/videos/ui/preview-geometry-cases.json")
        assertTrue(file.getString("_doc").isNotEmpty())
        val cases = file.list("cases")
        val names = cases.map { it.getString("name") }.toSet()
        listOf(
            "fit-16x9-in-16x9", "portrait-pillarbox", "letterbox", "tap-in-bar", "hit-top-most-wins", "hit-within-slop", "hit-miss",
            "rotated-45-scaled-50", "tiny-box-handles-spread", "snap-centre", "snap-title-safe-left", "no-snap-beyond-threshold",
            "scale-double", "scale-clamp", "rotate-90-snap", "rotate-free", "move-through-parent-scaled-200", "hit-degenerate-quad",
            "hit-in-bar", "rotate-accumulate-190", "rotate-snap-360", "rotate-step-across-seam", "snap-right-angle",
        ).forEach { assertTrue("missing case $it", it in names) }
        for (c in cases) {
            val name = c.getString("name")
            when (c.getString("op")) {
                "picture" -> {
                    val view = c.getJSONArray("view").size()
                    val frame = c.getJSONArray("frame").size()
                    val got = VideoPreviewGeometry.pictureRect(view, frame)
                    val want = c.getJSONArray("expect").rect()
                    near(want.left.toDouble(), got.left.toDouble(), "$name x"); near(want.top.toDouble(), got.top.toDouble(), "$name y")
                    near(want.width.toDouble(), got.width.toDouble(), "$name w"); near(want.height.toDouble(), got.height.toDouble(), "$name h")
                    c.list("toView").forEachIndexed { i, p ->
                        near(p.get("expect"), VideoPreviewGeometry.toView(p.getJSONArray("seq").point(), view, frame), "$name toView[$i]")
                    }
                    c.list("toSequence").forEachIndexed { i, p ->
                        near(p.get("expect"), VideoPreviewGeometry.toSequence(p.getJSONArray("view").point(), view, frame), "$name toSequence[$i]")
                    }
                }
                "hit" -> {
                    val quads = c.getJSONArray("quads").let { a -> (0 until a.length()).map { a.getJSONArray(it).quad() } }
                    c.list("probes").forEachIndexed { i, p ->
                        val want = if (p.isNull("expect")) null else p.getInt("expect")
                        val picture = p.optJSONArray("picture")?.rect()
                        assertEquals("$name probe[$i]", want, VideoPreviewGeometry.hit(p.getJSONArray("point").point(), quads, picture = picture))
                    }
                }
                "handles" -> nearHandles(c.getJSONObject("expect"), VideoPreviewGeometry.handles(c.getJSONArray("quad").quad()), name)
                "item" -> {
                    val view = c.getJSONArray("view").size()
                    val frame = c.getJSONArray("frame").size()
                    val m = VideoAffine(c.getJSONArray("matrix").nums())
                    val r = c.getJSONArray("rect").rect()
                    val q = listOf(r.topLeft, r.topRight, r.bottomRight, r.bottomLeft).map { VideoPreviewGeometry.toView(m.apply(it), view, frame) }
                    val want = c.getJSONObject("expect")
                    val wq = want.getJSONArray("quad")
                    q.forEachIndexed { i, p -> near(wq.getJSONArray(i), p, "$name quad[$i]") }
                    near(want.getJSONArray("pivot"), VideoPreviewGeometry.toView(m.apply(c.getJSONArray("anchor").point()), view, frame), "$name pivot")
                    nearHandles(want.getJSONObject("handles"), VideoPreviewGeometry.handles(q), name)
                }
                "handleAt" -> {
                    val q = c.getJSONArray("quad").quad()
                    c.list("probes").forEachIndexed { i, p ->
                        assertEquals("$name probe[$i]", p.getString("expect"), VideoPreviewGeometry.handle(p.getJSONArray("point").point(), q)?.wire ?: "none")
                    }
                }
                "snapMove" -> {
                    val got = VideoPreviewGeometry.snapMove(c.getJSONArray("quad").quad(), c.getJSONArray("delta").point(), c.getJSONArray("picture").rect())
                    val want = c.getJSONObject("expect")
                    near(want.getJSONArray("delta"), got.delta, "$name delta")
                    val guides = want.list("guides")
                    assertEquals("$name guide count", guides.size, got.guides.size)
                    got.guides.zip(guides).forEach { (g, w) ->
                        when (g) {
                            is VideoGuide.Vertical -> near(w.getDouble("vertical"), g.x, "$name vertical")
                            is VideoGuide.Horizontal -> near(w.getDouble("horizontal"), g.y, "$name horizontal")
                        }
                    }
                }
                "scale" -> c.list("probes").forEachIndexed { i, p ->
                    near(
                        p.getDouble("expect"),
                        VideoPreviewGeometry.scale(p.getJSONArray("start").point(), p.getJSONArray("now").point(), p.getJSONArray("pivot").point(), p.getDouble("startScale")),
                        "$name probe[$i]",
                    )
                }
                // The caller contract: an unwrapped running total of per-sample steps, snapped only for the result.
                "rotation" -> c.list("probes").forEachIndexed { i, p ->
                    val pivot = p.getJSONArray("pivot").point()
                    var last = p.getJSONArray("start").point()
                    var total = 0.0
                    p.getJSONArray("points").quad().forEach { next ->
                        total += VideoPreviewGeometry.rotationStep(last, next, pivot)
                        last = next
                    }
                    near(p.getDouble("expect"), VideoPreviewGeometry.snapRightAngle(p.getDouble("startRotation") + total), "$name probe[$i]")
                }
                "rotationStep" -> c.list("probes").forEachIndexed { i, p ->
                    near(
                        p.getDouble("expect"),
                        VideoPreviewGeometry.rotationStep(p.getJSONArray("previous").point(), p.getJSONArray("now").point(), p.getJSONArray("pivot").point()),
                        "$name probe[$i]",
                    )
                }
                "snapRightAngle" -> c.list("probes").forEachIndexed { i, p ->
                    near(p.getDouble("expect"), VideoPreviewGeometry.snapRightAngle(p.getDouble("angle")), "$name probe[$i]")
                }
                "moveValue" -> {
                    val got = VideoPreviewGeometry.moveValue(
                        c.getJSONArray("position").point(), c.getJSONArray("viewDelta").point(), VideoAffine(c.getJSONArray("parent").nums()),
                        c.getJSONArray("view").size(), c.getJSONArray("frame").size(),
                    )
                    near(c.getJSONArray("expect"), got, name)
                }
                "affine" -> {
                    val m = VideoAffine(c.getJSONArray("matrix").nums())
                    val want = c.getJSONObject("expect")
                    if (want.isNull("inverted")) {
                        assertNull("$name inverted", m.inverted())
                    } else {
                        val inv = m.inverted() ?: return fail("$name inverted is null")
                        listOf(inv.a, inv.b, inv.c, inv.d, inv.tx, inv.ty).zip(want.getJSONArray("inverted").nums()).forEach { (g, w) -> near(w, g, "$name inverted") }
                    }
                    c.list("apply").forEachIndexed { i, p -> near(p.getJSONArray("expect"), m.apply(p.getJSONArray("point").point()), "$name apply[$i]") }
                    c.list("applyVector").forEachIndexed { i, p -> near(p.getJSONArray("expect"), m.applyVector(p.getJSONArray("point").point()), "$name applyVector[$i]") }
                }
                else -> fail("$name: unknown op ${c.getString("op")}")
            }
        }
    }
}
