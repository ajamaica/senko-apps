package com.usesenko.app.images.ui

import androidx.compose.material.icons.outlined.KeyboardArrowDown
import com.usesenko.app.ui.theme.SenkoControl
import com.usesenko.app.ui.theme.SenkoIconSize
import com.usesenko.app.ui.theme.SenkoRadius
import com.usesenko.app.ui.components.SenkoSliderRow
import com.usesenko.app.ui.components.SenkoChip
import com.usesenko.app.ui.components.SenkoIconButton
import com.usesenko.app.ui.components.SenkoMenu
import com.usesenko.app.ui.components.SenkoMenuDivider
import androidx.annotation.StringRes
import androidx.compose.foundation.ExperimentalFoundationApi
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.combinedClickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.RowScope
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.sizeIn
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.Add
import androidx.compose.material.icons.outlined.AspectRatio
import androidx.compose.material.icons.outlined.Straighten
import androidx.compose.material.icons.outlined.Layers
import androidx.compose.material.icons.outlined.CheckBoxOutlineBlank
import androidx.compose.material.icons.outlined.Check
import androidx.compose.material.icons.outlined.FileOpen
import androidx.compose.material.icons.outlined.FitScreen
import androidx.compose.material.icons.outlined.PhotoLibrary
import androidx.compose.material.icons.outlined.Search
import androidx.compose.material.icons.outlined.TextFields
import androidx.compose.material.icons.outlined.ZoomIn
import androidx.compose.material.icons.outlined.ZoomOut
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.LocalContentColor
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.stateDescription
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Density
import androidx.compose.ui.unit.dp
import com.usesenko.app.R
import com.usesenko.app.images.ImagesEditorLayout
import com.usesenko.app.images.ImagesLayoutMode
import com.usesenko.app.images.ImagesModel
import com.usesenko.app.images.ImagesState
import com.usesenko.app.images.ImagesTools
import org.json.JSONArray
import org.json.JSONObject
import java.util.Locale
import kotlin.math.abs
import kotlin.math.log2
import kotlin.math.min
import kotlin.math.pow
import com.usesenko.app.ui.components.SenkoMenuItem

/** The bar's pure rules. iOS twin: ImagesCanvasBarRules in ImagesCanvasBar.swift (same thresholds). */
object ImagesCanvasBarRules {
    enum class Arrangement {
        /** One row: + Add, the chip with the layer's name, the percentage, Fit. */
        ROW,
        /** One row on a narrow phone: the chip is its thumbnail and chevron. */
        ROW_NO_NAME,
        /** Large text: + Add and the chip (no name) on one row, the percentage and Fit on a second. */
        STACKED;

        val showsName: Boolean get() = this == ROW
    }

    /** The wide bar by its width: the slider from 420dp, Zoom out and Zoom in as buttons from 280dp; below that the percentage's menu holds them. */
    enum class WideArrangement { FULL, NO_SLIDER, MINIMAL }

    /**
     * Whether the bar shows: always, except on a phone while Layers is open (the chip that opens Layers is redundant then,
     * the panel has its own +, and the canvas gets its room back). Wide and tabletop always show it. iOS twin: the same rule.
     */
    fun shows(mode: ImagesLayoutMode, inspector: ImagesTools.Inspector): Boolean =
        !(mode == ImagesLayoutMode.COMPACT && inspector == ImagesTools.Inspector.LAYERS)

    /** The bar's single-row height (dp); a stacked bar is two rows of it. */
    const val HEIGHT_DP = 48f
    /** Below this width (dp) the chip drops the layer's name. */
    const val NAME_MIN_WIDTH_DP = 340f

    fun arrangement(widthDp: Float, largeFont: Boolean): Arrangement = when {
        largeFont -> Arrangement.STACKED
        widthDp < NAME_MIN_WIDTH_DP -> Arrangement.ROW_NO_NAME
        else -> Arrangement.ROW
    }

    fun wideArrangement(widthDp: Float): WideArrangement = when {
        widthDp >= 420f -> WideArrangement.FULL
        widthDp >= 280f -> WideArrangement.NO_SLIDER
        else -> WideArrangement.MINIMAL
    }

    /** The chip's title: the selected layer's name, null with none (the chip then reads "Layers"). */
    fun chipTitle(layerName: String?): String? = layerName?.takeIf { it.isNotEmpty() }

    /** + Add is filled ember while the image is blank (the slot's rule), tinted afterwards. */
    fun addFilled(blank: Boolean): Boolean = blank

