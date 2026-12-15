package com.usesenko.app.videos

import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.geometry.Size
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.test.TestScope
import kotlinx.coroutines.test.advanceTimeBy
import kotlinx.coroutines.test.runCurrent
import kotlinx.coroutines.test.runTest
import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import kotlin.math.atan2
import kotlin.math.cos
import kotlin.math.hypot
import kotlin.math.sin

/**
 * Videos V3 on-preview handles (Android): one gesture commits exactly one engine command, a project change or playback
 * cancels it. The engine is a recorder ([VideoPreviewHost]); the view is the 1280 × 720 frame itself, so view points are
 * sequence pixels. iOS twin: VideoPreviewModelTests.swift.
 */
class VideoPreviewModelTest {
    private class Engine : VideoPreviewHost {
        var revision = 1L
        var items = JSONArray()
        var fetches = 0
        val steps = mutableListOf<Pair<String, JSONObject>>()
        var playing = false
        override var snapshot = JSONObject()
        override val isPlaying get() = playing
        override val sampling = false
        override val busy = false
        override val ticksPerFrame = 254_016_000_000L / 24
        override suspend fun overlays(time: Long): String {
            fetches += 1
            return JSONObject().put("revision", revision).put("time", time).put("frame", JSONArray(listOf(1280, 720))).put("items", items).toString()
        }
        override fun runSteps(steps: List<Pair<String, JSONObject>>) { this.steps += steps }
        override fun togglePlay() { playing = !playing }
        fun commands(id: String) = steps.filter { it.first == id }.map { it.second }
    }

    /** An engine whose commits can be refused (B1, B4): [landing] false reports them as not written. */
    private class RefusingEngine(val inner: Engine) : VideoPreviewHost by inner {
        var landing = true
        var revisions = mutableListOf<String?>()
        override fun runCommit(steps: List<Pair<String, JSONObject>>, revision: String?, done: (landed: Boolean) -> Unit) {
            revisions += revision
            if (landing) inner.runSteps(steps)
            done(landing)
        }
    }

    /** An engine whose commits go the model's way (VideosModel.runCommit): a title being typed settles first ([settle]: true
     *  when it sent a command), then the commit stands only on the model's own revision ([VideoPreviewModel.commitStands]). */
    private class OwnEngine(val inner: Engine) : VideoPreviewHost by inner {
        lateinit var model: VideoPreviewModel
        var settle: () -> Boolean = { false }
        override fun runCommit(steps: List<Pair<String, JSONObject>>, revision: String?, done: (landed: Boolean) -> Unit) {
            settle()
            if (!model.commitStands(revision)) { done(false); return }
            inner.runSteps(steps)
            done(true)
        }
    }

    private suspend fun TestScope.makeOwn(): Pair<VideoPreviewModel, OwnEngine> {
        val inner = Engine().apply { items = JSONArray(listOf(title(), matte())); snapshot = snapshot(1, listOf(7)) }
        val engine = OwnEngine(inner)
        val model = VideoPreviewModel(engine, backgroundScope) { clock }
        engine.model = model
        model.refreshOverlays()
        return model to engine
    }

    private val size = Size(1280f, 720f)
    private var clock = 0L

    private companion object {
        fun points(vararg p: Pair<Double, Double>) = JSONArray(p.map { JSONArray(listOf(it.first, it.second)) })
        fun identity() = JSONArray(listOf(1, 0, 0, 1, 0, 0))
        val titleQuad = listOf(Offset(640f, 300f), Offset(850f, 300f), Offset(850f, 360f), Offset(640f, 360f))

        /** The fixture's "Senko" title: point text whose origin (baseline, left) is at (640, 360). */
        fun title(scale: Double = 100.0, scaleWidth: Double = 100.0): JSONObject = JSONObject()
            .put("kind", "layer").put("clip", 7).put("track", "V2").put("layer", 0).put("effectIndex", 2)
            .put("name", "Senko").put("text", "Senko").put("locked", false)
            .put("quad", points(640.0 to 300.0, 850.0 to 300.0, 850.0 to 360.0, 640.0 to 360.0))
            .put("matrix", identity()).put("parent", identity())
            .put("pivot", JSONArray(listOf(640, 360))).put("position", JSONArray(listOf(640, 360))).put("anchor", JSONArray(listOf(0, 0)))
            .put("scale", scale).put("scaleWidth", scaleWidth).put("rotation", 0)
            .put("animated", JSONObject().put("position", false).put("scale", false).put("rotation", false)).put("path", JSONArray())

        fun matte(): JSONObject = JSONObject()
            .put("kind", "clip").put("clip", 3).put("track", "V1")
            .put("quad", points(0.0 to 0.0, 1280.0 to 0.0, 1280.0 to 720.0, 0.0 to 720.0))
            .put("matrix", identity()).put("parent", identity())
            .put("pivot", JSONArray(listOf(640, 360))).put("position", JSONArray(listOf(640, 360))).put("anchor", JSONArray(listOf(640, 360)))
            .put("sourceSize", JSONArray(listOf(1280, 720))).put("adjustment", false)
            .put("scale", 100).put("scaleWidth", 100).put("rotation", 0)
            .put("animated", JSONObject().put("position", false).put("scale", false).put("rotation", false)).put("path", JSONArray())

        fun snapshot(revision: Long, selection: List<Long>): JSONObject = JSONObject().put("revision", revision)
            .put("sequence", JSONObject().put("playhead", 0).put("durationFrames", 0).put("selection", JSONArray(selection))
                .put("settings", JSONObject().put("width", 1280).put("height", 720).put("frame_rate", JSONObject().put("num", 24).put("den", 1)))
                .put("video", JSONArray()))
    }

    private suspend fun makeModel(scope: CoroutineScope, items: List<JSONObject>, selection: List<Long>): Pair<VideoPreviewModel, Engine> {
        val engine = Engine()
        engine.items = JSONArray(items)
        engine.snapshot = snapshot(1, selection)
        val model = VideoPreviewModel(engine, scope) { clock }
        model.refreshOverlays()
        assertEquals(items.size, model.overlays.size)
        return model to engine
    }

