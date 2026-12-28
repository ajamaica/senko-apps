package com.usesenko.app.ui.components

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.ExperimentalFoundationApi
import androidx.compose.foundation.LocalIndication
import androidx.compose.foundation.indication
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.runtime.remember
import androidx.compose.foundation.clickable
import androidx.compose.foundation.combinedClickable
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.selection.toggleable
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.IntrinsicSize
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.defaultMinSize
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.wrapContentHeight
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import com.usesenko.app.ui.theme.SenkoBorder
import com.usesenko.app.ui.theme.SenkoControl
import com.usesenko.app.ui.theme.SenkoIconSize
import com.usesenko.app.ui.theme.SenkoRadius
import com.usesenko.app.ui.theme.SenkoSpace
import com.usesenko.app.ui.theme.SenkoType
import com.usesenko.app.ui.theme.SenkoOpacity
import com.usesenko.app.ui.theme.senkoPress

/**
 * Senko Style 1.0 option and filter chip: a 48 dp capsule, an 18 dp icon leading, 8 dp gap, label in `footnote`
 * emphasis. Selected is a `raised` fill with an ink label and icon, no border (not sage); unselected is `surface` with
 * a 1 dp `line` border. The label wraps and the capsule grows with the text size. [onLongClick] (with its spoken
 * [onLongClickLabel]) adds a long press on the same node, for a chip whose options open from a press and hold.
 * [selected] null is an action chip: drawn unselected, with no selected state for screen readers to announce.
 * [value] true is the value form, for a row of short value choices such as tip percentages: no icon ([icon] may then be
 * null), 8 dp side padding, the capsule drawn 40 dp inside the 48 dp touch area, and a chip with a [selected] state reads
 * as a checkbox (the role Material's filter chip gave it).
 * [leading] replaces the icon with content of the caller's (Photos' 24 dp layer thumbnail, which is content, not a glyph);
 * with it the label keeps to one line and ends in an ellipsis (a layer's name). [trailing] adds a 16 dp muted glyph after
 * the label: ▾ (`Icons.Outlined.KeyboardArrowDown`) for a chip that opens a list, ✕ for a chip whose tap cancels a mode
 * (Photos' armed eyedropper). [showsLabel] false draws no label (a narrow bar); TalkBack still reads [label]. [onClickLabel] is what
 * TalkBack says the tap does.
 * [enabled] false dims the chip to `opacity.disabled` and ignores taps (an action that does not apply now: Videos' clip
 * bar). [emberIcon] draws the icon in primary (ember): the Senko mark on Senko's own action, or an action row whose
 * glyphs were ember (Videos' clip bar); the label stays ink.
 * [compactIcon] draws the icon form at least 40 dp high in a 48 dp target, beside a circular action on Home.
 * [singleLine] keeps the label on one line at every text size (Videos' clip bar, a row that must not grow).
 * [role] is what TalkBack hears the chip as (see [SenkoChipRole]): a button by default; [SenkoChipRole.Switch] for an
 * on/off option (Photos' Auto-Select and Snap), [SenkoChipRole.Radio] for one of an exclusive set (Selection's shape
 * and mode). Both need a [selected] state; the look is the same raised fill when on.
 * [status] true is the compact status form, for a read-out that opens its details from a status line that must not grow
 * (Code's language-server chip): a 30 dp capsule (16 dp glyph, 8 dp side padding, 4 dp gap, label in `micro` on one
 * line), drawn and tapped at that size as the line it sits in allows; an action only ([selected] null, button role).
 */
