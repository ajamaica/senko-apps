package com.usesenko.app.images

import android.app.Application
import android.graphics.Bitmap
import android.net.Uri
import android.os.Looper
import org.json.JSONObject
import org.json.JSONArray
import java.util.concurrent.CompletableFuture
import com.usesenko.app.images.core.PhotoCraftSession
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.update
import java.io.File
import java.util.UUID
import java.util.concurrent.Executors
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.compose.ui.graphics.asImageBitmap
import com.usesenko.app.images.ui.ImagesBlankRule
import com.usesenko.app.images.ui.ImagesCanvasZoom
import kotlinx.coroutines.asCoroutineDispatcher
import kotlinx.coroutines.withContext
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.launch

/** Immutable view of a worker-owned session; no native handle escapes to UI code. */
data class ImageSnapshot(val identity: ImageIdentity, val bitmap: Bitmap)
enum class ImagesExportKind { SHARE, SAVE }

/** The eyedropper armed for one colour row ([id]: "brush" or "text"); the canvas's next tap samples into [onColor]. */
class ImagesSampling(val id: String, val onColor: (androidx.compose.ui.graphics.Color) -> Unit)

data class ImagesState(
    val projects: List<ImageProject> = emptyList(),
    val project: ImageProject? = null,
    val identity: ImageIdentity? = null,
    val saved: ImageSaveReceipt? = null,
    val snapshot: ImageSnapshot? = null,
    val busy: Boolean = false,
    val error: String? = null,
    val undo: Int = 0,
    val redo: Int = 0,
    val inspector: ImagesTools.Inspector = ImagesTools.Inspector.NONE,
    val saveFailed: Boolean = false,
    val export: Uri? = null,
    val exportPending: Boolean = false,
    val exportKind: ImagesExportKind = ImagesExportKind.SHARE,
    val thumbnails: Map<UUID, Bitmap> = emptyMap(),
    val document: JSONObject? = null,
    val commands: List<JSONObject> = emptyList(),
    val updatedBySenko: Boolean = false,
    val exportFormat: String = "png",
    val exportWarnings: List<String> = emptyList(),
    val inspectorVersion: ImageIdentity? = null,
    val pathName: String = "work",val pathAnchor:VectorHit? = null,
    val pathGeneration:Int = 0,
    val transformKey:String = "",
    /** Move's open free transform (see [ImagesPendingTransform]); [moveHandlesHidden]: a tap on no layer put the handles away. */
    val pending:ImagesPendingTransform? = null, val moveHandlesHidden:Boolean = false,
    /** Crop's open frame (null outside the tool); see [ImagesCropDraft]. A draft: no history until ✓. */
    val crop:ImagesCropDraft? = null,
    /** The Layers panel's collapsed groups: panel state (not the file's `expanded`), kept here so it outlives the panel when the layout switches. */
    val collapsedLayers: Set<Long> = emptySet(),
    /**
     * Ask Senko holds the image for a whole request: [busy] stays set, so no stroke, key or menu command starts; Ask's own
     * steps go through [ImagesModel.askStep]. Kept with [busy] so work that ends meanwhile never clears it.
     */
    val askHolding: Boolean = false,
    /**
     * The image is blank (ImagesBlankRule, iOS twin: ImagesEditorModel.isBlank): one layer, History empty, one flat colour or
     * fully transparent. The canvas shows its Add slot meanwhile. Set once per published revision.
     */
    val blank: Boolean = false,
    /**
     * Adjust's pending dial values and look (iOS twin: ImagesEditorModel.adjust): shown through the staged preview, committed
     * as one "Adjust" step by [ImagesModel.commitAdjust] and every exit that keeps the work. Kept here (not in the panel) so a
     * rotation, fold or unfold keeps them; going to the background and an autosave commit nothing.
     */
    val adjust: ImagesAdjustSession = ImagesAdjustSession(),
) {
    val preview get() = snapshot?.takeIf { it.identity == identity }?.bitmap
    val dirty get() = identity != null && saved?.identity != identity
}

/**
 * The chat's senko-images write landed on the open image: "Updated by Senko" shows, unless Ask Senko holds the image. Then
 * the write came through its host (ImagesOffloadHandler refuses any other while held): it is Senko's own change in the
 * message, and the panel's row reports it with its one Undo.
 */
internal fun ImagesState.agentWrote(): ImagesState = if (askHolding) this else copy(updatedBySenko = true)

class ImagesModel(internal val application: Application, private val storageRoot: File? = null) {
    companion object {
        @Volatile private var shared: ImagesModel? = null
        fun get(application: Application): ImagesModel = shared ?: synchronized(this) { shared ?: ImagesModel(application).also { shared = it } }
        /** The app's Images store: one `<id>.pcraft` per image (ImagesStore). */
        fun defaultRoot(context: android.content.Context): File = File(context.filesDir.canonicalFile, "senko-global/shared/Images")
        /** Canvas-only inspect keys (UI overlays) kept out of agent context: outlines can reach ~300 KB. */
        val canvasOnlyInspectKeys = listOf("selectionOutline","layerBounds")
        fun agentDocument(document: JSONObject): JSONObject = document.apply { canvasOnlyInspectKeys.forEach { remove(it) } }
        fun isIdentity(matrix: List<Double>) = matrix.size == 6 && matrix.zip(listOf(1.0, 0.0, 0.0, 1.0, 0.0, 0.0)).all { (a, b) -> kotlin.math.abs(a - b) < 1e-9 }
        private const val COPY_SUFFIX = " copy"
        /** The canvas menu's Ask Senko waits this long after the menu went away (iOS: 0.35 s). */
        const val ASK_MENU_DELAY_MS = 350L
        /** How long the close and the background wait for Ask's message to let go before its host is abandoned (iOS askStopBound). */
        const val ASK_STOP_BOUND_MS = 10_000L
        /** Above this many pixels a command form's Preview starts off (the staged render's own large-document limit). */
        const val PREVIEW_PIXEL_LIMIT = 12_000_000
        /**
         * Whether a command form's Preview starts on: adjustments and filters (pixel looks) up to [PREVIEW_PIXEL_LIMIT]; size,
         * rotate, trim, layer and edit commands start off (the toggle is still there). iOS twin: ImagesEditorModel.previewsByDefault.
         */
        fun previewsByDefault(command: String, pixels: Int) =
            (command.startsWith("image.adjustments.") || command.startsWith("filter.")) && pixels <= PREVIEW_PIXEL_LIMIT
        /**
         * Whether a command form can preview [command] live: not one that changes the canvas size (image or canvas size,
         * crop, trim, reveal all, a 90° or arbitrary rotation) or opens another document, whose staged frame would be
         * drawn in the live image's frame.
         */
        fun previewable(command: String): Boolean {
            if (command in setOf("image.imageSize", "image.canvasSize", "image.crop", "image.trim", "image.revealAll", "image.duplicate")) return false
            if (command.startsWith("image.imageRotation.")) return command.endsWith(".180") || ".flipCanvas" in command
            return true
        }
        /** A Layers row thumbnail's side in pixels: 40dp at about 3x. */
        const val THUMBNAIL_SIZE = 120
        /** The host-only engine command that undoes or redoes to a History step in one revision. */
        const val HISTORY_JUMP = "senko.history.jump"
        /** Whether [project]'s canvas [canvasId] is another than [before] showed (a closed editor showed none). */
        fun otherCanvas(before: ImagesState, project: UUID, canvasId: Long): Boolean =
            before.project?.id != project || before.document?.optLong("canvasId") != canvasId
        /** Whether [image] (one layer, History empty per the caller) is one flat colour or fully transparent. */
        internal fun uniform(image: Bitmap): Boolean = ImagesBlankRule.isUniform(image.width, image.height) { x, y -> image.getPixel(x, y) }
        private const val STALE = "stale_revision: This image changed while these settings were open. Reopen the tool to use the latest image."
    }
    /** Move: a tap picks the top-most layer under it (Auto-Select), and drags snap to the canvas and other layers. */
    var autoSelect by mutableStateOf(true)
    var snapEnabled by mutableStateOf(true)
    // Observable: the canvas toolbar reads the brush out and the eyedropper sets its colour.
    var brushSize by mutableFloatStateOf(24f)
    var brushHardness = 1f
    var brushOpacity by mutableFloatStateOf(1f)
    var brushFlow = 1f
    var brushSpacing = 0.1f
    var brushSmoothing = 0f
    var brushBlend = "normal"
    var brushColor by mutableStateOf("#af451f")
    /** The wide layout's background colour (the pair's second chip); the brush paints the foreground, [brushColor]. iOS twin: secondaryColor. */
    var secondaryColor by mutableStateOf("#ffffff")
    fun swapColors() { ImagesEditorLayout.swapped(brushColor, secondaryColor).let { (fg, bg) -> brushColor = fg; secondaryColor = bg } }
    /** The canvas's real scale (fit × zoom), as the wide header shows it; published by the canvas. NaN: no image laid out. */
    var canvasScale by mutableFloatStateOf(Float.NaN)
    /**
     * The canvas's zoom relative to Fit (1 = Fit, 0.25…16) and its pan in canvas px (iOS twin: ImagesEditorModel.zoom and
     * pan). Kept here rather than in the canvas so the bar under it can read and set them and a fold, unfold or rotation
     * keeps them; another image or canvas starts at Fit ([canvasShown]).
     */
    var canvasZoom by mutableFloatStateOf(1f)
    var canvasPanX by mutableFloatStateOf(0f)
    var canvasPanY by mutableFloatStateOf(0f)
    /** dp per document pixel at zoom 1, as the canvas last laid out (iOS twin: fitScale); 100% is `1 / canvasFitScale`. */
    var canvasFitScale by mutableFloatStateOf(1f)
    /** At Fit, unpanned. */
    val canvasFitted get() = canvasZoom == 1f && canvasPanX == 0f && canvasPanY == 0f
    /** Runs a zoom step (toolbar, keys, menu) on the model's zoom with the canvas's fit: Fit also resets the pan. */
    fun zoom(step: ImagesCanvasZoom.Step) {
        canvasZoom = ImagesCanvasZoom.zoom(step, canvasZoom, canvasFitScale)
        if (step == ImagesCanvasZoom.Step.FIT) { canvasPanX = 0f; canvasPanY = 0f }
    }
    /** A revision was published; [otherCanvas]: of another image or canvas (see [otherCanvas]), which starts at Fit. */
    internal fun canvasShown(otherCanvas: Boolean) {
        // The fit goes with them: until the canvas lays the new image out, 100% would be the old image's.
        if (otherCanvas) { canvasZoom = 1f; canvasPanX = 0f; canvasPanY = 0f; canvasFitScale = 1f }
    }
    var erasing by mutableStateOf(false)
    /** Select's marquee: an ellipse instead of a rectangle, and how it combines (`replace|add|subtract`). */
    var selectEllipse by mutableStateOf(false)
    var selectMode by mutableStateOf("replace")
    /** The armed eyedropper, if any (iOS twin: ImagesEditorModel.sampling). */
    var sampling by mutableStateOf<ImagesSampling?>(null)
    /** The open command's settings; null with none open. Only [openCommand] and [closeCommand] change it. */
    var commandSettings by mutableStateOf<ImagesCommandSettings?>(null)
        private set
    /** The open settings hold a change that isn't in the image: what would leave them behind or close them waits for Cancel or Apply. */
    val formChangeWaits: Boolean get() = commandSettings?.changed == true
    /** What the tool search says; another tool starts it empty. */
    var commandSearch by mutableStateOf("")
    /** The command whose settings just closed: its list shows its row again. */
    var commandToReveal: String? = null
    /** Where Ask Senko's phone sheet rests, in window pixels (null: no sheet): the image fits above it, so its result stays in view. */
    var askSheetTop by mutableStateOf<Float?>(null)
    private val store by lazy {
        val base = application.filesDir.canonicalFile
        val root = storageRoot?.canonicalFile ?: defaultRoot(application)
        require(root.toPath().startsWith(base.toPath())) { "Images storage must be inside app Files." }
        val relative = root.relativeTo(base).path
        ImagesStore(root) {
            requireNotNull(com.usesenko.app.sandbox.offload.FdFolder.openBelow(base,relative,true)) { "Images storage is unavailable." }
        }
    }
    private val worker = Executors.newSingleThreadExecutor { Thread(it, "Images-native-io") }
    /**
     * Adjust commits queued on the worker and not finished (main thread increments as it takes the values, the worker
     * decrements after the landing published): while above 0 an edit queues behind them instead of being dropped as busy,
     * Undo and Redo wait for them, and Ask can't take the image. Declared before `init` (work() reads it there).
     */
    private val adjustCommits = java.util.concurrent.atomic.AtomicInteger()
    /** Adjust commits that failed: an edit queued behind a commit is dropped when this moved while it waited. */
    private val adjustFailures = java.util.concurrent.atomic.AtomicInteger()
    /** work() blocks submitted and not finished: busy stays on between a commit's end and the edit queued behind it. */
    private val queuedWork = java.util.concurrent.atomic.AtomicInteger()
    private val workerContext = worker.asCoroutineDispatcher()
    private var session: PhotoCraftSession? = null
    private var diskFingerprint: String? = null
    private val incarnation = UUID.randomUUID()
    private val mutable = MutableStateFlow(ImagesState())
    val state = mutable.asStateFlow()
    // Staged renders are requested from a background dispatcher (the driver starts its job under its lock) and run on
    // the worker, where the session lives, behind any edit already queued there.
    private val stagedScope = CoroutineScope(SupervisorJob() + Dispatchers.Default)
    /** Live (staged) renders of a Move drag or pending transform: never an edit, no revision or history. */
    val staged = ImagesStagedPreview<Bitmap>(stagedScope, { steps, revision -> withContext(workerContext) { stagedNow(steps, revision) } })
    /** The Layers panel's thumbnails: requested from a background dispatcher, rendered on the worker (a read: no revision). */
    val thumbnails = ImagesThumbnails<androidx.compose.ui.graphics.ImageBitmap>(stagedScope) { layer, revision -> withContext(workerContext) { thumbnailNow(layer, revision) } }
    /** Adjust's look tiles: the active layer with each look, read on the worker at 192 px (action 25; a read: no revision). */
    val adjustTiles = ImagesAdjustTiles<androidx.compose.ui.graphics.ImageBitmap>(stagedScope) { layer, look, revision ->
        withContext(workerContext) { adjustTileNow(layer, look, revision) }
    }
    /** A text field of the editor has focus (a layer's inline rename): single-key canvas shortcuts stand down. */
    var textEditing by mutableStateOf(false)
    /** The Layers panel's inline rename, kept here so it moves between the compact and wide panels uncommitted. */
    val layerRename = ImagesLayerRenameState()
    /**
     * Ends the open layer rename by committing it (one step; an empty or unchanged name runs nothing). [done] as
     * [renameLayer]'s; not called when no rename is open.
     */
    fun commitLayerRename(done: ((ImagesOwnEdit?) -> Unit)? = null) {
        val draft = layerRename.take() ?: return
        textEditing = false
        renameLayer(draft.id, draft.text, done)
    }
    /**
     * Ends the open layer rename: [commit] applies it ([commitLayerRename]), otherwise it is dropped (Undo, a History jump,
     * its layer gone). iOS twin: endLayerRename(commit:).
     */
    fun endLayerRename(commit: Boolean) {
        if (commit) { commitLayerRename(); return }
        if (layerRename.current == null) return
        layerRename.cancel()
        textEditing = false
    }
    /**
     * Going to the background: the open rename commits even behind work in flight (queued, as Move's transform is),
     * where [commitLayerRename] would be refused while busy. One step; an empty, unchanged or vanished layer's runs nothing.
     */
    fun commitLayerRenameQueued() {
        val draft = layerRename.take() ?: return
        textEditing = false
        queue {
            val state = mutable.value
            val name = ImagesLayerTree.rows(state.document, emptySet()).firstOrNull { it.id == draft.id }
                ?.let { ImagesLayerTree.renamed(draft.text, it.name) } ?: return@queue
            runNow("layer.renameLayer", JSONObject().put("layer", draft.id).put("name", name), commitFirst(null))
        }
    }
    /** Starts renaming [id]; a rename open on another layer is applied first, as another row would apply it. */
    fun beginLayerRename(id: Long, name: String) {
        layerRename.begin(id, name)?.let { previous -> renameLayer(previous.id, previous.text) }
    }
    /**
     * Done and Back: Ask Senko's panel stops first (R7; iOS twin: close()). Its chat closes, so a running message stops,
     * squashes into its one step and lets go of the image, which saves; a reply that outlives [ASK_STOP_BOUND_MS] (a picture
     * that ignores Stop) is abandoned: what landed is squashed out of turn and the image let go. Then an open layer rename
     * commits and the image saves and closes, and the panel's host and chat go with it. [then] runs on the main thread once
     * the image has closed (or the close was dropped). No Ask host may take the image while this runs ([askClosing]).
     */
    fun close(then: (() -> Unit)? = null) {
        // A second close while one runs joins it: its [then] runs once that close has finished.
        closeCommand()
        then?.let { afterClose += it }
        if (askClosing) return
        askClosing = true
        if (askPanel.host == null && !mutable.value.askHolding) {
            askPanel.forget()
            closeNow()
            return
        }
        askScope.launch {
            try {
                askPanel.stopForClose()
                // The squash's save (or other work that took the image meanwhile) finishes first, bounded.
                kotlinx.coroutines.withTimeoutOrNull(ASK_STOP_BOUND_MS) { while (mutable.value.busy) kotlinx.coroutines.delay(30) }
            } finally {
                askPanel.forget()
                closeNow()
            }
        }
    }
    /** What runs once the running [close] has finished (main thread). */
    private val afterClose = mutableListOf<() -> Unit>()
    private fun closeNow() {
        val after: () -> Unit = {
            askScope.launch {
                askClosing = false
                val waiting = afterClose.toList()
                afterClose.clear()
                waiting.forEach { it() }
            }
        }
        // renameLayer always answers (refused, dropped, failed or done), so the image closes either way.
        if (layerRename.current == null) library(after) else commitLayerRename { library(after) }
    }
    /**
     * The app goes to the background (spec §4.2: Stop; R7, iOS twin: enteredBackground()): Ask Senko's panel closes its
     * chat, so a running message stops, squashes and lets go of the image, which saves (past the bound the host is
     * abandoned and dropped, EditorAskPanel.backgrounded); then the open rename and Move's open transform commit. The host
     * stays, so the reopened panel shows the latest Undo. Main thread.
     */
    fun enteredBackground() {
        if (askPanel.host == null && !mutable.value.askHolding) {
            commitDrafts()
            return
        }
        askPanel.backgrounded()
        askScope.launch {
            // The panel's own wait is bounded, then its abandon settles (bounded again): the drafts wait out both.
            kotlinx.coroutines.withTimeoutOrNull(2 * ASK_STOP_BOUND_MS + 1_000) { while (mutable.value.askHolding) kotlinx.coroutines.delay(30) }
            commitDrafts()
        }
    }
    /**
     * The editor's activity stops (a picker, the share sheet, another app on top) without the app going to the background:
     * the open rename and Move's open transform commit. Ask keeps running: the panel's own pickers stop the activity too.
     * While Ask holds the image they commit once it lets go (Senko's first change already committed them).
     */
    fun activityStopped() {
        if (!mutable.value.askHolding) { commitDrafts(); return }
        askScope.launch {
            kotlinx.coroutines.withTimeoutOrNull(2 * ASK_STOP_BOUND_MS + 1_000) { while (mutable.value.askHolding) kotlinx.coroutines.delay(30) }
            commitDrafts()
        }
    }
    private fun commitDrafts() {
        commitLayerRenameQueued()
        commitPending()
    }
    /**
     * The Delete chip and menu item: a name being typed for another layer is applied first; one typed for the layer
     * going away is dropped. iOS twin: deleteActiveLayer().
     */
    fun deleteActiveLayer(done: ((ImageIdentity?) -> Unit)? = null) {
        val rename = layerRename.current
        when {
            rename == null -> run(ImagesMenuAction.DELETE.command, done = done)
            rename.id == mutable.value.document?.optLong("activeLayer") -> { endLayerRename(commit = false); run(ImagesMenuAction.DELETE.command, done = done) }
            else -> commitLayerRename { run(ImagesMenuAction.DELETE.command, done = done) }
        }
    }
    init { work { refresh() } }

