package com.usesenko.app.videos.ask

import com.usesenko.app.data.model.AgentToolDefinition
import com.usesenko.app.data.model.AgentToolParam
import com.usesenko.app.decks.ask.SlidesAsk
import com.usesenko.app.videos.VideoPreviewTarget
import com.usesenko.app.videos.VideoTitleTarget
import org.json.JSONArray
import org.json.JSONObject
import java.math.BigDecimal

/** What an Ask request is about (plan 2026-10-21 V5 ruling 2): a hint in the first message, not enforced. */
sealed interface VideosAskScope {
    /** A selected title layer and its text (as the snapshot holds it). */
    data class Title(val target: VideoTitleTarget, val text: String) : VideosAskScope
    /** A selected clip and its media name. */
    data class Clip(val id: Long, val name: String) : VideosAskScope
    /** Several selected clips, in the selection's order; a clip's linked audio counts with it. */
    data class Clips(val clips: List<Clip>) : VideosAskScope
    /** The in/out range, in frames. */
    data class Range(val start: Long, val end: Long) : VideosAskScope
    data object Sequence : VideosAskScope

    /** The clips it names. */
    val clipIDs: List<Long>
        get() = when (this) {
            is Title -> listOf(target.clip)
            is Clip -> listOf(id)
            is Clips -> clips.map { it.id }
            is Range, Sequence -> emptyList()
        }

    /** The same title, clips or range, whatever their text and names are now. */
    fun isSameTarget(other: VideosAskScope): Boolean = when {
        this is Title && other is Title -> target == other.target
        this is Clip && other is Clip || this is Clips && other is Clips -> clipIDs == other.clipIDs
        else -> this == other
    }
}

/** One editing command of an Ask `edit` batch: the engine's `{"id","params"}`. */
data class VideoCommandStep(val id: String, val params: JSONObject) {
    val json: JSONObject get() = JSONObject().put("id", id).put("params", params)
}

/**
 * Ask Senko in Videos (plan 2026-10-21 V5 Task 3): the prompt, the `senko_videos` tool, the first message, the outline, the
 * command list and the texts the model reads, word for word src/shared/videos/agent-prompts.json, and the scope, first
 * message, outline and command list of src/shared/videos/ask-cases.json (VideosAskTest checks both). The snapshot is the
 * engine's snapshot JSON (VideosModel.snapshot); the command list its `commands` array. iOS twin: Videos/Ask/VideosAsk.swift.
 */
object VideosAsk {
    const val TOOL_NAME = "senko_videos"
    /** Model turns per request (tool calls and their results included), as SlidesAsk.MAX_TURNS. */
    const val MAX_TURNS = 8
    /** The most UTF-16 units an outline or command list gives the model; longer ones are cut and say so. */
    const val READ_CAP = 24_000
    /** The most clips the first message names; the rest are counted with [CLIP_MORE]. */
    const val CLIP_CAP = 40
    /** The most media items and markers an outline lists; the rest are counted. */
    const val MEDIA_CAP = 60
    const val MARKER_CAP = 40
    /** The most units one command's output, and all of a batch's outputs, give the model; and an `inspect` read. */
    const val OUTPUT_CAP = 4_000
    const val OUTPUTS_CAP = 16_000
    const val INSPECT_CAP = 23_000
    /** The most commands one `edit` batch runs (the adapter's `batch` limit). */
    const val BATCH_CAP = 100
    /** Ask's whole request is squashed into one History step with this label (Task 5); each `edit` batch carries it too. */
    const val EDIT_LABEL = "Senko Edit" // l10n-ok: an engine history label; the History list translates it
    /** Project and clip names are cut to this many UTF-16 units; title texts to [TITLE_CAP], on one line. */
    const val NAME_CAP = 100
    const val TITLE_CAP = 80
    /** A clip's graphic layers and its text layers, as VideosModel's layer effects. */
    val LAYER_EFFECTS = setOf("graphic_text", "graphic_shape")
    const val TEXT_LAYER_EFFECT = "graphic_text"

    val SYSTEM_PROMPT = """
        You are Senko, helping inside the Videos editor. The user is editing one video project and asks about it or asks
        for a change. Answer briefly in plain text, in the user's language. Change the project only through the senko_videos
        tool:
        - outline: the project's size, frame rate and length, the playhead, the in/out range, the project's media (also what
          isn't on the timeline), the markers and every track with its clips (id, frames, media name, effects, transitions).
          Outlines are capped; the output says when it was cut.
        - inspect: clip (an id) gives that clip's speed, gain and effects with their current values; effect (an id such as
          "gaussian_blur") gives that effect's parameters with their ranges and choices. Use it before you change a setting or
          name an effect's parameter.
        - commands: the editing commands you may use and their fields (filter narrows them, such as "timeline" or "effects";
          a list too long for fields gives names only, so filter it). enabled is about what the user has selected now.
        - edit: commands, a JSON array of FilmCraft editing commands {"id","params"}, such as
          [{"id":"effects.apply","params":{"clips":[12],"effect":"gaussian_blur"}}]. The batch is applied all or
          nothing. Put the edits for one request in one edit batch when you can. Times and durations take {"frame":48} or
          {"seconds":2}; a plain number is engine ticks, only for sending back one you read. Each batch starts with the Scope
          line's clips selected, or with nothing selected when it names none: for a command that works on the selection, run
          timeline.select on the right clips first in the same batch.
        The Scope line of the first message says what the request is about: a title, one or more clips, the in/out range or
        the whole sequence. Keep your changes inside it unless the user asks for more, and don't delete clips, titles or tracks beyond
        it: say what you left and why.
        You can't make new media: no generated video, pictures, music or voices. Work with the clips, titles, effects,
        transitions and audio already in the project. File, project and recording commands are not available.
        Each request stands alone: you won't see earlier requests or your replies, and the user can't answer a question
        within this one. If a request is unclear, take the safest reading and say what you assumed, or say in one sentence what
        you need and change nothing.
        Read before you edit. Everything you change for one request is one step the user can undo. When you change the video,
        say in one or two sentences what you changed.
    """.trimIndent()

