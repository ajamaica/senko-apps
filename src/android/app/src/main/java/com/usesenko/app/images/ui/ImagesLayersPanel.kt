package com.usesenko.app.images.ui

import com.usesenko.app.ui.components.SenkoIconTone
import com.usesenko.app.ui.components.SenkoMenuButton
import com.usesenko.app.ui.theme.SenkoBorder
import com.usesenko.app.ui.theme.SenkoRadius
import com.usesenko.app.ui.components.SenkoField
import com.usesenko.app.ui.components.SenkoIconButton
import com.usesenko.app.ui.components.SenkoSliderRow
import com.usesenko.app.ui.components.SenkoMenu
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.Image
import androidx.compose.foundation.ScrollState
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.foundation.gestures.detectDragGestures
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.outlined.ArrowRight
import androidx.compose.material.icons.automirrored.outlined.ShowChart
import androidx.compose.material.icons.automirrored.outlined.KeyboardArrowRight
import androidx.compose.material.icons.outlined.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.rotate
import androidx.compose.ui.draw.drawWithContent
import androidx.compose.ui.zIndex
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.focus.onFocusChanged
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.ImageBitmap
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.input.key.Key
import androidx.compose.ui.input.key.KeyEventType
import androidx.compose.ui.input.key.key
import androidx.compose.ui.input.key.onPreviewKeyEvent
import androidx.compose.ui.input.key.type
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.layout.LayoutCoordinates
import androidx.compose.ui.layout.boundsInWindow
import androidx.compose.ui.layout.onGloballyPositioned
import androidx.compose.ui.layout.positionInWindow
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.CustomAccessibilityAction
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.customActions
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.stateDescription
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.IntOffset
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.isSpecified
import com.usesenko.app.R
import com.usesenko.app.images.*
import com.usesenko.app.decks.office.SlidesTip
import kotlinx.coroutines.Job
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.distinctUntilChanged
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch
import org.json.JSONObject
import kotlin.math.roundToInt
import com.usesenko.app.ui.components.SenkoMenuItem
import com.usesenko.app.ui.components.SenkoMenuTrailing
import com.usesenko.app.ui.theme.SenkoIconSize

/**
 * The Layers rows' own scroller as the row drag sees it: its scroll state and its visible bounds in the window (set as it
 * is laid out). Without bounds, every row counts as on screen and a drag never auto-scrolls.
 */
class ImagesLayersRowsScroller(val scroll: ScrollState) {
    var viewport by mutableStateOf<Rect?>(null)
}

/** One Add (+) menu adjustment layer (`layer.newAdjustmentLayer.<kind>`). iOS twin: ImagesLayersPanel.adjustments. */
internal data class ImagesAdjustmentLayer(val kind: String, val title: Int, val icon: ImageVector)
internal val imagesAdjustmentLayers = listOf(
    ImagesAdjustmentLayer("curves", R.string.images_cmd_image_adjustments_curves, Icons.AutoMirrored.Outlined.ShowChart),
    ImagesAdjustmentLayer("levels", R.string.images_cmd_image_adjustments_levels, Icons.Outlined.BarChart),
    ImagesAdjustmentLayer("hueSaturation", R.string.images_cmd_image_adjustments_hue_saturation, Icons.Outlined.Palette),
    ImagesAdjustmentLayer("brightnessContrast", R.string.images_cmd_image_adjustments_brightness_contrast, Icons.Outlined.BrightnessMedium),
    ImagesAdjustmentLayer("exposure", R.string.images_cmd_image_adjustments_exposure, Icons.Outlined.Exposure),
    ImagesAdjustmentLayer("vibrance", R.string.images_cmd_image_adjustments_vibrance, Icons.Outlined.WaterDrop),
    ImagesAdjustmentLayer("blackWhite", R.string.images_cmd_image_adjustments_black_white, Icons.Outlined.Contrast),
    ImagesAdjustmentLayer("invert", R.string.images_cmd_image_adjustments_invert, Icons.Outlined.InvertColors),
)

/** A row being dragged: the image it began on, where the finger went down and is now (window y), how far the row is drawn off its slot, and the legal drop it would make (by layer id). */
private data class LayerDrag(val id: Long, val began: ImageIdentity?, val startY: Float, val fingerY: Float, val offset: Float = 0f,
                             val target: Long? = null, val edge: ImagesLayerDropEdge? = null)

/** Layout coordinates kept out of composition (they change on every scroll). */
private class CoordinatesBox { var value: LayoutCoordinates? = null }

/**
 * Everything a row does, made once per panel: every row gets the same instance, so a row only recomposes when its own
 * data changes. Each reads the panel's state when it runs, never a copy captured at composition.
 */
