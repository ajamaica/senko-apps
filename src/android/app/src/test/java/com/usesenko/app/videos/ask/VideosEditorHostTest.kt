package com.usesenko.app.videos.ask

import com.usesenko.app.sandbox.offload.VideosOffloadHandler
import com.usesenko.app.ui.editor.host.EditorHostToolResult
import com.usesenko.app.ui.editor.host.EditorMessageOutcome
import com.usesenko.app.ui.editor.panel.EditorPanelUndo
import com.usesenko.app.videos.VideoTitleTarget
import com.usesenko.app.videos.VideoUpdates
import kotlinx.coroutines.CoroutineStart
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.async
import kotlinx.coroutines.awaitAll
import kotlinx.coroutines.test.TestScope
import kotlinx.coroutines.test.runTest
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertSame
import org.junit.Assert.assertTrue
import org.junit.Test
import java.util.UUID

/**
 * VideosEditorHost on a fake editor ([FakeVideosAskHost], the adapter's History rules) (phase 4 Task 8): the tool, prompt
 * section and note; the lazy mark and lock; one "Senko Edit" step per message on every way out; the panel's Undo guarded by
 * History's fingerprint; stale and interleaved writers; the transport while Senko edits; closing mid-edit; the chat's
 * senko-videos on the open project (through VideosOffloadHandler.route). Ported from iOS VideosEditorHostTests.swift (its
 * twin, with its fix round) and the old card's tests. VideosModel's own half (the transport and the History lock
 * on the real engine) is the device tests'.
 */
@OptIn(ExperimentalCoroutinesApi::class)
class VideosEditorHostTest {
    private val matte = 1L

    /** A host on [video]. Each host gets its own project id unless one is given, so the routing registry never mixes tests. */
    private fun TestScope.host(
        video: FakeVideosAskHost = FakeVideosAskHost(), scope: VideosAskScope? = null, projectID: UUID = UUID.randomUUID(),
    ) = VideosEditorHost(video, projectID, backgroundScope, initialScope = scope).also { it.chatSessionID = { CHAT } }

    private suspend fun VideosEditorHost.call(args: JSONObject): EditorHostToolResult = handle(VideosAsk.TOOL_NAME, args.toString())
    private suspend fun VideosEditorHost.edit(commands: String) = call(JSONObject().put("action", "edit").put("commands", commands))
    private suspend fun VideosEditorHost.effect(clip: Long, effect: String) =
        edit("""[{"id":"effects.apply","params":{"clips":[$clip],"effect":"$effect"}}]""")
    private suspend fun VideosEditorHost.outline() = call(JSONObject().put("action", "outline"))
    private suspend fun VideosEditorHost.deselect() = edit("""[{"id":"timeline.select","params":{"clips":[]}}]""")

    private suspend fun VideosEditorHost.end(outcome: EditorMessageOutcome = EditorMessageOutcome.COMPLETED) {
        endMessage(outcome)
        settled()
    }

    /** senko-videos `run` of a 1 s matte on [host]'s project as the chat's shell sends it (the version from inspect), through
     *  the handler's own dispatch: the host for that chat's running message, refused busy, or the engine (another writer). */
    private suspend fun shellMatte(video: FakeVideosAskHost, host: VideosEditorHost, session: String? = CHAT): Result<ByteArray> {
        val request = JSONObject().put("version", video.version).put("id", "file.newColorMatte")
            .put("params", JSONObject().put("color", "#2040c0").put("seconds", 1))
        val args = listOf("run", host.projectID.toString(), request.toString())
        return runCatching { VideosOffloadHandler.dispatch(args, session) }.map { routed -> routed ?: run { video.outside(); ByteArray(0) } }
    }

    // Surface

    @Test fun toolIsTheVideosAskTool() = runTest {
        val host = host()
        assertEquals(listOf(VideosAsk.TOOL), host.tools)
        assertSame("the schema is the shared one (VideosAskTest checks it against agent-prompts.json)", VideosAsk.TOOL, host.tools[0])
    }

    @Test fun documentRefAndPromptSection() = runTest {
        val id = UUID.fromString("6f9619ff-8b86-d011-b42d-00c04fc964ff")
        val host = host(projectID = id)
        assertEquals(id, host.projectID)
        assertEquals("videos", host.documentRef.kind)
        assertEquals("the project folder's name", "6f9619ff-8b86-d011-b42d-00c04fc964ff", host.documentRef.id)
        assertEquals("Transport fixture", host.documentRef.name)
        val prompt = host.promptSection
        assertTrue(prompt, prompt.startsWith("You are inside the user's video project 'Transport fixture'. Change it only with senko_videos; " +
            "never recreate it as a file or describe edits instead of making them, unless the user asks for a file. Read before you edit.\n"))
        assertTrue(prompt, prompt.contains("- outline: ") && prompt.contains("- commands: ") && prompt.contains("- edit: "))
        assertTrue(prompt, prompt.contains("Scope line") && prompt.contains("don't delete clips, titles or tracks beyond it"))
        assertTrue(prompt, prompt.contains("can't make new media"))
        assertTrue(prompt, prompt.contains("stale_revision") && prompt.contains("read it again"))
        assertTrue(prompt, prompt.contains("one step the user can undo"))
        assertTrue(prompt, prompt.endsWith("Don't save the document's contents to memory unless the user asks."))
        assertFalse("the chat keeps the conversation now", prompt.contains("Each request stands alone"))
        assertFalse("the chat prompt already says it", prompt.contains("in the user's language"))
        assertFalse(prompt.contains("{name}"))
        assertEquals("word for word iOS's", IOS_PROMPT_TEMPLATE, VideosEditorHost.PROMPT_TEMPLATE)
    }

    @Test fun aClosedProjectSaysSoAndRefusesEdits() = runTest {
        val video = FakeVideosAskHost()
        val host = host(video)
        video.open = false
        host.projectChanged()
        assertEquals("Project: Transport fixture\nThe video project isn't open.", host.contextNote())
        assertEquals("the name stays", "Transport fixture", host.documentRef.name)
        host.beginMessage()
        val refused = host.effect(matte, "tint")
        assertFalse(refused.success)
        assertTrue(refused.text, refused.text.contains("\"code\":\"closed\""))
        host.end()
        assertEquals(0, host.holds)
        assertTrue(video.log.isEmpty())
    }