    /**
     * Runs [block] on the worker unless other work is in flight. [done] runs afterwards either way: with the identity the
     * block left when it succeeded, null when it failed or was dropped (busy), so callers never mistake another
     * writer's revision (an agent edit on the same worker) for their own.
     */
    private fun work(done: ((ImageIdentity?) -> Unit)? = null, block: () -> Unit) {
        // Busy with an Adjust commit (not Ask's hold): the edit queues behind it and lands on top, as on iOS, instead of
        // being dropped (ruling 7: a caller that queued behind the commit still lands).
        val behindCommit = adjustCommits.get() > 0
        if (mutable.value.busy && !(behindCommit && !mutable.value.askHolding)) { done?.invoke(null); return }
        val failures = adjustFailures.get()
        queuedWork.incrementAndGet()
        mutable.update { it.copy(busy = true, error = null) }
        worker.execute {
            check(Looper.myLooper() != Looper.getMainLooper())
            var result: ImageIdentity? = null
            try {
                // Queued behind an Adjust commit that failed: dropped (its error is showing; its values are pending again).
                if (behindCommit && adjustFailures.get() != failures) return@execute
                mutable.update { if (it.busy) it else it.copy(busy = true) }
                block(); result = mutable.value.identity
            }
            catch (e: Exception) { mutable.update { it.copy(error = (e.message ?: "Images could not complete this action.").take(240)) } }
            catch (e: LinkageError) { mutable.update { it.copy(error = "The Images native library could not load.") } }
            finally {
                // Busy stays on while another work() block is still queued (behind a commit), so Ask can't take the image
                // in between.
                val left = queuedWork.decrementAndGet()
                mutable.update { it.copy(busy = left > 0 || it.askHolding) }
                done?.invoke(result)
            }
        }
    }
    /**
     * Runs [block] on the worker even while other work is in flight (after it): exits that must not be dropped, such as
     * committing Move's open transform when the tool changes or the app goes to the background.
     */
    private fun queue(done: (() -> Unit)? = null, block: () -> Unit) {
        worker.execute {
            mutable.update { it.copy(busy = true, error = null) }
            try { block() }
            catch (e: Exception) { mutable.update { it.copy(error = (e.message ?: "Images could not complete this action.").take(240)) } }
            catch (e: LinkageError) { mutable.update { it.copy(error = "The Images native library could not load.") } }
            finally { mutable.update { it.copy(busy = it.askHolding || queuedWork.get() > 0) }; done?.invoke() }
        }
    }
    private fun bitmap(output: PhotoCraftSession.Output): Bitmap {
        // Convert one row at a time: a 24-MP preview must not allocate a second
        // 96-MiB Java array beside the native RGBA output and the Bitmap.
        val image = Bitmap.createBitmap(output.width,output.height,Bitmap.Config.ARGB_8888)
        try {
            val row = IntArray(output.width)
            for (y in 0 until output.height) {
                for (x in row.indices) {
                    val j = (y * output.width + x) * 4
                    row[x] = ((output.bytes[j + 3].toInt() and 255) shl 24) or
                        ((output.bytes[j].toInt() and 255) shl 16) or
                        ((output.bytes[j + 1].toInt() and 255) shl 8) or (output.bytes[j + 2].toInt() and 255)
                }
                image.setPixels(row,0,output.width,0,y,output.width,1)
            }
            return image
        } catch (error: Throwable) { image.recycle(); throw error }
    }
    private fun refresh() {
        val projects = store.list()
        mutable.update { it.copy(projects = projects) }
        // Bounded recent thumbnails. Each temporary native session is destroyed before the next.
        val thumbs = mutableMapOf<UUID, Bitmap>()
        projects.take(12).forEach { project ->
            runCatching {
                PhotoCraftSession(store.read(project.id), true).use { native ->
                    val full = bitmap(native.projectPreview())
                    val scale = minOf(1f, 128f / maxOf(full.width, full.height))
                    thumbs[project.id] = Bitmap.createScaledBitmap(full, (full.width * scale).toInt().coerceAtLeast(1), (full.height * scale).toInt().coerceAtLeast(1), true)
                }
            }
        }
        mutable.update { it.copy(thumbnails = thumbs) }
    }
    private fun publish(project: ImageProject, native: PhotoCraftSession, saved: Boolean) {
        val preview = native.preview()
        val identity = ImageIdentity(project.id, preview.session, preview.revision)
        val image = bitmap(preview)
        val document = JSONObject(native.inspect().bytes.toString(Charsets.UTF_8))
        val catalog = JSONArray(native.commands().bytes.toString(Charsets.UTF_8))
        // A new revision we didn't open a transform for (our own edits commit or drop it before they run, so this one came
        // from Senko or undo): the pending box no longer matches the pixels, and a staged frame was drawn from the old ones.
        val changed = mutable.value.snapshot?.identity != identity
        val otherCanvas = otherCanvas(mutable.value, project.id, document.optLong("canvasId"))
        val layerIds = ImagesLayerTree.rows(document, emptySet()).mapTo(HashSet()) { it.id }
        val canUndo = document.optBoolean("canUndo"); val canRedo = document.optBoolean("canRedo")
        // Sampled only when the rest of the rule holds (a 256-pixel read).
        val blank = ImagesBlankRule.isBlank(layerIds.size, canUndo, canRedo, uniform = layerIds.size == 1 && !canUndo && !canRedo && uniform(image))
        canvasShown(otherCanvas)
        // Another canvas's layer ids are other layers: nothing cached or collapsed applies.
        if (otherCanvas) { thumbnails.reset(); adjustTiles.reset(); closeCommand() }
        // Deleted or merged layers drop out of the thumbnail cache.
        else thumbnails.retain(layerIds)
        // A rename whose layer went away (undo, a Senko edit, another canvas) has nothing left to name.
        if (layerRename.reconcile(layerIds, otherCanvas)) textEditing = false
        mutable.update {
            val canvasChanged = otherCanvas(it, project.id, document.optLong("canvasId"))
            it.copy(project = project, identity = identity, snapshot = ImageSnapshot(identity, image),
            pending = if (changed) null else it.pending,
            // Crop's frame belongs to the canvas it was drawn on: a revision from elsewhere (Senko, undo, our own ✓) or a new
            // project resets it to the whole new canvas.
            crop = if (it.inspector != ImagesTools.Inspector.CROP) null
                else if (changed || it.crop == null) ImagesCrop.fresh(image.width, image.height) else it.crop,
            moveHandlesHidden = if (canvasChanged) false else it.moveHandlesHidden,
            saved = if (saved) ImageSaveReceipt(identity) else it.saved,
            document = document, undo = if (canUndo) 1 else 0, redo = if (canRedo) 1 else 0, blank = blank,
            commands = (0 until catalog.length()).map { catalog.getJSONObject(it) },
            pathName = if (canvasChanged) "work" else it.pathName,
            collapsedLayers = if (canvasChanged) emptySet() else it.collapsedLayers,
            pathAnchor = if (canvasChanged) null else it.pathAnchor,
            transformKey = if (canvasChanged) "" else it.transformKey) }
        if (changed) staged.cancel()
        // Adjust's pending values on the new revision: kept and re-staged, committed on top, or dropped.
        if (changed) adjustRevisionMoved(otherCanvas)
        dropAskLeftChannel(project, native, document)
    }
    fun import(uri: Uri) = work { importNow(uri) }
    private fun importNow(uri: Uri) {
        require(session == null) { "Close the current image before importing another." }
        val image = readImage(uri)
        val bytes = image.second
        var native: PhotoCraftSession? = null
        try {
            val pickedName = image.first
            val imported = PhotoCraftSession.importFile(bytes, pickedName ?: "image.png")
            native = imported
            val picked = runCatching { ImagesStore.title(pickedName?.substringBeforeLast('.') ?: "Imported image") }.getOrDefault("Imported image")
            // Two rows with one name tell nothing apart: a second "Imported photo" is "Imported photo 2".
            val name = ImagesStore.uniqueTitle(picked, runCatching { store.list().map { it.title } }.getOrDefault(emptyList()))
            val savedBytes = imported.saveNative().bytes
            val project = store.create(savedBytes, name)
            publish(project, imported, true)
            session = imported
            diskFingerprint = ImagesStore.fingerprint(savedBytes)
        } catch (e: Exception) { native?.close(); throw e }
    }

