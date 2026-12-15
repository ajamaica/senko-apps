package com.usesenko.app.decks.office

import androidx.compose.material.icons.outlined.Pentagon
import androidx.compose.material.icons.outlined.Close
import androidx.compose.ui.draw.alpha
import com.usesenko.app.office.editor.MENU_MIN_WIDTH
import com.usesenko.app.ui.components.SenkoActionButton
import com.usesenko.app.ui.components.SenkoActionKind
import com.usesenko.app.ui.components.SenkoActionSize
import com.usesenko.app.ui.components.SenkoMenu
import com.usesenko.app.ui.components.senkoCard
import com.usesenko.app.ui.theme.SenkoBorder
import com.usesenko.app.ui.theme.SenkoControl
import com.usesenko.app.ui.theme.SenkoIconSize
import com.usesenko.app.ui.theme.SenkoOpacity
import com.usesenko.app.ui.theme.SenkoRadius
import com.usesenko.app.ui.theme.SenkoSpace

import androidx.annotation.StringRes
import androidx.compose.foundation.ExperimentalFoundationApi
import androidx.compose.foundation.MutatePriority
import androidx.compose.foundation.gestures.awaitEachGesture
import androidx.compose.foundation.gestures.awaitFirstDown
import androidx.compose.foundation.background
import androidx.compose.foundation.combinedClickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.sizeIn
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.AdsClick
import androidx.compose.material.icons.outlined.ArrowDropDown
import androidx.compose.material.icons.outlined.AutoFixOff
import androidx.compose.material.icons.outlined.BorderColor
import androidx.compose.material.icons.outlined.Check
import androidx.compose.material.icons.outlined.Checklist
import androidx.compose.material.icons.outlined.Draw
import androidx.compose.material.icons.outlined.Edit
import androidx.compose.material.icons.outlined.FitScreen
import androidx.compose.material.icons.outlined.Gesture
import androidx.compose.material.icons.outlined.Timeline
import androidx.compose.material.icons.outlined.ZoomIn
import androidx.compose.material.icons.outlined.ZoomOut
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.PlainTooltip
import androidx.compose.material3.Text
import androidx.compose.material3.TooltipBox
import androidx.compose.material3.TooltipDefaults
import androidx.compose.material3.rememberTooltipState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.input.pointer.PointerEventPass
import androidx.compose.ui.input.pointer.PointerEventTimeoutCancellationException
import androidx.compose.ui.input.pointer.isOutOfBounds
import androidx.compose.ui.input.pointer.PointerEventType
import androidx.compose.ui.input.pointer.PointerType
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.role
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.stateDescription
import androidx.compose.ui.semantics.SemanticsPropertyReceiver
import androidx.compose.ui.semantics.toggleableState
import androidx.compose.ui.state.ToggleableState
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.unit.Density
import com.usesenko.app.R
import com.usesenko.app.decks.DeckModel
import com.usesenko.app.decks.SlidesPopupTags
import com.usesenko.app.office.editor.hand
import kotlinx.coroutines.launch
import com.usesenko.app.ui.components.SenkoMenuItem
import com.usesenko.app.ui.components.SenkoMenuTrailing
import com.usesenko.app.ui.components.SenkoMenuCheck

