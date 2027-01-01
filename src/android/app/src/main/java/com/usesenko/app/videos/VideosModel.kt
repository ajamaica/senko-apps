package com.usesenko.app.videos

import android.app.Application
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.net.Uri
import androidx.annotation.StringRes
import androidx.compose.runtime.*
import androidx.compose.ui.graphics.ImageBitmap
import androidx.compose.ui.graphics.asImageBitmap
import androidx.lifecycle.AndroidViewModel
import androidx.lifecycle.viewModelScope
import com.usesenko.app.BuildConfig
import com.usesenko.app.R
import com.usesenko.app.videos.ask.VideoCommandStep
import com.usesenko.app.videos.ask.VideosAsk
import com.usesenko.app.videos.ask.VideosAskPanel
import com.usesenko.app.videos.ask.VideosAskScope
import com.usesenko.app.videos.ask.VideosEditorHost
import java.io.File
import java.util.UUID
import java.util.concurrent.Executors
import kotlinx.coroutines.*
import kotlinx.coroutines.flow.drop
import org.json.JSONArray
import org.json.JSONObject

data class VideoProject(val root: File, val name: String, val modified: Long, val duration: Double, val thumbnail: File)

/**
 * "Updated by Senko"'s run (V5 Task 9): the agent steps the banner reports, so its Undo can take the whole run back in one
 * History jump. Counted with `history.serial` (one per push, never on undo, redo, a jump or the limit's trim), since `past`
 * stops growing once History holds [HISTORY_LIMIT] steps. [firstPast]: `past`'s length before the run's first agent step
 * (`senkoFirstPast`), [startSerial] the serial then, [steps] the agent's pushes since (`senkoSteps`), [clean]: every History
 * change in the run was a push the serial counted. iOS twin: `VideoSenkoRun` in VideosModel.swift.
 */
data class VideoSenkoRun(val firstPast: Int, val startSerial: Long, val steps: Int, val clean: Boolean) {
    /** History's length, push counter and (when known) its step labels, oldest first, at one moment ([labels] null:
     *  unknown, the row check is skipped). */
    data class History(val past: Int, val serial: Long, val labels: List<String>? = null) {
        constructor(labels: List<String>, serial: Long) : this(labels.size, serial, labels)
        companion object {
            fun of(snapshot: JSONObject): History {
                val history = snapshot.optJSONObject("history")
                val past = history?.optJSONArray("past")
                return History((0 until (past?.length() ?: 0)).map { past!!.optString(it) }, history?.optLong("serial") ?: 0L)
            }
        }
    }
    /** What the banner's Undo does: jump to History row [Jump.index], or one `edit.undo` of the last step (as before V5). */
    sealed interface Undo {
        data class Jump(val index: Int) : Undo
        data object UndoLast : Undo
    }

    /** The banner's Undo at History [now]: a jump to the row before the run when every step since it began is the run's
     *  and that row is still on History; one Undo otherwise (a single step, a step nobody counted, an undo inside the run,
     *  or a run longer than what History still holds). */
    fun undo(now: History): Undo {
        if (!clean || steps < 2 || now.serial != startSerial + steps || now.past != minOf(HISTORY_LIMIT, firstPast + steps) || now.past - steps < 0)
            return Undo.UndoLast
        return Undo.Jump(now.past - steps)
    }

    companion object {
        /** FilmCraft keeps this many History steps in the apps; past it the oldest fall off the bottom. */
        const val HISTORY_LIMIT = 50

        /** The rows that were already on History are still there, below the new ones: with `trimmed` rows off the bottom
         *  (the cap), [latest]'s first `previous.past - trimmed` labels are [previous]'s last ones. An undo plus a push in
         *  one sync at the cap keeps the counts of a plain trim; the rows tell them apart (as far as labels can: an undone
         *  step put back under the same label, over rows that all share it, still looks the same). */
        private fun keptRows(previous: History, latest: History, pushes: Int): Boolean {
            val before = previous.labels ?: return true
            val after = latest.labels ?: return true
            val trimmed = maxOf(0, before.size + pushes - after.size)
            val kept = maxOf(0, before.size - trimmed)
            if (kept > after.size) return false
            return after.take(kept) == before.takeLast(kept)
        }

        /** The agent took History from [previous] to [latest]. [run] continues (the banner was still up at the agent's last
         *  revision); null starts a new run at [previous]. */
        fun next(run: VideoSenkoRun?, previous: History, latest: History): VideoSenkoRun {
            val pushes = maxOf(0L, latest.serial - previous.serial).toInt()
            val consistent = latest.serial >= previous.serial && latest.past == minOf(HISTORY_LIMIT, previous.past + pushes) &&
                keptRows(previous, latest, pushes)
            if (run == null) return VideoSenkoRun(previous.past, previous.serial, pushes, consistent)
            return run.copy(steps = run.steps + pushes, clean = run.clean && consistent)
        }
    }
}

/** The worker is the sole owner of its Rust session; no native calls on the UI thread. */
class VideosModel(application: Application) : AndroidViewModel(application) {
    private val worker = Executors.newSingleThreadExecutor().asCoroutineDispatcher()
    private var handle = 0L
    private var revision = 1L
    private var root: File? = null
    var projects by mutableStateOf(listOf<VideoProject>()); private set
    var snapshot by mutableStateOf(JSONObject()); private set
    var commands by mutableStateOf(JSONArray()); private set
    /** The paused still (full size, PNG). */
    var preview by mutableStateOf(ByteArray(0)); private set
    /** What the still was rendered for: `update()` re-renders only when this changes. */
    private var previewKey: PreviewKey? = null
    private data class PreviewKey(val revision: String?, val version: String?, val frame: Long, val gpu: Boolean, val hardwareDecoding: Boolean, val offline: List<String>)
    /** A small, latest-wins frame while the ruler is dragged; cleared once the full still lands. */
    var scrubImage by mutableStateOf<Bitmap?>(null); private set
    private var scrubWanted: Long? = null
    private var scrubJob: Job? = null
    private var scrubbing by mutableStateOf(false)
    /** Frames the playback cache holds at preview size, refreshed after a pause and after edits
     *  (the band behind the ruler while paused; playback reports its own range live). */
    var readyRanges by mutableStateOf(listOf<LongRange>()); private set
    /** DEBUG: every still and scrub render as (frame, size or null for full), the last 256, for tests. */
    internal val previewLog = ArrayDeque<Pair<Long, Int?>>()
    var busy by mutableStateOf(false); private set
    /** The editor refuses an edit now ([perform]'s guard): work is running (Ask Senko holding the editor among it) or a
     *  voice-over is recording. The Clip list's rows and its sliders, which write at once, are off while it holds. */
    val editsRefused: Boolean get() = VideoClipQuick.refusesEdits(busy, recordingSince != null)
    /** Counts pieces of work that finished, failed or were refused, so a control that wrote a value shows the project's
     *  again whether or not the write changed it (a refused or failed write changes nothing it observes). */
    var workSettled by mutableIntStateOf(0); private set
    /** Work that changes the project is running (see `perform`'s `edits`). */
    var editing by mutableStateOf(false); private set
    var error by mutableStateOf<String?>(null)
    var progress by mutableStateOf<Double?>(null); private set
    private val openState = mutableStateOf(false)
    /** A project is open. Opening one arms its inspector tab ([inspectorTabs]): the first refresh after it sets the tab. */
    var open: Boolean
        get() = openState.value
        private set(value) {
            openState.value = value
            mediaTrackID = null
            if (value) inspectorTabs.opened() else inspectorTabs.closed()
            // Item and clip ids restart per project: the last one's tiles must never show in the next.
            filmstrips.removeAll()
        }
    /** The tab a project opens on, and the tabs chosen per project this session (VideoInspectorTabMemory). */
    private val inspectorTabs = VideoInspectorTabMemory()
    var transferLabel by mutableStateOf<String?>(null); private set
    var transferProgress by mutableStateOf<Double?>(null); private set
    var cancellingTransfer by mutableStateOf(false); private set
    private var activeTransfer: VideoTransfer? = null
    var missingMedia by mutableStateOf(listOf<JSONObject>()); private set
    var scopes by mutableStateOf(JSONObject()); private set
    var multicam by mutableStateOf(JSONObject()); private set
    var conversionNotes by mutableStateOf<List<String>>(emptyList())
    var transcript by mutableStateOf(JSONObject()); private set
    var recordingSince by mutableStateOf<Long?>(null); private set
    private val capture = VideoVoiceCapture(application)
    private val speech = VideoSpeech(application)
    private var recordingFrame = 0L
    private var recordingTrackID: Long? = null
    private var manualTransferProgress = false
    var useGPU by mutableStateOf(false); private set
    var hardwareDecoding by mutableStateOf(true); private set
    /** The preview player (action 21 on the worker). Its flows are mirrored into Compose state below. */
    /** Test hook: SV_PLAY calls made so far (nothing may auto-play after open or import). */
    internal val playCalls = java.util.concurrent.atomic.AtomicInteger()
    val playback = VideoPlayback(application) { params ->
        if (BuildConfig.DEBUG) playCalls.incrementAndGet()
        JSONObject(native(NativeVideos.PLAY, params).toString(Charsets.UTF_8))
    }
    private var playbackActive by mutableStateOf(false)
    private var playbackClock by mutableLongStateOf(0L)
    /** The committed playhead; `frame` reads the playback clock while a preview plays. */
    private var committedFrame by mutableLongStateOf(0L)
    /** A paused playback frame that arrived while another action was running (or while Ask Senko holds the editor: the
     *  playhead commit waits for [askRelease], so Ask's next step isn't refused stale). */
    var pendingPlayhead: Long? = null
        private set
    /** Preparing, stalled or playing. */
    val isPlaying: Boolean get() = playbackActive.let { playback.isActive }
    val isHDR: Boolean get() = sequence.optJSONObject("settings")?.optJSONObject("color")?.optString("working")?.lowercase()?.contains("2100") == true
    fun exportHDR() = perform { transfer(text(R.string.videos_transfer_export_hdr)) { transfer ->
        sharing = withContext(worker) {
            val info = JSONObject(call(17, JSONObject().put("op", "renderInfo")).toString(Charsets.UTF_8))
            videoCheck(info.optBoolean("hdr"), R.string.videos_err_hdr_space)
            File(info.getString("path")).also { file -> VideoNativeEncoder.encode(file, info, useGPU, transfer, ::call, hdr = true, scale = 1.0) }
        }
    } }
    suspend fun cameraPreview(angle: Long, frame: Long): ByteArray = native(20, JSONObject().put("angle", angle).put("frame", frame))
    suspend fun keyframeCurve(base: JSONObject): JSONObject = JSONObject(native(17, JSONObject(base.toString()).put("op", "keyframeCurve")).toString(Charsets.UTF_8))
    private var externalChanges = false
    /** On-preview handles (V3): the paused playhead's item boxes, the selected item, the gesture (VideoPreviewModel.kt). */
    val previewTool: VideoPreviewModel = VideoPreviewModel(object : VideoPreviewHost {
        override val snapshot: JSONObject get() = this@VideosModel.snapshot
        override val isPlaying: Boolean get() = this@VideosModel.isPlaying
        override val sampling: Boolean get() = samplingId != null
        override val scrubbing: Boolean get() = this@VideosModel.scrubbing || scrubImage != null
        override val busy: Boolean get() = this@VideosModel.busy
        override val ticksPerFrame: Long get() = this@VideosModel.ticksPerFrame
        override suspend fun overlays(time: Long): String = native(17, JSONObject().put("op", "overlays").put("time", time)).toString(Charsets.UTF_8)
        override fun runSteps(steps: List<Pair<String, JSONObject>>) = runCommit(steps, null) {}
        /** A title being typed is written first; then, once the model is free, the steps run. [revision]: the revision a
         *  gesture's value was computed at: its absolute value would overwrite whatever another edit (the agent) did
         *  meanwhile, so the steps are dropped when the revision moved while they waited, unless only the model's own
         *  commands moved it (the title's text, its own last commit or select: [VideoPreviewModel.commitStands]). [done]
         *  gets whether the revision moved (false: dropped, refused or failed). */
        override fun runCommit(steps: List<Pair<String, JSONObject>>, revision: String?, done: (landed: Boolean) -> Unit) {
            // Refused while Ask Senko holds the editor: the wait below would land the gesture after the release.
            if (steps.isEmpty() || askHolding) { done(false); return }
            titles.settle()
            titles.afterCommands {
                viewModelScope.launch {
                    // A refresh may still be running (the tap's selection, the last commit): wait for it, never drop the edit.
                    while (this@VideosModel.busy && open) delay(30)
                    if (!open) { done(false); return@launch }
                    if (!previewTool.commitStands(revision)) { done(false); return@launch }
                    val before = previewTool.revision
                    val job = if (steps.size == 1) this@VideosModel.run(steps[0].first, steps[0].second) else this@VideosModel.runAll(steps)
                    job?.join()
                    done(previewTool.revision != before)
                }
            }
        }
        override fun togglePlay() = this@VideosModel.togglePlay()
        override fun openClipMenu(clip: Long): Boolean = timeline.openMenu(clip, preview = true)
    }, viewModelScope)
    /** What the editor's view keeps across arrangements (VideosLayout.kt): the mode last laid out, the wide inspector's
     *  tab, and the timeline's zoom and leading frame, so a fold, unfold, rotation or mode change keeps them. */
    val editorView = VideoEditorViewState()
    /** The arrangement the editor last laid out (VideosLayout.mode): mode-dependent menus and shortcuts read it. */
    var layoutMode: VideosLayoutMode
        get() = editorView.layoutMode
        set(value) { editorView.layoutMode = value }
    /** The wide inspector's tab; kept while the layout switches. A project opens on [VideoInspectorRules.initialTab] (its
     *  first refresh); a tab set after that is remembered for the project for this session. */
    var inspectorTab: VideoInspectorTab
        get() = editorView.inspectorTab
        set(value) { editorView.inspectorTab = value; inspectorTabs.chose(projectID, value) }
    /** The timeline's zoom factor (1: the whole sequence fits; 0.25…16). Reset when a project opens. */
    val timelineZoom: Double get() = editorView.timelineZoom
    /** The frame at the timeline viewport's leading edge. Reset when a project opens. */
    var timelineLeadingFrame: Long
        get() = editorView.timelineLeadingFrame
        set(value) { editorView.timelineLeadingFrame = value }
    /** The zoom buttons' and the pinch's one path: clamped, keeping frame [keepingFrameAt] in place (VideoEditorViewState). */
    fun setTimelineZoom(zoom: Double, keepingFrameAt: Long) = editorView.setTimelineZoom(zoom, keepingFrameAt)
    /** Titles (V3): add, type on the preview, the Title panel's commands (VideoTitleEditing.kt). */
    val titles: VideoTitleModel = VideoTitleModel(object : VideoTitleHost {
        override val snapshot: JSONObject get() = this@VideosModel.snapshot
        override val busy: Boolean get() = this@VideosModel.busy
        override val open: Boolean get() = this@VideosModel.open
        override val isPlaying: Boolean get() = this@VideosModel.isPlaying
        override val sampling: Boolean get() = samplingId != null
        override val ticksPerFrame: Long get() = this@VideosModel.ticksPerFrame
        override val nominalFps: Long get() = this@VideosModel.nominalFps
        override val frameSize: Pair<Double, Double> get() = this@VideosModel.frameSize
        override fun run(id: String, params: JSONObject, onSuccess: (() -> Unit)?) { this@VideosModel.run(id, params, onSuccess) }
        override fun runAll(steps: List<Pair<String, JSONObject>>) { this@VideosModel.runAll(steps) }
        override val askHolding: Boolean get() = this@VideosModel.askHolding
    }, previewTool, viewModelScope).also { previewTool.titles = it }
    /** The Title panel is the open form. */
    val titlePanelOpen: Boolean get() = titles.panelOpen
    /** Timeline (V3): trim, move, transitions and the Transition panel (VideoTimelineModel, below). */
    val timeline: VideoTimelineModel = VideoTimelineModel(object : VideoTimelineHost {
        override val snapshot: JSONObject get() = this@VideosModel.snapshot
        override val open: Boolean get() = this@VideosModel.open
        override val ticksPerFrame: Long get() = this@VideosModel.ticksPerFrame
        override fun afterSettling(action: () -> Unit) = titles.afterSettling(action)
        override fun timelinePicked() = previewTool.forceNextSync()
        override fun run(id: String, params: JSONObject, onSuccess: (() -> Unit)?) { this@VideosModel.run(id, params, onSuccess) }
        override val idle: Boolean get() = this@VideosModel.open && !busy && recordingSince == null
        override val askEntryEnabled: Boolean get() = this@VideosModel.askEntryEnabled
        override fun openAsk(clip: Long, preview: Boolean, afterMenu: Boolean) {
            val scope = askScope(clip, preview)
            if (afterMenu) { openAskAfterMenu(scope); return }
            // A title being typed is written first, so it lands before Senko's step.
            titles.settle()
            this@VideosModel.openAsk(scope)
        }
        override fun runClipSteps(steps: List<Pair<String, JSONObject>>, done: (succeeded: Boolean) -> Unit) {
            // Refused while Ask Senko holds the editor: the wait below would land the action after the release.
            if (askHolding) { done(false); return }
            viewModelScope.launch {
                while (busy && this@VideosModel.open) delay(30)
                if (!this@VideosModel.open) { done(false); return@launch }
                var succeeded = false
                runAll(steps) { succeeded = true }?.join()
                done(succeeded)
            }
        }
    })
    /** The Transition panel is the open form. */
    val transitionPanelOpen: Boolean get() = timeline.panelOpen
    /** Destination chosen in Media or by a timeline lane; null lets the media type choose. */
    var mediaTrackID: Long? by mutableStateOf(null)
    fun addMediaAtEnd(track: Long? = null, then: () -> Unit = {}) = timeline.addMediaAtEnd(track) { mediaTrackID = track; then() }
    fun mediaPlacement(item: Long, at: Long = frame): JSONObject = videoMediaPlacement(snapshot, item, at, mediaTrackID)
    fun placeMedia(item: Long) = runEdit("timeline.place", mediaPlacement(item))
    /** History (V4): this editor session's steps; a row's tap jumps there in one revision (VideoHistory.kt). */
    val history: VideoHistoryModel = VideoHistoryModel(object : VideoHistoryHost {
        override val snapshot: JSONObject get() = this@VideosModel.snapshot
        override val locked: Boolean get() = !open || busy || askHolding || recordingSince != null || timeline.pending
        override fun cancelPreviewGesture() { previewTool.cancelGesture(); abandonScrub() }
        override fun stopPlayback(): Long? = this@VideosModel.stopPlayback()
        override fun restorePlayhead(frame: Long) = commitPlayhead(frame)
        override fun afterSettling(action: () -> Unit) = titles.afterSettling(action)
        override fun runJump(steps: List<Pair<String, JSONObject>>) {
            perform(edits = true) {
                for ((id, params) in steps) {
                    if (id == VideoHistoryModel.JUMP_OP) this@VideosModel.snapshot = JSONObject(native(17, JSONObject(params.toString()).put("op", id)).toString(Charsets.UTF_8))
                    else executeKeepingPreview(id, params)
                }
                update()
            }
        }
    })
    /** The ruler and the playhead head (root coordinates): they keep scrubbing under a form that shows a mask, points or a
     *  title (a wide window's timeline stays in sight). UI geometry, not state. */
    internal var rulerBounds by mutableStateOf<androidx.compose.ui.geometry.Rect?>(null)
    /** Undo in the header: a typing session ends first (its text is one step), then the step is taken back. */
    fun undo() = titles.afterSettling { run("edit.undo") }
    /** Redo: the typing's own step clears the redo stack, so the redo runs only while there is still one to take. */
    fun redo() = titles.afterSettling { if (snapshot.optBoolean("canRedo")) run("edit.redo") }
    /** Every edit a control makes (the tool strip's and the Clip panel's Split and Delete, Place, a form's Apply, the
     *  nudges) goes through here: a title being typed, or a Title panel change still waiting, is written first. So a Split
     *  right after typing cuts a clip that already holds the new text. */
    fun runEdit(id: String, params: JSONObject = JSONObject(), onSuccess: (() -> Unit)? = null) = titles.runEdit(id, params, onSuccess)
    /** Sets clip [clip]'s volume (the clip a slider's drag started on): one `clip.audioGain` set (its links follow), one
     *  History step; nothing once the clip is gone, nor while edits are refused (both settle, so the slider re-reads). */
    fun setClipVolume(db: Double, clip: Long) = writeClipValue(VideoClipQuick.volumeStep(sequence, db, clip))
    /** Sets clip [clip]'s speed: one `clip.speedDuration` keeping that clip's direction, one History step; as above. */
    fun setClipSpeed(percent: Double, clip: Long) = writeClipValue(VideoClipQuick.speedStep(sequence, percent, clip))
    private fun writeClipValue(step: Pair<String, JSONObject>?) =
        VideoClipQuick.write(editsRefused, step, run = { id, params -> runEdit(id, params) }, settled = { workSettled += 1 })
    /** [runAll] after the title work settles, as [runEdit]. */
    fun runAllEdits(steps: List<Pair<String, JSONObject>>, onSuccess: (() -> Unit)? = null) = titles.afterSettling { runAll(steps, onSuccess) }
    /** Previous / next frame: the typing ends before the playhead leaves the title. */
    fun stepFrame(frames: Long) {
        // A frame step is a write: refused while Ask Senko holds the editor (the title queue would only defer it past the
        // release, on top of the playhead the person left).
        if (askHolding) return
        titles.afterSettling { run("playhead.step", JSONObject().put("frames", frames)) }
    }
    /** A ruler tap (or a drag the model never took): the typing ends before the playhead leaves the title. While Ask Senko
     *  holds the editor the tap moves the playhead as a scrub does: its commit waits for the release. */
    fun seek(frame: Long) {
        if (askHolding) { commitPlayhead(frame); return }
        titles.afterSettling { run("playhead.set", JSONObject().put("frame", frame)) }
    }
    // The open form (V4): a command form (the bottom panel on phones, landscape's side column, the inspector's Properties
    // in wide), the Title or Transition panel, or Editing tools. Kept here, not on the screen, so a layout change moves the
    // form without closing it, and a close ends its work at once (VideoFormOwner).