    private suspend fun TestScope.make(items: List<JSONObject>, selection: List<Long>) = makeModel(backgroundScope, items, selection)

    private fun drag(model: VideoPreviewModel, start: Offset, through: List<Offset>, end: Boolean = true) {
        model.touchBegan(start, size)
        for (p in through) model.touchMoved(p, size)
        if (end) model.touchEnded(through.last(), size)
    }

    private fun tap(model: VideoPreviewModel, p: Offset) { model.touchBegan(p, size); model.touchEnded(p, size) }

    @Test fun layerMoveSendsOneGraphicsSet() = runTest {
        val (model, engine) = make(listOf(title(), matte()), listOf(7))
        drag(model, Offset(745f, 330f), listOf(Offset(770f, 330f), Offset(800f, 330f), Offset(845f, 330f)))
        assertEquals("a drag on the title selects it", VideoPreviewTarget.Layer(7, 0), model.target)
        val sets = engine.commands("graphics.set")
        assertEquals(1, sets.size)
        assertEquals("one command per gesture: ${engine.steps.map { it.first }}", 1, engine.steps.size)
        assertEquals(7L, sets[0].getLong("clip"))
        assertEquals(0, sets[0].getInt("layer"))
        val props = sets[0].getJSONObject("props")
        assertEquals("position only", 1, props.length())
        assertEquals(740.0, props.getJSONArray("position").getDouble(0), 0.001)
        assertEquals(360.0, props.getJSONArray("position").getDouble(1), 0.001)
        assertNull(model.drag)
        assertEquals("the moved outline stays until new overlays arrive", 740f, model.quad!!.first().x, 0.001f)
    }

    @Test fun clipScaleSendsOneSetParam() = runTest {
        val (model, engine) = make(listOf(matte()), listOf(3))
        tap(model, Offset(300f, 200f))
        assertEquals(VideoPreviewTarget.Clip(3), model.target)
        assertTrue(model.toolActive)
        clock += 1000
        // The bottom-right corner, halfway towards the pivot (the frame centre).
        drag(model, Offset(1280f, 720f), listOf(Offset(1200f, 675f), Offset(960f, 540f)))
        val set = engine.commands("effects.setParam")
        assertEquals(1, set.size)
        assertEquals("${engine.steps.map { it.first }}", 1, engine.steps.size)
        assertEquals(3L, set[0].getLong("clip"))
        assertEquals("motion", set[0].getString("effect"))
        assertEquals("scale", set[0].getString("param"))
        assertEquals(50.0, set[0].getDouble("value"), 0.001)
        assertEquals("the keyframe diamond follows the scaled property", VideoTransformKind.Scale, model.property)
    }

    @Test fun nonUniformLayerScaleKeepsRatio() = runTest {
        val (model, engine) = make(listOf(title(scale = 50.0, scaleWidth = 100.0)), listOf(7))
        model.target = VideoPreviewTarget.Layer(7, 0)
        // The top-right corner, twice as far from the pivot (640, 360).
        drag(model, Offset(850f, 300f), listOf(Offset(900f, 290f), Offset(1060f, 240f)), end = false)
        val chip = model.chip as VideoPreviewChip.Percent
        assertEquals("the chip reads the new scale", 100.0, chip.value, 0.01)
        model.touchEnded(Offset(1060f, 240f), size)
        assertEquals("after release: the scaled outline's size", VideoPreviewChip.Dimensions(420, 120), model.chip)
        val sets = engine.commands("graphics.set")
        assertEquals(1, sets.size)
        val props = sets[0].getJSONObject("props")
        assertEquals(100.0, props.getDouble("scale"), 0.001)
        assertEquals("both scales take the same factor", 200.0, props.getDouble("scale_width"), 0.001)
        assertEquals(2, props.length())
    }

    @Test fun gestureCancelsOnRevisionChange() = runTest {
        val (model, engine) = make(listOf(title(), matte()), listOf(7))
        drag(model, Offset(745f, 330f), listOf(Offset(780f, 330f), Offset(820f, 330f)), end = false)
        assertNotNull(model.drag)
        assertEquals(1, engine.fetches)
        // The agent edits the project mid-drag.
        engine.revision = 2
        engine.snapshot = snapshot(2, listOf(7))
        model.snapshotChanged()
        assertNull("the gesture is cancelled", model.drag)
        assertEquals("the overlays are read again", 2, engine.fetches)
        model.touchMoved(Offset(860f, 330f), size)
        model.touchEnded(Offset(860f, 330f), size)
        assertTrue("nothing is committed: ${engine.steps.map { it.first }}", engine.steps.isEmpty())
        assertEquals("the selection stays", VideoPreviewTarget.Layer(7, 0), model.target)
        assertNull(model.drag)
    }

    /** N3: a second gesture started while the model's own commit is on its way survives that commit's revision (the "own
     *  revision" rule) and commits too. */
    @Test fun followUpGestureAfterOwnCommitIsKept() = runTest {
        val (model, engine) = makeOwn()
        drag(model, Offset(745f, 330f), listOf(Offset(770f, 330f), Offset(800f, 330f)))
        assertEquals("the first gesture commits", 1, engine.inner.commands("graphics.set").size)
        // The follow-up starts before the first commit's revision lands.
        drag(model, Offset(100f, 600f), listOf(Offset(120f, 600f), Offset(160f, 600f)), end = false)
        assertNotNull("the follow-up is live", model.drag)
        // The model's own commit lands: revision 1 → 2, written by the model itself.
        model.noteOwnRevision("1", "2")
        engine.inner.revision = 2
        engine.inner.snapshot = snapshot(2, listOf(7))
        model.snapshotChanged()
        assertNotNull("the model's own commit does not cancel the follow-up", model.drag)
        model.touchEnded(Offset(160f, 600f), size)
        assertEquals("the follow-up commits: ${engine.inner.steps.map { it.first }}", 1, engine.inner.commands("effects.setParam").size)
        assertNotNull("its outline holds until the overlays catch up", model.held)
    }

