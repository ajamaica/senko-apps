package com.usesenko.app.videos

import com.usesenko.app.R
import com.usesenko.app.decks.office.SlidesSharedCases
import com.usesenko.app.office.core.OfficeShortcuts.Modifier
import com.usesenko.app.videos.VideoKeys.Action
import com.usesenko.app.videos.VideoKeys.Outcome
import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File

/**
 * V4 Task 12: the Videos editor's hardware keyboard on Android. The table equals src/shared/videos/ui/shortcuts.json (iOS
 * twin: VideoKeyCommandsTests), every key passes while a text field has the keys, the editing keys are swallowed while
 * editing is blocked, and each key sends its one command through the key handler ([VideoKeys.dispatch]).
 */
class VideoKeysTest {
    private val json = SlidesSharedCases.read("shared/videos/ui/shortcuts.json")
    private val rows = json.getJSONArray("shortcuts").let { a -> (0 until a.length()).map { a.getJSONObject(it) } }
    private fun JSONArray.strings() = (0 until length()).map { getString(it) }
    private val primary = setOf(Modifier.PRIMARY)
    private val none = emptySet<Modifier>()

    /** The model's side of the keys, recording what each key asked for. 24 fps; one frame is 10 584 000 000 ticks. */
    private class FakeHost(
        override var open: Boolean = true,
        override var busy: Boolean = false,
        override var recording: Boolean = false,
        override var clipActionPending: Boolean = false,
        override var formOpen: Boolean = false,
        override var titleTyping: Boolean = false,
        override var canUndo: Boolean = true,
        override var canRedo: Boolean = true,
        override var selectedClip: Long? = 1L,
        override var isPlaying: Boolean = false,
        override var frame: Long = 12,
        override var nominalFps: Long = 24,
        override var marks: Pair<Long?, Long?> = null to null,
    ) : VideoKeysHost {
        override val ticksPerFrame: Long = 10_584_000_000
        override val view = VideoEditorViewState()
        val calls = mutableListOf<String>()
        override fun togglePlay() { calls += "togglePlay" }
        override fun pause() { calls += "pause" }
        override fun stepFrame(frames: Long) { calls += "playhead.step $frames" }
        override fun runEdit(id: String, params: JSONObject) { calls += "$id $params" }
        override fun undo() { calls += "edit.undo" }
        override fun redo() { calls += "edit.redo" }
    }

    private fun press(spec: String, host: FakeHost, typing: Boolean = false, repeat: Boolean = false): Outcome {
        val key = VideoKeys.Key.parse(spec)
        return VideoKeys.dispatch(key.key, key.modifiers, repeat, host, typing)
    }

    private fun file(path: String): File {
        var dir: File? = File("").absoluteFile
        while (dir != null) {
            File(dir, path).takeIf { it.exists() }?.let { return it }
            dir = dir.parentFile
        }
        throw AssertionError("$path not found above ${File("").absolutePath}")
    }

    // Table