    private val chosen = mutableStateOf<JSONObject?>(null)
    /** The chosen command's form (null: none). Set it through [openCommand] or [closeCommand]. */
    val selectedCommand: JSONObject? get() = chosen.value
    /** The command was chosen in All editing commands: its raw generic form. */
    var commandAdvanced by mutableStateOf(false)
        private set
    private val tools = mutableStateOf(false)
    /** Editing tools are open (their sheet, or Properties in wide): a form like the commands. Closing them goes back to their
     *  first page. */
    var toolsOpen: Boolean
        get() = tools.value
        set(value) {
            if (value == tools.value) return
            tools.value = value
            if (!value) { toolsPage = ""; toolsSearch = ""; toolsForceReplacement = false }
            formChanged()
        }
    private val page = mutableStateOf("")
    /** Editing tools' page ("" the list; scopes, keyframes, multicam, tracking, speech, all): kept across a layout change.
     *  Another page (or the list) starts with fresh [toolsDrafts]. */
    var toolsPage: String
        get() = page.value
        set(value) {
            if (value == page.value) return
            page.value = value
            toolsDrafts = VideoToolsDrafts()
        }
    /** The open page's unfinished choices (a keyframe being edited, the cameras ticked, the menus): here, not in the page,
     *  so a layout change or an inspector tab showing the page in another host keeps them. */
    var toolsDrafts by mutableStateOf(VideoToolsDrafts())
        private set
    /** Missing media's "Allow a different take": kept while the tools stay open. */
    var toolsForceReplacement by mutableStateOf(false)
    /** All editing commands' search text. */
    var toolsSearch by mutableStateOf("")
    /** The open form and its generation (what the closing form ends, what owns a shape on the preview). */
    private val formOwner = VideoFormOwner(previewTool) {
        endSampling()
        if (titles.editing?.inline == false) titles.end()
        titles.flushWrite()
    }
    /** The open form's generation (VideoFormOwner): forms capture it when they appear. */
    val formGeneration: Int get() = formOwner.generation
    /** A form or Editing tools are open: the media list, timeline edits and History wait. */
    val formOpen: Boolean get() = titles.panelOpen || timeline.panelOpen || chosen.value != null || tools.value

    private val openPanel = mutableStateOf<String?>(null)
    /** The open Media or Clip panel ("media", "clip"); in wide they are inspector tabs. A form opened from the Clip panel
     *  goes back to it. */
    val panel: String? get() = openPanel.value
    /** What the open form tells its header; each form starts it afresh. */
    internal val formHeader = VideoFormHeader()
    /** The open form holds a change that isn't in the project: Undo and Redo wait, which could take away what the change is
     *  for, and nothing opens in its place. */
    val formChangeWaits: Boolean get() = formOpen && formHeader.changed

    /** Undo and Redo, in the bar and for the keys: they wait for the work running and for a form's change. */
    val canUndo: Boolean get() = !editsRefused && !formChangeWaits && snapshot.optBoolean("canUndo")
    val canRedo: Boolean get() = !editsRefused && !formChangeWaits && snapshot.optBoolean("canRedo")

    /** Into wide, what was up moves to the inspector: its tab shows it ([history]: the History sheet was open). */
    fun enterWide(history: Boolean) {
        inspectorTab = VideoInspectorRules.tabEnteringWide(inspectorTab, history, formOpen, panel)
        openPanel.value = null
    }

    /** Opens a command's form in place of whatever is open. */
    fun choose(id: String) {
        closeForms()
        openCommand(command(id))
    }

    /** The engine's command [id], null when it has none. */
    fun command(id: String): JSONObject? = commands.objects().firstOrNull { it.optString("id") == id }

    /** Opens Editing tools in place of whatever is open. */
    fun openTools() {
        closeForms()
        toolsOpen = true
    }

    /** The Media or the Clip panel; in wide its inspector tab. */
    fun show(name: String) {
        if (layoutMode == VideosLayoutMode.WIDE) {
            if (name == VideoPanels.CLIP) closeForms()
            inspectorTab = VideoInspectorRules.tab(name)
        } else {
            closeForms()
            openPanel.value = name
        }
    }

    /** Close and Cancel: what is on top closes, back to what it was opened from. */
    fun closeTop() {
        when {
            titles.panelOpen || timeline.panelOpen || chosen.value != null -> closeCommand()
            tools.value -> toolsOpen = false
            else -> openPanel.value = null
        }
    }

    /** Closes every form, Editing tools and the Media and Clip panels. */
    fun closeForms() {
        closeCommand()
        toolsOpen = false
        openPanel.value = null
    }

    /** Opens [tool]'s form ([advanced]: its raw form, from All editing commands) in place of the open form or tools. */
    fun openCommand(tool: JSONObject?, advanced: Boolean = false) {
        titles.closePanel(); timeline.closePanel()
        commandAdvanced = advanced
        closeTools()
        chosen.value = tool
        formChanged()
    }

    /** Closes the open form: a command's, the Title or the Transition panel. */
    fun closeCommand() {
        titles.closePanel(); timeline.closePanel()
        chosen.value = null
        formChanged()
    }

    /** Editing tools close without telling the open form (the caller does): back to their first page, no search. */
    private fun closeTools() { tools.value = false; toolsPage = ""; toolsSearch = ""; toolsForceReplacement = false }

    /** The open form may have changed: when it did, the closing form's eyedropper, Title typing and mask or points end at
     *  once (whichever host showed it), and in wide the inspector turns to Properties for the new one. */
    private fun formChanged() {
        val key = VideoFormOwner.key(titles.panelOpen, timeline.panelOpen, chosen.value?.optString("id"), tools.value)
        if (!formOwner.update(key)) return
        formHeader.reset()
        if (key != null && layoutMode == VideosLayoutMode.WIDE) inspectorTab = VideoInspectorTab.PROPERTIES
    }

    init {
        // The Title and Transition panels take the open form's place: the command and the tools close.
        titles.onPanelChange = {
            if (titles.panelOpen) { timeline.closePanel(); chosen.value = null; closeTools() }
            formChanged()
        }
        timeline.onPanelChange = {
            if (timeline.panelOpen) { titles.closePanel(); chosen.value = null; closeTools() }
            formChanged()
        }
    }