    @Test fun contextNoteHasTheTitleTheScopeAndTheTimecode() = runTest {
        val video = FakeVideosAskHost()
        val host = host(video)
        assertNull(host.state.chip.value)
        assertEquals("Transport fixture · Whole sequence · 00:00:00:12", host.state.contextLine.value)
        var note = host.contextNote()
        assertTrue(note, note.startsWith("Project: Transport fixture\n"))
        assertTrue(note, note.contains("Playhead: 00:00:00:12 (frame 12)\n"))
        assertTrue(note, note.contains("Scope: the whole sequence\n"))
        assertTrue(note, note.contains("- clip $matte, V1, "))
        assertFalse(note, note.contains("Request:"))
        assertFalse("no trailing line break", note.endsWith("\n"))
        host.setScope(VideosAskScope.Clip(matte, "Color Matte"))
        assertEquals("Clip · Color Matte", host.state.chip.value?.label)
        assertEquals("Transport fixture · 00:00:00:12", host.state.contextLine.value)
        note = host.contextNote()
        assertTrue(note, note.contains("Scope: the selected clip Color Matte (id $matte)\n"))
        host.setScope(VideosAskScope.Range(24, 72))
        assertEquals("In–Out · 0:01–0:03", host.state.chip.value?.label)
        note = host.contextNote()
        assertTrue(note, note.contains("Scope: the in/out range, frames 24-72\n"))
        host.state.onRemoveChip()
        assertNull(host.state.chip.value)
        assertTrue(host.contextNote().contains("Scope: the whole sequence\n"))
        host.setScope(VideosAskScope.Sequence)
        assertNull("the whole sequence is no chip", host.state.chip.value)
        // The playhead follows the editor (frame 36 at 24 fps).
        video.frame = 36
        host.projectChanged()
        assertEquals("Transport fixture · Whole sequence · 00:00:01:12", host.state.contextLine.value)
        val scoped = host(video, scope = VideosAskScope.Clip(matte, "Color Matte"))
        assertEquals("Clip · Color Matte", scoped.state.chip.value?.label)
        // The panel's chip: the entry point's scope (offered) or none.
        scoped.setChip(withSelection = false)
        assertNull(scoped.state.chip.value)
        scoped.setChip(withSelection = true)
        assertEquals("Clip · Color Matte", scoped.state.chip.value?.label)
        scoped.offered = VideosAskScope.Title(VideoTitleTarget(2, 0), "Hello")
        scoped.setChip(withSelection = true)
        assertEquals("Title · Hello", scoped.state.chip.value?.label)
    }

    /** The chip follows the selection while the panel is open; one the user removed stays off until they select again, and a
     *  running message keeps the one it was sent with. */
    @Test fun theChipFollowsTheSelection() = runTest {
        val video = FakeVideosAskHost()
        val host = host(video)
        video.select(matte)
        host.projectChanged()
        assertEquals("Clip · Color Matte", host.state.chip.value?.label)
        video.select(matte, 2)
        host.projectChanged()
        assertEquals("Clip · Color Matte +1", host.state.chip.value?.label)
        assertTrue(host.contextNote().contains("Scope: the 2 selected clips: Color Matte (id 1), Senko (id 2)\n"))
        host.state.onRemoveChip()
        video.sync()
        host.projectChanged()
        assertNull("removed: it stays off while the selection is the same", host.state.chip.value)
        video.previewTarget = com.usesenko.app.videos.VideoPreviewTarget.Mask(2, 0, 0)
        host.projectChanged()
        assertEquals("the preview's selection counts too", VideosAskScope.Clip(2, "Senko"), host.scopeChip)
        video.previewTarget = null
        host.beginMessage()
        video.select()
        host.projectChanged()
        assertEquals("a running message keeps its chip", VideosAskScope.Clip(2, "Senko"), host.scopeChip)
        host.end()
        assertNull("nothing is selected any more", host.state.chip.value)
    }

    /** Batches start with the clips the Scope line names, as they were when the message began, or with nothing. */
    @Test fun batchesStartWithTheScopesClips() = runTest {
        val video = FakeVideosAskHost()
        video.select(2)
        val host = host(video)
        host.beginMessage()
        host.effect(matte, "tint")
        host.end()
        host.setScope(VideosAskScope.Clip(matte, "Color Matte"))
        host.beginMessage()
        host.effect(matte, "tint")
        host.effect(matte, "gaussian_blur")
        host.end()
        assertEquals(listOf(emptyList(), listOf(matte), listOf(matte)), video.selections)
    }

    @Test fun inspectReadsAClipAndAnEffect() = runTest {
        val video = FakeVideosAskHost()
        val host = host(video)
        host.beginMessage()
        val clip = host.call(JSONObject().put("action", "inspect").put("clip", matte))
        assertTrue(clip.text, clip.success)
        assertEquals("""{"clip":1,"effects":[]}""", clip.text)
        assertTrue(host.call(JSONObject().put("action", "inspect").put("effect", "tint")).success)
        val missing = host.call(JSONObject().put("action", "inspect").put("clip", 99))
        assertFalse(missing.success)
        assertTrue(missing.text, missing.text.contains("There is no such clip. Use inspect with a clip id"))
        assertEquals("reads never lock", 0, host.holds)
        host.end()
    }

    // The lock and one step