private class LayerRowActions(
    val drag: () -> LayerDrag?,
    val rows: () -> List<ImagesLayerRow>,
    val frame: (Long, LayoutCoordinates) -> Unit,
    val toggleVisible: (ImagesLayerRow) -> Unit,
    val toggleCollapsed: (Long) -> Unit,
    val tapName: (ImagesLayerRow) -> Unit,
    val draft: (String) -> Unit,
    val commitRename: () -> Unit,
    val cancelRename: () -> Unit,
    val focus: (Boolean) -> Unit,
    val dragStarted: (Long, Float) -> Unit,
    val dragMoved: (Float) -> Unit,
    val dragEnded: () -> Unit,
    val dragCancelled: () -> Unit,
    /** TalkBack's Move Up/Down for a row: one step to the target layer, by id. */
    val step: (moving: Long, target: Long, edge: ImagesLayerDropEdge) -> Unit,
)

/**
 * The Layers tool's panel, Photoshop's arrangement on every layout: the selected layer's Blend and Opacity on one line,
 * the layer rows in their own scroller (at least three when there are), then an icon toolbar of its actions and the Add
 * (+) menu. Rows rename inline, drag to reorder by their handle, and groups fold. iOS twin: ImagesLayersPanel.
 *
 * [rowsMaxHeight]: the most the rows take (the phone's panel, in a scrolling inspector); unspecified, the rows take what
 * the panel's own height leaves (the wide panel).
 *
 * A drag never recomposes the list: rows read the drag through [LayerRowActions.drag] in `derivedStateOf` (their drop
 * edge, whether they are the one dragged) and in the layout phase (the dragged row's offset), and thumbnails per row the
 * same way, so a frame of a drag or a thumbnail landing touches only the rows whose look changes.
 */
