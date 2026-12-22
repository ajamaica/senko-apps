package com.usesenko.app.images.ask

import com.usesenko.app.images.ImageTransformTarget
import com.usesenko.app.images.VectorPoint
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.ensureActive
import org.json.JSONArray
import org.json.JSONObject
import kotlin.math.roundToInt

/**
 * An Images editor for Ask Senko's JVM tests: one canvas of layers (top first), a selection box, alpha channels, a revision,
 * and History (each step keeps the image from before it, so Undo and Redo really move) with the engine's host-only rules
 * the Rust tests pin (`history_*` in workspace.rs): `senko.history.mark` records without a revision; `senko.history.squash`
 * folds every step after the mark into one "Senko Edit" step (a new revision), or, with no net step, puts the marked
 * History back (redo included) with no new revision; `senko.history.unmark` drops the mark at any revision. Every step is
 * refused stale ([ImagesAskStale]) when it goes out at an old revision. [outside] is another writer (the chat agent), which
 * raises [updatedBySenko] as ImagesModel.editForAgent does; Ask's own steps never touch it. Ask's steps are only shown: the
 * image saves once as the request lets it go ([release]), as ImagesModel.askRelease. With [contentsOpen], Smart Object
 * contents (canvas 2) are active; `senko.closeContents` goes back to the image (canvas 1) unless [failClose]. With
 * [historyLimit], a step past it drops the oldest History step (as the engine's `max_states`), and an Undo that takes
 * History below the mark's length uses the mark up (`settle_mark`).
 */
class FakeImagesAskHost(var width: Int = 64, var height: Int = 64) : ImagesAskHost {
    data class Layer(
        val id: Long, val name: String, val kind: String = "Pixel",
        /** [x, y, width, height]; null for an empty layer. */
        val bounds: List<Double>? = null,
        val fill: String? = null, val hasMask: Boolean = false, val maskBox: List<Int>? = null, val feather: Int? = null,
    )

    data class Image(
        val layers: List<Layer>, val active: Long?, val selection: List<Int>?, val channels: List<Pair<String, List<Int>?>>,
    )

    var image = Image(listOf(Layer(1, "Background", "Background", listOf(0.0, 0.0, width.toDouble(), height.toDouble()), "#ffffff")), 1, null, emptyList())
    private val past = mutableListOf<Pair<String, Image>>()
    private val future = mutableListOf<Pair<String, Image>>()
    private var nextId = 2L
    override var revision = 1L
        private set
    /** The mark: History (past and redo) and the image at it. */
    class Mark(val past: List<Pair<String, Image>>, val redo: List<Pair<String, Image>>, val image: Image)
    var mark: Mark? = null
        private set
    /** The most past steps History keeps (null: no limit). */
    var historyLimit: Int? = null
    var updatedBySenko = false
    var savedRevision = 1L
        private set
    /** Smart Object contents Senko opened are active (canvas 2); closing them fails while [failClose]. */
    var contentsOpen = false
    var failClose = false
    /** What [leaveChannel] was handed: (canvas, channel). */
    val leftChannels = mutableListOf<Pair<Long, String>>()

    override var busy = false
    /** Who holds the image now (the owner [hold] took it for); null when nobody does. */
    var holder: Any? = null
        private set
    val holding: Boolean get() = holder != null
    var ended = false
    override var closing = false
    override var title: String? = "Ask"
    var prepares = 0
    /** prepare() commits this: a pending rename (one step) and drops a crop frame. */
    var pendingRename: Pair<Long, String>? = null
    override var crop: com.usesenko.app.images.ImagesCropFrame? = null
    var cropDirty: Boolean
        get() = crop != null
        set(value) { crop = if (value) com.usesenko.app.images.ImagesCropFrame(4, 6, 20, 10, 0.0) else null }
    var drafts = 0
    /** Every engine step's id (batches as `[a, b]`), in order. */
    val log = mutableListOf<String>()
    /** Each edit batch's commands, in order. */
    val batches = mutableListOf<JSONArray>()
    val places = mutableListOf<Pair<String, ByteArray>>()

    val history: List<String> get() = listOf("New") + past.map { it.first }
    val canRedo: Boolean get() = future.isNotEmpty()
    override val canUndo: Boolean get() = past.isNotEmpty()
    override val canHold: Boolean get() = !busy && !ended && !closing

    fun layer(name: String) = image.layers.firstOrNull { it.name == name }
    val layerIds get() = image.layers.map { it.id }