    @Test fun readingAndPlaybackTakeNoLock() = runTest {
        val video = FakeVideosAskHost()
        val host = host(video)
        host.beginMessage()
        video.playing = true
        val read = host.outline()
        assertTrue(read.text, read.success)
        assertTrue(read.text, read.text.startsWith("Project: Transport fixture\n"))
        val commands = host.call(JSONObject().put("action", "commands").put("filter", "effects"))
        assertTrue(commands.text, commands.success)
        assertTrue(commands.text, commands.text.contains("effects.apply"))
        assertEquals("reads never mark", 0, host.marks)
        assertEquals("reads never lock", 0, host.holds)
        assertFalse(video.holding)
        assertFalse(video.busy)
        assertFalse(host.state.senkoEditing.value)
        assertTrue("playback runs while Senko reads", video.playing)
        assertEquals(0, video.prepares)
        host.end()
        assertEquals("a message that only read offers no Undo", EditorPanelUndo.None, host.state.undo.value)
        assertFalse(video.marked)
        assertTrue(video.log.isEmpty())
    }

    @Test fun theFirstEditTakesTheMarkAndTheLockOnceAndTwoEditsAreOneStep() = runTest {
        val video = FakeVideosAskHost()
        val past = video.pastLabels
        val serial = video.serial
        val host = host(video)
        host.beginMessage()
        val one = host.effect(matte, "tint")
        assertTrue(one.text, one.success)
        assertTrue(one.text, one.text.contains("\"ok\":true"))
        assertTrue(one.text, one.text.contains("\"changed\":true"))
        assertEquals(1, host.marks)
        assertEquals(1, host.holds)
        assertTrue(video.holding)
        assertSame("the host owns the hold", host, video.holder)
        assertTrue(video.busy)
        assertTrue(host.state.senkoEditing.value)
        val two = host.effect(matte, "gaussian_blur")
        assertTrue(two.text, two.success)
        assertEquals("the mark is taken once per message", 1, host.marks)
        assertEquals("the lock is taken once per message", 1, host.holds)
        host.end()
        assertEquals("both batches are one step", past + "Senko Edit", video.pastLabels)
        assertEquals("two batches and the squash", serial + 3, video.serial)
        assertEquals(listOf("1:tint", "1:gaussian_blur"), video.effects)
        assertEquals(listOf("mark", "batch[effects.apply]", "batch[effects.apply]", "squash"), video.log)
        assertFalse(video.holding)
        assertFalse(video.busy)
        assertEquals(1, video.releases)
        assertFalse(host.state.senkoEditing.value)
        assertEquals(EditorPanelUndo.Available, host.state.undo.value)
        assertFalse(video.marked)
    }

    @Test fun thePanelsUndoTakesTheMessageBack() = runTest {
        val video = FakeVideosAskHost()
        val past = video.pastLabels
        val host = host(video)
        host.beginMessage()
        host.effect(matte, "tint")
        host.effect(matte, "gaussian_blur")
        host.end(EditorMessageOutcome.FAILED)
        assertEquals("an error still squashes", EditorPanelUndo.Available, host.state.undo.value)
        // A selection after the message moves the revision, not History: Undo stays.
        assertTrue(video.select(2))
        host.projectChanged()
        assertTrue("a selection is no edit", host.canUndo)
        assertEquals(EditorPanelUndo.Available, host.state.undo.value)
        host.state.onUndo()
        host.settled()
        assertEquals("one Undo takes the whole message back", past, video.pastLabels)
        assertEquals("the effects are as before", emptyList<String>(), video.effects)
        assertEquals(EditorPanelUndo.None, host.state.undo.value)
        assertFalse(host.canUndo)
    }

    @Test fun noChangeLeavesNoStep() = runTest {
        val video = FakeVideosAskHost()
        val past = video.pastLabels
        val serial = video.serial
        val host = host(video)
        host.beginMessage()
        host.outline()
        host.end()
        assertEquals(past, video.pastLabels)
        assertEquals(serial, video.serial)
        assertEquals(EditorPanelUndo.None, host.state.undo.value)
        // Only editor state moves (a selection): a revision, still no History step and no Undo.
        host.beginMessage()
        val deselect = host.deselect()
        assertTrue(deselect.text, deselect.success)
        assertTrue(deselect.text, deselect.text.contains("\"changed\":false"))
        host.end()
        assertEquals(past, video.pastLabels)
        assertEquals(serial, video.serial)
        assertEquals(EditorPanelUndo.None, host.state.undo.value)
        assertFalse(video.holding)
        assertFalse(video.marked)
        assertEquals("the mark is dropped, nothing folded", "unmark", video.log.last())
    }

    @Test fun everyOutcomeSquashes() = runTest {
        val video = FakeVideosAskHost()
        val past = video.pastLabels
        val host = host(video)
        val effects = listOf("tint", "gaussian_blur", "tint", "gaussian_blur")
        EditorMessageOutcome.entries.forEachIndexed { index, outcome ->
            host.beginMessage()
            host.outline()
            host.effect(matte, effects[index])
            host.deselect()
            host.end(outcome)
            assertFalse("$outcome", video.busy)
            assertEquals("$outcome", past + List(index + 1) { "Senko Edit" }, video.pastLabels)
            assertEquals("$outcome", EditorPanelUndo.Available, host.state.undo.value)
        }
        assertFalse(video.marked)
    }

    /** The chat runs a turn's tool calls in parallel: two edits started together run one after the other in the host, with
     *  one mark, no false stale refusal and one Undo step. */
    @Test fun concurrentEditsInOneTurnAreOneStep() = runTest {
        val video = FakeVideosAskHost()
        val past = video.pastLabels
        val host = host(video)
        host.beginMessage()
        val results = listOf(async { host.effect(matte, "tint") }, async { host.effect(matte, "gaussian_blur") }).awaitAll()
        assertTrue(results.map { it.text }.toString(), results.all { it.success })
        host.end()
        assertEquals(1, host.marks)
        assertEquals(past + "Senko Edit", video.pastLabels)
        assertEquals(EditorPanelUndo.Available, host.state.undo.value)
    }