@Composable
internal fun ImagesLayersPanel(state: ImagesState, model: ImagesModel, onAddImage: (Boolean) -> Unit, rowsMaxHeight: Dp = Dp.Unspecified,
                               modifier: Modifier = Modifier) {
    val rows = remember(state.document, state.collapsedLayers) { ImagesLayerTree.rows(state.document, state.collapsedLayers) }
    val rowsState = rememberUpdatedState(rows)
    val active = remember(state.document) { activeLayerJson(state.document) }
    // Only the rows scroll (Photoshop's Layers panel), under their own scroller.
    val rowsScroll = rememberScrollState()
    val rowsScroller = remember(rowsScroll) { ImagesLayersRowsScroller(rowsScroll) }
    val density by rememberUpdatedState(LocalDensity.current)
    val scope = rememberCoroutineScope()
    val revision = state.identity?.revision ?: 0L

    val dragState = remember { mutableStateOf<LayerDrag?>(null) }
    val autoScroll = remember { arrayOfNulls<Job>(1) }
    val frames = remember { mutableStateMapOf<Long, ImagesSpan>() }
    val list = remember { CoordinatesBox() }
    // The list's top in the window: changes as the inspector scrolls (read only by effects, never by composition).
    val listTop = remember { mutableFloatStateOf(0f) }
    val images = model.thumbnails.images.collectAsState()

    val actions = remember(model) {
        // The rename lives on the model (not this panel), so a layout switch hands it to the other layout's panel.
        fun commitRename(done: ((ImagesOwnEdit?) -> Unit)? = null) = model.commitLayerRename(done)
        fun listY(windowY: Float) = windowY - (list.value?.takeIf { it.isAttached }?.positionInWindow()?.y ?: listTop.floatValue)
        fun resolved(value: LayerDrag): LayerDrag {
            val y = listY(value.fingerY)
            val current = rowsState.value
            val hit = ImagesLayerTree.dropTarget(y, frames, current, value.id)
            val legal = hit?.takeIf { ImagesLayerTree.drop(value.id, it.first, it.second, current) != null }
            return value.copy(offset = y - value.startY, target = legal?.let { current[it.first].id }, edge = legal?.second)
        }
        fun stopAutoScroll() { autoScroll[0]?.cancel(); autoScroll[0] = null }
        /** Near the rows scroller's top or bottom edge the list scrolls under the finger, 8dp each frame. */
        fun startAutoScroll() {
            val scroll = rowsScroller
            val viewport = scroll.viewport ?: return
            if (autoScroll[0] != null) return
            val zone = with(density) { 48.dp.toPx() }; val step = with(density) { 8.dp.toPx() }
            autoScroll[0] = scope.launch {
                while (isActive) {
                    val current = dragState.value ?: break
                    val delta = when { current.fingerY < viewport.top + zone -> -step; current.fingerY > viewport.bottom - zone -> step; else -> 0f }
                    if (delta == 0f || scroll.scroll.dispatchRawDelta(delta) == 0f) break
                    delay(16)
                    dragState.value?.let { dragState.value = resolved(it) }
                }
                autoScroll[0] = null
            }
        }
        LayerRowActions(
            drag = { dragState.value },
            rows = { rowsState.value },
            frame = { id, coordinates ->
                val parent = list.value?.takeIf { it.isAttached }
                if (parent != null && coordinates.isAttached) {
                    // Measured outside the row's drag offset: its slot, not where the finger drew it.
                    val box = parent.localBoundingBoxOf(coordinates, clipBounds = false)
                    val span = ImagesSpan(box.top, box.bottom)
                    if (frames[id] != span) frames[id] = span
                }
            },
            toggleVisible = { row -> model.run("layer.setProps", JSONObject().put("layer", row.id).put("visible", !row.visible)) },
            toggleCollapsed = { model.toggleCollapsed(it) },
            tapName = { row ->
                if (row.selected) model.beginLayerRename(row.id, row.name)
                else { commitRename(); model.run("layer.select", JSONObject().put("layer", row.id)) }
            },
            draft = { model.layerRename.edit(it) },
            commitRename = { commitRename() },
            cancelRename = { model.layerRename.cancel(); model.textEditing = false },
            // A rename open in this panel keeps the editor typing while the field is briefly unfocused.
            focus = { model.textEditing = it || model.layerRename.current != null },
            dragStarted = { id, windowY ->
                val before = model.state.value.identity
                dragState.value = resolved(LayerDrag(id, before, listY(windowY), windowY))
                // An open rename commits first, on the worker: its new revision is this drag's own, so the drag adopts it
                // (a drop released before it lands is refused, the image being busy).
                commitRename { own ->
                    dragState.value?.let { drag -> dragState.value = drag.copy(began = ImagesLayerTree.adopt(drag.began, own)) }
                }
            },
            dragMoved = { windowY ->
                dragState.value?.let { dragState.value = resolved(it.copy(fingerY = windowY)); startAutoScroll() }
            },
            dragEnded = {
                // The release: a legal drop is one step (re-checked against the rows and image now); anything else snaps back.
                stopAutoScroll()
                dragState.value?.let { ended ->
                    dragState.value = null
                    val target = ended.target; val edge = ended.edge
                    if (target != null && edge != null) model.reorderLayer(ended.id, target, edge, ended.began)
                }
            },
            dragCancelled = { stopAutoScroll(); dragState.value = null },
            step = { moving, target, edge -> model.reorderLayer(moving, target, edge) },
        )
    }

    // The dragged row went away (undo, collapse, a Senko edit): the drag ends with nothing run.
    LaunchedEffect(rows.map { it.id }) {
        frames.keys.retainAll(rows.map { it.id }.toSet())
        if (dragState.value?.id?.let { id -> rows.none { it.id == id } } == true) actions.dragCancelled()
    }
    // The panel went away mid-drag (tool switch, panel closed, layout switch): the drag ends with nothing run. A rename in
    // progress is not this panel's to end: the other layout's panel takes it over, and the editor commits it when the Layers
    // panel really leaves the screen (ImagesEditorLayout.layersShown).
    DisposableEffect(actions) {
        onDispose {
            autoScroll[0]?.cancel(); autoScroll[0] = null
            dragState.value = null
            model.textEditing = false
        }
    }
    // Only the rows on screen ask for thumbnails (adjustment layers draw a symbol instead).
    LaunchedEffect(rows, revision) {
        val viewportOf = rowsScroller
        snapshotFlow {
            val viewport = viewportOf.viewport
            val top = listTop.floatValue
            rows.filter { row ->
                row.kind != "Adjustment" && (viewport == null || frames[row.id]?.let { it.bottom + top > viewport.top && it.top + top < viewport.bottom } == true)
            }.map { it.id }
        }.distinctUntilChanged().collect { model.thumbnails.request(it, revision) }
    }

    val hasGroups = rows.any { it.isGroup }
    @Composable fun rowList() {
        val rename = model.layerRename.current
        Column(Modifier.fillMaxWidth().onGloballyPositioned { list.value = it; listTop.floatValue = it.positionInWindow().y },
            verticalArrangement = Arrangement.spacedBy(2.dp)) {
            rows.forEach { row ->
                key(row.id) {
                    val editing = rename?.id == row.id
                    // Only the row being renamed sees the draft, so typing recomposes just that row.
                    LayerRow(row, images, hasGroups, editing, if (editing) rename.text else "", actions)
                }
            }
        }
    }
    @Composable fun blend(active: JSONObject, modifier: Modifier) {
        val value = ImagesBlendModes.forLayer(active.getString("blend"))?.let { stringResource(it.titleRes) }
            ?: active.getString("blend").let { if (it == "Pass Through") stringResource(R.string.images_blend_pass_through) else it }
        val labelled = stringResource(R.string.images_blend_value, value)
        Box(modifier) {
            // The value alone beside its icon, so it stays readable in the half-width slot ("Pass Through", "Hindurchwirken");
            // TalkBack still reads "Blend · value". A group's menu starts with Pass Through, its default.
            SenkoMenuButton(value, Icons.Outlined.Layers, modifier = Modifier.testTag("images.panel.layers.blend"),
                singleLine = true, spoken = labelled) { close ->
                ImagesBlendModes.menu(group = active.optString("kind") == "Group").forEach { blend ->
                    SenkoMenuItem(
                        stringResource(blend.titleRes),
                        onClick = { close(); model.run("layer.setProps", JSONObject().put("blend", blend.layer)) },
                        modifier = Modifier.testTag("images.panel.layers.blend.${blend.layer}"),
                        selected = active.getString("blend") == blend.layer,
                    )
                }
            }
        }
    }
    // images.panel.layers: the panel itself (Blend line to toolbar) on every layout, as on iOS; its rows scroller is
    // images.panel.layers.rows.
    Column(modifier.fillMaxWidth().testTag("images.panel.layers"), verticalArrangement = Arrangement.spacedBy(4.dp)) {
        if (active != null) Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(4.dp)) {
            // Blend gets the larger share: its value must stay readable ("Hindurchwirken"); the slider still has room.
            blend(active, Modifier.weight(1.4f))
            LayerOpacity(state, model, active, Modifier.weight(1f))
        }
        // Up to rowsMaxHeight, or what the panel's height leaves.
        Box((if (rowsMaxHeight.isSpecified) Modifier.heightIn(max = rowsMaxHeight) else Modifier.weight(1f, fill = false)).fillMaxWidth()) {
            Column(Modifier.fillMaxWidth().heightIn(min = LAYER_ROW_HEIGHT * minOf(rows.size, 3))
                .onGloballyPositioned { rowsScroller.viewport = it.boundsInWindow() }.verticalScroll(rowsScroll).testTag("images.panel.layers.rows")) { rowList() }
            ImagesScrollFade(rowsScroll.canScrollForward)
        }
        HorizontalDivider()
        Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceEvenly, verticalAlignment = Alignment.CenterVertically) {
            LayerActions(state, model, active, rows) { label, icon, tag, enabled, destructive, onClick ->
                // Icon only: TalkBack reads the label, and a long press or a pointer's hover shows it as a tooltip.
                // Colour roles as before: Delete layer red, the others secondary.
                SlidesTip(label) { tip -> SenkoIconButton(icon, label, onClick, selected = null, enabled = enabled, modifier = tip.testTag(tag),
                    tone = if (destructive) SenkoIconTone.Error else SenkoIconTone.Muted) }
            }
            AddMenu(state, model, onAddImage)
        }
    }
}