    override val document: JSONObject?
        get() = if (ended) null else JSONObject().put("name", "Ask").put("width", width).put("height", height).put("canvasId", if (contentsOpen) 2 else 1)
            .put("contentsParent", if (contentsOpen) 1 else JSONObject.NULL)
            .put("revision", revision).put("canUndo", canUndo).put("canRedo", canRedo)
            .put("history", JSONArray(history)).put("redoHistory", JSONArray(future.reversed().map { it.first }))
            .put("activeLayer", image.active ?: JSONObject.NULL)
            .put("hasSelection", image.selection != null).put("selectionBounds", image.selection?.let { JSONArray(it) } ?: JSONObject.NULL)
            .put("channels", JSONObject().put("alpha", JSONArray(image.channels.mapIndexed { i, c -> JSONObject().put("index", i).put("name", c.first).put("visible", false) })))
            .put("layers", JSONArray(image.layers.map { l ->
                JSONObject().put("id", l.id).put("name", l.name).put("kind", l.kind).put("visible", true).put("hasMask", l.hasMask)
                    .put("bounds", l.bounds?.let { JSONArray(it) } ?: JSONObject.NULL)
            }))
            .put("transformTargets", JSONArray(image.layers.filter { it.bounds != null }.map { l ->
                val b = l.bounds!!
                JSONObject().put("key", "pixels:${l.id}").put("label", l.name).put("kind", "pixels").put("layer", l.id).put("index", JSONObject.NULL)
                    .put("bounds", JSONArray(listOf(b[0], b[1], b[0] + b[2], b[1] + b[3])))
            }))

    private fun step(): ImagesAskHost.Step = ImagesAskHost.Step(revision, document)

    private fun check(expected: Long) { if (expected != revision) throw ImagesAskStale("stale_revision: the image changed.") }

    /** A new step labelled [label] taking the image to [next]: Redo is gone. */
    private fun commit(label: String, next: Image) {
        past += label to image
        trim()
        future.clear()
        image = next
        revision++
    }

    private fun trim() { historyLimit?.let { limit -> while (past.size > limit) past.removeAt(0) } }

    /** One command on [from] (all or nothing as part of a batch). */
    private fun apply(from: Image, id: String, params: JSONObject): Image = when (id) {
        "layer.new.layer" -> {
            val layer = Layer(nextId++, "Layer ${nextId - 1}")
            from.copy(layers = listOf(layer) + from.layers, active = layer.id)
        }
        "edit.fill" -> {
            val active = from.active ?: error("no active layer")
            val box = from.selection?.map(Int::toDouble) ?: listOf(0.0, 0.0, width.toDouble(), height.toDouble())
            from.copy(layers = from.layers.map { if (it.id == active) it.copy(bounds = box, fill = params.optString("color")) else it })
        }
        "select.rect" -> from.copy(selection = listOf(params.getInt("x"), params.getInt("y"), params.getInt("width"), params.getInt("height")))
        "select.deselect" -> from.copy(selection = null)
        "select.subject" -> from.copy(selection = listOf(5, 6, 20, 12))
        "document.sampleColor" -> from
        "select.saveSelection" -> from.copy(channels = from.channels + (params.getString("name") to from.selection))
        "select.loadSelection" -> {
            val channel = from.channels.firstOrNull { it.first == params.getString("channel") } ?: error("no such channel")
            from.copy(selection = channel.second)
        }
        "channel.delete" -> {
            require(from.channels.any { it.first == params.getString("channel") }) { "no such channel" }
            from.copy(channels = from.channels.filter { it.first != params.getString("channel") })
        }
        "select.modify.feather" -> from.copy(layers = from.layers.map { if (it.id == from.active) it.copy(feather = params.getInt("radius")) else it })
        "layer.layerMask.revealSelection" -> {
            val active = from.active ?: error("no active layer")
            from.copy(layers = from.layers.map { if (it.id == active) it.copy(hasMask = true, maskBox = from.selection) else it })
        }
        "layer.smartObjects.editContents" -> from
        "edit.transform" -> {
            val id = params.getLong("layer")
            val m = params.getJSONArray("matrix").let { a -> List(6) { a.getDouble(it) } }
            from.copy(layers = from.layers.map { l ->
                val b = l.bounds
                if (l.id != id || b == null) l else {
                    val p0 = ImageTransformTarget.apply(m, VectorPoint(b[0], b[1]))
                    val p1 = ImageTransformTarget.apply(m, VectorPoint(b[0] + b[2], b[1] + b[3]))
                    l.copy(bounds = listOf(p0.x, p0.y, p1.x - p0.x, p1.y - p0.y))
                }
            })
        }
        else -> throw IllegalArgumentException("$id isn't a command here")
    }

    /** Another writer (the chat's senko-images) adds a layer: its own step, and the banner. */
    fun outside() {
        commit("Senko Edit", apply(image, "layer.new.layer", JSONObject()))
        log += "outside"
        updatedBySenko = true
    }