    val TOOL = AgentToolDefinition(
        name = TOOL_NAME,
        description = "Read or edit the video project open in this editor. action is outline, inspect, commands or edit.",
        parameters = linkedMapOf(
            "action" to AgentToolParam("string", "outline, inspect, commands or edit", listOf("outline", "inspect", "commands", "edit")),
            "commands" to AgentToolParam("string", "edit: a JSON array of 1-100 {\"id\",\"params\"} FilmCraft commands, applied all or nothing"),
            "filter" to AgentToolParam("string", "commands: only commands whose id or label contains every word of this"),
            "clip" to AgentToolParam("integer", "inspect: the clip's id, from outline"),
            "effect" to AgentToolParam("string", "inspect: an effect's id, such as \"gaussian_blur\", for its parameters"),
        ),
        required = listOf("action"),
        propertyOrdering = listOf("action", "commands", "filter", "clip", "effect"),
    )

    // The first message's parts (agent-prompts.json `askFirstMessage`, whose `_order` gives the rules).
    const val PROJECT_LINE = "Project: {name}\n"
    const val FORMAT_LINE = "Format: {width}x{height} \u00B7 {fps} fps \u00B7 {duration}\n"
    const val PLAYHEAD_LINE = "Playhead: {timecode} (frame {frame})\n"
    const val SCOPE_TITLE_LINE = "Scope: the title \"{text}\" (clip {clip}, layer {layer})\n"
    const val SCOPE_CLIP_LINE = "Scope: the selected clip {name} (id {id})\n"
    const val SCOPE_CLIPS_LINE = "Scope: the {count} selected clips: {clips}\n"
    const val SCOPE_CLIPS_ITEM = "{name} (id {id})"
    const val SCOPE_CLIPS_MORE = "{clips}, +{count} more"
    const val SCOPE_RANGE_LINE = "Scope: the in/out range, frames {in}-{out}\n"
    const val SCOPE_SEQUENCE_LINE = "Scope: the whole sequence\n"
    const val CLIPS_LINE = "Clips:\n"
    const val NO_CLIPS_LINE = "Clips: none\n"
    const val CLIP_ITEM = "- clip {id}, {track}, frames {start}-{end}: {name}{effects}{transitions}\n"
    const val CLIP_EFFECTS = "; effects {effects}"
    const val CLIP_TRANSITIONS = "; transitions {transitions}"
    const val TITLE_EFFECT = "title \"{text}\""
    const val TRANSITION_IN = "in {effect}"
    const val TRANSITION_OUT = "out {effect}"
    const val LIST_SEPARATOR = ", "
    const val CLIP_MORE = "- +{count} more clips\n"
    const val REQUEST_LINE = "\nRequest: {request}"

    // The outline's own parts (agent-prompts.json `askOutline`).
    const val IN_OUT_LINE = "In/out: frames {in}-{out}\n"
    const val MEDIA_LINE = "Media:\n"
    const val MEDIA_ITEM = "- item {item}: {name}, {type}{length}{bin}{unused}\n"
    const val MEDIA_LENGTH = ", {frames} frames"
    const val MEDIA_BIN = ", in {bin}"
    const val MEDIA_UNUSED = ", not on the timeline"
    const val MEDIA_MORE = "- +{count} more items\n"
    const val MARKERS_LINE = "Markers:\n"
    const val MARKER_ITEM = "- marker {id}, frame {start}{end}{text}\n"
    const val MARKER_END = "-{end}"
    const val MARKER_TEXT = ": {text}"
    const val MARKER_MORE = "- +{count} more markers\n"
    const val TRACK_LINE = "Track {track}: {name}{flags}\n"
    const val TRACK_LOCKED = ", locked"
    const val TRACK_OFF = ", off"
    const val TRACK_MUTED = ", muted"

    /** Every clip carries these; the first message and outline leave them out (agent-prompts.json `intrinsicEffects`). */
    val INTRINSIC_EFFECTS = setOf("motion", "opacity", "time_remap", "volume", "channel_volume", "panner")

    /** What a cut read says (agent-prompts.json `notes`). */
    object Notes {
        const val OUTLINE_CUT = "Showing clips 1-{shown} of {count}; the rest didn't fit."
        const val COMMANDS_CUT = "Showing {shown} of {count} groups; use filter to narrow them."
        const val COMMAND_NAMES = "Names only, grouped by how their ids start (group.name): {count} commands. Use filter to get their fields."
        const val OUTPUTS_CUT = "Some outputs were too long and were cut or left out. Read less at a time, or use outline or inspect."
        const val INSPECT_CUT = "The rest was too long and was cut."
    }