    /** Files and chat previews reuse canonical projects; attachments import as owned copies. */
    fun openProjectFile(file: File): CompletableFuture<Unit> = submit {
        mutable.update { it.copy(busy = true, error = null) }
        try {
            val source = file.canonicalFile
            require(source.extension.equals("pcraft",true)) { "Choose an editable PhotoCraft project." }
            val root = File(application.filesDir.canonicalFile,"senko-global/shared/Images")
            val id = runCatching { UUID.fromString(source.nameWithoutExtension) }.getOrNull()
            if (source.parentFile == root && id != null && source.name == "$id.pcraft") {
                openForAgent(id)
            } else {
                val uri = androidx.core.content.FileProvider.getUriForFile(application,"${application.packageName}.fileprovider",source)
                importNow(uri)
            }
        } finally { mutable.update { it.copy(busy = it.askHolding) } }
    }
    private fun readImage(uri: Uri): Pair<String, ByteArray> {
        val resolver = application.contentResolver
        val bytes = resolver.openInputStream(uri)?.use(ImagesStore::readBounded)
            ?: throw IllegalArgumentException("The selected image could not be read.")
        val suppliedName = runCatching {
            resolver.query(uri, arrayOf(android.provider.OpenableColumns.DISPLAY_NAME), null, null, null)?.use {
                if (it.moveToFirst()) it.getString(0) else null
            }
        }.getOrNull()
        val extension = when (resolver.getType(uri)) {
            "image/jpeg" -> "jpg"; "image/webp" -> "webp"; "image/heic", "image/heif" -> "heic"; else -> "png"
        }
        // Photos can expose a numeric media ID instead of DISPLAY_NAME.
        val name = suppliedName?.takeUnless { it.isBlank() || it.substringBeforeLast('.').all(Char::isDigit) }
            ?.let { if ('.' in it) it else "$it.$extension" } ?: "Imported photo.$extension"
        val type = resolver.getType(uri)
        val suffix = name.substringAfterLast('.', "").lowercase()
        val heic = type in setOf("image/heic", "image/heif") || suffix in setOf("heic", "heif")
        val jpeg = type == "image/jpeg" || suffix in setOf("jpg", "jpeg")
        // Only flat photo formats are resampled; layered and RAW files keep their bytes.
        if (!heic && !jpeg && type !in setOf("image/png", "image/webp") && suffix !in setOf("png", "webp")) return name to bytes
        val bounds = android.graphics.BitmapFactory.Options().apply { inJustDecodeBounds = true }
        android.graphics.BitmapFactory.decodeByteArray(bytes,0,bytes.size,bounds)
        val fitted = if (bounds.outWidth > 0 && bounds.outHeight > 0) ImagesImportBudget.fitted(bounds.outWidth, bounds.outHeight) else null
        // Camera photos often sit just above the budget (e.g. 6048×4046), so scale them
        // down to fit instead of refusing them. HEIC is always re-encoded for the engine.
        if (!heic && fitted == null) return name to bytes
        val bitmap = if (android.os.Build.VERSION.SDK_INT >= 28) {
            android.graphics.ImageDecoder.decodeBitmap(android.graphics.ImageDecoder.createSource(java.nio.ByteBuffer.wrap(bytes))) { decoder, info, _ ->
                decoder.allocator = android.graphics.ImageDecoder.ALLOCATOR_SOFTWARE
                // info.size already reflects EXIF orientation.
                ImagesImportBudget.fitted(info.size.width, info.size.height)?.let { (w, h) -> decoder.setTargetSize(w, h) }
            }
        } else if (heic) {
            throw IllegalArgumentException("Export this HEIC photo as JPEG or PNG to import it on this device.")
        } else decodeScaledLegacy(bytes, checkNotNull(fitted))
        try {
            val output = java.io.ByteArrayOutputStream()
            val format = if (jpeg) Bitmap.CompressFormat.JPEG else Bitmap.CompressFormat.PNG
            require(bitmap.compress(format, if (jpeg) 95 else 100, output)) { "This photo could not be imported." }
            require(output.size() <= 128 * 1024 * 1024) { "This photo is too large to import." }
            return name.substringBeforeLast('.') + (if (jpeg) ".jpg" else ".png") to output.toByteArray()
        } finally { bitmap.recycle() }
    }
    /** API 26–27: subsample, scale to [size], then apply EXIF orientation by hand. */
    private fun decodeScaledLegacy(bytes: ByteArray, size: Pair<Int, Int>): Bitmap {
        val (width, height) = size
        val options = android.graphics.BitmapFactory.Options()
        android.graphics.BitmapFactory.decodeByteArray(bytes,0,bytes.size,options.apply { inJustDecodeBounds = true })
        options.inJustDecodeBounds = false
        while (options.outWidth / (options.inSampleSize * 2) >= width && options.outHeight / (options.inSampleSize * 2) >= height) {
            options.inSampleSize = maxOf(1, options.inSampleSize) * 2
        }
        val sampled = android.graphics.BitmapFactory.decodeByteArray(bytes,0,bytes.size,options)
            ?: throw IllegalArgumentException("This photo could not be decoded.")
        val orientation = androidx.exifinterface.media.ExifInterface(java.io.ByteArrayInputStream(bytes))
            .getAttributeInt(androidx.exifinterface.media.ExifInterface.TAG_ORIENTATION, androidx.exifinterface.media.ExifInterface.ORIENTATION_NORMAL)
        val matrix = android.graphics.Matrix().apply {
            postScale(width.toFloat() / sampled.width, height.toFloat() / sampled.height)
            when (orientation) {
                androidx.exifinterface.media.ExifInterface.ORIENTATION_ROTATE_90 -> postRotate(90f)
                androidx.exifinterface.media.ExifInterface.ORIENTATION_ROTATE_180 -> postRotate(180f)
                androidx.exifinterface.media.ExifInterface.ORIENTATION_ROTATE_270 -> postRotate(270f)
                androidx.exifinterface.media.ExifInterface.ORIENTATION_FLIP_HORIZONTAL -> postScale(-1f, 1f)
                androidx.exifinterface.media.ExifInterface.ORIENTATION_FLIP_VERTICAL -> postScale(1f, -1f)
                androidx.exifinterface.media.ExifInterface.ORIENTATION_TRANSPOSE -> { postRotate(90f); postScale(-1f, 1f) }
                androidx.exifinterface.media.ExifInterface.ORIENTATION_TRANSVERSE -> { postRotate(270f); postScale(-1f, 1f) }
            }
        }
        val scaled = Bitmap.createBitmap(sampled, 0, 0, sampled.width, sampled.height, matrix, true)
        if (scaled !== sampled) sampled.recycle()
        return scaled
    }
    fun addImage(uri: Uri) = work {
        val current = mutable.value
        val expected = checkNotNull(current.identity)
        val native = checkNotNull(session)
        val (name, bytes) = readImage(uri)
        commitPendingNow()
        // Adjust's pending values land first, on the layer they were set for.
        commitAdjustNow()
        native.place(bytes,name,checkNotNull(mutable.value.identity).revision)
        closeCommand()
        mutable.update { it.copy(inspector = ImagesTools.Inspector.LAYERS, updatedBySenko = false) }
        publish(checkNotNull(current.project),native,false)
        saveNow()
    }
    fun create(name: String, width: Int, height: Int, background: String = "transparent") = work {
        require(session == null)
        val native = PhotoCraftSession.create(JSONObject().put("name", ImagesStore.title(name)).put("width", width).put("height", height).put("background", background).toString())
        try {
            val savedBytes = native.saveNative().bytes
            val project = store.create(savedBytes, name)
            publish(project, native, true)
            session = native; diskFingerprint = ImagesStore.fingerprint(savedBytes)
        } catch (e: Exception) { native.close(); throw e }
        startBrush()
    }
    fun run(id: String, params: JSONObject = JSONObject(), draft: ImageIdentity? = null, refreshPath:Boolean = false, selectPathAfter:String? = null, done: ((ImageIdentity?) -> Unit)? = null) = work(done) {
        // Any other edit lands on the transformed pixels: Move's open transform commits first.
        runNow(id, params, commitFirst(draft))
        if(refreshPath)mutable.update {it.copy(pathGeneration=it.pathGeneration+1)}
        if(selectPathAfter!=null)mutable.update {it.copy(pathName=selectPathAfter,pathAnchor=null)}
    }
    /** One engine edit on the worker: refused as stale when [draft] is not the current identity; published and saved. */
    private fun runNow(id: String, params: JSONObject, draft: ImageIdentity?) {
        val current = mutable.value
        val expected = checkNotNull(current.identity)
        require(draft == null || draft == expected) { STALE }
        val native = checkNotNull(session)
        val result = native.run(JSONObject().put("id", id).put("params", params).toString(), expected.revision)
        mutable.update { it.copy(identity = expected.copy(revision = result.revision), updatedBySenko = false) }
        publish(checkNotNull(current.project), native, false)
        saveNow()
    }
    fun stroke(points: List<Pair<Float, Float>>, size: Float, color: String, erase: Boolean, draft: ImageIdentity? = null, done: ((ImageIdentity?) -> Unit)? = null) {
        val array = JSONArray()
        points.forEach { array.put(JSONArray().put(it.first.toDouble()).put(it.second.toDouble())) }
        val params = JSONObject().put("points", array).put("size", size.toDouble()).put("color", color).put("erase", erase)
            .put("hardness",brushHardness.toDouble()).put("opacity",brushOpacity.toDouble()).put("flow",brushFlow.toDouble())
            .put("spacing",brushSpacing.toDouble()).put("smoothing",brushSmoothing.toDouble()).put("mode",brushBlend)
        // A photo that was added, text, a shape and a group hold no pixels to paint: the stroke gets a layer of its own
        // above, as one step. The eraser has nothing to bring or to erase there, and says which layer it wants.
        val document = mutable.value.document
        val active = com.usesenko.app.images.ui.activeLayerJson(document)
        val editsChannel = ImagesPaintRules.editsChannel(document?.optBoolean("quickMask") == true,
            document?.optJSONObject("channels")?.optJSONObject("target")?.optString("kind"))
        if (ImagesPaintRules.needsOwnLayer(active?.optString("kind")?.takeIf { it.isNotEmpty() }, active?.optBoolean("hasMask") == true, editsChannel)) {
            if (erase) {
                error(runCatching { com.usesenko.app.i18n.LocaleWrap.localized(application).getString(com.usesenko.app.R.string.images_erase_needs_pixels) }
                    .getOrDefault("Select a pixel layer to erase."))
                done?.invoke(null)
                return
            }
            work(done) {
                commitStepsNow(ImagesPaintRules.HISTORY_LABEL, listOf(JSONObject().put("id", "layer.new.layer").put("params", JSONObject()),
                    JSONObject().put("id", "paint.stroke").put("params", params)), commitFirst(draft))
            }
            return
        }
        run("paint.stroke", params, draft = draft, done = done)
    }
    /** [steps] as one History step named [label] on the worker: refused as stale when [draft] is not the current identity; published and saved. */
    private fun commitStepsNow(label: String, steps: List<JSONObject>, draft: ImageIdentity?) {
        val current = mutable.value
        val expected = checkNotNull(current.identity)
        require(draft == null || draft == expected) { STALE }
        val native = checkNotNull(session)
        val output = native.commitSteps(label, ImagesAdjustRules.stepsJson(steps).toByteArray(Charsets.UTF_8), expected.revision)
        val revision = runCatching { JSONObject(output.bytes.toString(Charsets.UTF_8)).getLong("revision") }.getOrDefault(output.revision)
        mutable.update { it.copy(identity = expected.copy(revision = revision), updatedBySenko = false) }
        publish(checkNotNull(current.project), native, false)
        saveNow()
    }
    fun select(start: Pair<Float,Float>, end: Pair<Float,Float>, draft: ImageIdentity? = null, done: ((ImageIdentity?) -> Unit)? = null) = run("select.rect", JSONObject()
        .put("x", minOf(start.first, end.first).toInt()).put("y", minOf(start.second, end.second).toInt())
        .put("width", kotlin.math.abs(start.first-end.first).toInt().coerceAtLeast(1)).put("height", kotlin.math.abs(start.second-end.second).toInt().coerceAtLeast(1))
        .put("mode", selectMode).put("ellipse", selectEllipse),draft = draft, done = done)
    /**
     * The colour under ([x], [y]) in document pixels: the 3×3 average of every layer, as the eyedropper picks it. Null
     * while other work runs or when the engine refuses. A read: the engine answers without a new revision, so the image,
     * open drafts (Text's) and the saved state stay as they are and nothing autosaves. With a floating piece up the
     * engine drops it first, a normal edit with a new revision: then the refreshed image is published and saved as for
     * any edit. iOS twin: ImagesEditorModel.sampleColor + ImagesCoordinator.read.
     */
    suspend fun sampleColor(x: Float, y: Float): androidx.compose.ui.graphics.Color? {
        if (mutable.value.busy) return null
        mutable.update { it.copy(busy = true, error = null) }
        // busy is cleared by the caller's finally, so a caller cancelled before (or during) dispatch can't leave it
        // stuck; NonCancellable lets an accepted engine call finish (and publish) before busy clears.
        try {
            return withContext(workerContext + kotlinx.coroutines.NonCancellable) { sampleNow(x, y) }
        } finally { mutable.update { it.copy(busy = false) } }
    }
    private fun sampleNow(x: Float, y: Float): androidx.compose.ui.graphics.Color? {
        val current = mutable.value
        val project = current.project
        val native = session
        try {
            val expected = checkNotNull(current.identity)
            checkNotNull(native)
            val params = JSONObject().put("x", x.toDouble()).put("y", y.toDouble()).put("size", 3).put("sampleLayer", "all")
            val output = native.run(JSONObject().put("id", "document.sampleColor").put("params", params).toString(), expected.revision)
            if (output.revision != expected.revision) {
                // A floating piece was dropped first: that edit is published and saved as usual.
                mutable.update { it.copy(identity = expected.copy(revision = output.revision), updatedBySenko = false) }
                publish(checkNotNull(project), native, false)
                saveNow()
            }
            val rgba = JSONArray(output.bytes.toString(Charsets.UTF_8))
            if (rgba.length() != 4) return null
            fun part(i: Int) = rgba.getDouble(i).toFloat().coerceIn(0f, 1f)
            return androidx.compose.ui.graphics.Color(part(0), part(1), part(2), part(3))
        } catch (e: Exception) {
            mutable.update { it.copy(error = (e.message ?: "Images could not complete this action.").take(240)) }
            // As iOS refreshes after a failed read: show what the engine now holds.
            if (project != null && native != null) runCatching { publish(project, native, false) }
            return null
        }
    }
    /** The eyedropper's tap: disarms it, samples ([x], [y]) and hands the colour to the armed row. */
    suspend fun pickSample(x: Float, y: Float) {
        val target = sampling ?: return
        sampling = null
        val color = sampleColor(x, y) ?: return
        withContext(kotlinx.coroutines.Dispatchers.Main.immediate) { target.onColor(color) }
    }
    /** Agent calls queue on the same worker; stale revisions are checked when the call executes. */
    fun <T> submit(block: () -> T): CompletableFuture<T> {
        val result = CompletableFuture<T>()
        worker.execute {
            try { result.complete(block()) } catch (e: Throwable) { result.completeExceptionally(e) }
        }
        return result
    }
    fun projectsForAgent(): List<ImageProject> = store.list()
    fun versionForAgent(id: UUID): String = if (mutable.value.project?.id == id) {
        val identity = checkNotNull(mutable.value.identity)
        "live:$incarnation:${identity.session}:${identity.revision}"
    } else "file:${ImagesStore.fingerprint(store.read(id))}"
    private fun loadedVersion(id: UUID, fingerprint: String): String =
        if (mutable.value.project?.id == id) versionForAgent(id) else "file:$fingerprint"
    fun inspectForAgent(id: UUID, contents: String? = null): JSONObject = withLoadedProject(id) { native, fingerprint ->
        val output = if (contents == null) native.inspect() else native.inspectContents(contents)
        agentDocument(JSONObject(output.bytes.toString(Charsets.UTF_8))).put("version",loadedVersion(id,fingerprint))
    }
    fun commandsForAgent(id: UUID): JSONArray = withProject(id) { JSONArray(it.commands().bytes.toString(Charsets.UTF_8)) }
    private fun <T> withLoadedProject(id: UUID, block: (PhotoCraftSession, String) -> T): T {
        if (mutable.value.project?.id == id) return block(checkNotNull(session),checkNotNull(diskFingerprint))
        val bytes = store.read(id)
        return PhotoCraftSession(bytes, true).use { block(it,ImagesStore.fingerprint(bytes)) }
    }
    private fun <T> withProject(id: UUID, block: (PhotoCraftSession) -> T): T = withLoadedProject(id) { native, _ -> block(native) }
    fun createForAgent(name: String, width: Int, height: Int): Pair<ImageProject,Long> =
        PhotoCraftSession.create(JSONObject().put("name",name).put("width",width).put("height",height).toString()).use {
            store.create(it.saveNative().bytes, name) to it.inspect().revision
        }
    fun importForAgent(name: String, bytes: ByteArray): Pair<ImageProject,Long> = PhotoCraftSession.importFile(bytes,name).use {
        store.create(it.saveNative().bytes, name.substringBeforeLast('.')) to it.inspect().revision
    }
    fun editForAgent(id: UUID, revision: Long, ops: String, version: String? = null): Pair<ImageProject,Long> {
        return withLoadedProject(id) { native, fingerprint ->
            require(version == null || version == loadedVersion(id,fingerprint)) { "stale_revision: inspect again before editing." }
            val before = native.inspect()
            require(before.revision == revision) { "stale_revision: inspect again before editing." }
            val project = store.list().first { it.id == id }
            val prepared = native.prepareEdit(ops,revision)
            val output = try {
                store.save(ImageIdentity(id,prepared.session,revision),prepared.bytes,fingerprint)
                native.commitEdit(revision)
            } finally { native.cancelEdit() }
            if (mutable.value.project?.id == id) {
                diskFingerprint = ImagesStore.fingerprint(prepared.bytes)
                publish(project,native,true)
                mutable.update { it.agentWrote() }
            }
            project to output.revision
        }
    }
    fun placeForAgent(id: UUID, revision: Long, name: String, bytes: ByteArray, version: String? = null): Pair<ImageProject,Long> {
        return withLoadedProject(id) { native, fingerprint ->
            require(version == null || version == loadedVersion(id,fingerprint)) { "stale_revision: inspect again before editing." }
            require(native.inspect().revision == revision) { "stale_revision: inspect again before editing." }
            val project = store.list().first { it.id == id }
            val prepared = native.preparePlace(bytes,name,revision)
            val output = try {
                store.save(ImageIdentity(id,prepared.session,revision),prepared.bytes,fingerprint)
                native.commitEdit(revision)
            } finally { native.cancelEdit() }
            if (mutable.value.project?.id == id) {
                diskFingerprint = ImagesStore.fingerprint(prepared.bytes)
                publish(project,native,true)
                mutable.update { it.agentWrote() }
            }
            project to output.revision
        }
    }
    fun exportForAgent(id: UUID, format: String): Pair<ByteArray,JSONObject> = withProject(id) { native ->
        val output = native.export(format)
        val prefix = java.nio.ByteBuffer.wrap(output.bytes,0,4).order(java.nio.ByteOrder.LITTLE_ENDIAN).int
        require(prefix >= 0 && prefix <= output.bytes.size-4)
        output.bytes.copyOfRange(4+prefix,output.bytes.size) to JSONObject(output.bytes.copyOfRange(4,4+prefix).toString(Charsets.UTF_8))
    }
    fun openForAgent(id: UUID) {
        require(mutable.value.project == null || mutable.value.project?.id == id) { "busy: another image is open." }
        if (mutable.value.project == null) {
            val project = store.list().first { it.id == id }
            val bytes = store.read(id)
            val native = PhotoCraftSession(bytes,true)
            try { publish(project,native,true); diskFingerprint = ImagesStore.fingerprint(bytes); session = native } catch (e: Exception) { native.close(); throw e }
        }
    }
    /**
     * A chat-list row (ImagesActivity's project extra): image [id] opens, found by its project id so a rename keeps working.
     * Another image open first closes as Done does (Ask's panel with it). With [ask] the panel opens at half once the image
     * has ([askWhenOpened]); a failed open clears that request, so a later manual open never pops the panel. Main thread.
     */
    fun openID(id: UUID, ask: Boolean = false) {
        askWhenOpened = if (ask) id else null
        val current = mutable.value.project
        if (current?.id == id) { openingID = false; return }
        openingID = true
        if (current != null) {
            close {
                // Only once the image really closed: a close dropped while other work runs (the chat's senko-images
                // mid-edit on it) leaves it open, and trying again would loop. The request is cleared instead.
                if (mutable.value.project == null) openID(id, ask)
                else { openingID = false; if (askWhenOpened == id) askWhenOpened = null }
            }
            return
        }
        // Queued, never dropped: the model's first listing (or the closing image's save) may still be running.
        queue({ askScope.launch { openingID = false; if (mutable.value.project?.id != id && askWhenOpened == id) askWhenOpened = null } }) {
            // Something else opened an image meanwhile: that one stays.
            if (session != null) return@queue
            // The catalog checked the file first; a race with a delete reads as the store's own missing-file error.
            val project = store.list().firstOrNull { it.id == id } ?: ImageProject(id, "", 0)
            val bytes = store.read(project.id)
            val native = PhotoCraftSession(bytes, true)
            try { publish(project, native, true); diskFingerprint = ImagesStore.fingerprint(bytes); session = native }
            catch (e: Exception) { native.close(); throw e }
        }
    }
    fun open(project: ImageProject) = work {
        require(session == null)
        val bytes = store.read(project.id)
        val native = PhotoCraftSession(bytes, true)
        try { publish(project, native, true); diskFingerprint = ImagesStore.fingerprint(bytes); session = native }
        catch (e: Exception) { native.close(); throw e }
        startBrush()
    }
    /** The brush starts at a size that shows on this image. */
    private fun startBrush() {
        val image = mutable.value.snapshot?.bitmap ?: return
        brushSize = ImagesStartSizes.brushSize(image.width, image.height)
    }
    fun apply(json: String, expected: ImageIdentity? = mutable.value.identity) {
        // Undo and Redo drop an open free transform: Undo steps back out of it, not past it.
        val op = runCatching { JSONObject(json).optString("op") }.getOrDefault("")
        // Undo and Redo drop a layer name being typed: applied after them it would be a new step that wipes the redo.
        if (op == "undo" || op == "redo") endLayerRename(commit = false)
        if (mutable.value.pending != null && (op == "undo" || op == "redo")) {
            cancelPending()
            if (op == "undo") return
        }
        // Undo and Redo drop an unapplied crop frame: Undo steps back out of it, not past it.
        if ((op == "undo" || op == "redo") && mutable.value.cropDirty()) {
            cancelCrop()
            if (op == "undo") return
        }
        if (op == "undo" || op == "redo") {
            // An Adjust commit started but not landed: Undo and Redo wait for it and then act on it (never the step under
            // it); behind a failed one they are dropped (work()).
            if (adjustCommits.get() > 0) { work { applyNow(json, mutable.value.identity) }; return }
            // Undo with Adjust's values pending clears them (Reset; History untouched); Redo waits until none are pending.
            if (mutable.value.adjust.isPending) { if (op == "undo") undoAdjust(); return }
        }
        work { applyNow(json, expected) }
    }
    /**
     * A History row's tap: the document as it was after step [index] (an undo or redo of several steps, as one revision).
     * What Undo drops goes first: Crop's unapplied frame, Move's pending transform, a command form's live preview and an
     * armed eyedropper. The current row (or one out of range) runs nothing, as does a jump while other work is in flight:
     * the engine would bump the revision for the first, and the second must not lose a draft it then cannot replace.
     * [done] gets the identity the jump left, null when it ran nothing or failed. iOS twin: ImagesEditorModel.jumpHistory.
     */
    fun jumpHistory(index: Int, done: ((ImageIdentity?) -> Unit)? = null) {
        val state = mutable.value
        val document = state.document
        val steps = document?.optJSONArray("history")?.length() ?: 0
        val redo = document?.optJSONArray("redoHistory")?.length() ?: 0
        if (state.busy || state.identity == null || index == steps - 1 || index !in 0 until steps + redo) { done?.invoke(null); return }
        // Adjust's values pending (or landing): a History jump waits, as Redo does.
        if (state.adjust.isPending || adjustCommits.get() > 0) { done?.invoke(null); return }
        // So does one with a command's settings open: it would leave them behind.
        if (commandSettings != null) { done?.invoke(null); return }
        // A name being typed is dropped, as Undo drops it: applied after the jump it would wipe the redo steps.
        endLayerRename(commit = false)
        if (state.cropDirty()) cancelCrop()
        if (state.pending != null) cancelPending()
        cancelCommandPreview()
        sampling = null
        run(HISTORY_JUMP, JSONObject().put("index", index), draft = state.identity, done = done)
    }
    private fun applyNow(json: String, draft: ImageIdentity?) {
        val expected = commitFirst(draft)
        val current = mutable.value
        require(expected != null && current.identity == expected) { "The project changed. Try again." }
        val native = checkNotNull(session)
        val result = native.apply(json, expected.revision)
        // Update identity even if subsequent rendering fails, so edits can still be saved/retried.
        mutable.update { it.copy(identity = expected.copy(session = result.session, revision = result.revision), updatedBySenko = false) }
        publish(checkNotNull(current.project), native, false)
        saveNow()
    }
    private fun saveNow() {
        try {
            val identity = checkNotNull(mutable.value.identity)
            val output = checkNotNull(session).saveNative()
            check(output.session == identity.session && output.revision == identity.revision)
            val receipt = store.save(identity, output.bytes,checkNotNull(diskFingerprint))
            diskFingerprint = ImagesStore.fingerprint(output.bytes)
            mutable.update { if (it.identity == receipt.identity) it.copy(saved = receipt, saveFailed = false) else it.copy(saveFailed = false) }
        } catch (e: Exception) { mutable.update { it.copy(saveFailed = true) }; throw e }
    }
    fun save() = work { commitPendingNow(); saveNow() }
    fun library(done: (() -> Unit)? = null) = work({ done?.invoke() }) {
        if (session != null) {
            // Done keeps an open transform and Adjust's pending values.
            commitPendingNow()
            commitAdjustNow()
            staged.cancel()
            if (mutable.value.dirty) saveNow()
            session?.close(); session = null; diskFingerprint = null
            mutable.update { ImagesState(busy = true, export = it.export, exportKind = it.exportKind, exportPending = it.exportPending) }
        }
        // Nothing of this image's rename reaches the next one.
        layerRename.cancel(); textEditing = false
        closeCommand()
        refresh()
    }
    fun rename(project: ImageProject, name: String) = work {
        store.rename(project.id, name)
        refresh()
    }
    /** Renames the open image; the title is trimmed and an empty one is rejected. [done]: as [work]'s, null when it was refused. */
    fun rename(title: String, done: ((ImageIdentity?) -> Unit)? = null) {
        val clean = com.usesenko.app.images.ui.ImagesChrome.validTitle(title) ?: run { error("Enter a name for this image."); done?.invoke(null); return }
        work(done) {
            val project = checkNotNull(mutable.value.project)
            store.rename(project.id, clean)
            mutable.update { if (it.project?.id == project.id) it.copy(project = it.project.copy(title = ImagesStore.title(clean))) else it }
        }
    }

