package com.usesenko.app.videos

import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.compose.ui.geometry.Offset
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Job
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import org.json.JSONArray
import org.json.JSONObject
import kotlin.math.roundToLong

/** A title layer: one text layer of a graphic clip (the layer index counts the clip's layers, as the engine does). */
data class VideoTitleTarget(val clip: Long, val layer: Int) {
    val preview: VideoPreviewTarget get() = VideoPreviewTarget.Layer(clip, layer)
}

/**
 * One typing session on a title's text (the inline field on the preview or the Title panel's Text field). Each change is
 * sent as `graphics.setText` 0.4 s after the last keystroke and once more when the session ends; the session's first
 * command starts a new "Edit Text" undo step and the rest merge into it, so one session is one undo step (the merge rule:
 * [VideoTitleModel.sendText]). iOS twin: `VideoTitleEditing` (VideoTitleEditing.swift).
 */
data class VideoTitleEditing(
    val target: VideoTitleTarget,
    /** Tells sessions apart (the merge rule). */
    val session: Int,
    val text: String,
    /** What the engine holds or will hold (the session's last `graphics.setText` asked, else the text it started with). */
    val sent: String,
    /** The field sits on the preview (else the Title panel's Text field types). */
    val inline: Boolean,
    /** A new title: the field opens with its placeholder text selected, so typing replaces it. */
    val selectAll: Boolean = false,
    /** The box the field covers (sequence px), kept while the overlays refresh under the typing. */
    val quad: List<Offset> = emptyList(),
)

/** What the title tools need from the editor (VideosModel); a unit test swaps in a recorder. */
interface VideoTitleHost {
    val snapshot: JSONObject
    /** An engine call runs: the title queue waits for it. */
    val busy: Boolean
    val open: Boolean
    val isPlaying: Boolean
    val sampling: Boolean
    val ticksPerFrame: Long
    val nominalFps: Long
    /** The sequence frame (width, height) in pixels. */
    val frameSize: Pair<Double, Double>
    /** One command and the refresh after it; [onSuccess] once both landed (never when it failed or was not started). */
    fun run(id: String, params: JSONObject, onSuccess: (() -> Unit)? = null)
    /** Several commands as one piece of work (each its own undo step). */
    fun runAll(steps: List<Pair<String, JSONObject>>)
    /** Ask Senko holds the editor: edits that would wait in the title queue are refused instead (they would land after the
     *  release, on top of Senko's step). */
    val askHolding: Boolean get() = false
}

/**
 * Titles (V3): Media ▸ Title adds one and types it on the preview, a tap on a selected title types it again, and the Title
 * panel's controls write one command each. Title commands run one after another in a queue (an older text never lands
 * after a newer one); Play, Done, Undo, Redo, the Senko banner's Undo and the frame steps settle the typing first.
 * iOS twin: the `VideosModel` extension in VideoTitleEditing.swift.
 */
class VideoTitleModel(private val host: VideoTitleHost, private val preview: VideoPreviewModel, private val scope: CoroutineScope) {
    companion object {
        /** Typing is sent this long after the last change (ms). */
        const val DEBOUNCE_MILLIS = 400L
        /** The Title panel opens in the form host as this pseudo-command (it has no engine command of its own). */
        const val PANEL_ID = "videos.title"
        val panelCommand: JSONObject = JSONObject().put("id", PANEL_ID).put("supported", true).put("enabled", true).put("fields", JSONArray())
        /** Text layers are `graphic_text` effects; shapes are `graphic_shape`. Both count as layers. */
        const val TEXT_LAYER = "graphic_text"
        val LAYER_EFFECTS = setOf("graphic_text", "graphic_shape")
        /** The inline field never goes below this size (sp), so it stays legible on a small preview. */
        const val FIELD_MIN_SP = 12f

        /** A text layer (shapes have no text). */
        fun isTitle(item: VideoOverlayItem): Boolean = item.isLayer && item.text != null

        /** The first text layer of a graphic clip (the Clip panel's Title row); null for any other clip. */
        fun firstTitle(clip: JSONObject?): VideoTitleTarget? {
            clip ?: return null
            val layers = clip.optJSONArray("effects").objects().filter { it.optString("effect") in LAYER_EFFECTS }
            val layer = layers.indexOfFirst { it.optString("effect") == TEXT_LAYER }.takeIf { it >= 0 } ?: return null
            return VideoTitleTarget(clip.optLong("clip"), layer)
        }
    }