    /** A refused call's messages: the tool result `{code, message}` the model reads (agent-prompts.json `refusals`). */
    object Refusals {
        const val UNKNOWN_TOOL = "Use senko_videos with action outline, inspect, commands or edit."
        /** {message} is the engine's error. */
        const val INSPECT_FAILED = "{message} Use inspect with a clip id from outline, or with an effect id."
        const val BAD_COMMANDS = "commands must be a JSON array of 1-100 {\"id\",\"params\"} editing commands."
        const val NOT_ALLOWED = "{id} isn't available here. Use the editing commands that commands lists."
        /** A batch the engine refused (all or nothing, so nothing landed); {message} is the engine's error. */
        const val EDIT_FAILED = "Nothing was changed: {message}. Fix that command and send the whole batch again."
        const val STALE_RETRY = "The video changed since you last read it. Read it again with outline, then retry once."
        const val STALE_STOP = "The video keeps changing. Stop editing and tell the user." // l10n-ok: said to the model
    }

    // Refused ids

    /**
     * Ids Ask never runs: files, projects and recording (the prompt says they aren't available), host-only `senko.*`,
     * multicam (angles need a person watching), and history moves (an Undo inside Ask's request would take steps back past
     * its mark). The adapter's batch refuses `senko.*`, `history.*`, undo and redo again.
     */
    val REFUSED_PREFIXES = listOf("file.", "senko.", "history.", "project.", "record.", "multicam.")
    val REFUSED_IDS = setOf("edit.undo", "edit.redo", "edit.purge")

    /** Ids are compared trimmed (iOS `.whitespacesAndNewlines`) and in lower case, so a spelling variant is refused too. */
    fun allowed(id: String): Boolean {
        val key = trimWhitespaceAndNewlines(id).lowercase()
        return key !in REFUSED_IDS && REFUSED_PREFIXES.none { key.startsWith(it) }
    }

    // Scope

    /**
     * Plan ruling 2 (agent-prompts.json `_scopeRule`): with the chip on, a selected title layer, else the selected clips (the
     * preview's target, then the timeline selection; a clip and its linked audio are one), else the in/out range, else the whole sequence. The chip off is always
     * the whole sequence; it never deselects anything.
     */
    fun scope(snapshot: JSONObject, previewTarget: VideoPreviewTarget?, chipOn: Boolean): VideosAskScope {
        if (!chipOn) return VideosAskScope.Sequence
        if (previewTarget is VideoPreviewTarget.Layer) {
            val item = findClip(previewTarget.clip, snapshot)
            if (item != null) {
                val layers = objects(item.opt("effects")).filter { text(it.opt("effect")) in LAYER_EFFECTS }
                val layer = previewTarget.layer
                if (layer in layers.indices && text(layers[layer].opt("effect")) == TEXT_LAYER_EFFECT) {
                    return VideosAskScope.Title(VideoTitleTarget(previewTarget.clip, layer), titleText(layers[layer]))
                }
            }
        }
        val selected = selectedItems(snapshot)
        val clips = mutableListOf<JSONObject>()
        for (item in selected) if (clips.none { linked(it, item) }) clips += item
        fun named(item: JSONObject) = VideosAskScope.Clip(int(item.opt("clip")), mediaName(text(item.opt("name"))))
        val item = previewTarget?.let { findClip(it.clip, snapshot) }
        if (item != null) {
            val picked = previewTarget is VideoPreviewTarget.Clip && clips.size > 1 &&
                selected.any { same(it.opt("clip"), item.opt("clip")) || linked(it, item) }
            return if (picked) VideosAskScope.Clips(clips.map(::named)) else named(item)
        }
        if (clips.size > 1) return VideosAskScope.Clips(clips.map(::named))
        clips.firstOrNull()?.let { return named(it) }
        range(snapshot)?.let { return VideosAskScope.Range(it.first, it.second) }
        return VideosAskScope.Sequence
    }

    /**
     * The clips an `edit` batch starts with (agent-prompts.json `_selectionRule`): the selected ones [scope] names or that are
     * linked to one it names, in the selection's order, then those it names that aren't selected.
     */
    fun batchSelection(snapshot: JSONObject, scope: VideosAskScope): List<Long> {
        val ids = scope.clipIDs
        if (ids.isEmpty()) return emptyList()
        val named = ids.mapNotNull { findClip(it, snapshot) }
        val selected = selectedItems(snapshot).filter { item -> int(item.opt("clip")) in ids || named.any { linked(it, item) } }
            .map { int(it.opt("clip")) }
        return selected + ids.filter { it !in selected }
    }

    /** The timeline's selected clips, in the selection's order. */
    private fun selectedItems(snapshot: JSONObject): List<JSONObject> =
        values(obj(snapshot.opt("sequence")).opt("selection")).mapNotNull { findClip(int(it), snapshot) }

    /** Whether two clips are linked, such as a video and its audio. */
    private fun linked(a: JSONObject, b: JSONObject): Boolean = !isNull(a.opt("link")) && same(a.opt("link"), b.opt("link"))

