package com.usesenko.app.images.ui

import com.usesenko.app.ui.components.SenkoIconTone
import com.usesenko.app.ui.theme.SenkoBorder
import com.usesenko.app.ui.theme.SenkoRadius
import com.usesenko.app.ui.components.SenkoIconButton
import com.usesenko.app.ui.components.SenkoActionSize
import com.usesenko.app.ui.components.SenkoActionKind
import com.usesenko.app.ui.components.SenkoActionButton
import androidx.annotation.StringRes
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.Check
import androidx.compose.material.icons.outlined.History
import androidx.compose.material.icons.outlined.SwapHoriz
import androidx.compose.material.icons.outlined.Tune
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.IntOffset
import androidx.compose.ui.unit.dp
import com.usesenko.app.R
import com.usesenko.app.images.ImagesModel
import com.usesenko.app.ui.editor.EditorPanelTab
import com.usesenko.app.ui.editor.EditorPanelTabs

/** Which colour of the wide layout's pair a sheet edits: the foreground (the brush colour) or the background. */
enum class ImagesColorSlot(val tag: String) { FOREGROUND("fg"), BACKGROUND("bg") }

/**
 * The colour pair at the foot of the wide tool rail, as Photoshop's: the foreground chip up and to the left of the
 * background chip, each opening the colour sheet, and a swap button under them. The three hit regions are whole 48dp
 * squares that never overlap (the chips sit on a diagonal). iOS twin: ImagesColorPair.
 */
@Composable
internal fun ImagesColorPair(model: ImagesModel, pick: (ImagesColorSlot) -> Unit) {
    val choose = stringResource(R.string.images_choose_color)
    @Composable fun chip(hex: String, slot: ImagesColorSlot, x: Int, y: Int) {
        val name = stringResource(if (slot == ImagesColorSlot.FOREGROUND) R.string.images_foreground_color else R.string.images_background_color)
        Box(Modifier.offset { IntOffset(x.dp.roundToPx(), y.dp.roundToPx()) }.size(48.dp).clip(RoundedCornerShape(SenkoRadius.md))
            .clickable(role = Role.Button, onClickLabel = choose) { pick(slot) }
            .semantics { contentDescription = name }.testTag("images.colors.${slot.tag}"), contentAlignment = Alignment.Center) {
            Box(Modifier.size(36.dp).clip(RoundedCornerShape(SenkoRadius.sm)).background(ImagesHex.parse(hex))
                .border(SenkoBorder.regular, MaterialTheme.colorScheme.outline, RoundedCornerShape(SenkoRadius.sm)))
        }
    }
    // The tool column's width: the background chip one step right of the foreground one, the swap button centred under them.
    val step = com.usesenko.app.images.ImagesEditorLayout.COLOR_PAIR_STEP.toInt()
    Box(Modifier.size(com.usesenko.app.images.ImagesEditorLayout.TOOL_COLUMN.dp, 144.dp)) {
        chip(model.brushColor, ImagesColorSlot.FOREGROUND, 0, 0)
        chip(model.secondaryColor, ImagesColorSlot.BACKGROUND, step, 48)
        SenkoIconButton(Icons.Outlined.SwapHoriz, stringResource(R.string.images_swap_colors), model::swapColors, selected = null,
            modifier = Modifier.offset { IntOffset((step / 2).dp.roundToPx(), 96.dp.roundToPx()) }.testTag("images.colors.swap"), tone = SenkoIconTone.Muted)
    }
}

/** One colour of the pair, over a sheet: a preview, the standard swatches and Custom…. Opaque only: the brush paints solid colour. */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
internal fun ImagesColorSheet(model: ImagesModel, slot: ImagesColorSlot, onDismiss: () -> Unit) {
    val hex = if (slot == ImagesColorSlot.FOREGROUND) model.brushColor else model.secondaryColor
    val color = ImagesHex.parse(hex)
    ModalBottomSheet(onDismissRequest = onDismiss, sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true), modifier = Modifier.testTag("images.colors.picker")) {
        Row(Modifier.fillMaxWidth().padding(start = 20.dp, end = 8.dp), verticalAlignment = Alignment.CenterVertically) {
            Text(stringResource(if (slot == ImagesColorSlot.FOREGROUND) R.string.images_foreground_color else R.string.images_background_color), Modifier.weight(1f),
                style = MaterialTheme.typography.titleLarge, fontWeight = FontWeight.SemiBold)
            SenkoActionButton(stringResource(R.string.editor_done), Icons.Outlined.Check, onDismiss, SenkoActionKind.Primary, SenkoActionSize.Compact,
                modifier = Modifier.testTag("images.colors.picker.done"))
        }
        Column(Modifier.fillMaxWidth().padding(horizontal = 20.dp).padding(bottom = 24.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
            Box(Modifier.size(48.dp).clip(RoundedCornerShape(SenkoRadius.sm)).background(color).border(SenkoBorder.regular, MaterialTheme.colorScheme.outline, RoundedCornerShape(SenkoRadius.sm)))
            ImagesColorRow(color, allowsAlpha = false) { picked ->
                val value = ImagesHex.format(picked, alpha = false)
                if (slot == ImagesColorSlot.FOREGROUND) model.brushColor = value else model.secondaryColor = value
            }
        }
    }
}

/** The wide panel's upper half: the open tool's properties, or the image's history. Tags `images.panel.tab.*`. iOS twin: ImagesPanelTab. */
enum class ImagesPanelTab(private val id: String, @StringRes override val titleRes: Int, override val icon: ImageVector) : EditorPanelTab {
    PROPERTIES("properties", R.string.images_properties, Icons.Outlined.Tune),
    HISTORY("history", R.string.images_history_title, Icons.Outlined.History);

    override val tag: String get() = "images.panel.tab.$id"
}

/** Properties | History: the shared EditorPanelTabs over Photos' tabs. iOS twin: ImagesPanelTabs. */
@Composable
internal fun ImagesPanelTabs(selection: ImagesPanelTab, onSelect: (ImagesPanelTab) -> Unit) =
    EditorPanelTabs(ImagesPanelTab.entries, selection, onSelect)

/** A 24dp fade into the surface at the bottom of a scroll region with more below. */
@Composable
internal fun BoxScope.ImagesScrollFade(visible: Boolean) {
    if (visible) Box(Modifier.align(Alignment.BottomCenter).fillMaxWidth().height(24.dp)
        .background(Brush.verticalGradient(listOf(Color.Transparent, MaterialTheme.colorScheme.surfaceContainer))))
}