    // The Project menu (docs/design/senko-style.md, "Studio app shell").

    /**
     * Runs a command that needs the open image once the work running now is done (bounded); [otherwise] when the image closes
     * or Ask Senko takes it first, or the work outlasts the wait, which is then said. Main thread.
     */
    fun whenAvailable(otherwise: () -> Unit = {}, command: () -> Unit) {
        val project = mutable.value.project?.id
        fun open() = project != null && mutable.value.project?.id == project && !askClosing
        if (!open() || askHolding) return otherwise()
        if (!mutable.value.busy) return command()
        askScope.launch {
            kotlinx.coroutines.withTimeoutOrNull(10_000) { while (mutable.value.busy && !askHolding) kotlinx.coroutines.delay(30) }
            if (!open() || askHolding) otherwise()
            else if (!mutable.value.busy) command()
            else { error(stillWorking()); otherwise() }
        }
    }

    /** Counts the names that couldn't be given, so the Project menu's field goes back to the image's own. */
    var renamesRefused by mutableIntStateOf(0)
        private set

    /** A new name from the Project menu; why it was refused is in [ImagesState.error]. */
    fun renameFromMenu(name: String) = whenAvailable({ renamesRefused++ }) {
        rename(name) { renamed -> if (renamed == null) askScope.launch { renamesRefused++ } }
    }

    /** The name of the copy [duplicateOpen] made, until the screen has said so. */
    var copied by mutableStateOf<String?>(null)

    /** Copy: the image as it is now, saved and duplicated as "‹title› copy". The original stays open. */
    fun duplicateOpen() {
        var title: String? = null
        work({ if (it != null) askScope.launch { copied = title } }) {
            commitPendingNow()
            commitAdjustNow()
            if (mutable.value.dirty) saveNow()
            val project = checkNotNull(mutable.value.project)
            val name = project.title.take(80 - COPY_SUFFIX.length).trimEnd() + COPY_SUFFIX
            title = store.create(store.read(project.id), ImagesStore.uniqueTitle(name, store.list().map { it.title })).title
        }
    }

    /** The image file's size in bytes, for the menu's Info. */
    internal suspend fun fileSize(project: UUID): Long? = withContext(workerContext) { runCatching { store.size(project) }.getOrNull() }