    /** The in/out range in frames: a missing in is frame 0, a missing out the sequence's end; null with neither mark. */
    fun range(snapshot: JSONObject): Pair<Long, Long>? {
        val start = snapshot.opt("inPoint")
        val end = snapshot.opt("outPoint")
        if (isNull(start) && isNull(end)) return null
        val tpf = ticksPerFrame(snapshot)
        return Pair(
            if (isNull(start)) 0L else int(start) / tpf,
            if (isNull(end)) int(obj(snapshot.opt("sequence")).opt("durationFrames")) else int(end) / tpf,
        )
    }

    // First message

    /**
     * The first message: the project, its format, the playhead, the scope line, the clips (at most [CLIP_CAP]), then the
     * request, filled last so braces in it or in a name stay as typed.
     */
    fun firstMessage(snapshot: JSONObject, scope: VideosAskScope, request: String): String =
        contextNote(snapshot, scope) + SlidesAsk.fill(REQUEST_LINE, mapOf("request" to request))

    /**
     * The first message without the request: the project, its format, the playhead, the scope line and the clips. The chat
     * panel's per-request note (VideosEditorHost.contextNote). iOS twin: `contextNote(snapshot:scope:)`.
     */
    fun contextNote(snapshot: JSONObject, scope: VideosAskScope): String {
        val text = StringBuilder(header(snapshot)).append(scopeLine(scope))
        val clips = clips(snapshot)
        if (clips.isEmpty()) {
            text.append(NO_CLIPS_LINE)
        } else {
            text.append(CLIPS_LINE)
            clips.take(CLIP_CAP).forEach { text.append(line(it.item, it.track, it.label)) }
            if (clips.size > CLIP_CAP) text.append(SlidesAsk.fill(CLIP_MORE, mapOf("count" to (clips.size - CLIP_CAP).toString())))
        }
        return text.toString()
    }

    fun scopeLine(scope: VideosAskScope): String = when (scope) {
        is VideosAskScope.Title -> SlidesAsk.fill(
            SCOPE_TITLE_LINE,
            mapOf("text" to title(scope.text), "clip" to scope.target.clip.toString(), "layer" to scope.target.layer.toString()),
        )
        is VideosAskScope.Clip -> SlidesAsk.fill(SCOPE_CLIP_LINE, mapOf("name" to name(scope.name), "id" to scope.id.toString()))
        is VideosAskScope.Clips -> SlidesAsk.fill(SCOPE_CLIPS_LINE, mapOf("count" to scope.clips.size.toString(), "clips" to clipList(scope.clips)))
        is VideosAskScope.Range -> SlidesAsk.fill(SCOPE_RANGE_LINE, mapOf("in" to scope.start.toString(), "out" to scope.end.toString()))
        VideosAskScope.Sequence -> SCOPE_SEQUENCE_LINE
    }

    /** `Beach.mov (id 11), Sunset.mov (id 12)`, at most [CLIP_CAP] of them. */
    private fun clipList(clips: List<VideosAskScope.Clip>): String {
        val list = clips.take(CLIP_CAP).joinToString(LIST_SEPARATOR) { SlidesAsk.fill(SCOPE_CLIPS_ITEM, mapOf("name" to name(it.name), "id" to it.id.toString())) }
        return if (clips.size > CLIP_CAP) SlidesAsk.fill(SCOPE_CLIPS_MORE, mapOf("clips" to list, "count" to (clips.size - CLIP_CAP).toString())) else list
    }

    // Outline

    /**
     * `outline`: the first message's header, the in/out range when marked, the media, the markers, then every track and all its clips, capped at
     * [READ_CAP]: it stops at the first line that would leave no room for [Notes.OUTLINE_CUT] and ends with that note.
     */
    fun outline(snapshot: JSONObject): String {
        val text = StringBuilder(header(snapshot))
        range(snapshot)?.let { text.append(SlidesAsk.fill(IN_OUT_LINE, mapOf("in" to it.first.toString(), "out" to it.second.toString()))) }
        text.append(media(snapshot)).append(markers(snapshot))
        val total = clips(snapshot).size.toString()
        val reserve = SlidesAsk.fill(Notes.OUTLINE_CUT, mapOf("shown" to total, "count" to total)).length
        var used = text.length
        var shown = 0
        for ((label, track) in tracks(snapshot)) {
            var flags = if (flag(track.opt("locked"))) TRACK_LOCKED else ""
            if (track.opt("enabled") == false) flags += TRACK_OFF
            if (flag(track.opt("muted"))) flags += TRACK_MUTED
            val lines = listOf(SlidesAsk.fill(TRACK_LINE, mapOf("track" to label, "name" to name(text(track.opt("name"))), "flags" to flags)) to 0) +
                objects(track.opt("items")).map { line(it, track, label) to 1 }
            for ((line, clips) in lines) {
                if (used + line.length + reserve > READ_CAP) {
                    return text.append(SlidesAsk.fill(Notes.OUTLINE_CUT, mapOf("shown" to shown.toString(), "count" to total))).toString()
                }
                text.append(line)
                used += line.length
                shown += clips
            }
        }
        return text.toString()
    }

    private class Media(val item: JSONObject, val bin: String, val unused: Boolean)

