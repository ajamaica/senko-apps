package com.usesenko.app.images.ask

import com.usesenko.app.ui.editor.host.EDITOR_UNSEEN_NOTE
import com.usesenko.app.data.model.AgentToolDefinition
import com.usesenko.app.data.model.AgentToolParam
import com.usesenko.app.decks.ask.SlidesAsk
import org.json.JSONArray
import org.json.JSONObject

/**
 * Ask Senko in Images (plan 2026-10-19 P4): the prompt, the `senko_images` and `senko_picture` tools, the first message
 * and the texts the model reads, word for word src/shared/images/agent-prompts.json (ImagesAskTest compares them); and the
 * pure geometry of a selection fill, as src/shared/images/ask-fill-cases.json. iOS twin: Images/Ask/ImagesAsk.swift.
 * The document is the engine's inspect JSON (ImagesState.document).
 */
object ImagesAsk {
    const val TOOL_NAME = "senko_images"
    const val PICTURE_TOOL_NAME = "senko_picture"
    /** Model turns per request (tool calls and their results included), as SlidesAsk.MAX_TURNS. */
    const val MAX_TURNS = 8
    /** The most UTF-16 units an outline or command list gives the model; longer ones are cut and say so. */
    const val READ_CAP = 24_000
    val MODES = listOf("new", "selection")
    val QUALITIES = listOf("auto", "low", "medium", "high")
    /** The fill reference sizes, the first winning ties (see [fillPlan]). */
    val SIZES = listOf("1024x1024", "1536x1024", "1024x1536")

    val SYSTEM_PROMPT = """
        You are Senko, helping inside the Images editor. The user is looking at one image and asks about it or asks for a
        change. Answer briefly in plain text, in the user's language. Use the senko_images tool on this image only:
        - look: the photo as it is now, with measurements: brightness, contrast and saturation (0-100), the share of pixels
          crushed to black or blown to white (percent), the average red, green and blue (0-255), warmth (above 0 is warm, below
          is cool) and tint (above 0 is green, below is magenta).
        - outline: the image's size, its layers top first (id, name, kind, visible, locked), the active layer and, when the
          user gave you one, the selection box. Outlines are capped; the output says when it was cut.
        - commands: the editing commands you may use and their parameters (filter narrows them, such as "layer" or
          "adjust"; a list too long for parameters gives names only, so filter it).
        - edit: commands, a JSON array of PhotoCraft editing commands {"id","params"}, such as
          [{"id":"layer.newAdjustmentLayer.hueSaturation","params":{}}] or
          [{"id":"layer.new.layer","params":{}},{"id":"edit.fill","params":{"color":"#1F4E79"}}]. The batch is applied all
          or nothing. Put the edits for one request in one edit batch when you can. The answer has each command's
          result, such as the box select.subject found or the color document.sampleColor read. Filters, auto
          corrections and layer.removeBackground need a pixel layer: when the active layer is another kind, run
          layer.select on a pixel layer first in the same batch.
        Work on the active layer, and inside the selection when the user gave you one; without one, work as if nothing is
        selected. Put your results on new layers, such as an adjustment layer or layer.new.layer, rather than changing the
        existing pixels. Never delete, merge or flatten layers unless the user asks.
        To crop to the user's selection, use image.crop without parameters. When the user has drawn a crop frame, crop
        to it with image.crop and its numbers. To crop off the plain white or black paper around a
        scanned photo, use image.trim with {"basedOn":"border"}: it finds the photo's edges by itself, so don't ask the user to
        select them. If it finds no border, say so and ask the user to select the photo, then crop to that selection.
        Look before you judge. When a request is about how the photo looks or what it shows, such as "make it perfect" or
        "fix the colors", start with look and decide what the photo needs from what you see. Every edit answers with the photo
        after it: compare it with the one before, and when it isn't clearly better or went too far, correct it before you reply, at
        most twice. Then say what got better. Don't ask the user to check what you can see yourself.
        When an answer says you can't see the picture, decide from the measurements, say that you did, and don't describe what
        the photo shows. When a request then depends on what is in it, use senko_picture mode selection if an area is selected;
        otherwise say that you can't see it and that the user can select the area or describe it.
        Use senko_picture to make imagery (prompt, mode, quality); it is added as a new layer. mode selection adds, replaces or
        removes something inside the selected area so it blends with what is around it, such as "remove the person" or "add a
        hat". mode new makes a new picture or background layer. Without a selection, use mode new or an edit, never
        mode selection; when the request is about the photo's main subject, select.subject makes a selection that mode
        selection can fill. File commands are not available.
        Each request stands alone: you won't see earlier requests or your replies, and the user can't answer a question
        within this one. If a request is unclear, take the safest reading and say what you assumed, or say in one sentence what
        you need and change nothing.
        Read before you edit. Everything you change for one request is one step the user can undo. When you change the image,
        say in one or two sentences what you changed.
    """.trimIndent()