    /** N2: the commit's base is the revision the model's own title settle produced, not the snapshot's once the queue
     *  drains. The agent's edit landing between the settle and the commit drops the commit and reverts the drawing. */
    @Test fun agentEditBetweenSettleAndCommitDropsCommit() = runTest {
        val (model, engine) = makeOwn()
        engine.settle = {
            // The model's own text lands (1 → 2); then the agent edits the project (2 → 3).
            engine.inner.runSteps(listOf("graphics.setText" to JSONObject()))
            model.noteOwnRevision("1", "2")
            engine.inner.snapshot = snapshot(2, listOf(7))
            engine.inner.snapshot = snapshot(3, listOf(7))
            true
        }
        drag(model, Offset(100f, 600f), listOf(Offset(120f, 600f), Offset(160f, 600f)))
        assertEquals("the title settles first", 1, engine.inner.commands("graphics.setText").size)
        assertTrue("the agent's edit drops the commit: ${engine.inner.steps.map { it.first }}", engine.inner.commands("effects.setParam").isEmpty())
        assertNull("the drawing is reverted", model.held)
        // Without the agent, the same settle keeps the commit (its own revision is the base).
        val (clean, cleanEngine) = makeOwn()
        cleanEngine.settle = {
            cleanEngine.inner.runSteps(listOf("graphics.setText" to JSONObject()))
            clean.noteOwnRevision("1", "2")
            cleanEngine.inner.snapshot = snapshot(2, listOf(7))
            true
        }
        drag(clean, Offset(100f, 600f), listOf(Offset(120f, 600f), Offset(160f, 600f)))
        assertEquals("${cleanEngine.inner.steps.map { it.first }}", 1, cleanEngine.inner.commands("effects.setParam").size)
    }

    /** I1: every open, create and close starts the engine's revisions at 1 again, so the run of the project before means
     *  nothing. The first drag after a reopen is kept, and an agent edit in the new project still cancels a gesture whose
     *  revision happens to sit inside the old run. */
    @Test fun reopenClearsTheOwnRevisionRun() = runTest {
        val (model, engine) = make(listOf(title(), matte()), listOf(7))
        // Project A: the model's own commands took it from 1 to 4.
        for (r in 1L..3L) model.noteOwnRevision("$r", "${r + 1}")
        // A closes and B opens (reset is what open, create and close run); B starts at revision 1.
        model.reset()
        engine.revision = 1
        engine.snapshot = snapshot(1, listOf(7))
        model.refreshOverlays()
        drag(model, Offset(745f, 330f), listOf(Offset(770f, 330f), Offset(800f, 330f)))
        assertEquals("the first drag in B is kept", 1, engine.commands("graphics.set").size)
        // In B a drag starts at 2, then the agent moves B to 4 (A's old run ended at 4).
        engine.revision = 2
        engine.snapshot = snapshot(2, listOf(7))
        model.refreshOverlays()
        drag(model, Offset(100f, 600f), listOf(Offset(120f, 600f), Offset(160f, 600f)), end = false)
        assertNotNull(model.drag)
        engine.revision = 4
        engine.snapshot = snapshot(4, listOf(7))
        model.snapshotChanged()
        assertNull("the agent's edit cancels it: A's run is gone", model.drag)
    }

    @Test fun playCancelsGesture() = runTest {
        val (model, engine) = make(listOf(title(), matte()), listOf(7))
        drag(model, Offset(745f, 330f), listOf(Offset(780f, 330f), Offset(820f, 330f)), end = false)
        assertNotNull(model.drag)
        model.togglePlay()
        assertTrue(engine.playing)
        assertNull(model.drag)
        model.touchMoved(Offset(900f, 330f), size)
        model.touchEnded(Offset(900f, 330f), size)
        assertTrue("${engine.steps.map { it.first }}", engine.steps.isEmpty())
        assertFalse("no handles while playing", model.toolActive)
    }

    /** Rotation is committed as the snapped absolute angle, never a fed-back snapped value. */
    @Test fun layerRotateCommitsSnappedAngle() = runTest {
        val (model, engine) = make(listOf(title()), listOf(7))
        model.target = VideoPreviewTarget.Layer(7, 0)
        val knob = VideoPreviewGeometry.handles(titleQuad)[VideoHandle.Rotate]!!
        val pivot = Offset(640f, 360f)
        val radius = hypot((knob.x - pivot.x).toDouble(), (knob.y - pivot.y).toDouble())
        val start = atan2((knob.y - pivot.y).toDouble(), (knob.x - pivot.x).toDouble())
        val path = (1..18).map { step ->
            val a = start + step * 5 * Math.PI / 180
            Offset((pivot.x + radius * cos(a)).toFloat(), (pivot.y + radius * sin(a)).toFloat())
        }
        drag(model, knob, path, end = false)
        assertEquals(VideoPreviewChip.Degrees(90.0), model.chip)
        model.touchEnded(path.last(), size)
        val sets = engine.commands("graphics.set")
        assertEquals(1, sets.size)
        assertEquals(90.0, sets[0].getJSONObject("props").getDouble("rotation"), 0.001)
    }

    /** Locked (pinned / rolling) layers show the box but take no drag; adjustment clips are never hit. */
    @Test fun lockedLayerAndAdjustmentClip() = runTest {
        val (model, engine) = make(listOf(title().put("locked", true), matte().put("adjustment", true)), emptyList())
        tap(model, Offset(745f, 330f))
        assertEquals("a tap selects a locked layer", VideoPreviewTarget.Layer(7, 0), model.target)
        clock += 450
        drag(model, Offset(745f, 330f), listOf(Offset(800f, 330f), Offset(845f, 330f)))
        assertTrue("a locked layer does not move", engine.commands("graphics.set").isEmpty())
        clock += 450
        tap(model, Offset(100f, 600f))
        assertNull("the adjustment clip is not hit: the tap clears the selection", model.target)
    }

