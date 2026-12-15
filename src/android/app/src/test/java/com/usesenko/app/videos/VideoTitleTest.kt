package com.usesenko.app.videos

import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import kotlinx.coroutines.test.TestScope
import kotlinx.coroutines.test.advanceTimeBy
import kotlinx.coroutines.test.runCurrent
import kotlinx.coroutines.test.runTest
import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * Videos V3 titles (Android): typing is sent debounced as one undo step, an empty title deletes its layer, the Title
 * panel's controls write one command each, a tap on a selected title starts typing only after the double-tap window, a
 * new session starts from text still on its way to the engine, and the merge flag follows the rule on
 * [VideoTitleModel.sendText]. The engine is a recorder; the view is the 1280 × 720 frame, so view points are sequence
 * pixels. iOS twin: VideoTitleTests.swift.
 */
class VideoTitleTest {
    /** The editor as the title tools see it. Commands are recorded; with [deferred] a command stays in flight (busy) until
     *  [land] applies it (a text lands in the snapshot, the revision moves) and runs its onSuccess. */
    private class Engine : VideoPreviewHost, VideoTitleHost {
        val steps = mutableListOf<Pair<String, JSONObject>>()
        var deferred = false
        /** Ask Senko holds the editor (VideosModel.askHolding). */
        var holding = false
        override val askHolding get() = holding
        private var inFlight: Pair<Pair<String, JSONObject>, (() -> Unit)?>? = null
        var plays = 0
        var playing = false
        override var snapshot: JSONObject = snapshot(1, "Senko")
        override val isPlaying get() = playing
        override val sampling = false
        override val busy get() = inFlight != null
        override val open = true
        override val ticksPerFrame = 254_016_000_000L / 24
        override val nominalFps = 24L
        override val frameSize = 1280.0 to 720.0
        override suspend fun overlays(time: Long): String =
            JSONObject().put("revision", snapshot.opt("revision")).put("time", time).put("frame", JSONArray(listOf(1280, 720))).put("items", JSONArray().put(title())).toString()
        override fun runSteps(steps: List<Pair<String, JSONObject>>) { this.steps += steps }
        override fun togglePlay() { plays += 1; playing = !playing }
        override fun run(id: String, params: JSONObject, onSuccess: (() -> Unit)?) {
            check(inFlight == null) { "a command ran while the model was busy: $id" }
            steps += id to params
            inFlight = (id to params) to onSuccess
            if (!deferred) land()
        }
        override fun runAll(steps: List<Pair<String, JSONObject>>) { steps.forEach { run(it.first, it.second, null) } }
        /** The command in flight lands: the revision moves (a text is now the snapshot's), then its onSuccess. */
        fun land(output: JSONObject? = null) {
            val (command, onSuccess) = inFlight ?: return
            val text = if (command.first == "graphics.setText") command.second.getString("text") else textNow
            snapshot = snapshot(snapshot.getLong("revision") + 1, text)
            if (output != null) snapshot.put("output", output)
            inFlight = null
            onSuccess?.invoke()
        }
        /** The command in flight failed: busy clears, nothing changed, no onSuccess. */
        fun fail() { inFlight = null }
        val textNow: String get() = snapshot.getJSONObject("sequence").getJSONArray("video").getJSONObject(0).getJSONArray("items").getJSONObject(0)
            .getJSONArray("effects").getJSONObject(2).getJSONObject("params").getJSONObject("text").getString("value")
        fun commands(id: String) = steps.filter { it.first == id }.map { it.second }
    }