    /** The forms' "Exact values" disclosure: collapsed until opened, then kept open for this session. */
    var exactValuesExpanded by mutableStateOf(false)
    /** Effect controls' effect picked in its menu, for the clip it was picked on (null: the form's default). */
    var effectFormChoice by mutableStateOf<Pair<Long, Int>?>(null)
    /** The preview's handles show (an item selected on the picture, paused). */
    val previewToolActive: Boolean get() = previewTool.toolActive
    /** "Updated by Senko" steps aside while the preview's handles show (it would sit on them, at the top of the monitor);
     *  transfers and exports keep showing their progress. */
    val showsSenkoNotice: Boolean get() = senkoUpdate && !previewToolActive
    init {
        // The agent (senko-videos) edited a project: refresh, stopping playback if it changed.
        viewModelScope.launch { VideoUpdates.changes.drop(1).collect { syncFromEngine() } }
        viewModelScope.launch { playback.phase.collect { playbackActive = playback.isActive } }
        viewModelScope.launch { playback.clockFrame.collect { playbackClock = it } }
        playback.onStop = { frame ->
            // A failure is surfaced once, here; the playhead commit may be replayed later.
            (playback.phase.value as? VideoPlayback.Phase.Failed)?.let { error = it.message }
            commitPlayhead(frame)
        }
    }
    var sharing by mutableStateOf<File?>(null)
    /** What happens to [sharing] once it is ready: the share sheet, or Save to Files. */
    var sharingKind by mutableStateOf(VideoShareKind.SHARE); private set
    /** The format of the export being shared (Save to Files proposes its type). */
    var sharingFormat by mutableStateOf(VideoShareFormat.H264); private set
    /** "Updated by Senko": the agent changed the open project. Dismisses itself after `VideosChrome.SENKO_BANNER_MILLIS`. */
    var senkoUpdate by mutableStateOf(false); private set
    private var senkoUpdateJob: Job? = null
    /** The revision the agent's change left: the banner (and its Undo) stays only while the project is still there, so
     *  its Undo can never take back an edit of the person's own. Selection and playhead moves carry it forward. */
    private var senkoRevision: String? = null
    /** The agent steps the banner reports (V5 Task 9): its Undo takes them all back when nothing else came between. */
    private var senkoRun: VideoSenkoRun? = null
    /** Test seam: how long the banner stays. */
    internal var senkoBannerMillis = VideosChrome.SENKO_BANNER_MILLIS
    /** The last edit failed and left the project unsaved: the title row says "Not saved" until an edit saves. */
    var saveFailed by mutableStateOf(false); private set
    val sequence: JSONObject get() = snapshot.optJSONObject("sequence") ?: JSONObject()
    val ticksPerFrame: Long get() {
        val rate = sequence.optJSONObject("settings")?.optJSONObject("frame_rate")
        return 254_016_000_000L * (rate?.optLong("den", 1) ?: 1).coerceAtLeast(1) / (rate?.optLong("num", 30) ?: 30).coerceAtLeast(1)
    }
    /** The playhead: the playback clock while playing, else the committed frame. The Compose
     *  mirrors are read so composables follow the flows. */
    val frame: Long get() = if (playbackActive.let { playback.isActive }) playbackClock.let { playback.clockFrame.value } else committedFrame
    /** Test seam: the playhead shows [frame] (a playback tick) without an engine command. */
    @androidx.annotation.VisibleForTesting internal fun showFrameForTest(frame: Long) { committedFrame = frame }
    fun setGPU(enabled: Boolean) = perform {
        if (enabled) videoCheck(JSONObject(native(17, JSONObject().put("op", "gpu")).toString(Charsets.UTF_8)).optBoolean("available"), R.string.videos_err_gpu)
        useGPU = enabled; update()
    }
    val tracks: List<JSONObject> get() = sequence.optJSONArray("video").objects() + sequence.optJSONArray("audio").objects()
    val selected: JSONObject? get() = tracks.flatMap { it.optJSONArray("items").objects() }.firstOrNull { clip -> sequence.optJSONArray("selection").longs().contains(clip.optLong("clip")) }
    val media: List<JSONObject> get() {
        fun visit(node: JSONObject): List<JSONObject> = node.optJSONArray("children").objects().flatMap { if (it.has("children")) visit(it) else listOf(it) }
        return visit(snapshot.optJSONObject("project")?.optJSONObject("root") ?: JSONObject()).filter { it.optString("type") != "Sequence" } // l10n-ok: an engine type
    }
    private fun directory() = File(getApplication<Application>().filesDir, "Videos").apply { mkdirs() } // l10n-ok: a folder name
    /** A string resource in the app's language. */
    private fun text(@StringRes id: Int, vararg args: Any): String = getApplication<Application>().getString(id, *args)
    /** What an error dialog says for [e]: a [VideoUserError]'s translated text, else the exception's (engine) message. */
    private fun message(e: Exception): String =
        (e as? VideoUserError)?.let { text(it.text, *it.args) } ?: e.localizedMessage ?: text(R.string.videos_err_update)
    /** [expected]: the revision the call is checked against (Ask Senko's last read); null: the last one this session saw. */
    private fun call(action: Int, input: JSONObject = JSONObject(), expected: Long? = null): ByteArray {
        val result = NativeVideos.call(action, handle, expected ?: revision, input.toString().toByteArray())
        check(result.status == 0) { result.bytes.toString(Charsets.UTF_8).ifEmpty { text(R.string.videos_err_engine) } }
        if (action == 1 || action == 2 || action == 15) handle = result.session
        if (result.revision != 0L) revision = result.revision
        return result.bytes
    }
    private suspend fun native(action: Int, input: JSONObject = JSONObject(), expected: Long? = null) = withContext(worker) { call(action, input, expected) }
    /** Serializes engine work. Work that may change the project stops playback first and commits the
     *  playhead where playback was ([stopsPlayback]); reads and refreshes leave it playing. */
    /** Returns the work's job (null when it did not start: busy or recording). */
    /** [edits]: the work changes the project (the title row says "Editing…" while it runs); moving the playhead, selecting,
     *  reading, exporting and refreshing do not. */
    private fun perform(allowRecording: Boolean = false, stopsPlayback: Boolean = true, edits: Boolean = false, onSuccess: (() -> Unit)? = null, action: suspend () -> Unit): Job? {
        if (busy || (recordingSince != null && !allowRecording)) { workSettled += 1; return null }
        val playbackFrame = if (stopsPlayback) stopPlayback() else null
        busy = true
        editing = edits
        return viewModelScope.launch {
            try {
                if (playbackFrame != null) setPlayhead(playbackFrame)
                action(); onSuccess?.invoke()
            } catch (e: CancellationException) { /* Cancelling a transfer is a normal user action. */ }
            catch (e: Exception) {
                error = message(e)
                // An edit that failed after changing the project (its save failed) leaves it unsaved.
                if (open && runCatching { JSONObject(native(3).toString(Charsets.UTF_8)).optJSONObject("project")?.optBoolean("dirty") == true }.getOrDefault(false)) saveFailed = true
            }
            catch (e: LinkageError) { error = text(R.string.videos_err_engine_missing, e.localizedMessage.orEmpty()) }
            finally { finishWork() }
        }
    }
    /** Work is over: the model is free again, and a playhead commit or an outside change that waited for it goes out. */
    private fun finishWork() {
        busy = false; editing = false
        workSettled += 1
        val pending = pendingPlayhead
        if (pending != null) { pendingPlayhead = null; commitPlayhead(pending) }
        else if (externalChanges) { externalChanges = false; syncFromEngine() }
    }
    private suspend fun setPlayhead(frame: Long) = executeKeepingPreview("playhead.set", JSONObject().put("frame", frame))
    /** Runs [id]; for a picture-neutral command the still's key follows the new revision, so
     *  `update()` re-renders only when the frame moved (selecting a clip renders nothing). */
    private suspend fun executeKeepingPreview(id: String, params: JSONObject) {
        val revision = snapshot.text("revision"); val version = snapshot.text("version")
        snapshot = JSONObject(native(5, JSONObject().put("id", id).put("params", params)).toString(Charsets.UTF_8))
        previewTool.noteOwnRevision(revision, snapshot.text("revision"))
        if (id in pictureNeutral && senkoUpdate && senkoRevision == revision) senkoRevision = snapshot.text("revision")
        val key = previewKey
        if (id in pictureNeutral && key != null && key.revision == revision && key.version == version)
            previewKey = key.copy(revision = snapshot.text("revision"), version = snapshot.text("version"))
    }
    /** Play from the playhead (the start once it reached the end); while preparing, stalled or
     *  playing, stop and commit the playhead where playback was. */
    fun togglePlay() {
        // Typing a title: its pending text is sent once and the session ends; playback starts after it lands.
        if (titles.deferUntilSettled { togglePlay() }) return
        // Starting (or stopping) playback drops a preview gesture without committing it.
        previewTool.cancelGesture()
        abandonScrub()
        stopPlayback()?.let { commitPlayhead(it); return }
        // Transport stays usable while Ask Senko holds the editor: playback only reads; the stop's commit waits.
        if (!open || (busy && !askHolding) || recordingSince != null) return
        val last = sequence.optLong("durationFrames") - 1
        if (last < 0) return
        val start = if (frame >= last) 0 else frame.coerceAtLeast(0)
        playback.gpu = useGPU
        val token = playback.begin(start)
        viewModelScope.launch {
            playback.launch(token, start)
            (playback.phase.value as? VideoPlayback.Phase.Failed)?.let { error = it.message }
        }
    }
    /** Stops playback without committing, returning the frame playback reached. */
    private fun stopPlayback(): Long? {
        if (!playback.isActive) return null
        return playback.stop().also { committedFrame = it }
    }
    fun pausePlayback() { stopPlayback()?.let { commitPlayhead(it) } }
    private fun commitPlayhead(frame: Long) {
        val clamped = frame.coerceAtMost(sequence.optLong("durationFrames") - 1).coerceAtLeast(0)
        committedFrame = clamped
        if (!open || recordingSince != null) return
        if (busy) { pendingPlayhead = clamped; return }
        perform { setPlayhead(clamped); update() }
    }
    private suspend fun list() = withContext(worker) {
        // A delete the app did not finish (killed mid-removal): the folder was already out of the library.
        directory().listFiles().orEmpty().filter { it.name.startsWith(DELETING_PREFIX) }.forEach { it.deleteRecursively() }
        directory().listFiles().orEmpty().mapNotNull { folder ->
            val file = File(folder, "project.fcproj")
            if (!file.isFile || file.length() > 16 shl 20) null else runCatching {
                UUID.fromString(folder.name)
                val bytes = file.readBytes()
                val value = JSONObject(bytes.toString(Charsets.UTF_8))
                val sequence = value.optJSONObject("project")?.optJSONObject("items")?.optJSONObject(value.optJSONObject("view")?.optLong("active_sequence").toString())?.optJSONObject("kind")?.optJSONObject("Sequence") // l10n-ok: an engine key
                val clips = (sequence?.optJSONArray("video_tracks").objects() + sequence?.optJSONArray("audio_tracks").objects()).flatMap { it.optJSONArray("items").objects() }
                val duration = clips.maxOfOrNull { (it.optDouble("start") + it.optDouble("duration")) / 254_016_000_000 } ?: 0.0
                val version = java.security.MessageDigest.getInstance("SHA-256").digest(bytes).joinToString("") { "%02x".format(it) }
                VideoProject(folder, value.optJSONObject("project")?.optString("name").orEmpty(), file.lastModified(), duration.coerceAtLeast(0.0), File(folder, "thumbnail-$version.png"))
            }.getOrNull()
        }.sortedByDescending { it.modified }
    }
    fun refresh() {
        // UI-test seam (DEBUG only, `adb shell run-as com.usesenko.app touch files/videos-ui-fixture`):
        // opens a fresh "Transport fixture" (1280x720 at 24 fps, a 6 s matte under a 2 s title,
        // playhead at 12), replacing the previous one. iOS: `-videosUITestFixture YES`.
        if (BuildConfig.DEBUG && !open && File(getApplication<Application>().filesDir, "videos-ui-fixture").exists()) { perform { openFixture() }; return }
        perform(stopsPlayback = false) { projects = list() }
    }
    private suspend fun openFixture() {
        val name = "Transport fixture" // l10n-ok: a DEBUG test fixture
        // Also the fixtures a rename test left behind ("Transport fixture 2").
        list().filter { it.name.startsWith(name) }.forEach { old -> withContext(worker) { old.root.deleteRecursively() } }
        val folder = withContext(worker) { File(directory(), UUID.randomUUID().toString()) }
        fun edit(id: String, params: JSONObject) = call(5, JSONObject().put("id", id).put("params", params)).toString(Charsets.UTF_8).let(::JSONObject)
        snapshot = withContext(worker) {
            call(1, JSONObject().put("root", folder.path).put("params", JSONObject().put("name", name).put("width", 1280).put("height", 720).put("fps", 24).put("video", 2).put("audio", 1)))
            val matte = edit("file.newColorMatte", JSONObject().put("color", "#b5633d").put("seconds", 6)).getJSONObject("output").getLong("item")
            edit("timeline.place", JSONObject().put("item", matte).put("track", "V1").put("audio", false))
            edit("playhead.set", JSONObject().put("frame", 0))
            edit("graphics.newText", JSONObject().put("text", "Senko") // l10n-ok: the fixture's title
                                .put("size", 72).put("seconds", 2).put("position", JSONArray(listOf(640, 360))))
            edit("playhead.set", JSONObject().put("frame", 12))
        }
        root = folder; open = true; update()
        debugSeams()
    }
    /** DEBUG seams for the preview tests: marker `files/videos-ui-animated-title` animates the title's position with two
     *  keyframes (frame 0 → x 520, frame 24 → x 760, so it stands where it was at frame 12) for a motion path.
     *  iOS: `-videosUITestAnimatedTitle YES`. */
    private suspend fun debugSeams() {
        if (!BuildConfig.DEBUG || !File(getApplication<Application>().filesDir, "videos-ui-animated-title").exists()) return
        // The refresh `update()` started may still be reading: wait for its overlays.
        repeat(200) { if (previewTool.overlays.none { it.isLayer }) { previewTool.refreshOverlays(); delay(25) } }
        val title = previewTool.overlays.firstOrNull { it.isLayer } ?: return
        val effect = title.effectIndex ?: return
        for ((frame, x) in listOf(0L to 520.0, 24L to 760.0)) {
            snapshot = JSONObject(native(5, JSONObject().put("id", "effects.setParam").put("params", JSONObject().put("clip", title.clip).put("effect", effect)
                .put("param", "position").put("value", JSONArray().put(x).put(360.0)).put("time", frame * ticksPerFrame).put("keyframe", true))).toString(Charsets.UTF_8))
        }
        update()
    }
    private fun syncFromEngine() {
        if (busy) { externalChanges = true; return }
        perform(stopsPlayback = false) {
            if (open) {
                val latest = JSONObject(native(3).toString(Charsets.UTF_8))
                if (latest.optLong("revision") != snapshot.optLong("revision") || latest.optString("version") != snapshot.optString("version")) {
                    // The banner still up at the agent's last revision: this change continues its run (`update` ends it).
                    val previous = snapshot; val run = continuingSenkoRun
                    // Another editor (the agent) changed the project: playback shows a stale snapshot.
                    val stopped = stopPlayback()
                    if (stopped != null) setPlayhead(stopped) else snapshot = latest
                    update()
                    showSenkoUpdate(VideoSenkoRun.next(run, VideoSenkoRun.History.of(previous), VideoSenkoRun.History.of(snapshot)))
                }
            } else projects = list()
        }
    }
    fun create(name: String, preset: String, fps: Int) = perform {
        previewTool.reset(); timeline.reset(); editorView.resetTimeline()
        val folder = withContext(worker) { File(directory(), UUID.randomUUID().toString()) }
        try {
            snapshot = JSONObject(native(1, JSONObject().put("root", folder.path).put("params", JSONObject()
                .put("name", name.ifBlank { text(R.string.videos_untitled) }).put("preset", preset)
                .put("fps", fps).put("video", 3).put("audio", 3))).toString(Charsets.UTF_8))
            root = folder; open = true; update()
        } catch (e: Exception) { withContext(worker) { if (handle == 0L) folder.deleteRecursively() }; throw e }
    }
    /** Removes a project's folder with its imported media. Never the one that is open. */
    fun delete(project: VideoProject) = perform {
        withContext(worker) {
            videoCheck(root?.canonicalPath != project.root.canonicalPath && project.root.parentFile?.canonicalPath == directory().canonicalPath, R.string.videos_err_close_first)
            videoCheck(project.root.deleteRecursively(), R.string.videos_err_delete)
        }
        projects = list()
    }
    fun open(project: VideoProject) = perform {
        previewTool.reset(); timeline.reset(); editorView.resetTimeline()
        snapshot = JSONObject(native(2, JSONObject().put("root", project.root.path)).toString(Charsets.UTF_8))
        root = project.root; open = true; update()
        debugSeams()
    }
    private suspend fun update() {
        // A project that just opened takes its inspector tab, once (never on a fold, rotation or later refresh).
        if (open) inspectorTabs.apply(projectID, tracks.any { it.optJSONArray("items").objects().isNotEmpty() }) { editorView.inspectorTab = it }
        commands = JSONArray(native(4).toString(Charsets.UTF_8))
        // The committed playhead: `frame` reads the playback clock while a preview plays.
        val still = sequence.optLong("playhead") / ticksPerFrame.coerceAtLeast(1)
        // While Ask Senko holds the editor, a playhead the person moved waits uncommitted: Ask's refresh keeps it shown, and
        // the still is rendered there, not at the engine's playhead.
        val shown = if (askHolding) pendingPlayhead ?: (if (scrubbing) committedFrame else still) else still
        committedFrame = shown
        missingMedia = JSONArray(native(17, JSONObject().put("op", "offline")).toString(Charsets.UTF_8)).objects()
        hardwareDecoding = JSONObject(native(17, JSONObject().put("op", "hwDecoding")).toString(Charsets.UTF_8)).optBoolean("on", hardwareDecoding)
        // The still costs a full render: skip it when nothing it shows changed (the revision or
        // saved version, the playhead, the renderer and decoder, which media is offline).
        // Picture-neutral commands carry the key forward (`executeKeepingPreview`). An unknown
        // revision always renders; the version also tells one project from another.
        val key = PreviewKey(snapshot.text("revision"), snapshot.text("version"), shown, useGPU, hardwareDecoding, missingMedia.map { canonical(it) }.sorted())
        if (key != previewKey || key.revision == null || preview.isEmpty()) {
            preview = renderStill(shown, null)
            previewKey = key
        }
        if (!scrubbing) scrubImage = null
        if (snapshot.optJSONObject("project")?.optBoolean("dirty") != true) saveFailed = false
        // Any other edit (the person's own, an undo, a rename) ends "Updated by Senko".
        if (senkoUpdate && snapshot.text("revision") != senkoRevision) dismissSenkoUpdate()
        playback.clearFrame()
        refreshReadyRanges()
        previewTool.snapshotChangedLater()
    }
    private suspend fun renderStill(frame: Long, size: Int?): ByteArray {
        val input = JSONObject().put("frame", frame).put("gpu", useGPU)
        if (size != null) input.put("size", size)
        if (BuildConfig.DEBUG) { previewLog.addLast(frame to size); while (previewLog.size > 256) previewLog.removeFirst() }
        return native(6, input)
    }
    /** The paused ready band: host op `readyRanges` for every step from the preview edge down to
     *  the edge the last playback reached (slow devices lower it mid-run), merged. A failure only
     *  hides the band. Skipped while playback runs: the band shows the live range then, and each
     *  scan holds the frame cache's lock the display thread reads frames under. The stop's
     *  playhead commit refreshes it. */
    private suspend fun refreshReadyRanges() {
        if (playback.isActive) return
        val floor = minOf(playback.maxEdge.value, VideoPlayback.PREVIEW_EDGE)
        val found = mutableListOf<LongRange>()
        for (edge in VideoPlayback.SCALE_STEPS) {
            if (edge > VideoPlayback.PREVIEW_EDGE || edge < floor) continue
            val reply = try { JSONObject(native(17, JSONObject().put("op", "readyRanges").put("maxEdge", edge)).toString(Charsets.UTF_8)) }
                catch (e: CancellationException) { throw e } catch (e: Exception) { continue }
            val ranges = reply.optJSONArray("ranges") ?: continue
            for (index in 0 until ranges.length()) {
                val pair = ranges.optJSONArray(index) ?: continue
                if (pair.length() == 2 && pair.optLong(0) <= pair.optLong(1)) found += pair.optLong(0)..pair.optLong(1)
            }
        }
        val merged = mergeRanges(found)
        if (merged != readyRanges) readyRanges = merged
    }
    /** Ruler drag: shows a small frame at [frame], latest wins (one render in flight, the newest
     *  request runs next). Playback stops without committing; [endScrub] commits the playhead, on
     *  release or when the gesture is cancelled. Returns whether the scrub was taken (not while busy). */
    fun scrub(frame: Long): Boolean {
        // While Ask Senko holds the editor the ruler still scrubs (previews are reads); the release's commit waits.
        if (!open || (busy && !askHolding) || recordingSince != null) return false
        // The playhead moves away from the title being typed: its session ends first.
        if (titles.editing != null) { titles.end(); return false }
        stopPlayback()
        scrubbing = true
        committedFrame = frame
        if (scrubJob != null) { scrubWanted = frame; return true }
        // The first touch renders at once; moves during that render keep only the newest frame.
        scrubJob = viewModelScope.launch {
            var next: Long? = frame
            while (next != null) {
                val wanted: Long = next
                val image = try {
                    val bytes = renderStill(wanted, SCRUB_EDGE)
                    withContext(Dispatchers.Default) { BitmapFactory.decodeByteArray(bytes, 0, bytes.size) }
                } catch (e: CancellationException) { throw e } catch (e: Exception) { null }
                if (scrubbing && image != null) scrubImage = image
                next = scrubWanted; scrubWanted = null
            }
            scrubJob = null
        }
        return true
    }
    /** The drag ended (released or cancelled): no more small frames, and the playhead commits at
     *  [frame]. The small frame stays until `update()` lands the full still. Only the first call
     *  after a scrub acts, so a release and a cancellation for the same drag commit once. A drag
     *  cut off while the model is busy (its gesture cancelled) ends here too: the commit waits as
     *  the pending playhead and lands when the running action finishes. */
    fun endScrub(frame: Long): Boolean {
        if (!scrubbing) return false
        scrubbing = false; scrubWanted = null
        commitPlayhead(frame)
        return true
    }
    /** Safety net for a drag that never reported its end: drop the scrub state and small frame. */
    private fun abandonScrub() {
        if (!scrubbing && scrubImage == null) return
        scrubbing = false; scrubWanted = null; scrubImage = null
    }
    /** Platform (MediaCodec) decoding for playback and export; sources reopen with the new choice. */
    fun setHardwareDecodingEnabled(enabled: Boolean) = perform {
        hardwareDecoding = JSONObject(native(17, JSONObject().put("op", "hwDecoding").put("on", enabled)).toString(Charsets.UTF_8)).getBoolean("on")
        update()
    }
    private suspend fun transfer(label: String, action: suspend (VideoTransfer) -> Unit) {
        val transfer = VideoTransfer()
        activeTransfer = transfer; transferLabel = label; cancellingTransfer = false
        val poll = viewModelScope.launch { while (isActive) { if (!manualTransferProgress) transferProgress = transfer.fraction; delay(150) } }
        try { action(transfer) }
        catch (error: Exception) { if (cancellingTransfer) throw CancellationException("Transfer cancelled."); throw error }
        finally { poll.cancel(); activeTransfer = null; transferLabel = null; transferProgress = null; cancellingTransfer = false; manualTransferProgress = false; transfer.close() }
    }
    fun cancelTransfer() { cancellingTransfer = true; activeTransfer?.cancel(); speech.cancel(); viewModelScope.launch { runCatching { native(12) } } }
    fun startRecording() = perform {
        videoCheck(open, R.string.videos_err_open_first)
        recordingFrame = frame
        recordingTrackID = mediaTrackID
        snapshot = JSONObject(native(5, JSONObject().put("id", "playhead.set").put("params", JSONObject().put("frame", recordingFrame))).toString(Charsets.UTF_8))
        withContext(worker) { capture.start() }
        recordingSince = System.currentTimeMillis()
    }
    fun stopRecording() = perform(allowRecording = true, edits = true) {
        val file = try { withContext(worker) { capture.stop() } } finally { recordingSince = null }
        if (file == null) return@perform
        try { transfer(text(R.string.videos_transfer_voice_over)) { transfer ->
            withContext(worker) {
                val name = "${UUID.randomUUID()}__voice-over.wav"
                val destination = File(File(checkNotNull(root), "assets"), name)
                try {
                    file.inputStream().use { transfer.copy(it, destination, file.length()) }
                    snapshot = JSONObject(call(7, JSONObject().put("name", name)).toString(Charsets.UTF_8))
                } catch (error: Exception) { destination.delete(); throw error }
                val item = snapshot.getJSONObject("output").getJSONArray("items").getLong(0)
                snapshot = JSONObject(call(5, JSONObject().put("id", "timeline.place").put("params", videoMediaPlacement(snapshot, item, recordingFrame, recordingTrackID))).toString(Charsets.UTF_8))
            }
            update()
        } } finally { file.delete() }
    }
    fun discardRecording() = perform(allowRecording = true) { withContext(worker) { capture.discard() }; recordingSince = null }
    fun transcribeSelected(language: String, captions: Boolean) = perform(edits = true) { transfer(text(R.string.videos_transfer_transcribing)) { transfer ->
        val item = selected?.getLong("item") ?: videoFail(R.string.videos_err_clip_audio)
        val source = JSONObject(native(17, JSONObject().put("op", "mediaFile").put("item", item)).toString(Charsets.UTF_8))
        videoCheck(source.optBoolean("audio"), R.string.videos_err_no_audio)
        val total = source.optDouble("duration") / 254_016_000_000
        videoCheck(total.isFinite() && total > 0 && total <= 3600, R.string.videos_err_transcription_limit)
        val expected = snapshot.getLong("revision")
        val words = JSONArray()
        var start = 0.0
        manualTransferProgress = true; transferProgress = 0.0
        while (start < total) {
            transfer.check()
            val duration = minOf(30.0, total - start)
            val frames = (duration * 16000).toLong().coerceAtLeast(1)
            val file = withContext(worker) {
                File(File(checkNotNull(root), "exports"), "speech-${UUID.randomUUID()}.wav").also { output ->
                    try { output.outputStream().use { stream ->
                        stream.write(VideoVoiceCapture.wavHeader(frames * 2))
                        var offset = 0L
                        while (offset < frames) {
                            transfer.check()
                            val count = minOf(4096, frames - offset)
                            val block = call(19, JSONObject().put("item", item).put("expected", expected).put("start", (start * 16000).toLong() + offset).put("frames", count))
                            videoCheck(block.size == 8 + count.toInt() * 2, R.string.videos_err_audio_block)
                            stream.write(block, 8, block.size - 8); offset += count
                        }
                        stream.fd.sync()
                    } } catch (error: Exception) { output.delete(); throw error }
                }
            }
            try { val recognized = speech.transcribe(file, language, start, duration); for (index in 0 until recognized.length()) words.put(recognized.getJSONObject(index)) }
            finally { file.delete() }
            start += duration; transferProgress = start / total
        }
        transfer.check(); videoCheck(words.length() > 0, R.string.videos_err_no_speech)
        val params = JSONObject().put("item", item).put("transcript", JSONObject().put("language", language).put("source", "system-on-device").put("speakers", JSONArray().put(JSONObject().put("name", text(R.string.videos_speaker_1)))).put("words", words))
        snapshot = JSONObject(native(5, JSONObject().put("id", "transcript.set").put("params", params)).toString(Charsets.UTF_8))
        if (captions) snapshot = JSONObject(native(5, JSONObject().put("id", "transcript.createCaptions").put("params", JSONObject())).toString(Charsets.UTF_8))
        transcript = JSONObject(native(5, JSONObject().put("id", "transcript.inspect").put("params", JSONObject())).toString(Charsets.UTF_8)).optJSONObject("output") ?: JSONObject()
        update()
    } }
    fun exportInterchange(format: String) = perform {
        val reply = JSONObject(native(17, JSONObject().put("op", "interchangeExport").put("format", format)).toString(Charsets.UTF_8))
        conversionNotes = reply.optJSONArray("report")?.let { notes -> (0 until notes.length()).map { notes.optString(it) } }.orEmpty()
        sharing = File(checkNotNull(root), "exports/${reply.getString("file")}")
    }
    fun readScopes() = perform(stopsPlayback = false) { scopes = JSONObject(native(17, JSONObject().put("op", "scopes")).toString(Charsets.UTF_8)) }
    fun editKeyframe(base: JSONObject, time: Long, frame: Long?, value: Any?, interpolation: String) = perform(edits = true) {
        videoCheck(frame != null && frame >= 0, R.string.videos_err_source_frame)
        val destination = Math.multiplyExact(frame, ticksPerFrame)
        val params = JSONObject(base.toString()).put("mediaTime", time).put("value", value)
        params.put("op", "keyframeEdit").put("interpolation", interpolation).put("to", destination)
        snapshot = JSONObject(native(17, params).toString(Charsets.UTF_8))
        update()
    }
    fun readMulticam() = perform(stopsPlayback = false) { multicam = JSONObject(native(17, JSONObject().put("op", "multicam")).toString(Charsets.UTF_8)) }
    fun createMulticam(items: List<Long>, method: String, audio: String) = perform(edits = true) {
        native(5, JSONObject().put("id", "project.select").put("params", JSONObject().put("items", JSONArray(items))))
        snapshot = JSONObject(native(5, JSONObject().put("id", "clip.createMulticam").put("params", JSONObject().put("items", JSONArray(items)).put("method", method).put("audio", audio).put("name", text(R.string.videos_tools_multicam)))).toString(Charsets.UTF_8))
        val item = snapshot.getJSONObject("output").getLong("sequence")
        snapshot = JSONObject(native(5, JSONObject().put("id", "timeline.place").put("params", JSONObject().put("item", item).put("frame", frame))).toString(Charsets.UTF_8))
        update()
        multicam = JSONObject(native(17, JSONObject().put("op", "multicam")).toString(Charsets.UTF_8))
    }
    fun trackMask(params: JSONObject) = perform(edits = true) {
        snapshot = JSONObject(native(5, JSONObject().put("id", "masks.track").put("params", params)).toString(Charsets.UTF_8))
        val id = snapshot.getJSONObject("output").getLong("job")
        progress = 0.0
        try {
            while (true) {
                delay(150)
                val job = JSONArray(native(9).toString(Charsets.UTF_8)).objects().firstOrNull { it.optLong("id") == id } ?: videoFail(R.string.videos_err_tracking)
                progress = job.optDouble("progress")
                if (job.optBoolean("finished")) {
                    snapshot = JSONObject(native(3).toString(Charsets.UTF_8)); update()
                    val message = job.optJSONObject("result")?.optString("error").orEmpty()
                    check(message.isEmpty()) { message }; break
                }
            }
        } finally { progress = null }
    }
    /** Clip peaks kept across culling and scrolling (the timeline's waveforms, VideoTimeline.kt). */
    val waveforms = VideoWaveformCache { request -> waveform(request.clip, request.start, request.duration, request.bins) }
    /** [bins]: how many peaks (the adapter's default when null). */
    suspend fun waveform(clip: Long, start: Long, duration: Long, bins: Int? = null): List<Float> {
        val input = JSONObject().put("op", "clipWaveform").put("clip", clip).put("start", start).put("duration", duration)
        if (bins != null) input.put("bins", bins)
        val reply = JSONObject(native(17, input).toString(Charsets.UTF_8))
        val peaks = reply.optJSONArray("peaks") ?: return emptyList()
        return (0 until peaks.length()).map { peaks.optDouble(it).toFloat() }
    }
    /** Filmstrip tiles kept across culling and edits (the timeline's video clips, VideoFilmstrip.kt), emptied on memory
     *  pressure. */
    val filmstrips = VideoFilmstripStore(cost = VideoFilmstripStore.Companion::cost, scope = viewModelScope,
        // Asked again as each read is sent: once Play is pressed no further tile read goes ahead of it.
        gate = { VideoFilmstripGate.allowed(playback.phase.value) }) { request ->
        frames(request.clip, request.start, request.duration, request.count, request.height)
    }.also { store ->
        // Playback stopped: the waiting reads go on.
        viewModelScope.launch { playback.phase.collect { if (VideoFilmstripGate.allowed(it)) store.resume() } }
    }
    private val memory = object : android.content.ComponentCallbacks2 {
        override fun onTrimMemory(level: Int) { filmstrips.trimMemory(level) }
        override fun onLowMemory() { filmstrips.removeAll() }
        override fun onConfigurationChanged(newConfig: android.content.res.Configuration) {}
    }.also { application.registerComponentCallbacks(it) }
    /** A clip's filmstrip tiles (host op `clipFrames`, on the engine's worker like [waveform]): [count] (1…24) source
     *  pictures evenly over [duration] ticks of the sequence from [start], [height] pixels tall, in sequence order, decoded
     *  off the main thread. Empty when the clip has no picture, its media can't be read, or a tile doesn't decode. */
    suspend fun frames(clip: Long, start: Long, duration: Long, count: Int, height: Int): List<ImageBitmap> {
        val input = JSONObject().put("op", "clipFrames").put("clip", clip).put("start", start).put("duration", duration).put("count", count).put("height", height)
        val reply = JSONObject(native(17, input).toString(Charsets.UTF_8))
        val encoded = reply.optJSONArray("frames").objects().map { it.optString("jpeg") }
        return withContext(Dispatchers.Default) { decodeFrames(encoded) }
    }
    /** Runs [id] and refreshes; the job ends when the work does (null when it did not start). Controls use [runEdit], which
     *  writes a title being typed first. */
    fun run(id: String, params: JSONObject = JSONObject(), onSuccess: (() -> Unit)? = null): Job? {
        abandonScrub()
        // Selecting is picture-neutral and never interrupts a preview that is preparing or playing.
        if (id in keepsPlaying && playback.isActive) {
            return perform(stopsPlayback = false, edits = VideosChrome.commandEdits(id), onSuccess = onSuccess) { executeKeepingPreview(id, params); update() }
        }
        // Any other edit stops playback first; the playhead lands where playback was.
        val playbackFrame = stopPlayback()
        if (busy && playbackFrame != null) pendingPlayhead = playbackFrame
        return perform(edits = VideosChrome.commandEdits(id), onSuccess = onSuccess) {
            if (playbackFrame != null && id != "playhead.set") setPlayhead(playbackFrame)
            executeKeepingPreview(id, params); update()
        }
    }
    /** Runs several commands as one piece of work, then refreshes once. Each command is its own undo step, as the engine
     *  records them (an effect's Apply is one step instead: [runBatch]). */
    fun runAll(steps: List<Pair<String, JSONObject>>, onSuccess: (() -> Unit)? = null): Job? {
        if (steps.isEmpty()) { onSuccess?.invoke(); return null }
        abandonScrub()
        val playbackFrame = stopPlayback()
        if (busy && playbackFrame != null) pendingPlayhead = playbackFrame
        return perform(edits = true, onSuccess = onSuccess) {
            if (playbackFrame != null) setPlayhead(playbackFrame)
            try {
                steps.forEach { (id, params) -> executeKeepingPreview(id, params) }
            } catch (failure: Throwable) {
                // A step failed after earlier ones landed: refresh, so the preview, the commands and the sequence show
                // what the engine now holds; the form stays open with its values and Apply runs the steps again.
                runCatching { update() }
                throw failure
            }
            update()
        }
    }
    /**
     * Effect controls' Apply (V5 Task 9): [values] (the changed parameters of the selected clip's effect at [index]) as one
     * all-or-nothing `batch`, one History step "Edit <effect>" (the engine's English name, which History shows translated
     * through history-labels.json's "Edit " pattern; adding the effect is "Apply <effect>"), so one Undo takes them all back. Colors go as "#rrggbb"; animatable
     * ones become keyframes at the playhead when [keyframe]. Nothing changed: nothing is sent and [onSuccess] runs. A failure
     * applies nothing, shows the error and leaves the form open. The job is null when nothing started at once (no change,
     * or a title being typed lands first). One command per parameter: the batch takes at most 100 (`VideosAsk.BATCH_CAP`), far
     * more than any effect has.
     */
    fun applyEffectParams(values: Map<String, Any?>, index: Int, keyframe: Boolean, onSuccess: (() -> Unit)? = null): Job? {
        val clip = selected ?: run { onSuccess?.invoke(); return null }
        val effect = clip.optJSONArray("effects").objects().getOrNull(index)?.optString("effect").orEmpty()
        val definition = effectDefinition(effect)
        val time = sequence.optLong("playhead")
        val steps = definition.optJSONArray("paramInfo").objects().mapNotNull { info ->
            val param = info.optString("id")
            if (param !in values) return@mapNotNull null
            var value = values[param]
            // Colors go as "#rrggbb" (the engine's documented form).
            if (info.optString("type") == "color") value = VideoColor.hex(VideoColor.color(value as? JSONArray))
            "effects.setParam" to JSONObject().put("clip", clip.getLong("clip")).put("effect", index).put("param", param).put("value", value ?: JSONObject.NULL)
                .put("keyframe", keyframe && info.optBoolean("animatable")).put("time", time)
        }
        if (steps.isEmpty()) { onSuccess?.invoke(); return null }
        // "Edit <effect>", as FilmCraft labels one setParam; "Apply <effect>" is adding the effect (effects.apply).
        val label = "Edit " + definition.optString("name").ifEmpty { effect } // l10n-ok: stored in the project; History translates it (history-labels.json)
        var started: Job? = null
        titles.afterSettling { started = runBatch(steps, label, onSuccess) }
        return started
    }
    /** Deletes the selected clips and closes the gap they leave on their own tracks, as one History step
     *  ([VideoClipQuick.rippleDeleteSteps]); when those tracks cannot close up cleanly, the engine's own ripple delete runs. */
    fun rippleDelete() {
        val removed = sequence.optJSONArray("selection").longs()
        if (removed.isEmpty()) return
        val steps = VideoClipQuick.rippleDeleteSteps(removed, sequence)
        if (steps == null) { runEdit("edit.rippleDelete"); return }
        titles.afterSettling { runBatch(steps, "Ripple Delete") } // l10n-ok: an engine History label; History translates it
    }
    /** Runs [steps] as one all-or-nothing `batch` host op (action 17): one History step named [label], one revision and one
     *  save, then refreshes once. A failure leaves the project as it was (nothing half-applied) and shows the error. */
    fun runBatch(steps: List<Pair<String, JSONObject>>, label: String, onSuccess: (() -> Unit)? = null): Job? {
        if (steps.isEmpty()) { onSuccess?.invoke(); return null }
        abandonScrub()
        val playbackFrame = stopPlayback()
        if (busy && playbackFrame != null) pendingPlayhead = playbackFrame
        return perform(edits = true, onSuccess = onSuccess) {
            if (playbackFrame != null) setPlayhead(playbackFrame)
            val revision = snapshot.text("revision")
            snapshot = JSONObject(native(17, VideosAsk.batch(steps.map { (id, params) -> VideoCommandStep(id, params) }, label)).toString(Charsets.UTF_8))
            previewTool.noteOwnRevision(revision, snapshot.text("revision"))
            update()
        }
    }
    /** The color row whose eyedropper is armed: the monitor's next tap picks the paused preview's color there. */
    var samplingId by mutableStateOf<String?>(null); private set
    private var samplingPick: ((Int) -> Unit)? = null
    /** Arms the eyedropper for row [id] ([pick] gets an opaque ARGB color); playback pauses so the monitor shows the
     *  still that is sampled. */
    fun beginSampling(id: String, pick: (Int) -> Unit) {
        pausePlayback(); abandonScrub()
        samplingId = id; samplingPick = pick
    }
    fun endSampling() { samplingId = null; samplingPick = null; stillCache = null }
    /** The eyedropper's tap at ([x], [y]) on a monitor [width] × [height] big: picks the paused still's color there and
     *  disarms. A tap on the black surround picks nothing and keeps the eyedropper armed. */
    fun sample(x: Float, y: Float, width: Float, height: Float): Boolean {
        // Only the committed still is sampled: while the pause commits (busy) or a played or scrubbed frame still shows,
        // the monitor shows another picture, so the tap picks nothing and the eyedropper stays armed.
        if (samplingId == null || preview.isEmpty() || busy || playback.frame.value != null || scrubImage != null) return false
        val bitmap = sampledStill()
        val (px, py) = VideosChrome.imagePixel(x, y, width, height, bitmap?.width ?: 0, bitmap?.height ?: 0) ?: return false
        samplingPick?.invoke(bitmap!!.getPixel(px, py) or (0xFF shl 24))
        endSampling()
        return true
    }
    /** The paused still, decoded once per still for the eyedropper. */
    private fun sampledStill(): Bitmap? {
        stillCache?.let { (bytes, bitmap) -> if (bytes === preview) return bitmap }
        return BitmapFactory.decodeByteArray(preview, 0, preview.size)?.also { stillCache = preview to it }
    }
    private var stillCache: Pair<ByteArray, Bitmap>? = null
    /** Where the monitor sits (root coordinates), for the sampling guard: taps there are the eyedropper's. UI geometry, not state. */
    internal var monitorBounds: androidx.compose.ui.geometry.Rect? = null
    /** Where the transport sits (root coordinates): it keeps working under a form that shows a mask or points. */
    internal var transportBounds: androidx.compose.ui.geometry.Rect? = null
    /** The title font families the renderer has (host op `fonts`: `[{family, styles}]`), read once per open project. */
    suspend fun titleFonts(): List<JSONObject> {
        val project = root?.path
        fontCache?.let { (key, fonts) -> if (key == project) return fonts }
        val fonts = runCatching { JSONArray(native(17, JSONObject().put("op", "fonts")).toString(Charsets.UTF_8)).objects() }.getOrDefault(emptyList())
        if (fonts.isNotEmpty() && project == root?.path) fontCache = project to fonts
        return fonts
    }
    private var fontCache: Pair<String?, List<JSONObject>>? = null
    fun importMedia(uri: Uri, relink: Long? = null, force: Boolean = false, interchange: Boolean = false) = perform(edits = true) { transfer(text(if (relink == null) R.string.videos_transfer_import_media else R.string.videos_transfer_relink_media)) { transfer ->
        val folder = videoNotNull(root, R.string.videos_err_open_first)
        val resolver = getApplication<Application>().contentResolver
        val type = resolver.getType(uri).orEmpty()
        val original = withContext(worker) { resolver.query(uri, arrayOf(android.provider.OpenableColumns.DISPLAY_NAME), null, null, null)?.use { cursor -> if (cursor.moveToFirst()) cursor.getString(0) else null } }
            ?: "Media.${android.webkit.MimeTypeMap.getSingleton().getExtensionFromMimeType(type) ?: "media"}" // l10n-ok: a file name
        var safeName = original.replace('/', '_').replace('\\', '_').replace('\u0000', '_')
        while (safeName.toByteArray().size > 120) safeName = safeName.drop(1)
        val name = "${UUID.randomUUID()}__$safeName"
        val destination = File(File(folder, "assets"), name)
        val playhead = frame
        withContext(worker) {
            try {
                val size = resolver.openAssetFileDescriptor(uri, "r")?.use { it.length.coerceAtLeast(0) } ?: 0
                videoNotNull(resolver.openInputStream(uri), R.string.videos_err_read_file).use { input -> transfer.copy(input, destination, size) }
                transfer.check()
                val args = JSONObject().put("name", name)
                if (relink != null) args.put("op", "relink").put("item", relink).put("force", force)
                if (interchange) args.put("op", "interchangeImport")
                snapshot = JSONObject(call(if (relink == null && !interchange) 7 else 17, args).toString(Charsets.UTF_8))
                if (interchange) conversionNotes = snapshot.optJSONObject("output")?.optJSONArray("report")?.let { notes -> (0 until notes.length()).map { notes.optString(it) } }.orEmpty()
            } catch (e: Exception) { destination.delete(); throw e }
            // A plain import goes onto the timeline at the playhead: the picker closed the Media panel, so
            // media that only reached Project media looked like it was never added.
            if (relink == null && !interchange) snapshot.optJSONObject("output")?.optJSONArray("items")?.takeIf { it.length() > 0 }?.let { items ->
                snapshot = JSONObject(call(5, JSONObject().put("id", "timeline.place").put("params", videoMediaPlacement(snapshot, items.getLong(0), playhead, mediaTrackID))).toString(Charsets.UTF_8))
            }
        }
        // A relink keeps the item and the spans: the old file's tiles must go.
        if (relink != null) filmstrips.removeAll()
        update()
    } }
    fun importProject(uri: Uri) = perform { transfer(text(R.string.videos_transfer_import_project)) { transfer ->
        videoCheck(handle == 0L, R.string.videos_err_return_to_projects)
        val folder = withContext(worker) { File(directory(), UUID.randomUUID().toString()).apply { videoCheck(mkdir(), R.string.videos_err_project_folder) } }
        try {
            withContext(worker) {
                val resolver = getApplication<Application>().contentResolver
                videoNotNull(resolver.openInputStream(uri), R.string.videos_err_read_bundle).use { input ->
                    val size = resolver.openAssetFileDescriptor(uri, "r")?.use { it.length.coerceAtLeast(0) } ?: 0
                    transfer.copy(input, File(folder, "incoming.zip"), size)
                }
            }
            transfer.check()
            previewTool.reset(); timeline.reset(); editorView.resetTimeline()
            snapshot = JSONObject(native(15, JSONObject().put("root", folder.path).put("transfer", transfer.token)).toString(Charsets.UTF_8))
            root = folder; open = true; update()
        } catch (e: Exception) {
            withContext(NonCancellable + worker) { if (handle != 0L) { runCatching { call(10) }; handle = 0L }; folder.deleteRecursively() }
            root = null; open = false; throw e
        }
    } }
    fun shareProject() = perform { transfer(text(R.string.videos_transfer_package)) { transfer ->
        val folder = videoNotNull(root, R.string.videos_err_open_project)
        val reply = JSONObject(native(14, JSONObject().put("transfer", transfer.token)).toString(Charsets.UTF_8))
        sharing = File(File(folder, "exports"), reply.getString("file"))
    } }
    fun export(format: String) = perform {
        val folder = checkNotNull(root)
        val reply = JSONObject(native(8, JSONObject().put("format", format).put("scale", 1).put("audio", true).put("burnCaptions", true).put("gpu", useGPU)).toString(Charsets.UTF_8))
        progress = 0.0
        try {
            while (true) {
                delay(150)
                val job = JSONArray(native(9).toString(Charsets.UTF_8)).objects().lastOrNull() ?: videoFail(R.string.videos_err_export_start)
                progress = job.optDouble("progress", 0.0)
                if (job.optBoolean("finished")) {
                    val message = job.optJSONObject("result")?.optString("error").orEmpty()
                    check(message.isEmpty()) { message }
                    val file = File(File(folder, "exports"), reply.getString("file"))
                    sharing = file
                    break
                }
            }
        } finally { progress = null }
    }
    fun cancelExport() { viewModelScope.launch { try { native(12) } catch (e: Exception) { error = e.localizedMessage } } }
    /**
     * Done and Back (R9; iOS twin: close()): Ask Senko's panel stops first. Its chat closes, so a running message stops,
     * squashes into its one step and lets go of the editor, which saves; a reply that outlives [ASK_STOP_BOUND_MS] (a tool
     * that ignores Stop) is abandoned: what landed is squashed out of turn and the editor let go. The release may send a
     * playhead the person moved meanwhile: the close waits for it (bounded). Then a title being typed is written and the
     * project closes, and the panel's host and chat go with it. [then] runs on the main thread once the close has finished
     * or was dropped (a busy model closes nothing). A second close while one runs joins it. No Ask host may take the
     * editor while the panel stops ([askClosing]).
     */
    fun close(then: (() -> Unit)? = null) {
        // The clip menu's Ask Senko still on its way never opens over the next project.
        pendingAskOpen?.cancel()
        pendingAskOpen = null
        then?.let { afterClose += it }
        if (askClosing) return
        if (askPanel.host == null && !askHolding) {
            askPanel.forget()
            closeNow()
            return
        }
        askClosing = true
        askScope.launch {
            try {
                askPanel.stopForClose()
                withTimeoutOrNull(ASK_STOP_BOUND_MS) { while (busy) delay(30) }
            } finally {
                askPanel.forget()
                askClosing = false
                closeNow()
            }
        }
    }
    /** What runs once the running [close] has finished (main thread). */
    private val afterClose = mutableListOf<() -> Unit>()
    private fun closeNow() {
        // A title being typed keeps its text, and a Title panel change still waiting (a color pick) is written: then the
        // project closes.
        if (titles.deferUntilSettled { closeNow() }) { titles.closePanel(); return }
        titles.closePanel()
        stopPlayback(); pendingPlayhead = null
        abandonScrub(); previewKey = null; readyRanges = emptyList()
        dismissSenkoUpdate(); saveFailed = false; endSampling(); previewTool.reset(); timeline.reset()
        // No form or tools come back with the next project.
        closeForms()
        val job = closeProject()
        val waiting = afterClose.toList()
        afterClose.clear()
        if (waiting.isEmpty()) return
        if (job == null) waiting.forEach { it() }
        else job.invokeOnCompletion { askScope.launch { waiting.forEach { it() } } }
    }
    private fun closeProject() = perform {
        discardRecording()
        val latest = JSONObject(native(3).toString(Charsets.UTF_8))
        runCatching { withContext(worker) { root?.let { writeThumbnail(it, latest) { input -> call(6, input) } } } }
        native(13); native(10); handle = 0; root = null; open = false; projects = list()
    }
    // Editor chrome (V2): title row, rename, Share, delete, "Updated by Senko". iOS twin: the VideosModel extension.

