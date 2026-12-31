package com.usesenko.app.videos

import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.util.UUID

/**
 * The wide inspector's rules (V4, Android): its tabs, what stays a sheet, what Properties shows, the tab on entering wide,
 * the wide tool column and the wide top row. iOS twins in VideosChromeTests.swift (testInspectorTabs,
 * testWideKeepsOnlyShareAsSheet, testPropertiesContentOrder, testTabOnEnteringWide, testWideTopRowHeight).
 */
class VideoInspectorRulesTest {
    @Test fun inspectorTabs() {
        assertEquals(listOf(VideoInspectorTab.MEDIA, VideoInspectorTab.PROPERTIES, VideoInspectorTab.HISTORY), VideoInspectorTab.entries)
        assertEquals(listOf("videos.inspector.tab.media", "videos.inspector.tab.properties", "videos.inspector.tab.history"),
            VideoInspectorTab.entries.map { VideoInspectorRules.tag(it) })
    }

    @Test fun wideKeepsOnlyShareAsSheet() {
        for (host in listOf(VideoInspectorRules.Host.TOOLS, VideoInspectorRules.Host.HISTORY, VideoInspectorRules.Host.COMMAND, VideoInspectorRules.Host.PANEL)) {
            assertFalse("$host", VideoInspectorRules.isSheet(host, VideosLayoutMode.WIDE))
            for (mode in listOf(VideosLayoutMode.COMPACT, VideosLayoutMode.LANDSCAPE, VideosLayoutMode.TABLETOP)) assertTrue("$host $mode", VideoInspectorRules.isSheet(host, mode))
        }
        for (mode in VideosLayoutMode.entries) assertTrue(VideoInspectorRules.isSheet(VideoInspectorRules.Host.SHARE, mode))
    }

    @Test fun propertiesContentOrder() {
        assertEquals(VideoInspectorRules.Properties.COMMAND, VideoInspectorRules.properties(command = true, tools = true, clip = true))
        assertEquals(VideoInspectorRules.Properties.TOOLS, VideoInspectorRules.properties(command = false, tools = true, clip = true))
        assertEquals(VideoInspectorRules.Properties.CLIP, VideoInspectorRules.properties(command = false, tools = false, clip = true))
        assertEquals(VideoInspectorRules.Properties.PROJECT, VideoInspectorRules.properties(command = false, tools = false, clip = false))
    }

    @Test fun tabOnEnteringWide() {
        val r = VideoInspectorRules
        assertEquals(VideoInspectorTab.HISTORY, r.tabEnteringWide(VideoInspectorTab.MEDIA, history = true, form = false, panel = null))
        assertEquals(VideoInspectorTab.PROPERTIES, r.tabEnteringWide(VideoInspectorTab.MEDIA, history = false, form = true, panel = null))
        assertEquals(VideoInspectorTab.MEDIA, r.tabEnteringWide(VideoInspectorTab.HISTORY, history = false, form = false, panel = "media"))
        assertEquals(VideoInspectorTab.PROPERTIES, r.tabEnteringWide(VideoInspectorTab.MEDIA, history = false, form = false, panel = "clip"))
        assertEquals(VideoInspectorTab.MEDIA, r.tab("media"))
        assertEquals(VideoInspectorTab.PROPERTIES, r.tab("clip"))
        assertEquals(VideoInspectorTab.HISTORY, r.tabEnteringWide(VideoInspectorTab.HISTORY, history = false, form = false, panel = null))
    }

    /** Wide's tool column has no Media tool (the inspector's Media tab is it); the other arrangements keep all six. */
    @Test fun wideToolColumnHasNoMedia() {
        assertEquals(listOf("clip", "split", "effects", "audio", "tools"), VideoInspectorRules.toolIds(VideosLayoutMode.WIDE))
        for (mode in listOf(VideosLayoutMode.COMPACT, VideosLayoutMode.LANDSCAPE, VideosLayoutMode.TABLETOP))
            assertEquals(listOf("media", "clip", "split", "effects", "audio", "tools"), VideoInspectorRules.toolIds(mode))
    }