    /**
     * Deletes the open image and returns to the library. Ask's card goes with it (a request can't be running: the confirm
     * needs an idle editor, and Ask holds it busy).
     */
    fun delete() {
        if (!mutable.value.busy) dropAsk()
        deleteOpen()
    }
    private fun deleteOpen() = work {
        val project = checkNotNull(mutable.value.project)
        // Delete first: if it throws, the open image and its session stay intact.
        store.delete(project.id)
        session?.close(); session = null; diskFingerprint = null
        mutable.update { ImagesState(busy = true, export = it.export, exportKind = it.exportKind, exportPending = it.exportPending) }
        layerRename.cancel(); textEditing = false
        closeCommand()
        refresh()
    }
    fun delete(project: ImageProject) = work { require(session == null); store.delete(project.id); refresh() }
    fun export(kind: ImagesExportKind = ImagesExportKind.SHARE, format: String = "png") = work {
        // Share exports what you see: an open transform and Adjust's pending values commit first.
        commitPendingNow()
        commitAdjustNow()
        val identity = checkNotNull(mutable.value.identity)
        require(format in setOf("png","jpg","webp","tiff","psd")) { "Choose a supported export format." }
        val output = checkNotNull(session).export(format)
        check(output.session == identity.session && output.revision == identity.revision)
        val prefix = java.nio.ByteBuffer.wrap(output.bytes,0,4).order(java.nio.ByteOrder.LITTLE_ENDIAN).int
        require(prefix >= 0 && prefix <= output.bytes.size-4)
        val metadata = JSONObject(output.bytes.copyOfRange(4,4+prefix).toString(Charsets.UTF_8))
        val warnings = metadata.getJSONArray("warnings")
        val encoded = output.bytes.copyOfRange(4+prefix,output.bytes.size)
        val root = File(application.cacheDir, "images-export")
        check(!java.nio.file.Files.isSymbolicLink(root.toPath()))
        check(root.isDirectory || root.mkdirs())
        // Share files live for one day so recipients can read after the chooser returns.
        root.listFiles().orEmpty().filter { it.lastModified() < System.currentTimeMillis() - 86_400_000 }.forEach { it.deleteRecursively() }
        // The file is named after the image, in a folder of its own so two exports never share a name.
        val folder = File(root, UUID.randomUUID().toString())
        check(folder.mkdirs())
        val file = File(folder, ImagesExportRules.fileName(mutable.value.project?.title, format))
        file.outputStream().use { it.write(encoded) }
        val uri = androidx.core.content.FileProvider.getUriForFile(application, "${application.packageName}.fileprovider", file)
        mutable.update { it.copy(export = uri, exportKind = kind, exportPending = true, exportFormat = format,
            exportWarnings = ImagesExportRules.notes((0 until warnings.length()).map { index -> warnings.getString(index) }, format)) }
    }
    fun exportTo(destination: Uri?) {
        if (destination == null) { exportHandled(); return }
        val source = mutable.value.export ?: return
        work {
            val resolver = application.contentResolver
            resolver.openInputStream(source).use { input ->
                requireNotNull(input) { "The image export could not be read." }
                resolver.openOutputStream(destination, "wt").use { output ->
                    requireNotNull(output) { "The selected destination could not be written." }
                    input.copyTo(output)
                }
            }
            exportHandled()
        }
    }
    fun dismissUpdate() { mutable.update { it.copy(updatedBySenko = false) } }
    fun exportPresented() { mutable.update { it.copy(exportPending = false) } }
    fun exportHandled() { mutable.update { it.copy(export = null, exportPending = false) } }
    fun error(message: String?) { mutable.update { it.copy(error = message?.take(240)) } }
    fun inspector(value: ImagesTools.Inspector) {
        val leaving = mutable.value.inspector
        // An open command is cancelled first; a tool opened anew starts its list at the top.
        closeCommand()
        commandToReveal = null
        // The eyedropper belongs to the panel that armed it; an open layer rename ends (commits) with another tool.
        if (value != leaving) { sampling = null; commitLayerRename(); adjustListOpen = false; commandSearch = "" }
        // Leaving Adjust (another tool, or closing it) keeps the work: its pending values commit as one step (or a Done
        // still in flight lands). The new panel then opens on the committed image, as after Move.
        if (leaving == ImagesTools.Inspector.ADJUST && value != ImagesTools.Inspector.ADJUST) commitAdjust {
            mutable.update { if (it.inspector == value) it.copy(inspectorVersion = it.identity) else it }
        }
        // Crop opens on the whole canvas; leaving it with an unapplied frame cancels (asks nothing).
        mutable.update { it.copy(inspector=value,inspectorVersion=it.identity,
            crop = if (value == ImagesTools.Inspector.CROP) it.cropCanvas()?.let { (w, h) -> ImagesCrop.fresh(w, h) } else null) }
        // Leaving Move commits its open transform; the new panel then opens on the committed image.
        if (value != ImagesTools.Inspector.MOVE && mutable.value.pending != null) queue {
            if (commitPendingNow() != null) mutable.update { if (it.inspector == value) it.copy(inspectorVersion = it.identity) else it }
        }
    }
    /** The frame back on the whole canvas, free aspect, 0° (✕, and after ✓). */
    fun cancelCrop() {
        mutable.update { s ->
            if (s.inspector != ImagesTools.Inspector.CROP) s else s.copy(crop = s.cropCanvas()?.let { (w, h) -> ImagesCrop.fresh(w, h) })
        }
    }
    /**
     * A crop drag ended uncommitted (a second finger landed): the frame goes back to [draft], what it was when the drag began.
     * Skipped when the image is no longer the one the drag began on ([identity]): the new revision already reset the frame.
     */
    fun restoreCrop(draft: ImagesCropDraft, identity: ImageIdentity?) {
        mutable.update { s -> if (s.inspector == ImagesTools.Inspector.CROP && s.crop != null && s.identity == identity) s.copy(crop = draft) else s }
    }
    /** A handle drag or move produced [rect]; [slide]: it was a move, so the frame keeps its size and slides back inside. */
    fun setCropRect(rect: ImagesRect, slide: Boolean = false) = updateCrop { d, w, h -> ImagesCrop.setRect(d, rect, w, h, slide) }
    fun setCropAngle(angle: Double) = updateCrop { d, w, h -> ImagesCrop.setAngle(d, angle, w, h) }
    fun setCropAspect(key: String) = updateCrop { d, w, h -> ImagesCrop.setAspect(d, key, w, h) }
    private fun updateCrop(change: (ImagesCropDraft, Int, Int) -> ImagesCropDraft) {
        mutable.update { s ->
            val draft = s.crop ?: return@update s
            val (w, h) = s.cropCanvas() ?: return@update s
            if (s.inspector != ImagesTools.Inspector.CROP) s else s.copy(crop = change(draft, w, h))
        }
    }
    /**
     * ✓: `image.crop` with the frame, deleting the pixels outside it, as one undo step. [draft] is the identity the frame was
     * drawn on; a newer revision refuses it. The published revision resets the frame to the new canvas; the aspect pick is
     * then put back, and the view fitted: the one that framed the old image (a pan toward a corner, a zoom) would leave the
     * result partly off the canvas.
     */
    fun applyCrop(draft: ImageIdentity?, done: ((ImageIdentity?) -> Unit)? = null) {
        val state = mutable.value
        val frame = state.crop?.let { d -> state.cropCanvas()?.let { (w, h) -> ImagesCrop.frame(d, w, h) } }
        if (frame == null || state.inspector != ImagesTools.Inspector.CROP) { done?.invoke(null); return }
        val picked = state.crop?.aspectKey ?: "free"
        work(done) {
            runNow("image.crop", JSONObject().put("x", frame.x).put("y", frame.y).put("width", frame.width).put("height", frame.height)
                .put("angle", frame.angle).put("deleteCroppedPixels", true), commitFirst(draft))
            mutable.update { s ->
                val canvas = s.cropCanvas()
                if (s.inspector != ImagesTools.Inspector.CROP || canvas == null) s else s.copy(crop = ImagesCrop.fresh(canvas.first, canvas.second, picked))
            }
            canvasZoom = 1f; canvasPanX = 0f; canvasPanY = 0f
        }
    }
    /** Resizes the canvas. `draft` is the identity the Image Size dialog was opened on; a newer revision rejects it. */
    fun resize(width: Int, height: Int, draft: ImageIdentity?) {
        runCatching { ImagesTools.resize(width.toString(), height.toString()) }.onSuccess {
            run("image.imageSize", JSONObject().put("width", width).put("height", height).put("resample", "lanczos"), draft = draft)
        }.onFailure { error(it.message) }
    }
    fun savePath(name:String,path:ImageVectorPath) {
        val clean=name.trim()
        if(clean.isEmpty()||clean.equals("work",true)||clean in listOf("Work Path","layer")) {error("Choose a saved path name other than Work Path or layer.");return}
        run("path.set",JSONObject().put("name",clean).put("path",JSONObject(path.geometry.toString())),draft=state.value.identity,selectPathAfter=clean)
    }
    fun pathName(name:String) {mutable.update {it.copy(pathName=name,pathAnchor=null)}}
    fun pathAnchor(hit:VectorHit?) {mutable.update {it.copy(pathAnchor=hit)}}

    // MARK: Move (iOS twin: the Move extension in ImagesVectorEditing.swift)

    /**
     * Auto-Select: makes the top-most visible layer with pixels at ([x], [y]) (document pixels) the active one, as a
     * Photoshop Move click; [then] gets whether it did. False (and the layer stays) on transparent pixels, outside every
     * layer, or on a locked layer or the locked Background. Asking is a read (`select:false`): no revision, nothing to save.
     */
    fun pick(x: Double, y: Double, then: ((Boolean) -> Unit)? = null) {
        var picked = false
        work({ then?.invoke(picked) }) { picked = pickNow(x, y) }
    }
    private fun pickNow(x: Double, y: Double): Boolean {
        commitPendingNow()
        // Auto-Select may select another layer: Adjust's values land on theirs first.
        commitAdjustNow()
        val current = mutable.value
        val expected = checkNotNull(current.identity)
        val native = checkNotNull(session)
        val params = JSONObject().put("x", x).put("y", y).put("target", "layer").put("select", false)
        val output = native.run(JSONObject().put("id", "layer.pickAt").put("params", params).toString(), expected.revision)
        if (output.revision != expected.revision) {
            // A floating piece was dropped first: that edit is published and saved as usual.
            mutable.update { it.copy(identity = expected.copy(revision = output.revision), updatedBySenko = false) }
            publish(checkNotNull(current.project), native, false)
            saveNow()
        }
        val answer = JSONObject(output.bytes.toString(Charsets.UTF_8))
        if (answer.isNull("layer")) return false
        val layer = answer.getLong("layer")
        if (mutable.value.layerBounds().firstOrNull { it.id == layer }?.pickable == false) return false
        mutable.update { it.copy(moveHandlesHidden = false) }
        if (mutable.value.document?.optLong("activeLayer") == layer) return true
        runNow("layer.select", JSONObject().put("layer", layer), null)
        mutable.update { it.copy(transformKey = "") }
        return true
    }
    /**
     * A Move tap at ([x], [y]) outside an open transform: commits it, then (with Auto-Select) picks the layer there; a tap on
     * no layer at all puts the handles away.
     */
    fun tapMove(x: Double, y: Double) = work {
        commitPendingNow()
        commitAdjustNow()
        if (!autoSelect) return@work
        if (!pickNow(x, y) && mutable.value.layerBounds().none { it.rect.contains(x, y) }) mutable.update { it.copy(moveHandlesHidden = true) }
    }
    /** A Move drag that began on another layer with Auto-Select: picks it at ([x], [y]), then moves it by ([dx], [dy]). */
    fun pickAndMove(x: Double, y: Double, dx: Double, dy: Double, draft: ImageIdentity?, done: ((ImageIdentity?) -> Unit)? = null) = work(done) {
        val mapped = adjustFirst(draft)
        require(mapped == null || mapped == mutable.value.identity) { STALE }
        if (!pickNow(x, y)) return@work
        val target = mutable.value.transformTarget() ?: return@work
        finishMoveNow(target, target.rect.offset(dx, dy), 0.0, null)
    }
    /**
     * A Move drag was released with [target]'s box at [rect]/[angle] ([draft]: the identity it began on; a newer one makes
     * it stale). A move alone, and any change to a Smart Object, type or shape layer, commits now as one undo step (a move
     * on whole pixels, so it never resamples); scaling or rotating resampled pixels opens (or updates) the pending
     * transform instead, for ✓ or ✕. A locked layer stays put: nothing is staged, pending or sent.
     */
    fun finishMove(target: ImageTransformTarget, rect: ImagesRect, angle: Double, draft: ImageIdentity?, done: ((ImageIdentity?) -> Unit)? = null) =
        work(done) { finishMoveNow(target, rect, angle, draft) }
    private fun finishMoveNow(target: ImageTransformTarget, rect: ImagesRect, angle: Double, draft: ImageIdentity?) {
        // A canvas edit lands on Adjust's pending values (a drag begun before they landed follows them: it was ours).
        val mapped = adjustFirst(draft)
        val state = mutable.value
        require(mapped == null || mapped == state.identity) { STALE }
        if (!state.canTransform()) { staged.cancel(); return }
        mutable.update { it.copy(moveHandlesHidden = false) }
        val open = state.pending
        if (open != null && open.target.key == target.key) {
            mutable.update { it.copy(pending = open.copy(rect = rect, angle = angle)) }
            previewMove(target, rect, angle, final = true)
            return
        }
        commitPendingNow()
        val original = target.rect
        val reshaped = kotlin.math.abs(rect.w - original.w) > 0.01 || kotlin.math.abs(rect.h - original.h) > 0.01 || kotlin.math.abs(angle % 360) > 1e-6
        if (reshaped && mutable.value.resamples(target)) {
            mutable.update { it.copy(pending = ImagesPendingTransform(target, rect, angle, original)) }
            previewMove(target, rect, angle, final = true)
            return
        }
        val landed = if (reshaped) rect else ImagesRect(Math.round(rect.x - original.x) + original.x, Math.round(rect.y - original.y) + original.y, original.w, original.h)
        val matrix = ImagesCanvasGeometry.matrix(original, landed, angle)
        if (isIdentity(matrix)) { staged.cancel(); return }
        runNow("edit.transform", target.target().put("matrix", JSONArray(matrix)), null)
        staged.cancel()
    }
    /** A staged render of [target] with its box at [rect]/[angle] (the canvas during a drag; [final] on release). */
    fun previewMove(target: ImageTransformTarget, rect: ImagesRect, angle: Double, final: Boolean) {
        val state = mutable.value
        if (!state.canTransform()) return
        val identity = state.identity ?: return
        val original = state.pending?.takeIf { it.target.key == target.key }?.original ?: target.rect
        val params = target.target().put("matrix", JSONArray(ImagesCanvasGeometry.matrix(original, rect, angle)))
        val pixels = state.snapshot?.bitmap?.let { it.width * it.height } ?: 0
        staged.request(JSONArray().put(JSONObject().put("id", "edit.transform").put("params", params)).toString(), identity.revision, pixels, final)
    }
    /** ✓ (and every exit that keeps the work: hardware Enter, a tap outside, leaving Move, going to the background). */
    fun commitPending() { if (mutable.value.pending != null) queue { commitPendingNow() } }
    /** ✕ (and Esc, Undo): the pending transform is dropped and the canvas shows the untouched pixels. */
    fun cancelPending() {
        if (mutable.value.pending == null) return
        mutable.update { it.copy(pending = null) }
        staged.cancel()
    }
    /**
     * On the worker: the open transform as one `edit.transform` from the original pixels. Returns the identity before and
     * after it, or null with none open. The staged frame stays up until the committed image is published.
     */
    private fun commitPendingNow(): Pair<ImageIdentity, ImageIdentity>? {
        val open = mutable.value.pending ?: return null
        val before = checkNotNull(mutable.value.identity)
        mutable.update { it.copy(pending = null) }
        try {
            if (!isIdentity(open.matrix)) runNow("edit.transform", open.target.target().put("matrix", JSONArray(open.matrix)), before)
        } finally { staged.cancel() }
        return before to checkNotNull(mutable.value.identity)
    }
    /** Commits an open transform before another edit; a [draft] taken just before it follows it (it was ours). */
    private fun commitFirst(draft: ImageIdentity?): ImageIdentity? {
        val moved = commitPendingNow()?.let { (before, after) -> if (draft == before) after else draft } ?: draft
        return adjustFirst(moved)
    }
    /** The context bar's Flip and Rotate 90°: the Move target about its centre, committed as one step. */
    fun transformLayer(action: ImagesMoveAction) = work {
        commitPendingNow()
        commitAdjustNow()
        val state = mutable.value
        if (!state.canTransform()) return@work
        val target = state.transformTarget() ?: return@work
        val c = target.center
        val matrix = when (action) {
            ImagesMoveAction.FLIP_HORIZONTAL -> ImageTransformTarget.matrix(0.0, 0.0, -1.0, 1.0, 0.0, c)
            ImagesMoveAction.FLIP_VERTICAL -> ImageTransformTarget.matrix(0.0, 0.0, 1.0, -1.0, 0.0, c)
            ImagesMoveAction.ROTATE_90 -> ImageTransformTarget.matrix(0.0, 0.0, 1.0, 1.0, 90.0, c)
        }
        runNow("edit.transform", target.target().put("matrix", JSONArray(matrix)), null)
    }
    /**
     * Position & size's Apply: the target [key] (it becomes Move's) to [rect]/[angle] exactly, as one step. [draft] and
     * [pendingOpen] are the identity and whether a transform was open when the dialog opened: the fields were filled from
     * that box, so if it was committed or dropped since (going to the background, Senko, undo) applying them would turn the
     * already-turned pixels again — refused as stale.
     */
    fun applyPosition(rect: ImagesRect, angle: Double, key: String, draft: ImageIdentity?, pendingOpen: Boolean) = work {
        val mapped = adjustFirst(draft)
        val now = mutable.value
        require(mapped == now.identity && pendingOpen == (now.pending != null)) { STALE }
        if (now.pending?.target?.key?.let { it != key } == true) commitPendingNow()
        mutable.update { it.copy(transformKey = key) }
        val state = mutable.value
        if (!state.canTransform()) return@work
        val target = state.transformTarget()?.takeIf { it.key == key } ?: return@work
        val original = state.pending?.takeIf { it.target.key == key }?.original ?: target.rect
        mutable.update { it.copy(pending = null) }
        try {
            val matrix = ImagesCanvasGeometry.matrix(original, rect, angle)
            if (!isIdentity(matrix)) runNow("edit.transform", target.target().put("matrix", JSONArray(matrix)), null)
        } finally { staged.cancel() }
    }

