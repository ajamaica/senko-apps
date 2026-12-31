package com.usesenko.app.videos

import com.usesenko.app.ui.theme.SenkoControl
import com.usesenko.app.ui.theme.SenkoSpace
import com.usesenko.app.ui.theme.SenkoOpacity
import com.usesenko.app.ui.theme.SenkoIconSize
import com.usesenko.app.ui.theme.SenkoRadius
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.Add
import androidx.compose.material.icons.outlined.Crop
import androidx.compose.material.icons.outlined.Tonality
import androidx.compose.material.icons.outlined.Tune
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableDoubleStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.onClick
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import com.usesenko.app.R
import com.usesenko.app.ui.direction.leftToRight
import org.json.JSONArray
import org.json.JSONObject
import kotlin.math.abs

/**
 * The Clip list's pure rules (the wide inspector's Properties and the phone's Clip sheet): the header's place line, the
 * inline Volume and Speed (what they read from the snapshot and the one command each release writes), when the editor
 * refuses a write, and the effects a person added. iOS twin: VideoClipHeader.swift (`place`, the VideosModel extension).
 */
object VideoClipQuick {
    /** `V1 · 00:07:00 – 00:16:12`: the clip's track (V1… then A1…, as the timeline's headers) and its in and out on the
     *  sequence, as the timeline's timecodes. */
    fun place(clip: JSONObject, sequence: JSONObject): String {
        val track = trackCode(clip, sequence)
        val rate = sequence.optJSONObject("settings")?.optJSONObject("frame_rate")
        // Rounded frames per second (VideosModel.nominalFps), the timeline's timecode field.
        val fps = maxOf(1L, Math.round((rate?.optDouble("num", 30.0) ?: 30.0) / (rate?.optDouble("den", 1.0) ?: 1.0).coerceAtLeast(1.0)))
        val total = maxOf(1, sequence.optLong("durationFrames"))
        val start = clip.optLong("startFrame")
        val end = if (clip.has("endFrame") && !clip.isNull("endFrame")) clip.optLong("endFrame") else start + clip.optLong("durationFrames")
        val span = "${timecode(start, fps, total)} – ${timecode(end, fps, total)}"
        return track?.let { "$it · $span" } ?: span
    }

    /** `V1` or `A2`: the short name of the track holding [clip], as the timeline's headers; null when no track holds it. */
    fun trackCode(clip: JSONObject, sequence: JSONObject): String? {
        val id = clip.optLong("clip")
        fun owns(track: JSONObject) = track.optJSONArray("items").objects().any { it.optLong("clip") == id }
        return sequence.optJSONArray("video").objects().indexOfFirst(::owns).takeIf { it >= 0 }?.let { "V${it + 1}" } // l10n-ok: a track's short name
            ?: sequence.optJSONArray("audio").objects().indexOfFirst(::owns).takeIf { it >= 0 }?.let { "A${it + 1}" } // l10n-ok: a track's short name
    }

    /** The clips of a Move whose row was changed. Only these are sent: a linked partner left alone is carried along by the
     *  engine, where listing it at its old start would pin it there and leave picture and sound apart. */
    fun moved(clips: List<JSONObject>, starts: Map<Long, Long>): List<JSONObject> =
        clips.filter { clip -> starts[clip.optLong("clip")]?.let { it != clip.optLong("startFrame") } ?: false }

    private fun items(sequence: JSONObject, audioOnly: Boolean = false): List<JSONObject> =
        (if (audioOnly) sequence.optJSONArray("audio").objects() else sequence.optJSONArray("video").objects() + sequence.optJSONArray("audio").objects())
            .flatMap { it.optJSONArray("items").objects() }

    /** The timeline item of clip [id], null once it is gone (deleted, or undone away). */
    fun clipItem(sequence: JSONObject, id: Long): JSONObject? = items(sequence).firstOrNull { it.optLong("clip") == id }