    /** At least half the workspace, so the inspector has room for a form beside a narrow monitor column; a large monitor
     *  sets it. The inspector never runs off a window narrower than its 320 (the debug seam on a phone). */
    @Test fun wideTopRowHeight() {
        assertEquals(394f, VideosLayout.wideTopRowHeight(monitor = 346f, height = 760f), 0.001f)
        assertEquals(300f, VideosLayout.wideTopRowHeight(monitor = 120f, height = 600f), 0.001f)
        assertEquals(320f, VideosLayout.wideInspectorWidth(852f), 0.001f)
        assertEquals(411f - 60f - 48f, VideosLayout.wideInspectorWidth(411f), 0.001f)
    }

    // Videos pro polish, task 9 (iOS twin VideoInspectorRulesTests.swift): Properties with nothing selected shows the
    // project, a new project opens on Media, the clip header's place line, and the Clip list's inline Volume and Speed.

    /** Properties: the open form, then the tools, then the clip, else the project's summary (never an empty message). */
    @Test fun propertiesIsProjectWhenNothingSelected() {
        val r = VideoInspectorRules
        assertEquals(VideoInspectorRules.Properties.PROJECT, r.properties(command = false, tools = false, clip = false))
        assertEquals(VideoInspectorRules.Properties.CLIP, r.properties(command = false, tools = false, clip = true))
        assertEquals(VideoInspectorRules.Properties.TOOLS, r.properties(command = false, tools = true, clip = false))
        assertEquals(VideoInspectorRules.Properties.COMMAND, r.properties(command = true, tools = false, clip = false))
    }

    /** A project with no clips, and nothing saved for it, opens on Media; one with clips on Properties. */
    @Test fun initialTabIsMediaForEmptyProject() {
        assertEquals(VideoInspectorTab.MEDIA, VideoInspectorRules.initialTab(hasClips = false, saved = null))
        assertEquals(VideoInspectorTab.PROPERTIES, VideoInspectorRules.initialTab(hasClips = true, saved = null))
    }

    /** A tab saved for the open project wins, clips or not. */
    @Test fun initialTabKeepsSavedTab() {
        for (tab in VideoInspectorTab.entries) {
            assertEquals(tab, VideoInspectorRules.initialTab(hasClips = false, saved = tab))
            assertEquals(tab, VideoInspectorRules.initialTab(hasClips = true, saved = tab))
        }
    }

    /** Entering wide still follows what is up (History, a form, a panel), else keeps the tab, whatever the open chose. */
    @Test fun tabEnteringWideUnchangedByInitialTabRule() {
        val r = VideoInspectorRules
        val opened = r.initialTab(hasClips = false, saved = null)
        assertEquals(VideoInspectorTab.HISTORY, r.tabEnteringWide(opened, history = true, form = false, panel = null))
        assertEquals(VideoInspectorTab.PROPERTIES, r.tabEnteringWide(opened, history = false, form = true, panel = null))
        assertEquals(VideoInspectorTab.PROPERTIES, r.tabEnteringWide(opened, history = false, form = false, panel = "clip"))
        assertEquals(VideoInspectorTab.MEDIA, r.tabEnteringWide(VideoInspectorTab.PROPERTIES, history = false, form = false, panel = "media"))
        assertEquals(VideoInspectorTab.MEDIA, r.tabEnteringWide(opened, history = false, form = false, panel = null))
        assertEquals(VideoInspectorTab.HISTORY, r.tabEnteringWide(VideoInspectorTab.HISTORY, history = false, form = false, panel = null))
    }

    /** The model's memory (VideosModel: armed when a project opens, applied on its first refresh): applied once per open,
     *  so a fold, unfold, rotation or a later refresh never moves the tab; the automatic tab is not saved as a choice; the
     *  tab a person picks is remembered for that project for the session. */
    @Test fun initialTabAppliedOncePerOpen() {
        val memory = VideoInspectorTabMemory()
        var tab = VideoInspectorTab.PROPERTIES
        /** The model's setter: every assignment but the automatic one is a choice. */
        fun choose(project: UUID?, next: VideoInspectorTab) { tab = next; memory.chose(project, next) }
        val empty = UUID.randomUUID(); val full = UUID.randomUUID()
        memory.opened()
        assertTrue(memory.apply(empty, hasClips = false) { tab = it })
        assertEquals("an empty project opens on Media", VideoInspectorTab.MEDIA, tab)
        assertFalse("applied once: a later refresh, fold or rotation changes nothing", memory.apply(empty, hasClips = true) { tab = it })
        choose(empty, VideoInspectorTab.HISTORY)
        memory.closed()
        assertFalse("closed: nothing pending", memory.apply(empty, hasClips = false) { tab = it })
        memory.opened()
        memory.apply(full, hasClips = true) { tab = it }
        assertEquals("a project with clips opens on Properties", VideoInspectorTab.PROPERTIES, tab)
        memory.closed(); memory.opened()
        memory.apply(empty, hasClips = false) { tab = it }
        assertEquals("the tab picked for that project comes back", VideoInspectorTab.HISTORY, tab)
        // The automatic choice is not saved: a project that opened on Media and was left there opens by the rule again.
        val other = UUID.randomUUID()
        memory.closed(); memory.opened()
        memory.apply(other, hasClips = false) { next -> tab = next; memory.chose(other, next) }
        memory.closed(); memory.opened()
        memory.apply(other, hasClips = true) { tab = it }
        assertEquals("nothing was saved for it: it has clips now, so Properties", VideoInspectorTab.PROPERTIES, tab)
    }