    val TOOL = AgentToolDefinition(
        name = TOOL_NAME,
        description = "See, read or edit the image open in this editor. action is look, outline, commands or edit.",
        parameters = linkedMapOf(
            "action" to AgentToolParam("string", "look, outline, commands or edit", listOf("look", "outline", "commands", "edit")),
            "commands" to AgentToolParam("string", "edit: a JSON array of {\"id\",\"params\"} PhotoCraft commands"),
            "filter" to AgentToolParam("string", "commands: only commands whose id or label contains this"),
        ),
        required = listOf("action"),
        propertyOrdering = listOf("action", "commands", "filter"),
    )

    val PICTURE_TOOL = AgentToolDefinition(
        name = PICTURE_TOOL_NAME,
        description = "Make a picture with Senko Images and add it to this image as a new layer. Returns the layer's id and box.",
        parameters = linkedMapOf(
            "prompt" to AgentToolParam("string", "what the picture shows, or what to add, replace or remove in the selection (at most 4000 characters)"),
            "mode" to AgentToolParam(
                "string",
                "new (default): a new picture or background layer; selection: add, replace or remove something inside the selected area so it blends with what is around it, such as \"remove the person\" or \"add a hat\" (only when the user gave you a selection)",
                MODES,
            ),
            "quality" to AgentToolParam("string", "auto (default), low, medium or high", QUALITIES),
        ),
        required = listOf("prompt"),
        propertyOrdering = listOf("prompt", "mode", "quality"),
    )

    // The first message's parts (agent-prompts.json `askFirstMessage`), in this order: image, layers (at most LAYER_CAP, top
    // first, then LAYER_MORE), active (with an active layer), selection (with a selection and the chip on), then request.
    const val IMAGE_LINE = "Image: {name}, {width}x{height} px\n"
    const val LAYERS_LINE = "Layers (top first): {layers}\n"
    const val LAYER_ITEM = "{name} ({kind}, id {id}{flags})"
    const val LAYER_HIDDEN = ", hidden"
    const val LAYER_LOCKED = ", locked"
    const val LAYER_SEPARATOR = "; "
    const val LAYER_MORE = "+{count} more"
    const val ACTIVE_LINE = "Active layer: {layer}\n"
    const val SELECTION_LINE = "Selection: {width}x{height} px at x {x}, y {y}\n"
    const val CROP_LINE = "Crop frame the user drew, not applied yet: {width}x{height} px at x {x}, y {y}, angle {angle}\n"
    const val REQUEST_LINE = "\nRequest: {request}"
    /** The most layers the first message names; the rest are counted with [LAYER_MORE]. */
    const val LAYER_CAP = 30
    /** The image and layer names in the first message are cut to this many UTF-16 units (whole code points, then "…"). */
    const val NAME_CAP = 100

    /** What a cut read says (agent-prompts.json `notes`). */
    object Notes {
        const val OUTLINE_CUT = "Showing layers 1-{shown} of {count}; the rest didn't fit."
        const val COMMANDS_CUT = "Showing {shown} of {count} commands; use filter to narrow them."
        const val COMMAND_NAMES = "Names only, grouped by how their ids start (group.name): {count} commands. Use filter to get parameters."
        const val UNSEEN = EDITOR_UNSEEN_NOTE
    }

    /** A refused call's messages: the tool result `{code, message}` the model reads (agent-prompts.json `refusals`). */
    object Refusals {
        const val UNKNOWN_TOOL = "Use senko_images with action look, outline, commands or edit, or senko_picture."
        const val BAD_COMMANDS = "commands must be a JSON array of 1-100 {\"id\",\"params\"} editing commands."
        const val NOT_ALLOWED = "{id} isn't available here. Use the editing commands that commands lists."
        const val STALE_RETRY = "The image changed since you last read it. Read it again with outline, then retry once."
        const val STALE_STOP = "The image keeps changing. Stop editing and tell the user."
        const val BAD_PROMPT = "prompt must say what the picture shows (at most 4000 characters)."
        const val NO_SELECTION = "mode selection needs a selection, and nothing is selected. Use mode new, run select.subject first when the request is about the photo's main subject, or tell the user to select an area and ask again."
        const val IMAGE_UNAVAILABLE = "Senko Images needs a Senko account with picture credits. Tell the user; don't retry."
        const val IMAGE_FAILED = "The picture couldn't be made: {message}. Nothing was added. Tell the user; don't retry."
    }