    /** A layer inside a graphic clip scaled to 200% about the frame centre (`parent` = Motion). A drag of +100 view px moves
     *  the layer 50 canvas px; a rotation turns the outline about the pivot. */
    @Test fun layerInScaledClipMovesThroughParent() = runTest {
        val parent = JSONArray(listOf(2, 0, 0, 2, -640, -360))
        val layer = title().put("parent", parent).put("matrix", parent).put("quad", points(640.0 to 240.0, 1060.0 to 240.0, 1060.0 to 360.0, 640.0 to 360.0))
        val (model, engine) = make(listOf(layer), listOf(7))
        drag(model, Offset(850f, 300f), listOf(Offset(900f, 300f), Offset(950f, 300f)))
        val position = engine.commands("graphics.set").single().getJSONObject("props").getJSONArray("position")
        assertEquals("+100 sequence px is +50 canvas px at 200%", 690.0, position.getDouble(0), 0.001)
        assertEquals(360.0, position.getDouble(1), 0.001)
        val turned = VideoPreviewModel.rotated(listOf(Offset(640f, 240f), Offset(1060f, 240f), Offset(1060f, 360f), Offset(640f, 360f)),
            90.0, Offset(640f, 360f), VideoAffine(listOf(2.0, 0.0, 0.0, 2.0, -640.0, -360.0)))
        assertEquals(640f, turned[3].x, 0.001f); assertEquals(360f, turned[3].y, 0.001f)
        assertEquals("the top-left corner swings clockwise to the right", 760f, turned[0].x, 0.001f)
        assertEquals(360f, turned[0].y, 0.001f)
    }

    /** A clip whose Motion scales width apart has no corner scaling (one `scale` command would squash it). */
    @Test fun nonUniformClipHasNoCornerScale() = runTest {
        val (model, engine) = make(listOf(matte().put("scaleWidth", 150)), listOf(3))
        model.target = VideoPreviewTarget.Clip(3)
        assertFalse(model.scalable(model.item!!))
        val frameQuad = listOf(Offset(0f, 0f), Offset(1280f, 0f), Offset(1280f, 720f), Offset(0f, 720f))
        val handles = VideoPreviewOverlayLayout.visibleHandles(VideoPreviewGeometry.handles(frameQuad), editable = true, scalable = false)
        assertEquals("only the knob", setOf(VideoHandle.Rotate), handles.keys)
        drag(model, Offset(1280f, 720f), listOf(Offset(1200f, 675f), Offset(960f, 540f)))
        assertFalse("${engine.steps}", engine.commands("effects.setParam").any { it.optString("param") == "scale" })
    }

    /** After scaling a layer apart in width, the diamond keys `scale` and `scale_width`. */
    @Test fun diamondKeysBothScalesOfNonUniformLayer() = runTest {
        val (model, engine) = make(listOf(title(scale = 50.0, scaleWidth = 100.0)), listOf(7))
        model.target = VideoPreviewTarget.Layer(7, 0)
        drag(model, Offset(850f, 300f), listOf(Offset(900f, 290f), Offset(1060f, 240f)))
        engine.steps.clear()
        model.toggleKeyframe()
        assertEquals(listOf("effects.addKeyframe", "effects.addKeyframe"), engine.steps.map { it.first })
        assertEquals(listOf("scale", "scale_width"), engine.steps.map { it.second.getString("param") })
        assertEquals(2, engine.steps[0].second.getInt("effect"))
    }

    /** A clip (no `effectIndex`) keys its Motion effect by name, never effect 0. */
    @Test fun clipKeyframeToggleTargetsMotion() = runTest {
        val (model, engine) = make(listOf(matte()), listOf(3))
        model.target = VideoPreviewTarget.Clip(3)
        assertNull(model.item!!.effectIndex)
        model.toggleKeyframe()
        assertEquals(listOf("effects.addKeyframe"), engine.steps.map { it.first })
        assertEquals("motion", engine.steps[0].second.get("effect"))
        assertEquals("position", engine.steps[0].second.getString("param"))
        assertEquals(3L, engine.steps[0].second.getLong("clip"))
    }

    /** A single tap selects at once and the timeline selection follows 0.3 s later; a quick second tap plays instead. */
    @Test fun tapSelectsThenDoubleTapPlays() = runTest {
        val (model, engine) = make(listOf(title(), matte()), emptyList())
        tap(model, Offset(745f, 330f))
        assertEquals(VideoPreviewTarget.Layer(7, 0), model.target)
        assertTrue("the select waits for a second tap", engine.steps.isEmpty())
        testScheduler.advanceTimeBy(400); testScheduler.runCurrent()
        assertEquals(listOf("timeline.select"), engine.steps.map { it.first })
        engine.steps.clear()
        clock += 1000
        tap(model, Offset(300f, 600f))
        clock += 100
        tap(model, Offset(310f, 600f))
        assertTrue("the second tap plays", engine.playing)
        testScheduler.advanceTimeBy(400); testScheduler.runCurrent()
        assertTrue("no select after a double tap: ${engine.steps}", engine.steps.isEmpty())
    }

    // Masks and effect points (Task 7; iOS twins in VideoPreviewModelTests.swift)

    /** The matte at half size: its matrix maps source px (1280 × 720) to sequence px at 0.5, so 1 view dp (= 1 sequence px
     *  here) is 2 source px. */
    private fun halfMatte(): JSONObject = matte().put("matrix", JSONArray(listOf(0.5, 0, 0, 0.5, 0, 0)))
        .put("quad", points(0.0 to 0.0, 640.0 to 0.0, 640.0 to 360.0, 0.0 to 360.0))

    /** An ellipse mask as `masks.add` makes it (centre 640,360, radii 320 × 180, source px): vertex 0 on top. */
    private val ellipse = listOf((640.0 to 180.0) to (176.0 to 0.0), (960.0 to 360.0) to (0.0 to 99.0), (640.0 to 540.0) to (-176.0 to 0.0), (320.0 to 360.0) to (0.0 to -99.0))

