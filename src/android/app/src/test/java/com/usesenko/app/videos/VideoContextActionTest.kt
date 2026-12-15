package com.usesenko.app.videos

import kotlinx.coroutines.test.TestScope
import kotlinx.coroutines.test.runTest
import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** Videos V3 context bar and long-press menus (Android): what each action sends, and when it is offered. iOS twin:
 *  src/ios/SenkoTests/Videos/VideoContextActionTests.swift. */
class VideoContextActionTest {
    /** 24 fps: one frame is 10 584 000 000 ticks. */
    private val frame = 10_584_000_000L

    private fun steps(list: List<Pair<String, JSONObject>>) = list.map { "${it.first} ${it.second}" }

    @Test fun actionsMapToCommands() {
        val ref = VideoClipRef(clip = 7, track = 5, start = 24 * frame, end = 96 * frame)
        fun step(id: String, params: JSONObject = JSONObject()) = "$id $params"
        val select = step("timeline.select", JSONObject().put("clips", JSONArray().put(7)))
        assertEquals(listOf("cut", "copy", "paste", "duplicate", "delete", "split", "askSenko"), VideoMenuAction.entries.map { it.key })
        assertEquals(listOf(select, step("edit.cut")), steps(VideoMenuAction.Cut.commands(ref)))
        assertEquals(listOf(select, step("edit.copy")), steps(VideoMenuAction.Copy.commands(ref)))
        assertEquals(listOf(step("edit.paste")), steps(VideoMenuAction.Paste.commands(ref)))
        // A copy of the clip right after it on its track (one "Copy (Insert)" step); FilmCraft's edit.duplicate copies a
        // Project-panel item instead.
        assertEquals(listOf(step("timeline.move", JSONObject().put("moves", JSONArray().put(JSONObject().put("clip", 7).put("track", 5).put("time", 96 * frame)))
            .put("insert", true).put("copy", true))),
            steps(VideoMenuAction.Duplicate.commands(ref)))
        assertEquals(listOf(step("edit.clear", JSONObject().put("clips", JSONArray().put(7)))), steps(VideoMenuAction.Delete.commands(ref)))
        assertEquals(listOf(select, step("sequence.addEdit")), steps(VideoMenuAction.Split.commands(ref)))
        assertEquals(listOf(VideoMenuAction.Delete), VideoMenuAction.entries.filter { it.isDestructive })
        assertEquals(VideoMenuAction.entries.toSet(), VideoMenuAction.menuOrder.toSet())

        assertEquals(listOf("split", "trim", "speed", "volume", "effects", "duplicate", "delete", "askSenko"), VideoContextAction.entries.map { it.key })
        for (action in VideoContextAction.entries) {
            val menu = action.menuAction
            if (menu != null) {
                assertNull(action.key, action.form)
                assertEquals(action.key, steps(menu.commands(ref)), steps(action.commands(ref)))
            } else assertTrue(action.key, action.commands(ref).isEmpty())
        }
        assertEquals(VideoMenuAction.Split, VideoContextAction.Split.menuAction)
        assertEquals(VideoMenuAction.Duplicate, VideoContextAction.Duplicate.menuAction)
        assertEquals(VideoMenuAction.Delete, VideoContextAction.Delete.menuAction)
        assertEquals("timeline.trim", VideoContextAction.Trim.form)
        assertEquals("clip.speedDuration", VideoContextAction.Speed.form)
        assertEquals("clip.audioGain", VideoContextAction.Volume.form)
        assertEquals("effects.apply", VideoContextAction.Effects.form)
        assertEquals(listOf(VideoContextAction.Delete), VideoContextAction.entries.filter { it.isDestructive })
    }