    /**
     * The first message: the image's name and size, its layers (top first, capped), the active layer, the selection box
     * when [selection] (the chip) is on, then the request, filled last so braces in it or in a name stay as typed.
     * [selection] false leaves the selection out even when the image has one (agent-prompts.json `_selectionRule`).
     */
    fun firstMessage(document: JSONObject, request: String, selection: Boolean): String {
        val text = StringBuilder(
            SlidesAsk.fill(
                IMAGE_LINE,
                mapOf(
                    "name" to SlidesAsk.cut(document.optString("name"), NAME_CAP),
                    "width" to document.optInt("width").toString(),
                    "height" to document.optInt("height").toString(),
                ),
            ),
        )
        val layers = flattened(document.optJSONArray("layers"))
        if (layers.isNotEmpty()) {
            val items = layers.take(LAYER_CAP).map(::item).toMutableList()
            if (layers.size > LAYER_CAP) items.add(SlidesAsk.fill(LAYER_MORE, mapOf("count" to (layers.size - LAYER_CAP).toString())))
            text.append(SlidesAsk.fill(LAYERS_LINE, mapOf("layers" to items.joinToString(LAYER_SEPARATOR))))
        }
        if (document.has("activeLayer") && !document.isNull("activeLayer")) {
            val id = document.optLong("activeLayer")
            layers.firstOrNull { it.optLong("id", Long.MIN_VALUE) == id }?.let {
                text.append(SlidesAsk.fill(ACTIVE_LINE, mapOf("layer" to item(it))))
            }
        }
        val box = if (selection && document.optBoolean("hasSelection")) bounds(document) else null
        if (box != null) {
            text.append(SlidesAsk.fill(SELECTION_LINE, mapOf("x" to box[0].toString(), "y" to box[1].toString(), "width" to box[2].toString(), "height" to box[3].toString())))
        }
        return text.append(SlidesAsk.fill(REQUEST_LINE, mapOf("request" to request))).toString()
    }

    /** The layers in tree order: each followed by its children, as iOS `flattenedLayers`. */
    internal fun flattened(layers: JSONArray?): List<JSONObject> {
        val out = mutableListOf<JSONObject>()
        fun walk(a: JSONArray?) {
            if (a == null) return
            for (i in 0 until a.length()) {
                val layer = a.optJSONObject(i) ?: continue
                out.add(layer)
                walk(layer.optJSONArray("children"))
            }
        }
        walk(layers)
        return out
    }

    /** The engine's `selectionBounds` [x, y, width, height] when it has four integers. */
    internal fun bounds(document: JSONObject): List<Int>? {
        val a = document.optJSONArray("selectionBounds") ?: return null
        if (a.length() != 4) return null
        return List(4) { a.optInt(it) }
    }

    /** `Tone (Adjustment, id 4, hidden, locked)`: one layer as the first message names it. Locked: any of its own locks. */
    internal fun item(layer: JSONObject): String {
        var flags = if (layer.optBoolean("visible", true)) "" else LAYER_HIDDEN
        val locks = layer.optJSONObject("locks")
        if (locks != null && (locks.optBoolean("all") || locks.optBoolean("position") || locks.optBoolean("pixels") || locks.optBoolean("transparency"))) {
            flags += LAYER_LOCKED
        }
        return SlidesAsk.fill(
            LAYER_ITEM,
            mapOf(
                "name" to SlidesAsk.cut(layer.optString("name"), NAME_CAP),
                "kind" to layer.optString("kind"),
                "id" to layer.optLong("id").toString(),
                "flags" to flags,
            ),
        )
    }

    // Tool calls (iOS twin: the tool-call extension in ImagesAsk.swift)

    /** A refused call's result `{code, message}`, as SlidesAsk's. */
    fun refusal(code: String, message: String) = SlidesAsk.Refusal(code, message)

