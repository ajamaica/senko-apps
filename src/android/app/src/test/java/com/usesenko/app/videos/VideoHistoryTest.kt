package com.usesenko.app.videos

import com.usesenko.app.ui.editor.EditorHistoryState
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
import java.io.File
import javax.xml.parsers.DocumentBuilderFactory

/**
 * Videos History (V4, Android): the engine's step labels in the editor's words (src/shared/videos/ui/history-labels.json,
 * mirrored by the generated VideoHistoryLabelTable), the rows the list shows, and a row's tap: one `historyJump` host op,
 * after a preview gesture is dropped, playback stops and a title being typed is written; never while the editor is
 * locked, and never for the row that is already current. The engine is a recorder; the titles are the real
 * VideoTitleModel. iOS twin: VideoHistoryTests.swift.
 */
class VideoHistoryTest {
    private fun file(path: String): File {
        var dir: File? = File("").absoluteFile
        while (dir != null) {
            val candidate = File(dir, path)
            if (candidate.isFile) return candidate
            dir = dir.parentFile
        }
        throw AssertionError("$path not found above ${File("").absolutePath}")
    }

    /** The project's effect list as the snapshot carries it (the engine's catalog: id → name). */
    private val effects = mapOf("cross_dissolve" to "Cross Dissolve", "gaussian_blur" to "Gaussian Blur")

    // Labels

    /** VideoHistoryLabelTable mirrors the shared JSON entry for entry, and every display string and format has a string
     *  resource whose English is that text (formats with %1$s for %@). */
    @Test fun historyLabelsMatchSharedJSON() {
        val json = JSONObject(file("src/shared/videos/ui/history-labels.json").readText())
        val labels = json.getJSONObject("labels")
        assertTrue(labels.length() > 100)
        assertEquals(labels.keys().asSequence().toSet(), VideoHistoryLabelTable.labels.keys)
        for (engine in labels.keys()) assertEquals(engine, labels.getString(engine), VideoHistoryLabelTable.labels[engine])
        val patterns = json.getJSONArray("patterns").let { a -> (0 until a.length()).map { a.getJSONObject(it) } }
            .map { VideoHistoryPattern(it.getString("prefix"), it.getString("format"), it.optBoolean("effect")) }
        assertEquals(patterns, VideoHistoryLabelTable.patterns)
        for (prefix in listOf("Apply ", "Import ", "New ", "Add Track Effect ", "Edit ")) assertTrue(prefix, patterns.any { it.prefix == prefix })
        assertFalse("a file name is never an effect", patterns.first { it.prefix == "Import " }.effect)

        // Every display string and format has its resource, whose English is the text.
        val english = resources("src/android/app/src/main/res/values/strings_videos.xml")
        val names = com.usesenko.app.R.string::class.java.fields.associate { it.getInt(null) to it.name }
        val wanted = VideoHistoryLabelTable.labels.values.toSet() + patterns.map { it.format }
        assertEquals(wanted, VideoHistoryLabelTable.strings.keys)
        for ((text, id) in VideoHistoryLabelTable.strings) {
            val name = names[id]
            assertNotNull(text, name)
            assertEquals(name, text.replace("%@", "%1\$s"), english[name])
        }
        assertEquals("Opened", english["videos_history_opened"])
        // Pinned by office_strings.py's VIDEOS_HISTORY_REUSE: the edit's own words, not the transition folder's or the effect's.
        assertEquals("videos_history_slide", names[VideoHistoryLabelTable.strings.getValue("Slide")])
        assertEquals("videos_history_extract", names[VideoHistoryLabelTable.strings.getValue("Extract")])
        assertEquals("videos_tool_split", names[VideoHistoryLabelTable.strings.getValue("Split")])

        // The steps a phone edit makes read in the editor's words.
        assertEquals("Split", VideoHistoryLabels.display("Add Edit"))
        assertEquals("Ripple delete", VideoHistoryLabels.display("Ripple Delete"))
    }

    private fun resources(path: String): Map<String, String> {
        val document = DocumentBuilderFactory.newInstance().newDocumentBuilder().parse(file(path))
        val strings = document.getElementsByTagName("string")
        return (0 until strings.length).associate { i ->
            val element = strings.item(i) as org.w3c.dom.Element
            element.getAttribute("name") to element.textContent.replace("\\'", "'").replace("\\\"", "\"")
        }
    }