    /** The header's place line: track, then the clip's in and out on the sequence (left to right in every language). */
    @Test fun clipHeaderPlace() {
        val sequence = sequence(listOf(clip(1, start = 168, duration = 228)), emptyList())
        val clip = sequence.getJSONArray("video").getJSONObject(0).getJSONArray("items").getJSONObject(0)
        assertEquals("V1 · 00:07:00 – 00:16:12", VideoClipQuick.place(clip, sequence))
        val audio = sequence(emptyList(), listOf(clip(2, start = 0, duration = 48)))
        assertEquals("A1 · 00:00:00 – 00:02:00", VideoClipQuick.place(audio.getJSONArray("audio").getJSONObject(0).getJSONArray("items").getJSONObject(0), audio))
    }

    /** Volume: the clip's own gain (an audio clip) or its linked audio's; none for a clip without sound. A release writes
     *  one `clip.audioGain` set (one History step). */
    @Test fun clipVolumeReadsAndWritesOneGain() {
        val linked = fixture(linkedAudio = true)
        assertEquals(-6.0, VideoClipQuick.volume(linked, selected(linked))!!, 0.0)
        // The video clip's write names its linked sound (clip 2) itself: the engine follows a link only while Linked
        // Selection is on (FilmCraft commands.rs with_links), and gain lands on audio-track clips only.
        val step = VideoClipQuick.volumeStep(linked, -3.0, 1)!!
        assertEquals("clip.audioGain", step.first)
        assertEquals(JSONObject().put("clips", JSONArray().put(2L)).put("mode", "set").put("db", -3.0).toString(), step.second.toString())
        // The audio clip itself (selected on A1): its own gain, its own id.
        val audio = linked.getJSONArray("audio").getJSONObject(0).getJSONArray("items").getJSONObject(0)
        assertEquals(-6.0, VideoClipQuick.volume(linked, audio)!!, 0.0)
        assertEquals(JSONArray().put(2L).toString(), VideoClipQuick.volumeStep(linked, -1.0, 2)!!.second.getJSONArray("clips").toString())
        val silent = fixture(linkedAudio = false)
        assertNull("a clip with no sound has no volume", VideoClipQuick.volume(silent, selected(silent)))
        assertNull(VideoClipQuick.volume(silent, null))
        assertNull("a clip with no sound takes no write", VideoClipQuick.volumeStep(silent, -3.0, 1))
    }

    /** The Audio gain form with exactly one clip selected targets that clip's sound, as the Volume slider writes it (a
     *  video clip's linked audio, an audio clip itself): with Linked Selection off the selected video alone changed
     *  nothing. Several selected, or a clip with no sound, keep the form's selected clip. iOS twin:
     *  testAudioGainFormTargetsTheLinkedSound. */
    @Test fun audioGainFormTargetsTheLinkedSound() {
        val linked = fixture(linkedAudio = true)
        assertEquals("the video's linked sound", listOf(2L), VideoClipQuick.audioGainFormClips(linked))
        linked.put("selection", JSONArray().put(2L))
        assertEquals("an audio clip itself", listOf(2L), VideoClipQuick.audioGainFormClips(linked))
        val two = fixture(linkedAudio = true, secondAudio = true)
        assertEquals("both linked audio clips", listOf(2L, 4L), VideoClipQuick.audioGainFormClips(two))
        assertNull("no sound: the form keeps the selected clip", VideoClipQuick.audioGainFormClips(fixture(linkedAudio = false)))
        val several = fixture(linkedAudio = true, second = true).put("selection", JSONArray().put(1L).put(3L))
        assertNull("several selected: as before", VideoClipQuick.audioGainFormClips(several))
        assertNull("nothing selected", VideoClipQuick.audioGainFormClips(fixture(linkedAudio = true).put("selection", JSONArray())))
    }