    private companion object {
        fun points(vararg p: Pair<Double, Double>) = JSONArray(p.map { JSONArray(listOf(it.first, it.second)) })
        fun identity() = JSONArray(listOf(1, 0, 0, 1, 0, 0))

        /** The fixture's "Senko" title (clip 7, its text layer is effect 2), as the overlays read it. */
        fun title(): JSONObject = JSONObject()
            .put("kind", "layer").put("clip", 7).put("track", "V2").put("layer", 0).put("effectIndex", 2)
            .put("name", "Senko").put("text", "Senko").put("locked", false)
            .put("quad", points(640.0 to 300.0, 850.0 to 300.0, 850.0 to 360.0, 640.0 to 360.0))
            .put("matrix", identity()).put("parent", identity())
            .put("pivot", JSONArray(listOf(640, 360))).put("position", JSONArray(listOf(640, 360))).put("anchor", JSONArray(listOf(0, 0)))
            .put("scale", 100).put("scaleWidth", 100).put("rotation", 0)
            .put("animated", JSONObject().put("position", false).put("scale", false).put("rotation", false)).put("path", JSONArray())

        fun snapshot(revision: Long, text: String): JSONObject = JSONObject().put("revision", revision)
            .put("sequence", JSONObject().put("playhead", 0).put("durationFrames", 144).put("selection", JSONArray(listOf(7)))
                .put("settings", JSONObject().put("width", 1280).put("height", 720).put("frame_rate", JSONObject().put("num", 24).put("den", 1)))
                .put("video", JSONArray().put(JSONObject().put("items", JSONArray().put(JSONObject().put("clip", 7).put("durationFrames", 48)
                    .put("effects", JSONArray().put(JSONObject().put("effect", "motion")).put(JSONObject().put("effect", "opacity"))
                        .put(JSONObject().put("effect", "graphic_text").put("params", JSONObject()
                            .put("text", JSONObject().put("value", text)).put("size", JSONObject().put("value", 72))))))))))
    }

    private val target = VideoTitleTarget(7, 0)
    private val size = Size(1280f, 720f)
    private var clock = 0L

    private class Fixture(val engine: Engine, val preview: VideoPreviewModel, val titles: VideoTitleModel)

    private suspend fun TestScope.make(): Fixture {
        val engine = Engine()
        val preview = VideoPreviewModel(engine, backgroundScope) { clock }
        val titles = VideoTitleModel(engine, preview, backgroundScope)
        preview.titles = titles
        preview.refreshOverlays()
        assertEquals(1, preview.overlays.size)
        return Fixture(engine, preview, titles)
    }

    private fun TestScope.wait(millis: Long) { advanceTimeBy(millis); runCurrent() }
    private fun tap(f: Fixture, p: Offset) { f.preview.touchBegan(p, size); f.preview.touchEnded(p, size) }

    /** Ask Senko holds the editor (busy): Undo, a control's edit, a timeline command and title commands are refused, never
     *  queued to land after the release on top of Senko's step (Task 6 review I-1). */
    @Test fun titleQueueRefusesWhileAskHolds() = runTest {
        val f = make()
        f.engine.deferred = true
        f.engine.run("ask.batch", JSONObject())
        f.engine.holding = true
        var ran = false
        f.titles.afterSettling { ran = true; f.engine.run("edit.undo", JSONObject()) }
        f.titles.runEdit("effects.apply", JSONObject())
        f.titles.sendSteps(listOf("graphics.setTitleProp" to JSONObject()))
        f.titles.addTitle("Title")
        assertFalse(f.titles.queuePending)
        // The release: Ask lets go, nothing waited for it.
        f.engine.holding = false
        f.engine.land()
        wait(1_000)
        assertFalse(ran)
        assertEquals(listOf("ask.batch"), f.engine.steps.map { it.first })
        // Once Ask let go, the same edit runs.
        f.titles.runEdit("effects.apply", JSONObject())
        f.engine.land()
        assertEquals(listOf("ask.batch", "effects.apply"), f.engine.steps.map { it.first })
    }

    @Test fun snapshotFindsTheTextLayer() = runTest {
        val f = make()
        assertEquals("layer 0 is the clip's third effect", 2, f.titles.effectIndex(target))
        assertEquals(target, VideoTitleModel.firstTitle(f.preview.snapshotClip(7)))
        assertEquals(72, f.titles.param(target, "size"))
        assertNull("no second layer", f.titles.effectIndex(VideoTitleTarget(7, 1)))
    }