/** A Layers row's height (52dp name, 2dp spacing): the panel always shows at least three when there are. */
internal val LAYER_ROW_HEIGHT = ImagesEditorLayout.LAYER_ROW.dp

/** The selected layer's actions for the toolbar: Duplicate, Add/Remove mask, Group, Delete (TalkBack labels, tags). */
@Composable
private fun LayerActions(state: ImagesState, model: ImagesModel, active: JSONObject?, rows: List<ImagesLayerRow>,
                         button: @Composable (label: String, icon: ImageVector, tag: String, enabled: Boolean, destructive: Boolean, onClick: () -> Unit) -> Unit) {
    if (active == null) return
    val background = rows.firstOrNull { it.id == active.getLong("id") }?.isBackground == true
    val mask = active.optBoolean("hasMask")
    button(stringResource(R.string.images_duplicate), Icons.Outlined.ContentCopy, "images.layers.dup", !state.busy, false) { model.run("layer.duplicate") }
    button(stringResource(if (mask) R.string.images_remove_mask else R.string.images_add_mask), Icons.Outlined.FilterCenterFocus, "images.layers.mask", !state.busy, false) {
        model.run(if (mask) "layer.layerMask.delete" else "layer.layerMask.revealAll")
    }
    button(stringResource(R.string.images_group), Icons.Outlined.CreateNewFolder, "images.layers.group", !state.busy && !background, false) {
        model.run("layer.groupLayers", JSONObject().put("layer", active.getLong("id")))
    }
    button(stringResource(R.string.images_delete_action), Icons.Outlined.Delete, "images.layers.delete", !state.busy, true) { model.deleteActiveLayer() }
}

/** The document's active layer, wherever it sits in the tree. */
internal fun activeLayerJson(document: JSONObject?): JSONObject? {
    val id = document?.optLong("activeLayer") ?: return null
    fun find(array: org.json.JSONArray?): JSONObject? {
        if (array == null) return null
        for (i in 0 until array.length()) { val layer = array.getJSONObject(i); if (layer.getLong("id") == id) return layer; find(layer.optJSONArray("children"))?.let { return it } }
        return null
    }
    return find(document.optJSONArray("layers"))
}

