package com.usesenko.app.ui.components

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.indication
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.defaultMinSize
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.Check
import androidx.compose.material3.Icon
import androidx.compose.material3.LocalContentColor
import androidx.compose.material3.LocalTextStyle
import androidx.compose.foundation.layout.RowScope
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.foundation.LocalIndication
import androidx.compose.runtime.Composable
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.foundation.layout.IntrinsicSize
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.LiveRegionMode
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.liveRegion
import androidx.compose.ui.semantics.semantics
import com.usesenko.app.ui.theme.SenkoControl
import com.usesenko.app.ui.theme.SenkoIconSize
import com.usesenko.app.ui.theme.SenkoRadius
import com.usesenko.app.ui.theme.SenkoSpace
import com.usesenko.app.ui.theme.SenkoType
import com.usesenko.app.ui.theme.SenkoOpacity
import com.usesenko.app.ui.theme.senkoPress

enum class SenkoActionKind { Primary, Secondary, Destructive }
enum class SenkoActionSize { Regular, Compact }

/**
 * Where the icon sits. [Centered]: icon leading, content centred (the default). [Forward]: label at the start, icon at
 * the end, full width, for the single step-forward button of a page and for disclosures; mirrors in right-to-left.
 */
enum class SenkoActionArrangement { Centered, Forward }

/**
 * Senko Style 1.0 action: icon and label in a capsule. Primary is ember, secondary an ink label on `surface` with a `line`
 * border, destructive `error`. Regular is 48 dp with the label in `body` emphasis; compact draws 40 dp inside a 48 dp
 * touch area with the label in `caption` emphasis. The label wraps and the button grows with the text size. The press
 * ripple is clipped to the drawn capsule. [fillWidth] stretches the capsule (content centred) across the width the
 * caller gives it, for a pinned sheet action. [loading] swaps the icon for a 16 dp spinner in the label colour and
 * ignores clicks. [arrangement] [SenkoActionArrangement.Forward] puts the label at the start and the icon at the end
 * across the full width. [emberIcon] draws a secondary action's icon in primary (ember), for the Senko mark; the
 * spinner and label keep the kind's colour, and other kinds ignore it. [singleLine] keeps the label on one line, ending
 * in an ellipsis when it does not fit (an editor's narrow inspector row). [dense] (compact size only) narrows the side
 * padding to 12 dp and the icon gap to 6 dp, for equal-width buttons three to a row (a contact card's actions).
 * [fullWidth] false keeps a [SenkoActionArrangement.Forward] button at its label's width (a small trailing disclosure
 * such as Home's "View all"); other arrangements ignore it. [emberLabel] (secondary only) draws the label and icon in
 * primary (ember), for a secondary action whose ember text was its meaning (Videos' "+ Media" once the timeline has
 * clips). [onClickLabel] is what TalkBack says the tap does, when the label alone does not say it (Code's Problems
 * button: "Opens Problems"). [bodyLabel] (compact only) keeps the label at `body` emphasis instead of `caption`, for a compact action whose
 * label was a body-size label (the same "+ Media"). [confirmation] shows a check and its word in place of the icon
 * and label for a moment after [SenkoConfirmationState.confirm] ([rememberSenkoConfirmation]); the button keeps room
 * for the larger of the two, so its size does not change, and it still takes taps. [loading] wins over it.
 */