    /** Five changes inside the debounce send one `graphics.setText` with the latest text; ending sends the one change still
     *  waiting. The session's first command starts its undo step (merge false), the rest merge into it. */
    @Test fun typingCoalescesToOneSetTextStream() = runTest {
        val f = make()
        f.titles.begin(target, "Senko", inline = true)
        for (text in listOf("Senko ", "Senko i", "Senko is", "Senko is h", "Senko is he")) f.titles.type(text)
        runCurrent()
        assertTrue("nothing is sent while typing goes on", f.engine.steps.isEmpty())
        wait(VideoTitleModel.DEBOUNCE_MILLIS + 300)
        var sets = f.engine.commands("graphics.setText")
        assertEquals("${f.engine.steps.map { it.first }}", 1, sets.size)
        assertEquals("Senko is he", sets[0].getString("text"))
        assertEquals(7L, sets[0].getLong("clip"))
        assertEquals(0, sets[0].getInt("layer"))
        assertFalse("the session's first command opens its undo step", sets[0].getBoolean("merge"))
        f.titles.type("Senko is here")
        f.titles.end()
        sets = f.engine.commands("graphics.setText")
        assertEquals("ending sends the change still waiting", 2, sets.size)
        assertEquals("Senko is here", sets[1].getString("text"))
        assertTrue("and merges into the session's step", sets[1].getBoolean("merge"))
        assertNull(f.titles.editing)
        wait(VideoTitleModel.DEBOUNCE_MILLIS + 200)
        assertEquals("the cancelled debounce sends nothing more", 2, f.engine.steps.size)
    }

    /** Ending with nothing changed sends nothing. */
    @Test fun unchangedSessionSendsNothing() = runTest {
        val f = make()
        f.titles.begin(target, "Senko", inline = true)
        f.titles.type("Senko!")
        f.titles.type("Senko")
        f.titles.end()
        wait(VideoTitleModel.DEBOUNCE_MILLIS + 200)
        assertTrue("${f.engine.steps.map { it.first }}", f.engine.steps.isEmpty())
    }

    /** An empty title on end deletes its layer (one more undo step) and leaves nothing selected. */
    @Test fun emptyTitleDeletesLayer() = runTest {
        val f = make()
        f.preview.target = target.preview
        f.titles.openPanel(target)
        f.titles.begin(target, "Senko", inline = true)
        f.titles.type("")
        wait(VideoTitleModel.DEBOUNCE_MILLIS + 300)
        assertEquals("the empty text shows while typing", "", f.engine.commands("graphics.setText").first().getString("text"))
        f.titles.end()
        assertEquals(listOf("graphics.setText", "graphics.deleteLayer"), f.engine.steps.map { it.first })
        val delete = f.engine.commands("graphics.deleteLayer").single()
        assertEquals(7L, delete.getLong("clip"))
        assertEquals(0, delete.getInt("layer"))
        assertNull(f.preview.target)
        assertNull(f.titles.editing)
        assertFalse("the panel on that title closes", f.titles.panelOpen)
    }

    /** The Size slider writes once, on release: one `graphics.set` with the one property. */
    @Test fun sizeSliderSendsOneSet() = runTest {
        val f = make()
        val gate = VideoReleaseGate()
        fun commit(value: Double?) { if (value != null) f.titles.setProp(target, "size", value) }
        gate.began(72.0)
        for (v in listOf(80.0, 120.0, 160.0)) { gate.began(v); gate.changed(v); assertTrue("held while the thumb moves", gate.dragging) }
        assertTrue(f.engine.steps.isEmpty())
        commit(gate.ended())
        val sets = f.engine.commands("graphics.set")
        assertEquals("${f.engine.steps.map { it.first }}", 1, sets.size)
        val props = sets[0].getJSONObject("props")
        assertEquals("one property", 1, props.length())
        assertEquals(160.0, props.getDouble("size"), 0.0)
        assertEquals(0, sets[0].getInt("layer"))
        // A drag that ends where it began writes nothing.
        gate.began(160.0); gate.changed(160.0)
        commit(gate.ended())
        assertEquals(1, f.engine.steps.size)
        assertFalse(gate.dragging)
    }