    /** The user's own command, as ImagesModel.run: one step (refused while Ask holds the image). */
    fun user(id: String, params: JSONObject = JSONObject()): Boolean {
        if (busy) return false
        commit(id, apply(image, id, params))
        updatedBySenko = false
        return true
    }

    fun select(x: Int, y: Int, width: Int, height: Int) =
        check(user("select.rect", JSONObject().put("x", x).put("y", y).put("width", width).put("height", height)))

    override fun hold(owner: Any): Boolean {
        if (busy || ended || closing) return false
        busy = true
        holder = owner
        return true
    }

    /** [owner]'s hold is over: the image saves once (when it changed), then user edits go on. Another owner's release does nothing. */
    override suspend fun release(owner: Any) {
        if (holder == null || holder !== owner) return
        savedRevision = revision
        holder = null
        busy = false
    }

    override fun leaveChannel(canvas: Long, channel: String) { leftChannels += canvas to channel }

    private fun held() = check(holding) { "Ask Senko isn't holding this image." }

    override suspend fun prepare() {
        prepares++
        pendingRename?.let { (id, name) ->
            commit("Rename Layer", image.copy(layers = image.layers.map { if (it.id == id) it.copy(name = name) else it }))
            pendingRename = null
        }
        cropDirty = false
    }

    override fun dropDrafts() { drafts++; pendingRename = null; cropDirty = false }

    /** Runs when Ask refreshes the image, before it answers. */
    var onRefresh: (() -> Unit)? = null

    override suspend fun refresh(): Long {
        onRefresh?.invoke()
        currentCoroutineContext().ensureActive()
        return revision
    }

    override suspend fun commands(): JSONArray = JSONArray()
        .put(JSONObject().put("id", "layer.new.layer").put("label", "New Layer").put("params", "{name?}").put("enabled", true))
        .put(JSONObject().put("id", "layer.newAdjustmentLayer.hueSaturation").put("label", "Hue/Saturation Layer").put("params", "{}").put("enabled", true))
        .put(JSONObject().put("id", "tools.setColors").put("label", "Set layer colors").put("params", "{}").put("enabled", true).put("batch", false))
        .put(JSONObject().put("id", "file.save").put("label", "Save layer").put("params", "{}").put("enabled", true))
        .put(JSONObject().put("id", "edit.undo").put("label", "Undo layer").put("params", "{}").put("enabled", true))

    override suspend fun edit(ops: JSONArray, revision: Long): ImagesAskHost.Step {
        held()
        check(revision)
        var next = image
        for (i in 0 until ops.length()) {
            val op = ops.getJSONObject(i)
            next = apply(next, op.getString("id"), op.optJSONObject("params") ?: JSONObject())
        }
        batches += ops
        log += (0 until ops.length()).joinToString(", ", "[", "]") { ops.getJSONObject(it).getString("id") }
        commit("Batch", next)
        if ((0 until ops.length()).any { ops.getJSONObject(it).getString("id") == "layer.smartObjects.editContents" }) contentsOpen = true
        return step().copy(results = JSONArray((0 until ops.length()).map { i ->
            when (ops.getJSONObject(i).getString("id")) {
                "select.subject" -> JSONObject().put("bounds", JSONArray(listOf(5, 6, 25, 18)))
                "document.sampleColor" -> JSONArray(listOf(0.5, 0.25, 0.75, 1.0))
                else -> JSONObject.NULL
            }
        }))
    }

    override suspend fun place(bytes: ByteArray, name: String, revision: Long): ImagesAskHost.Step {
        held()
        check(revision)
        // The engine fits the picture inside the canvas, centred; the layer takes the file's stem.
        val (w, h) = ImagesAskRaster.pngSize(bytes) ?: error("not a PNG")
        val scale = minOf(1.0, width.toDouble() / w, height.toDouble() / h)
        val pw = (w * scale).roundToInt().toDouble()
        val ph = (h * scale).roundToInt().toDouble()
        val layer = Layer(nextId++, name.substringBeforeLast('.'), "Smart Object", listOf((width - pw) / 2, (height - ph) / 2, pw, ph))
        places += name to bytes
        log += "place"
        commit("Place", image.copy(layers = listOf(layer) + image.layers, active = layer.id))
        return step()
    }