    // MARK: Adjust (iOS twin: ImagesEditorModel+Adjust.swift)
    //
    // Adjust's dials and looks (spec §4): values stay pending in [ImagesState.adjust], shown through the staged preview,
    // until one commit lands them as one History step labelled "Adjust" (action 26). Every exit that keeps the work commits
    // them first: Done/Apply, leaving the tool, a layer selection or any other command (commitFirst), Add image, Share,
    // close, a canvas edit, Ask Senko. Undo clears them and Redo and History jumps wait. Going to the background, a fold or
    // rotation, and save commit nothing.
    //
    // Threading: the session lives in the state flow (atomic updates from any thread). The main thread sets values and takes
    // them for a commit (commitAdjust: one at a time, [adjustCommit]); every engine call runs on the single worker, so a
    // commit never interleaves with a stroke, another edit or a publish. Commits from inside other work (commitFirst and
    // the other exits) take and land on the worker in the same block.

    /** The phone's Looks page is showing (rather than the Dials page): kept here so a fold, unfold or turn keeps it. */
    var adjustLooksOpen by mutableStateOf(false)
    /** Adjust's "All adjustments" page (today's list and forms) is showing; another tool closes it. */
    var adjustListOpen by mutableStateOf(false)
    /** A canvas gesture (a stroke, drag or pinch) is in flight: no look tile is read meanwhile. iOS twin: gestureActive. */
    var canvasGestureActive by mutableStateOf(false)
        private set
    /** A dial drag is in flight: a hold of its own (its end never releases a canvas gesture's). */
    var adjustDragActive by mutableStateOf(false)
        private set
    /** Moves on each start and end of either hold, so the tiles can stop and ask again. */
    var gestureTick by mutableIntStateOf(0)
        private set
    fun gestureBegan() { if (!canvasGestureActive) { canvasGestureActive = true; gestureTick++ } }
    fun gestureEnded() { if (canvasGestureActive) { canvasGestureActive = false; gestureTick++ } }
    fun adjustDragBegan() { if (!adjustDragActive) { adjustDragActive = true; gestureTick++ } }
    fun adjustDragEnded() { if (adjustDragActive) { adjustDragActive = false; gestureTick++ } }
    /** No look tile is read now (a canvas gesture or a dial drag). */
    val adjustTilesBlocked: Boolean get() = ImagesAdjustTiles.blocked(canvasGestureActive, adjustDragActive)
    /** How long a commit waits for Ask Senko to let go of the image before it says "still working" (tests shorten it). */
    internal var idleWaitBoundMs = 10_000L
    /**
     * The Adjust commit in flight: a second caller waits for it and then commits anything set since. Set on the main
     * thread; cleared by the caller on main and by the commit's done callback on the worker, hence volatile.
     */
    @Volatile private var adjustCommit: kotlinx.coroutines.CompletableDeferred<Boolean>? = null
    /** The last landing's identity before and after: an edit drawn just before it (ours) follows it. Worker. */
    @Volatile private var adjustLanding: Pair<ImageIdentity, ImageIdentity>? = null

    /** A dial moved; [final] is a release (or a tap, a key): above 12 MP only those render. No-op on a blocked layer. */
    fun setAdjust(dial: ImagesAdjustDial, value: Double, final: Boolean) {
        val state = mutable.value
        if (state.adjustBlocked != null || state.identity == null) return
        val layer = state.activeLayerId()
        mutable.update { it.copy(adjust = it.adjust.forLayer(layer).set(dial, value)) }
        stageAdjust(final)
    }
    /** A look picked (None clears it). No-op on a blocked layer. */
    fun setAdjustLook(look: ImagesAdjustLook) {
        val state = mutable.value
        if (state.adjustBlocked != null || state.identity == null) return
        val layer = state.activeLayerId()
        mutable.update { it.copy(adjust = it.adjust.forLayer(layer).setLook(look)) }
        stageAdjust(final = true)
    }
    /** The dial the phone's large slider drives. No-op on a blocked layer. */
    fun setActiveAdjust(dial: ImagesAdjustDial) {
        if (mutable.value.adjustBlocked != null) return
        mutable.update { it.copy(adjust = it.adjust.copy(active = dial)) }
    }
    /** Reset: everything back to neutral, nothing committed. */
    fun resetAdjust() {
        if (!mutable.value.adjust.isPending) return
        mutable.update { it.copy(adjust = it.adjust.reset()) }
        stageAdjust(final = true)
    }

    /**
     * Done / Apply, and every exit that keeps the work from the main thread: the pending values as one "Adjust" step.
     * [done] gets true when they landed, nothing was pending, or they were dropped because their layer can no longer take
     * them; false on failure (the values are pending again and the error says why, "still working" when Ask Senko held the
     * image past [idleWaitBoundMs]). Runs once however many callers race. Main thread.
     */
    fun commitAdjust(done: ((Boolean) -> Unit)? = null) { askScope.launch { val ok = commitAdjustOnMain(); done?.invoke(ok) } }
    /** Values pending, or their commit still in flight: a form opened now has to wait for them to land. */
    val adjustUnsettled: Boolean get() = mutable.value.adjust.isPending || adjustCommits.get() > 0
    /** [commitAdjust], awaited from any thread. */
    suspend fun commitAdjustAndWait(): Boolean = withContext(Dispatchers.Main.immediate) { commitAdjustOnMain() }

    private suspend fun commitAdjustOnMain(): Boolean {
        // A finished commit is never awaited again: its first caller may not have resumed to clear the field yet, and
        // awaiting a completed deferred never suspends (this loop would spin on the main thread).
        while (true) { val running = adjustCommit?.takeUnless { it.isCompleted } ?: break; if (!running.await()) return false }
        adjustCommit?.let { if (it.isCompleted) adjustCommit = null }
        if (!mutable.value.adjust.isPending) return true
        if (mutable.value.askHolding) {
            // Ask Senko holds the image: wait for it, bounded; still held, the values stay pending and the error says so.
            kotlinx.coroutines.withTimeoutOrNull(idleWaitBoundMs) { while (mutable.value.askHolding) kotlinx.coroutines.delay(30) }
            if (mutable.value.askHolding) { mutable.update { it.copy(error = stillWorking()) }; stageAdjust(final = true); return false }
            return commitAdjustOnMain()
        }
        val landed = kotlinx.coroutines.CompletableDeferred<Boolean>()
        adjustCommit = landed
        // Counted here (gating Undo, Redo, History, Ask and dropped edits at once); the values are taken on the worker,
        // so whichever block runs there first owns them: an edit queued just before (a layer selection) lands them on
        // their own layer through commitFirst, and this block then finds nothing left (true).
        adjustCommits.incrementAndGet()
        // Busy from now: Ask can't take the image, and an edit started meanwhile queues behind this (work()).
        mutable.update { it.copy(busy = true, error = null) }
        var ok = false
        queue({
            // An edit or Undo that queued behind a failed commit doesn't run (iOS: a failed commit runs nothing).
            if (!ok) adjustFailures.incrementAndGet()
            adjustCommits.decrementAndGet()
            if (adjustCommit === landed) adjustCommit = null
            landed.complete(ok)
        }) { commitAdjustNow(); ok = true }
        val result = landed.await()
        if (adjustCommit === landed) adjustCommit = null
        return result
    }

    /** Undo with values pending: they are cleared (Reset) and History is untouched. */
    private fun undoAdjust() {
        mutable.update { s -> s.adjust.undo()?.let { s.copy(adjust = it) } ?: s }
        stageAdjust(final = true)
    }

    /** The look tiles for the active layer at the committed revision (held during a gesture or dial drag). Main thread. */
    fun requestAdjustTiles() {
        val state = mutable.value
        if (state.adjustBlocked != null) return
        val layer = state.activeLayerId() ?: return
        val revision = state.identity?.revision ?: return
        val blocked = adjustTilesBlocked
        adjustTiles.request(layer, revision, blocked)
        // None's tile is the layer's plain thumbnail.
        if (!blocked) thumbnails.include(layer, revision)
    }

    private class AdjustTake(val steps: List<JSONObject>, val values: ImagesAdjustValues, val layer: Long?)

    /** The pending values, taken atomically (the session back to neutral); null with none. */
    private fun takeAdjust(): AdjustTake? {
        var taken: AdjustTake? = null
        mutable.update { s ->
            val take = s.adjust.take()
            taken = take?.let { AdjustTake(it.first, s.adjust.values, s.adjust.layer) }
            if (take == null) s else s.copy(adjust = take.second)
        }
        return taken
    }

    /**
     * On the worker: [taken] (by default whatever is pending now) lands as one "Adjust" step at the current revision. The
     * identity before and after it, or null when nothing landed (nothing pending, nothing open, or dropped: the layer is
     * gone, no longer active or can't take them). The staged frame stays up until the committed image replaces it. On
     * failure the values are pending again (unless new ones were set), the engine's state is shown, and it throws.
     */
    private fun commitAdjustNow(taken: AdjustTake? = takeAdjust()): Pair<ImageIdentity, ImageIdentity>? {
        val take = taken ?: return null
        val state = mutable.value
        val project = state.project ?: return null
        val native = session ?: return null
        val before = state.identity ?: return null
        if (take.layer == null || state.activeLayerId() != take.layer || !state.adjustEligible) { stageAdjust(final = true); return null }
        try {
            val output = native.commitSteps(ImagesAdjustRules.HISTORY_LABEL, ImagesAdjustRules.stepsJson(take.steps).toByteArray(Charsets.UTF_8), before.revision)
            val revision = runCatching { JSONObject(output.bytes.toString(Charsets.UTF_8)).getLong("revision") }.getOrDefault(output.revision)
            mutable.update { it.copy(identity = before.copy(revision = revision), updatedBySenko = false) }
        } catch (e: Throwable) {
            if (e !is Exception && e !is LinkageError) throw e
            mutable.update { if (it.adjust.isPending) it else it.copy(adjust = it.adjust.copy(values = take.values, layer = take.layer)) }
            // A stale commit: show what the engine holds (the refresh keeps the values pending: this work is busy).
            runCatching { publish(project, native, false) }
            stageAdjust(final = true)
            // A library without action 26 is a failed commit, never a crash.
            if (e is LinkageError) throw IllegalStateException("The Images native library could not load.", e)
            throw e
        }
        publish(project, native, false)
        saveNow()
        val after = checkNotNull(mutable.value.identity)
        adjustLanding = before to after
        return before to after
    }

    /** On the worker, before another edit: Adjust's values land first; a [draft] taken just before a landing follows it (it was ours). */
    private fun adjustFirst(draft: ImageIdentity?): ImageIdentity? {
        var mapped = draft
        adjustLanding?.let { (before, after) -> if (mapped == before) mapped = after }
        commitAdjustNow()?.let { (before, after) -> if (mapped == before) mapped = after }
        return mapped
    }

    /**
     * On the worker, from [publish]: a new revision (or canvas) arrived while values may be pending. Our own edits commit
     * them before they run, so pending values here met a change from outside (an agent write, a sync) or were set while
     * our own work ran. They stay only for the same, still-eligible layer: busy (our work landing, Ask's steps) keeps them
     * pending, re-staged on the new pixels; idle (a change from outside) commits them on top. Otherwise they are dropped.
     */
    private fun adjustRevisionMoved(otherCanvas: Boolean) {
        val state = mutable.value
        if (!state.adjust.isPending) return
        if (otherCanvas || state.adjust.layer == null || state.activeLayerId() != state.adjust.layer || !state.adjustEligible) {
            mutable.update { it.copy(adjust = it.adjust.reset()) }
            staged.cancel()
            return
        }
        stageAdjust(final = true)
        if (!state.busy) commitAdjust()
    }