    /** The open project's name (the title row and the rename dialog). */
    val projectTitle: String get() = snapshot.optJSONObject("project")?.optString("name").orEmpty()
    private var pendingRename: String? = null
    private var renameJob: Job? = null

    /**
     * Renames the open project (host op `rename`, an undoable edit). Blank names keep the title; long ones are cut to 80
     * characters (`VideosChrome.validTitle`, never inside an emoji); the same name makes no call (the adapter would keep
     * the revision too). Picture-neutral: playback keeps going and the still is not re-rendered. Queued, not dropped,
     * while the model is busy; the latest name wins, and a rename meant for one project never lands on another.
     */
    fun rename(title: String): Job? {
        val name = VideosChrome.validTitle(title) ?: return null
        val target = root ?: return null
        pendingRename = name
        renameJob?.takeIf { it.isActive }?.let { return it }
        return viewModelScope.launch {
            while (true) {
                while (open && root == target && (busy || recordingSince != null)) delay(50)
                val wanted = pendingRename ?: break
                if (!open || root != target || wanted == projectTitle) { pendingRename = null; break }
                val job = perform(stopsPlayback = false, edits = true) {
                    val revision = snapshot.text("revision"); val version = snapshot.text("version")
                    snapshot = JSONObject(native(17, JSONObject().put("op", "rename").put("name", wanted)).toString(Charsets.UTF_8))
                    val key = previewKey
                    if (key != null && key.revision == revision && key.version == version)
                        previewKey = key.copy(revision = snapshot.text("revision"), version = snapshot.text("version"))
                    update()
                } ?: continue
                if (pendingRename == wanted) pendingRename = null
                job.join()
            }
        }.also { renameJob = it }
    }