    /** Review Focus 1: before Senko's first change the user edits freely; from it until the message ends, user edits, undos
     *  and History jumps wait; Undo never takes the user's edit. */
    @Test fun aUserEditWhileLockedIsRefused() = runTest {
        val video = FakeVideosAskHost()
        val past = video.pastLabels
        val host = host(video)
        host.beginMessage()
        host.outline()
        assertTrue("reading doesn't lock", video.user("sepia"))
        host.outline()
        val senko = host.effect(matte, "tint")
        assertTrue(senko.text, senko.success)
        val revision = video.revision
        assertFalse("a user edit doesn't start while Senko edits", video.user("gaussian_blur"))
        assertFalse(video.jump(0))
        assertFalse(video.userUndo())
        assertEquals("no edit, jump or undo while Senko edits", revision, video.revision)
        host.end(EditorMessageOutcome.STOPPED)
        val user = video.pastLabels
        assertEquals(past + listOf("Apply Effect", "Senko Edit"), user)
        assertTrue("the user edits again once the message ended", video.user("gaussian_blur"))
        host.projectChanged()
        assertEquals(EditorPanelUndo.Unavailable("The video changed since, so Undo is off."), host.state.undo.value)
        host.state.onUndo()
        host.settled()
        assertEquals("the panel's Undo did nothing", user + "Apply Effect", video.pastLabels)
    }

    /** Another holder (the old card, another host) has the editor: Senko's edit is refused busy at once, and only the
     *  owner's release lets the editor go. */
    @Test fun anEditWhileAnotherHolderHasTheEditorIsRefusedBusy() = runTest {
        val video = FakeVideosAskHost()
        val host = host(video)
        val other = Any()
        assertTrue(video.hold(other))
        host.beginMessage()
        val refused = host.effect(matte, "tint")
        assertFalse(refused.success)
        assertTrue(refused.text, refused.text.contains("\"code\":\"busy\""))
        assertEquals(0, host.holds)
        video.release(host)
        assertTrue("another owner can't release the hold", video.holding)
        video.release(other)
        assertFalse(video.holding)
        host.end()
        assertTrue(video.log.isEmpty())
    }

    /** The first change commits what Undo would drop first (playback pauses, which commits the playhead), and a playhead
     *  committed by that pause doesn't make Senko's own read stale. */
    @Test fun theFirstChangePausesPlaybackWithoutGoingStale() = runTest {
        val video = FakeVideosAskHost()
        val past = video.pastLabels
        val host = host(video)
        host.beginMessage()
        host.outline()
        video.playing = true
        val tinted = host.effect(matte, "tint")
        assertTrue(tinted.text, tinted.success)
        assertFalse("the first change paused playback", video.playing)
        assertEquals(1, video.prepares)
        assertEquals(0, host.staleRefusals)
        host.end()
        assertEquals(past + "Senko Edit", video.pastLabels)
    }

    // Another writer, stale

    /** Another writer (not through the host) after Senko's step: Senko's next edit is refused and told to stop, nothing is
     *  folded, the other writer's step stays on top and the panel's Undo is off. */
    @Test fun outsideWriterKeepsTheStepsSeparate() = runTest {
        val video = FakeVideosAskHost()
        val past = video.pastLabels
        val host = host(video)
        host.beginMessage()
        host.effect(matte, "tint")
        video.outside()
        val refused = host.effect(matte, "gaussian_blur")
        assertFalse(refused.success)
        assertTrue(refused.text, refused.text.contains("stale_revision") && refused.text.contains("Stop editing"))
        host.end()
        assertEquals(past + listOf("Senko Edit", "New Color Matte"), video.pastLabels)
        assertFalse("nothing folded", "squash" in video.log)
        assertFalse(host.canUndo)
        assertEquals(EditorPanelUndo.Unavailable("The video changed since, so Undo is off."), host.state.undo.value)
        assertFalse(video.busy)
        assertFalse(video.marked)
        val before = video.pastLabels
        host.undo()
        assertEquals("Undo did nothing", before, video.pastLabels)
    }

    /** Another writer's step seen at an outline: Senko's next edit is refused before it is sent. */
    @Test fun outsideWriterSeenAtOutlineRefusesTheNextEdit() = runTest {
        val video = FakeVideosAskHost()
        val past = video.pastLabels
        val host = host(video)
        host.beginMessage()
        host.effect(matte, "tint")
        video.outside()
        host.outline()
        val refused = host.effect(matte, "gaussian_blur")
        assertFalse(refused.success)
        assertEquals("the second edit never went out", 1, host.batchesSent)
        assertEquals(1, video.batches.size)
        host.end()
        assertEquals(past + listOf("Senko Edit", "New Color Matte"), video.pastLabels)
        assertEquals(EditorPanelUndo.Unavailable("The video changed since, so Undo is off."), host.state.undo.value)
        assertFalse(video.marked)
    }

    /** Another writer while Senko's mark holds no step of its own (a selection-only batch): the mark and the lock go, the
     *  edit is refused stale, and the retry after a re-read lands as one step on top of the other writer's. */
    @Test fun outsideWriterBeforeOwnStepsDropsTheMarkAndRetries() = runTest {
        val video = FakeVideosAskHost()
        val past = video.pastLabels
        val host = host(video)
        host.beginMessage()
        host.deselect()
        video.outside()
        host.outline()
        val refused = host.effect(matte, "tint")
        assertFalse(refused.success)
        assertTrue(refused.text, refused.text.contains("stale_revision") && refused.text.contains("retry once"))
        assertFalse("the user isn't locked out by a change that never landed", video.holding)
        host.outline()
        val tinted = host.effect(matte, "tint")
        assertTrue(tinted.text, tinted.success)
        assertEquals("the refused edit never went out", 2, host.batchesSent)
        host.end()
        assertEquals(past + listOf("New Color Matte", "Senko Edit"), video.pastLabels)
        assertEquals(EditorPanelUndo.Available, host.state.undo.value)
        assertFalse(video.marked)
    }