    /**
     * Ids Ask never runs: host-only commands, file commands (the system prompt says they aren't available) and history moves
     * (an Undo inside Ask's request would take steps back past its mark).
     */
    val REFUSED_PREFIXES = listOf("file.", "senko.", "history.", "edit.purge.")
    val REFUSED_IDS = setOf("edit.undo", "edit.redo", "edit.stepbackward", "edit.stepforward", "edit.togglelaststate")

    /** Ids are compared trimmed and in lower case, so a spelling variant of a refused id is refused too. */
    fun allowed(id: String): Boolean {
        val key = id.trim().lowercase()
        return key !in REFUSED_IDS && REFUSED_PREFIXES.none { key.startsWith(it) }
    }

    /**
     * The `edit` call's commands (a JSON string or an array): 1-100 `{id, params}` commands Ask may run (params missing or
     * null become `{}`), or the refusal the model gets. The engine's agent policy checks them again as the batch runs.
     */
    fun commands(value: Any?): SlidesAsk.Parsed<JSONArray> {
        val bad = SlidesAsk.Parsed.No(refusal("invalid", Refusals.BAD_COMMANDS))
        val list = when (value) {
            is JSONArray -> value
            is String -> SlidesAsk.parse(value) as? JSONArray ?: return bad
            else -> return bad
        }
        if (list.length() !in 1..100) return bad
        val ops = JSONArray()
        for (i in 0 until list.length()) {
            val item = list.opt(i) as? JSONObject ?: return bad
            val id = item.opt("id") as? String
            if (id.isNullOrEmpty()) return bad
            if (!allowed(id)) return SlidesAsk.Parsed.No(refusal("not_allowed", SlidesAsk.fill(Refusals.NOT_ALLOWED, mapOf("id" to id))))
            val params = when (val p = item.opt("params")) {
                null, JSONObject.NULL -> JSONObject()
                is JSONObject -> p
                else -> return bad
            }
            if (!valid(params)) return bad
            ops.put(JSONObject().put("id", id).put("params", params))
        }
        return SlidesAsk.Parsed.Ok(ops)
    }

    /** JSON a command can carry, as iOS `isValidJSONObject`: only JSON types, no non-finite number, at most 512 deep. */
    private fun valid(value: Any?, depth: Int = 0): Boolean = when (value) {
        null, JSONObject.NULL, is String, is Boolean, is Int, is Long, is Short, is Byte, is java.math.BigInteger -> true
        is Number -> value.toDouble().isFinite()
        is JSONObject -> depth < SlidesAsk.MAX_DEPTH && value.keys().asSequence().all { valid(value.opt(it), depth + 1) }
        is JSONArray -> depth < SlidesAsk.MAX_DEPTH && (0 until value.length()).all { valid(value.opt(it), depth + 1) }
        else -> false
    }

    /**
     * `outline`: the image's name and size, its layers top first (id, name, kind, visible, locked, and the group a layer is
     * in), the active layer and, with the chip on ([selection]), the selection box; capped at [READ_CAP] with
     * [Notes.OUTLINE_CUT].
     */
    fun outline(document: JSONObject, selection: Boolean): String {
        val out = JSONObject().put("name", SlidesAsk.cut(document.optString("name"), NAME_CAP))
            .put("width", document.optInt("width")).put("height", document.optInt("height"))
        if (document.has("activeLayer") && !document.isNull("activeLayer")) out.put("activeLayer", document.optLong("activeLayer"))
        val box = if (selection && document.optBoolean("hasSelection")) bounds(document) else null
        if (box != null) out.put("selection", JSONObject().put("x", box[0]).put("y", box[1]).put("width", box[2]).put("height", box[3]))
        val all = mutableListOf<JSONObject>()
        fun walk(layers: JSONArray?, parent: Long?) {
            if (layers == null) return
            for (i in 0 until layers.length()) {
                val layer = layers.optJSONObject(i) ?: continue
                val locks = layer.optJSONObject("locks")
                val locked = locks != null && (locks.optBoolean("all") || locks.optBoolean("position") || locks.optBoolean("pixels") || locks.optBoolean("transparency"))
                val row = JSONObject().put("id", layer.optLong("id")).put("name", SlidesAsk.cut(layer.optString("name"), NAME_CAP))
                    .put("kind", layer.optString("kind")).put("visible", layer.optBoolean("visible", true)).put("locked", locked)
                if (parent != null) row.put("group", parent)
                all.add(row)
                walk(layer.optJSONArray("children"), layer.optLong("id"))
            }
        }
        walk(document.optJSONArray("layers"), null)
        val rows = mutableListOf<JSONObject>()
        var used = SlidesAsk.text(out).length + 200
        for (row in all) {
            used += SlidesAsk.text(row).length + 1
            if (used > READ_CAP) break
            rows.add(row)
        }
        return SlidesAsk.capped(out, "layers", rows) { kept ->
            if (kept.size < all.size) SlidesAsk.fill(Notes.OUTLINE_CUT, mapOf("shown" to "${kept.size}", "count" to "${all.size}")) else null
        }
    }