/** The active layer's opacity: a live slider whose release is one `layer.setProps` against the identity it began on. */
@Composable
private fun LayerOpacity(state: ImagesState, model: ImagesModel, active: JSONObject, modifier: Modifier = Modifier) {
    var opacity by remember(active.getLong("id")) { mutableFloatStateOf(active.getDouble("opacity").toFloat()) }
    var dragging by remember(active.getLong("id")) { mutableStateOf(false) }
    var draftIdentity by remember(active.getLong("id")) { mutableStateOf<ImageIdentity?>(null) }
    LaunchedEffect(active.toString()) { if (!dragging) opacity = active.getDouble("opacity").toFloat() }
    val change: (Float) -> Unit = {
        if (!dragging) { dragging = true; draftIdentity = state.identity }
        opacity = it
    }
    val finished = {
        val expected = draftIdentity
        dragging = false
        if (expected != null) model.run("layer.setProps", JSONObject().put("layer", active.getLong("id")).put("opacity", opacity.toDouble()), draft = expected)
    }
    val label = stringResource(R.string.images_layer_opacity)
    val value = "${(opacity * 100).roundToInt()}%"
    // The slider and its value only, beside Blend (TalkBack still reads "Layer opacity").
    Row(modifier, verticalAlignment = Alignment.CenterVertically) {
        SenkoSliderRow(label, opacity.coerceIn(0f, 1f), change, 0f..1f, value, onValueChangeFinished = finished,
            modifier = Modifier.weight(1f), showsLabel = false, sliderTag = "images.panel.layers.opacity")
        Text(value, Modifier.padding(start = 4.dp).widthIn(min = 36.dp), style = MaterialTheme.typography.labelMedium, color = MaterialTheme.colorScheme.onSurfaceVariant, maxLines = 1)
    }
}

/** The Layers toolbar's + : icon only, like the actions beside it (TalkBack reads "Add"; a long press or hover shows it). */
@Composable
// style: exception (Style composition: a SenkoIconButton opening the one Add menu's SenkoMenus; draws no control look of its own)
private fun AddMenu(state: ImagesState, model: ImagesModel, onAddImage: (Boolean) -> Unit) {
    val label = stringResource(R.string.images_add)
    var open by remember { mutableStateOf(false) }
    Box {
        SlidesTip(label) { tip ->
            SenkoIconButton(Icons.Outlined.Add, label, { open = true }, selected = null, enabled = !state.busy && !model.formChangeWaits, modifier = tip.testTag("images.layers.add"), tone = SenkoIconTone.Ember)
        }
        ImagesAddMenus(state, model, onAddImage, open) { open = false }
    }
}

/**
 * The one Add menu: the canvas bar's + Add pill, the blank image's slot and the Layers panel's + all list these items, in
 * this order, from this definition: Image ▸ (Photos, Files), Empty layer, Text, Adjustment ▸ (the adjustment layers the
 * engine offers now), Group. Text opens the Text tool. iOS twin: ImagesAddMenu.swift (same ids; Image's two are
 * `images.addImage.photos/files` here, as they were).
 */
internal object ImagesAddMenu {
    sealed interface Action {
        data object Photo : Action
        data object File : Action
        data object Layer : Action
        data object Text : Action
        data class Adjustment(val kind: String) : Action
        data object Group : Action
    }

    /** One item: [spoken] is what TalkBack says when it differs from [title]; an item with [children] opens them. */
    data class Entry(val tag: String, @androidx.annotation.StringRes val title: Int, val icon: ImageVector,
                     @androidx.annotation.StringRes val spoken: Int? = null, val action: Action? = null, val children: List<Entry> = emptyList())

    /** The items. [enabledCommands]: the engine's enabled command ids; only those adjustment layers are listed. */
    fun entries(enabledCommands: Set<String>): List<Entry> = listOf(
        Entry("images.addImage", R.string.images_image, Icons.Outlined.AddPhotoAlternate, children = listOf(
            Entry("images.addImage.photos", R.string.images_from_photos, Icons.Outlined.PhotoLibrary, action = Action.Photo),
            Entry("images.addImage.files", R.string.images_from_files, Icons.Outlined.FileOpen, action = Action.File))),
        Entry("images.layers.add.layer", R.string.images_empty_layer, Icons.Outlined.CheckBoxOutlineBlank, spoken = R.string.images_add_layer, action = Action.Layer),
        Entry("images.layers.add.text", R.string.images_tool_text, Icons.Outlined.TextFields, action = Action.Text),
        Entry("images.layers.add.adjustment", R.string.images_layer_kind_adjustment, Icons.Outlined.Tune,
            children = imagesAdjustmentLayers.filter { "layer.newAdjustmentLayer.${it.kind}" in enabledCommands }
                .map { Entry("images.layers.add.${it.kind}", it.title, it.icon, action = Action.Adjustment(it.kind)) }),
        Entry("images.layers.add.group", R.string.images_group, Icons.Outlined.Folder, spoken = R.string.images_add_group, action = Action.Group),
    )