    /** An effect id or name after an effect pattern's prefix shows as the app names that effect (sentence case); an id
     *  resolves through the project's effect list. Anything else after the prefix stays as it was. */
    @Test fun patternLabelShowsEffectName() {
        assertEquals("Apply Cross dissolve", VideoHistoryLabels.display("Apply cross_dissolve", effects))
        assertEquals("Apply Cross dissolve", VideoHistoryLabels.display("Apply Cross Dissolve", effects))
        assertEquals("by name, through the effect catalog", "Apply Cross dissolve", VideoHistoryLabels.display("Apply Cross Dissolve"))
        assertEquals("Edit Gaussian blur", VideoHistoryLabels.display("Edit gaussian_blur", effects))
        assertEquals("Add track effect Cross dissolve", VideoHistoryLabels.display("Add Track Effect cross_dissolve", effects))
        // Not an effect: the argument stays as it was.
        assertEquals("Import beach_day.mov", VideoHistoryLabels.display("Import beach_day.mov", effects))
        assertEquals("Import cross_dissolve", VideoHistoryLabels.display("Import cross_dissolve", effects))
        assertEquals("Apply Preset Warm Night", VideoHistoryLabels.display("Apply Preset Warm Night", effects))
        // A snake_case argument that is no catalog id is not turned into an effect name.
        assertEquals("Edit my_preset", VideoHistoryLabels.display("Edit my_preset", effects))
        assertEquals("Apply warm_look", VideoHistoryLabels.display("Apply warm_look", effects))
        // A % in the argument is text, not a format.
        assertEquals("Import 100%_final %s.mov", VideoHistoryLabels.display("Import 100%_final %s.mov"))
    }

    @Test fun unknownLabelShowsVerbatim() {
        assertEquals("Frobnicate Timeline", VideoHistoryLabels.display("Frobnicate Timeline"))
        assertEquals("a prefix with nothing after it is not a pattern", "Apply ", VideoHistoryLabels.display("Apply "))
        assertEquals("", VideoHistoryLabels.display(""))
    }

    /** The rows: "Opened" first, the past steps (the current one last of them), then the redo steps. */
    @Test fun historyRowsFromSnapshot() = runTest {
        val f = make()
        val rows = f.history.rows("Opened")
        assertEquals(listOf("Opened", "Split", "Apply Cross dissolve", "Split"), rows.map { it.label })
        assertEquals(listOf(EditorHistoryState.PAST, EditorHistoryState.PAST, EditorHistoryState.CURRENT, EditorHistoryState.REDO), rows.map { it.state })
        assertEquals(listOf(0, 1, 2, 3), rows.map { it.index })
        assertTrue(rows[0].isBase)
    }

    /** Ask Senko's step ("Senko Edit", VideosAsk.EDIT_LABEL) is listed in history-labels.json's top-level `senko` (each
     *  entry a label of its own): its row reads "Senko edit" and shows the Senko mark; every other row keeps its dot. iOS
     *  twin: testSenkoRowsShowTheMark. */
    @Test fun senkoRowsShowTheMark() = runTest {
        val json = JSONObject(file("src/shared/videos/ui/history-labels.json").readText())
        val listed = json.getJSONArray("senko").let { a -> (0 until a.length()).map { a.getString(it) } }
        assertEquals(listOf(com.usesenko.app.videos.ask.VideosAsk.EDIT_LABEL), listed)
        assertEquals(listed.toSet(), VideoHistoryLabelTable.senko)
        for (label in listed) assertTrue("$label has a display string", json.getJSONObject("labels").has(label))
        assertEquals("Senko edit", VideoHistoryLabels.display(com.usesenko.app.videos.ask.VideosAsk.EDIT_LABEL))
        val f = make()
        f.engine.snapshot = snapshot(listOf("Add Edit", "Senko Edit"), listOf("Senko Edit"), "Senko")
        val rows = f.history.rows("Opened")
        assertEquals(listOf("Opened", "Split", "Senko edit", "Senko edit"), rows.map { it.label })
        assertEquals(listOf(false, false, true, true), rows.map { it.senko })
    }

