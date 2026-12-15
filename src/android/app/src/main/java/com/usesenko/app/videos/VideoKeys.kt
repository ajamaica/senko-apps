package com.usesenko.app.videos

import android.content.Context
import android.view.KeyEvent
import android.view.KeyboardShortcutGroup
import android.view.KeyboardShortcutInfo
import androidx.annotation.StringRes
import androidx.compose.foundation.layout.Box
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.setValue
import androidx.compose.runtime.withFrameNanos
import androidx.compose.ui.Modifier
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.FocusState
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.focus.focusTarget
import androidx.compose.ui.focus.onFocusChanged
import androidx.compose.ui.input.key.KeyEventType
import androidx.compose.ui.input.key.onKeyEvent
import androidx.compose.ui.input.key.type
import androidx.compose.ui.platform.LocalView
import androidx.compose.ui.platform.testTag
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import com.usesenko.app.R
import com.usesenko.app.office.core.OfficeShortcuts.Modifier as KeyModifier
import com.usesenko.app.office.editor.OfficeKeys
import org.json.JSONArray
import org.json.JSONObject

/**
 * The Videos editor's hardware keyboard (V4 Task 12). [ALL] mirrors src/shared/videos/ui/shortcuts.json (VideoKeysTest keeps
 * them equal; docs/design/videos-ios/shortcuts.md lists it). Primary is Ctrl here (Meta chords are the system's, as
 * ImagesKeys); Alt is Alt. iOS twin:
 * VideoKeyCommands.swift, whose outcomes these rules follow. The editor root's focus target (VideosScreen,
 * `videos.editor.keys`) sends its key events to [handle]; the model's side is a [VideoKeysHost].
 */
object VideoKeys {
    /** What a key does. [id]: the JSON's id. [editing]: an edit of the project, swallowed while editing is blocked.
     *  [repeats]: a held key repeats (every other key runs once per press). */
    enum class Action(val id: String, val editing: Boolean = false, val repeats: Boolean = false) {
        PLAY_PAUSE("playPause"), PAUSE("pause"), PLAY("play"),
        STEP_BACK_J("stepBackJ", repeats = true), FRAME_BACK("frameBack", repeats = true), FRAME_FORWARD("frameForward", repeats = true),
        SECOND_BACK("secondBack", repeats = true), SECOND_FORWARD("secondForward", repeats = true),
        SPLIT("split", editing = true), MARK_IN("markIn", editing = true), MARK_OUT("markOut", editing = true),
        CLEAR_IN_OUT("clearInOut", editing = true),
        UNDO("undo", repeats = true), REDO("redo", repeats = true), DELETE("delete", editing = true),
        ZOOM_IN("zoomIn", repeats = true), ZOOM_OUT("zoomOut", repeats = true), ZOOM_FIT("zoomFit"),
    }

    /** One key of an action: the key's character, lowercase, or a name ("space", "left", "right", "backspace", "delete" =
     *  forward delete), with its modifiers. Spelled in the JSON as `primary+shift+z` ([spec]). */
    data class Key(val key: String, val modifiers: Set<KeyModifier>) {
        val spec: String get() = (ORDER.filter { it in modifiers }.map { it.value } + key).joinToString("+")

        companion object {
            private val ORDER = listOf(KeyModifier.PRIMARY, KeyModifier.SHIFT, KeyModifier.ALT, KeyModifier.CONTROL)
            fun parse(spec: String): Key {
                val parts = spec.split("+")
                return Key(parts.last(), parts.dropLast(1).map { name -> KeyModifier.entries.first { it.value == name } }.toSet())
            }
        }
    }

    /** One row of the table. [title]: the JSON's English title; [titleRes]: the string the Meta+/ helper shows (its English
     *  is [title]). */
    class Shortcut(val action: Action, keys: List<String>, val title: String, @StringRes val titleRes: Int) {
        val keys: List<Key> = keys.map(Key::parse)
    }