    /** [clip]'s volume (clip gain, dB): its own on an audio track, else its linked audio's; null for a clip with no sound
     *  (`clip.audioGain` changes audio-track clips only, the selection's links included). */
    fun volume(sequence: JSONObject, clip: JSONObject?): Double? {
        clip ?: return null
        val audio = items(sequence, audioOnly = true)
        if (audio.any { it.optLong("clip") == clip.optLong("clip") }) return clip.optDouble("gainDb", 0.0)
        if (!clip.has("link") || clip.isNull("link")) return null
        val link = clip.optString("link")
        return audio.firstOrNull { it.has("link") && !it.isNull("link") && it.optString("link") == link }?.optDouble("gainDb", 0.0)
    }

    /** [clip]'s speed in percent (100: normal), whichever way it plays; null with nothing selected. */
    fun speedPercent(clip: JSONObject?): Double? {
        clip ?: return null
        val speed = if (!clip.has("speed") || clip.isNull("speed")) 1.0 else clip.optDouble("speed", 1.0)
        return abs(speed) * 100
    }

    /** The audio-track clips that carry [clip]'s sound: itself on an audio track, else the audio clips linked to it;
     *  empty for a clip with no sound or one that is gone. */
    fun soundClips(sequence: JSONObject, clip: Long): List<Long> {
        val item = clipItem(sequence, clip) ?: return emptyList()
        val audio = items(sequence, audioOnly = true)
        if (audio.any { it.optLong("clip") == clip }) return listOf(clip)
        if (!item.has("link") || item.isNull("link")) return emptyList()
        val link = item.optString("link")
        return audio.filter { it.has("link") && !it.isNull("link") && it.optString("link") == link }.map { it.optLong("clip") }
    }

    /**
     * Ripple delete's steps for the clips [removed] (ids): one `edit.clear`, then one `timeline.move` that brings the later
     * clips of the tracks that held them earlier by what was removed before each, with the linked partners those clips
     * have on other tracks. Only those tracks close up: a title or music beside the clip stays where it is (the engine's
     * own ripple delete moves every track and refuses when a clip on another one spans the cut). Null when that cannot be
     * done cleanly (a locked track is involved, a clip and its partner would move by different amounts, or a moved clip
     * would land on one that stays): the caller falls back to the engine's `edit.rippleDelete`. iOS twin:
     * `VideosModel.rippleDeleteSteps`.
     */
    fun rippleDeleteSteps(removed: List<Long>, sequence: JSONObject): List<Pair<String, JSONObject>>? {
        val lanes = sequence.optJSONArray("video").objects() + sequence.optJSONArray("audio").objects()
        val gone = removed.toSet()
        val shifts = mutableMapOf<Long, Long>(); val linkShifts = mutableMapOf<Long, Long>()
        fun JSONObject.link(): Long? = if (isNull("link") || !has("link")) null else optLong("link")
        for (lane in lanes) {
            val items = lane.optJSONArray("items").objects()
            val cut = items.filter { it.optLong("clip") in gone }
            if (cut.isEmpty()) continue
            if (lane.optBoolean("locked")) return null
            for (item in items.filter { it.optLong("clip") !in gone }) {
                val shift = cut.filter { it.optLong("end") <= item.optLong("start") }.sumOf { it.optLong("end") - it.optLong("start") }
                if (shift <= 0) continue
                shifts[item.optLong("clip")] = shift
                val link = item.link() ?: continue
                if (linkShifts[link]?.let { it != shift } == true) return null
                linkShifts[link] = shift
            }
        }
        // Partners on tracks that lost nothing follow their clip; one on a track that did must move as its clip does.
        for (lane in lanes) for (item in lane.optJSONArray("items").objects().filter { it.optLong("clip") !in gone }) {
            val shift = item.link()?.let { linkShifts[it] } ?: continue
            val own = shifts[item.optLong("clip")]
            when {
                own != null -> if (own != shift) return null
                lane.optBoolean("locked") -> return null
                else -> shifts[item.optLong("clip")] = shift
            }
        }
        val moves = JSONArray()
        for (lane in lanes) {
            var end = Long.MIN_VALUE
            val kept = lane.optJSONArray("items").objects().filter { it.optLong("clip") !in gone }
                .map { it to it.optLong("start") - (shifts[it.optLong("clip")] ?: 0L) }.sortedBy { it.second }
            for ((item, start) in kept) {
                if (start < 0 || start < end) return null
                end = start + (item.optLong("end") - item.optLong("start"))
                if (item.optLong("clip") in shifts) moves.put(JSONObject().put("clip", item.optLong("clip")).put("track", lane.optLong("id")).put("time", start))
            }
        }
        val steps = mutableListOf("edit.clear" to JSONObject().put("clips", JSONArray(removed)))
        if (moves.length() > 0) steps += "timeline.move" to JSONObject().put("moves", moves).put("insert", false).put("copy", false).put("linked", false)
        return steps
    }