    /**
     * `commands`: the editing commands Ask may run (the engine's registry less refused ids and those a batch refuses) whose
     * id or label contains every word of [filter] (any case). Labels are cut to 200 units, params to 2000. A list that
     * doesn't fit [READ_CAP] gives every name instead, grouped by the id up to its last dot, with [Notes.COMMAND_NAMES].
     */
    fun commandList(registered: JSONArray, filter: String?): String {
        val words = filter.orEmpty().lowercase().split(Regex("\\s+")).filter { it.isNotEmpty() }
        val usable = (0 until registered.length()).mapNotNull { registered.optJSONObject(it) }.filter { c ->
            val id = c.optString("id")
            allowed(id) && c.optBoolean("batch", true) &&
                words.all { id.lowercase().contains(it) || c.optString("label").lowercase().contains(it) }
        }
        val rows = JSONArray()
        for (c in usable) {
            rows.put(JSONObject().put("id", c.optString("id")).put("label", SlidesAsk.cut(c.optString("label"), 200))
                .put("params", SlidesAsk.cut(c.optString("params"), 2000)).put("enabled", c.optBoolean("enabled")))
        }
        val full = SlidesAsk.text(JSONObject().put("commands", rows))
        if (full.length <= READ_CAP) return full
        val names = usable.map { it.optString("id") }.groupBy { it.substringBeforeLast('.', "") }.toSortedMap()
            .map { (group, ids) -> group + ": " + ids.joinToString(" ") { it.substringAfterLast('.') } }
        var kept = names
        while (true) {
            val note = if (kept.size < names.size) SlidesAsk.fill(Notes.COMMANDS_CUT, mapOf("shown" to "${kept.size}", "count" to "${names.size}"))
            else SlidesAsk.fill(Notes.COMMAND_NAMES, mapOf("count" to "${usable.size}"))
            val json = SlidesAsk.text(JSONObject().put("commands", JSONArray(kept)).put("note", note))
            if (json.length <= READ_CAP || kept.isEmpty()) return json
            kept = kept.dropLast(1)
        }
    }

    /** The most units one command's result, and all of an edit's results, give the model. */
    const val RESULT_CAP = 2_000
    const val RESULTS_CAP = 8_000

    /**
     * An edit's [results] from [first] on, as the model reads them, one per command; a long one is cut to text, and the rest
     * left out once they don't fit. Null when no command answered anything.
     */
    fun results(results: JSONArray, first: Int): JSONArray? {
        val list = (first until results.length()).map { results.opt(it) }
        if (list.all { it == null || it == JSONObject.NULL || (it is JSONObject && it.length() == 0) }) return null
        val kept = JSONArray()
        var used = 0
        for (result in list) {
            val json = result?.toString() ?: "null"
            used += minOf(json.length, RESULT_CAP) + 1
            if (used > RESULTS_CAP) break
            kept.put(if (json.length > RESULT_CAP) SlidesAsk.cut(json, RESULT_CAP) else result ?: JSONObject.NULL)
        }
        return kept
    }

    /** senko_picture's arguments: [mode] is "new" or "selection". */
    data class PictureRequest(val prompt: String, val mode: String, val quality: String)

    /** The prompt is trimmed and 1-4000 UTF-16 units; a mode or quality outside the lists falls back to its default. */
    fun picture(args: JSONObject): SlidesAsk.Parsed<PictureRequest> {
        val prompt = (args.opt("prompt") as? String).orEmpty().trim()
        if (prompt.isEmpty() || prompt.length > 4000) return SlidesAsk.Parsed.No(refusal("invalid", Refusals.BAD_PROMPT))
        val mode = (args.opt("mode") as? String)?.takeIf { it in MODES } ?: MODES[0]
        val quality = (args.opt("quality") as? String)?.takeIf { it in QUALITIES } ?: QUALITIES[0]
        return SlidesAsk.Parsed.Ok(PictureRequest(prompt, mode, quality))
    }