    private fun shapeSnapshot(revision: Long): JSONObject {
        fun pair(p: Pair<Double, Double>) = JSONArray(listOf(p.first, p.second))
        val vertices = JSONArray(ellipse.map { (p, out) -> JSONObject().put("p", pair(p)).put("in", pair(-out.first to -out.second)).put("out", pair(out)) })
        val snapshot = snapshot(revision, listOf(3))
        snapshot.getJSONObject("sequence").put("video", JSONArray().put(JSONObject().put("items", JSONArray().put(JSONObject()
            .put("clip", 3).put("start", 0).put("sourceIn", 0).put("duration", 1000)
            .put("effects", JSONArray()
                .put(JSONObject().put("effect", "spherize").put("params", JSONObject().put("center", JSONObject().put("value", pair(400.0 to 300.0)))))
                .put(JSONObject().put("effect", "opacity").put("params", JSONObject())))))))
        snapshot.put("masks", JSONObject().put("masks", JSONArray().put(JSONObject().put("clip", 3).put("effect", 1).put("mask", 0).put("selected", true)
            .put("path", JSONObject().put("closed", true).put("vertices", vertices)))))
        snapshot.put("effects", JSONArray().put(JSONObject().put("id", "spherize").put("paramInfo", JSONArray()
            .put(JSONObject().put("id", "radius").put("type", "float").put("default", 600))
            .put(JSONObject().put("id", "center").put("type", "point").put("default", JSONArray().put(JSONObject.NULL).put(JSONObject.NULL)))
            .put(JSONObject().put("id", "offset").put("type", "point").put("default", JSONArray(listOf(0, 0)))))))
        return snapshot
    }

    private suspend fun TestScope.makeShapes(): Pair<VideoPreviewModel, Engine> {
        val (model, engine) = make(listOf(title(), halfMatte()), listOf(3))
        engine.snapshot = shapeSnapshot(1)
        return model to engine
    }

    private fun JSONObject.pair(key: String) = getJSONArray(key).let { listOf(it.getDouble(0), it.getDouble(1)) }
    /** The open form owns what it shows on the preview (V4, iOS testFormChangeEndsOnlyItsOwnShape): the same form changes
     *  nothing, a replacement ends the closing form's mask at once, a closed form never clears the next form's points, a
     *  form whose generation went stale shows nothing, and Editing tools count as a form. */
    @Test fun formChangeEndsOnlyItsOwnShape() = runTest {
        val (model, _) = makeShapes()
        var ended = 0
        val owner = VideoFormOwner(model) { ended += 1 }
        assertTrue(owner.update(VideoFormOwner.key(titlePanel = false, transitionPanel = false, command = "masks.set", tools = false)))
        val mask = owner.generation
        model.showMask(3, 1, 0, owner = mask)
        assertEquals(VideoPreviewTarget.Mask(3, 1, 0), model.target)
        assertFalse("the same form: nothing changes", owner.update("masks.set"))
        assertEquals(mask, owner.generation)
        assertEquals(VideoPreviewTarget.Mask(3, 1, 0), model.target)
        assertEquals(1, ended)
        // Effect controls replace Mask controls: the mask goes with its form, synchronously.
        assertTrue(owner.update("effects.setParam"))
        assertEquals(mask + 1, owner.generation)
        assertEquals(2, ended)
        assertNull("the replaced form's mask goes with it", model.target)
        model.showPoints(3, 0, owner = owner.generation)
        assertEquals(VideoPreviewTarget.Point(3, 0, "center"), model.target)
        model.endShape(owner = mask)
        assertEquals("the closed form never clears the next one's points", VideoPreviewTarget.Point(3, 0, "center"), model.target)
        // A form that went stale (its reload lands after the next form opened) shows nothing.
        model.showMask(3, 1, 0, owner = mask)
        assertEquals(VideoPreviewTarget.Point(3, 0, "center"), model.target)
        // The open form's key: a panel first, then the command, then Editing tools.
        assertEquals(VideoTitleModel.PANEL_ID, VideoFormOwner.key(titlePanel = true, transitionPanel = true, command = "x", tools = true))
        assertEquals(VideoTimelineModel.PANEL_ID, VideoFormOwner.key(titlePanel = false, transitionPanel = true, command = "x", tools = true))
        assertEquals("x", VideoFormOwner.key(titlePanel = false, transitionPanel = false, command = "x", tools = true))
        assertEquals(VideoFormOwner.TOOLS, VideoFormOwner.key(titlePanel = false, transitionPanel = false, command = null, tools = true))
        assertNull(VideoFormOwner.key(titlePanel = false, transitionPanel = false, command = null, tools = false))
        assertTrue("Editing tools are a form change too", owner.update(VideoFormOwner.TOOLS))
        assertNull(model.target)
        assertEquals(3, ended)
    }


    @Test fun vertexDragSendsOneMoveVertexInSourcePixels() = runTest {
        val (model, engine) = makeShapes()
        model.showMask(3, 1, 0)
        assertTrue(model.toolActive)
        // Vertex 0 is at source (640, 180) = view (320, 90); 10 view dp right is 20 source px.
        drag(model, Offset(320f, 90f), listOf(Offset(325f, 90f), Offset(330f, 90f)), end = false)
        assertEquals("the drawing follows the finger", 660f, model.mask!!.vertices[0].p.x, 0.001f)
        assertTrue("nothing is written while the finger moves", engine.steps.isEmpty())
        model.touchEnded(Offset(330f, 90f), size)
        assertEquals("one command per gesture: ${engine.steps.map { it.first }}", 1, engine.steps.size)
        val move = engine.commands("masks.moveVertex").single()
        assertEquals(3L, move.getLong("clip")); assertEquals(1, move.getInt("effect")); assertEquals(0, move.getInt("mask"))
        assertEquals(0, move.getInt("vertex")); assertEquals("point", move.getString("handle"))
        assertEquals(listOf(660.0, 180.0), move.pair("to"))
        assertFalse("no merge key: one command per gesture", move.has("merge"))
        assertEquals("the dragged vertex is selected: its tangents show", 0, model.maskVertex)
        assertEquals(VideoPreviewTarget.Mask(3, 1, 0), model.target)
        assertEquals("the moved vertex holds until the next revision", 660f, model.mask!!.vertices[0].p.x, 0.001f)

        // Its outgoing tangent ends at source (816, 180) = view (408, 90): 10 dp down writes `out`, `to` in source px; the
        // drawing mirrors `in` as the engine will.
        engine.revision = 2
        engine.snapshot = shapeSnapshot(2)
        model.snapshotChanged()
        engine.steps.clear()
        drag(model, Offset(408f, 90f), listOf(Offset(408f, 95f), Offset(408f, 100f)), end = false)
        val mirrored = model.mask!!.vertices[0]
        assertEquals(-176f, mirrored.tIn.x, 0.001f); assertEquals(-20f, mirrored.tIn.y, 0.001f)
        model.touchEnded(Offset(408f, 100f), size)
        val tangent = engine.commands("masks.moveVertex").single()
        assertEquals(1, engine.steps.size)
        assertEquals("out", tangent.getString("handle"))
        assertEquals(listOf(816.0, 200.0), tangent.pair("to"))
    }