    /** Duration: one `timeline.trim` of the clip's end by the difference, in whole frames. */
    @Test fun durationTrimsTheEnd() = runTest {
        val f = make()
        f.titles.setDuration(target, 3.0)
        val trim = f.engine.commands("timeline.trim").single()
        assertEquals("out", trim.getString("edge"))
        assertEquals("regular", trim.getString("mode"))
        assertEquals("48 → 72 frames", 24 * f.engine.ticksPerFrame, trim.getLong("delta"))
    }

    /** A tap on the selected title starts typing once the double-tap window passes; the first tap of a double tap never
     *  opens the field, and a tap outside the field ends the typing. */
    @Test fun tapOnSelectedTitleStartsTypingAfterDoubleTapWindow() = runTest {
        val f = make()
        val inside = Offset(745f, 330f)
        tap(f, inside)
        assertEquals(target.preview, f.preview.target)
        clock += 500; wait(VideoPreviewModel.DOUBLE_TAP_MILLIS + 200)
        assertNull("the first tap only selects", f.titles.editing)
        f.engine.steps.clear()
        tap(f, inside)
        assertNull("not before the double-tap window closes", f.titles.editing)
        clock += 500; wait(VideoPreviewModel.DOUBLE_TAP_MILLIS + 200)
        assertEquals(target, f.titles.editing?.target)
        assertEquals(true, f.titles.editing?.inline)
        assertEquals("Senko", f.titles.editing?.text)
        // A tap outside the field ends the typing and does nothing else.
        tap(f, Offset(100f, 100f))
        assertNull(f.titles.editing)
        assertEquals("the title stays selected", target.preview, f.preview.target)
        // A double tap on the selected title: no field.
        clock += 500; wait(VideoPreviewModel.DOUBLE_TAP_MILLIS + 200)
        tap(f, inside); clock += 100; tap(f, inside)
        clock += 500; wait(VideoPreviewModel.DOUBLE_TAP_MILLIS + 200)
        assertNull("a double tap plays or pauses, it never types", f.titles.editing)
        assertEquals(1, f.engine.plays)
        assertTrue("${f.engine.steps.map { it.first }}", f.engine.steps.isEmpty())
    }

    /** Play while typing: the pending text is sent once, then the typing ends (Play runs after it lands). */
    @Test fun playWhileTypingSendsPendingTextOnce() = runTest {
        val f = make()
        var played = 0
        f.titles.begin(target, "Senko", inline = true)
        f.titles.type("Hi")
        assertTrue("Play waits for the text", f.titles.deferUntilSettled { played += 1 })
        assertNull(f.titles.editing)
        assertEquals(listOf("Hi"), f.engine.commands("graphics.setText").map { it.getString("text") })
        assertEquals("then plays", 1, played)
        wait(VideoTitleModel.DEBOUNCE_MILLIS + 200)
        assertEquals("sent once", 1, f.engine.steps.size)
        assertFalse("nothing waits: Play plays at once", f.titles.deferUntilSettled { played += 1 })
    }

    /** I1: a session that starts before the last one's text reached the snapshot starts from that text, not the stale
     *  snapshot or overlay, on both paths: inline then the panel's field, and Return then a new tap on the title. */
    @Test fun newSessionStartsFromTextNotYetInSnapshot() = runTest {
        var f = make()
        f.engine.deferred = true
        f.titles.begin(target, "Senko", inline = true)
        f.titles.type("Hello")
        f.titles.end() // the inline field's blur as the panel's field takes the keyboard; "Hello" is in flight
        assertEquals("the engine has not answered yet", "Senko", f.engine.textNow)
        f.titles.begin(target, f.titles.param(target, "text").toString(), inline = false)
        assertEquals("the panel's field starts from the text sent, not the snapshot's Senko", "Hello", f.titles.editing?.text)
        f.titles.type("Hello!")
        f.titles.end()
        f.engine.land(); runCurrent(); f.engine.land(); runCurrent()
        assertEquals(listOf("Hello", "Hello!"), f.engine.commands("graphics.setText").map { it.getString("text") })
        assertEquals("Hello!", f.engine.textNow)

        f = make()
        val inside = Offset(745f, 330f)
        tap(f, inside)
        clock += 500; wait(VideoPreviewModel.DOUBLE_TAP_MILLIS + 200)
        f.engine.deferred = true
        f.titles.begin(target, "Senko", inline = true)
        f.titles.type("Hello")
        f.titles.end() // Return
        tap(f, inside) // the overlays still read Senko
        clock += 500; wait(VideoPreviewModel.DOUBLE_TAP_MILLIS + 200)
        assertEquals("the re-tap starts from the text sent", "Hello", f.titles.editing?.text)
        f.titles.end()
        f.engine.land(); runCurrent()
        assertEquals("nothing reverts it", 1, f.engine.commands("graphics.setText").size)
        assertEquals("Hello", f.titles.text(target))
    }