    /**
     * A tap on the percentage: fitted (zoom 1, no pan) goes to 100% (one image pixel per dp); anywhere else back to Fit
     * (zoom 1; the caller also zeroes the pan).
     */
    fun percentTap(zoom: Float, panX: Float, panY: Float, fitScale: Float): Float {
        val fitted = zoom == 1f && panX == 0f && panY == 0f
        return if (fitted) ImagesCanvasZoom.zoom(ImagesCanvasZoom.Step.PERCENT_100, zoom, fitScale) else 1f
    }
}

/**
 * The bar under the canvas (the canvas and it are one rounded panel; the editor draws the hairline between them). Phone
 * and tabletop: + Add (the one Add menu), the layer chip (the selected layer's thumbnail, name and a chevron; opens
 * Layers), then the zoom as a percentage of actual pixels (tap: Fit ↔ 100%; long press: Fit, 50%, 100%, 200%, Zoom in,
 * Zoom out) and Fit. Wide: the selected layer's thumbnail and name as plain text (Layers is always open there), then Zoom
 * out, a zoom slider, Zoom in, the percentage and Fit; no + Add (Properties and Layers hold it). `surface`, 48dp high,
 * 48dp targets. iOS twin: ImagesCanvasBar.swift (same tags).
 */
@Composable
internal fun ImagesCanvasBar(state: ImagesState, model: ImagesModel, wide: Boolean, onAddImage: (Boolean) -> Unit, modifier: Modifier = Modifier) {
    val active = remember(state.document) { activeLayerJson(state.document) }
    val id = active?.optLong("id")
    val adjustment = active?.optString("kind") == "Adjustment"
    val revision = state.identity?.revision ?: 0L
    // The chip's thumbnail: the Layers panel asks for its rows' only while it is open.
    LaunchedEffect(id, adjustment, revision) { if (id != null && !adjustment) model.thumbnails.include(id, revision) }
    val images by model.thumbnails.images.collectAsState()
    val layer = BarLayer(ImagesCanvasBarRules.chipTitle(active?.optString("name")) ?: stringResource(R.string.images_tool_layers),
        id?.let { images[it] }, adjustment)
    val largeFont = ImagesEditorLayout.largeFont(LocalDensity.current.fontScale)
    BoxWithConstraints(modifier.fillMaxWidth().background(MaterialTheme.colorScheme.surface).testTag("images.bar")) {
        val width = maxWidth.value
        if (wide) Capped {
            val arrangement = ImagesCanvasBarRules.wideArrangement(width)
            Row(Modifier.fillMaxWidth().height(ImagesCanvasBarRules.HEIGHT_DP.dp).padding(horizontal = 8.dp), verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(4.dp)) {
                if (arrangement == ImagesCanvasBarRules.WideArrangement.MINIMAL) {
                    Spacer(Modifier.weight(1f))
                    Percent(model, stepsInMenu = true)
                } else {
                    LayerLabel(layer, Modifier.weight(1f))
                    ZoomStep(model, ImagesCanvasZoom.Step.OUT)
                    if (arrangement == ImagesCanvasBarRules.WideArrangement.FULL) ZoomSlider(model)
                    ZoomStep(model, ImagesCanvasZoom.Step.IN)
                    Percent(model, stepsInMenu = false)
                }
                FitButton(model)
            }
        } else when (val arrangement = ImagesCanvasBarRules.arrangement(width, largeFont)) {
            // Large text: two rows of 48dp at least, the text at its full size.
            ImagesCanvasBarRules.Arrangement.STACKED -> Column(Modifier.fillMaxWidth().padding(horizontal = 8.dp, vertical = 2.dp)) {
                Row(Modifier.fillMaxWidth().heightIn(min = ImagesCanvasBarRules.HEIGHT_DP.dp), verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    AddPill(state, model, onAddImage)
                    Chip(state, model, layer, showsName = false)
                }
                Row(Modifier.fillMaxWidth().heightIn(min = ImagesCanvasBarRules.HEIGHT_DP.dp), verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(4.dp, Alignment.End)) {
                    Percent(model, stepsInMenu = true)
                    FitButton(model)
                }
            }
            else -> Capped {
                Row(Modifier.fillMaxWidth().height(ImagesCanvasBarRules.HEIGHT_DP.dp).padding(horizontal = 8.dp), verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    AddPill(state, model, onAddImage)
                    // The chip takes what it needs of the room between Add and the zoom (truncating the name), leading.
                    Box(Modifier.weight(1f)) { Chip(state, model, layer, showsName = arrangement.showsName) }
                    Row(verticalAlignment = Alignment.CenterVertically) { Percent(model, stepsInMenu = true); FitButton(model) }
                }
            }
        }
    }
}