/**
 * The canvas's floating control (spec §5.1; rulings 9–12): Select · Select Multiple · Draw ▾ · Zoom ▾ at the canvas's
 * top-end corner. A tap on Select chooses it and ends Select Multiple. Select Multiple (the old chip) is a visible toggle
 * beside it, and holding Select offers it too; while it is on, Select shows its own glyph and says On. Draw ▾ lists the six
 * draw tools, shows the current or last one, and ends Select Multiple. Zoom ▾ shows the zoom and fits, zooms in and out
 * (10 %–400 %). A Style card (`senkoCard`: `surface`, `line` stroke, radius 12), 48 dp targets, no glass (`.impeccable.md`). Its text
 * stops growing at font scale [FONT_SCALE_CAP] (glyphs are fixed dp), so at the largest scale it still fits a 360 dp phone;
 * each control's name stays in its content description and tooltip. DeckCanvas keeps the fitted slide clear of it.
 * iOS twin: SlidesCanvasTools.swift.
 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
internal fun SlidesCanvasTools(model: DeckModel, zoom: Float, onZoom: (SlideCanvas.Zoom) -> Unit, modifier: Modifier = Modifier) {
    val tool = SlideCanvas.tool(model.touchTool)
    var lastDraw by rememberSaveable { mutableStateOf(SlideCanvas.Tool.PEN.value) }
    val face = SlideCanvas.drawFace(tool, SlideCanvas.Tool.entries.firstOrNull { it.value == lastDraw })
    var selectMenu by remember { mutableStateOf(false) }
    var drawMenu by remember { mutableStateOf(false) }
    var zoomMenu by remember { mutableStateOf(false) }
    val toolsLabel = stringResource(R.string.deck_canvas_tools)
    val selectMultiple = stringResource(R.string.deck_canvas_select_multiple)
    val on = stringResource(R.string.office_toggle_on)
    val drawLabel = stringResource(R.string.deck_canvas_draw)
    val faceWord = stringResource(word(face))
    val zoomText = percent(zoom)
    fun apply(choice: SlideCanvas.Choice) { model.touchTool = choice.touchTool; model.multiselect = choice.multiselect }
    Row(
        modifier.senkoCard()
            .semantics { contentDescription = toolsLabel }.testTag("slides.canvas.tools"),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Box {
            // No tooltip: Select's hold is the Select Multiple shortcut.
            // Select and Draw are one choice (radio buttons, `selected`); Select says On only while Select Multiple is on.
            val selectOn = tool == SlideCanvas.Tool.SELECT
            Segment(label = stringResource(word(SlideCanvas.Tool.SELECT)), on = selectOn, tag = SlideCanvas.Tool.SELECT.tag, tooltip = false,
                a11y = { role = Role.RadioButton; selected = selectOn; if (model.multiselect) stateDescription = on },
                onClick = { apply(SlideCanvas.choose(SlideCanvas.Tool.SELECT)) }, onLongClick = { selectMenu = true },
                onLongClickLabel = selectMultiple) {
                Glyph(if (model.multiselect) Icons.Outlined.AdsClick else icon(SlideCanvas.Tool.SELECT))
            }
            SenkoMenu(selectMenu, { selectMenu = false }, SlidesPopupTags, minWidth = MENU_MIN_WIDTH) {
                SenkoMenuItem(selectMultiple, onClick = { apply(SlideCanvas.selectMultiple(!model.multiselect, model.touchTool)); selectMenu = false },
                    modifier = Modifier.hand(), trailing = SenkoMenuTrailing.Checkbox(model.multiselect))
            }
        }
        Segment(label = selectMultiple, on = model.multiselect, tag = "slides.canvas.tool.select.multiple",
            a11y = { role = Role.Switch; toggleableState = ToggleableState(model.multiselect) },
            onClick = { apply(SlideCanvas.selectMultiple(!model.multiselect, model.touchTool)) }) {
            Glyph(Icons.Outlined.Checklist)
        }
        Separator()
        Box {
            // The face tool joins the name (not a state), so TalkBack still announces the choice's selected state.
            Segment(label = drawLabel, on = tool.isDraw, tag = "slides.canvas.tool.draw",
                a11y = { role = Role.RadioButton; selected = tool.isDraw; contentDescription = "$drawLabel, $faceWord" },
                onClick = { drawMenu = true }) {
                Glyph(icon(face)); Chevron()
            }
            SenkoMenu(drawMenu, { drawMenu = false }, SlidesPopupTags, minWidth = MENU_MIN_WIDTH) {
                SlideCanvas.DRAW_TOOLS.forEach { item ->
                    SenkoMenuItem(stringResource(word(item)), onClick = { apply(SlideCanvas.choose(item)); lastDraw = item.value; drawMenu = false },
                        modifier = Modifier.hand().testTag(item.tag), icon = icon(item), selected = item == tool, check = SenkoMenuCheck.Trailing)
                }
            }
        }
        Separator()
        Box {
            Segment(label = stringResource(R.string.deck_canvas_zoom), on = false, tag = "slides.canvas.tool.zoom",
                a11y = { role = Role.Button; stateDescription = zoomText },
                onClick = { zoomMenu = true }) {
                Text(zoomText, color = MaterialTheme.colorScheme.onSurface, maxLines = 1, softWrap = false,
                    style = MaterialTheme.typography.labelLarge.merge(TextStyle(fontFeatureSettings = "tnum")))
                Chevron()
            }
            SenkoMenu(zoomMenu, { zoomMenu = false }, SlidesPopupTags, minWidth = MENU_MIN_WIDTH) {
                SlideCanvas.Zoom.entries.forEach { step ->
                    SenkoMenuItem(
                        stringResource(zoomWord(step)),
                        onClick = { onZoom(step); zoomMenu = false },
                        modifier = Modifier.hand().testTag(step.tag),
                        icon = zoomIcon(step),
                        enabled = SlideCanvas.canZoom(step, zoom.toDouble()),
                    )
                }
            }
        }
    }
}

/**
 * The freeform path's Finish / Close / Cancel while a path is being drawn (ruling 12): a row, wrapping when it doesn't fit
 * (a phone at a large font scale). Its text keeps the user's full font scale (nothing else names these buttons); DeckCanvas
 * counts it, wrapped, in the band it keeps clear of the slide.
 */