    val ALL = listOf(
        Shortcut(Action.PLAY_PAUSE, listOf("space"), "Play or pause", R.string.videos_key_play_pause), // l10n-ok: the JSON title; the helper shows titleRes
        Shortcut(Action.PAUSE, listOf("k"), "Pause", R.string.videos_key_pause), // l10n-ok: the JSON title; the helper shows titleRes
        Shortcut(Action.PLAY, listOf("l"), "Play", R.string.videos_key_play), // l10n-ok: the JSON title; the helper shows titleRes
        Shortcut(Action.STEP_BACK_J, listOf("j"), "Step back", R.string.videos_key_step_back), // l10n-ok: the JSON title; the helper shows titleRes
        Shortcut(Action.FRAME_BACK, listOf("left"), "Previous frame", R.string.videos_previous_frame), // l10n-ok: the JSON title; the helper shows titleRes
        Shortcut(Action.FRAME_FORWARD, listOf("right"), "Next frame", R.string.videos_next_frame), // l10n-ok: the JSON title; the helper shows titleRes
        Shortcut(Action.SECOND_BACK, listOf("shift+left"), "Back one second", R.string.videos_key_second_back), // l10n-ok: the JSON title; the helper shows titleRes
        Shortcut(Action.SECOND_FORWARD, listOf("shift+right"), "Forward one second", R.string.videos_key_second_forward), // l10n-ok: the JSON title; the helper shows titleRes
        Shortcut(Action.SPLIT, listOf("s", "primary+b"), "Split at playhead", R.string.videos_label_split_at_playhead), // l10n-ok: the JSON title; the helper shows titleRes
        Shortcut(Action.MARK_IN, listOf("i"), "Mark in", R.string.videos_history_mark_in), // l10n-ok: the JSON title; the helper shows titleRes
        Shortcut(Action.MARK_OUT, listOf("o"), "Mark out", R.string.videos_history_mark_out), // l10n-ok: the JSON title; the helper shows titleRes
        Shortcut(Action.CLEAR_IN_OUT, listOf("alt+x"), "Clear in and out", R.string.videos_history_clear_in_and_out), // l10n-ok: the JSON title; the helper shows titleRes
        Shortcut(Action.UNDO, listOf("primary+z"), "Undo", R.string.videos_undo), // l10n-ok: the JSON title; the helper shows titleRes
        Shortcut(Action.REDO, listOf("primary+shift+z"), "Redo", R.string.videos_redo), // l10n-ok: the JSON title; the helper shows titleRes
        Shortcut(Action.DELETE, listOf("backspace", "delete"), "Delete clip", R.string.videos_label_delete_clip), // l10n-ok: the JSON title; the helper shows titleRes
        Shortcut(Action.ZOOM_IN, listOf("primary+="), "Zoom in", R.string.videos_form_zoom_in), // l10n-ok: the JSON title; the helper shows titleRes
        Shortcut(Action.ZOOM_OUT, listOf("primary+-"), "Zoom out", R.string.videos_form_zoom_out), // l10n-ok: the JSON title; the helper shows titleRes
        Shortcut(Action.ZOOM_FIT, listOf("primary+0"), "Fit timeline", R.string.videos_form_fit_timeline), // l10n-ok: the JSON title; the helper shows titleRes
    )

    /** The action a press names, if any (the key as the table spells it, after [normalize]). */
    fun match(key: String, modifiers: Set<KeyModifier>): Action? = ALL.firstOrNull { item -> item.keys.any { it.key == key && it.modifiers == modifiers } }?.action

    /** Ctrl and the + key (a keypad's, or a layout's own), or Ctrl+Shift+= ("Ctrl +" on a US layout), is the table's Ctrl+=
     *  (iOS: the host reads "+" as ⌘=). */
    fun normalize(key: String, modifiers: Set<KeyModifier>): Pair<String, Set<KeyModifier>> =
        if ((key == "+" || key == "=") && KeyModifier.PRIMARY in modifiers) "=" to modifiers - KeyModifier.SHIFT else key to modifiers

    /** An alternate key the helper leaves out: every key after an action's first, unless it is a Ctrl chord (iOS isHidden). */
    fun isHidden(key: Key, index: Int): Boolean = index > 0 && KeyModifier.PRIMARY !in key.modifiers