    /**
     * Runs a menu command that needs the project: after a title being typed and the work running now, or not at all, with an
     * error when the work outlasts the wait. [otherwise]: it did not run.
     */
    fun whenAvailable(otherwise: () -> Unit = {}, command: () -> Unit) {
        val project = projectID
        fun here() = open && project != null && projectID == project && !askClosing && !askHolding
        if (!here()) return otherwise()
        titles.settle()
        askScope.launch {
            withTimeoutOrNull(MENU_WAIT_MS) { while (here() && (busy || titles.queuePending)) delay(30) }
            when {
                !here() -> otherwise()
                !editsRefused -> command()
                else -> { error = text(R.string.videos_still_working); otherwise() }
            }
        }
    }

    /** Counts the menu's names that the project did not take: the name field shows the project's own again. */
    var renamesRefused by mutableIntStateOf(0); private set

    /** A new name from the Project menu. */
    fun renameFromMenu(name: String) {
        val wanted = VideosChrome.validTitle(name)
        val job = rename(name)
        if (job == null || wanted == null) { renamesRefused += 1; return }
        askScope.launch { job.join(); if (projectTitle != wanted) renamesRefused += 1 }
    }

    /** The name of the copy [duplicateProject] made, until the screen has said so. */
    var copied by mutableStateOf<String?>(null)