@Composable
internal fun SlidesPathRow(model: DeckModel, modifier: Modifier = Modifier) = PathRow(model, modifier, live = true)

/** The path row's room, kept from the moment Freeform or Curve is chosen so the slide settles then, not mid-path. */
@Composable
internal fun SlidesPathRowPlaceholder(model: DeckModel) =
    Box(Modifier.clearAndSetSemantics { }) { PathRow(model, Modifier, live = false) }

@OptIn(ExperimentalLayoutApi::class)
@Composable
private fun PathRow(model: DeckModel, modifier: Modifier, live: Boolean) {
    val surface = if (live) Modifier.senkoCard() else Modifier
    FlowRow(modifier.then(surface).padding(horizontal = SenkoSpace.s4), horizontalArrangement = Arrangement.End) {
        listOf(Triple(R.string.deck_path_finish, "finish", Icons.Outlined.Check), Triple(R.string.deck_path_close, "close", Icons.Outlined.Pentagon),
            Triple(R.string.deck_path_cancel, "cancel", Icons.Outlined.Close)).forEach { (label, tag, glyph) ->
            val run = { when (tag) { "finish" -> model.finishPath(); "close" -> model.finishPath(closed = true); else -> model.finishPath(cancel = true) } }
            // Three equal compact Style actions; invisible (alpha 0) while the row only keeps its room.
            SenkoActionButton(stringResource(label), glyph, { run() }, SenkoActionKind.Secondary, SenkoActionSize.Compact, enabled = live && !model.busy,
                singleLine = true, dense = true,
                modifier = Modifier.hand().then(if (live) Modifier.testTag("slides.canvas.tool.path.$tag") else Modifier.alpha(0f)))
        }
    }
}

/** The control's text stops growing at this font scale (a toolbar's; glyphs are fixed dp already). */
private const val FONT_SCALE_CAP = 1.3f

@Composable
private fun Capped(content: @Composable () -> Unit) {
    val density = LocalDensity.current
    CompositionLocalProvider(LocalDensity provides Density(density.density, minOf(density.fontScale, FONT_SCALE_CAP)), content = content)
}