    /** m2: another title command between two sends (or any revision change) opens a new step: the next send is
     *  `merge:false` again. */
    @Test fun interleavedCommandReopensTheStep() = runTest {
        val f = make()
        f.titles.begin(target, "Senko", inline = false)
        f.titles.type("A")
        wait(VideoTitleModel.DEBOUNCE_MILLIS + 300)
        f.titles.setProp(target, "size", 90.0)
        f.titles.type("AB")
        wait(VideoTitleModel.DEBOUNCE_MILLIS + 300)
        f.titles.type("ABC")
        wait(VideoTitleModel.DEBOUNCE_MILLIS + 300)
        // Another edit moves the revision.
        f.engine.snapshot = snapshot(f.engine.snapshot.getLong("revision") + 1, f.engine.textNow)
        f.titles.type("ABCD")
        f.titles.end()
        assertEquals("${f.engine.steps.map { it.first }}", listOf(false, false, true, false), f.engine.commands("graphics.setText").map { it.getBoolean("merge") })
    }

    /** A failed (or dropped) first send never marks the session as started: the next send opens the step again. */
    @Test fun failedFirstSendDoesNotStartTheSession() = runTest {
        val f = make()
        f.engine.deferred = true
        f.titles.begin(target, "Senko", inline = false)
        f.titles.type("A")
        wait(VideoTitleModel.DEBOUNCE_MILLIS + 300)
        // The engine refused it: busy clears, no revision, no onSuccess.
        f.engine.fail()
        f.titles.type("AB")
        f.titles.end()
        assertEquals(listOf(false, false), f.engine.commands("graphics.setText").map { it.getBoolean("merge") })
    }

    /** B1: a send the engine refused leaves no seed behind: the next session starts from the snapshot's text, not from
     *  text the engine never took. */
    @Test fun refusedSendLeavesNoSeed() = runTest {
        val f = make()
        f.engine.deferred = true
        f.titles.begin(target, "Senko", inline = false)
        f.titles.type("Lost")
        f.titles.end()
        assertEquals("in flight: the text sent", "Lost", f.titles.text(target))
        f.engine.fail(); wait(100)
        assertEquals("refused: the snapshot's text", "Senko", f.titles.text(target))
        f.titles.begin(target, "Senko", inline = false)
        assertEquals("Senko", f.titles.editing?.text)
    }

    /** A1: a one-tap edit while a title is typed (the tool strip's Split, the Clip panel's Delete, Place, a form's Apply)
     *  writes the typed text first and runs once it landed, so the cut lands on a clip that already holds it. The preview's
     *  commits (the keyframe diamond while the panel's Text field types) go the same way through the host. */
    @Test fun splitAfterTypingWritesTextFirst() = runTest {
        val f = make()
        f.engine.deferred = true
        f.titles.begin(target, "Senko", inline = true)
        f.titles.type("Hello")
        f.titles.runEdit("sequence.addEdit", JSONObject())
        assertNull("the session ended", f.titles.editing)
        assertEquals("the text goes first", listOf("graphics.setText"), f.engine.steps.map { it.first })
        f.engine.land(); wait(100)
        assertEquals(listOf("graphics.setText", "sequence.addEdit"), f.engine.steps.map { it.first })
        assertEquals("Hello", f.engine.commands("graphics.setText").single().getString("text"))
        f.engine.land(); wait(VideoTitleModel.DEBOUNCE_MILLIS + 200)
        assertEquals("the debounce does not send it again", 1, f.engine.commands("graphics.setText").size)
        // Add Title while another title is typed: that text first, then the new title.
        f.titles.begin(target, "Hello", inline = true)
        f.titles.type("Hello!")
        f.titles.addTitle("Title")
        f.engine.land(); wait(100)
        assertEquals(listOf("graphics.setText", "graphics.newText"), f.engine.steps.drop(2).map { it.first })
    }