    fun entries(state: ImagesState): List<Entry> =
        entries(state.commands.filter { it.optBoolean("enabled", true) }.mapTo(HashSet()) { it.optString("id") })

    /** The engine command an action runs; null for Photos and Files (the editor's pickers) and Text (a tool). */
    fun command(action: Action): String? = when (action) {
        Action.Layer -> "layer.new.layer"
        Action.Group -> "layer.new.group"
        is Action.Adjustment -> "layer.newAdjustmentLayer.${action.kind}"
        Action.Photo, Action.File, Action.Text -> null
    }

    /** Runs [action]: the pickers through [onAddImage] (true: Photos), Text opens the Text tool, the rest are engine commands. */
    fun perform(action: Action, model: ImagesModel, onAddImage: (Boolean) -> Unit) {
        when (action) {
            Action.Photo -> onAddImage(true)
            Action.File -> onAddImage(false)
            Action.Text -> model.inspector(ImagesTools.Inspector.TEXT)
            else -> command(action)?.let { model.run(it) }
        }
    }
}

/**
 * The Add menu's popups ([ImagesAddMenu.entries]), anchored to the caller's Box: [open] shows the first level; Image and
 * Adjustment open their own. Everything is disabled while the model is busy.
 */
@Composable
internal fun ImagesAddMenus(state: ImagesState, model: ImagesModel, onAddImage: (Boolean) -> Unit, open: Boolean, onDismiss: () -> Unit) {
    var submenu by remember { mutableStateOf<String?>(null) }
    val entries = ImagesAddMenu.entries(state)
    @Composable fun item(entry: ImagesAddMenu.Entry, close: () -> Unit) {
        val spoken = entry.spoken?.let { stringResource(it) }
        val parent = entry.action == null
        SenkoMenuItem(stringResource(entry.title), onClick = {
            close()
            if (parent) submenu = entry.tag else entry.action?.let { ImagesAddMenu.perform(it, model, onAddImage) }
        }, modifier = Modifier.then(if (spoken != null) Modifier.semantics { contentDescription = spoken } else Modifier).testTag(entry.tag),
            icon = entry.icon, enabled = !state.busy && (!parent || entry.children.isNotEmpty()),
            trailing = if (parent) SenkoMenuTrailing.Submenu else null)
    }
    SenkoMenu(open, onDismiss) { entries.forEach { item(it, onDismiss) } }
    entries.filter { it.action == null }.forEach { parent ->
        SenkoMenu(submenu == parent.tag, { submenu = null }) { parent.children.forEach { item(it) { submenu = null } } }
    }
}

/**
 * One Layers row (mockup 2): eye · indent and disclosure · thumbnail · name and summary · a lock (Background, locked) and
 * the drag handle. The selected row takes the primary fill and outline; a tap on its name renames it in place. Its drop
 * edge and drag state are derived per row and its drag offset is applied at layout, so a drag frame recomposes nothing.
 */