    /** What a key does now: [PASS] it goes on to the field or the system; [SWALLOW] taken, nothing runs; [RUN]. */
    enum class Outcome { PASS, SWALLOW, RUN }

    /**
     * What [action] does now (iOS VideoShortcuts.outcome). [typing]: a text field has the keys (the inline title, the Title
     * panel's Text, a form's field), so every key is its own. [editingBlocked]: busy, recording, a clip action on its way or
     * a form open. [canUndo] / [canRedo]: the header's buttons are enabled.
     */
    fun outcome(action: Action, typing: Boolean, editingBlocked: Boolean, canUndo: Boolean, canRedo: Boolean, hasSelection: Boolean): Outcome {
        if (typing) return Outcome.PASS
        if (action.editing && editingBlocked) return Outcome.SWALLOW
        return when (action) {
            Action.UNDO -> if (canUndo) Outcome.RUN else Outcome.SWALLOW
            Action.REDO -> if (canRedo) Outcome.RUN else Outcome.SWALLOW
            Action.DELETE -> if (hasSelection) Outcome.RUN else Outcome.PASS
            else -> Outcome.RUN
        }
    }

    /** What [action] does now on [host] (iOS shortcutOutcome): Undo and Redo follow the header's buttons. */
    fun outcome(action: Action, host: VideoKeysHost, typing: Boolean): Outcome {
        val locked = host.busy || host.recording
        return outcome(action, typing = typing || host.titleTyping, editingBlocked = locked || host.clipActionPending || host.formOpen,
            canUndo = !locked && host.canUndo, canRedo = !locked && host.canRedo, hasSelection = host.selectedClip != null)
    }

    /** The frames a step key moves the playhead ([fps]: the sequence's, rounded); null for the other keys. */
    fun stepFrames(action: Action, fps: Long): Long? = when (action) {
        Action.FRAME_BACK, Action.STEP_BACK_J -> -1
        Action.FRAME_FORWARD -> 1
        Action.SECOND_BACK -> -maxOf(1, fps)
        Action.SECOND_FORWARD -> maxOf(1, fps)
        else -> null
    }

    /** The in and out points in frames (the snapshot's `inPoint` / `outPoint` are ticks), null when unmarked. */
    fun marks(snapshot: JSONObject, ticksPerFrame: Long): Pair<Long?, Long?> {
        val tpf = ticksPerFrame.coerceAtLeast(1)
        fun frame(name: String) = (snapshot.opt(name) as? Number)?.toLong()?.div(tpf)
        return frame("inPoint") to frame("outPoint")
    }

    /**
     * The key handler: a press of [key] with [modifiers] (the table's spelling) on [host]. A key of the table runs (or is
     * swallowed) as [outcome] says; anything else passes. A chord with Meta held ([meta]) always passes: Meta is the
     * system's (Meta+/, Meta+Tab), as in ImagesKeys. A held key ([repeat]) runs again only for the repeating actions;
     * another's repeat is taken and does nothing.
     */
    fun dispatch(key: String, modifiers: Set<KeyModifier>, repeat: Boolean, host: VideoKeysHost, typing: Boolean, meta: Boolean = false): Outcome {
        if (!host.open || meta) return Outcome.PASS
        val (name, mods) = normalize(key, modifiers)
        val action = match(name, mods) ?: return Outcome.PASS
        val outcome = outcome(action, host, typing)
        if (outcome != Outcome.RUN) return outcome
        if (repeat && !action.repeats) return Outcome.SWALLOW
        perform(action, host)
        return outcome
    }

    /** A hardware key event at the editor's root ([dispatch]). Key up, Fn and Meta chords pass; Ctrl is Primary. */
    fun handle(event: KeyEvent, host: VideoKeysHost, typing: Boolean): Outcome {
        if (event.action != KeyEvent.ACTION_DOWN || event.isFunctionPressed) return Outcome.PASS
        val key = OfficeKeys.namedKey(event) ?: return Outcome.PASS
        return dispatch(key, OfficeKeys.modifiers(event), event.repeatCount > 0, host, typing, meta = event.isMetaPressed)
    }