    /** ⋯ › History shows in the phone layouts; a wide window has History in its inspector. */
    @Test fun historyMenuOutsideWideOnly() {
        assertEquals(listOf(VideosLayoutMode.COMPACT, VideosLayoutMode.LANDSCAPE, VideosLayoutMode.TABLETOP),
            VideosLayoutMode.entries.filter { VideosChrome.showsHistoryMenu(it) })
    }

    // Jump

    /** The editor as History, the titles and the preview see it. Engine commands are recorded and land at once (a text
     *  edit is a new step: the redo steps go, as FilmCraft drops them); every host call goes into [events] in order. */
    private class Engine : VideoPreviewHost, VideoTitleHost, VideoHistoryHost {
        val events = mutableListOf<String>()
        val steps = mutableListOf<Pair<String, JSONObject>>()
        var playing = false
        var playingFrame = 40L
        var recording = false
        var clipPending = false
        override var open = true
        override var busy = false
        override var snapshot: JSONObject = snapshot(listOf("Add Edit", "Apply Cross Dissolve"), listOf("Razor"), "Senko")
        override val isPlaying get() = playing
        override val sampling = false
        override val ticksPerFrame = 254_016_000_000L / 24
        override val nominalFps = 24L
        override val frameSize = 1280.0 to 720.0
        override suspend fun overlays(time: Long): String = JSONObject().put("revision", snapshot.opt("revision")).put("time", time)
            .put("frame", JSONArray(listOf(1280, 720))).put("items", JSONArray()).toString()
        override fun runSteps(steps: List<Pair<String, JSONObject>>) { steps.forEach { run(it.first, it.second, null) } }
        override fun togglePlay() { playing = !playing }
        override fun run(id: String, params: JSONObject, onSuccess: (() -> Unit)?) {
            check(!busy) { "a command ran while the model was busy: $id" }
            steps += id to params; events += id
            if (id == "graphics.setText") {
                val history = snapshot.getJSONObject("history")
                val past = history.getJSONArray("past").let { a -> (0 until a.length()).map { a.getString(it) } }
                snapshot = snapshot(past + "Edit Text", emptyList(), params.getString("text"))
            }
            onSuccess?.invoke()
        }
        override fun runAll(steps: List<Pair<String, JSONObject>>) { steps.forEach { run(it.first, it.second, null) } }

        // VideoHistoryHost
        override val locked get() = !open || busy || recording || clipPending
        override fun cancelPreviewGesture() { events += "cancelGesture" }
        override fun stopPlayback(): Long? { events += "stopPlayback"; return if (playing) playingFrame.also { playing = false } else null }
        override fun restorePlayhead(frame: Long) { events += "restorePlayhead:$frame" }
        override fun afterSettling(action: () -> Unit) = titles.afterSettling(action)
        override fun runJump(steps: List<Pair<String, JSONObject>>) { steps.forEach { (id, params) -> this.steps += id to params; events += id } }
        lateinit var titles: VideoTitleModel

        fun ids() = steps.map { it.first }
    }

    private companion object {
        val target = VideoTitleTarget(7, 0)

        /** The fixture's title clip (its text layer is effect 2), the project's effect list and History. */
        fun snapshot(past: List<String>, redo: List<String>, text: String): JSONObject = JSONObject().put("revision", past.size + 1)
            .put("history", JSONObject().put("past", JSONArray(past)).put("redo", JSONArray(redo)))
            .put("effects", JSONArray().put(JSONObject().put("id", "cross_dissolve").put("name", "Cross Dissolve")))
            .put("sequence", JSONObject().put("playhead", 0).put("durationFrames", 144).put("selection", JSONArray(listOf(7)))
                .put("settings", JSONObject().put("width", 1280).put("height", 720).put("frame_rate", JSONObject().put("num", 24).put("den", 1)))
                .put("video", JSONArray().put(JSONObject().put("items", JSONArray().put(JSONObject().put("clip", 7).put("durationFrames", 48)
                    .put("effects", JSONArray().put(JSONObject().put("effect", "motion")).put(JSONObject().put("effect", "opacity"))
                        .put(JSONObject().put("effect", "graphic_text").put("params", JSONObject()
                            .put("text", JSONObject().put("value", text)).put("size", JSONObject().put("value", 72))))))))))
    }