@OptIn(ExperimentalFoundationApi::class)
@Composable
fun SenkoChip(
    label: String,
    icon: ImageVector?,
    selected: Boolean?,
    onClick: () -> Unit,
    modifier: Modifier = Modifier,
    onLongClick: (() -> Unit)? = null,
    onLongClickLabel: String? = null,
    value: Boolean = false,
    leading: (@Composable () -> Unit)? = null,
    trailing: ImageVector? = null,
    showsLabel: Boolean = true,
    onClickLabel: String? = null,
    enabled: Boolean = true,
    emberIcon: Boolean = false,
    role: SenkoChipRole = SenkoChipRole.Button,
    singleLine: Boolean = false,
    status: Boolean = false,
    compactIcon: Boolean = false,
) {
    require(value || icon != null || leading != null) { "Only the value form of SenkoChip goes without an icon" }
    require(!status || (selected == null && icon != null)) { "The status form of SenkoChip is an action with an icon" }
    require(role == SenkoChipRole.Button || selected != null) { "A switch or radio SenkoChip needs a selected state" }
    val colors = MaterialTheme.colorScheme
    val on = selected == true
    val outline = RoundedCornerShape(SenkoRadius.xl)
    if (value) {
        // The press ripple is clipped to the drawn capsule, not the 48 dp touch area.
        val presses = remember { MutableInteractionSource() }
        Box(
            modifier.defaultMinSize(minWidth = SenkoControl.hitArea).heightIn(min = SenkoControl.hitArea)
                .alpha(if (enabled) 1f else SenkoOpacity.disabled)
                .then(
                    if (selected == null) Modifier.clickable(presses, indication = null, enabled = enabled, role = Role.Button, onClick = onClick)
                    else Modifier.selectable(on, presses, indication = null, enabled = enabled, role = Role.Checkbox, onClick = onClick)
                ),
            contentAlignment = Alignment.Center,
        ) {
            Box(
                Modifier.heightIn(min = SenkoControl.Action.compactHeight).senkoPress(presses).clip(outline)
                    .background(if (on) colors.surfaceContainerHigh else colors.surfaceContainer, outline)
                    .indication(presses, LocalIndication.current)
                    .then(if (on) Modifier else Modifier.border(SenkoBorder.regular, colors.outlineVariant, outline))
                    .padding(horizontal = SenkoSpace.s8, vertical = SenkoSpace.s8),
                contentAlignment = Alignment.Center,
            ) {
                Text(label, style = SenkoType.emphasis(SenkoType.footnote), color = colors.onSurface)
            }
        }
        return
    }
    if (status) {
        val colors = MaterialTheme.colorScheme
        val presses = remember { MutableInteractionSource() }
        Row(
            modifier.heightIn(min = STATUS_FACE_HEIGHT)
                .clickable(presses, indication = null, enabled = enabled, role = Role.Button, onClickLabel = onClickLabel, onClick = onClick)
                .senkoPress(presses).alpha(if (enabled) 1f else SenkoOpacity.disabled).clip(CircleShape)
                .background(colors.surfaceContainer, CircleShape).indication(presses, LocalIndication.current)
                .border(SenkoBorder.regular, colors.outlineVariant, CircleShape)
                .then(if (showsLabel) Modifier else Modifier.semantics { contentDescription = label })
                .padding(horizontal = SenkoSpace.s8),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            Icon(requireNotNull(icon), null, Modifier.size(SenkoIconSize.inline).testTag("senko-chip-icon"),
                tint = if (emberIcon) colors.primary else colors.onSurface)
            if (showsLabel) {
                Spacer(Modifier.width(SenkoSpace.s4))
                Text(label, style = SenkoType.micro, color = colors.onSurface, maxLines = 1, softWrap = false)
            }
        }
        return
    }
    // The outer target owns gestures. Draw feedback on the face, including when it is smaller than the target.
    val presses = remember { MutableInteractionSource() }
    val gesture = when {
        role == SenkoChipRole.Switch -> Modifier.toggleable(on, presses, indication = null, enabled = enabled, role = Role.Switch) { onClick() }
        role == SenkoChipRole.Radio -> Modifier.selectable(on, presses, indication = null, enabled = enabled, role = Role.RadioButton, onClick = onClick)
        onLongClick == null -> Modifier.clickable(presses, indication = null, enabled = enabled, role = Role.Button,
            onClickLabel = onClickLabel, onClick = onClick)
        else -> Modifier.combinedClickable(presses, indication = null, enabled = enabled, role = Role.Button, onClick = onClick,
            onClickLabel = onClickLabel, onLongClick = onLongClick, onLongClickLabel = onLongClickLabel)
    }
    val side = when {
        leading != null -> SenkoSpace.s8
        compactIcon -> SenkoSpace.s10
        else -> SenkoSpace.s14
    }
    Box(
        modifier.defaultMinSize(minWidth = SenkoControl.hitArea).heightIn(min = SenkoControl.hitArea)
            .alpha(if (enabled) 1f else SenkoOpacity.disabled)
            .then(gesture)
            .then(if (selected == null || role != SenkoChipRole.Button) Modifier else Modifier.semantics { this.selected = selected })
            .then(if (showsLabel) Modifier else Modifier.semantics { contentDescription = label })
            .then(if (compactIcon) Modifier.wrapContentHeight() else Modifier),
        propagateMinConstraints = true,
    ) {
        Row(
            Modifier.heightIn(min = if (compactIcon) SenkoControl.Action.compactHeight else SenkoControl.hitArea)
                // A scrolling toolbar offers infinite width. Give the weighted label its natural width there.
                .then(if (trailing != null) Modifier.width(IntrinsicSize.Max) else Modifier)
                .then(if (compactIcon) Modifier.testTag("senko-chip-visual") else Modifier)
                .senkoPress(presses)
                .clip(outline)
                .background(if (on) colors.surfaceContainerHigh else colors.surfaceContainer, outline)
                .indication(presses, LocalIndication.current)
                .then(if (on) Modifier else Modifier.border(SenkoBorder.regular, colors.outlineVariant, outline))
                .padding(horizontal = side, vertical = SenkoSpace.s8),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            if (leading != null) Box(Modifier.testTag("senko-chip-leading"), contentAlignment = Alignment.Center) { leading() }
            else Icon(requireNotNull(icon), null, Modifier.size(SenkoIconSize.control).testTag("senko-chip-icon"), tint = if (emberIcon) colors.primary else colors.onSurface)
            if (showsLabel) {
                Spacer(Modifier.width(if (compactIcon) SenkoSpace.s6 else SenkoSpace.s8))
                // Measure both glyphs before allocating space to the title.
                Text(label, if (trailing != null) Modifier.weight(1f, fill = false) else Modifier,
                    style = SenkoType.emphasis(SenkoType.footnote),
                    color = colors.onSurface, maxLines = if (leading != null || singleLine) 1 else Int.MAX_VALUE,
                    overflow = if (leading != null || singleLine) TextOverflow.Ellipsis else TextOverflow.Clip)
            }
            if (trailing != null) {
                Spacer(Modifier.width(SenkoSpace.s4))
                Icon(trailing, null, Modifier.size(SenkoIconSize.inline).testTag("senko-chip-trailing"), tint = colors.onSurfaceVariant)
            }
        }
    }
}

/** The status form's face: its 16 dp glyph with 7 dp above and below (30 dp, the status line's own height). */
private val STATUS_FACE_HEIGHT = SenkoIconSize.inline + SenkoSpace.s14

/** What a [SenkoChip] is to TalkBack: a [Button] (an action or a filter with a selected state), a [Switch] (on or off),
 *  or a [Radio] button (one of an exclusive set). */
enum class SenkoChipRole { Button, Switch, Radio }