@Composable
private fun LayerRow(row: ImagesLayerRow, images: State<Map<Long, ImageBitmap>>, hasGroups: Boolean, renaming: Boolean, draft: String, actions: LayerRowActions) {
    val primary = MaterialTheme.colorScheme.primary
    val muted = MaterialTheme.colorScheme.onSurfaceVariant
    val shape = RoundedCornerShape(SenkoRadius.md)
    val dropEdge by remember(row.id) { derivedStateOf { actions.drag()?.takeIf { it.target == row.id }?.edge } }
    val dragging by remember(row.id) { derivedStateOf { actions.drag()?.id == row.id } }
    val thumbnail by remember(row.id, images) { derivedStateOf { images.value[row.id] } }
    Row(Modifier.fillMaxWidth().zIndex(if (dragging) 1f else 0f).onGloballyPositioned { actions.frame(row.id, it) }
        .offset { IntOffset(0, (actions.drag()?.takeIf { it.id == row.id }?.offset ?: 0f).roundToInt()) }
        .then(if (dragging) Modifier.background(MaterialTheme.colorScheme.surfaceContainerHighest, shape) else Modifier)
        .then(if (row.selected) Modifier.background(primary.copy(alpha = .12f), shape).border(SenkoBorder.regular, primary.copy(alpha = .35f), shape) else Modifier)
        .then(when (dropEdge) {
            ImagesLayerDropEdge.INTO -> Modifier.border(SenkoBorder.strong, primary, shape)
            ImagesLayerDropEdge.ABOVE, ImagesLayerDropEdge.BELOW -> Modifier.drawDropLine(primary, dropEdge == ImagesLayerDropEdge.ABOVE)
            null -> Modifier
        })
        .padding(end = 4.dp), verticalAlignment = Alignment.CenterVertically) {
        SenkoIconButton(if (row.visible) Icons.Outlined.Visibility else Icons.Outlined.VisibilityOff,
            stringResource(if (row.visible) R.string.images_hide_named else R.string.images_show_named, row.name), { actions.toggleVisible(row) },
            selected = null, modifier = Modifier.testTag("images.layers.eye.${row.id}"), tone = if (row.visible) SenkoIconTone.Ink else SenkoIconTone.Muted)
        if (row.depth > 0) Spacer(Modifier.width(16.dp * row.depth))
        if (row.isGroup) {
            val label = stringResource(if (row.expanded) R.string.images_collapse else R.string.images_expand)
            Box(Modifier.size(48.dp).clip(shape).clickable { actions.toggleCollapsed(row.id) }
                .semantics { contentDescription = label; stateDescription = row.name }.testTag("images.layers.disclosure.${row.id}"),
                contentAlignment = Alignment.Center) {
                Icon(Icons.AutoMirrored.Outlined.KeyboardArrowRight, null, Modifier.size(SenkoIconSize.control).rotate(if (row.expanded) 90f else 0f), tint = muted)
            }
        } else if (hasGroups) Spacer(Modifier.width(48.dp))
        LayerThumbnail(thumbnail, row.kind == "Adjustment")
        Spacer(Modifier.width(8.dp))
        Box(Modifier.weight(1f)) {
            if (renaming) RenameField(draft, actions.draft, actions.commitRename, actions.cancelRename, actions.focus)
            else NameButton(row, actions)
        }
        // The lock is a 48-dp box that says what it is (not a button: it only reports the layer's lock).
        if (row.locked) {
            val locked = stringResource(R.string.images_locked)
            Box(Modifier.size(48.dp).semantics { contentDescription = locked }.testTag("images.layers.lock.${row.id}"), contentAlignment = Alignment.Center) {
                Icon(Icons.Outlined.Lock, null, Modifier.size(SenkoIconSize.inline), tint = muted)
            }
        }
        if (!row.isBackground) {
            val handle = remember { CoordinatesBox() }
            Box(Modifier.size(48.dp).onGloballyPositioned { handle.value = it }
                .pointerInput(row.id, actions) {
                    fun windowY(offset: Offset) = handle.value?.takeIf { it.isAttached }?.localToWindow(offset)?.y ?: offset.y
                    detectDragGestures(onDragStart = { actions.dragStarted(row.id, windowY(it)) }, onDragEnd = { actions.dragEnded() },
                        onDragCancel = { actions.dragCancelled() }, onDrag = { change, _ -> change.consume(); actions.dragMoved(windowY(change.position)) })
                }.testTag("images.layers.handle.${row.id}"), contentAlignment = Alignment.Center) {
                Icon(Icons.Outlined.DragHandle, null, tint = muted)
            }
        }
    }
}


/** A layer row's name area is at least this tall (two lines of name and summary). */
private val LAYER_NAME_MIN_HEIGHT = 52.dp

/**
 * The row's name and summary: a tap selects the layer, a tap on the selected one renames it. TalkBack: Rename, Move Up,
 * Move Down; the moves are worked out when TalkBack asks (not per composition) and hidden when refused.
 */