    /** The staged frame shows the pending values (or, with none, the live image). Nothing while Move's transform is open. */
    private fun stageAdjust(final: Boolean) {
        val state = mutable.value
        if (state.pending != null) return
        if (!state.adjust.isPending) { staged.cancel(); return }
        val identity = state.identity ?: return
        val pixels = state.snapshot?.bitmap?.let { it.width * it.height } ?: 0
        staged.request(ImagesAdjustRules.stepsJson(state.adjust.values), identity.revision, pixels, final)
    }

    /** On the worker: [look] on [layer] at [revision], 192 px (action 25), refused once the image has moved past it. */
    private fun adjustTileNow(layer: Long, look: ImagesAdjustLook, revision: Long): androidx.compose.ui.graphics.ImageBitmap {
        val native = checkNotNull(session)
        check(mutable.value.identity?.revision == revision) { "stale" }
        val steps = ImagesAdjustRules.stepsJson(ImagesAdjustRules.lookSteps(look)).toByteArray(Charsets.UTF_8)
        // A library without action 25 throws an Error: a failed read (the plain thumbnail stays), never a crash.
        val output = try { native.layerPreview(layer, ImagesAdjustTiles.PIXEL_SIZE, steps) } catch (e: LinkageError) { throw IllegalStateException(e) }
        check(output.revision == revision) { "stale" }
        return bitmap(output).asImageBitmap()
    }

    private fun stillWorking(): String =
        runCatching { com.usesenko.app.i18n.LocaleWrap.localized(application).getString(com.usesenko.app.R.string.images_still_working) }
            .getOrDefault("Photos is still working. Try again in a moment.")

    /**
     * Tests only: [json] runs on the engine behind the model's back, so the model's revision goes stale; with [show] it is
     * then published as a change from outside (an agent or sync write) lands, the editor idle.
     */
    @androidx.annotation.VisibleForTesting
    internal fun runBehindForTest(json: String, show: Boolean = false): Long = submit {
        val native = checkNotNull(session)
        val revision = native.run(json, native.inspect().revision).revision
        if (show) publish(checkNotNull(mutable.value.project), native, false)
        revision
    }.get()

    // MARK: Canvas menu (iOS twin: the Canvas menu extension in ImagesEditorModel.swift)

    /**
     * The canvas menu is opening for a press at ([x], [y]) (document pixels; null for none). Waits behind any work in flight.
     * A press inside an open free transform's frame keeps it open and picks nothing: it is committed only if an item then
     * runs ([run] commits first). A press outside commits it and, in Move with Auto-Select, picks the layer under it, like a
     * tap. The registry's enabled states are then re-read for the layer the menu acts on. [live] false when the work starts
     * (a newer press, the menu went away): nothing is touched and [then] gets false.
     */
    fun prepareMenu(x: Double?, y: Double?, live: () -> Boolean = { true }, then: (Boolean) -> Unit = {}) {
        // Read on the main thread, as the press saw them.
        val picks = autoSelect && sampling == null
        var ready = false
        queue({ then(ready) }) {
            if (!live()) return@queue
            val state = mutable.value
            val native = session ?: return@queue
            if (state.identity == null) return@queue
            val open = state.pending
            val inside = open != null && x != null && y != null && ImagesCanvasGeometry.contains(open.rect, open.angle, ImagesPoint(x, y))
            if (!inside) {
                commitPendingNow()
                if (x != null && y != null && mutable.value.inspector == ImagesTools.Inspector.MOVE && picks) {
                    if (!pickNow(x, y) && mutable.value.layerBounds().none { it.rect.contains(x, y) }) mutable.update { it.copy(moveHandlesHidden = true) }
                }
            }
            val catalog = JSONArray(native.commands().bytes.toString(Charsets.UTF_8))
            mutable.update { it.copy(commands = (0 until catalog.length()).map { i -> catalog.getJSONObject(i) }) }
            ready = true
        }
    }
    /** A menu item: its command on the active layer, as one undo step (an open transform commits first, its own step). */
    fun menuAction(action: ImagesMenuAction, done: ((ImageIdentity?) -> Unit)? = null) {
        val state = mutable.value
        if (!ImagesMenu.enabled(state, action)) { done?.invoke(null); return }
        if (action == ImagesMenuAction.ASK_SENKO) { openAsk(withSelection = true); done?.invoke(state.identity); return }
        if (action == ImagesMenuAction.DELETE) { deleteActiveLayer(done); return }
        val params = JSONObject()
        if (action == ImagesMenuAction.EDIT_CONTENTS) params.put("layer", checkNotNull(state.activeLayer()).getLong("id"))
        run(action.command, params, done = done)
    }

    // MARK: A command's settings (iOS twin: ImagesEditorModel.openCommand / previewCommand)

    /**
     * Opens [command]'s settings over the open tool; with [layer], that adjustment layer's own. What is pending (a layer name,
     * Move's transform, Adjust's values) is committed first: the settings are another edit, and only one staged frame shows.
     * Main thread.
     */
    fun openCommand(command: JSONObject, layer: JSONObject? = null) {
        closeCommand()
        sampling = null
        val settings = ImagesCommandSettings(this, command, layer)
        commandSettings = settings
        val now = mutable.value
        if (layerRename.current == null && now.pending == null && !now.cropDirty() && !adjustUnsettled) { settings.opened(now.identity); return }
        askScope.launch {
            prepareForAsk()
            if (commandSettings === settings) settings.opened(mutable.value.identity)
        }
    }
    /** The panel's Cancel. While Apply runs the command there is nothing to cancel any more. */
    fun cancelCommand() { if (commandSettings?.applying != true) closeCommand() }
    /**
     * The panel's Apply: the settings close when the command ran, and stay with what went wrong when it didn't. A tool or Ask
     * Senko tapped meanwhile closes them; the command still lands, and the editor's notice says it if it fails.
     */
    fun applyCommand() {
        val settings = commandSettings ?: return
        settings.apply { if (commandSettings === settings) closeCommand() }
    }
    /** The one way a command's settings go: the canvas shows the image as it is, and the tool the command was picked from is there again. */
    fun closeCommand() {
        val settings = commandSettings ?: return
        commandSettings = null
        commandToReveal = settings.id
        commandPreview?.cancel()
        cancelCommandPreview()
    }
    /** The settings' Apply. [done] on the main thread, with what went wrong: the form says it, so the editor's notice doesn't. */
    internal fun runSettings(id: String, params: JSONObject, draft: ImageIdentity?, done: (String?) -> Unit) {
        val settings = commandSettings
        run(id, params, draft) { result ->
            val error = if (result != null) null else mutable.value.error ?: stillWorking()
            askScope.launch {
                if (error != null && commandSettings === settings) error(null)
                done(error)
            }
        }
    }
    private var commandPreview: kotlinx.coroutines.Job? = null
    /**
     * [settings]' live preview with [params], 200 ms after the last change (a slider drag renders when it pauses); null for
     * none. Apply keeps the frame up until its revision replaces it, so the canvas never flashes the image without it.
     */
    internal fun previewSettings(settings: ImagesCommandSettings, params: JSONObject?) {
        commandPreview?.cancel()
        if (params == null) { cancelCommandPreview(); return }
        commandPreview = askScope.launch {
            kotlinx.coroutines.delay(200)
            if (commandSettings === settings && !settings.applying && !settings.isStale(mutable.value.identity)) previewCommand(settings.id, params)
        }
    }
    /**
     * [id] with [params] rendered on the worker as a staged frame. No revision, history or saved state changes until the
     * command runs; a new revision clears it. Never while a free transform is open (opening a command's settings commits
     * it), so only one staged frame is ever shown.
     */
    fun previewCommand(id: String, params: JSONObject) {
        val state = mutable.value
        if (state.pending != null || !previewable(id)) return
        val identity = state.identity ?: return
        val pixels = state.snapshot?.bitmap?.let { it.width * it.height } ?: 0
        staged.request(JSONArray().put(JSONObject().put("id", id).put("params", params)).toString(), identity.revision, pixels, final = true)
    }
    /** The canvas goes back to the live pixels (never Move's open transform's frame). */
    fun cancelCommandPreview() {
        if (mutable.value.pending != null) return
        staged.cancel()
    }

    // MARK: Layers panel (iOS twin: the Layers panel extension in ImagesEditorModel.swift)

    /** The Layers panel's rows, top first, without the children of collapsed groups. */
    fun layerRows(state: ImagesState = mutable.value) = ImagesLayerTree.rows(state.document, state.collapsedLayers)
    /** Opens or closes a group's rows (no engine step). */
    fun toggleCollapsed(id: Long) = mutable.update { it.copy(collapsedLayers = if (id in it.collapsedLayers) it.collapsedLayers - id else it.collapsedLayers + id) }
    /**
     * [moving] dropped on layer [target] at [edge]: one `layer.moveTo` step, or nothing when the drop is refused (see
     * [ImagesLayerTree.release]): by the rules, because [target] is no longer shown, or because the image is no longer
     * [began], the one the drag started on. [done] gets whether the stack changed.
     */
    fun reorderLayer(moving: Long, target: Long, edge: ImagesLayerDropEdge, began: ImageIdentity? = mutable.value.identity, done: ((Boolean) -> Unit)? = null) {
        val state = mutable.value
        val drop = if (state.busy) null else ImagesLayerTree.release(moving, target, edge, layerRows(state), began, state.identity)
        if (drop == null) { done?.invoke(false); return }
        run("layer.moveTo", JSONObject().put("layer", moving).put("target", drop.target).put("position", drop.position), draft = state.identity) {
            done?.invoke(it != null && it != state.identity)
        }
    }
    /**
     * The inline rename's commit: the trimmed name as one step; an empty or unchanged one runs nothing. [done] gets the
     * rename as an [ImagesOwnEdit] only when it succeeded; null when it was refused, dropped (busy) or failed, including
     * stale because another writer edited first (`work` hands `done` null whenever the block throws).
     */
    fun renameLayer(id: Long, text: String, done: ((ImagesOwnEdit?) -> Unit)? = null) {
        val state = mutable.value
        val from = state.identity
        val name = ImagesLayerTree.rows(state.document, emptySet()).firstOrNull { it.id == id }?.let { ImagesLayerTree.renamed(text, it.name) }
        if (state.busy || name == null || from == null) { done?.invoke(null); return }
        run("layer.renameLayer", JSONObject().put("layer", id).put("name", name), draft = from) { produced ->
            done?.invoke(produced?.let { ImagesOwnEdit(from, it) })
        }
    }
    // MARK: Ask Senko (iOS twin: the Ask Senko extension in ImagesEditorModel.swift)