    /**
     * Copy: the project as it is now, saved and put in the library with its media as "‹name› copy"; the open one stays open.
     * The library sees only a whole copy: it is made in a folder [list] skips (and sweeps), so a failure leaves nothing.
     * [available]: the storage's free bytes (tests give theirs).
     */
    fun duplicateProject(available: Long? = null): Job? {
        val name = VideosChrome.copyTitle(projectTitle.ifBlank { text(R.string.videos_untitled) })
        return perform(onSuccess = { copied = name }) {
            native(13)
            withContext(worker) {
                val source = videoNotNull(root, R.string.videos_err_open_first)
                videoCheck((available ?: source.usableSpace) >= projectFiles(source).sumOf(File::length), R.string.code_clone_io)
                val copy = File(directory(), DELETING_PREFIX + UUID.randomUUID())
                try {
                    videoCheck(copy.mkdir(), R.string.videos_err_project_folder)
                    projectFiles(source).forEach { it.copyTo(File(copy, it.relativeTo(source).path)) }
                    nameCopy(copy, name)
                    videoCheck(copy.renameTo(File(directory(), UUID.randomUUID().toString())), R.string.videos_err_project_folder)
                } catch (e: java.io.IOException) {
                    throw VideoUserError(R.string.code_clone_io)
                } finally {
                    copy.deleteRecursively()
                }
            }
        }
    }

    /** Names the project in [folder] in a session of its own, and gives it its library picture. */
    private fun nameCopy(folder: File, name: String) {
        fun call(session: Long, at: Long, action: Int, input: JSONObject = JSONObject()) =
            NativeVideos.call(action, session, at, input.toString().toByteArray()).also {
                check(it.status == 0) { it.bytes.toString(Charsets.UTF_8).ifEmpty { text(R.string.videos_err_engine) } }
            }
        val opened = call(0, 1, 2, JSONObject().put("root", folder.path))
        val session = opened.session
        try {
            val renamed = call(session, opened.revision, 17, JSONObject().put("op", "rename").put("name", name))
            val at = if (renamed.revision != 0L) renamed.revision else opened.revision
            runCatching { writeThumbnail(folder, JSONObject(renamed.bytes.toString(Charsets.UTF_8))) { call(session, at, 6, it).bytes } }
            call(session, at, 13)
        } finally {
            runCatching { call(session, 1, 10) }
        }
    }

    /** The library's picture of the project at [latest], from [render]; an older version's goes. */
    private fun writeThumbnail(folder: File, latest: JSONObject, render: (JSONObject) -> ByteArray) {
        val sequence = latest.optJSONObject("sequence")
        val rate = sequence?.optJSONObject("settings")?.optJSONObject("frame_rate")
        val ticks = 254_016_000_000L * (rate?.optLong("den", 1) ?: 1).coerceAtLeast(1) / (rate?.optLong("num", 30) ?: 30).coerceAtLeast(1)
        val frame = (sequence?.optLong("playhead") ?: 0) / ticks.coerceAtLeast(1)
        val last = (sequence?.optLong("durationFrames") ?: 0) - 1
        val picture = render(JSONObject().put("frame", frame.coerceAtMost(last).coerceAtLeast(0)).put("size", 160))
        val name = "thumbnail-${latest.getString("version")}.png"
        File(folder, name).writeBytes(picture)
        folder.listFiles().orEmpty().filter { it.name.startsWith("thumbnail-") && it.name != name }.forEach { it.delete() }
    }

    /** What a project is made of: its file and its media (not its exports or its library picture). */
    private fun projectFiles(folder: File): List<File> =
        listOf("project.fcproj", "assets").flatMap { name -> File(folder, name).walkTopDown().filter { it.isFile } } // l10n-ok: the project's own file names

    /** The open project's size in bytes with its media, for the menu's Info. */
    suspend fun projectSize(): Long? {
        val folder = root ?: return null
        return withContext(Dispatchers.IO) { runCatching { projectFiles(folder).sumOf(File::length) }.getOrNull() }
    }

    /** The title row's save state: the engine saves after every edit, so it is saved unless an edit is running, the project
     *  is dirty, or the last edit failed to save. Pass to `EditorHeaderRules.saveState`. */
    val saveState: Triple<Boolean, Boolean, Boolean> get() =
        Triple(editing, snapshot.optJSONObject("project")?.optBoolean("dirty") != true, saveFailed)

    /** Share is unavailable while anything runs (an edit, an export, a transfer) or a voice-over records. */
    val canShare: Boolean get() = open && !busy && progress == null && transferLabel == null && recordingSince == null
    fun isShareAvailable(format: VideoShareFormat) = VideosChrome.isShareAvailable(format, canShare, sequence.optLong("durationFrames"))

    /** Exports [format] (or packages the project with its media), then shares the file or saves it ([kind]). */
    fun share(format: VideoShareFormat, kind: VideoShareKind) {
        if (!isShareAvailable(format)) return
        sharingKind = kind; sharingFormat = format
        if (format == VideoShareFormat.PROJECT) shareProject() else export(format.id)
    }

    /** The screen took [sharing] (handed it on or opened Save to Files): the next file shares again unless asked otherwise. */
    fun sharingHandled() { sharing = null; sharingKind = VideoShareKind.SHARE }

    /** Save to Files: copies the shared file to [uri] (null: the picker was cancelled). */
    fun saveShared(file: File, uri: Uri?) {
        if (uri == null) return
        viewModelScope.launch {
            try {
                withContext(Dispatchers.IO) {
                    val resolver = getApplication<Application>().contentResolver
                    videoNotNull(resolver.openOutputStream(uri, "wt"), R.string.videos_err_save_file).use { output -> file.inputStream().use { it.copyTo(output) } }
                }
            } catch (e: CancellationException) { throw e } catch (e: Exception) { error = (e as? VideoUserError)?.let { message(e) } ?: e.localizedMessage ?: text(R.string.videos_err_save_file) }
        }
    }

    /**
     * Deletes the open project with its imported media and returns to the library. The folder moves out of the library
     * first: when that fails the project stays open and the error shows. Then the session is released without saving and
     * the moved folder is removed.
     */
    fun deleteOpenProject(): Job? {
        stopPlayback(); pendingPlayhead = null; abandonScrub()
        return perform {
            withContext(worker) {
                val folder = videoNotNull(root, R.string.videos_err_open_first)
                videoCheck(folder.parentFile?.canonicalPath == directory().canonicalPath, R.string.videos_err_open_first)
                // Not a UUID name: `list()` never shows it, even if the removal below is interrupted.
                val trash = File(directory(), DELETING_PREFIX + UUID.randomUUID())
                videoCheck(folder.renameTo(trash), R.string.videos_err_delete)
                runCatching { call(10) }; handle = 0; root = null
                trash.deleteRecursively()
                // Releasing the engine may flush state to the old path: nothing of the project stays behind.
                if (folder.exists()) folder.deleteRecursively()
            }
            previewKey = null; readyRanges = emptyList(); dismissSenkoUpdate(); saveFailed = false; previewTool.reset(); timeline.reset()
            open = false; snapshot = JSONObject(); commands = JSONArray(); preview = ByteArray(0)
            closeForms()
            projects = list()
        }
    }

    /** "Updated by Senko" for the project as it is now; [run]: the agent steps it reports (null: its Undo is one step). */
    fun showSenkoUpdate(run: VideoSenkoRun? = null) {
        senkoRevision = snapshot.text("revision")
        senkoRun = run
        senkoUpdate = true
        senkoUpdateJob?.cancel()
        senkoUpdateJob = viewModelScope.launch { delay(senkoBannerMillis); senkoUpdate = false }
    }
    fun dismissSenkoUpdate() { senkoUpdate = false; senkoUpdateJob?.cancel(); senkoUpdateJob = null; senkoRun = null }
    /** The run an agent change now continues: the banner is up and the project is still at the agent's last revision
     *  (selection and playhead moves carry it); an own edit, an undo, a History jump or an Ask Senko step ended it. */
    private val continuingSenkoRun: VideoSenkoRun? get() = if (senkoUpdate && snapshot.text("revision") == senkoRevision) senkoRun else null
    /** The banner's Undo: takes back the agent's change, only while it is still the latest (`senkoRevision`). A run of
     *  several agent steps with nothing of anyone else's between them goes back in one History jump to the row before it
     *  ([VideoSenkoRun.undo]); anything else is one Undo of the last step. */
    fun undoSenkoUpdate() {
        // A title being typed is the person's own edit, newer than the agent's: it is sent first, and the guard below then
        // leaves the agent's change alone.
        if (titles.deferUntilSettled { undoSenkoUpdate() }) return
        val current = senkoUpdate && snapshot.text("revision") == senkoRevision
        val undo = senkoRun?.undo(VideoSenkoRun.History.of(snapshot)) ?: VideoSenkoRun.Undo.UndoLast
        if (!current) { dismissSenkoUpdate(); return }
        when (undo) {
            // A refused jump (a voice-over recording, a clip action on its way) keeps the banner and its Undo.
            is VideoSenkoRun.Undo.Jump -> if (history.canJump(undo.index)) { dismissSenkoUpdate(); history.jump(undo.index) }
            VideoSenkoRun.Undo.UndoLast -> { dismissSenkoUpdate(); run("edit.undo") }
        }
    }

    // Ask Senko (phase 4): the panel on the project's own chat, the editor held from Senko's first change to the message's
    // end, the entry points. iOS twin: the "Ask Senko" VideosModel extension.