    /** Speed: the clip's speed in percent (a reversed clip's too); a release writes one `clip.speedDuration` that keeps the
     *  clip's direction (the engine's `reverse` defaults to forward). */
    @Test fun clipSpeedReadsAndWritesOneSpeed() {
        val sequence = fixture(linkedAudio = false, speed = -0.5, reverse = true)
        assertEquals(50.0, VideoClipQuick.speedPercent(selected(sequence))!!, 0.0)
        assertEquals(100.0, VideoClipQuick.speedPercent(JSONObject().put("clip", 1))!!, 0.0)
        assertNull(VideoClipQuick.speedPercent(null))
        val step = VideoClipQuick.speedStep(sequence, 150.0, 1)!!
        assertEquals("clip.speedDuration", step.first)
        assertEquals(JSONObject().put("clips", JSONArray().put(1L)).put("speed", 150.0).put("reverse", true).toString(), step.second.toString())
    }

    /** A release writes to the clip its drag started on, with that clip's direction, even when the selection moved to
     *  another clip mid-drag (the slider then shows the clip now selected); a clip that is gone by then takes no write. */
    @Test fun sliderReleaseWritesToTheDragsClip() {
        val sequence = fixture(linkedAudio = true, speed = 0.5, reverse = true, second = true)
        val writes = mutableListOf<Pair<String, JSONObject>>()
        fun write(step: Pair<String, JSONObject>?) = VideoClipQuick.write(refused = false, step = step, run = { id, params -> writes += id to params }, settled = {})
        val speed = VideoClipSliderState(50.0)
        speed.dragStarted(1)
        speed.moved(150.0)
        sequence.put("selection", JSONArray().put(3L)) // the selection moved mid-drag
        speed.commit(150.0, selected = 3) { value, clip -> write(VideoClipQuick.speedStep(sequence, value, clip)) }
        speed.dragEnded(selected = 3, project = 100.0)
        assertEquals("clip 1's speed, clip 1's direction", listOf("clip.speedDuration" to JSONObject().put("clips", JSONArray().put(1L)).put("speed", 150.0).put("reverse", true).toString()),
            writes.map { it.first to it.second.toString() })
        assertEquals("the slider shows the clip now selected", 100.0, speed.shown, 0.0)
        assertNull(speed.dragClip)
        // A drag that ends on the clip it started on keeps its value until the work settles.
        val volume = VideoClipSliderState(-6.0)
        volume.dragStarted(1); volume.moved(-3.0)
        volume.commit(-3.0, selected = 1) { value, clip -> write(VideoClipQuick.volumeStep(sequence, value, clip)) }
        volume.dragEnded(selected = 1, project = -6.0)
        assertEquals(-3.0, volume.shown, 0.0)
        assertEquals("clip.audioGain", writes.last().first)
        assertEquals("clip 1's linked sound", JSONArray().put(2L).toString(), writes.last().second.getJSONArray("clips").toString())
        // A typed value (no drag) goes to the selection.
        volume.commit(-9.0, selected = 3) { _, clip -> assertEquals(3L, clip) }
        // Gone: no write.
        writes.clear()
        write(VideoClipQuick.speedStep(sequence, 150.0, 42))
        write(VideoClipQuick.volumeStep(sequence, -3.0, 42))
        assertTrue("a clip that is gone takes no write", writes.isEmpty())
    }