    /**
     * The effects Add effect offers for [clip]: the command's [allowed] ones (all when empty) of the kind its track takes,
     * picture effects for a clip on a video track and sound effects for one on an audio track. The engine adds an effect
     * only to tracks of its kind, so the other kind would change nothing and say nothing. No clip: every allowed effect.
     * iOS twin: `VideosModel.addableEffects`.
     */
    fun addableEffects(effects: List<JSONObject>, allowed: Set<String>, clip: JSONObject?, sequence: JSONObject): List<JSONObject> {
        fun holds(lanes: String) = clip != null && sequence.optJSONArray(lanes).objects().any { lane -> lane.optJSONArray("items").objects().any { it.optLong("clip") == clip.optLong("clip") } }
        val kind = if (holds("audio")) "Audio" else if (holds("video")) "Video" else null // l10n-ok: engine effect kinds
        return effects.filter { (allowed.isEmpty() || it.optString("id") in allowed) && (kind == null || it.optString("kind") == kind) }
    }

    /** The Audio gain form's `clips` with exactly one clip selected: that clip's sound ([soundClips]), the clips the
     *  Volume slider writes, so the form changes the sound with Linked Selection off too. Null (the form keeps its usual
     *  selected clip) with no clip or several selected, or a clip with no sound. iOS twin: `VideosModel.audioGainFormClips`. */
    fun audioGainFormClips(sequence: JSONObject): List<Long>? {
        val selection = sequence.optJSONArray("selection") ?: return null
        if (selection.length() != 1) return null
        return soundClips(sequence, selection.optLong(0)).takeIf { it.isNotEmpty() }
    }

    /** Clip [clip]'s volume at [db]: one `clip.audioGain` set naming its sound clips ([soundClips]) itself, since the
     *  engine follows a link only while Linked Selection is on (FilmCraft engine commands.rs `with_links`) and sets gain
     *  on audio-track clips only (mixer.rs `audio_gain`); null once the clip is gone or has no sound. */
    fun volumeStep(sequence: JSONObject, db: Double, clip: Long): Pair<String, JSONObject>? {
        val sound = soundClips(sequence, clip).takeIf { it.isNotEmpty() } ?: return null
        return "clip.audioGain" to JSONObject().put("clips", JSONArray(sound)).put("mode", "set").put("db", db)
    }

    /** Clip [clip]'s speed at [percent]: one `clip.speedDuration` keeping that clip's direction (the engine's `reverse`
     *  defaults to forward); null once the clip is gone. Ripple and interpolation stay in Speed options. */
    fun speedStep(sequence: JSONObject, percent: Double, clip: Long): Pair<String, JSONObject>? {
        val item = clipItem(sequence, clip) ?: return null
        return "clip.speedDuration" to JSONObject().put("clips", JSONArray().put(clip)).put("speed", percent).put("reverse", item.optBoolean("reverse"))
    }

    /** The editor refuses an edit (VideosModel.perform's guard): work is running (Ask Senko holding it is work) or a
     *  voice-over records. */
    fun refusesEdits(busy: Boolean, recording: Boolean): Boolean = busy || recording

    /** A slider's write: [step] [run] once (one History step; its work settles when it finishes or fails); when edits are
     *  [refused] or there is no step (the clip is gone), nothing runs and it is [settled] at once, so the slider shows the
     *  project's value again. */
    fun write(refused: Boolean, step: Pair<String, JSONObject>?, run: (String, JSONObject) -> Unit, settled: () -> Unit) {
        if (refused || step == null) { settled(); return }
        run(step.first, step.second)
    }