    /** The editor as the timeline and the title tools see it: commands are recorded and land at once. */
    private inner class Engine : VideoPreviewHost, VideoTitleHost, VideoTimelineHost {
        val steps = mutableListOf<Pair<String, JSONObject>>()
        lateinit var titles: VideoTitleModel
        var playhead = 12L
        override var busy = false
        var recording = false
        override val snapshot: JSONObject get() = snapshot()
        override val isPlaying = false
        override val sampling = false
        override val open = true
        override val idle: Boolean get() = !busy && !recording
        override val ticksPerFrame = frame
        override val nominalFps = 24L
        override val frameSize = 1280.0 to 720.0
        override suspend fun overlays(time: Long): String = JSONObject().put("items", JSONArray()).toString()
        override fun runSteps(steps: List<Pair<String, JSONObject>>) { this.steps += steps }
        override fun togglePlay() {}
        override fun run(id: String, params: JSONObject, onSuccess: (() -> Unit)?) { steps += id to params; onSuccess?.invoke() }
        override fun runAll(steps: List<Pair<String, JSONObject>>) { steps.forEach { run(it.first, it.second, null) } }
        override fun afterSettling(action: () -> Unit) = titles.afterSettling(action)
        /** Ask Senko's entry points: whether they open the card, and each open (clip, from the preview, after the menu). */
        var askEnabled = true
        val asked = mutableListOf<Triple<Long, Boolean, Boolean>>()
        override val askEntryEnabled: Boolean get() = askEnabled
        override fun openAsk(clip: Long, preview: Boolean, afterMenu: Boolean) { asked += Triple(clip, preview, afterMenu) }
        /** Holds a clip action's work in flight (its [done] waits for the test). */
        var holdClipSteps = false
        var heldDone: ((Boolean) -> Unit)? = null
        override fun runClipSteps(steps: List<Pair<String, JSONObject>>, done: (succeeded: Boolean) -> Unit) {
            if (!holdClipSteps) return super.runClipSteps(steps, done)
            this.steps += steps
            heldDone = done
        }
        val ids get() = steps.map { it.first }

        /** The matte (clip 1, 0–144 frames) on V1 (id 5), selected; a title (clip 3) on V2 (id 6). */
        fun snapshot(): JSONObject {
            fun item(id: Long, frames: Long) = JSONObject().put("clip", id).put("start", 0).put("end", frames * frame).put("startFrame", 0).put("durationFrames", frames)
            val title = item(3, 48).put("effects", JSONArray().put(JSONObject().put("effect", "motion"))
                .put(JSONObject().put("effect", "graphic_text").put("params", JSONObject().put("text", JSONObject().put("value", "Senko")))))
            return JSONObject().put("revision", 1).put("sequence", JSONObject().put("playhead", playhead * frame).put("durationFrames", 144)
                .put("selection", JSONArray().put(1))
                .put("settings", JSONObject().put("width", 1280).put("height", 720).put("frame_rate", JSONObject().put("num", 24).put("den", 1)))
                .put("video", JSONArray().put(JSONObject().put("id", 5).put("items", JSONArray().put(item(1, 144))).put("transitions", JSONArray()))
                    .put(JSONObject().put("id", 6).put("items", JSONArray().put(title)).put("transitions", JSONArray())))
                .put("audio", JSONArray()))
        }
    }

    private fun TestScope.make(): Pair<Engine, VideoTimelineModel> {
        val engine = Engine()
        val preview = VideoPreviewModel(engine, backgroundScope) { 0L }
        engine.titles = VideoTitleModel(engine, preview, backgroundScope).also { preview.titles = it }
        return engine to VideoTimelineModel(engine)
    }

    @Test fun pasteDisabledUntilCopy() = runTest {
        val (engine, timeline) = make()
        val ref = timeline.clipRef(1)!!
        assertEquals(VideoClipRef(1, 5, 0, 144 * frame), ref)
        assertFalse("nothing cut or copied yet", timeline.actionEnabled(VideoMenuAction.Paste, ref))
        // Paste while disabled sends nothing.
        timeline.perform(VideoMenuAction.Paste, ref)
        assertTrue(engine.steps.isEmpty())
        timeline.perform(VideoMenuAction.Copy, ref)
        assertEquals(listOf("timeline.select", "edit.copy"), engine.ids)
        assertTrue("after a copy", timeline.actionEnabled(VideoMenuAction.Paste, ref))
        engine.steps.clear()
        timeline.perform(VideoMenuAction.Paste, ref)
        assertEquals(listOf("edit.paste"), engine.ids)
        // A project opening starts a new session: Paste waits again. Cut fills it too.
        timeline.reset()
        assertFalse(timeline.actionEnabled(VideoMenuAction.Paste, ref))
        timeline.perform(VideoMenuAction.Cut, ref)
        assertTrue("after a cut", timeline.actionEnabled(VideoMenuAction.Paste, ref))
    }