/** The selected layer as the bar shows it: its name (or "Layers"), thumbnail and whether it is an adjustment layer. */
private data class BarLayer(val name: String, val thumbnail: androidx.compose.ui.graphics.ImageBitmap?, val adjustment: Boolean)

/** The bar's text stops growing at this font scale (glyphs are fixed dp), as the canvas toolbar's; stacked bars don't cap. */
@Composable
private fun Capped(content: @Composable () -> Unit) {
    val density = LocalDensity.current
    CompositionLocalProvider(LocalDensity provides Density(density.density, min(density.fontScale, 1.3f)), content = content)
}

/** + Add: filled ember with its own text colour while the image is blank, raised with ember text afterwards; 32dp high in a 48dp target. */
@Composable
private fun AddPill(state: ImagesState, model: ImagesModel, onAddImage: (Boolean) -> Unit) {
    val filled = ImagesCanvasBarRules.addFilled(state.blank)
    val scheme = MaterialTheme.colorScheme
    val enabled = !state.busy
    val tint = (if (filled) scheme.onPrimary else scheme.primary).let { if (enabled) it else it.copy(alpha = .38f) }
    val shape = RoundedCornerShape(50)
    var open by remember { mutableStateOf(false) }
    Box {
        Row(Modifier.heightIn(min = 48.dp).clip(shape).clickable(enabled = enabled, role = Role.Button) { open = true }.padding(vertical = 8.dp)
            .background(if (filled) scheme.primary else scheme.surfaceContainerHigh, shape).heightIn(min = 32.dp).padding(start = 10.dp, end = 14.dp)
            .testTag("images.bar.add"), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(4.dp)) {
            Icon(Icons.Outlined.Add, null, Modifier.size(SenkoIconSize.control), tint = tint)
            Text(stringResource(R.string.images_add), color = tint, maxLines = 1, softWrap = false, style = MaterialTheme.typography.labelLarge,
                fontWeight = FontWeight.SemiBold)
        }
        ImagesAddMenus(state, model, onAddImage, open) { open = false }
    }
}

/**
 * The selected layer's chip: opens (or closes) Layers. Without the name it is the thumbnail and chevron; TalkBack still
 * reads the layer's name.
 */
@Composable
// style: exception (Style composition: a SenkoChip with the layer's thumbnail as its leading content and a chevron; draws no control look of its own)
private fun Chip(state: ImagesState, model: ImagesModel, layer: BarLayer, showsName: Boolean, modifier: Modifier = Modifier) {
    val open = state.inspector == ImagesTools.Inspector.LAYERS
    SenkoChip(layer.name, null, selected = open, onClick = { model.inspector(if (open) ImagesTools.Inspector.NONE else ImagesTools.Inspector.LAYERS) },
        // TalkBack reads the layer's name as the chip's description whether or not the name is drawn (as before).
        modifier = modifier.semantics { contentDescription = layer.name }.testTag("images.bar.layer"), leading = { LayerThumbnail(layer.thumbnail, layer.adjustment, side = LAYER_THUMB) },
        trailing = Icons.Outlined.KeyboardArrowDown, showsLabel = showsName, onClickLabel = stringResource(R.string.images_open_layers))
}

/** The bar's layer thumbnail (content: the layer itself, not a glyph). */
private val LAYER_THUMB = 24.dp

/** Wide: the selected layer's thumbnail and name, not a button (Layers is always open beside it). */
@Composable
private fun LayerLabel(layer: BarLayer, modifier: Modifier) {
    Row(modifier.semantics(mergeDescendants = true) {}.testTag("images.bar.layer"), verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(8.dp)) {
        LayerThumbnail(layer.thumbnail, layer.adjustment, side = LAYER_THUMB)
        Text(layer.name, color = MaterialTheme.colorScheme.onSurface, maxLines = 1, overflow = TextOverflow.Ellipsis,
            style = MaterialTheme.typography.labelLarge, fontWeight = FontWeight.Medium)
    }
}

/**
 * The percentage in a small tabular-figure raised box. Tap: Fit ↔ 100%; long press: the presets and, when the bar has no
 * Zoom in and Zoom out buttons ([stepsInMenu]), those too (same tags as the old floating zoom control).
 */