    var editing by mutableStateOf<VideoTitleEditing?>(null); private set
    /** The Title panel's layer, and whether the panel is open (in the form host, as [panelCommand]). */
    var panelTarget by mutableStateOf<VideoTitleTarget?>(null); private set
    private val panelShown = mutableStateOf(false)
    /** The Title panel is the open form. A change tells [onPanelChange] (the editor's open form, VideoFormOwner). */
    var panelOpen: Boolean
        get() = panelShown.value
        private set(value) { if (value != panelShown.value) { panelShown.value = value; onPanelChange() } }
    /** Called whenever [panelOpen] changes (VideosModel: the open form changed). */
    var onPanelChange: () -> Unit = {}
    /** A Title panel change waiting for its debounce (a color pick); [settle] writes it at once. */
    var pendingWrite by mutableStateOf<PendingWrite?>(null); private set
    data class PendingWrite(val target: VideoTitleTarget, val key: String, val value: Any, val job: Job)

    private var debounceJob: Job? = null
    private var editJob: Job? = null
    private var sessions = 0
    /** The session whose `graphics.setText` was applied last and the revision its refresh left (the merge rule). */
    private var step: Pair<Int, String?>? = null
    /** Per title: the text last sent or queued and the revision when it was asked ([text]). */
    private val seeds = mutableMapOf<VideoTitleTarget, Pair<String, String?>>()

    private val revision: String? get() = host.snapshot.opt("revision")?.takeIf { it != JSONObject.NULL }?.toString()
    private val sequence: JSONObject get() = host.snapshot.optJSONObject("sequence") ?: JSONObject()

    // Snapshot

    /** The effect index of [target]'s layer in its clip (null when the clip or the layer is gone). */
    fun effectIndex(target: VideoTitleTarget): Int? {
        val effects = preview.snapshotClip(target.clip)?.optJSONArray("effects").objects()
        val layers = effects.indices.filter { effects[it].optString("effect") in LAYER_EFFECTS }
        val index = layers.getOrNull(target.layer) ?: return null
        return index.takeIf { effects[it].optString("effect") == TEXT_LAYER }
    }

    /** The layer's parameter [key] as the snapshot holds it (null when it was never set: the engine default applies). */
    fun param(target: VideoTitleTarget, key: String): Any? {
        val index = effectIndex(target) ?: return null
        val value = preview.snapshotClip(target.clip)?.optJSONArray("effects")?.optJSONObject(index)?.optJSONObject("params")?.optJSONObject(key)?.opt("value")
        return value?.takeIf { it != JSONObject.NULL }
    }

    /** What [target] reads as far as the title commands go: the text last sent (or queued) for it while the engine's
     *  refresh has not caught up (a command still queued, or no revision since it was asked), else the snapshot's. A new
     *  session starts from here, never from a stale snapshot or overlay. */
    fun text(target: VideoTitleTarget, fallback: String? = null): String {
        seeds[target]?.let { (text, at) -> if (queuePending || at == revision) return text }
        return param(target, "text")?.toString() ?: fallback.orEmpty()
    }

    // Add a title, the panel

    /** Media ▸ Title: a 5 s title reading [placeholder] (96 px) at the frame's centre at the playhead; the new layer is
     *  selected, the Title panel opens and the text is typed on the preview, its placeholder selected. */
    fun addTitle(placeholder: String) = afterSettling { insertTitle(placeholder) }