@OptIn(ExperimentalFoundationApi::class, ExperimentalMaterial3Api::class)
@Composable
private fun Segment(
    label: String, on: Boolean, tag: String, a11y: SemanticsPropertyReceiver.() -> Unit, onClick: () -> Unit,
    onLongClick: (() -> Unit)? = null, onLongClickLabel: String? = null, tooltip: Boolean = true, face: @Composable () -> Unit,
) {
    val tint = if (on) MaterialTheme.colorScheme.primary else MaterialTheme.colorScheme.onSurface
    val segment = @Composable { tip: Modifier ->
        Row(
            Modifier.sizeIn(minWidth = SenkoControl.hitArea, minHeight = SenkoControl.hitArea).clip(RoundedCornerShape(SenkoRadius.md)).then(tip)
                .background(if (on) MaterialTheme.colorScheme.primary.copy(alpha = SenkoOpacity.toneFill) else Color.Transparent)
                .combinedClickable(onClick = onClick, onLongClick = onLongClick, onLongClickLabel = onLongClickLabel).hand().padding(horizontal = SenkoSpace.s8)
                .semantics { contentDescription = label; a11y() }
                .testTag(tag),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.Center,
        ) {
            CompositionLocalProvider(androidx.compose.material3.LocalContentColor provides tint) { Capped(face) }
        }
    }
    if (!tooltip) return segment(Modifier)
    SlidesTip(label) { tip -> segment(tip) }
}

/** A plain tooltip with [label] over [content] (long press or hover): the kit's [com.usesenko.app.ui.editor.EditorTip]. */
@Composable
internal fun SlidesTip(label: String, content: @Composable (tip: Modifier) -> Unit) = com.usesenko.app.ui.editor.EditorTip(label, content)

@Composable
private fun Glyph(icon: ImageVector) = Icon(icon, null, Modifier.size(SenkoIconSize.large))

@Composable
private fun Chevron() = Icon(Icons.Outlined.ArrowDropDown, null, Modifier.size(SenkoIconSize.inline))

@Composable
private fun Separator() = Box(Modifier.width(SenkoBorder.regular).height(SenkoIconSize.large).background(MaterialTheme.colorScheme.outlineVariant))

/** The zoom as the control shows and TalkBack reads it ("100%"). */
private fun percent(zoom: Float): String = java.text.NumberFormat.getPercentInstance().format(zoom.toDouble())

@StringRes private fun word(tool: SlideCanvas.Tool): Int = when (tool) {
    SlideCanvas.Tool.SELECT -> R.string.deck_canvas_select
    SlideCanvas.Tool.PEN -> R.string.deck_canvas_pen
    SlideCanvas.Tool.HIGHLIGHTER -> R.string.deck_canvas_highlighter
    SlideCanvas.Tool.ERASER -> R.string.deck_canvas_eraser
    SlideCanvas.Tool.SCRIBBLE -> R.string.deck_canvas_scribble
    SlideCanvas.Tool.FREEFORM -> R.string.deck_canvas_freeform
    SlideCanvas.Tool.CURVE -> R.string.deck_canvas_curve
}

private fun icon(tool: SlideCanvas.Tool): ImageVector = when (tool) {
    SlideCanvas.Tool.SELECT -> SlidesGlyphs.Pointer
    SlideCanvas.Tool.PEN -> Icons.Outlined.Edit
    SlideCanvas.Tool.HIGHLIGHTER -> Icons.Outlined.BorderColor
    SlideCanvas.Tool.ERASER -> Icons.Outlined.AutoFixOff
    SlideCanvas.Tool.SCRIBBLE -> Icons.Outlined.Gesture
    SlideCanvas.Tool.FREEFORM -> Icons.Outlined.Draw
    SlideCanvas.Tool.CURVE -> Icons.Outlined.Timeline
}

@StringRes private fun zoomWord(step: SlideCanvas.Zoom): Int = when (step) {
    SlideCanvas.Zoom.FIT -> R.string.deck_canvas_fit
    SlideCanvas.Zoom.IN -> R.string.deck_canvas_zoom_in
    SlideCanvas.Zoom.OUT -> R.string.deck_canvas_zoom_out
}

private fun zoomIcon(step: SlideCanvas.Zoom): ImageVector = when (step) {
    SlideCanvas.Zoom.FIT -> Icons.Outlined.FitScreen
    SlideCanvas.Zoom.IN -> Icons.Outlined.ZoomIn
    SlideCanvas.Zoom.OUT -> Icons.Outlined.ZoomOut
}