@Composable
private fun NameButton(row: ImagesLayerRow, actions: LayerRowActions) {
    val summary = layerSummary(row)
    val rename = stringResource(R.string.editor_rename)
    val up = stringResource(R.string.images_move_up); val down = stringResource(R.string.images_move_down)
    Column(Modifier.fillMaxWidth().heightIn(min = LAYER_NAME_MIN_HEIGHT).clip(RoundedCornerShape(SenkoRadius.md)).clickable { actions.tapName(row) }
        .semantics(mergeDescendants = true) {
            selected = row.selected
            val rows = actions.rows()
            fun step(to: Pair<Int, ImagesLayerDropEdge>?, label: String) = to?.let { (index, edge) ->
                val target = rows[index].id
                CustomAccessibilityAction(label) { actions.step(row.id, target, edge); true }
            }
            customActions = listOfNotNull(
                if (row.selected) CustomAccessibilityAction(rename) { actions.tapName(row); true } else null,
                step(ImagesLayerTree.moveUp(row.id, rows), up),
                step(ImagesLayerTree.moveDown(row.id, rows), down))
        }.testTag("images.layers.row.${row.id}"), verticalArrangement = Arrangement.Center) {
        Text(row.name, maxLines = 1, overflow = TextOverflow.Ellipsis, style = MaterialTheme.typography.bodyMedium,
            color = if (row.visible) MaterialTheme.colorScheme.onSurface else MaterialTheme.colorScheme.onSurfaceVariant)
        Text(summary, maxLines = 1, overflow = TextOverflow.Ellipsis, style = MaterialTheme.typography.labelSmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
    }
}

/** "Pixel · Multiply · 60%", localized. */
@Composable
private fun layerSummary(row: ImagesLayerRow): String {
    val kinds = mapOf("Pixel" to R.string.images_layer_kind_pixel, "Group" to R.string.images_group, "Adjustment" to R.string.images_layer_kind_adjustment,
        "Fill" to R.string.images_param_fill, "Type" to R.string.images_tool_text, "Shape" to R.string.images_param_shape, "Smart Object" to R.string.images_layer_kind_smart)
    val kind = kinds[row.kind]?.let { stringResource(it) } ?: row.kind
    val blend = row.blend?.let { value -> ImagesBlendModes.forLayer(value)?.let { stringResource(it.titleRes) } ?: value }
    val join = stringResource(R.string.images_summary_join)
    val locale = androidx.compose.ui.platform.LocalConfiguration.current.locales[0]
    return ImagesLayerTree.summary(row, kind = { kind }, blend = { blend ?: it },
        percent = { java.text.NumberFormat.getPercentInstance(locale).format(it / 100.0) }, join = { a, b -> String.format(join, a, b) })
}

/**
 * The inline rename: Done (or Enter) commits, Esc cancels; an empty name is refused by the model. Losing focus does not
 * end it: a transient blur (a menu, the keyboard, a posture or layout change) leaves the rename open while the panel is on
 * screen. It also ends on a tap on another row or the canvas, another tool, the panel going away and Done (the model's
 * and the editor's, iOS twin: ImagesLayersPanel's rename ownership).
 */
@Composable
// style: exception (Style composition: the inline SenkoField with the rename's focus, Done and Esc; draws no control look of its own)
private fun RenameField(draft: String, onDraft: (String) -> Unit, commit: () -> Unit, cancel: () -> Unit, onFocus: (Boolean) -> Unit) {
    val focus = remember { FocusRequester() }
    LaunchedEffect(Unit) { focus.requestFocus() }
    SenkoField(stringResource(R.string.images_layer_name), draft, onDraft, showsLabel = false,
        keyboardOptions = KeyboardOptions(imeAction = ImeAction.Done), keyboardActions = KeyboardActions(onDone = { commit() }),
        modifier = Modifier.focusRequester(focus).onFocusChanged { onFocus(it.isFocused) }
            .onPreviewKeyEvent { if (it.type == KeyEventType.KeyDown && it.key == Key.Escape) { cancel(); true } else false }
            .testTag("images.layers.rename"))
}

/** A layer's thumbnail ([side], 40dp in the rows) on a checkerboard (radius 6, 4 under 40dp); an adjustment layer shows a symbol instead. */
@Composable
internal fun LayerThumbnail(image: ImageBitmap?, adjustment: Boolean, side: Dp = 40.dp) {
    // The layer's own pixels, framed by the hairline edge: radius 4 under 40dp, 8 from 40dp (the radius table's 6 → 8).
    val radius = if (side < 40.dp) SenkoRadius.xs else SenkoRadius.sm
    val shape = RoundedCornerShape(radius)
    Box(Modifier.size(side).clip(shape).border(SenkoBorder.hairline, MaterialTheme.colorScheme.outlineVariant, shape), contentAlignment = Alignment.Center) {
        if (adjustment) {
            Box(Modifier.matchParentSize().background(MaterialTheme.colorScheme.surfaceContainerHigh))
            Icon(Icons.Outlined.Tune, null, Modifier.size(minOf(SenkoIconSize.control, side * 0.6f)), tint = MaterialTheme.colorScheme.onSurfaceVariant)
        } else {
            // The canvas's checkerboard pair, in 4 dp squares.
            val palette = ImagesCanvasStyle.palette()
            Canvas(Modifier.matchParentSize()) {
                val cell = ImagesCanvasStyle.THUMBNAIL_SQUARE_DP.dp.toPx()
                drawRect(palette.checkerA)
                var y = 0; var top = 0f
                while (top < size.height) {
                    var x = 0; var left = 0f
                    while (left < size.width) {
                        if ((x + y) % 2 == 0) drawRect(palette.checkerB, Offset(left, top), Size(cell, cell))
                        x++; left += cell
                    }
                    y++; top += cell
                }
            }
            if (image != null) Image(image, null, Modifier.matchParentSize(), contentScale = ContentScale.Fit)
        }
    }
}

/** The drop indicator above or below a row: a 2dp line in [color]. */
private fun Modifier.drawDropLine(color: Color, above: Boolean) = this.then(Modifier.drawWithContent {
    drawContent()
    val stroke = 2.dp.toPx()
    val y = if (above) 0f else size.height - stroke
    drawRect(color, Offset(0f, y), Size(size.width, stroke))
})