    @Test fun shortcutTableMatchesSharedJSON() {
        assertEquals(Action.entries.size, rows.size)
        val expected = rows.map { listOf(it.getString("id"), it.getJSONArray("keys").strings().joinToString(" "),
            it.getBoolean("editing").toString(), it.getBoolean("repeats").toString(), it.getString("title")) }
        val actual = VideoKeys.ALL.map { listOf(it.action.id, it.keys.joinToString(" ") { k -> k.spec },
            it.action.editing.toString(), it.action.repeats.toString(), it.title) }
        assertEquals(expected, actual)
        assertEquals("one row per action, in the enum's order", Action.entries.toList(), VideoKeys.ALL.map { it.action })
        assertEquals(json.getJSONObject("actions").keys().asSequence().toSet(), Action.entries.map { it.id }.toSet())

        // Each helper title is a string resource whose English is the JSON's title.
        val values = listOf("strings_videos.xml").flatMap { name ->
            Regex("""<string name="([a-z0-9_]+)">(.*?)</string>""").findAll(file("src/android/app/src/main/res/values/$name").readText())
                .map { it.groupValues[1] to it.groupValues[2] }.toList()
        }.toMap()
        val names = R.string::class.java.fields.associate { it.getInt(null) to it.name }
        VideoKeys.ALL.forEach { assertEquals(it.action.id, it.title, values[names.getValue(it.titleRes)]) }

        assertEquals(Action.SPLIT, VideoKeys.match("s", none))
        assertEquals(Action.SPLIT, VideoKeys.match("b", primary))
        assertEquals(Action.REDO, VideoKeys.match("z", primary + Modifier.SHIFT))
        assertEquals(Action.DELETE, VideoKeys.match("delete", none))
        assertEquals(Action.DELETE, VideoKeys.match("backspace", none))
        assertEquals(Action.CLEAR_IN_OUT, VideoKeys.match("x", setOf(Modifier.ALT)))
        assertEquals(Action.PLAY_PAUSE, VideoKeys.match("space", none))
        assertNull(VideoKeys.match("x", none))
        assertNull(VideoKeys.match("s", primary))
        // Ctrl and the + key (or Ctrl+Shift+=, "Ctrl +" on a US layout) zoom in, as iOS reads ⌘+.
        assertEquals("=" to primary, VideoKeys.normalize("+", primary + Modifier.SHIFT))
        assertEquals("=" to primary, VideoKeys.normalize("=", primary + Modifier.SHIFT))
        assertEquals("s" to none, VideoKeys.normalize("s", none))
        assertEquals(Outcome.RUN, press("primary+shift+=", FakeHost()))

        // The helper lists each action's first key and every Ctrl chord (so S and Ctrl+B for Split); a key code for each.
        val listed = VideoKeys.ALL.flatMap { item -> item.keys.filterIndexed { index, key -> !VideoKeys.isHidden(key, index) }.map { item.action to it.spec } }
        assertTrue((Action.SPLIT to "primary+b") in listed)
        assertTrue((Action.SPLIT to "s") in listed)
        assertTrue("⌦ is a hidden alternate", (Action.DELETE to "delete") !in listed)
        VideoKeys.ALL.flatMap { it.keys }.forEach { assertTrue(it.spec, VideoKeys.keyCode(it.key) != null) }

        // docs/design/videos-ios/shortcuts.md lists every id, and describes this file.
        val doc = file("docs/design/videos-ios/shortcuts.md").readText()
        Action.entries.forEach { assertTrue("shortcuts.md lists ${it.id}", doc.contains("`${it.id}`")) }
        assertTrue("shortcuts.md has the Android section", doc.contains("VideoKeys.kt") && !doc.contains("To be filled in by Task 12"))
    }

    // Outcome

    @Test fun shortcutPassesWhileTyping() {
        for (action in Action.entries) for (blocked in listOf(false, true)) {
            assertEquals(action.id, Outcome.PASS, VideoKeys.outcome(action, typing = true, editingBlocked = blocked, canUndo = true, canRedo = true, hasSelection = true))
        }
        // Through the handler: a focused field (typing) or a title being typed takes every key; nothing reaches the model.
        for (item in VideoKeys.ALL) for (key in item.keys) {
            val host = FakeHost()
            assertEquals(key.spec, Outcome.PASS, press(key.spec, host, typing = true))
            val titled = FakeHost(titleTyping = true)
            assertEquals(key.spec, Outcome.PASS, press(key.spec, titled))
            assertTrue(key.spec, host.calls.isEmpty() && titled.calls.isEmpty())
            assertEquals(1.0, host.view.timelineZoom, 0.0)
        }
        // A closed editor takes nothing.
        assertEquals(Outcome.PASS, press("space", FakeHost(open = false)))
    }