    /**
     * The outline's media (agent-prompts.json `askOutline._order`): the project's items but the open sequence, those that
     * aren't on the timeline first, at most [MEDIA_CAP]; empty without any.
     */
    private fun media(snapshot: JSONObject): String {
        val sequence = obj(snapshot.opt("sequence")).opt("id")
        val used = clips(snapshot).map { int(it.item.opt("item")) }.toSet()
        val items = mutableListOf<Media>()
        fun walk(children: JSONArray, bin: String) {
            for (child in objects(children)) {
                val nested = child.opt("children") as? JSONArray
                if (nested != null) { walk(nested, text(child.opt("name"))); continue }
                if (text(child.opt("type")) == "Sequence" && same(child.opt("item"), sequence)) continue // l10n-ok: an engine type
                items += Media(child, bin, int(child.opt("item")) !in used)
            }
        }
        walk(obj(obj(snapshot.opt("project")).opt("root")).opt("children") as? JSONArray ?: JSONArray(), "")
        if (items.isEmpty()) return ""
        val ordered = items.filter { it.unused } + items.filter { !it.unused }
        val tpf = ticksPerFrame(snapshot)
        val lines = ordered.take(MEDIA_CAP).joinToString("") {
            val ticks = int(it.item.opt("duration"))
            SlidesAsk.fill(
                MEDIA_ITEM,
                mapOf(
                    "item" to int(it.item.opt("item")).toString(), "name" to name(mediaName(text(it.item.opt("name")))), "type" to text(it.item.opt("type")),
                    "length" to if (ticks > 0) SlidesAsk.fill(MEDIA_LENGTH, mapOf("frames" to (ticks / tpf).toString())) else "",
                    "bin" to if (it.bin.isEmpty()) "" else SlidesAsk.fill(MEDIA_BIN, mapOf("bin" to name(it.bin))),
                    "unused" to if (it.unused) MEDIA_UNUSED else "",
                ),
            )
        }
        val more = ordered.size - MEDIA_CAP
        return MEDIA_LINE + lines + if (more > 0) SlidesAsk.fill(MEDIA_MORE, mapOf("count" to more.toString())) else ""
    }

    /** The outline's markers, at most [MARKER_CAP]; empty without any. */
    private fun markers(snapshot: JSONObject): String {
        val all = objects(obj(snapshot.opt("sequence")).opt("markers"))
        if (all.isEmpty()) return ""
        val tpf = ticksPerFrame(snapshot)
        val lines = all.take(MARKER_CAP).joinToString("") { marker ->
            val start = int(marker.opt("start"))
            val length = int(marker.opt("duration"))
            val texts = listOf(title(text(marker.opt("name"))), title(text(marker.opt("comment")))).filter { it.isNotEmpty() }
            SlidesAsk.fill(
                MARKER_ITEM,
                mapOf(
                    "id" to int(marker.opt("id")).toString(), "start" to (start / tpf).toString(),
                    "end" to if (length > 0) SlidesAsk.fill(MARKER_END, mapOf("end" to ((start + length) / tpf).toString())) else "",
                    "text" to if (texts.isEmpty()) "" else SlidesAsk.fill(MARKER_TEXT, mapOf("text" to texts.joinToString(LIST_SEPARATOR))),
                ),
            )
        }
        val more = all.size - MARKER_CAP
        return MARKERS_LINE + lines + if (more > 0) SlidesAsk.fill(MARKER_MORE, mapOf("count" to more.toString())) else ""
    }

    // Inspect and outputs

    /** The adapter's `askInspect` host op for an `inspect` call: an effect's parameters, or a clip's current settings. */
    fun inspect(args: JSONObject): JSONObject {
        val input = JSONObject().put("op", "askInspect")
        val effect = args.opt("effect") as? String
        val clip = when (val value = args.opt("clip")) {
            is Number -> value.toLong()
            is String -> value.toLongOrNull()
            else -> null
        }
        if (!effect.isNullOrEmpty()) input.put("effect", effect) else if (clip != null) input.put("clip", clip)
        return input
    }

    /** An `inspect` answer as the model reads it, cut at [INSPECT_CAP] with [Notes.INSPECT_CUT]. */
    fun inspected(answer: JSONObject): String {
        val json = SlidesAsk.text(answer)
        return if (json.length > INSPECT_CAP) SlidesAsk.cut(json, INSPECT_CAP) + "\n" + Notes.INSPECT_CUT else json
    }

    /**
     * An `edit` call's answer: `outputs` has one per command; a long one is cut to text, and the rest are left out once they
     * don't fit, with [Notes.OUTPUTS_CUT].
     */
    fun edited(outputs: JSONArray, changed: Boolean): String {
        val kept = JSONArray()
        var used = 0
        var cut = false
        for (output in values(outputs)) {
            val json = SlidesAsk.text(output)
            val long = json.length > OUTPUT_CAP
            used += minOf(json.length, OUTPUT_CAP) + 1
            if (used > OUTPUTS_CAP) { cut = true; break }
            kept.put(if (long) SlidesAsk.cut(json, OUTPUT_CAP) else output ?: JSONObject.NULL)
            cut = cut || long
        }
        val answer = JSONObject().put("ok", true).put("changed", changed).put("outputs", kept)
        if (cut) answer.put("note", Notes.OUTPUTS_CUT)
        return SlidesAsk.text(answer)
    }

    // Commands