    /** The effects added to [clip] (Add effect's choices, from `effects.apply`; not built-ins such as Motion), with
     *  whether each is on. */
    fun appliedEffects(clip: JSONObject?, commands: JSONArray): List<Pair<String, Boolean>> {
        clip ?: return emptyList()
        val choices = commands.objects().firstOrNull { it.optString("id") == "effects.apply" }?.optJSONArray("fields").objects()
            .firstOrNull { it.optString("name") == "effect" }?.optJSONArray("choices")
        val addable = (0 until (choices?.length() ?: 0)).map { choices!!.optString(it) }.toSet()
        return clip.optJSONArray("effects").objects().filter { it.optString("effect") in addable }
            .map { it.optString("effect") to (!it.has("enabled") || it.isNull("enabled") || it.optBoolean("enabled")) }
    }
}

/**
 * A Clip list slider's value and its drag (pure, unit-tested): [shown] is what the thumb shows. A drag remembers the clip
 * it started on ([dragClip]) and its release writes there (a selection that moves mid-drag never takes the write); the
 * project's value ([project]) shows whenever no drag runs: after every write settles (landed, failed or refused), after
 * Undo or a form. iOS twin: VideoClipValueSlider.
 */
class VideoClipSliderState(initial: Double) {
    var shown by mutableDoubleStateOf(initial)
        private set
    /** The clip the current drag started on; null between drags. */
    var dragClip: Long? = null
        private set

    /** A finger is on the slider (seen before the slider handles it, so it holds for every gesture, cancelled ones too). */
    var fingerDown = false
        private set

    /** The project's value: shown unless a drag runs. */
    fun project(value: Double) { if (dragClip == null) shown = value }
    /** A finger lands ([down]) or lifts. A press while a drag's clip is still held, with no finger down, means that drag's
     *  finish never came (a cancelled gesture): the stale clip goes, so this drag records its own. */
    fun pointer(down: Boolean) {
        if (down && !fingerDown && dragClip != null) dragClip = null
        fingerDown = down
    }
    /** The slider turned off ([enabled] false), or the [selected] clip moved with no finger down: a drag's clip still
     *  held then is stale (its finish never came); it goes and the [project]'s value shows. */
    fun settle(selected: Long?, enabled: Boolean, project: Double) {
        val held = dragClip ?: return
        if (!enabled || (!fingerDown && selected != held)) { dragClip = null; shown = project }
    }
    fun dragStarted(clip: Long) { if (dragClip == null) dragClip = clip }
    fun moved(value: Double) { shown = value }
    /** A value to write ([value]): to the drag's clip, else (a typed value, TalkBack's adjust) the [selected] one. */
    fun commit(value: Double, selected: Long, write: (Double, Long) -> Unit) = write(value, dragClip ?: selected)
    /** The drag ended (after its release's [commit]): when the selection moved during it, the clip now selected shows. */
    fun dragEnded(selected: Long, project: Double) {
        if (dragClip != null && dragClip != selected) shown = project
        dragClip = null
    }
}

/**
 * The Clip list's first row: a small picture of the clip (its first filmstrip tile from the timeline's store, else its
 * timeline colour with its content glyph), its name, and where it sits (`V1 · 00:07:00 – 00:16:12`, monospaced, read left
 * to right in every language; the row itself mirrors). `videos.clip.header`. iOS twin: VideoClipHeader.
 */