    @Test fun editingSwallowedWhileFormOpen() {
        for (action in Action.entries) {
            assertEquals(action.id, if (action.editing) Outcome.SWALLOW else Outcome.RUN,
                VideoKeys.outcome(action, typing = false, editingBlocked = true, canUndo = true, canRedo = true, hasSelection = true))
        }
        assertEquals(Outcome.SWALLOW, VideoKeys.outcome(Action.UNDO, typing = false, editingBlocked = false, canUndo = false, canRedo = true, hasSelection = true))
        assertEquals(Outcome.SWALLOW, VideoKeys.outcome(Action.REDO, typing = false, editingBlocked = false, canUndo = true, canRedo = false, hasSelection = true))

        // The host: a form (or Editing tools) open blocks the editing keys; playback, steps, zoom and Undo still run.
        val form = FakeHost(formOpen = true)
        for (spec in listOf("s", "primary+b", "i", "o", "alt+x", "backspace", "delete")) assertEquals(spec, Outcome.SWALLOW, press(spec, form))
        assertTrue(form.calls.isEmpty())
        assertEquals(Outcome.RUN, press("space", form))
        assertEquals(Outcome.RUN, press("primary+z", form))
        assertEquals(listOf("togglePlay", "edit.undo"), form.calls)
        // Busy, recording or a clip action on its way: the same; busy and recording also turn Undo and Redo off (swallowed).
        for (host in listOf(FakeHost(busy = true), FakeHost(recording = true), FakeHost(clipActionPending = true))) {
            assertEquals(Outcome.SWALLOW, press("s", host))
        }
        assertEquals(Outcome.SWALLOW, press("primary+z", FakeHost(busy = true)))
        assertEquals(Outcome.SWALLOW, press("primary+shift+z", FakeHost(recording = true)))
        assertEquals(Outcome.RUN, press("primary+z", FakeHost(clipActionPending = true)))
        assertEquals(Outcome.SWALLOW, press("primary+z", FakeHost(canUndo = false)))
    }

    @Test fun deleteWithoutSelectionPasses() {
        assertEquals(Outcome.PASS, VideoKeys.outcome(Action.DELETE, typing = false, editingBlocked = false, canUndo = true, canRedo = true, hasSelection = false))
        val host = FakeHost(selectedClip = null)
        assertEquals(Outcome.PASS, press("backspace", host))
        assertEquals(Outcome.PASS, press("delete", host))
        // Split and Alt+X with nothing to act on are taken (never passed on) and send nothing.
        assertEquals(Outcome.RUN, press("s", host))
        assertEquals(Outcome.RUN, press("alt+x", host))
        assertTrue(host.calls.isEmpty())
        val selected = FakeHost(selectedClip = 7)
        assertEquals(Outcome.RUN, press("backspace", selected))
        assertEquals(listOf("edit.clear {\"clips\":[7]}"), selected.calls)
    }

    @Test fun secondStepUsesSequenceFps() {
        assertEquals(-25L, VideoKeys.stepFrames(Action.SECOND_BACK, 25))
        assertEquals(25L, VideoKeys.stepFrames(Action.SECOND_FORWARD, 25))
        assertEquals(1L, VideoKeys.stepFrames(Action.SECOND_FORWARD, 0))
        assertEquals(-1L, VideoKeys.stepFrames(Action.FRAME_BACK, 25))
        assertEquals(-1L, VideoKeys.stepFrames(Action.STEP_BACK_J, 25))
        assertEquals(1L, VideoKeys.stepFrames(Action.FRAME_FORWARD, 25))
        assertNull(VideoKeys.stepFrames(Action.SPLIT, 25))
        val host = FakeHost(nominalFps = 30)
        press("shift+left", host); press("shift+right", host)
        assertEquals(listOf("playhead.step -30", "playhead.step 30"), host.calls)
    }

    /** Every key of the table, through the handler on a fresh host: what it sends (iOS testEveryKeyCommandDispatches). */
    @Test fun everyShortcutDispatches() {
        val tpf = 10_584_000_000L
        val covered = mutableSetOf<Action>()
        for (item in VideoKeys.ALL) for (key in item.keys) {
            val host = FakeHost(frame = 60, marks = 24L to null)
            host.view.timelineLeadingFrame = 40
            assertEquals(key.spec, Outcome.RUN, press(key.spec, host))
            val mark = "{\"time\":${60 * tpf},\"target\":\"program\"}"
            val expected: List<String> = when (item.action) {
                Action.PLAY_PAUSE -> listOf("togglePlay")
                Action.PAUSE -> listOf("pause")
                Action.PLAY -> listOf("togglePlay")
                Action.STEP_BACK_J, Action.FRAME_BACK -> listOf("playhead.step -1")
                Action.FRAME_FORWARD -> listOf("playhead.step 1")
                Action.SECOND_BACK -> listOf("playhead.step -24")
                Action.SECOND_FORWARD -> listOf("playhead.step 24")
                Action.SPLIT -> listOf("sequence.addEdit {}")
                Action.MARK_IN -> listOf("markers.markIn $mark")
                Action.MARK_OUT -> listOf("markers.markOut $mark")
                Action.CLEAR_IN_OUT -> listOf("markers.clearInOut {\"target\":\"program\"}")
                Action.UNDO -> listOf("edit.undo")
                Action.REDO -> listOf("edit.redo")
                Action.DELETE -> listOf("edit.clear {\"clips\":[1]}")
                Action.ZOOM_IN, Action.ZOOM_OUT, Action.ZOOM_FIT -> emptyList()
            }
            assertEquals(key.spec, expected, host.calls)
            val zoom = when (item.action) { Action.ZOOM_IN -> 2.0; Action.ZOOM_OUT -> 0.5; else -> 1.0 }
            assertEquals(key.spec, zoom, host.view.timelineZoom, 0.0)
            if (item.action in setOf(Action.ZOOM_IN, Action.ZOOM_OUT, Action.ZOOM_FIT)) assertEquals(key.spec, 1, host.view.timelineScrollRequest)
            covered += item.action
        }
        assertEquals("every action has a key that dispatches", Action.entries.toSet(), covered)
    }