    /** Split needs the playhead inside the clip; busy, recording or a form disable the bar and the menus; forms need their
     *  command. */
    @Test fun gating() = runTest {
        val (engine, timeline) = make()
        val ref = timeline.clipRef(1)!!
        val all: (String) -> Boolean = { true }
        engine.playhead = 0
        assertFalse("the playhead at the clip's start", timeline.actionEnabled(VideoMenuAction.Split, ref))
        assertFalse(timeline.actionEnabled(VideoContextAction.Split, ref, all))
        engine.playhead = 60
        for (action in VideoContextAction.entries) assertTrue(action.key, timeline.actionEnabled(action, ref, all))
        assertFalse("no form without its command", timeline.actionEnabled(VideoContextAction.Speed, ref) { it != "clip.speedDuration" })
        engine.busy = true
        // Ask Senko only shows its card, so it stays reachable while work runs (askActionsOpenAsk).
        for (action in VideoContextAction.entries.filter { !it.opensAsk }) assertFalse("busy: ${action.key}", timeline.actionEnabled(action, ref, all))
        for (action in VideoMenuAction.entries.filter { !it.opensAsk }) assertFalse("busy: ${action.key}", timeline.actionEnabled(action, ref))
        timeline.perform(VideoMenuAction.Delete, ref)
        assertTrue("nothing sent while busy", engine.steps.isEmpty())
        engine.busy = false
        engine.recording = true
        assertFalse("no menu while recording", timeline.openMenu(1, preview = false))
        engine.recording = false
        timeline.formOpen = true
        assertFalse("no menu under a form", timeline.openMenu(1, preview = false))
        timeline.formOpen = false
        assertTrue(timeline.openMenu(1, preview = false))
        assertEquals(VideoClipMenuTarget(1, preview = false), timeline.menu)
        // An action closes the menu; Delete is one command.
        timeline.perform(VideoMenuAction.Delete, ref)
        assertNull(timeline.menu)
        assertEquals(listOf("edit.clear"), engine.ids)
    }