    /** Another writer after Senko's read and before its first edit: the edit is refused with re-read guidance; an edit without
     *  a fresh read is refused again (never a blind retry), and that second refusal tells Senko to stop. */
    @Test fun aStaleEditIsRefusedWithReReadGuidance() = runTest {
        val video = FakeVideosAskHost()
        val past = video.pastLabels
        val host = host(video)
        host.beginMessage()
        host.outline()
        video.outside()
        val first = host.effect(matte, "tint")
        assertFalse(first.success)
        assertTrue(first.text, first.text.contains("stale_revision") && first.text.contains("Read it again with outline"))
        assertFalse(video.holding)
        val blind = host.effect(matte, "tint")
        assertFalse("no blind retry", blind.success)
        assertTrue(blind.text, blind.text.contains("Stop editing"))
        host.end()
        assertEquals("only the other writer's step", past + "New Color Matte", video.pastLabels)
        assertFalse(video.marked)
        // The next message reads again and edits.
        host.beginMessage()
        host.outline()
        val tinted = host.effect(matte, "tint")
        assertTrue(tinted.text, tinted.success)
        host.end()
        assertEquals("Senko Edit", video.pastLabels.last())
    }

    /** The chat agent writes after the message and the editor hasn't seen it yet: the panel's Undo reads History first, so it
     *  never undoes the agent's step. */
    @Test fun panelUndoAfterAnUnseenOutsideWriteKeepsTheirStep() = runTest {
        val video = FakeVideosAskHost()
        val host = host(video)
        host.beginMessage()
        host.effect(matte, "tint")
        host.end()
        assertTrue(host.canUndo)
        video.outside()
        assertTrue("the editor hasn't seen the agent's step", host.canUndo)
        val agent = video.pastLabels
        host.undo()
        assertEquals("the agent's step stays", agent, video.pastLabels)
        assertFalse("undo" in video.log)
        assertFalse(host.canUndo)
        assertEquals(EditorPanelUndo.Unavailable("The video changed since, so Undo is off."), host.state.undo.value)
    }

    /** Two messages, then the second is undone by hand: the panel's Undo is off; the first message's step stays. */
    @Test fun headerUndoAfterTwoMessagesTurnsUndoOff() = runTest {
        val video = FakeVideosAskHost()
        val host = host(video)
        twoMessages(host)
        assertEquals(listOf("Senko Edit", "Senko Edit"), video.pastLabels)
        assertTrue(host.canUndo)
        assertTrue(video.userUndo())
        host.projectChanged()
        assertFalse("an undo since the message turns the panel's Undo off", host.canUndo)
        assertEquals(EditorPanelUndo.Unavailable("The video changed since, so Undo is off."), host.state.undo.value)
        host.undo()
        assertEquals("the first message's step stays", listOf("Senko Edit"), video.pastLabels)
        assertEquals(listOf("tint"), video.project.clips.first { it.id == matte }.effects)
    }

    @Test fun historyJumpAfterTwoMessagesTurnsUndoOff() = runTest {
        val video = FakeVideosAskHost()
        val host = host(video)
        twoMessages(host)
        assertTrue(video.jump(1))
        host.projectChanged()
        assertFalse(host.canUndo)
        host.undo()
        assertEquals(listOf("Senko Edit"), video.pastLabels)
        assertEquals(listOf("tint"), video.project.clips.first { it.id == matte }.effects)
    }

    /** An undo then a redo is the same History again: the panel's Undo comes back and takes back only the second message. */
    @Test fun undoThenRedoBringsUndoBack() = runTest {
        val video = FakeVideosAskHost()
        val host = host(video)
        twoMessages(host)
        assertTrue(video.userUndo())
        assertFalse(host.canUndo)
        assertTrue(video.userRedo())
        host.projectChanged()
        assertTrue("the same History again", host.canUndo)
        assertEquals(EditorPanelUndo.Available, host.state.undo.value)
        host.undo()
        assertEquals(listOf("Senko Edit"), video.pastLabels)
        assertEquals(listOf("tint"), video.project.clips.first { it.id == matte }.effects)
        assertEquals(EditorPanelUndo.None, host.state.undo.value)
    }

    private suspend fun twoMessages(host: VideosEditorHost) {
        host.beginMessage()
        host.effect(matte, "tint")
        host.end()
        host.beginMessage()
        host.outline()
        host.effect(matte, "gaussian_blur")
        host.end()
    }

    /** Another writer's undo mid-message, right after Senko's own step, over an earlier message's "Senko Edit": the serial and
     *  the top label still match, the counts don't; Senko's next edit is refused and nothing is folded. */
    @Test fun outsideUndoMidMessageFoldsNothing() = runTest {
        val video = FakeVideosAskHost()
        val host = host(video)
        host.beginMessage()
        host.effect(matte, "tint")
        host.end()
        host.beginMessage()
        host.outline()
        host.effect(matte, "gaussian_blur")
        assertTrue(video.userUndo(force = true))
        host.outline()
        val refused = host.effect(matte, "sepia")
        assertFalse(refused.text, refused.success)
        host.end()
        assertEquals("the first message's step stays, nothing folded on it", listOf("Senko Edit"), video.pastLabels)
        assertEquals(listOf("tint"), video.project.clips.first { it.id == matte }.effects)
        assertFalse(host.canUndo)
        assertFalse(video.marked)
    }

    @Test fun squashRefusedKeepsSteps() = runTest {
        val video = FakeVideosAskHost()
        video.historyLimitTest(1)
        val host = host(video)
        host.beginMessage()
        host.effect(matte, "tint")
        host.effect(matte, "gaussian_blur")
        host.end()
        assertEquals("the trimmed History keeps Senko's last step, unfolded", listOf("Senko Edit"), video.pastLabels)
        assertTrue("squash" in video.log)
        assertFalse("no single-step Undo", host.canUndo)
        assertEquals(EditorPanelUndo.Unavailable("The video changed since, so Undo is off."), host.state.undo.value)
        assertFalse(video.busy)
        assertFalse(video.marked)
    }

    // Refusals