    /** m4: a color pick still waiting is written when Done closes the project, once. */
    @Test fun closeWritesPendingColor() = runTest {
        val f = make()
        var closed = 0
        f.titles.setPropLater(target, "fill_color", "#000000")
        runCurrent()
        assertTrue("waiting for the picks to stop", f.engine.steps.isEmpty())
        assertTrue(f.titles.deferUntilSettled { closed += 1 })
        val set = f.engine.commands("graphics.set").single()
        assertEquals("#000000", set.getJSONObject("props").getString("fill_color"))
        assertEquals("then closes", 1, closed)
        wait(VideoTitleModel.DEBOUNCE_MILLIS + 200)
        assertEquals("written once", 1, f.engine.commands("graphics.set").size)
    }

    /** m3: Redo and the frame steps end the typing first (its text is sent before they act), and wait for it to land. */
    @Test fun redoAndFrameStepEndTyping() = runTest {
        val f = make()
        f.engine.deferred = true
        val acted = mutableListOf<String>()
        f.titles.begin(target, "Senko", inline = true)
        f.titles.type("Hi")
        f.titles.afterSettling { acted += "redo" }
        assertNull(f.titles.editing)
        assertEquals("graphics.setText", f.engine.steps.first().first)
        assertTrue("Redo waits for the text to land", acted.isEmpty())
        f.engine.land(); wait(100)
        assertEquals(listOf("redo"), acted)
        f.titles.begin(target, "Hi", inline = true)
        f.titles.type("Hi!")
        f.titles.afterSettling { acted += "step" }
        f.engine.land(); wait(100)
        assertNull(f.titles.editing)
        assertEquals("Hi!", f.engine.commands("graphics.setText").last().getString("text"))
        assertEquals(listOf("redo", "step"), acted)
    }

    /** Add Title: `graphics.newText` at the frame's centre at the playhead (96 px, 5 s), then the new layer is selected,
     *  the Title panel opens and the placeholder is typed on the preview, selected. */
    @Test fun addTitleSelectsAndStartsTyping() = runTest {
        val f = make()
        // The last gesture rotated something: the new title's diamond keys position again (m1).
        f.preview.commitTransform(f.preview.overlays.single(), VideoTransformKind.Rotation, VideoTransformValue.Number(10.0))
        assertEquals(VideoTransformKind.Rotation, f.preview.property)
        f.engine.deferred = true
        f.titles.addTitle("Title")
        val add = f.engine.commands("graphics.newText").single()
        assertEquals("Title", add.getString("text"))
        assertEquals(640.0, add.getJSONArray("position").getDouble(0), 0.0)
        assertEquals(360.0, add.getJSONArray("position").getDouble(1), 0.0)
        assertEquals(96, add.getInt("size"))
        assertEquals(5, add.getInt("seconds"))
        // The engine's reply names the new layer (the fixture's title stands in for it).
        f.engine.land(output = JSONObject().put("clip", 7).put("layer", 0))
        assertEquals(target.preview, f.preview.target)
        assertEquals(VideoTransformKind.Position, f.preview.property)
        assertTrue(f.titles.panelOpen)
        assertEquals(target, f.titles.panelTarget)
        assertEquals(true, f.titles.editing?.inline)
        assertEquals(true, f.titles.editing?.selectAll)
    }
}
