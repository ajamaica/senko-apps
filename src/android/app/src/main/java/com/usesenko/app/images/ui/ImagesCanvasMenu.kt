package com.usesenko.app.images.ui



import com.usesenko.app.ui.components.SenkoMenuPlacement

import com.usesenko.app.ui.components.SenkoMenu
import com.usesenko.app.ui.components.SenkoMenuDivider

import androidx.annotation.StringRes
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.heightIn
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.outlined.KeyboardArrowRight
import androidx.compose.material.icons.automirrored.outlined.OpenInNew
import androidx.compose.material.icons.outlined.ArrowDownward
import androidx.compose.material.icons.outlined.ArrowUpward
import androidx.compose.material.icons.outlined.ContentCopy
import androidx.compose.material.icons.outlined.ContentCut
import androidx.compose.material.icons.outlined.ContentPaste
import androidx.compose.material.icons.outlined.ControlPointDuplicate
import androidx.compose.material.icons.outlined.Delete
import androidx.compose.material.icons.outlined.FlipToBack
import androidx.compose.material.icons.outlined.FlipToFront
import androidx.compose.material.icons.outlined.Layers
import androidx.compose.foundation.layout.size
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.layout.onSizeChanged
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.collapse
import androidx.compose.ui.semantics.expand
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.stateDescription
import androidx.compose.ui.unit.DpOffset
import androidx.compose.ui.unit.IntSize
import com.usesenko.app.R
import com.usesenko.app.images.ImagesMenu
import com.usesenko.app.images.ImagesMenuAction
import com.usesenko.app.images.ImagesModel
import com.usesenko.app.images.ImagesState
import com.usesenko.app.ui.components.SenkoMenuItem
import com.usesenko.app.ui.components.SenkoMenuTrailing
import com.usesenko.app.ui.components.SenkoMenuTone

/**
 * The canvas's menu at the press (the Slides canvas menu's pattern): ImagesMenu's items for the active layer, enabled from
 * the engine (refreshed by [ImagesModel.prepareMenu] before it opened), tags `images.menu.<action>`. Arrange ▸ opens its
 * four in a second popup beside its row while the menu stays open. Choosing an item dismisses the menu and runs it as one
 * undo step; dismissing it runs nothing. iOS twin: ImagesCanvasMenu.elements.
 */
@Composable
// style: exception (Style composition: composes SenkoMenu, its rows and the Arrange SenkoMenu beside its row; draws no control look of its own)
internal fun ImagesCanvasMenu(state: ImagesState, model: ImagesModel, dismiss: () -> Unit) {
    var arranging by remember { mutableStateOf(false) }
    var row by remember { mutableStateOf(IntSize.Zero) }
    val items = ImagesMenu.items(state).filter { it !in ImagesMenuAction.arrange && it != ImagesMenuAction.ASK_SENKO }
    SenkoMenu(expanded = true, onDismissRequest = dismiss, modifier = Modifier.testTag("images.menu"), placement = SenkoMenuPlacement.InsideMargin) {
        items.forEach { action ->
            // Arrange after Duplicate and Delete, before Edit Contents (as the Layers panel orders them).
            if (action == ImagesMenuAction.EDIT_CONTENTS) Arrange(state, model, arranging, { arranging = it }, row, { row = it }, dismiss)
            Entry(action, state, model, dismiss)
        }
        if (ImagesMenuAction.EDIT_CONTENTS !in items) Arrange(state, model, arranging, { arranging = it }, row, { row = it }, dismiss)
        // Ask Senko ends the menu, in its own section (P4 Task 7).
        if (ImagesMenuAction.ASK_SENKO in ImagesMenu.items(state)) {
            SenkoMenuDivider()
            Entry(ImagesMenuAction.ASK_SENKO, state, model, dismiss)
        }
    }
}