@Composable
internal fun VideoClipHeader(model: VideosModel, clip: JSONObject) {
    val id = clip.optLong("clip")
    // Left-to-right marks round the separators: with Arabic-Indic digits (bidi class AN) the dash between two timecodes
    // would resolve right-to-left and show the end before the start.
    val place = VideoClipQuick.place(clip, model.sequence).replace(" – ", " \u200E–\u200E ").replace(" · ", " \u200E·\u200E ")
    val name = clip.mediaName()
    Row(Modifier.fillMaxWidth().heightIn(min = 48.dp).padding(vertical = 6.dp).semantics(mergeDescendants = true) {}.testTag("videos.clip.header"),
        verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
        val content = remember(clip, model.media, model.tracks) {
            val audio = model.sequence.optJSONArray("audio").objects().any { track -> track.optJSONArray("items").objects().any { it.optLong("clip") == id } }
            val type = model.media.firstOrNull { it.optLong("item") == clip.optLong("item") }?.optString("type")
            VideoClipContent.of(clip, audio, type)
        }
        // Keyed on the store's generation, so a clear (another project, a relink) redraws this with no earlier picture.
        val first = model.filmstrips.generation.let { model.filmstrips.last(id) }.minByOrNull { it.span.from }?.images?.firstOrNull()
        Box(Modifier.size(width = 48.dp, height = 30.dp).clip(RoundedCornerShape(SenkoRadius.sm)).background(VideoClipColors.fill(content)), contentAlignment = Alignment.Center) {
            if (first != null) Image(first, null, Modifier.fillMaxSize(), contentScale = ContentScale.Crop)
            else Icon(content.icon, null, Modifier.size(SenkoIconSize.inline), tint = MaterialTheme.colorScheme.onSurfaceVariant)
        }
        Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
            Text(name, style = MaterialTheme.typography.bodyMedium.copy(fontWeight = FontWeight.SemiBold), color = MaterialTheme.colorScheme.onSurface,
                maxLines = 1, overflow = TextOverflow.MiddleEllipsis)
            // Two lines, so the largest text sizes still show the end timecode (it wraps after the dash).
            Text(place, style = MaterialTheme.typography.bodySmall.copy(fontFamily = FontFamily.Monospace).leftToRight(),
                color = MaterialTheme.colorScheme.onSurfaceVariant, maxLines = 2, overflow = TextOverflow.Ellipsis)
        }
    }
}

/**
 * The Clip list's Sound, Timing and Effects groups, under the header: Volume and Speed as sliders that write once on
 * release (one History step each), then Speed options and Trim, the clip's effects and Add effect. Each keeps a row to its
 * full form (Audio gain's modes, Speed's reverse, ripple and interpolation, Effect controls). [enabled]: the editor takes
 * edits (VideosModel.editsRefused, the rows' rule). [choose] opens a command's form. iOS twin: VideoClipQuickSections.
 */