    @Test fun aFailedBatchLeavesNoPartialEdit() = runTest {
        val video = FakeVideosAskHost()
        val past = video.pastLabels
        val serial = video.serial
        val host = host(video)
        host.beginMessage()
        val result = host.edit("""[{"id":"effects.apply","params":{"clips":[$matte],"effect":"tint"}},{"id":"effects.nope","params":{}}]""")
        assertFalse(result.success)
        assertTrue(result.text, result.text.contains("Nothing was changed:"))
        assertTrue(result.text, result.text.contains("Command index:1 (effects.nope)"))
        assertTrue(result.text, result.text.contains("\"code\":\"edit_failed\""))
        host.end()
        assertEquals(past, video.pastLabels)
        assertEquals(serial, video.serial)
        assertEquals("the first command's tint did not stay", emptyList<String>(), video.effects)
        assertEquals(EditorPanelUndo.None, host.state.undo.value)
        assertFalse(video.marked)
        assertFalse(video.holding)
    }

    @Test fun refusedIdsNeverReachTheEngine() = runTest {
        val video = FakeVideosAskHost()
        val past = video.pastLabels
        val revision = video.revision
        val host = host(video)
        host.beginMessage()
        for (id in listOf("project.rename", "record.start", "multicam.switch", "edit.purge", "file.save", "edit.undo", "senko.x", "history.jump")) {
            val result = host.edit("""[{"id":"$id","params":{"name":"X"}}]""")
            assertFalse(result.success)
            assertTrue(result.text, result.text.contains("\"code\":\"not_allowed\"") && result.text.contains(id))
        }
        val bad = host.edit("not json")
        assertTrue(bad.text, bad.text.contains("\"code\":\"invalid\""))
        val other = host.handle("senko_other", "{}")
        assertTrue(other.text, other.text.contains("Use senko_videos"))
        host.end()
        assertEquals(0, host.batchesSent)
        assertEquals(0, host.holds)
        assertEquals(past, video.pastLabels)
        assertEquals(revision, video.revision)
    }

    // The transport while Senko edits

    /** Review Focus 4 (the host's half): playback started while Senko holds the editor runs on through Senko's reads and a
     *  selection-only step; Senko's change stops it (its picture is stale) and its frame waits for the release. */
    @Test fun senkosChangeStopsPlaybackAndParksItsFrame() = runTest {
        val video = FakeVideosAskHost()
        val host = host(video)
        host.beginMessage()
        host.deselect()
        assertTrue(video.holding)
        video.playing = true
        host.outline()
        host.deselect()
        assertTrue("reads and a selection leave playback running", video.playing)
        assertNull(video.parked)
        host.effect(matte, "tint")
        assertFalse("Senko's change stopped playback", video.playing)
        assertEquals("its frame waits for the release", 12L, video.parked)
        host.end()
        assertEquals(listOf("Senko Edit"), video.pastLabels)
    }

    // Closing mid-edit

    /** Review Focus 2: the editor closing (Done, the background past the bound) while Senko holds it squashes the message
     *  into its one step now and lets go; the message's own end finds nothing left; the host never holds again. */
    @Test fun closeMidEditSquashesAndReleases() = runTest {
        val video = FakeVideosAskHost()
        val past = video.pastLabels
        val host = host(video)
        host.beginMessage()
        host.effect(matte, "tint")
        host.effect(matte, "gaussian_blur")
        assertTrue(video.holding)
        host.abandon()
        assertTrue(host.detached)
        assertFalse(video.holding)
        assertFalse(video.busy)
        assertFalse(host.state.senkoEditing.value)
        assertEquals("squashed before the editor let go", past + "Senko Edit", video.pastLabels)
        assertEquals(EditorPanelUndo.Available, host.state.undo.value)
        assertFalse(video.marked)
        val late = host.effect(matte, "tint")
        assertFalse("a detached host never holds again: ${late.text}", late.success)
        assertTrue(late.text, late.text.contains("closed"))
        host.end(EditorMessageOutcome.STOPPED)
        assertEquals(past + "Senko Edit", video.pastLabels)
        assertFalse(video.holding)
        assertEquals(1, video.releases)
        // Nothing held: abandoning again is a no-op.
        host.abandon()
        assertEquals(past + "Senko Edit", video.pastLabels)
    }

    // The chat's senko-videos on the open project

    /** Review Focus 3: a senko-videos run from the panel's own chat during a message goes through the host: it lands in the
     *  message's one step, and a later user change still turns Undo off. */
    @Test fun aSenkoVideosRunDuringAMessageLandsInTheSameStep() = runTest {
        val video = FakeVideosAskHost()
        val past = video.pastLabels
        val host = host(video)
        val id = host.projectID
        assertNull("no message, no routing", VideosEditorHost.messageHost(id, CHAT))
        host.beginMessage()
        assertSame(host, VideosEditorHost.messageHost(id, CHAT))
        assertNull(VideosEditorHost.messageHost(id, "another-chat"))
        assertNull(VideosEditorHost.messageHost(id, null))
        host.effect(matte, "tint")
        val updates = VideoUpdates.changes.value
        val reply = shellMatte(video, host).getOrThrow()
        assertEquals("the shell reads the engine's answer", id.toString(), JSONObject(reply.toString(Charsets.UTF_8)).optString("projectId"))
        assertEquals("the host's own call posts nothing (the handler does, for the editor's refresh)", updates, VideoUpdates.changes.value)
        assertEquals(1, host.holds)
        assertEquals(1, host.marks)
        assertEquals("the editor shows the shell's write", video.revision, video.snapshot.optLong("revision"))
        host.outline()
        val after = host.effect(matte, "gaussian_blur")
        assertTrue("the shell's write is Senko's own: ${after.text}", after.success)
        host.end()
        assertNull("the message ended", VideosEditorHost.messageHost(id, CHAT))
        assertEquals("the shell's write is in the message's one step", past + "Senko Edit", video.pastLabels)
        assertEquals(EditorPanelUndo.Available, host.state.undo.value)
        assertTrue(video.user("sepia"))
        host.projectChanged()
        assertEquals(EditorPanelUndo.Unavailable("The video changed since, so Undo is off."), host.state.undo.value)
    }