    /** Ask's letting go, the Ask Senko host's queue and the close that waits for it: main thread. */
    internal val askScope = CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate)
    /**
     * Ask Senko's panel on the open image (phase 4; iOS twin: ImagesEditorModel's askHost and askSession): one host and
     * chat per open image, kept while the panel closes and opens again, dropped with the image.
     */
    val askPanel = com.usesenko.app.images.ask.ImagesAskPanel(askScope, ASK_STOP_BOUND_MS)
    /** Ask Senko's panel shows. */
    val askOpen: Boolean get() = askPanel.isOpen
    /** Ask Senko holds the image for a request (see [ImagesState.askHolding]). */
    val askHolding: Boolean get() = mutable.value.askHolding
    /**
     * The panel's chat runs on this model instead of the user's (the DEBUG `imagesAskFake` extra, the instrumented tests:
     * [com.usesenko.app.ui.editor.host.ScriptedEditorChatProvider] over a script), and asks for no title.
     */
    var askProviderOverride: com.usesenko.app.provider.LLMProvider? = null
    /** senko_picture's pictures instead of the managed senko-image path (the DEBUG `imagesAskFake` extra, tests). */
    var askPicturesOverride: com.usesenko.app.images.ask.ImagesPictureGenerator? = null
    /** A chat-list row opened this image with the panel (ImagesActivity's ask extra): it opens once the image has. */
    var askWhenOpened by mutableStateOf<UUID?>(null)
    /** [openID] is under way, from its call until the image is open or couldn't open (another image may close first). */
    var openingID by mutableStateOf(false)
        private set
    /** Ask's temporary selection channel left on a canvas whose contents couldn't close (see [askLeaveChannel]). */
    private class AskLeftChannel(val project: UUID, val canvas: Long, val channel: String)
    @Volatile private var askLeftChannel: AskLeftChannel? = null
    /** Who holds the image for Ask Senko ([askHold]'s owner); only that owner's [askRelease] and [askStep] count. */
    private val askLock = com.usesenko.app.decks.AskHold()
    /** [close] is running: no Ask Senko host may take the image now (it waits for a host's squash instead). Main thread. */
    var askClosing = false
        private set

    /** An Ask request could take image [project] now ([askHold] would succeed). */
    fun askCanHold(project: UUID): Boolean = mutable.value.let { !it.busy && it.identity != null && it.project?.id == project && adjustCommits.get() == 0 }

    /**
     * [owner] (Ask Senko's host) takes image [project]: false while other work runs, while the image closes or once
     * another image (or none) is open. Only [owner]'s [askRelease] and [askStep] count from here. Main thread.
     */
    fun askHold(project: UUID, owner: Any): Boolean {
        if (askClosing || askLock.holding) return false
        var held = false
        mutable.update {
            held = !it.busy && it.identity != null && it.project?.id == project && adjustCommits.get() == 0
            if (held) it.copy(busy = true, askHolding = true, error = null) else it
        }
        if (held) askLock.take(owner)
        return held
    }

    /**
     * The Ask request is over (after its squash): the image saves once on the worker, as iOS saves after releaseAsk (Ask's
     * steps are only shown, so a request cut short never leaves its temporary channel, a dropped selection or an unmasked
     * fill in the file), then user edits go on. A failed save is the editor's banner; the steps stand.
     */
    internal suspend fun askRelease(project: UUID, owner: Any) {
        // A late release from an older card or host can't free a newer hold. The owner's own release always frees the
        // token, even when the state's askHolding was already cleared, so the lock can never outlive the hold.
        if (!askLock.release(owner)) return
        if (!mutable.value.askHolding) return
        // askHolding (and busy) stay set through the save: nothing else can take the image meanwhile.
        withContext(kotlinx.coroutines.NonCancellable + workerContext) {
            if (mutable.value.project?.id == project && session != null && mutable.value.dirty) {
                try { saveNow() } catch (_: Exception) {}
            }
        }
        mutable.update { if (it.askHolding) it.copy(askHolding = false, busy = false) else it }
    }

    /**
     * Ask's temporary selection [channel] stayed on canvas [canvas] of image [project]: Smart Object contents Senko opened
     * couldn't close. The next publish with that canvas active (and Ask not holding the image) puts the selection back from
     * it and deletes it, before that step's save.
     */
    internal fun askLeaveChannel(project: UUID, canvas: Long, channel: String) {
        askLeftChannel = AskLeftChannel(project, canvas, channel)
    }

    /** [askLeaveChannel]'s clean-up, on the worker from [publish]: true when it ran (and published again). */
    private fun dropAskLeftChannel(project: ImageProject, native: PhotoCraftSession, document: JSONObject): Boolean {
        val left = askLeftChannel ?: return false
        if (left.project != project.id || mutable.value.askHolding || document.optLong("canvasId", -1) != left.canvas) return false
        askLeftChannel = null
        val revision = mutable.value.identity?.revision ?: return false
        fun op(id: String, params: JSONObject) = JSONObject().put("id", id).put("params", params)
        val delete = op("channel.delete", JSONObject().put("channel", left.channel))
        val load = op("select.loadSelection", JSONObject().put("channel", left.channel))
        val ran = runCatching { native.edit(JSONArray().put(load).put(delete).toString(), revision) }.isSuccess ||
            runCatching { native.edit(JSONArray().put(delete).toString(), revision) }.isSuccess
        if (ran) publish(project, native, false)
        return ran
    }

    /**
     * One Ask step on the worker while Ask holds image [project]: [block] runs against the live session, and every step
     * shows the image as it left it (the save waits for [askRelease]) (without the chat's "Updated by Senko" banner: Ask's card says it). It
     * refuses, changing nothing, once another image is open. A refused revision becomes ImagesAskStale.
     */
    internal suspend fun <T> askStep(project: UUID, owner: Any, block: AskEngine.() -> T): T {
        // A step under someone else's hold (an old host's late step) is refused, changing nothing.
        askLock.checkStep(owner)
        return withContext(workerContext) {
            check(mutable.value.askHolding) { "Ask Senko isn't holding this image." }
            askEngine(project, block)
        }
    }

    /**
     * One Ask read on the worker, held or not: Ask Senko's host reads (outline, commands, the fill's composite) before its
     * first change and never takes the image for them (phase 4: the lock waits for Senko's first change).
     */
    internal suspend fun <T> askRead(project: UUID, block: AskEngine.() -> T): T = withContext(workerContext) { askEngine(project, block) }

    /** On the worker: [block] against the live session of image [project]; refused once another image is open. */
    private fun <T> askEngine(project: UUID, block: AskEngine.() -> T): T {
        val state = mutable.value
        check(state.project?.id == project) { "Another image is open." }
        val native = checkNotNull(session) { "The image isn't open." }
        try {
            return AskEngine(native, checkNotNull(state.project)).block()
        } catch (e: PhotoCraftSession.BridgeException) {
            if (e.status == 3) throw com.usesenko.app.images.ask.ImagesAskStale(e.message ?: "stale_revision") else throw e
        }
    }

    /** Ask's engine calls, on the worker (inside [askStep]). */
    internal inner class AskEngine(private val native: PhotoCraftSession, private val project: ImageProject) {
        private fun current() = com.usesenko.app.images.ask.ImagesAskHost.Step(checkNotNull(mutable.value.identity).revision, mutable.value.document)

        /** The image as the session now holds it: the editor shows it (re-rendered only when the revision moved). */
        fun refresh(): Long { publishLight(); return checkNotNull(mutable.value.identity).revision }

        /**
         * A step with no new revision (a mark, an unmark, a squash with no net change, a re-read): the document, its
         * Undo/Redo and the command states are read again; the pixels haven't changed, so the preview (about 96 MB on a
         * 24 MP image) isn't rendered again. Any other revision gets the full publish.
         */
        private fun publishLight() {
            val output = native.inspect()
            val state = mutable.value
            if (state.project?.id != project.id || state.identity?.revision != output.revision || state.snapshot?.identity != state.identity) {
                publish(project, native, false)
                return
            }
            val document = JSONObject(output.bytes.toString(Charsets.UTF_8))
            val catalog = JSONArray(native.commands().bytes.toString(Charsets.UTF_8))
            mutable.update {
                it.copy(document = document, undo = if (document.optBoolean("canUndo")) 1 else 0, redo = if (document.optBoolean("canRedo")) 1 else 0,
                    commands = (0 until catalog.length()).map { i -> catalog.getJSONObject(i) })
            }
        }

        /** A step landed: shown. The image saves once, when the request lets it go ([askRelease]). */
        private fun landed(): com.usesenko.app.images.ask.ImagesAskHost.Step {
            publish(project, native, false)
            return current()
        }

        fun edit(ops: JSONArray, revision: Long) = native.edit(ops.toString(), revision).let { output ->
            landed().copy(results = runCatching { JSONObject(output.bytes.toString(Charsets.UTF_8)).optJSONArray("results") }.getOrNull())
        }
        fun place(bytes: ByteArray, name: String, revision: Long) = native.place(bytes, name, revision).let { landed() }

        /**
         * One SI_RUN command (host-only ones too). The image is shown again even when the revision didn't move: a squash
         * with no net change puts the marked History (and its redo) back without a new revision.
         */
        fun run(id: String, params: JSONObject, revision: Long): Pair<JSONObject, com.usesenko.app.images.ask.ImagesAskHost.Step> {
            val before = mutable.value.identity?.revision
            val output = native.run(JSONObject().put("id", id).put("params", params).toString(), revision)
            val result = runCatching { JSONObject(output.bytes.toString(Charsets.UTF_8)) }.getOrDefault(JSONObject())
            val step = if (output.revision != before) landed() else { publishLight(); current() }
            return result to step
        }

        fun commands(): JSONArray = JSONArray(native.commands().bytes.toString(Charsets.UTF_8))
        /** The active canvas (Smart Object contents when they are open) as PNG. */
        fun exportPNG(): ByteArray = native.exportPNG().bytes

        /** senko-images' version of this image ([versionForAgent]): what the chat's writes are checked against. */
        fun agentVersion(): String = versionForAgent(project.id)
        /** The chat's senko-images edit, routed through Ask Senko's host ([editForAgent], its checks unchanged): the revision after it. */
        fun agentEdit(revision: Long, ops: String, version: String): Long = editForAgent(project.id, revision, ops, version).second
        /** The chat's senko-images place, routed through Ask Senko's host ([placeForAgent]): the revision after it. */
        fun agentPlace(revision: Long, name: String, bytes: ByteArray, version: String): Long =
            placeForAgent(project.id, revision, name, bytes, version).second
    }

    /**
     * What Ask commits or drops before it runs, as Undo and going to the background do: a name being typed is applied, an
     * unapplied crop frame dropped (applying it would delete pixels), Move's open transform committed. Main thread; waits.
     */
    internal suspend fun prepareForAsk() {
        if (layerRename.current != null) {
            val renamed = kotlinx.coroutines.CompletableDeferred<Unit>()
            commitLayerRename { renamed.complete(Unit) }
            renamed.await()
        }
        if (mutable.value.cropDirty()) cancelCrop()
        if (mutable.value.pending != null) {
            val committed = kotlinx.coroutines.CompletableDeferred<Unit>()
            queue({ committed.complete(Unit) }) { commitPendingNow() }
            committed.await()
        }
        // Adjust's pending values commit (not drop) before Senko starts; a failure keeps them pending with the error shown.
        commitAdjustAndWait()
    }

    /** What the card's Undo drops first, as the editor's Undo: a name being typed, an unapplied crop frame, Move's transform. */
    internal fun dropDraftsForAsk() {
        endLayerRename(commit = false)
        if (mutable.value.cropDirty()) cancelCrop()
        if (mutable.value.pending != null) cancelPending()
        // Adjust's values are work, not a draft: they commit (one "Adjust" step), so the card's Undo below is refused as
        // stale rather than undoing them or Senko's step under them.
        commitAdjust()
    }

    /**
     * The card's Undo: `edit.undo` at [expected] (the revision after Senko's squash), refused stale when anything landed
     * since, and dropped while other work runs. True when it ran without an error.
     */
    internal suspend fun askUndo(project: UUID, expected: Long): Boolean {
        val identity = mutable.value.identity?.takeIf { mutable.value.project?.id == project } ?: return false
        // An Adjust commit started on top of Senko's step (dropDraftsForAsk), or already landed: Senko's step is no longer
        // the last one, so this Undo would undo the adjustment instead.
        if (adjustCommits.get() > 0 || mutable.value.adjust.isPending || identity.revision != expected) return false
        val done = kotlinx.coroutines.CompletableDeferred<ImageIdentity?>()
        run("edit.undo", draft = identity.copy(revision = expected)) { done.complete(it) }
        return done.await() != null
    }

    /**
     * Opens Ask Senko's panel on the open image (spec §4). [withSelection] puts the image's selection on its chip when
     * there is one (the canvas menu, the Move bar and the header all pass true), unless a message is running, whose note
     * keeps the chip it was sent with. A layer name being typed is applied first, so the keyboard moves cleanly to the
     * panel's field; a pending transform or crop frame is left to Senko's first change. One host and chat per open image:
     * kept while it belongs to it and isn't detached, replaced otherwise. Main thread.
     */
    fun openAsk(withSelection: Boolean) {
        val state = mutable.value
        val project = state.project?.id ?: return
        if (state.identity == null || askClosing) return
        commitLayerRename()
        // Senko's changes would leave a command's settings behind; its panel is where they were.
        closeCommand()
        askPanel.open(project, withSelection) {
            com.usesenko.app.images.ask.ImagesEditorHost.forOpenProject(this, askPicturesOverride ?: askPictures())
        }
    }

    /** senko_picture's pictures: the managed senko-image path, or none outside Senko's own application. */
    private fun askPictures(): com.usesenko.app.images.ask.ImagesPictureGenerator {
        val empty = com.usesenko.app.i18n.LocaleWrap.localized(application).getString(com.usesenko.app.R.string.deck_ask_image_empty)
        return (application as? com.usesenko.app.SenkoApp)?.let { com.usesenko.app.images.ask.ManagedImagesPictureGenerator(it, empty) }
            ?: com.usesenko.app.images.ask.ManagedImagesPictureGenerator({ null }, { _, _ -> null }, empty)
    }

    /**
     * The canvas menu's Ask Senko: the panel opens with the selection on its chip [delayMillis] after the menu went away
     * (its popup is still leaving, and the field's keyboard waits for it). Skipped when another image (or none) is open by
     * then. Main thread. iOS twin: ImagesCanvasMenu's 0.35 s hop.
     */
    fun openAskAfterMenu(delayMillis: Long = ASK_MENU_DELAY_MS) {
        val project = mutable.value.project?.id ?: return
        askScope.launch {
            kotlinx.coroutines.delay(delayMillis)
            if (mutable.value.project?.id == project && mutable.value.identity != null) openAsk(withSelection = true)
        }
    }

    /** The panel's chat is ready: with [askProviderOverride] set, it runs on that model and asks for no title. */
    fun prepareAskChat(vm: com.usesenko.app.ui.chat.ChatViewModel) {
        val provider = askProviderOverride ?: return
        vm.providerOverride = { provider }
        vm.titleGenerationAttempts = vm.TITLE_MAX_ATTEMPTS
    }

    /** Ending the chat: a running message stops, same as Stop (spec §6). Main thread. */
    fun closeAsk() = askPanel.close()

    /**
     * The panel's Minimize (and Back with the panel open): the panel goes, its chat stays attached and a running message goes
     * on; Ask Senko shows it working and brings the panel back. Main thread.
     */
    fun minimizeAsk() = askPanel.minimize()

    /**
     * Lets go of Ask: the image closed or was deleted, another opened, or the editor went away. Its message stops and still
     * squashes on its own way out (bounded, then the host is abandoned). Main thread.
     */
    fun dropAsk() {
        askPanel.drop()
    }

    /** On the worker: [layer]'s thumbnail at [revision], refused once the image has moved past it. */
    private fun thumbnailNow(layer: Long, revision: Long): androidx.compose.ui.graphics.ImageBitmap {
        val native = checkNotNull(session)
        check(mutable.value.identity?.revision == revision) { "stale" }
        val output = native.layerThumbnail(layer, THUMBNAIL_SIZE)
        check(output.revision == revision) { "stale" }
        return bitmap(output).asImageBitmap()
    }

    private fun stagedNow(steps: String, revision: Long): Bitmap {
        val native = checkNotNull(session)
        check(mutable.value.identity?.revision == revision) { "stale" }
        // A library without the staging call throws an Error: report it as a failed render (dropped), never a crash.
        val output = try { native.stagePreview(steps.toByteArray(Charsets.UTF_8), revision) } catch (e: LinkageError) { throw IllegalStateException(e) }
        return bitmap(output)
    }
    fun replacePath(path:ImageVectorPath,draft:ImageIdentity?=state.value.identity) {
        run(when(path.kind){"shape"->"shape.edit";"mask"->"layer.vectorMask.edit";else->"path.set"},path.target().put("path",path.geometry),draft=draft,refreshPath=true)
    }
    fun pathGesture(from:VectorPoint,to:VectorPoint,path:ImageVectorPath,hit:VectorHit?,draft:ImageIdentity?) {
        if(hit!=null) {
            pathAnchor(hit)
            if(from.distance(to)<0.01)return
            val params=path.target()
            if(hit.handle=="anchor")run("path.moveAnchors",params.put("anchors",JSONArray().put(JSONArray().put(hit.subpath).put(hit.knot)))
                .put("move",JSONArray().put(to.x-from.x).put(to.y-from.y)),draft=draft,refreshPath=true)
            else run("path.moveHandle",params.put("subpath",hit.subpath).put("knot",hit.knot).put("handle",hit.handle).put("to",to.json()),draft=draft,refreshPath=true)
        } else {
            val geometry=JSONObject(path.geometry.toString());val contours=geometry.getJSONArray("subpaths")
            if(contours.length()==0||contours.getJSONObject(contours.length()-1).getBoolean("closed"))contours.put(JSONObject().put("closed",false).put("op","combine").put("knots",JSONArray()))
            val s=contours.length()-1;val knots=contours.getJSONObject(s).getJSONArray("knots");val corner=from.distance(to)<1.0
            knots.put(JSONObject().put("anchor",from.json()).put("in",if(corner)from.json()else VectorPoint(2*from.x-to.x,2*from.y-to.y).json()).put("out",if(corner)from.json()else to.json()).put("smooth",!corner))
            replacePath(path.copy(geometry=geometry),draft);pathAnchor(VectorHit(s,knots.length()-1))
        }
    }
    fun shutdown() {
        // Already accepted operations complete before deterministic worker-thread destruction.
        askScope.cancel()
        stagedScope.cancel()
        worker.execute { session?.close(); session = null; diskFingerprint = null }
        worker.shutdown()
    }
}