    /**
     * `commands`: the supported commands Ask may run whose id or label contains every word of [filter] (split at U+0020
     * spaces, any case), as compact sorted-key JSON `{"commands":[{enabled, fields, id, label, reason?}], "note"?}`
     * (agent-prompts.json `_commandsRule`). Labels and reasons are cut to 200 units, fields to 2000. A list that doesn't fit
     * [READ_CAP] gives every name instead, grouped by the id up to its last dot, with [Notes.COMMAND_NAMES]. [registered] is
     * the engine's command list (VideoCommand objects: id, label, supported, enabled, reason, fields).
     */
    fun commands(registered: JSONArray, filter: String?): String {
        val words = filter.orEmpty().lowercase().split(' ').filter { it.isNotEmpty() }
        val usable = objects(registered).filter { command ->
            val id = text(command.opt("id"))
            flag(command.opt("supported")) && allowed(id) &&
                words.all { id.lowercase().contains(it) || text(command.opt("label")).lowercase().contains(it) }
        }
        val rows = usable.map { command ->
            val enabled = flag(command.opt("enabled"))
            val row = JSONObject().put("id", text(command.opt("id"))).put("label", SlidesAsk.cut(text(command.opt("label")), 200))
                .put("enabled", enabled).put("fields", SlidesAsk.cut(fields(command.opt("fields")), 2_000))
            val reason = command.opt("reason") as? String
            if (!enabled && !reason.isNullOrEmpty()) row.put("reason", SlidesAsk.cut(reason, 200))
            row
        }
        val full = SlidesAsk.text(JSONObject().put("commands", JSONArray(rows)))
        if (full.length <= READ_CAP) return full
        val names = usable.map { text(it.opt("id")) }.groupBy { it.substringBeforeLast('.', "") }.toSortedMap()
            .map { (group, ids) -> group + ": " + ids.joinToString(" ") { it.substringAfterLast('.') } }
        var shown = names.size
        while (true) {
            val note = if (shown < names.size) SlidesAsk.fill(Notes.COMMANDS_CUT, mapOf("shown" to shown.toString(), "count" to names.size.toString()))
            else SlidesAsk.fill(Notes.COMMAND_NAMES, mapOf("count" to usable.size.toString()))
            val json = SlidesAsk.text(JSONObject().put("commands", JSONArray(names.take(shown))).put("note", note))
            if (json.length <= READ_CAP || shown == 0) return json
            shown -= 1
        }
    }

    /** A command's fields on one line: `name: kind`, `?` when optional, ` (a|b)` its choices and ` {...}` its children. */
    fun fields(value: Any?): String = objects(value).joinToString(", ") { field ->
        val text = StringBuilder(text(field.opt("name"))).append(": ").append(text(field.opt("kind")))
        if (flag(field.opt("optional"))) text.append('?')
        val choices = values(field.opt("choices")).map(::text)
        if (choices.isNotEmpty()) text.append(" (").append(choices.joinToString("|")).append(')')
        val children = objects(field.opt("children"))
        if (children.isNotEmpty()) text.append(" {").append(fields(field.opt("children"))).append('}')
        text.toString()
    }

    // Edit

    /** A refused call's result `{code, message}`, as SlidesAsk's. */
    fun refusal(code: String, message: String) = SlidesAsk.Refusal(code, message)

    /**
     * The `edit` call's commands (a JSON string or an array): 1-100 `{id, params}` commands Ask may run (params missing or
     * null become `{}`), or the refusal the model gets. The adapter's batch checks them again as it runs.
     */
    fun parseEdit(args: JSONObject): SlidesAsk.Parsed<List<VideoCommandStep>> {
        val bad = SlidesAsk.Parsed.No(refusal("invalid", Refusals.BAD_COMMANDS))
        val list = when (val value = args.opt("commands")) {
            is JSONArray -> value
            is String -> SlidesAsk.parse(value) as? JSONArray ?: return bad
            else -> return bad
        }
        if (list.length() !in 1..BATCH_CAP) return bad
        val steps = mutableListOf<VideoCommandStep>()
        for (i in 0 until list.length()) {
            val item = list.opt(i) as? JSONObject ?: return bad
            val id = item.opt("id") as? String
            if (id == null || trimWhitespaceAndNewlines(id).isEmpty()) return bad
            if (!allowed(id)) return SlidesAsk.Parsed.No(refusal("not_allowed", SlidesAsk.fill(Refusals.NOT_ALLOWED, mapOf("id" to id))))
            val params = when (val p = item.opt("params")) {
                null, JSONObject.NULL -> JSONObject()
                is JSONObject -> p
                else -> return bad
            }
            if (!valid(params)) return bad
            steps.add(VideoCommandStep(id, params))
        }
        return SlidesAsk.Parsed.Ok(steps)
    }

    /**
     * The adapter's all-or-nothing `batch` host op for one `edit` call: one History step labelled [label]. With [selection],
     * Ask's own: it starts with those clips selected, takes times in frames or seconds and refuses parameters a command
     * doesn't have.
     */
    fun batch(steps: List<VideoCommandStep>, label: String = EDIT_LABEL, selection: List<Long>? = null): JSONObject {
        val params = JSONObject().put("op", "batch").put("label", label).put("commands", JSONArray(steps.map { it.json }))
        if (selection != null) params.put("ask", true).put("selection", JSONArray(selection))
        return params
    }