    /** A senko-videos run as the message's first change takes the lock and the mark; the user's edit then waits. */
    @Test fun aSenkoVideosRunFirstTakesTheLock() = runTest {
        val video = FakeVideosAskHost()
        val past = video.pastLabels
        val host = host(video)
        host.beginMessage()
        shellMatte(video, host).getOrThrow()
        assertTrue(video.holding)
        assertTrue(host.state.senkoEditing.value)
        assertEquals(1, video.prepares)
        assertFalse("the user's edit waits", video.user("sepia"))
        shellMatte(video, host).getOrThrow()
        host.end()
        assertEquals("both writes are one step", past + "Senko Edit", video.pastLabels)
        assertEquals(EditorPanelUndo.Available, host.state.undo.value)
        host.undo()
        assertEquals(past, video.pastLabels)
        assertFalse(video.marked)
    }

    /** Another chat's write (or one with no session) while the host holds the project is refused busy, as the editor's lock
     *  refuses the user; with nothing held it goes to the engine as before, stays its own step, and Undo turns off. */
    @Test fun anotherSessionsRunWhileHeldIsRefusedBusy() = runTest {
        val video = FakeVideosAskHost()
        val past = video.pastLabels
        val host = host(video)
        host.beginMessage()
        assertEquals("not held yet: the engine", VideosOffloadHandler.Route.Engine,
            VideosOffloadHandler.route(listOf("run", host.projectID.toString(), "{}"), "another-chat"))
        host.effect(matte, "tint")
        assertTrue(VideosEditorHost.isHeld(host.projectID))
        for (session in listOf("another-chat", null)) {
            val refused = shellMatte(video, host, session)
            assertTrue(refused.isFailure)
            assertEquals("the handler and the host say the same busy", VideosEditorHost.BUSY, refused.exceptionOrNull()?.message)
        }
        host.end()
        assertFalse(VideosEditorHost.isHeld(host.projectID))
        assertEquals(past + "Senko Edit", video.pastLabels)
        assertEquals(EditorPanelUndo.Available, host.state.undo.value)
        shellMatte(video, host, "another-chat").getOrThrow()
        video.sync()
        host.projectChanged()
        assertEquals(past + listOf("Senko Edit", "New Color Matte"), video.pastLabels)
        assertEquals(EditorPanelUndo.Unavailable("The video changed since, so Undo is off."), host.state.undo.value)
        // Reads and other actions are never routed.
        assertEquals(VideosOffloadHandler.Route.Engine, VideosOffloadHandler.route(listOf("inspect", host.projectID.toString()), CHAT))
        assertEquals(VideosOffloadHandler.Route.Engine, VideosOffloadHandler.route(listOf("run", "not-a-uuid", "{}"), CHAT))
    }

    /** A second host on the same project never takes the routing from a first host whose message is running. */
    @Test fun routingStaysWithTheRunningMessagesHost() = runTest {
        val video = FakeVideosAskHost()
        val id = UUID.randomUUID()
        val first = host(video, projectID = id)
        first.beginMessage()
        val second = host(video, projectID = id)
        assertSame("the newer host doesn't steal the routing", first, VideosEditorHost.messageHost(id, CHAT))
        first.end()
        assertNull(VideosEditorHost.messageHost(id, CHAT))
        second.beginMessage()
        assertSame(second, VideosEditorHost.messageHost(id, CHAT))
        second.end()
        assertEquals(listOf(first, second), VideosEditorHost.attachedHosts(id))
    }

    /** Task 6's review lesson: a run that reaches the host after its message ended (the shell looked the host up, then Stop
     *  landed) is refused busy and never takes the project; one queued before the end is part of the message. */
    @Test fun aRunAfterItsMessageEndedNeverTakesTheProject() = runTest {
        val video = FakeVideosAskHost()
        val past = video.pastLabels
        val host = host(video)
        host.beginMessage()
        val looked = VideosOffloadHandler.route(listOf("run", host.projectID.toString(), "{}"), CHAT)
        assertEquals(VideosOffloadHandler.Route.Host(host), looked)
        host.end(EditorMessageOutcome.STOPPED)
        val args = listOf("run", host.projectID.toString(),
            JSONObject().put("version", video.version).put("id", "file.newColorMatte").put("params", JSONObject()).toString())
        val late = runCatching { host.agentRun(args) }
        assertTrue(late.isFailure)
        assertTrue(late.exceptionOrNull()?.message, late.exceptionOrNull()?.message.orEmpty().contains("busy"))
        assertFalse(video.holding)
        assertFalse(host.state.senkoEditing.value)
        assertEquals(0, host.holds)
        assertTrue(video.log.isEmpty())
        assertEquals(past, video.pastLabels)
        // Queued before the end: part of the message's one step.
        host.beginMessage()
        val queued = async(start = CoroutineStart.UNDISPATCHED) { host.agentRun(args) }
        host.endMessage(EditorMessageOutcome.STOPPED)
        queued.await()
        host.settled()
        assertEquals(past + "Senko Edit", video.pastLabels)
        assertEquals(EditorPanelUndo.Available, host.state.undo.value)
        assertFalse(video.holding)
    }

    /** A run refused by the agent's version check as the message's first change lets the editor go, and says stale. */
    @Test fun aStaleRunAsTheFirstChangeLetsTheEditorGo() = runTest {
        val video = FakeVideosAskHost()
        val host = host(video)
        host.beginMessage()
        val args = listOf("run", host.projectID.toString(),
            JSONObject().put("version", "v0").put("id", "file.newColorMatte").put("params", JSONObject()).toString())
        val refused = runCatching { host.agentRun(args) }
        assertTrue(refused.exceptionOrNull()?.message, refused.exceptionOrNull()?.message.orEmpty().startsWith("This project changed"))
        assertFalse(video.holding)
        assertFalse(video.marked)
        assertFalse(host.state.senkoEditing.value)
        host.end()
        assertEquals(emptyList<String>(), video.pastLabels)
    }

    // iOS fix round 1