    /** A title still being typed was written first (it keeps its own text and undo step). */
    private fun insertTitle(placeholder: String) {
        val (w, h) = host.frameSize
        val params = JSONObject().put("text", placeholder).put("position", JSONArray(listOf(w / 2, h / 2))).put("size", 96).put("seconds", 5)
            .put("time", sequence.optLong("playhead"))
        host.run("graphics.newText", params) {
            val output = host.snapshot.optJSONObject("output")
            if (output != null && output.has("clip") && !output.isNull("clip")) {
                added(VideoTitleTarget(output.getLong("clip"), output.optInt("layer")), placeholder)
                return@run
            }
            // No reply: the top title at the playhead, once the overlays are read.
            scope.launch {
                preview.refreshOverlays()
                val item = preview.overlays.firstOrNull(::isTitle) ?: return@launch
                added(VideoTitleTarget(item.clip, item.layer ?: 0), item.text ?: placeholder)
            }
        }
    }

    private fun added(target: VideoTitleTarget, text: String) {
        preview.select(target.preview)
        openPanel(target)
        begin(target, text, inline = true, selectAll = true)
    }

    /** Opens the Title panel (in the form host) for [target], which the preview selects too. */
    fun openPanel(target: VideoTitleTarget) {
        panelTarget = target
        if (preview.target?.isShape != true) preview.target = target.preview
        panelOpen = true
    }

    /** The panel closes (its close button, the scrim, Back, another tool): the Text field's session ends and a change
     *  still waiting is written. */
    fun closePanel() {
        if (!panelOpen) return
        panelOpen = false
        if (editing?.inline == false) end()
        flushWrite()
    }

    // Typing

    /** Starts a typing session (ending another one first). [text]: what the caller saw, used only when neither the
     *  snapshot nor a text sent for the layer that has not reached the snapshot yet ([text]) knows better. */
    fun begin(target: VideoTitleTarget, text: String, inline: Boolean, selectAll: Boolean = false) {
        editing?.let { current ->
            if (current.target == target) { editing = current.copy(inline = inline); return }
            end()
        }
        editJob?.cancel(); editJob = null
        preview.cancelGesture()
        val seeded = if (seeds.containsKey(target) || effectIndex(target) != null) text(target, text) else text
        val quad = preview.overlays.firstOrNull { it.isLayer && it.clip == target.clip && it.layer == target.layer }?.quad.orEmpty()
        sessions += 1
        editing = VideoTitleEditing(target, sessions, seeded, seeded, inline, selectAll, quad)
    }

    /** A change in the field: kept, and sent once no other change follows within [DEBOUNCE_MILLIS]. */
    fun type(text: String) {
        val current = editing ?: return
        if (current.text == text) return
        editing = current.copy(text = text, selectAll = false)
        debounceJob?.cancel()
        debounceJob = scope.launch {
            delay(DEBOUNCE_MILLIS)
            debounceJob = null
            sendText()
        }
    }

    /**
     * Sends the session's text when the engine does not hold it yet. True when a command went out.
     *
     * The merge rule (FilmCraft's `graphics.setText` merge has no key: `merge:true` folds into whatever "Edit Text" step
     * is on top of the undo stack), decided when the command runs, not when it is queued:
     * 1. `merge:true` only when this session's own `setText` was applied and nothing changed the project since ([step]
     *    holds the session and the revision its refresh left). So a session's first send is `merge:false` (one session
     *    never folds into the one before it), and a send that failed or was dropped never counts.
     * 2. Any other title command (a Title panel property, the duration, a delete) or any other edit between two sends
     *    clears that, so the next send is `merge:false` again (the session continues as a new undo step rather than
     *    folding into the wrong one).
     */
    private fun sendText(): Boolean {
        val current = editing ?: return false
        if (current.text == current.sent) return false
        editing = current.copy(sent = current.text)
        val target = current.target
        val session = current.session
        val text = current.text
        seeds[target] = text to revision
        enqueue {
            val merge = step?.first == session && step?.second == revision
            val params = JSONObject().put("clip", target.clip).put("layer", target.layer).put("text", text).put("merge", merge)
            val before = revision
            host.run("graphics.setText", params) {
                step = session to revision
                // The snapshot holds the text now.
                if (seeds[target]?.first == text) seeds.remove(target)
            }
            // Refused or failed (busy clears with the revision unmoved): the engine never took this text, so a new session
            // starts from the snapshot's, not from it.
            scope.launch {
                while (host.busy) delay(30)
                if (revision == before && seeds[target]?.first == text) seeds.remove(target)
            }
        }
        return true
    }