@OptIn(ExperimentalFoundationApi::class)
@Composable
private fun Percent(model: ImagesModel, stepsInMenu: Boolean) {
    var menu by remember { mutableStateOf(false) }
    val locale = LocalConfiguration.current.locales[0]
    val zoom = model.canvasZoom; val fitScale = model.canvasFitScale; val fitted = model.canvasFitted
    val percent = ImagesCanvasZoom.percent(zoom, fitScale, locale)
    val label = stringResource(R.string.images_zoom)
    val toggle = stringResource(R.string.images_zoom_toggle)
    val more = stringResource(R.string.images_zoom_levels)
    val scheme = MaterialTheme.colorScheme
    Box {
        Box(Modifier.sizeIn(minWidth = SenkoControl.hitArea, minHeight = SenkoControl.hitArea).clip(RoundedCornerShape(SenkoRadius.sm))
            .combinedClickable(onClickLabel = toggle, onLongClickLabel = more, role = Role.Button, onLongClick = { menu = true }) {
                model.canvasZoom = ImagesCanvasBarRules.percentTap(model.canvasZoom, model.canvasPanX, model.canvasPanY, model.canvasFitScale)
                model.canvasPanX = 0f; model.canvasPanY = 0f
            }
            .semantics { contentDescription = label; stateDescription = percent }.testTag("images.canvas.tool.zoom"), contentAlignment = Alignment.Center) {
            Text(percent, Modifier.background(scheme.surfaceContainerHigh, RoundedCornerShape(SenkoRadius.sm)).padding(horizontal = 8.dp, vertical = 4.dp).clearAndSetSemantics {},
                color = scheme.onSurface, maxLines = 1, softWrap = false, fontWeight = FontWeight.SemiBold,
                style = MaterialTheme.typography.labelMedium.merge(TextStyle(fontFeatureSettings = "tnum")))
        }
        SenkoMenu(menu, { menu = false }) {
            @Composable fun item(step: ImagesCanvasZoom.Step, tag: String, title: String, current: Boolean, enabled: Boolean = true) =
                SenkoMenuItem(
                    title,
                    onClick = { menu = false; model.zoom(step) },
                    modifier = Modifier.testTag(tag),
                    icon = zoomIcon(step),
                    selected = current,
                    enabled = enabled,
                )
            // The bar's own Fit button is images.zoom.fit; this row has its own tag so the two never clash.
            item(ImagesCanvasZoom.Step.FIT, "images.zoom.menu.fit", stringResource(R.string.images_fit_to_screen), fitted)
            listOf(ImagesCanvasZoom.Step.PERCENT_50, ImagesCanvasZoom.Step.PERCENT_100, ImagesCanvasZoom.Step.PERCENT_200).forEach { step ->
                val preset = step.preset ?: 1f
                item(step, step.tag, ImagesCanvasZoom.percent(preset, locale), !fitted && abs(fitScale * zoom - preset) < 0.005f)
            }
            if (stepsInMenu) {
                SenkoMenuDivider()
                item(ImagesCanvasZoom.Step.IN, ImagesCanvasZoom.Step.IN.tag, stringResource(R.string.images_zoom_in), false, enabled = zoom < ImagesCanvasZoom.MAX)
                item(ImagesCanvasZoom.Step.OUT, ImagesCanvasZoom.Step.OUT.tag, stringResource(R.string.images_zoom_out), false, enabled = zoom > ImagesCanvasZoom.MIN)
            }
        }
    }
}

/** Fit: icon only (the board), described "Fit to screen". */
@Composable
// style: exception (Style composition: a SenkoIconButton with Photos' tag; draws no control look of its own)
private fun FitButton(model: ImagesModel) =
    SenkoIconButton(Icons.Outlined.FitScreen, stringResource(R.string.images_fit_to_screen), { model.zoom(ImagesCanvasZoom.Step.FIT) }, selected = null,
        modifier = Modifier.testTag(ImagesCanvasZoom.Step.FIT.tag))

/** Wide: Zoom out and Zoom in beside the slider. */
@Composable
private fun ZoomStep(model: ImagesModel, step: ImagesCanvasZoom.Step) {
    val zoomIn = step == ImagesCanvasZoom.Step.IN
    val enabled = if (zoomIn) model.canvasZoom < ImagesCanvasZoom.MAX else model.canvasZoom > ImagesCanvasZoom.MIN
    SenkoIconButton(if (zoomIn) Icons.Outlined.ZoomIn else Icons.Outlined.ZoomOut, stringResource(if (zoomIn) R.string.images_zoom_in else R.string.images_zoom_out),
        { model.zoom(step) }, selected = null, enabled = enabled, modifier = Modifier.testTag(step.tag))
}