    @Test fun insideDragSendsTranslate() = runTest {
        val (model, engine) = makeShapes()
        model.showMask(3, 1, 0)
        // Inside the ellipse (view centre 320, 180): +10, +5 view dp = +20, +10 source px.
        drag(model, Offset(320f, 180f), listOf(Offset(326f, 182f), Offset(330f, 185f)))
        assertEquals(listOf("masks.translate"), engine.steps.map { it.first })
        val translate = engine.commands("masks.translate").single()
        assertEquals(0, translate.getInt("mask")); assertEquals(1, translate.getInt("effect"))
        assertEquals(listOf(20.0, 10.0), translate.pair("delta"))
        assertNull(model.maskVertex)

        // Outside the mask (on the title): nothing moves; layers and clips are not hit while a mask shows.
        engine.revision = 2
        engine.snapshot = shapeSnapshot(2)
        model.snapshotChanged()
        engine.steps.clear()
        drag(model, Offset(745f, 330f), listOf(Offset(780f, 330f), Offset(820f, 330f)))
        assertTrue("${engine.steps.map { it.first }}", engine.steps.isEmpty())
        clock += 1000
        tap(model, Offset(745f, 330f))
        assertEquals("a tap outside keeps the mask", VideoPreviewTarget.Mask(3, 1, 0), model.target)
        // A tap on a vertex selects it; a tap elsewhere in the picture lets it go.
        clock += 1000
        tap(model, Offset(480f, 180f))
        assertEquals(1, model.maskVertex)
        clock += 1000
        tap(model, Offset(100f, 600f))
        assertNull(model.maskVertex)
        assertEquals(VideoPreviewTarget.Mask(3, 1, 0), model.target)
        model.endShape()
        assertNull("closing the form puts the mask away", model.target)
    }

    @Test fun pointDragSendsSourcePixels() = runTest {
        val (model, engine) = makeShapes()
        model.showPoints(3, 0)
        assertEquals(VideoPreviewTarget.Point(3, 0, "center"), model.target)
        assertEquals("an offset gets no crosshair", listOf("center"), model.pointParams(3, 0))
        // Centre (400, 300) source px = view (200, 150); 10 dp right = +20 source px.
        drag(model, Offset(200f, 150f), listOf(Offset(205f, 150f), Offset(210f, 150f)), end = false)
        assertEquals(420f, model.pointValue("center")!!.x, 0.001f)
        model.touchEnded(Offset(210f, 150f), size)
        assertEquals(listOf("effects.setParam"), engine.steps.map { it.first })
        val set = engine.commands("effects.setParam").single()
        assertEquals(3L, set.getLong("clip")); assertEquals(0, set.getInt("effect")); assertEquals("center", set.getString("param"))
        assertEquals(listOf(420.0, 300.0), set.pair("value"))
        assertFalse(set.has("time"))
        // Motion's Position is the clip box's, not a crosshair; its Anchor Point is one.
        val nullPoint = JSONArray().put(JSONObject.NULL).put(JSONObject.NULL)
        assertFalse(VideoPreviewShapes.isPreviewPoint(JSONObject().put("id", "position").put("type", "point").put("default", nullPoint), "motion"))
        assertTrue(VideoPreviewShapes.isPreviewPoint(JSONObject().put("id", "anchor").put("type", "point").put("default", nullPoint), "motion"))
        // The form's unsaved slider edit moves the crosshair.
        engine.revision = 2
        engine.snapshot = shapeSnapshot(2)
        model.snapshotChanged()
        model.pointValues = mapOf("center" to JSONArray(listOf(100, 50)))
        assertEquals(Offset(100f, 50f), model.pointValue("center"))
    }

    /** Playback or a project change in the middle of a mask or point drag writes nothing (iOS
     *  testShapeGesturesCancelOnPlayAndRevisionChange). */
    @Test fun shapeGesturesCancelOnPlayAndRevisionChange() = runTest {
        val (model, engine) = makeShapes()
        model.showMask(3, 1, 0)
        drag(model, Offset(320f, 90f), listOf(Offset(325f, 90f), Offset(330f, 90f)), end = false)
        assertNotNull(model.shape)
        model.togglePlay()
        assertNull("play cancels the vertex drag", model.shape)
        model.touchMoved(Offset(340f, 90f), size)
        model.touchEnded(Offset(340f, 90f), size)
        assertTrue("${engine.steps.map { it.first }}", engine.steps.isEmpty())
        assertEquals("the drawing goes back", 640f, model.mask!!.vertices[0].p.x, 0.001f)
        assertFalse("no mask while playing", model.toolActive)

        val (points, pointEngine) = makeShapes()
        points.showPoints(3, 0)
        drag(points, Offset(200f, 150f), listOf(Offset(205f, 150f), Offset(210f, 150f)), end = false)
        assertNotNull(points.shape)
        // The agent edits the project mid-drag.
        pointEngine.revision = 2
        pointEngine.snapshot = shapeSnapshot(2)
        points.snapshotChanged()
        assertNull("a revision change cancels the point drag", points.shape)
        points.touchMoved(Offset(220f, 150f), size)
        points.touchEnded(Offset(220f, 150f), size)
        assertTrue("${pointEngine.steps.map { it.first }}", pointEngine.steps.isEmpty())
        assertEquals(400f, points.pointValue("center")!!.x, 0.001f)
    }