    override suspend fun run(id: String, revision: Long, params: JSONObject): Pair<JSONObject, ImagesAskHost.Step> {
        held()
        log += id
        when (id) {
            "senko.history.unmark" -> { mark = null; return JSONObject() to step() }
            "senko.history.mark" -> {
                check(revision)
                mark = Mark(past.toList(), future.toList(), image)
                return JSONObject().put("historyIndex", past.size) to step()
            }
            "senko.history.squash" -> {
                check(revision)
                val marked = mark ?: throw IllegalArgumentException("no history mark to squash")
                mark = null
                if (image === marked.image && past.size == marked.past.size) {
                    // No net change: the marked History comes back as it was, redo included; no new revision.
                    past.clear(); past += marked.past
                    future.clear(); future += marked.redo
                    return JSONObject().put("squashed", false) to step()
                }
                past.clear(); past += marked.past
                past += "Senko Edit" to marked.image
                trim()
                future.clear()
                this.revision++
                return JSONObject().put("squashed", true) to step()
            }
            "edit.undo" -> {
                check(revision)
                undoStep()
                return JSONObject() to step()
            }
            "senko.closeContents" -> {
                check(revision)
                if (failClose) throw IllegalStateException("close refused")
                contentsOpen = false
                this.revision++
                return JSONObject().put("closedContents", true) to step()
            }
            else -> throw IllegalArgumentException("$id isn't a command here")
        }
    }

    private fun undoStep() {
        val (label, before) = past.removeAt(past.lastIndex)
        future += label to image
        image = before
        revision++
        if ((mark?.past?.size ?: 0) > past.size) mark = null
    }

    /** The user's Redo (the editor's own). */
    fun redo() {
        val (label, after) = future.removeAt(future.lastIndex)
        past += label to image
        image = after
        revision++
    }

    /** The chat's senko-images version of the open image (ImagesModel.versionForAgent's "live:…"). */
    override suspend fun agentVersion(): String = "live:$revision"

    private fun agentCheck(revision: Long, version: String) {
        if (version != "live:${this.revision}" || revision != this.revision) throw IllegalArgumentException("stale_revision: inspect again before editing.")
    }

    /** The chat's senko-images edit, as ImagesModel.editForAgent: its own step; the chat's banner only when nobody holds the image (ImagesState.agentWrote). */
    override suspend fun agentEdit(revision: Long, ops: String, version: String): Long {
        held()
        agentCheck(revision, version)
        val batch = JSONArray(ops)
        var next = image
        for (i in 0 until batch.length()) {
            val op = batch.getJSONObject(i)
            next = apply(next, op.getString("id"), op.optJSONObject("params") ?: JSONObject())
        }
        log += "agent.edit"
        commit("Agent Edit", next)
        if (holder == null) updatedBySenko = true
        return this.revision
    }

    /** The chat's senko-images place, as ImagesModel.placeForAgent. */
    override suspend fun agentPlace(revision: Long, name: String, bytes: ByteArray, version: String): Long {
        held()
        agentCheck(revision, version)
        log += "agent.place"
        val (w, h) = ImagesAskRaster.pngSize(bytes) ?: error("not a PNG")
        val layer = Layer(nextId++, name.substringBeforeLast('.'), "Smart Object", listOf(0.0, 0.0, w.toDouble(), h.toDouble()))
        commit("Place", image.copy(layers = listOf(layer) + image.layers, active = layer.id))
        if (holder == null) updatedBySenko = true
        return this.revision
    }

    var exports = 0
    companion object {
        val LOOK = byteArrayOf(-1, -40, -1)
    }

    /** [look] fails, as an image that can't be drawn. */
    var failLook = false
    /** The picture is always [LOOK]; the measurements hold the revision it was taken at. */
    override suspend fun look(): ImagesLook? { check(!failLook) { "can't draw" }; return ImagesLook(LOOK, mapOf("revision" to revision.toInt())) }

    override suspend fun exportPNG(): ByteArray { exports++; return ScriptedImagesPictureGenerator.png(width, height, 0xFFFFFFFF.toInt()) }

    override suspend fun undo(expected: Long): Boolean {
        if (busy || expected != revision || past.isEmpty()) return false
        undoStep()
        return true
    }
}

/** The JVM fill raster: the reference and the cut-out are solid PNGs of the sizes the real raster would make. */
class FakeImagesFillRaster : ImagesFillRaster {
    val references = mutableListOf<ImagesAsk.FillPlan>()

    override fun reference(composite: ByteArray, plan: ImagesAsk.FillPlan): ByteArray {
        references += plan
        val (w, h) = ImagesAskRaster.dimensions(plan.size)!!
        return ScriptedImagesPictureGenerator.png(w, h, 0)
    }

    override fun unpad(picture: ByteArray, plan: ImagesAsk.FillPlan): ByteArray {
        val (w, h) = ImagesAskRaster.pngSize(picture)!!
        val crop = ImagesAskRaster.unpadRect(w, h, plan)
        return ScriptedImagesPictureGenerator.png(crop[2], crop[3])
    }
}