/** Wide: the zoom over 0.25…16 on a log scale (each step of the track doubles it), read out as the percentage. */
@Composable
// style: exception (Style composition: the bare SenkoSliderRow, Photos' tag and log scale, its width the bar's layout width ZOOM_SLIDER_WIDTH; draws no control look of its own)
private fun ZoomSlider(model: ImagesModel) {
    val label = stringResource(R.string.images_zoom)
    val percent = ImagesCanvasZoom.percent(model.canvasZoom, model.canvasFitScale, LocalConfiguration.current.locales[0])
    SenkoSliderRow(label, log2(ImagesCanvasZoom.clamp(model.canvasZoom)), { model.canvasZoom = ImagesCanvasZoom.clamp(2f.pow(it)) },
        log2(ImagesCanvasZoom.MIN)..log2(ImagesCanvasZoom.MAX), percent,
        modifier = Modifier.width(ZOOM_SLIDER_WIDTH), showsLabel = false, sliderTag = "images.zoom.slider")
}

/** The wide bar's zoom slider width: a layout width (the bar's room for the track), not a control metric. */
private val ZOOM_SLIDER_WIDTH = 112.dp

/** A zoom menu row's icon. */
internal fun zoomIcon(step: ImagesCanvasZoom.Step): ImageVector = when (step) {
    ImagesCanvasZoom.Step.FIT -> Icons.Outlined.FitScreen
    ImagesCanvasZoom.Step.PERCENT_50, ImagesCanvasZoom.Step.OUT -> Icons.Outlined.ZoomOut
    ImagesCanvasZoom.Step.PERCENT_100 -> Icons.Outlined.Search
    else -> Icons.Outlined.ZoomIn
}

/** The image's size as the header shows it ("W × H px", the locale's digits): the one formatter the header and Properties use. */
@Composable
internal fun imagesSizeText(width: Int, height: Int): String =
    ImagesNoToolPane.sizeText(stringResource(R.string.editor_dimensions), width, height, LocalConfiguration.current.locales[0])

/**
 * Properties with no tool open (the wide panel, and a fold's flat half): **Add** — Photos, Files, Layer, Text as four
 * tiles that do what the shared Add menu's items do ([ImagesAddMenu.perform]) — and **Image** — its size, its layer count
 * and an Image Size… row that opens the image size form. The phone shows nothing here. iOS twin: ImagesNoToolPane.swift
 * (the tiles' tags are `images.properties.add.*`, apart from the Add menu's items).
 */
internal object ImagesNoToolPane {
    data class Tile(val tag: String, @StringRes val title: Int, val icon: ImageVector, val action: ImagesAddMenu.Action)

    /** The Add tiles in order, each with the Add menu item's icon for the same action. */
    val tiles = listOf(
        Tile("images.properties.add.photos", R.string.images_from_photos, Icons.Outlined.PhotoLibrary, ImagesAddMenu.Action.Photo),
        Tile("images.properties.add.files", R.string.images_from_files, Icons.Outlined.FileOpen, ImagesAddMenu.Action.File),
        Tile("images.properties.add.layer", R.string.images_param_layer, Icons.Outlined.CheckBoxOutlineBlank, ImagesAddMenu.Action.Layer),
        Tile("images.properties.add.text", R.string.images_tool_text, Icons.Outlined.TextFields, ImagesAddMenu.Action.Text),
    )

    /** Every layer, those inside groups included. */
    fun layerCount(document: JSONObject?): Int {
        fun count(array: JSONArray?): Int = if (array == null) 0 else (0 until array.length()).sumOf { 1 + count(array.getJSONObject(it).optJSONArray("children")) }
        return count(document?.optJSONArray("layers"))
    }

    /** [template] (`editor_dimensions`, "%1$d × %2$d px") filled in [locale], as Resources.getString formats it. */
    fun sizeText(template: String, width: Int, height: Int, locale: Locale): String = String.format(locale, template, width, height)

    /** The pane stands in for an open tool's controls only on the wide layout's Properties and a fold's flat half. */
    fun shows(mode: ImagesLayoutMode, inspector: ImagesTools.Inspector): Boolean =
        inspector == ImagesTools.Inspector.NONE && mode != ImagesLayoutMode.COMPACT
}