    /** Runs [action] (its outcome already RUN) through the same paths as the controls: a title being typed, or a Title
     *  panel change still waiting, is written first, then one command. */
    fun perform(action: Action, host: VideoKeysHost) {
        stepFrames(action, host.nominalFps)?.let { host.stepFrame(it); return }
        when (action) {
            Action.PLAY_PAUSE -> host.togglePlay()
            Action.PAUSE -> host.pause()
            // Forward at 1× only: L plays when paused and leaves playback alone.
            Action.PLAY -> if (!host.isPlaying) host.togglePlay()
            // The tool strip's Split: the selected clip at the playhead (nothing selected: the strip's Split is disabled too).
            Action.SPLIT -> if (host.selectedClip != null) host.runEdit("sequence.addEdit", JSONObject())
            // The playhead as shown (the playback clock while playing): the edit that stops playback lands there too.
            Action.MARK_IN, Action.MARK_OUT -> host.runEdit(if (action == Action.MARK_IN) "markers.markIn" else "markers.markOut",
                JSONObject().put("time", host.frame * host.ticksPerFrame).put("target", "program"))
            Action.CLEAR_IN_OUT -> if (host.marks.first != null || host.marks.second != null)
                host.runEdit("markers.clearInOut", JSONObject().put("target", "program"))
            Action.UNDO -> host.undo()
            Action.REDO -> host.redo()
            Action.DELETE -> host.selectedClip?.let { host.runEdit("edit.clear", JSONObject().put("clips", JSONArray().put(it))) }
            Action.ZOOM_IN -> host.view.zoomTimelineFromKeys(host.view.timelineZoom * 2, host.frame)
            Action.ZOOM_OUT -> host.view.zoomTimelineFromKeys(host.view.timelineZoom / 2, host.frame)
            Action.ZOOM_FIT -> host.view.zoomTimelineFromKeys(1.0, host.frame)
            else -> Unit
        }
    }

    /** The key code the Meta+/ helper shows for a table key. */
    fun keyCode(key: String): Int? = if (key == "-") KeyEvent.KEYCODE_MINUS else OfficeKeys.keyCode(key)

    /** The Meta+/ helper's group (the editor's name), localized: each action's first key and every Ctrl chord. */
    fun helperGroups(context: Context): List<KeyboardShortcutGroup> {
        val items = ALL.flatMap { item ->
            item.keys.filterIndexed { index, key -> !isHidden(key, index) }.mapNotNull { key ->
                val code = keyCode(key.key) ?: return@mapNotNull null
                KeyboardShortcutInfo(context.getString(item.titleRes), code, OfficeKeys.meta(key.modifiers))
            }
        }
        return listOf(KeyboardShortcutGroup(context.getString(R.string.videos_library_title), items))
    }
}

/** The editor's side of the keys (VideosModel's, [videoKeysHost]; a fake in VideoKeysTest). */
interface VideoKeysHost {
    /** A project is open in the editor. */
    val open: Boolean
    val busy: Boolean
    /** A voice-over is recording. */
    val recording: Boolean
    /** A clip action's commands are on their way (the timeline's `pending`). */
    val clipActionPending: Boolean
    /** A command form, the Title or Transition panel, or Editing tools are open (VideosModel.formOpen). */
    val formOpen: Boolean
    /** A title is being typed (inline or in the Title panel): every key is the field's. */
    val titleTyping: Boolean
    /** The snapshot's `canUndo` / `canRedo` (the header also needs the editor idle). */
    val canUndo: Boolean
    val canRedo: Boolean
    /** The selected clip's id, null when none. */
    val selectedClip: Long?
    val isPlaying: Boolean
    /** The playhead as shown (the playback clock while playing). */
    val frame: Long
    val ticksPerFrame: Long
    /** The sequence's frame rate, rounded. */
    val nominalFps: Long
    /** The in and out points (frames), null when unmarked. */
    val marks: Pair<Long?, Long?>
    /** The timeline's zoom and leading frame. */
    val view: VideoEditorViewState
    fun togglePlay()
    fun pause()
    fun stepFrame(frames: Long)
    fun runEdit(id: String, params: JSONObject)
    fun undo()
    fun redo()
}