    /** Meta is the system's (ImagesKeys' rule): any chord with Meta held passes, even over a table key, and runs nothing. */
    @Test fun metaChordsPass() {
        for (spec in listOf("z", "b", "shift+z", "space", "primary+z", "s")) {
            val host = FakeHost()
            val key = VideoKeys.Key.parse(spec)
            assertEquals("Meta+$spec", Outcome.PASS, VideoKeys.dispatch(key.key, key.modifiers, repeat = false, host = host, typing = false, meta = true))
            assertTrue("Meta+$spec", host.calls.isEmpty())
            assertEquals(1.0, host.view.timelineZoom, 0.0)
        }
    }

    @Test fun playAndPauseFollowPlayback() {
        val playing = FakeHost(isPlaying = true)
        press("l", playing)
        assertTrue("L leaves playback alone", playing.calls.isEmpty())
        press("k", playing); press("j", playing)
        assertEquals("K pauses; J pauses, then steps back (the step stops playback)", listOf("pause", "playhead.step -1"), playing.calls)
    }

    @Test fun heldKeyRepeatsOnlyForRepeatingActions() {
        for (item in VideoKeys.ALL) {
            val host = FakeHost()
            val outcome = press(item.keys.first().spec, host, repeat = true)
            if (item.action.repeats) assertEquals(item.action.id, Outcome.RUN, outcome)
            else {
                assertEquals(item.action.id, Outcome.SWALLOW, outcome)
                assertTrue(item.action.id, host.calls.isEmpty())
            }
        }
    }

    @Test fun marksSendProgramTimes() {
        val host = FakeHost(frame = 12)
        press("i", host); press("o", host); press("alt+x", host)
        val mark = "{\"time\":${12 * 10_584_000_000L},\"target\":\"program\"}"
        assertEquals("nothing marked: nothing to clear", listOf("markers.markIn $mark", "markers.markOut $mark"), host.calls)
        val marked = FakeHost(marks = null to 30L)
        press("alt+x", marked)
        assertEquals(listOf("markers.clearInOut {\"target\":\"program\"}"), marked.calls)
        // The snapshot's ticks as frames (null: unmarked).
        val snapshot = JSONObject().put("inPoint", 24 * 10_584_000_000L).put("outPoint", JSONObject.NULL)
        assertEquals(24L to null, VideoKeys.marks(snapshot, 10_584_000_000L))
        assertEquals(null to null, VideoKeys.marks(JSONObject(), 10_584_000_000L))
    }

    @Test fun zoomKeysKeepThePlayhead() {
        val host = FakeHost(frame = 60)
        host.view.timelineLeadingFrame = 40
        press("primary+=", host)
        assertEquals(2.0, host.view.timelineZoom, 0.0)
        assertEquals("60 − (60 − 40) × 1 / 2", 50L, host.view.timelineLeadingFrame)
        assertEquals("the timeline scrolls to the new leading frame", 1, host.view.timelineScrollRequest)
        press("primary+-", host)
        assertEquals(1.0, host.view.timelineZoom, 0.0)
        press("primary+=", host); press("primary+=", host)
        assertEquals(4.0, host.view.timelineZoom, 0.0)
        press("primary+0", host)
        assertEquals(1.0, host.view.timelineZoom, 0.0)
        repeat(8) { press("primary+=", host) }
        assertEquals("clamped", 16.0, host.view.timelineZoom, 0.0)
        assertTrue("zoom is view state", host.calls.isEmpty())
    }
}