@Composable
private fun Arrange(state: ImagesState, model: ImagesModel, arranging: Boolean, setArranging: (Boolean) -> Unit,
    row: IntSize, setRow: (IntSize) -> Unit, dismiss: () -> Unit) {
    Box(Modifier.onSizeChanged(setRow)) {
        val described = stringResource(if (arranging) R.string.office_expanded else R.string.office_collapsed)
        SenkoMenuItem(
            stringResource(R.string.images_arrange),
            onClick = { setArranging(true) },
            modifier = Modifier.testTag(ImagesMenu.ARRANGE_TAG).semantics {
                stateDescription = described
                if (arranging) collapse { setArranging(false); true } else expand { setArranging(true); true }
            },
            icon = Icons.Outlined.Layers,
            trailing = SenkoMenuTrailing.Submenu,
        )
        // Beside its row (the Style menu mirrors the side offset in RTL), top-aligned with it; dismissing it returns to the
        // menu, which never closed.
        val offset = with(LocalDensity.current) { DpOffset(row.width.toDp(), -row.height.toDp()) }
        SenkoMenu(expanded = arranging, onDismissRequest = { setArranging(false) }, offset = offset, placement = SenkoMenuPlacement.InsideMargin) {
            ImagesMenuAction.arrange.forEach { Entry(it, state, model, dismiss) }
        }
    }
}

@Composable
private fun Entry(action: ImagesMenuAction, state: ImagesState, model: ImagesModel, dismiss: () -> Unit) {
    val ask = action == ImagesMenuAction.ASK_SENKO
    SenkoMenuItem(
        stringResource(label(action)),
        // Ask Senko opens its panel once the menu has gone (its field takes the keyboard), with the selection on the chip.
        onClick = { dismiss(); if (ask) model.openAskAfterMenu() else model.menuAction(action) },
        modifier = Modifier.testTag(action.tag),
        icon = icon(action),
        enabled = ImagesMenu.enabled(state, action),
        tone = if (action == ImagesMenuAction.DELETE) SenkoMenuTone.Destructive else SenkoMenuTone.Default,
        // Ask Senko: the Senko mark in ember (never a generic sparkle).
        senkoMark = ask,
    )
}

@StringRes private fun label(action: ImagesMenuAction): Int = when (action) {
    ImagesMenuAction.CUT -> R.string.images_cut
    ImagesMenuAction.COPY -> R.string.images_copy
    ImagesMenuAction.PASTE -> R.string.images_paste
    ImagesMenuAction.DUPLICATE -> R.string.images_duplicate
    ImagesMenuAction.DELETE -> R.string.images_delete_action
    ImagesMenuAction.BRING_TO_FRONT -> R.string.images_bring_to_front
    ImagesMenuAction.BRING_FORWARD -> R.string.images_bring_forward
    ImagesMenuAction.SEND_BACKWARD -> R.string.images_send_backward
    ImagesMenuAction.SEND_TO_BACK -> R.string.images_send_to_back
    ImagesMenuAction.EDIT_CONTENTS -> R.string.images_edit_contents
    ImagesMenuAction.ASK_SENKO -> R.string.deck_ask
}

/** Each entry's icon; Ask Senko has none (its row draws the Senko mark, never a generic icon). */
private fun icon(action: ImagesMenuAction): ImageVector? = when (action) {
    ImagesMenuAction.CUT -> Icons.Outlined.ContentCut
    ImagesMenuAction.COPY -> Icons.Outlined.ContentCopy
    ImagesMenuAction.PASTE -> Icons.Outlined.ContentPaste
    ImagesMenuAction.DUPLICATE -> Icons.Outlined.ControlPointDuplicate
    ImagesMenuAction.DELETE -> Icons.Outlined.Delete
    ImagesMenuAction.BRING_TO_FRONT -> Icons.Outlined.FlipToFront
    ImagesMenuAction.BRING_FORWARD -> Icons.Outlined.ArrowUpward
    ImagesMenuAction.SEND_BACKWARD -> Icons.Outlined.ArrowDownward
    ImagesMenuAction.SEND_TO_BACK -> Icons.Outlined.FlipToBack
    ImagesMenuAction.EDIT_CONTENTS -> Icons.AutoMirrored.Outlined.OpenInNew
    ImagesMenuAction.ASK_SENKO -> null
}