    /** After every write that finishes, fails or is refused, the slider shows the project's value again; mid-drag it
     *  never jumps. A refused or impossible write runs nothing and still counts as settled work. */
    @Test fun sliderShowsTheProjectAfterEveryWrite() {
        val slider = VideoClipSliderState(100.0)
        slider.dragStarted(1); slider.moved(250.0)
        slider.project(100.0)
        assertEquals("mid-drag: the thumb stays under the finger", 250.0, slider.shown, 0.0)
        slider.commit(250.0, selected = 1) { _, _ -> }
        slider.dragEnded(selected = 1, project = 100.0)
        assertEquals(250.0, slider.shown, 0.0)
        // The write settles (landed, failed or refused): the project's value shows, whether or not it changed.
        slider.project(100.0)
        assertEquals(100.0, slider.shown, 0.0)
        var runs = 0; var settles = 0
        val step = "clip.speedDuration" to JSONObject()
        VideoClipQuick.write(refused = true, step = step, run = { _, _ -> runs++ }, settled = { settles++ })
        assertEquals("refused: nothing runs", 0, runs); assertEquals("and it settles", 1, settles)
        VideoClipQuick.write(refused = false, step = null, run = { _, _ -> runs++ }, settled = { settles++ })
        assertEquals("gone clip: nothing runs", 0, runs); assertEquals(2, settles)
        VideoClipQuick.write(refused = false, step = step, run = { _, _ -> runs++ }, settled = { settles++ })
        assertEquals("one write, one History step", 1, runs)
        assertEquals("the work's own finish settles it", 2, settles)
    }

    /** A drag whose finish never arrives (a cancelled gesture) does not keep its clip: once no finger is down, a selection
     *  that moves clears it and the project's value shows; the slider turning off clears it at once; a new press starts
     *  clean. A finger still down keeps it (the selection moving mid-drag is the release rule's case). */
    @Test fun staleDragIsCleared() {
        val slider = VideoClipSliderState(100.0)
        slider.pointer(down = true); slider.dragStarted(1); slider.moved(200.0)
        slider.settle(selected = 3, enabled = true, project = 100.0)
        assertEquals("finger down: the drag keeps its clip", 1L, slider.dragClip)
        slider.pointer(down = false) // lifted, but no finish came
        slider.settle(selected = 1, enabled = true, project = 100.0)
        assertEquals("same clip, still enabled: nothing to clear yet", 1L, slider.dragClip)
        slider.settle(selected = 3, enabled = true, project = 50.0)
        assertNull("the selection moved with no finger down", slider.dragClip)
        assertEquals(50.0, slider.shown, 0.0)
        // Disabled clears even with a finger down.
        slider.pointer(down = true); slider.dragStarted(3); slider.moved(300.0)
        slider.settle(selected = 3, enabled = false, project = 50.0)
        assertNull(slider.dragClip); assertEquals(50.0, slider.shown, 0.0)
        // A new press after a lost finish starts clean: its drag records the clip it starts on.
        slider.pointer(down = false)
        slider.pointer(down = true); slider.dragStarted(1); slider.pointer(down = false)
        slider.pointer(down = true)
        assertNull("the press dropped the stale clip", slider.dragClip)
        slider.dragStarted(3)
        assertEquals(3L, slider.dragClip)
        // A normal release still writes to the drag's clip and clears it.
        var target = 0L
        slider.commit(120.0, selected = 1) { _, clip -> target = clip }
        slider.pointer(down = false); slider.dragEnded(selected = 1, project = 100.0)
        assertEquals(3L, target); assertNull(slider.dragClip)
    }

    /** The sliders are off exactly while the editor refuses an edit: work running (Ask Senko holding it is work) or a
     *  voice-over recording. The Clip list's rows use the same rule. */
    @Test fun editsRefusedRule() {
        assertFalse(VideoClipQuick.refusesEdits(busy = false, recording = false))
        assertTrue(VideoClipQuick.refusesEdits(busy = true, recording = false))
        assertTrue(VideoClipQuick.refusesEdits(busy = false, recording = true))
    }

    /** Effects: the effects a person added (Add effect's choices; not built-ins such as Motion), with whether each is on. */
    @Test fun appliedEffectsListsAddedOnes() {
        val commands = JSONArray().put(JSONObject().put("id", "effects.apply").put("fields", JSONArray()
            .put(JSONObject().put("name", "effect").put("choices", JSONArray().put("tint").put("blur")))))
        val clip = JSONObject().put("effects", JSONArray()
            .put(JSONObject().put("effect", "motion"))
            .put(JSONObject().put("effect", "tint"))
            .put(JSONObject().put("effect", "blur").put("enabled", false)))
        assertEquals(listOf("tint" to true, "blur" to false), VideoClipQuick.appliedEffects(clip, commands))
        assertEquals(emptyList<Pair<String, Boolean>>(), VideoClipQuick.appliedEffects(null, commands))
    }