    /** I1: a playhead the release commits (the user played during the message) is view state: the next message's edit
     *  without a read isn't refused stale. */
    @Test fun aPlayheadCommittedAtTheReleaseDoesNotMakeTheNextEditStale() = runTest {
        val video = FakeVideosAskHost()
        val past = video.pastLabels
        val host = host(video)
        host.beginMessage()
        host.effect(matte, "tint")
        host.end()
        // The user played during the message; the release commits where playback stopped.
        video.commitPlayhead(40)
        val squashed = video.serial
        host.beginMessage()
        val blurred = host.effect(matte, "gaussian_blur")
        assertTrue(blurred.text, blurred.success)
        assertEquals(0, host.staleRefusals)
        assertEquals(2, host.batchesSent)
        host.end()
        assertEquals(past + listOf("Senko Edit", "Senko Edit"), video.pastLabels)
        assertNotEquals(squashed, video.serial)
    }

    /** I1: a real user edit between messages still refuses Senko's edit without a read. */
    @Test fun aUserEditBetweenMessagesStillRefusesStale() = runTest {
        val video = FakeVideosAskHost()
        val host = host(video)
        host.beginMessage()
        host.effect(matte, "tint")
        host.end()
        assertTrue(video.user("sepia"))
        host.beginMessage()
        val refused = host.effect(matte, "gaussian_blur")
        assertFalse(refused.success)
        assertTrue(refused.text, refused.text.contains("stale_revision"))
        assertEquals(1, host.staleRefusals)
        host.end()
        assertFalse(video.marked)
        assertFalse(video.holding)
    }

    /** M4: Senko edits right after its own routed senko-videos run, without an outline: not refused against its own write. */
    @Test fun anEditAfterARoutedRunIsNotStale() = runTest {
        val video = FakeVideosAskHost()
        val past = video.pastLabels
        val host = host(video)
        host.beginMessage()
        host.outline()
        shellMatte(video, host).getOrThrow()
        val tinted = host.effect(matte, "tint")
        assertTrue(tinted.text, tinted.success)
        assertEquals(0, host.staleRefusals)
        host.end()
        assertEquals(past + "Senko Edit", video.pastLabels)
    }

    /** M3: after another writer's step on top of Senko's own, a routed run is refused (nothing more lands on it). */
    @Test fun aRoutedRunAfterAForeignStepIsRefused() = runTest {
        val video = FakeVideosAskHost()
        val host = host(video)
        host.beginMessage()
        host.effect(matte, "tint")
        video.outside()
        host.outline()
        val count = video.pastLabels.size
        val refused = shellMatte(video, host)
        assertTrue(refused.exceptionOrNull()?.message, refused.exceptionOrNull()?.message.orEmpty().contains("Stop editing"))
        assertEquals("nothing landed", count, video.pastLabels.size)
        host.end()
        assertFalse(video.marked)
    }

    /** M1: a host that let go of the project (closed mid-message) no longer takes its session's runs: they go to the engine
     *  as their own step. */
    @Test fun aDetachedHostDoesNotTakeRuns() = runTest {
        val video = FakeVideosAskHost()
        val past = video.pastLabels
        val host = host(video)
        host.beginMessage()
        host.effect(matte, "tint")
        host.abandon()
        assertNull(VideosEditorHost.messageHost(host.projectID, CHAT))
        assertFalse(VideosEditorHost.isHeld(host.projectID))
        assertEquals(VideosOffloadHandler.Route.Engine, VideosOffloadHandler.route(listOf("run", host.projectID.toString(), "{}"), CHAT))
        shellMatte(video, host).getOrThrow()
        assertEquals(past + listOf("Senko Edit", "New Color Matte"), video.pastLabels)
        val late = runCatching { host.agentRun(listOf("run", host.projectID.toString(), "{}")) }
        assertNotNull("a detached host refuses a run handed to it", late.exceptionOrNull())
        host.end(EditorMessageOutcome.STOPPED)
    }

    private companion object {
        const val CHAT = "videos-host-chat"

        /** iOS VideosEditorHost.promptTemplate, its line continuations joined. */
        val IOS_PROMPT_TEMPLATE = listOf(
            "You are inside the user's video project '{name}'. Change it only with senko_videos; never recreate it as a file or describe edits instead of making them, unless the user asks for a file. Read before you edit.",
            "senko_videos works on this project only:",
            "- outline: the project's size, frame rate and length, the playhead, the in/out range, the project's media (also what isn't on the timeline), the markers and every track with its clips (id, frames, media name, effects, transitions). Outlines are capped; the output says when it was cut.",
            "- inspect: clip (an id) gives that clip's speed, gain and effects with their current values; effect (an id such as \"gaussian_blur\") gives that effect's parameters with their ranges and choices. Use it before you change a setting or name an effect's parameter.",
            "- commands: the editing commands you may use and their fields (filter narrows them, such as \"timeline\" or \"effects\"; a list too long for fields gives names only, so filter it). enabled is about what the user has selected now.",
            "- edit: commands, a JSON array of FilmCraft editing commands {\"id\",\"params\"}, such as [{\"id\":\"effects.apply\",\"params\":{\"clips\":[12],\"effect\":\"gaussian_blur\"}}]. The batch is applied all or nothing. Put the edits for one request in one edit batch when you can. Times and durations take {\"frame\":48} or {\"seconds\":2}; a plain number is engine ticks, only for sending back one you read. Each batch starts with the Scope line's clips selected, or with nothing selected when it names none: for a command that works on the selection, run timeline.select on the right clips first in the same batch.",
            "The Scope line of the note about the project says what the request is about: a title, one or more clips, the in/out range or the whole sequence. Keep your changes inside it unless the user asks for more, and don't delete clips, titles or tracks beyond it: say what you left and why.",
            "You can't make new media: no generated video, pictures, music or voices. Work with the clips, titles, effects, transitions and audio already in the project. File, project and recording commands are not available.",
            "Edits go out at the revision you last read: when one is refused with stale_revision, the user or another tool changed the project, so read it again with outline before editing.",
            "Everything you change for one message is one step the user can undo. When you change the video, say in one or two sentences what you changed.",
            "Don't save the document's contents to memory unless the user asks.",
        ).joinToString("\n")
    }
}