    /** Ask's letting go and the close that waits for it: main thread, outliving the screen (the editor going away). */
    internal val askScope = CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate)
    /**
     * Ask Senko's panel on the open project (phase 4; iOS twin: VideosModel's askHost and askSession): one host and chat
     * per open project, kept while the panel closes and opens again, dropped with the project.
     */
    val askPanel = VideosAskPanel(askScope, ASK_STOP_BOUND_MS)
    /** Ask Senko's panel shows. */
    val askOpen: Boolean get() = askPanel.isOpen
    /**
     * Ask Senko holds the editor from Senko's first change to the message's end: [busy] stays set, so no edit, editing key,
     * History jump or form starts (Play and the ruler still work; their playhead waits for [askRelease]); Ask's own steps go
     * through [askStep].
     */
    var askHolding by mutableStateOf(false); private set
    /**
     * The panel's chat runs on this model instead of the user's (the DEBUG `videosAskFake` extra, the instrumented tests:
     * [com.usesenko.app.ui.editor.host.ScriptedEditorChatProvider] over a script), and asks for no title.
     */
    var askProviderOverride: com.usesenko.app.provider.LLMProvider? = null
    /** A chat-list row opened this project with the panel (VideosActivity's ask extra): it opens once the project has. */
    var askWhenOpened by mutableStateOf<UUID?>(null)
    /** [openID]'s project is on its way (another one closing first counts): VideosActivity waits for it before it leaves. */
    var openingID by mutableStateOf(false)
        private set
    /** [close] is stopping Ask: no panel opens and no Ask host takes the editor meanwhile. Main thread. */
    var askClosing = false
        private set
    /** The open project's folder: Ask's card is pinned to it. */
    val projectRoot: File? get() = root

    /**
     * The open project's id (`VideoProject` folder name, a UUID: what senko-videos names it and DocumentRef keeps); null with
     * no project open or a folder not named by a UUID. iOS twin: `VideosModel.projectID`.
     */
    val projectID: UUID? get() = root?.name?.let { name -> runCatching { UUID.fromString(name) }.getOrNull()?.takeIf { it.toString() == name.lowercase() } }

    /** Ask Senko's hold with its owner token: only the owner that took it steps under it or lets it go. */
    private val askLock = com.usesenko.app.decks.AskHold()

    /** Whether an Ask Senko request could take the editor now ([askHold] would succeed). */
    val askCanHold: Boolean get() = open && !busy && !askHolding && !askClosing && recordingSince == null && !timeline.pending

    /**
     * [owner] (an Ask Senko host) takes the editor: false while other work runs, a voice-over records, nothing is open, the
     * project closes or another owner holds it. Only [owner]'s [askRelease] lets it go, and only its [askStep]s run.
     */
    fun askHold(owner: Any): Boolean {
        if (!askCanHold || !askLock.take(owner)) return false
        busy = true
        editing = true
        askHolding = true
        return true
    }

    /**
     * [owner]'s request is over (after its squash): edits go on, and a playhead commit or an outside change that waited goes
     * out. Another owner's release (a late one from an abandoned host) changes nothing.
     */
    fun askRelease(owner: Any) {
        if (!askLock.release(owner)) return
        if (!askHolding) return
        askHolding = false
        finishWork()
    }

    /**
     * An Ask Senko step changed the project: playback (a stale picture now) stops, as for another editor's change
     * ([syncFromEngine]), and the frame it reached waits for the release.
     */
    fun parkPlaybackForAsk() {
        if (!askHolding) return
        val frame = stopPlayback() ?: return
        pendingPlayhead = frame.coerceAtMost(sequence.optLong("durationFrames") - 1).coerceAtLeast(0)
    }

    /** Ask's engine calls, on the worker (inside [askStep]). */
    internal inner class AskEngine {
        fun inspect(): JSONObject = JSONObject(call(3).toString(Charsets.UTF_8))
        fun commands(): JSONArray = JSONArray(call(4).toString(Charsets.UTF_8))
        /** Host op [params] (action 17) checked against [expected], so a step computed from an older read is refused stale. */
        fun host(params: JSONObject, expected: Long): JSONObject = JSONObject(call(17, params, expected).toString(Charsets.UTF_8))
        /**
         * The chat's senko-videos [args] (`run PROJECT '{version,id,params}'`) as the shell's call runs them (action 16, the
         * engine's agent with its own checks, the version among them), here on the editor's worker: the engine's reply.
         */
        fun agent(args: List<String>): ByteArray {
            val input = JSONObject().put("library", directory().path).put("newProject", UUID.randomUUID().toString()).put("args", JSONArray(args))
            val reply = NativeVideos.call(16, 0, 0, input.toString().toByteArray())
            check(reply.status == 0) { reply.bytes.toString(Charsets.UTF_8).ifEmpty { text(R.string.videos_err_engine) } }
            return reply.bytes
        }
    }

    /**
     * One Ask Senko engine call on the worker while [owner] holds the editor on project [project]. Errors go back to Ask,
     * never to the editor's banner.
     */
    internal suspend fun <T> askStep(project: File?, owner: Any, block: AskEngine.() -> T): T {
        check(askHolding && root == project && askLock.holder === owner) { "Videos is still working. Try again in a moment." } // l10n-ok: said to the model
        return withContext(worker) { AskEngine().block() }
    }

    /**
     * An Ask Senko read (inspect, the command list) on project [project], held or not: the lock waits for Senko's first change
     * (phase 4), so reading never takes the editor. On the worker, after the work queued there.
     */
    internal suspend fun <T> askRead(project: File?, block: AskEngine.() -> T): T {
        check(open && root == project) { "The video project isn't open." } // l10n-ok: said to the model
        return withContext(worker) { AskEngine().block() }
    }

    /** Shows Ask's [latest] snapshot (the preview, the commands, the timeline); a failed refresh keeps the snapshot. */
    internal suspend fun showForAsk(latest: JSONObject) {
        snapshot = latest
        try { update() } catch (e: CancellationException) { throw e } catch (_: Exception) {}
    }

    /** Drops Ask's History mark: at any revision, never fails. */
    internal suspend fun askUnmark() {
        try { native(17, JSONObject().put("op", "historyUnmark")) } catch (e: CancellationException) { throw e } catch (_: Exception) {}
    }

    /**
     * What Ask commits or drops before it marks History, as Undo does: a title being typed (and a Title panel change still
     * waiting) is written and lands first, the open form and Editing tools close, a preview gesture, a ruler drag, the
     * eyedropper and a clip menu are dropped, and playback pauses where it is.
     */
    internal suspend fun prepareForAsk() {
        settleTitleForAsk()
        closeForms()
        // Closing a form may write its title change still waiting.
        settleTitleForAsk()
        previewTool.cancelGesture()
        abandonScrub()
        endSampling()
        timeline.menu = null
        pausePlayback()
    }

    private suspend fun settleTitleForAsk() {
        if (!titles.settle()) return
        val landed = CompletableDeferred<Unit>()
        titles.afterCommands { landed.complete(Unit) }
        landed.await()
    }

    /**
     * The card's Undo: the engine is read first and [stands] decides; then `edit.undo` goes out at that read's revision
     * (another writer's step since refuses it, stale). A title being typed is the person's own newer edit: it is written
     * instead, and Undo then turns off. True when the undo ran.
     */
    internal suspend fun askUndo(stands: (JSONObject) -> Boolean): Boolean {
        if (titles.settle()) return false
        previewTool.cancelGesture()
        abandonScrub()
        var ran = false
        val job = perform(edits = true) {
            val latest = JSONObject(native(3).toString(Charsets.UTF_8))
            if (!stands(latest)) {
                snapshot = latest
                update()
                return@perform
            }
            try {
                val undo = JSONObject().put("id", "edit.undo").put("params", JSONObject())
                snapshot = JSONObject(native(5, undo, latest.optLong("revision")).toString(Charsets.UTF_8))
                ran = true
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                if (!VideosEditorHost.isStale(e)) throw e
                snapshot = JSONObject(native(3).toString(Charsets.UTF_8))
            }
            update()
        } ?: return false
        job.join()
        return ran
    }

    /**
     * Opens Ask Senko's panel on the open project (spec §4). [scope]: what the chip is about (a context-bar or menu target);
     * null reads it from the selection (VideosAsk.scope: a selected title, else the selected clip, else the in/out range,
     * else none). The chip follows it unless a message is running, whose note keeps the chip it was sent with. One host and
     * chat per open project: kept while it belongs to it and isn't detached, replaced otherwise. Nothing opens before the
     * project's id is known, nor while the project closes. Main thread.
     */
    fun openAsk(scope: VideosAskScope? = null) {
        if (!open || askClosing) return
        val id = projectID ?: return
        val chip = scope ?: VideosAsk.scope(snapshot, previewTool.target, chipOn = true)
        askPanel.open(id, chip) { VideosEditorHost.forOpenProject(this, chip) }
    }

    /** The panel's chat is ready: with [askProviderOverride] set, it runs on that model and asks for no title. */
    fun prepareAskChat(vm: com.usesenko.app.ui.chat.ChatViewModel) {
        val provider = askProviderOverride ?: return
        vm.providerOverride = { provider }
        vm.titleGenerationAttempts = vm.TITLE_MAX_ATTEMPTS
    }

    /** Ask Senko's entry points (the header, the chip, the menu row) open the panel while a project is open, its id is known
     *  and no voice-over records; a running message keeps its chip and only shows the panel. */
    val askEntryEnabled: Boolean get() = open && projectID != null && recordingSince == null

    /** What Ask is about for [clip]: from the preview's menu, its selected title when that is the clip's; else the clip. */
    fun askScope(clip: Long, preview: Boolean): VideosAskScope {
        val shown = previewTool.target
        val target = if (preview && shown != null && shown.clip == clip) shown else VideoPreviewTarget.Clip(clip)
        return VideosAsk.scope(snapshot, target, chipOn = true)
    }

    /** The clip menu's Ask Senko, waiting for its menu to go ([openAskAfterMenu]); [close] and [dropAsk] cancel it. */
    private var pendingAskOpen: Job? = null

    /** The menu's Ask Senko: the menu goes first; 350 ms later (it has gone) the panel opens about the clip. Done and the
     *  editor going away cancel it, so it never opens over another project. */
    fun openAskAfterMenu(scope: VideosAskScope) {
        pendingAskOpen?.cancel()
        pendingAskOpen = viewModelScope.launch {
            delay(ASK_AFTER_MENU_MILLIS)
            pendingAskOpen = null
            if (open) openAsk(scope)
        }
    }

    /** Ending the chat: a running message stops, same as Stop (spec §6). Main thread. */
    fun closeAsk() = askPanel.close()

    /**
     * The panel's Minimize (and Back with the panel open): the panel goes, its chat stays attached and a running message goes
     * on; Ask Senko shows it working and brings the panel back. Main thread.
     */
    fun minimizeAsk() = askPanel.minimize()

    /**
     * Lets go of Ask: the editor went away. Its message stops and still squashes on its own way out (bounded, then the host
     * is abandoned). Main thread.
     */
    fun dropAsk() {
        pendingAskOpen?.cancel()
        pendingAskOpen = null
        askPanel.drop()
    }

    /**
     * The app goes to the background (spec §4.2: Stop; R9, iOS twin: enteredBackground()): Ask Senko's panel closes its chat,
     * so a running message stops, squashes and lets go of the editor, which saves (past the bound the host is abandoned and
     * dropped, EditorAskPanel.backgrounded); playback pauses first. The host stays, so the reopened panel shows the latest
     * Undo. The process's stop, not the activity's: the panel's own pickers stop the activity. Main thread.
     */
    fun enteredBackground() {
        if (askPanel.host == null && !askHolding) return
        // Playback pauses at once (its frame waits for the release while Ask holds the editor).
        pausePlayback()
        askPanel.backgrounded()
    }

    /**
     * A chat-list row (VideosActivity's project extra): project [id] opens, found by its folder name so a rename keeps
     * working. Another project open first closes as Done does (Ask's panel with it). With [ask] the panel opens at half once
     * the project has ([askWhenOpened]); an open that fails or is dropped clears that request, so a later manual open never
     * pops the panel. Main thread.
     */
    fun openID(id: UUID, ask: Boolean = false) {
        askWhenOpened = if (ask) id else null
        if (open && projectID == id) { openingID = false; return }
        openingID = true
        if (open) {
            close {
                // Only once the project really closed: a close dropped while other work runs (the chat's senko-videos on it)
                // leaves it open, and trying again would loop. The request is cleared instead.
                if (!open) openID(id, ask) else { openingID = false; if (askWhenOpened == id) askWhenOpened = null }
            }
            return
        }
        // The catalog checked the project first; one deleted since opens nothing (and the request goes).
        val folder = File(directory(), id.toString())
        val job = if (File(folder, "project.fcproj").isFile) open(VideoProject(folder, "", folder.lastModified(), 0.0, File(folder, "thumbnail.png"))) else null
        if (job == null) { openingID = false; if (askWhenOpened == id) askWhenOpened = null; return }
        job.invokeOnCompletion { askScope.launch { openingID = false; if (projectID != id && askWhenOpened == id) askWhenOpened = null } }
    }

    /** Tests only: History's step limit lowered to [limit] and trimmed to it now (the adapter's `historyLimitTest`). */
    @androidx.annotation.VisibleForTesting
    internal suspend fun setHistoryLimitForTesting(limit: Int) {
        native(17, JSONObject().put("op", "historyLimitTest").put("limit", limit))
        snapshot = JSONObject(native(3).toString(Charsets.UTF_8))
    }

    override fun onCleared() {
        // Ask Senko goes with the editor: its message stops, and its way out races the session close below; when the close
        // wins, the squash's errors are swallowed and Senko's steps stay as saved (review M-1).
        dropAsk()
        getApplication<Application>().unregisterComponentCallbacks(memory)
        filmstrips.removeAll()
        playback.release()
        activeTransfer?.cancel()
        speech.cancel()
        // Cleanup uses its own scope because viewModelScope is already cancelled.
        CoroutineScope(worker).launch {
            capture.discard()
            try { if (handle != 0L) { runCatching { call(12) }; runCatching { call(10) }; handle = 0 } }
            finally { worker.close() }
        }
    }
}

private val keepsPlaying = setOf("timeline.select", "project.select")
/** Commands that never change the picture: only the frame part of the still's key can move. */
private val pictureNeutral = VideosChrome.pictureNeutral
/** The scrub frame's longest edge: small and quick while the ruler is dragged. */
internal const val SCRUB_EDGE = 320
/** A project folder being deleted: renamed out of the library first (not a UUID, so `list()` skips it). */
private const val DELETING_PREFIX = ".deleting-"
/** How long a Project menu command waits for the work running before it gives up. */
private const val MENU_WAIT_MS = 10_000L
/** The clip menu's Ask Senko opens the panel this long after the menu goes (iOS 0.35 s). */
internal const val ASK_AFTER_MENU_MILLIS = 350L
/** How long Done and backgrounding wait for Ask Senko's stopped message to let go of the editor before abandoning it. */
internal const val ASK_STOP_BOUND_MS = 10_000L

/** Sorted, with overlapping or touching ranges joined. */
internal fun mergeRanges(ranges: List<LongRange>): List<LongRange> {
    val merged = mutableListOf<LongRange>()
    for (range in ranges.sortedBy { it.first }) {
        val last = merged.lastOrNull()
        if (last != null && range.first <= last.last + 1) merged[merged.size - 1] = last.first..maxOf(last.last, range.last)
        else merged += range
    }
    return merged
}

/** A JSON value with sorted keys, so equal values compare equal whatever their key order. */
private fun canonical(value: Any?): String = when (value) {
    is JSONObject -> value.keys().asSequence().sorted().joinToString(",", "{", "}") { JSONObject.quote(it) + ":" + canonical(value.opt(it)) }
    is JSONArray -> (0 until value.length()).joinToString(",", "[", "]") { canonical(value.opt(it)) }
    is String -> JSONObject.quote(value)
    null -> "null"
    else -> value.toString()
}

private fun JSONObject.text(name: String): String? = opt(name)?.takeIf { it != JSONObject.NULL }?.toString()

/** Base64 JPEG filmstrip tiles as bitmaps; empty when any of them doesn't decode (the tile keeps its flat colour). */
internal fun decodeFrames(encoded: List<String>): List<ImageBitmap> {
    val images = ArrayList<ImageBitmap>(encoded.size)
    for (text in encoded) {
        val bytes = runCatching { android.util.Base64.decode(text, android.util.Base64.DEFAULT) }.getOrNull() ?: return emptyList()
        val bitmap = BitmapFactory.decodeByteArray(bytes, 0, bytes.size) ?: return emptyList()
        // Drawn often while scrolling: upload once rather than on each draw.
        bitmap.prepareToDraw()
        images += bitmap.asImageBitmap()
    }
    return images
}
fun JSONArray?.objects(): List<JSONObject> = if (this == null) emptyList() else (0 until length()).mapNotNull { optJSONObject(it) }
fun JSONObject.mediaName(): String { val name = optString("name"); val parts = name.split("__", limit = 2); return if (parts.size == 2 && runCatching { UUID.fromString(parts[0]) }.isSuccess) parts[1] else name }
private fun JSONArray?.longs(): List<Long> = if (this == null) emptyList() else (0 until length()).map { optLong(it) }

// Timeline (V3): trim, move and transitions, one command per gesture. iOS twin: the "Timeline (V3)" VideosModel extension.

/** A transition by the cut it sits on: its track and the clips it joins (one is null at a lone clip edge). A type change
 *  replaces the transition (a new id), so the Transition panel follows its cut, not its id. */
data class VideoTransitionTarget(val track: Long, val from: Long?, val to: Long?)

/** What the timeline's commands need from the editor (VideosModel); a unit test swaps in a recorder. */
interface VideoTimelineHost {
    val snapshot: JSONObject
    val open: Boolean
    val ticksPerFrame: Long
    /** [action] once a title typing session has ended and its text (and any title command) has landed, the model free. */
    fun afterSettling(action: () -> Unit)
    /** A clip tile was tapped: the preview follows the pick even when the clip already was the selection. */
    fun timelinePicked() {}
    /** One command and the refresh after it; [onSuccess] once both landed. */
    fun run(id: String, params: JSONObject, onSuccess: (() -> Unit)?)
    /** Nothing runs or records: the context bar and the clip menus take actions. */
    val idle: Boolean get() = true
    /** A clip action's commands as one piece of work, once the model is free (nothing lands between them); [done] once
     *  it ended, [succeeded] or not. A test recorder may run them one by one. */
    fun runClipSteps(steps: List<Pair<String, JSONObject>>, done: (succeeded: Boolean) -> Unit) {
        fun next(rest: List<Pair<String, JSONObject>>) { if (rest.isEmpty()) done(true) else run(rest[0].first, rest[0].second) { next(rest.drop(1)) } }
        next(steps)
    }
    /** Ask Senko's chip and menu row can open the card (a project is open, no voice-over records); a request that holds the
     *  editor still lets them show it. */
    val askEntryEnabled: Boolean get() = false
    /** Ask Senko about [clip] ([preview]: from the preview's menu, so its selected title when it is the clip's). [afterMenu]:
     *  the menu's row, which waits for the menu to go before the card takes the keyboard; else the chip, which writes a title
     *  being typed first. */
    fun openAsk(clip: Long, preview: Boolean, afterMenu: Boolean) {}
}