    /**
     * Ask Senko (V5): the bar's last chip and the menu's last row (in a section of its own) send nothing; they open the Ask
     * card about their clip. The chip opens it at once (the editor writes a title being typed first); the menu's row lets
     * the menu go and asks for the card after it ([VideoTimelineHost.openAsk] afterMenu, from the preview's menu with its
     * target). Both follow [VideoTimelineHost.askEntryEnabled], not the busy gate. iOS twin: testAskActionsMapToOpenAsk.
     */
    @Test fun askActionsOpenAsk() = runTest {
        val (engine, timeline) = make()
        val ref = timeline.clipRef(1)!!
        assertEquals("the chip is the bar's last item", VideoContextAction.AskSenko, VideoContextAction.entries.last())
        assertEquals("the row is the menu's last", VideoMenuAction.AskSenko, VideoMenuAction.menuOrder.last())
        assertTrue("in a section of its own", VideoMenuAction.AskSenko.startsSection)
        assertEquals(listOf(VideoContextAction.AskSenko), VideoContextAction.entries.filter { it.opensAsk })
        assertEquals(listOf(VideoMenuAction.AskSenko), VideoMenuAction.entries.filter { it.opensAsk })
        assertNull(VideoContextAction.AskSenko.form)
        assertNull(VideoContextAction.AskSenko.menuAction)
        assertTrue(VideoContextAction.AskSenko.commands(ref).isEmpty())
        assertTrue(VideoMenuAction.AskSenko.commands(ref).isEmpty())
        assertFalse(VideoContextAction.AskSenko.isDestructive)

        var formed: String? = null
        timeline.performContext(VideoContextAction.AskSenko, ref) { formed = it }
        assertEquals("the chip opens the card at once", listOf(Triple(1L, false, false)), engine.asked)
        assertNull("no form", formed)
        assertTrue("nothing reaches the engine", engine.steps.isEmpty())
        // The menu's row: the menu goes, the card waits for it (on the preview, about the preview's target).
        assertTrue(timeline.openMenu(1, preview = true))
        timeline.perform(VideoMenuAction.AskSenko, ref)
        assertNull("the menu goes first", timeline.menu)
        assertEquals(Triple(1L, true, true), engine.asked.last())
        assertTrue(engine.steps.isEmpty())
        // The other chips keep their way: a form chip opens its form, a command chip runs its menu twin.
        timeline.performContext(VideoContextAction.Trim, ref) { formed = it }
        assertEquals("timeline.trim", formed)
        // While work runs (Ask holds the editor) the chip still opens the card; the rest wait.
        engine.busy = true
        assertTrue(timeline.actionEnabled(VideoContextAction.AskSenko, ref) { true })
        assertTrue(timeline.actionEnabled(VideoMenuAction.AskSenko, ref))
        assertFalse(timeline.actionEnabled(VideoContextAction.Split, ref) { true })
        engine.busy = false
        // A voice-over recording (askEntryEnabled off): nothing opens.
        engine.askEnabled = false
        val before = engine.asked.size
        assertFalse(timeline.actionEnabled(VideoContextAction.AskSenko, ref) { true })
        assertFalse(timeline.actionEnabled(VideoMenuAction.AskSenko, ref))
        timeline.performContext(VideoContextAction.AskSenko, ref) {}
        timeline.perform(VideoMenuAction.AskSenko, ref)
        assertEquals(before, engine.asked.size)
    }

    /** The phone bar (restyled): the clip's name leads, at most 140 dp, and always leaves the actions at least 96 dp (about
     *  two chips), which scroll when they don't fit. Every action is offered, Ask Senko last. iOS twin: VideoContextBar. */
    @Test fun contextBarNameLeavesRoomForActions() {
        assertEquals("a wide bar: the name's cap", 140f, VideoContextBarRules.nameWidth(411f))
        // 16 leading, 8 trailing, 8 between: 320 − 32 − 96 = 192 ≥ 140.
        assertEquals(140f, VideoContextBarRules.nameWidth(320f))
        assertEquals("narrow: the actions keep 96", 200f - 32f - 96f, VideoContextBarRules.nameWidth(200f))
        assertEquals("never negative", 0f, VideoContextBarRules.nameWidth(100f))
        assertEquals("the actions' least room", 96f, VideoContextBarRules.ACTIONS_MIN_DP)
        assertEquals(VideoContextAction.AskSenko, VideoContextAction.entries.last())
    }

    /** The timeline toolbar's clip actions: Split, Duplicate and Delete, live with a clip selected, nothing locking the
     *  clips and no work running. Each still asks the model whether it applies now (Split needs the playhead inside).
     *  iOS twin: testClipActionsDisabledWithoutSelectionOrWhenLocked. */
    @Test fun toolbarClipActionsDisabledWithoutSelectionOrWhenLocked() = runTest {
        val rules = VideoTimelineToolbarRules
        assertEquals(listOf(VideoContextAction.Split, VideoContextAction.Duplicate, VideoContextAction.Delete), rules.clipActions)
        assertTrue(rules.clipActionsEnabled(selected = true, locked = false, busy = false))
        assertFalse("nothing selected", rules.clipActionsEnabled(selected = false, locked = false, busy = false))
        assertFalse("locked", rules.clipActionsEnabled(selected = true, locked = true, busy = false))
        assertFalse("busy", rules.clipActionsEnabled(selected = true, locked = false, busy = true))
        assertFalse(rules.clipActionsEnabled(selected = false, locked = true, busy = true))
        val ref = VideoClipRef(clip = 7, track = 5, start = 24 * frame, end = 96 * frame)
        for (action in rules.clipActions) {
            assertNull(action.key, action.form)
            assertTrue(action.key, action.commands(ref).isNotEmpty())
        }
        // Through the model: Split waits for the playhead inside the clip; Duplicate and Delete don't.
        val (engine, timeline) = make()
        val matte = timeline.clipRef(1)!!
        engine.playhead = 0
        assertFalse(timeline.actionEnabled(VideoContextAction.Split, matte) { true })
        assertTrue(timeline.actionEnabled(VideoContextAction.Duplicate, matte) { true })
        timeline.performContext(VideoContextAction.Delete, matte) {}
        assertEquals(listOf("edit.clear"), engine.ids)
    }