    /** Hit priority on a mask: the selected vertex's tangent, then a vertex, then the inside; short tangents never. */
    @Test fun maskHitPriority() {
        val vertices = ellipse.map { (p, out) -> VideoMaskVertex(Offset(p.first.toFloat(), p.second.toFloat()), Offset(-out.first.toFloat(), -out.second.toFloat()), Offset(out.first.toFloat(), out.second.toFloat())) }
        assertEquals(VideoMaskHit.Vertex(0), VideoMaskGeometry.hit(Offset(645f, 182f), vertices, true, null))
        assertEquals(VideoMaskHit.Tangent(0, VideoMaskHandle.Out), VideoMaskGeometry.hit(Offset(816f, 185f), vertices, true, 0))
        assertNull("tangents show only on the selected vertex", VideoMaskGeometry.hit(Offset(816f, 185f), vertices, true, null))
        assertEquals(VideoMaskHit.Inside, VideoMaskGeometry.hit(Offset(640f, 360f), vertices, true, 0))
        assertNull(VideoMaskGeometry.hit(Offset(50f, 50f), vertices, true, 0))
        // A corner (zero tangents) is a vertex, never its tangent; a short tangent sits under the vertex, nearer wins.
        val corner = listOf(VideoMaskVertex(Offset(100f, 100f), Offset(2f, 0f), Offset(-2f, 0f)), VideoMaskVertex(Offset(300f, 100f), Offset.Zero, Offset.Zero),
            VideoMaskVertex(Offset(200f, 300f), Offset.Zero, Offset.Zero))
        assertEquals(VideoMaskHit.Vertex(0), VideoMaskGeometry.hit(Offset(101f, 100f), corner, true, 0))
        val near = listOf(VideoMaskVertex(Offset(100f, 100f), Offset(-10f, 0f), Offset(10f, 0f))) + corner.drop(1)
        assertEquals(VideoMaskHit.Tangent(0, VideoMaskHandle.Out), VideoMaskGeometry.hit(Offset(108f, 100f), near, true, 0))
        assertEquals(VideoMaskHit.Vertex(0), VideoMaskGeometry.hit(Offset(103f, 100f), near, true, 0))
    }

    /** A3: the keyframe diamond's 48 dp square never comes within the 22 dp hit circle of a corner (spread as the handles
     *  are) or the knob, so a corner drag scales and a corner tap never keys: a phone-sized title, a thin box, a box at the
     *  picture's bottom and a clip filling the picture (iOS testChipRowClearsHandleSlop). */
    @Test fun chipRowClearsHandleSlop() {
        val picture = Rect(0f, 0f, 400f, 225f)
        val chip = Size(76f, 24f)
        fun box(x0: Float, y0: Float, x1: Float, y1: Float) = listOf(Offset(x0, y0), Offset(x1, y0), Offset(x1, y1), Offset(x0, y1))
        fun check(corners: List<Offset>, name: String) {
            val handles = VideoPreviewGeometry.handles(corners)
            val r = VideoPreviewOverlayLayout.chipRow(corners, handles[VideoHandle.Rotate], picture, chip, true, gap = 8f, handleDiameter = 12f, diamondSize = 48f, rowGap = 4f)
            val f = r.frame
            assertTrue("$name: $f leaves $picture", f.left >= -0.001f && f.right <= 400.001f && f.top >= -0.001f && f.bottom <= 225.001f)
            val c = r.diamond ?: return
            for ((h, p) in handles) {
                val dx = maxOf(c.x - 24f - p.x, 0f, p.x - (c.x + 24f))
                val dy = maxOf(c.y - 24f - p.y, 0f, p.y - (c.y + 24f))
                assertTrue("$name: the diamond covers $h", kotlin.math.hypot(dx, dy) >= VideoPreviewGeometry.HIT_SLOP.toFloat() - 0.001f)
            }
        }
        check(box(168f, 100f, 231f, 126f), "phone title")
        check(box(100f, 110f, 300f, 112f), "thin")
        check(box(168f, 190f, 231f, 216f), "at the bottom")
        check(box(0f, 0f, 400f, 225f), "full-frame clip")
        check(box(10f, 60f, 50f, 80f), "left edge")
    }

    /** A2 (spec §4.3): a clip selected on the timeline shows its handles, and the preview follows each new timeline
     *  selection (a title clip: its text layer). The selection a project opens with shows nothing until it changes
     *  (iOS testTimelineSelectShowsHandles). */
    @Test fun timelineSelectShowsHandles() = runTest {
        val (model, engine) = make(listOf(title(), matte()), listOf(7))
        suspend fun select(clips: List<Long>, revision: Long) {
            engine.snapshot = snapshot(revision, clips).also { snap ->
                snap.getJSONObject("sequence").put("video", JSONArray()
                    .put(JSONObject().put("items", JSONArray().put(JSONObject().put("clip", 3).put("effects", JSONArray().put(JSONObject().put("effect", "motion"))))))
                    .put(JSONObject().put("items", JSONArray().put(JSONObject().put("clip", 7).put("effects", JSONArray()
                        .put(JSONObject().put("effect", "motion")).put(JSONObject().put("effect", "opacity")).put(JSONObject().put("effect", "graphic_text")))))))
            }
            model.refreshOverlays()
        }
        assertNull("opening with a selection shows no handles yet", model.target)
        select(listOf(3), 2)
        assertEquals(VideoPreviewTarget.Clip(3), model.target)
        assertTrue(model.toolActive)
        select(listOf(7), 3)
        assertEquals("a title clip selects its text layer", VideoPreviewTarget.Layer(7, 0), model.target)
        assertTrue(model.toolActive)
        model.target = VideoPreviewTarget.Clip(3)
        select(listOf(7), 4)
        assertEquals("no change in the timeline selection: the preview's own choice stays", VideoPreviewTarget.Clip(3), model.target)
        select(listOf(3), 5)
        select(listOf(7), 6)
        assertEquals(VideoPreviewTarget.Layer(7, 0), model.target)
        select(emptyList(), 7)
        assertNull("nothing selected: no handles", model.target)
    }

