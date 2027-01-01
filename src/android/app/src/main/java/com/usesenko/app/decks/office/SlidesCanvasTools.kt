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
import com.usesenko.app.ui.theme.SenkoSpace

import androidx.annotation.StringRes
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.sizeIn
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.ArrowDropDown
import androidx.compose.material.icons.outlined.AutoFixOff
import androidx.compose.material.icons.outlined.BorderColor
import androidx.compose.material.icons.outlined.Check
import androidx.compose.material.icons.outlined.Checklist
import androidx.compose.material.icons.outlined.Draw
import androidx.compose.material.icons.outlined.Edit
import androidx.compose.material.icons.outlined.Gesture
import androidx.compose.material.icons.outlined.Timeline
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.role
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.SemanticsPropertyReceiver
import androidx.compose.ui.semantics.toggleableState
import androidx.compose.ui.state.ToggleableState
import com.usesenko.app.R
import com.usesenko.app.decks.DeckModel
import com.usesenko.app.decks.SlidesPopupTags
import com.usesenko.app.office.editor.hand
import com.usesenko.app.ui.components.SenkoMenuItem
import com.usesenko.app.ui.components.SenkoMenuCheck

/**
 * The canvas's floating control (docs/design/senko-style.md, "Office app shell"): Select Multiple and Draw ▾ in one capsule
 * at the canvas's top-end corner, over the slide's surround, with no room kept for it. Draw ▾ lists the six draw tools and
 * shows the current or last one; while one is on, Select heads the list and goes back to selecting. The zoom is in the
 * Document menu. 48 dp targets, glyphs in fixed dp. iOS twin: SlidesCanvasTools.swift.
 */
@Composable
internal fun SlidesCanvasTools(model: DeckModel, modifier: Modifier = Modifier) {
    val colors = MaterialTheme.colorScheme
    val tool = SlideCanvas.tool(model.touchTool)
    var lastDraw by rememberSaveable { mutableStateOf(SlideCanvas.Tool.PEN.value) }
    val face = SlideCanvas.drawFace(tool, SlideCanvas.Tool.entries.firstOrNull { it.value == lastDraw })
    var drawMenu by remember { mutableStateOf(false) }
    val toolsLabel = stringResource(R.string.deck_canvas_tools)
    val drawLabel = stringResource(R.string.deck_canvas_draw)
    val faceWord = stringResource(word(face))
    fun apply(choice: SlideCanvas.Choice) { model.touchTool = choice.touchTool; model.multiselect = choice.multiselect }
    Row(
        modifier.clip(CircleShape).background(colors.surfaceContainer, CircleShape).border(SenkoBorder.regular, colors.outlineVariant, CircleShape)
            .semantics { contentDescription = toolsLabel }.testTag("slides.canvas.tools"),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Segment(label = stringResource(R.string.deck_canvas_select_multiple), on = model.multiselect, tag = "slides.canvas.tool.select.multiple",
            a11y = { role = Role.Switch; toggleableState = ToggleableState(model.multiselect) },
            onClick = { apply(SlideCanvas.selectMultiple(!model.multiselect, model.touchTool)) }) {
            Glyph(Icons.Outlined.Checklist)
        }
        Separator()
        Box {
            // The face tool joins the name (not a state), so TalkBack still announces that a draw tool is on.
            Segment(label = drawLabel, on = tool.isDraw, tag = "slides.canvas.tool.draw",
                a11y = { role = Role.Button; selected = tool.isDraw; contentDescription = "$drawLabel, $faceWord" },
                onClick = { drawMenu = true }) {
                Glyph(icon(face)); Chevron()
            }
            SenkoMenu(drawMenu, { drawMenu = false }, SlidesPopupTags, minWidth = MENU_MIN_WIDTH) {
                SlideCanvas.drawChoices(tool).forEach { item ->
                    SenkoMenuItem(stringResource(word(item)),
                        onClick = { apply(SlideCanvas.choose(item)); if (item.isDraw) lastDraw = item.value; drawMenu = false },
                        modifier = Modifier.hand().testTag(item.tag), icon = icon(item), selected = item == tool, check = SenkoMenuCheck.Trailing)
                }
            }
        }
    }
}

/** The freeform path's Finish / Close / Cancel while a path is being drawn (ruling 12): a row, wrapping when it doesn't fit. */
@OptIn(ExperimentalLayoutApi::class)
@Composable
internal fun SlidesPathRow(model: DeckModel, modifier: Modifier = Modifier) {
    FlowRow(modifier.senkoCard().padding(horizontal = SenkoSpace.s4), horizontalArrangement = Arrangement.End) {
        listOf(Triple(R.string.deck_path_finish, "finish", Icons.Outlined.Check), Triple(R.string.deck_path_close, "close", Icons.Outlined.Pentagon),
            Triple(R.string.deck_path_cancel, "cancel", Icons.Outlined.Close)).forEach { (label, tag, glyph) ->
            val run = { when (tag) { "finish" -> model.finishPath(); "close" -> model.finishPath(closed = true); else -> model.finishPath(cancel = true) } }
            // Three equal compact Style actions.
            SenkoActionButton(stringResource(label), glyph, { run() }, SenkoActionKind.Secondary, SenkoActionSize.Compact, enabled = !model.busy,
                singleLine = true, dense = true, modifier = Modifier.hand().testTag("slides.canvas.tool.path.$tag"))
        }
    }
}

@Composable
private fun Segment(
    label: String, on: Boolean, tag: String, a11y: SemanticsPropertyReceiver.() -> Unit, onClick: () -> Unit, face: @Composable () -> Unit,
) = SlidesTip(label) { tip ->
    val tint = if (on) MaterialTheme.colorScheme.primary else MaterialTheme.colorScheme.onSurface
    Row(
        Modifier.sizeIn(minWidth = SenkoControl.hitArea, minHeight = SenkoControl.hitArea).clip(CircleShape).then(tip)
            .background(if (on) MaterialTheme.colorScheme.primary.copy(alpha = SenkoOpacity.toneFill) else Color.Transparent)
            .clickable(onClick = onClick).hand().padding(horizontal = SenkoSpace.s8)
            .semantics { contentDescription = label; a11y() }
            .testTag(tag),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.Center,
    ) {
        CompositionLocalProvider(androidx.compose.material3.LocalContentColor provides tint, content = face)
    }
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