    /** Where the clip actions go: the toolbar in wide (no context bar there); landscape keeps its context bar at the panel's
     *  top until its Clip list has Speed (the flag flips then, Task 9); phones and tabletop keep the bar above the strip. */
    @Test fun toolbarClipActionsByArrangement() {
        val rules = VideoTimelineToolbarRules
        assertTrue(rules.clipActions(VideosLayoutMode.WIDE))
        assertFalse(rules.contextBarInPanel(VideosLayoutMode.WIDE))
        assertEquals(rules.LANDSCAPE_CLIP_ACTIONS, rules.clipActions(VideosLayoutMode.LANDSCAPE))
        assertEquals("landscape: one or the other", !rules.LANDSCAPE_CLIP_ACTIONS, rules.contextBarInPanel(VideosLayoutMode.LANDSCAPE))
        assertTrue("landscape: the Clip list has Speed, so the toolbar takes the clip actions", rules.LANDSCAPE_CLIP_ACTIONS)
        assertTrue(rules.clipActions(VideosLayoutMode.LANDSCAPE))
        assertFalse("landscape: no context bar", rules.contextBarInPanel(VideosLayoutMode.LANDSCAPE))
        for (mode in listOf(VideosLayoutMode.COMPACT, VideosLayoutMode.TABLETOP)) {
            assertFalse(rules.clipActions(mode))
            assertFalse("phones: the bar sits above the strip", rules.contextBarInPanel(mode))
        }
    }

    /** While an action's commands are on their way, the bar and the menus wait: a second tap sends nothing, and a failed
     *  Copy leaves Paste off. */
    @Test fun pendingBlocksSecondAction() = runTest {
        val (engine, timeline) = make()
        val ref = timeline.clipRef(1)!!
        engine.holdClipSteps = true
        timeline.perform(VideoMenuAction.Duplicate, ref)
        assertTrue(timeline.pending)
        assertFalse(timeline.actionEnabled(VideoMenuAction.Duplicate, ref))
        timeline.perform(VideoMenuAction.Duplicate, ref)
        assertEquals("one send", listOf("timeline.move"), engine.ids)
        engine.heldDone!!(true)
        assertFalse(timeline.pending)
        engine.steps.clear()
        timeline.perform(VideoMenuAction.Copy, ref)
        assertEquals(listOf("timeline.select", "edit.copy"), engine.ids)
        engine.heldDone!!(false)
        assertFalse("a failed copy fills nothing", timeline.actionEnabled(VideoMenuAction.Paste, ref))
        assertTrue(timeline.actionEnabled(VideoMenuAction.Copy, ref))
    }

    /** A clip action ends a title typing session first (its text is sent before the action's commands). */
    @Test fun actionEndsTitleTyping() = runTest {
        val (engine, timeline) = make()
        engine.titles.begin(VideoTitleTarget(3, 0), "Senko", inline = true)
        engine.titles.type("Senko!")
        timeline.perform(VideoMenuAction.Duplicate, timeline.clipRef(1)!!)
        assertNull("the session ended", engine.titles.editing)
        assertEquals(listOf("graphics.setText", "timeline.move"), engine.ids)
    }
}