    /** Ends the session (Return, a tap outside the field, Done, Play, the panel closing): the pending text is sent once; an
     *  empty title deletes its layer (one more undo step). True when a command went out. */
    fun end(): Boolean {
        debounceJob?.cancel(); debounceJob = null
        val current = editing ?: return false
        if (current.text.isEmpty()) {
            editing = null
            if (preview.target == current.target.preview) preview.target = null
            if (panelTarget == current.target && panelOpen) { panelOpen = false; panelTarget = null }
            seeds.remove(current.target)
            sendSteps(listOf("graphics.deleteLayer" to JSONObject().put("clip", current.target.clip).put("layer", current.target.layer)))
            return true
        }
        val sent = sendText()
        editing = null
        return sent
    }

    /** The inline field lost the keyboard (another field took it, the field went away): its session ends. */
    fun fieldBlurred() { if (editing?.inline == true) end() }

    /** Ends a typing session and writes a Title panel change still waiting. True when either sent a command or title
     *  commands are still queued: act after them ([afterCommands]). */
    fun settle(): Boolean {
        val ended = end()
        val flushed = flushWrite()
        return ended || flushed || queuePending
    }

    /** [action] once the title work is settled: at once when nothing was waiting, else after the title commands land.
     *  Undo, Redo and the frame steps go through here. */
    fun afterSettling(action: () -> Unit) {
        // Undo, Redo, a control's edit, a timeline command: refused while Ask Senko holds the editor, never queued past it.
        if (host.askHolding) return
        settle(); afterCommands(action)
    }

    /** An edit from a control (Split, Delete, Place, a form's Apply): the typing is written first, then [id] runs. */
    fun runEdit(id: String, params: JSONObject, onSuccess: (() -> Unit)? = null) = afterSettling { host.run(id, params, onSuccess) }

    /** For Play, Done and the Senko banner's Undo: when a session or a panel change is open, it is settled and [action]
     *  (the caller again) runs after it lands; true when that happened, so the caller stops here. */
    fun deferUntilSettled(action: () -> Unit): Boolean {
        if (editing == null && pendingWrite == null) return false
        if (!settle()) return false
        afterCommands(action)
        return true
    }

    /** Runs [action] after the title commands sent so far have landed (at once when none are waiting). */
    fun afterCommands(action: () -> Unit) {
        if (!queuePending && !host.busy) { action(); return }
        enqueue(whenClosed = true, action)
    }

    /** Title commands other than the text: one step each, in order. */
    fun sendSteps(steps: List<Pair<String, JSONObject>>) {
        if (steps.isEmpty() || host.askHolding) return
        // Another title command between two sends of a session: the next send opens a new step (rule 2).
        step = null
        enqueue { if (steps.size == 1) host.run(steps[0].first, steps[0].second) else host.runAll(steps) }
    }

    // The queue: each item runs once the model is free (and the project still open, unless `whenClosed`), in order.
    // `run` marks the model busy at once, so the next item waits for this one's refresh.

    private class Work(val whenClosed: Boolean, val action: () -> Unit)
    private val queue = ArrayDeque<Work>()
    private var drainJob: Job? = null
    /** Title work is queued (not yet handed to the engine). */
    val queuePending: Boolean get() = queue.isNotEmpty() || drainJob != null

    private fun enqueue(whenClosed: Boolean = false, action: () -> Unit) {
        queue.addLast(Work(whenClosed, action))
        if (drainJob != null) return
        // Free now: run what can run at once (the first item marks the model busy).
        while (queue.isNotEmpty() && !host.busy) {
            val work = queue.removeFirst()
            if (work.whenClosed || host.open) work.action()
        }
        if (queue.isEmpty()) return
        drainJob = scope.launch {
            try {
                while (queue.isNotEmpty()) {
                    while (host.busy && host.open) delay(30)
                    val work = queue.removeFirst()
                    if (work.whenClosed || host.open) work.action()
                }
            } finally { drainJob = null }
        }
    }