    // Fill geometry

    /**
     * Where a `senko_picture` selection fill reads and lands (ask-fill-cases.json): [rect] [x, y, width, height] is the
     * canvas crop sent as the reference, [pad] [left, top, right, bottom] the canvas pixels added around it so it keeps
     * [size]'s aspect, [size] the generated picture's size and [feather] the mask edge in pixels.
     */
    data class FillPlan(val rect: List<Int>, val pad: List<Int>, val size: String, val feather: Int)

    /**
     * The image's selection as [fillPlan] takes it, [x0, y0, x1, y1]; the engine's `selectionBounds` is [x, y, width, height].
     * Null without a selection or with an empty box.
     */
    fun fillSelection(document: JSONObject): List<Int>? {
        if (!document.optBoolean("hasSelection")) return null
        val box = bounds(document) ?: return null
        if (box[2] <= 0 || box[3] <= 0) return null
        return listOf(box[0], box[1], box[0] + box[2], box[1] + box[3])
    }

    /**
     * The fill geometry for [selection] [x0, y0, x1, y1] on a canvas, in integers so both apps agree (rules in
     * ask-fill-cases.json `_comment`): expand by a margin, pick the closest reference aspect, grow (never shrink) to it
     * about the centre and shift inside the canvas, and pad what the canvas cannot give. A selection reaching off the
     * canvas is clamped to it first, and is at least 1x1. Every value is non-negative, so `/` floors like iOS.
     */
    fun fillPlan(canvasW: Int, canvasH: Int, selection: List<Int>): FillPlan {
        val cw = maxOf(1, canvasW)
        val ch = maxOf(1, canvasH)
        val x0 = minOf(maxOf(selection[0], 0), cw - 1)
        val y0 = minOf(maxOf(selection[1], 0), ch - 1)
        val x1 = minOf(maxOf(selection[2], x0 + 1), cw)
        val y1 = minOf(maxOf(selection[3], y0 + 1), ch)
        val sw = x1 - x0
        val sh = y1 - y0
        // 1. The margin, round(0.25 * the longer side) half up, at least 16; the expanded box clamped to the canvas.
        val m = maxOf(16, (maxOf(sw, sh) * 25 + 50) / 100)
        val ex = maxOf(0, x0 - m)
        val ey = maxOf(0, y0 - m)
        val rw = minOf(cw, x1 + m) - ex
        val rh = minOf(ch, y1 + m) - ey
        // 2. The closest aspect in |log ratio|: w/h vs sqrt(1.5) exactly (an integer tie is impossible; 1024x1024 would win it).
        val size: String
        val p: Int
        val q: Int
        if (2L * rw * rw > 3L * rh * rh) { size = SIZES[1]; p = 3; q = 2 }
        else if (2L * rh * rh > 3L * rw * rw) { size = SIZES[2]; p = 2; q = 3 }
        else { size = SIZES[0]; p = 1; q = 1 }
        // 3. Grow the short axis for p:q about the centre (ceil), then 3-4. shift inside the canvas or pad the shortfall.
        var tw = rw
        var th = rh
        if (rw * q < rh * p) tw = (rh * p + q - 1) / q else if (rw * q > rh * p) th = (rw * q + p - 1) / p
        val (x, w, padX) = place(ex - (tw - rw) / 2, tw, cw)
        val (y, h, padY) = place(ey - (th - rh) / 2, th, ch)
        // 5. The feather, round(0.03 * the shorter side) half up, from 1 to 32.
        val feather = minOf(32, maxOf(1, (3 * minOf(sw, sh) + 50) / 100))
        return FillPlan(listOf(x, y, w, h), listOf(padX.first, padY.first, padX.second, padY.second), size, feather)
    }

    /**
     * One axis: a span [length] long from [start], shifted inside 0 until [within]; longer than the canvas, the whole canvas
     * and the shortfall split as padding (the start side gets the smaller half).
     */
    private fun place(start: Int, length: Int, within: Int): Triple<Int, Int, Pair<Int, Int>> {
        if (length > within) {
            val short = length - within
            return Triple(0, within, Pair(short / 2, short - short / 2))
        }
        return Triple(minOf(maxOf(start, 0), within - length), length, Pair(0, 0))
    }
}