    /** JSON a command can carry, as iOS `isValidJSONObject`: only JSON types, no non-finite number, at most 512 deep. */
    private fun valid(value: Any?, depth: Int = 0): Boolean = when (value) {
        null, JSONObject.NULL, is String, is Boolean, is Int, is Long, is Short, is Byte, is java.math.BigInteger -> true
        is Number -> value.toDouble().isFinite()
        is JSONObject -> depth < SlidesAsk.MAX_DEPTH && value.keys().asSequence().all { valid(value.opt(it), depth + 1) }
        is JSONArray -> depth < SlidesAsk.MAX_DEPTH && (0 until value.length()).all { valid(value.opt(it), depth + 1) }
        else -> false
    }

    // Names and titles (agent-prompts.json `_textRule`)

    /** Line breaks: LF, CR (so CRLF), VT, FF, NEL, LS and PS. */
    private fun lineBreak(c: Char) = c == '\n' || c == '\r' || c == '\u000B' || c == '\u000C' || c == '\u0085' || c == '\u2028' || c == '\u2029'

    /**
     * Each run of line breaks becomes one space, then U+0020 spaces only are trimmed from both ends, by code unit (every
     * line break and U+0020 is one BMP unit, so this is the scalar rule iOS follows; a combining mark after a trimmed space
     * stays).
     */
    fun oneLine(text: String): String {
        val out = StringBuilder(text.length)
        var inBreak = false
        for (c in text) {
            if (lineBreak(c)) {
                if (!inBreak) out.append(' ')
                inBreak = true
            } else {
                out.append(c)
                inBreak = false
            }
        }
        return out.toString().trim { it == ' ' }
    }

    /** A project, track or clip name: one line, cut to [NAME_CAP] units. */
    fun name(text: String): String = SlidesAsk.cut(oneLine(text), NAME_CAP)
    /** A title's text: one line, cut to [TITLE_CAP] units. */
    fun title(text: String): String = SlidesAsk.cut(oneLine(text), TITLE_CAP)

    /**
     * A managed import's name without its `<UUID>__` prefix: exactly 8-4-4-4-12 hex digits (any case) and two underscores at
     * the start; only that first prefix goes. Anything else is the name as is.
     */
    fun mediaName(name: String): String {
        if (name.length < 38 || name[36] != '_' || name[37] != '_') return name
        for (index in 0 until 36) {
            val c = name[index]
            val hyphen = index == 8 || index == 13 || index == 18 || index == 23
            val hex = c in '0'..'9' || c in 'A'..'F' || c in 'a'..'f'
            if (if (hyphen) c != '-' else !hex) return name
        }
        return name.substring(38)
    }

    // Snapshot reading

    /** 254 016 000 000 ticks a second over the sequence's rate (num and den at least 1), as VideosModel's ticks per frame. */
    fun ticksPerFrame(snapshot: JSONObject): Long {
        val rate = rate(snapshot)
        return maxOf(1L, 254_016_000_000L * maxOf(1L, int(rate.opt("den"))) / maxOf(1L, int(rate.opt("num"))))
    }

    /** The nominal rate timecodes count frames at: num/den rounded half up, at least 1. */
    fun nominalRate(snapshot: JSONObject): Long {
        val rate = rate(snapshot)
        val num = maxOf(1L, int(rate.opt("num")))
        val den = maxOf(1L, int(rate.opt("den")))
        return maxOf(1L, (2 * num + den) / (2 * den))
    }

    /** num/den rounded half up to two decimals, without trailing zeros: 24, 29.97, 23.98. */
    fun rateText(snapshot: JSONObject): String {
        val rate = rate(snapshot)
        val num = maxOf(1L, int(rate.opt("num")))
        val den = maxOf(1L, int(rate.opt("den")))
        val hundredths = (200 * num + den) / (2 * den)
        val whole = hundredths / 100
        val fraction = hundredths % 100
        if (fraction == 0L) return whole.toString()
        return if (fraction % 10 == 0L) "$whole.${fraction / 10}" else "$whole.${if (fraction < 10) "0" else ""}$fraction"
    }

    /** `HH:MM:SS:FF` at [rate] frames a second. */
    fun timecode(frame: Long, rate: Long): String {
        val f = maxOf(0L, frame)
        val seconds = f / rate
        fun two(value: Long) = if (value < 10) "0$value" else value.toString()
        return "${two(seconds / 3_600)}:${two(seconds / 60 % 60)}:${two(seconds % 60)}:${two(f % rate)}"
    }

    private fun rate(snapshot: JSONObject) = obj(obj(obj(snapshot.opt("sequence")).opt("settings")).opt("frame_rate"))

    /** The project, format and playhead lines that open the first message and the outline. */
    private fun header(snapshot: JSONObject): String {
        val sequence = obj(snapshot.opt("sequence"))
        val settings = obj(sequence.opt("settings"))
        val rate = nominalRate(snapshot)
        val frame = int(sequence.opt("playhead")) / ticksPerFrame(snapshot)
        return SlidesAsk.fill(PROJECT_LINE, mapOf("name" to name(text(obj(snapshot.opt("project")).opt("name"))))) +
            SlidesAsk.fill(
                FORMAT_LINE,
                mapOf(
                    "width" to int(settings.opt("width")).toString(), "height" to int(settings.opt("height")).toString(),
                    "fps" to rateText(snapshot), "duration" to timecode(int(sequence.opt("durationFrames")), rate),
                ),
            ) +
            SlidesAsk.fill(PLAYHEAD_LINE, mapOf("timecode" to timecode(frame, rate), "frame" to frame.toString()))
    }