    // Title panel commands

    /** One property of the title layer, one command (one undo step): `graphics.set {props:{key: value}}`. */
    fun setProp(target: VideoTitleTarget, key: String, value: Any) {
        sendSteps(listOf("graphics.set" to JSONObject().put("clip", target.clip).put("layer", target.layer).put("props", JSONObject().put(key, value))))
    }

    /** [setProp] once the changes stop for [DEBOUNCE_MILLIS] (a color). A different property's change still waiting is
     *  written first. Close, Play, Undo and the panel closing write it at once ([settle]). */
    fun setPropLater(target: VideoTitleTarget, key: String, value: Any) {
        pendingWrite?.let { if (it.key != key || it.target != target) flushWrite() }
        pendingWrite?.job?.cancel()
        val job = scope.launch {
            delay(DEBOUNCE_MILLIS)
            flushWrite()
        }
        pendingWrite = PendingWrite(target, key, value, job)
    }

    /** Writes the Title panel change still waiting, if any. True when it did. */
    fun flushWrite(): Boolean {
        val pending = pendingWrite ?: return false
        pendingWrite = null
        pending.job.cancel()
        setProp(pending.target, pending.key, pending.value)
        return true
    }

    /** The title clip's length, [seconds] long: its end moves (`timeline.trim`, regular), snapped to whole frames. */
    fun setDuration(target: VideoTitleTarget, seconds: Double) {
        val clip = preview.snapshotClip(target.clip) ?: return
        val frames = (seconds * host.nominalFps).roundToLong()
        val delta = (frames - clip.optLong("durationFrames")) * host.ticksPerFrame
        if (delta == 0L) return
        sendSteps(listOf("timeline.trim" to JSONObject().put("clip", target.clip).put("edge", "out").put("mode", "regular").put("delta", delta)))
    }

    // The preview's hooks (VideoPreviewModel)

    /** Typing on the preview. */
    val typingInline: Boolean get() = editing?.inline == true

    /** A tap on the monitor while a title is typed on the preview ends the typing and does nothing else (true). */
    fun tapWhileTyping(): Boolean {
        if (!typingInline) return false
        end()
        return true
    }

    /** Any new tap cancels a "tap again to type" still waiting (the second tap of a double tap included). */
    fun cancelPendingEdit() { editJob?.cancel(); editJob = null }

    /** A title chosen on the preview: the open panel follows it; a tap on the title that was already selected starts typing
     *  it once the double-tap window closes with the title still selected, paused and not sampling. */
    fun titleTapped(target: VideoTitleTarget, reselected: Boolean, text: String) {
        if (panelOpen) panelTarget = target
        if (!reselected) return
        editJob = scope.launch {
            delay(VideoPreviewModel.DOUBLE_TAP_MILLIS)
            editJob = null
            if (preview.target != target.preview || host.isPlaying || host.sampling || editing != null) return@launch
            begin(target, text, inline = true)
        }
    }

    /** The overlays refreshed: the field being typed follows its title's new box (the text grows as it is sent). */
    fun overlaysChanged(items: List<VideoOverlayItem>) {
        val current = editing ?: return
        val item = items.firstOrNull { it.isLayer && it.clip == current.target.clip && it.layer == current.target.layer } ?: return
        if (item.quad != current.quad) editing = current.copy(quad = item.quad)
    }

    /** After a refresh: the title being typed is gone (an undo, the agent), so there is nothing left to write the text to. */
    fun snapshotChanged() {
        val current = editing ?: return
        if (host.snapshot.has("sequence") && effectIndex(current.target) == null) { debounceJob?.cancel(); debounceJob = null; editing = null }
    }

    /** A project opened or closed: nothing of the last one stays. */
    fun reset() {
        editJob?.cancel(); editJob = null; debounceJob?.cancel(); debounceJob = null
        // The waiting write goes first: closing the panel below tells the editor, which would write it.
        pendingWrite?.job?.cancel(); pendingWrite = null
        editing = null; panelTarget = null; panelOpen = false; step = null; seeds.clear()
    }
}