    /** The project's summary rows: size, frame rate and length, as the title row writes them. */
    @Test fun projectSummaryRows() {
        val sequence = sequence(listOf(clip(1, start = 0, duration = 144)), emptyList())
        assertEquals("1280 × 720", VideoProjectSummaryRules.size(sequence))
        assertEquals("24 fps", VideoProjectSummaryRules.frameRate(sequence))
        assertEquals("0:06", VideoProjectSummaryRules.length(sequence))
    }

    /** The wide tool rail is 60 wide; the monitor column gets the 20 dp back. */
    @Test fun wideToolRailWidth() {
        assertEquals(60f, VideosLayout.WIDE_TOOL_COLUMN)
        assertEquals(1180f - 60f - 320f - 48f, VideosLayout.wideMonitorColumn(1180f))
    }

    // Helpers

    private fun selected(sequence: JSONObject): JSONObject? {
        val ids = sequence.getJSONArray("selection").let { a -> (0 until a.length()).map { a.getLong(it) } }
        return (sequence.getJSONArray("video").objects() + sequence.getJSONArray("audio").objects()).flatMap { it.getJSONArray("items").objects() }
            .firstOrNull { it.getLong("clip") in ids }
    }

    /** Clip 1 on V1 (linked to audio clip 2 on A1 when [linkedAudio], gain −6; and to audio clip 4 on A2 too when
     *  [secondAudio]), clip 3 after it when [second]; clip 1 selected. */
    private fun fixture(linkedAudio: Boolean, speed: Double = 1.0, reverse: Boolean = false, second: Boolean = false, secondAudio: Boolean = false): JSONObject {
        val video = clip(1, start = 0, duration = 144).put("link", if (linkedAudio) 9 else JSONObject.NULL).put("speed", speed).put("reverse", reverse)
        val audio = clip(2, start = 0, duration = 144).put("link", 9).put("gainDb", -6.0)
        val clips = listOf(video) + if (second) listOf(clip(3, start = 144, duration = 48)) else emptyList()
        val sequence = sequence(clips, if (linkedAudio) listOf(audio) else emptyList()).put("selection", JSONArray().put(1L))
        if (secondAudio) sequence.getJSONArray("audio").put(JSONObject().put("id", 7).put("name", "Audio 2").put("transitions", JSONArray())
            .put("items", JSONArray().put(clip(4, start = 0, duration = 144).put("link", 9))))
        return sequence
    }

    private fun clip(id: Long, start: Long, duration: Long): JSONObject {
        val frame = 10_584_000_000L
        return JSONObject().put("clip", id).put("name", "Clip $id").put("start", start * frame).put("end", (start + duration) * frame)
            .put("startFrame", start).put("durationFrames", duration).put("endFrame", start + duration)
            .put("gainDb", 0.0).put("speed", 1.0).put("reverse", false)
    }

    private fun sequence(clips: List<JSONObject>, audio: List<JSONObject>): JSONObject {
        val end = (clips + audio).maxOfOrNull { it.getLong("endFrame") } ?: 0
        return JSONObject().put("playhead", 0).put("durationFrames", maxOf(end, 144)).put("selection", JSONArray())
            .put("settings", JSONObject().put("width", 1280).put("height", 720).put("frame_rate", JSONObject().put("num", 24).put("den", 1)))
            .put("video", JSONArray().put(JSONObject().put("id", 5).put("name", "Video 1").put("transitions", JSONArray()).put("items", JSONArray(clips))))
            .put("audio", JSONArray().put(JSONObject().put("id", 6).put("name", "Audio 1").put("transitions", JSONArray()).put("items", JSONArray(audio))))
    }