/**
 * The timeline's commands (V3): select, trim, move, and the transitions ("+" chips, the Transition panel). Each goes out
 * after a title being typed has ended (its text is its own step) and once the model is free (a release is never dropped
 * behind a refresh): one command, one undo step. Ripple is this session's choice only.
 */
class VideoTimelineModel(private val host: VideoTimelineHost) {
    companion object {
        /** The Transition panel opens in the form host as this pseudo-command (it has no engine command of its own). */
        const val PANEL_ID = "videos.transition"
        val panelCommand: JSONObject = JSONObject().put("id", PANEL_ID).put("supported", true).put("enabled", true).put("fields", JSONArray())
        /** The longest transition the duration slider offers (frames). */
        const val MAX_FRAMES = 60L
    }

    /** Ripple trims (the zoom capsule's toggle): later clips follow a trimmed edge. Not saved; a project opens without it. */
    var ripple by mutableStateOf(false)
    var panelTarget by mutableStateOf<VideoTransitionTarget?>(null); private set
    private val panelShown = mutableStateOf(false)
    /** The Transition panel is the open form. A change tells [onPanelChange] (the editor's open form, VideoFormOwner). */
    var panelOpen: Boolean
        get() = panelShown.value
        private set(value) { if (value != panelShown.value) { panelShown.value = value; onPanelChange() } }
    /** Called whenever [panelOpen] changes (VideosModel: the open form changed). */
    var onPanelChange: () -> Unit = {}

    private val sequence: JSONObject get() = host.snapshot.optJSONObject("sequence") ?: JSONObject()
    private val tracks: List<JSONObject> get() = sequence.optJSONArray("video").objects() + sequence.optJSONArray("audio").objects()

    /** A timeline command: after the title work settles, once the model is free. */
    fun runTimeline(id: String, params: JSONObject, onSuccess: (() -> Unit)? = null) {
        host.afterSettling { if (host.open) host.run(id, params, onSuccess) }
    }

    /** A clip tap (or TalkBack's activation): an explicit pick, so the preview follows it even when it already was the
     *  selection ([VideoTimelineHost.timelinePicked]). */
    fun select(clip: Long) {
        host.afterSettling {
            if (!host.open) return@afterSettling
            host.timelinePicked()
            host.run("timeline.select", JSONObject().put("clips", JSONArray().put(clip)), null)
        }
    }

    /** `timeline.trim` by [delta] ticks (already clamped and snapped); ripple moves the later clips with the edge. */
    fun trim(clip: Long, edge: VideoEdge, delta: Long, ripple: Boolean) {
        if (delta == 0L) return
        runTimeline("timeline.trim", JSONObject().put("clip", clip).put("edge", edge.id).put("mode", if (ripple) "ripple" else "regular").put("delta", delta))
    }

    /** `timeline.move` of one clip to [start] ticks on [track] (overwrite, as the hold-and-drag always did). */
    fun move(clip: Long, track: Long, start: Long) {
        val current = clip(clip)
        if (current != null && current.optLong("start") == start && clipTrack(clip) == track) return
        runTimeline("timeline.move", JSONObject().put("moves", JSONArray().put(JSONObject().put("clip", clip).put("track", track).put("time", maxOf(0L, start)))))
    }

    fun clip(id: Long): JSONObject? = tracks.flatMap { it.optJSONArray("items").objects() }.firstOrNull { it.optLong("clip") == id }

    /** The id of the track holding [clip] (null when it is gone). */
    fun clipTrack(clip: Long): Long? = tracks.firstOrNull { track -> track.optJSONArray("items").objects().any { it.optLong("clip") == clip } }?.optLong("id")

    // Transitions

    /** The "+" chip at a cut: the default transition on [clip]'s [edge], then its panel opens. */
    fun applyTransition(clip: Long, edge: VideoEdge) {
        runTimeline("sequence.applyVideoTransition", JSONObject().put("clip", clip).put("edge", edge.id)) {
            val track = clipTrack(clip) ?: return@runTimeline
            val added = transitionAt(clip, edge) ?: return@runTimeline
            openPanel(target(added, track))
        }
    }

    /** The duration slider, on release: `sequence.setTransition {frames}` (one step). */
    fun setTransitionFrames(transition: Long, frames: Long) =
        runTimeline("sequence.setTransition", JSONObject().put("transition", transition).put("frames", frames))

    /** A type tap. `sequence.setTransition` keeps the type (it edits settings, Reverse and the span), so the edge is
     *  re-applied with the new type and the transition's current length: FilmCraft replaces the one at that cut in the same
     *  step (`edit::add_transition`). The new one has a new id and is centred on the cut, as an applied transition is. */
    fun setTransitionType(target: VideoTransitionTarget, effect: String) {
        val current = transition(target) ?: return
        if (current.optString("effect") == effect) return
        val anchor = target.to ?: target.from ?: return
        val edge = if (target.to != null) VideoEdge.IN else VideoEdge.OUT
        val frames = maxOf(1L, current.optLong("duration") / host.ticksPerFrame.coerceAtLeast(1))
        runTimeline("sequence.applyVideoTransition", JSONObject().put("clip", anchor).put("edge", edge.id).put("effect", effect)
            .put("frames", frames).put("reverse", current.optBoolean("reverse")))
    }

    /** Remove (the panel's error-tinted row): `sequence.removeTransition` (one step); the panel closes. */
    fun removeTransition(transition: Long) {
        closePanel()
        runTimeline("sequence.removeTransition", JSONObject().put("transitions", JSONArray().put(transition)))
    }

    fun openPanel(target: VideoTransitionTarget) { panelTarget = target; panelOpen = true }
    fun closePanel() { panelOpen = false; panelTarget = null }

    fun target(transition: JSONObject, track: Long) = VideoTransitionTarget(track, transition.idOrNull("from"), transition.idOrNull("to"))

    /** The transition at [target]'s cut, from the snapshot (null once it is gone). */
    fun transition(target: VideoTransitionTarget): JSONObject? {
        val track = sequence.optJSONArray("video").objects().firstOrNull { it.optLong("id") == target.track } ?: return null
        return track.optJSONArray("transitions").objects().firstOrNull { it.idOrNull("from") == target.from && it.idOrNull("to") == target.to }
    }

    /** The transition on [clip]'s [edge] (in: it leads into the clip; out: it leads out of it). */
    fun transitionAt(clip: Long, edge: VideoEdge): JSONObject? {
        val key = if (edge == VideoEdge.IN) "to" else "from"
        return sequence.optJSONArray("video").objects().firstNotNullOfOrNull { track -> track.optJSONArray("transitions").objects().firstOrNull { it.idOrNull(key) == clip } }
    }

    /** The video track holding the transition on [clip]'s [edge], as a panel target (null when there is none). */
    fun targetAt(clip: Long, edge: VideoEdge): VideoTransitionTarget? {
        val found = transitionAt(clip, edge) ?: return null
        return target(found, clipTrack(clip) ?: return null)
    }

    /** The duration slider's top: [MAX_FRAMES], or the shorter clip it joins. */
    fun maxFrames(target: VideoTransitionTarget): Long {
        val lengths = listOfNotNull(target.from, target.to).mapNotNull { clip(it)?.optLong("durationFrames") }
        return minOf(MAX_FRAMES, lengths.minOrNull() ?: MAX_FRAMES)
    }

    // Context bar and long-press menus (VideoContextBar.kt)

    /** A Cut or Copy landed in this editor session: Paste is offered from then on. */
    var clipboardFilled by mutableStateOf(false); private set
    /** The clip whose long-press menu is open (on the timeline or on the preview). */
    var menu by mutableStateOf<VideoClipMenuTarget?>(null)
    /** Where the hold that opened [menu] was, in its anchor (the tile or the preview box), so the menu opens at the finger. */
    var menuAt by mutableStateOf(androidx.compose.ui.unit.DpOffset.Zero); private set
    /** A form is open (the screen's): the menus wait for it. */
    var formOpen by mutableStateOf(false)
    /** A clip action's commands are on their way: another waits (no double send, nothing between its steps). */
    var pending by mutableStateOf(false); private set

    /** [clip] as it sits on the timeline now (null when it is gone). */
    fun clipRef(clip: Long): VideoClipRef? {
        for (track in tracks) {
            val item = track.optJSONArray("items").objects().firstOrNull { it.optLong("clip") == clip } ?: continue
            return VideoClipRef(clip, track.optLong("id"), item.optLong("start"), item.optLong("end"))
        }
        return null
    }

    /** Paste waits for a Cut or Copy in this session; Split needs the playhead inside the clip (else it would cut the
     *  targeted tracks); nothing while busy or recording. Ask Senko only shows its card: [VideoTimelineHost.askEntryEnabled]. */
    fun actionEnabled(action: VideoMenuAction, ref: VideoClipRef): Boolean {
        if (action.opensAsk) return host.askEntryEnabled
        if (!host.idle || pending) return false
        return when (action) {
            VideoMenuAction.Paste -> clipboardFilled
            VideoMenuAction.Split -> sequence.optLong("playhead").let { ref.start < it && it < ref.end }
            else -> true
        }
    }

    /** A bar action: its menu twin's rule, or (a form) whether the editor has that command. */
    fun actionEnabled(action: VideoContextAction, ref: VideoClipRef, hasCommand: (String) -> Boolean): Boolean {
        if (action.opensAsk) return host.askEntryEnabled
        action.menuAction?.let { return actionEnabled(it, ref) }
        val form = action.form ?: return false
        return host.idle && hasCommand(form)
    }

    /** Runs the action's commands as one piece of work (nothing lands between its select and its edit), after a title
     *  being typed has ended. While they are on their way the bar and the menus wait ([pending]): no double send. */
    fun perform(action: VideoMenuAction, ref: VideoClipRef) {
        val preview = menu?.preview ?: false
        menu = null
        if (!actionEnabled(action, ref)) return
        // Ask Senko: the menu goes first; the card opens once it has gone, about the menu's clip.
        if (action.opensAsk) { host.openAsk(ref.clip, preview, afterMenu = true); return }
        val copies = action == VideoMenuAction.Cut || action == VideoMenuAction.Copy
        pending = true
        host.afterSettling {
            if (!host.open) { pending = false; return@afterSettling }
            host.runClipSteps(action.commands(ref)) { succeeded ->
                if (succeeded && copies) clipboardFilled = true
                pending = false
            }
        }
    }

    /** A context bar chip: Ask Senko opens the card about the clip, a form chip its form ([open], by command id), the rest
     *  run their menu twin's commands. */
    fun performContext(action: VideoContextAction, ref: VideoClipRef, open: (String) -> Unit) {
        if (action.opensAsk) { if (actionEnabled(action, ref) { true }) host.openAsk(ref.clip, preview = false, afterMenu = false); return }
        action.form?.let { open(it); return }
        action.menuAction?.let { perform(it, ref) }
    }

    /** Moves to the chosen track's end, rounded up to a frame, or the sequence's end without a track.
     *  Media opens after the move lands; a typing session settles first. Locked or missing tracks refuse the action. */
    fun addMediaAtEnd(track: Long? = null, then: () -> Unit = {}) {
        host.afterSettling {
            if (!host.open || !host.idle) return@afterSettling
            val lane = track?.let { id -> tracks.firstOrNull { it.optLong("id") == id } }
            if (track != null && (lane == null || lane.optBoolean("locked"))) return@afterSettling
            val ticks = lane?.optJSONArray("items").objects().maxOfOrNull { it.optLong("end") } ?: 0L
            val tpf = maxOf(1L, host.ticksPerFrame)
            val end = if (lane == null) maxOf(0L, sequence.optLong("durationFrames")) else maxOf(0L, ticks / tpf + if (ticks % tpf == 0L) 0L else 1L)
            host.run("playhead.set", JSONObject().put("frame", end), then)
        }
    }

    /** A hold on a clip lifted without moving: its menu (not while busy, recording or under a form). */
    fun openMenu(clip: Long, preview: Boolean, at: androidx.compose.ui.unit.DpOffset? = null): Boolean {
        if (!host.idle || formOpen || clipRef(clip) == null) return false
        menuAt = at ?: androidx.compose.ui.unit.DpOffset.Zero
        menu = VideoClipMenuTarget(clip, preview)
        return true
    }

    /** A project opened or closed: nothing of the last one stays (ripple is off again, the clipboard is empty). */
    fun reset() { closePanel(); ripple = false; clipboardFilled = false; menu = null; pending = false }
}

private fun JSONObject.idOrNull(key: String): Long? = if (isNull(key)) null else optLong(key)

/** The first unlocked audio lane with nothing where a sound [length] ticks long would lie from [start] (ticks). A length
 *  of 0 is unknown: then the lane must be free from [start] on. */
internal fun videoFreeAudioLane(lanes: List<JSONObject>, start: Long, length: Long): JSONObject? {
    val until = if (length > 0 && start <= Long.MAX_VALUE - length) start + length else Long.MAX_VALUE
    return lanes.firstOrNull { lane ->
        !lane.optBoolean("locked") && lane.optJSONArray("items").objects().none { it.optLong("start") < until && it.optLong("end") > start }
    }
}

/**
 * Shared placement rules for file imports and project media. Audio lanes take sound only. A placement overwrites what it
 * lands on, so sound goes to an audio lane that is free there unless the lane was named: music dropped beside a clip must
 * not replace that clip's own sound.
 */
internal fun videoMediaPlacement(snapshot: JSONObject, item: Long, frame: Long, track: Long?): JSONObject {
    val sequence = snapshot.optJSONObject("sequence") ?: JSONObject()
    val audio = sequence.optJSONArray("audio").objects()
    val tracks = sequence.optJSONArray("video").objects() + audio
    fun find(node: JSONObject): JSONObject? = node.optJSONArray("children").objects().firstNotNullOfOrNull {
        if (it.optLong("item", -1) == item) it else find(it)
    }
    val source = snapshot.optJSONObject("project")?.optJSONObject("root")?.let(::find)
    val chosen = tracks.firstOrNull { it.optLong("id") == track }
    val audioLane = chosen != null && audio.any { it.optLong("id") == track }
    val rate = sequence.optJSONObject("settings")?.optJSONObject("frame_rate")
    val perFrame = 254_016_000_000L * (rate?.optLong("den", 1) ?: 1).coerceAtLeast(1) / (rate?.optLong("num", 30) ?: 30).coerceAtLeast(1)
    val start = if (frame <= Long.MAX_VALUE / perFrame) frame * perFrame else Long.MAX_VALUE
    val free = videoFreeAudioLane(audio, start, source?.optLong("duration") ?: 0)
    return JSONObject().put("item", item).put("frame", frame).apply {
        if (source?.optString("type") == "Audio" || audioLane) { // l10n-ok: engine media type
            val destination = if (audioLane) chosen else free
            if (destination != null) put("track", destination.getLong("id")) else put("audioTrack", "new")
            put("video", false).put("audio", true)
        } else {
            if (chosen != null) put("track", chosen.getLong("id"))
            // With every lane taken, the engine's own choice stands (an item without sound can't ask for a new lane).
            if (free != null) put("audioTrack", free.getLong("id"))
        }
    }
}