    /** N1: tapping the tile of the clip that is already selected (the one the project opened with, or one whose handles a
     *  tap on empty picture put away) is a pick: its handles show although the selection does not change. */
    @Test fun tapOnSelectedTileShowsHandles() = runTest {
        val (model, engine) = make(listOf(title(), matte()), listOf(7))
        fun withTitle(revision: Long): JSONObject {
            val effects = JSONArray().put(JSONObject().put("effect", "motion")).put(JSONObject().put("effect", "opacity"))
                .put(JSONObject().put("effect", "graphic_text"))
            val clip = JSONObject().put("clip", 7).put("effects", effects)
            val snap = snapshot(revision, listOf(7))
            snap.getJSONObject("sequence").put("video", JSONArray().put(JSONObject().put("items", JSONArray().put(clip))))
            return snap
        }
        assertNull("the opening selection shows nothing", model.target)
        model.forceNextSync()
        engine.snapshot = withTitle(2)
        model.refreshOverlays()
        assertEquals(VideoPreviewTarget.Layer(7, 0), model.target)
        assertTrue(model.toolActive)
        model.target = null
        model.forceNextSync()
        engine.snapshot = withTitle(3)
        model.refreshOverlays()
        assertEquals(VideoPreviewTarget.Layer(7, 0), model.target)
        // Without a pick, the same selection changes nothing.
        model.target = null
        engine.snapshot = withTitle(4)
        model.refreshOverlays()
        assertNull(model.target)
    }

    /** B3: a tap right after a frame step, before the overlays are read at the new playhead, selects nothing. */
    @Test fun tapOnStaleOverlaysSelectsNothing() = runTest {
        val (model, engine) = make(listOf(title(), matte()), emptyList())
        engine.snapshot = snapshot(2, emptyList())
        tap(model, Offset(745f, 330f))
        assertNull("stale overlays: no selection", model.target)
        advanceTimeBy(VideoPreviewModel.DOUBLE_TAP_MILLIS + 100); runCurrent()
        assertTrue(engine.steps.isEmpty())
        model.refreshOverlays()
        clock += 1000
        tap(model, Offset(745f, 330f))
        assertEquals("fresh again: the tap selects", VideoPreviewTarget.Layer(7, 0), model.target)
    }

    /** B1 and B4: a commit carries the revision its value was computed at, and one that is not written (dropped because
     *  another edit landed first, refused or failed) puts the moved outline back. */
    @Test fun refusedCommitPutsOutlineBack() = runTest {
        val inner = Engine().apply { items = JSONArray(listOf(title(), matte())); snapshot = snapshot(1, listOf(7)) }
        val engine = RefusingEngine(inner)
        val model = VideoPreviewModel(engine, backgroundScope) { clock }
        model.refreshOverlays()
        engine.landing = false
        drag(model, Offset(745f, 330f), listOf(Offset(770f, 330f), Offset(845f, 330f)))
        assertEquals(listOf<String?>("1"), engine.revisions)
        assertNull("not written: the outline is back where the engine has it", model.held)
        engine.landing = true
        drag(model, Offset(745f, 330f), listOf(Offset(770f, 330f), Offset(845f, 330f)))
        assertNotNull("written: the moved outline stays until the next revision", model.held)
        assertEquals(1, inner.commands("graphics.set").size)
    }

    /** The chip row (chip, 4 dp, 48 dp diamond) stays inside the picture (iOS testChipRowStaysInsidePicture). */
    @Test fun chipRowStaysInsidePicture() {
        val picture = Rect(0f, 10f, 400f, 235f)
        val chip = Size(90f, 22f)
        fun box(x0: Float, y0: Float, x1: Float, y1: Float) = listOf(Offset(x0, y0), Offset(x1, y0), Offset(x1, y1), Offset(x0, y1))
        fun row(corners: List<Offset>, knob: Offset?, diamond: Boolean = true) =
            VideoPreviewOverlayLayout.chipRow(corners, knob, picture, chip, diamond, gap = 8f, handleDiameter = 12f, diamondSize = 48f, rowGap = 4f)
        fun inside(r: VideoPreviewOverlayLayout.ChipRow, name: String) {
            val f = r.frame
            assertTrue("$name: $f leaves $picture", f.left >= picture.left - 0.001f && f.right <= picture.right + 0.001f && f.top >= picture.top - 0.001f && f.bottom <= picture.bottom + 0.001f)
        }
        // Centred on the box. 8 dp under it the diamond would cover the bottom-right corner's circle, so the row sits below
        // every handle's 22 dp circle instead (110 + 22).
        val centred = row(box(150f, 80f, 250f, 110f), Offset(200f, 56f))
        inside(centred, "centred")
        assertEquals(90f + 4f + 48f, centred.frame.width, 0.001f)
        assertEquals(132f, centred.frame.top, 0.001f)
        // A wide box: 8 dp under it, the diamond is clear of the corners.
        assertEquals(118f, row(box(40f, 60f, 360f, 110f), Offset(200f, 36f)).frame.top, 0.001f)
        assertEquals(200f, centred.frame.center.x, 0.001f)
        assertEquals(centred.frame.left + 45f, centred.chip.x, 0.001f)
        assertEquals(centred.frame.right - 24f, centred.diamond!!.x, 0.001f)
        // Lower third: no room below, so above the rotate knob.
        val lower = row(box(120f, 180f, 280f, 215f), Offset(200f, 156f))
        inside(lower, "lower third")
        assertTrue("above the knob (top 150): ${lower.frame}", lower.frame.bottom <= 150f)
        // Right edge: clamped left into the picture.
        val right = row(box(340f, 60f, 398f, 90f), Offset(369f, 36f))
        inside(right, "right edge")
        assertEquals(400f, right.frame.right, 0.001f)
        // A locked layer: the chip alone.
        val alone = row(box(0f, 60f, 40f, 90f), null, diamond = false)
        assertNull(alone.diamond)
        assertEquals(0f, alone.frame.left, 0.001f)
        assertEquals(90f, alone.frame.width, 0.001f)
    }
}