    /** Add effect offers a clip the effects its track takes: sound effects for a sound clip, picture effects for a picture
     *  clip. The engine adds the other kind to nothing. */
    @Test fun addEffectOffersTheClipsKind() {
        fun effect(id: String, kind: String) = JSONObject().put("id", id).put("kind", kind)
        val effects = listOf(effect("brightness", "Video"), effect("blur", "Video"), effect("reverb", "Audio"), effect("wipe", "VideoTransition"))
        val picture = JSONObject().put("clip", 1); val sound = JSONObject().put("clip", 2)
        val sequence = JSONObject().put("video", JSONArray().put(JSONObject().put("items", JSONArray().put(picture))))
            .put("audio", JSONArray().put(JSONObject().put("items", JSONArray().put(sound))))
        val allowed = setOf("brightness", "blur", "reverb")
        fun ids(clip: JSONObject?, choices: Set<String> = allowed) = VideoClipQuick.addableEffects(effects, choices, clip, sequence).map { it.optString("id") }
        assertEquals(listOf("brightness", "blur"), ids(picture))
        assertEquals(listOf("reverb"), ids(sound))
        assertEquals("no clip: every allowed effect", allowed.toList(), ids(null))
        assertEquals("a clip on no track is not narrowed", allowed.toList(), ids(JSONObject().put("clip", 9)))
        assertEquals("no list of choices: every effect of the kind", listOf("brightness", "blur"), ids(picture, emptySet()))
    }

    /** Ripple delete closes the gap on the tracks that held the clip: later clips there come earlier, with their linked
     *  partners; a title or music on another track stays. */
    @Test fun rippleDeleteClosesItsOwnTracks() {
        val frame = 10_584_000_000L
        fun clip(id: Long, start: Long, end: Long, link: Long? = null) = JSONObject().put("clip", id).put("start", start * frame).put("end", end * frame).put("link", link ?: JSONObject.NULL)
        fun lane(id: Long, vararg items: JSONObject, locked: Boolean = false) = JSONObject().put("id", id).put("locked", locked).put("items", JSONArray(items.toList()))
        fun moves(steps: List<Pair<String, JSONObject>>?): List<List<Long>> {
            val list = steps?.firstOrNull { it.first == "timeline.move" }?.second?.optJSONArray("moves") ?: JSONArray()
            return (0 until list.length()).map { list.getJSONObject(it) }.map { listOf(it.getLong("clip"), it.getLong("track"), it.getLong("time") / frame) }
        }
        // V1: A (0–120), B (120–194); V2: a title across the cut; A1: their sound; A2: music under everything.
        val sequence = JSONObject()
            .put("video", JSONArray().put(lane(1, clip(10, 0, 120, 1), clip(14, 120, 194, 2))).put(lane(2, clip(22, 19, 169))))
            .put("audio", JSONArray().put(lane(4, clip(11, 0, 120, 1), clip(15, 120, 194, 2))).put(lane(5, clip(26, 0, 194))))
        val steps = VideoClipQuick.rippleDeleteSteps(listOf(10, 11), sequence)
        assertEquals(listOf("edit.clear", "timeline.move"), steps?.map { it.first })
        assertEquals("[10,11]", steps?.first()?.second?.getJSONArray("clips").toString())
        assertEquals("the title and the music stay", listOf(listOf(14L, 1L, 0L), listOf(15L, 4L, 0L)), moves(steps))
        assertFalse("every clip that moves is listed", steps!!.last().second.getBoolean("linked"))
        // Nothing after the clip: only the delete.
        assertEquals(listOf("edit.clear"), VideoClipQuick.rippleDeleteSteps(listOf(14, 15), sequence)?.map { it.first })
        // The picture alone: its track closes, and B's sound follows B onto A's sound, which stays: not done this way.
        assertNull(VideoClipQuick.rippleDeleteSteps(listOf(10), sequence))
        // A partner on a track that lost nothing follows its clip when the way is free.
        val apart = JSONObject().put("video", JSONArray().put(lane(1, clip(10, 0, 48), clip(14, 48, 96, 2), clip(16, 100, 120))))
            .put("audio", JSONArray().put(lane(4, clip(15, 48, 96, 2))))
        assertEquals(listOf(listOf(14L, 1L, 0L), listOf(16L, 1L, 52L), listOf(15L, 4L, 0L)), moves(VideoClipQuick.rippleDeleteSteps(listOf(10), apart)))
        // A locked track that would have to move, or the clip's own track locked: not done this way.
        val locked = JSONObject().put("video", JSONArray().put(lane(1, clip(10, 0, 48), clip(14, 48, 96, 2))))
            .put("audio", JSONArray().put(lane(4, clip(15, 48, 96, 2), locked = true)))
        assertNull(VideoClipQuick.rippleDeleteSteps(listOf(10), locked))
        assertNull(VideoClipQuick.rippleDeleteSteps(listOf(15), locked))
    }
}