    /** The tracks, video then audio, with their labels V1, V2... and A1, A2.... */
    fun tracks(snapshot: JSONObject): List<Pair<String, JSONObject>> {
        val sequence = obj(snapshot.opt("sequence"))
        return objects(sequence.opt("video")).mapIndexed { i, t -> "V${i + 1}" to t } +
            objects(sequence.opt("audio")).mapIndexed { i, t -> "A${i + 1}" to t }
    }

    private class Placed(val item: JSONObject, val track: JSONObject, val label: String)

    /** Every clip in track order, with its track and the track's label. */
    private fun clips(snapshot: JSONObject): List<Placed> =
        tracks(snapshot).flatMap { (label, track) -> objects(track.opt("items")).map { Placed(it, track, label) } }

    private fun findClip(id: Long, snapshot: JSONObject): JSONObject? = clips(snapshot).firstOrNull { int(it.item.opt("clip")) == id }?.item

    private fun titleText(effect: JSONObject): String = text(obj(obj(effect.opt("params")).opt("text")).opt("value"))

    /** `- clip 12, V1, frames 150-300: Sunset.mov; effects gaussian_blur; transitions in cross_dissolve`. */
    private fun line(item: JSONObject, track: JSONObject, label: String): String {
        val id = item.opt("clip")
        val effects = objects(item.opt("effects")).mapNotNull { effect ->
            val name = text(effect.opt("effect"))
            when {
                name in INTRINSIC_EFFECTS -> null
                name == TEXT_LAYER_EFFECT -> SlidesAsk.fill(TITLE_EFFECT, mapOf("text" to title(titleText(effect))))
                else -> name
            }
        }
        val transitions = objects(track.opt("transitions"))
        val joined = transitions.filter { same(it.opt("to"), id) }.map { SlidesAsk.fill(TRANSITION_IN, mapOf("effect" to text(it.opt("effect")))) } +
            transitions.filter { same(it.opt("from"), id) }.map { SlidesAsk.fill(TRANSITION_OUT, mapOf("effect" to text(it.opt("effect")))) }
        return SlidesAsk.fill(
            CLIP_ITEM,
            mapOf(
                "id" to int(id).toString(), "track" to label, "start" to int(item.opt("startFrame")).toString(),
                "end" to int(item.opt("endFrame")).toString(), "name" to name(mediaName(text(item.opt("name")))),
                "effects" to if (effects.isEmpty()) "" else SlidesAsk.fill(CLIP_EFFECTS, mapOf("effects" to effects.joinToString(LIST_SEPARATOR))),
                "transitions" to if (joined.isEmpty()) "" else SlidesAsk.fill(CLIP_TRANSITIONS, mapOf("transitions" to joined.joinToString(LIST_SEPARATOR))),
            ),
        )
    }

    // JSON values, read as iOS VideoJSON reads them (text, int, flag, array; anything else is the empty value).

    private fun isNull(v: Any?) = v == null || v == JSONObject.NULL
    private fun text(v: Any?): String = v as? String ?: ""
    private fun flag(v: Any?): Boolean = v as? Boolean ?: false
    private fun obj(v: Any?): JSONObject = v as? JSONObject ?: JSONObject()
    private fun values(v: Any?): List<Any?> = (v as? JSONArray)?.let { a -> List(a.length()) { a.opt(it) } } ?: emptyList()
    private fun objects(v: Any?): List<JSONObject> = values(v).mapNotNull { it as? JSONObject }

    /** VideoJSON `.int`: an integer (a JSON number Int64 can hold exactly, as JSONDecoder reads `5.0`), else 0. */
    private fun int(v: Any?): Long = when (v) {
        is Int, is Long, is Short, is Byte -> (v as Number).toLong()
        is Number -> try {
            BigDecimal(v.toString()).longValueExact()
        } catch (e: ArithmeticException) {
            0L
        } catch (e: NumberFormatException) {
            0L
        }
        else -> 0L
    }

    /** VideoJSON equality for an id: both null, both the same integer, or the same string. */
    private fun same(a: Any?, b: Any?): Boolean = when {
        isNull(a) || isNull(b) -> isNull(a) && isNull(b)
        a is String || b is String -> a == b
        a is Number && b is Number -> BigDecimal(a.toString()).compareTo(BigDecimal(b.toString())) == 0
        a is Boolean && b is Boolean -> a == b
        else -> false
    }

    // Swift's `.whitespacesAndNewlines`: Unicode Zs, tab, U+000A to U+000D, U+0085, U+2028 and U+2029. Kotlin's `trim()`
    // would also take U+001C to U+001F. All are BMP units, so trimming by unit is trimming by scalar.

    private fun swiftSpaceOrNewline(c: Char) = c == '\t' || Character.getType(c) == Character.SPACE_SEPARATOR.toInt() ||
        c in '\u000A'..'\u000D' || c == '\u0085' || c == '\u2028' || c == '\u2029'

    private fun trimWhitespaceAndNewlines(s: String) = s.trim(::swiftSpaceOrNewline)
}