@Composable
fun SenkoActionButton(
    label: String,
    icon: ImageVector,
    onClick: () -> Unit,
    kind: SenkoActionKind = SenkoActionKind.Primary,
    size: SenkoActionSize = SenkoActionSize.Regular,
    enabled: Boolean = true,
    loading: Boolean = false,
    fillWidth: Boolean = false,
    modifier: Modifier = Modifier,
    arrangement: SenkoActionArrangement = SenkoActionArrangement.Centered,
    emberIcon: Boolean = false,
    singleLine: Boolean = false,
    dense: Boolean = false,
    fullWidth: Boolean = true,
    emberLabel: Boolean = false,
    bodyLabel: Boolean = false,
    onClickLabel: String? = null,
    confirmation: SenkoConfirmationState? = null,
) {
    val forward = arrangement == SenkoActionArrangement.Forward
    val narrow = dense && size == SenkoActionSize.Compact
    val gap = if (narrow) SenkoSpace.s6 else SenkoSpace.s8
    val confirmed = confirmation?.showing == true && !loading
    SenkoActionCapsule(
        onClick, kind, size, enabled, loading, modifier,
        visualModifier = when {
            fillWidth || (forward && fullWidth) -> Modifier.fillMaxWidth()
            forward -> Modifier.width(IntrinsicSize.Max)
            else -> Modifier
        },
        narrow = narrow,
        bodyLabel = bodyLabel,
        onClickLabel = onClickLabel,
        announces = confirmed,
    ) {
        val content = if (emberLabel && kind == SenkoActionKind.Secondary) MaterialTheme.colorScheme.primary else LocalContentColor.current
        val lines = if (singleLine) 1 else Int.MAX_VALUE
        val overflow = if (singleLine) TextOverflow.Ellipsis else TextOverflow.Clip
        val face: @Composable RowScope.(String, ImageVector, Boolean, Boolean) -> Unit = { text, glyph, spinning, tagged ->
            if (forward) {
                Text(text, Modifier.weight(1f, fill = fullWidth), color = content, maxLines = lines, overflow = overflow)
                Spacer(Modifier.width(gap))
            }
            if (spinning) SenkoSpinner(size = SenkoControl.Spinner.small, color = content)
            else Icon(glyph, null, Modifier.size(SenkoIconSize.control).then(if (tagged) Modifier.testTag("senko-action-icon") else Modifier),
                tint = if (emberIcon && kind == SenkoActionKind.Secondary) MaterialTheme.colorScheme.primary else content)
            if (!forward) {
                Spacer(Modifier.width(gap))
                // A wrapping label lays out at its own width (at most the room it is offered), so its box is the text it draws.
                Text(text, if (singleLine) Modifier.weight(1f, fill = false) else Modifier.width(IntrinsicSize.Max), color = content,
                    maxLines = lines, overflow = overflow)
            }
        }
        if (confirmation == null) face(label, icon, loading, true)
        else SenkoConfirmationSwap(confirmed) { isConfirmation, shown, layer ->
            // Forward keeps both labels across the button, so the shorter one still ends at the far side.
            Row(if (forward) layer.fillMaxWidth() else layer, horizontalArrangement = Arrangement.Center,
                verticalAlignment = Alignment.CenterVertically) {
                if (isConfirmation) face(confirmation.word, Icons.Outlined.Check, false, shown)
                else face(label, icon, loading, shown)
            }
        }
    }
}

@Composable
private fun SenkoActionCapsule(
    onClick: () -> Unit,
    kind: SenkoActionKind,
    size: SenkoActionSize,
    enabled: Boolean,
    loading: Boolean,
    modifier: Modifier,
    visualModifier: Modifier,
    narrow: Boolean,
    bodyLabel: Boolean = false,
    onClickLabel: String? = null,
    announces: Boolean = false,
    content: @Composable RowScope.() -> Unit,
) {
    val colors = MaterialTheme.colorScheme
    val fill = when (kind) {
        SenkoActionKind.Primary -> colors.primary
        SenkoActionKind.Secondary -> colors.surfaceContainer
        SenkoActionKind.Destructive -> colors.error
    }
    val contentColor = when (kind) {
        SenkoActionKind.Primary -> colors.onPrimary
        SenkoActionKind.Secondary -> colors.onSurface
        SenkoActionKind.Destructive -> colors.onError
    }
    val compact = size == SenkoActionSize.Compact
    val visualHeight = if (compact) SenkoControl.Action.compactHeight else SenkoControl.Action.height
    // A capsule at rest. Taller labels keep the same corners so the first and last lines stay visible.
    val shape = RoundedCornerShape(SenkoRadius.xl)
    val presses = remember { MutableInteractionSource() }
    Box(
        modifier.heightIn(min = SenkoControl.hitArea).defaultMinSize(minWidth = SenkoControl.hitArea)
            .clickable(presses, indication = null, enabled = enabled && !loading, onClickLabel = onClickLabel, role = Role.Button, onClick = onClick)
            // The confirmation word, read out while it shows.
            .then(if (announces) Modifier.semantics { liveRegion = LiveRegionMode.Polite } else Modifier),
        contentAlignment = Alignment.Center,
    ) {
        Row(
            Modifier.testTag("senko-action-visual").then(visualModifier)
                .alpha(if (enabled) 1f else SenkoOpacity.disabled)
                .heightIn(min = visualHeight).senkoPress(presses).clip(shape).background(fill, shape).indication(presses, LocalIndication.current)
                .then(if (kind == SenkoActionKind.Secondary) Modifier.border(SenkoControl.Action.border, colors.outlineVariant, shape) else Modifier)
                .padding(horizontal = if (narrow) SenkoSpace.s12 else SenkoControl.Action.paddingHorizontal, vertical = SenkoSpace.s8),
            horizontalArrangement = Arrangement.Center,
            verticalAlignment = Alignment.CenterVertically,
        ) {
            val labelStyle = SenkoType.emphasis(if (compact && !bodyLabel) SenkoType.caption else SenkoType.body)
            CompositionLocalProvider(LocalContentColor provides contentColor, LocalTextStyle provides labelStyle) {
                content()
            }
        }
    }
}