    private class Fixture(val engine: Engine, val titles: VideoTitleModel, val history: VideoHistoryModel)

    private fun TestScope.make(): Fixture {
        val engine = Engine()
        val preview = VideoPreviewModel(engine, backgroundScope) { 0L }
        val titles = VideoTitleModel(engine, preview, backgroundScope)
        preview.titles = titles
        engine.titles = titles
        return Fixture(engine, titles, VideoHistoryModel(engine))
    }

    private fun TestScope.wait(millis: Long) { advanceTimeBy(millis); runCurrent() }

    /** A title being typed is written first (a step of its own, as Undo treats it), after the preview gesture is dropped
     *  and playback stopped; then the jump goes out, and the debounce sends nothing more. */
    @Test fun jumpSettlesTypingFirst() = runTest {
        val f = make()
        f.titles.begin(target, "Senko", inline = true)
        f.titles.type("Hello")
        f.history.jump(0)
        assertEquals(listOf("cancelGesture", "stopPlayback", "graphics.setText", VideoHistoryModel.JUMP_OP), f.engine.events)
        assertEquals("Hello", f.engine.steps.first().second.getString("text"))
        assertEquals(0, f.engine.steps.last().second.getInt("index"))
        assertNull("the session ended", f.titles.editing)
        wait(VideoTitleModel.DEBOUNCE_MILLIS + 200)
        assertEquals(listOf("graphics.setText", VideoHistoryModel.JUMP_OP), f.engine.ids())
    }

    /** While playing: playback stops (the frame it reached is kept) and the jump carries `playhead.set` to that frame
     *  before `historyJump`, as one piece of work. */
    @Test fun jumpWhilePlayingSetsThePlayheadFirst() = runTest {
        val f = make()
        f.engine.playing = true
        f.history.jump(1)
        assertFalse("playback stopped", f.engine.playing)
        assertEquals(listOf("cancelGesture", "stopPlayback", "playhead.set", VideoHistoryModel.JUMP_OP), f.engine.events)
        assertEquals(40L, f.engine.steps[0].second.getLong("frame"))
        assertEquals(1, f.engine.steps[1].second.getInt("index"))
    }

    /** The typing's own step clears the redo rows: a jump to one is checked again once the text landed, and dropped;
     *  the playhead goes back to where playback stopped. */
    @Test fun jumpRecheckedAfterTheTextLands() = runTest {
        val f = make()
        f.engine.playing = true
        f.titles.begin(target, "Senko", inline = true)
        f.titles.type("Hello")
        f.history.jump(3)
        assertEquals(listOf("cancelGesture", "stopPlayback", "graphics.setText", "restorePlayhead:40"), f.engine.events)
    }

    /** The current row is where the project already is (a jump would only cost a revision); a row past the end is no row. */
    @Test fun jumpOnCurrentRowSendsNothing() = runTest {
        val f = make()
        f.history.jump(2)
        f.history.jump(4)
        f.history.jump(-1)
        assertTrue(f.engine.events.toString(), f.engine.events.isEmpty())
        f.history.jump(3)
        assertEquals("a redo row jumps", listOf(VideoHistoryModel.JUMP_OP), f.engine.ids())
        assertEquals(3, f.engine.steps.single().second.getInt("index"))
    }

    @Test fun jumpRefusedWhileBusy() = runTest {
        val f = make()
        val e = f.engine
        e.busy = true; f.history.jump(0); e.busy = false
        e.recording = true; f.history.jump(0); e.recording = false
        e.clipPending = true; f.history.jump(0); e.clipPending = false
        e.open = false; f.history.jump(0)
        assertTrue(e.events.toString(), e.events.isEmpty())
        assertTrue(f.history.locked)
        e.open = true
        assertFalse(f.history.locked)
        f.history.jump(0)
        assertEquals("free again: the jump goes out", listOf(VideoHistoryModel.JUMP_OP), e.ids())
    }
}