@Composable
internal fun ImagesNoToolPane(state: ImagesState, model: ImagesModel, onAddImage: (Boolean) -> Unit, onImageSize: () -> Unit, modifier: Modifier = Modifier) {
    val enabled = !state.busy
    val scheme = MaterialTheme.colorScheme
    val shape = RoundedCornerShape(SenkoRadius.md)
    Column(modifier.fillMaxWidth().testTag("images.inspector.none"), verticalArrangement = Arrangement.spacedBy(8.dp)) {
        Section(stringResource(R.string.images_add))
        ImagesNoToolPane.tiles.chunked(2).forEach { row ->
            Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                row.forEach { tile -> Tile(tile, enabled) { ImagesAddMenu.perform(tile.action, model, onAddImage) } }
            }
        }
        Section(stringResource(R.string.images_image), Modifier.padding(top = 8.dp))
        Column(Modifier.fillMaxWidth().clip(shape).background(scheme.surfaceContainerHigh, shape)) {
            val preview = state.preview
            // The shared list row (as Effects and More): Size and Layers are values (no chevron, not buttons); only
            // Image Size… opens something.
            Value(Icons.Outlined.Straighten, stringResource(R.string.images_param_size), preview?.let { imagesSizeText(it.width, it.height) } ?: "—", "images.image.size")
            Divider()
            Value(Icons.Outlined.Layers, stringResource(R.string.images_tool_layers), ImagesNoToolPane.layerCount(state.document).let {
                java.text.NumberFormat.getIntegerInstance(LocalConfiguration.current.locales[0]).format(it) }, "images.image.layers")
            Divider()
            ImagesListRow(Icons.Outlined.AspectRatio, stringResource(R.string.images_image_size_menu),
                Modifier.testTag("images.image.resize"), iconTint = scheme.primary,
                enabled = enabled && preview != null, onClick = onImageSize, inset = 12.dp)
        }
    }
}

/** The hairline between the Image rows, from the rows' text (past the icon). */
@Composable
private fun Divider() = HorizontalDivider(Modifier.padding(start = (12f + ImagesListRowRules.ICON_DP + 10f).dp), color = MaterialTheme.colorScheme.outlineVariant)

/** A group's name: small, secondary, as the panel's other section labels. */
@Composable
private fun Section(title: String, modifier: Modifier = Modifier) =
    Text(title, modifier.semantics { heading() }, style = MaterialTheme.typography.labelMedium, fontWeight = FontWeight.SemiBold,
        color = MaterialTheme.colorScheme.onSurfaceVariant)

/** An Add tile: a raised rounded tile, the ember icon over its label. */
@Composable
private fun RowScope.Tile(tile: ImagesNoToolPane.Tile, enabled: Boolean, onClick: () -> Unit) {
    val shape = RoundedCornerShape(SenkoRadius.md)
    val scheme = MaterialTheme.colorScheme
    Column(Modifier.weight(1f).heightIn(min = 64.dp).clip(shape).background(scheme.surfaceContainerHigh)
        .clickable(enabled = enabled, role = Role.Button, onClick = onClick).padding(horizontal = 6.dp, vertical = 8.dp).testTag(tile.tag),
        horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(6.dp, Alignment.CenterVertically)) {
        CompositionLocalProvider(LocalContentColor provides scheme.onSurface.let { if (enabled) it else it.copy(alpha = .38f) }) {
            Icon(tile.icon, null, Modifier.size(SenkoIconSize.large), tint = scheme.primary.let { if (enabled) it else it.copy(alpha = .38f) })
            Text(stringResource(tile.title), maxLines = 1, overflow = TextOverflow.Ellipsis, style = MaterialTheme.typography.labelLarge, fontWeight = FontWeight.Medium)
        }
    }
}

/** A read-only row: the name leading, its value trailing. Not a button, so no chevron. */
@Composable
private fun Value(icon: ImageVector, title: String, value: String, tag: String) {
    ImagesListRow(icon, title, Modifier.semantics(mergeDescendants = true) {}.testTag(tag), chevron = false, inset = 12.dp) {
        Text(value, color = MaterialTheme.colorScheme.onSurfaceVariant, maxLines = 1,
            style = MaterialTheme.typography.bodyMedium.merge(TextStyle(fontFeatureSettings = "tnum")))
    }
}