/** The model's side of the keys: each one goes through the control's own path. */
internal fun VideosModel.videoKeysHost(): VideoKeysHost = object : VideoKeysHost {
    private val model = this@videoKeysHost
    override val open get() = model.open
    override val busy get() = model.busy
    override val recording get() = model.recordingSince != null
    override val clipActionPending get() = model.timeline.pending
    override val formOpen get() = model.formOpen
    override val titleTyping get() = model.titles.editing != null
    override val canUndo get() = model.snapshot.optBoolean("canUndo")
    override val canRedo get() = model.snapshot.optBoolean("canRedo")
    override val selectedClip get() = model.selected?.optLong("clip")
    override val isPlaying get() = model.isPlaying
    override val frame get() = model.frame
    override val ticksPerFrame get() = model.ticksPerFrame
    override val nominalFps get() = model.nominalFps
    override val marks get() = model.inOutFrames
    override val view get() = model.editorView
    override fun togglePlay() = model.togglePlay()
    override fun pause() = model.titles.afterSettling { model.pausePlayback() }
    override fun stepFrame(frames: Long) = model.stepFrame(frames)
    override fun runEdit(id: String, params: JSONObject) { model.runEdit(id, params) }
    // The header's Undo: the Senko notice steps aside first.
    override fun undo() { model.dismissSenkoUpdate(); model.undo() }
    override fun redo() = model.redo()
}

/** The in and out points on the ruler (frames), null when unmarked. */
val VideosModel.inOutFrames: Pair<Long?, Long?> get() = VideoKeys.marks(snapshot, ticksPerFrame)

/**
 * The editor's hardware keyboard (VideoKeys) reaches it through this focus target around the whole editor (`videos.editor.keys`,
 * Photos' and Slides' rule): above every arrangement, so compact, landscape, wide and tabletop all have it and a fold,
 * rotation or mode change keeps it. Keys go first to whatever has the focus (a text field types them); what it leaves
 * comes here. A text field with the focus, or a title being typed, has every key (VideoKeys' `typing`).
 *
 * It takes the focus when the editor opens and when something that may have held it goes away ([reclaimKeys] changes: a
 * form, sheet, dialog or alert, the layout mode, a title's typing ending), and shortly after the focus leaves the editor
 * altogether (a field's Done clears it). It never takes the focus from a field or control inside the editor that has it,
 * and never while a title is being typed (the field's blur would end the session; iOS fix round 1): the session's end
 * reclaims.
 */
@Composable
internal fun VideoEditorKeys(model: VideosModel, reclaimKeys: List<Any?>, modifier: Modifier, content: @Composable () -> Unit) {
    val keys = remember { FocusRequester() }
    val host = remember(model) { model.videoKeysHost() }
    val view = LocalView.current
    val scope = rememberCoroutineScope()
    var focus by remember { mutableStateOf<FocusState?>(null) }
    val typingTitle by rememberUpdatedState(model.titles.editing != null)
    val reclaim = {
        val state = focus
        // Nothing in the editor has the focus (a focused field or control keeps it), and no title is being typed.
        if (!typingTitle && model.open && (state == null || !state.hasFocus)) runCatching { keys.requestFocus() }
    }
    LaunchedEffect(*(reclaimKeys + typingTitle).toTypedArray()) { withFrameNanos {}; reclaim() }
    Box(modifier.onKeyEvent { event ->
        val owns = focus?.isFocused == true
        event.type == KeyEventType.KeyDown &&
            VideoKeys.handle(event.nativeKeyEvent, host, typing = !owns && view.onCheckIsTextEditor()) != VideoKeys.Outcome.PASS
    }.focusRequester(keys).onFocusChanged { state ->
        focus = state
        if (!state.hasFocus) scope.launch { delay(300); reclaim() }
    }.focusTarget().testTag("videos.editor.keys")) { content() }
}