@Composable
internal fun VideoClipQuickSections(model: VideosModel, clip: JSONObject, enabled: Boolean, choose: (String) -> Unit) {
    val id = clip.optLong("clip")
    @Composable fun title(command: String) = stringResource(VideoCommandLabels.table.getValue(command).title)
    VideoFormSection(header = stringResource(R.string.videos_clip_sound)) {
        VideoClipQuick.volume(model.sequence, clip)?.let { volume ->
            val slider = rememberClipValueBinding(model, volume, id, enabled) { db, target -> model.setClipVolume(db, target) }
            VideoSliderControl(stringResource(R.string.videos_label_volume), slider.shown, -60.0..15.0, 0.5, "dB", "videos.clip.volume",
                limit = -96.0..96.0, enabled = enabled, onCommit = slider.onCommit, onDragging = slider.onDragging,
                onPointer = slider.onPointer, onChange = slider.onChange)
        }
        VideoActionRow(title("clip.audioGain"), VideoCommandLabels.table.getValue("clip.audioGain").icon, enabled, Modifier.testTag("videos.clip.audioGain")) { choose("clip.audioGain") }
    }
    VideoFormSection(header = stringResource(R.string.videos_clip_timing)) {
        VideoClipQuick.speedPercent(clip)?.let { speed ->
            val slider = rememberClipValueBinding(model, speed, id, enabled) { percent, target -> model.setClipSpeed(percent, target) }
            VideoSliderControl(stringResource(VideoContextAction.Speed.label), slider.shown, 25.0..400.0, 5.0, "%", "videos.clip.speed",
                limit = 1.0..10_000.0, enabled = enabled, onCommit = slider.onCommit, onDragging = slider.onDragging,
                onPointer = slider.onPointer, onChange = slider.onChange)
        }
        val speedForm = model.commands.objects().any { it.optString("id") == "clip.speedDuration" }
        VideoActionRow(stringResource(R.string.videos_clip_speed_options), VideoContextAction.Speed.icon, enabled && speedForm, Modifier.testTag("videos.clip.speedOptions")) {
            choose("clip.speedDuration")
        }
        VideoActionRow(title("timeline.trim"), Icons.Outlined.Crop, enabled, Modifier.testTag("videos.clip.trim")) { choose("timeline.trim") }
    }
    VideoFormSection(header = stringResource(R.string.videos_tool_effects)) {
        val controls = stringResource(R.string.videos_form_effect_controls)
        VideoClipQuick.appliedEffects(clip, model.commands).forEachIndexed { index, (effect, on) ->
            val name = videoEffectText(model.effectDefinition(effect).optString("name").ifEmpty { effect }, VideoEffectRole.NAME)
            val ember = MaterialTheme.colorScheme.primary.let { if (enabled) it else it.copy(alpha = SenkoOpacity.disabled) }
            Row(Modifier.padding(vertical = SenkoSpace.s2).fillMaxWidth().heightIn(min = SenkoControl.hitArea).clip(RoundedCornerShape(SenkoRadius.md))
                .background(MaterialTheme.colorScheme.surfaceContainerHigh)
                .clickable(enabled = enabled, role = Role.Button, onClickLabel = controls) { choose("effects.setParam") }
                .semantics(mergeDescendants = true) { onClick(controls) { if (enabled) choose("effects.setParam"); enabled } }
                .padding(horizontal = 12.dp).testTag("videos.clip.effect.$index"),
                verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                Icon(Icons.Outlined.Tonality, null, tint = ember)
                Text(name, Modifier.weight(1f), color = MaterialTheme.colorScheme.onSurface, maxLines = 1, overflow = TextOverflow.Ellipsis)
                Text(stringResource(if (on) R.string.videos_clip_effect_on else R.string.videos_clip_effect_off), style = MaterialTheme.typography.bodyMedium,
                    color = MaterialTheme.colorScheme.onSurfaceVariant)
            }
        }
        VideoActionRow(controls, Icons.Outlined.Tune, enabled) { choose("effects.setParam") }
        VideoActionRow(stringResource(R.string.videos_label_add_effect), Icons.Outlined.Add, enabled, Modifier.testTag("videos.clip.addEffect")) { choose("effects.apply") }
    }
}

/** What a Clip list slider ([VideoSliderControl]) shows and its callbacks, bound by [rememberClipValueBinding]. */
private class ClipValueBinding(
    val shown: Double,
    val onCommit: (Double) -> Unit,
    val onDragging: (Boolean) -> Unit,
    val onPointer: (Boolean) -> Unit,
    val onChange: (Double) -> Unit,
)

/**
 * Binds a Clip list slider ([VideoSliderControl]: label, value field, track) to the clip: seeded from the project and
 * written once when a drag ends, to the clip the drag started on ([VideoClipSliderState]). The caller turns it off while
 * the editor would refuse the write ([enabled]); it shows the project's value again once each piece of work settles
 * (VideosModel.workSettled), so a refused or failed write never leaves the thumb where it was dragged. An edit from
 * elsewhere (Undo, a form) moves it, except mid-drag. iOS twin: VideoClipValueSlider.
 */
@Composable
private fun rememberClipValueBinding(model: VideosModel, current: Double, clip: Long, enabled: Boolean,
                                    write: (Double, Long) -> Unit): ClipValueBinding {
    val state = remember { VideoClipSliderState(current) }
    val selected by rememberUpdatedState(clip)
    val project by rememberUpdatedState(current)
    LaunchedEffect(current, model.workSettled) { state.project(current) }
    // A drag whose finish never arrives must not keep its clip: dropped when the slider turns off or the selection moves
    // with no finger down (VideoClipSliderState.settle), and on the next press (pointer).
    LaunchedEffect(clip, enabled) { state.settle(clip, enabled, current) }
    return ClipValueBinding(
        shown = state.shown,
        onCommit = { value -> state.commit(value, selected, write) },
        onDragging = { dragging -> if (dragging) state.dragStarted(selected) else state.dragEnded(selected, project) },
        onPointer = { down -> state.pointer(down) },
        onChange = { state.moved(it) },
    )
}
