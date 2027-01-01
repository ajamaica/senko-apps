package com.usesenko.app.ui.components

import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.ExitTransition
import androidx.compose.animation.core.MutableTransitionState
import androidx.compose.animation.scaleIn
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.size
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.outlined.KeyboardArrowRight
import androidx.compose.material.icons.outlined.Check
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.Icon
import androidx.compose.material3.LocalMinimumInteractiveComponentSize
import androidx.compose.material3.MenuDefaults
import androidx.compose.material3.Switch
import androidx.compose.material3.Text
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.Immutable
import androidx.compose.runtime.compositionLocalOf
import androidx.compose.ui.Alignment
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.ScrollState
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ColumnScope
import androidx.compose.foundation.layout.IntrinsicSize
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Surface
import androidx.compose.runtime.Composable
import androidx.compose.runtime.remember
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.compose.foundation.layout.Box
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.disabled
import androidx.compose.ui.semantics.onClick
import androidx.compose.ui.semantics.role
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.shadow
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.TransformOrigin
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalLayoutDirection
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.DpOffset
import androidx.compose.ui.unit.IntOffset
import androidx.compose.ui.unit.IntRect
import androidx.compose.ui.unit.IntSize
import androidx.compose.ui.unit.LayoutDirection
import androidx.compose.ui.unit.dp
import androidx.compose.ui.window.Popup
import androidx.compose.ui.window.PopupPositionProvider
import androidx.compose.ui.window.PopupProperties
import com.usesenko.app.ui.theme.SenkoBorder
import com.usesenko.app.ui.theme.SenkoControl
import com.usesenko.app.ui.theme.SenkoElevation
import com.usesenko.app.ui.theme.SenkoIconSize
import com.usesenko.app.ui.theme.SenkoOpacity
import com.usesenko.app.ui.theme.SenkoRadius
import com.usesenko.app.ui.theme.SenkoSpace
import com.usesenko.app.ui.theme.SenkoMotion
import com.usesenko.app.ui.direction.readingDelta
import com.usesenko.app.ui.direction.startsOnRight

private val MenuMaxWidth = 280.dp
/** [SenkoMenuPlacement.InsideMargin]'s distance from the window's top and bottom (Material's drop-down margin). */
private val MenuWindowMargin = 48.dp

/**
 * Where a [SenkoMenu] opens. [Anchored]: under its anchor, above it when only that fits, else clamped inside the window.
 * [InsideMargin]: the Material drop-down's order, for a menu opened at a press point on a canvas: under the anchor, above
 * it, centred on it, then at the window's foot, each tried 48 dp inside the window's top and bottom (so a menu at a press
 * near the middle of a short window centres on the press rather than covering the bar above it).
 */
enum class SenkoMenuPlacement { Anchored, InsideMargin }

/**
 * Places a menu by its [placement]. The side [displacement] mirrors in right-to-left (a submenu beside its row opens
 * toward the row's end in both directions); the vertical one moves the menu down under its anchor and, flipped above,
 * the other way (Material's rule): a submenu shifted up by its row's height to start at the row's top ends at the
 * row's bottom when it opens above.
 */
internal class MenuPlacement(
    private val displacement: IntOffset,
    private val alignEnd: Boolean,
    private val placement: SenkoMenuPlacement = SenkoMenuPlacement.Anchored,
    private val margin: Int = 0,
) : PopupPositionProvider {
    override fun calculatePosition(
        anchorBounds: IntRect,
        windowSize: IntSize,
        layoutDirection: LayoutDirection,
        popupContentSize: IntSize,
    ): IntOffset {
        // Toward the reading end: the physical left in right-to-left.
        val side = readingDelta(displacement.x.toFloat(), layoutDirection).toInt()
        val x = if (usesRightEdge(alignEnd, layoutDirection)) anchorBounds.right - popupContentSize.width else anchorBounds.left
        val below = anchorBounds.bottom + displacement.y
        val above = anchorBounds.top - popupContentSize.height - displacement.y
        val y = when (placement) {
            SenkoMenuPlacement.Anchored -> when {
                below + popupContentSize.height <= windowSize.height -> below
                above >= 0 -> above
                else -> below
            }
            SenkoMenuPlacement.InsideMargin -> {
                val centred = anchorBounds.top - popupContentSize.height / 2
                val foot = windowSize.height - popupContentSize.height - margin
                sequenceOf(below, above, centred, foot).firstOrNull {
                    it >= margin && it + popupContentSize.height <= windowSize.height - margin
                } ?: above
            }
        }
        return IntOffset(
            (x + side).coerceIn(0, (windowSize.width - popupContentSize.width).coerceAtLeast(0)),
            y.coerceIn(0, (windowSize.height - popupContentSize.height).coerceAtLeast(0)),
        )
    }
}

/** The menu's end edge is the physical right edge only in left-to-right layouts. */
private fun usesRightEdge(alignEnd: Boolean, direction: LayoutDirection) =
    alignEnd != direction.startsOnRight

/**
 * A [SenkoMenu]'s colours: its [fill], its [edge] (border and dividers), its rows' [label] and [glyph] tones and the
 * [secondary] tone of a row's value and detail line. The default ([SenkoMenuDefaults.colors]) is `surface`, `line`,
 * `ink`, `ink` and `secondary`. Only a menu over a palette of its own
 * builds one (the terminal's, which is dark in both appearances), so the constructor stays inside the app module.
 */
@Immutable
data class SenkoMenuColors internal constructor(
    val fill: Color,
    val edge: Color,
    val label: Color,
    val glyph: Color,
    val secondary: Color = glyph,
)

object SenkoMenuDefaults {
    @Composable
    fun colors() = SenkoMenuColors(
        fill = MaterialTheme.colorScheme.surfaceContainer,
        edge = MaterialTheme.colorScheme.outlineVariant,
        label = MaterialTheme.colorScheme.onSurface,
        // Glyphs share the label's ink, as iOS menus draw them.
        glyph = MaterialTheme.colorScheme.onSurface,
        secondary = MaterialTheme.colorScheme.onSurfaceVariant,
    )
}

/** The colours of the [SenkoMenu] a [SenkoMenuItem] and [SenkoMenuDivider] sit in (the default outside a menu). */
private val LocalSenkoMenuColors = compositionLocalOf<SenkoMenuColors?> { null }

@Composable
private fun menuColors() = LocalSenkoMenuColors.current ?: SenkoMenuDefaults.colors()

/**
 * The Style menu: `surface` fill, radius `lg` (18), a `hairline` `line` edge and the `menu` elevation with its 35%
 * black shadow. [minWidth] keeps a caller's old menu width (the rows set it otherwise, up to 280); [colors] is for a
 * menu over a palette of its own only. [width] fixes the width instead, for a popover that holds more than rows (an app
 * shell's menu, 320).
 */
@Composable
fun SenkoMenu(
    expanded: Boolean,
    onDismissRequest: () -> Unit,
    modifier: Modifier = Modifier,
    offset: DpOffset = DpOffset.Zero,
    scrollState: ScrollState = rememberScrollState(),
    properties: PopupProperties = PopupProperties(focusable = true),
    minWidth: Dp = 232.dp,
    alignEnd: Boolean = false,
    placement: SenkoMenuPlacement = SenkoMenuPlacement.Anchored,
    colors: SenkoMenuColors = SenkoMenuDefaults.colors(),
    width: Dp? = null,
    content: @Composable ColumnScope.() -> Unit,
) {
    if (!expanded) return

    val density = LocalDensity.current
    val displacement = with(density) { IntOffset(offset.x.roundToPx(), offset.y.roundToPx()) }
    val margin = with(density) { MenuWindowMargin.roundToPx() }
    val provider = remember(displacement, alignEnd, placement, margin) { MenuPlacement(displacement, alignEnd, placement, margin) }
    val growsFromRight = usesRightEdge(alignEnd, LocalLayoutDirection.current)
    Popup(popupPositionProvider = provider, onDismissRequest = onDismissRequest, properties = properties) {
        val appearance = remember { MutableTransitionState(false).apply { targetState = true } }
        // Reduced motion: the menu fades in where it is, without growing.
        val reduceMotion = com.usesenko.app.ui.theme.LocalReduceMotion.current
        AnimatedVisibility(
            visibleState = appearance,
            enter = SenkoMotion.enter(reduceMotion) {
                scaleIn(SenkoMotion.tween(SenkoMotion.STANDARD), initialScale = 0.85f, transformOrigin = TransformOrigin(if (growsFromRight) 1f else 0f, 0f))
            },
            exit = ExitTransition.None,
        ) {
            CompositionLocalProvider(LocalSenkoMenuColors provides colors) {
                SenkoMenuSurface(modifier, scrollState, colors, minWidth, width, content)
            }
        }
    }
}

@Composable
private fun SenkoMenuSurface(
    modifier: Modifier,
    scrollState: ScrollState,
    colors: SenkoMenuColors,
    minWidth: Dp,
    width: Dp?,
    content: @Composable ColumnScope.() -> Unit,
) {
    val shape = RoundedCornerShape(SenkoRadius.lg)
    val shadow = Color.Black.copy(alpha = SenkoElevation.menuShadowAlpha)
    Surface(
        modifier = modifier.shadow(elevation = SenkoElevation.menu, shape = shape, clip = false, ambientColor = shadow, spotColor = shadow),
        shape = shape,
        color = colors.fill,
        border = BorderStroke(SenkoBorder.hairline, colors.edge),
    ) {
        Column(
            modifier = (if (width != null) Modifier.width(width)
                else Modifier.widthIn(min = minWidth.coerceAtMost(MenuMaxWidth), max = MenuMaxWidth).width(IntrinsicSize.Max))
                .verticalScroll(scrollState),
            content = content,
        )
    }
}

@Composable
fun SenkoMenuDivider(modifier: Modifier = Modifier) {
    HorizontalDivider(modifier = modifier.padding(horizontal = SenkoSpace.s14, vertical = SenkoSpace.s4), color = menuColors().edge)
}

/**
 * Where a [SenkoMenuItem] shows that it is the current choice ([SenkoMenuItem]'s `selected`): [Leading], a check in
 * the icon column (in place of the row's icon, or in the column held empty); [Trailing], a check at the row's end;
 * [Highlight], the end check plus an ember label and glyph on an ember tint (a
 * format that is on: Bold, a number format).
 */
enum class SenkoMenuCheck { Leading, Trailing, Highlight }

/**
 * A [SenkoMenuItem]'s tone. [Default]: the menu's ink. [Destructive]: label and glyph in `error` (Delete).
 * [Senko]: Senko's own action, the ember Senko mark in the icon column and an ember label. A disabled row is neutral in
 * every tone: the menu's ink at `opacity.disabled`.
 */
enum class SenkoMenuTone { Default, Destructive, Senko }

/** What sits at a [SenkoMenuItem]'s end: a chevron to a [Submenu], a check box or a switch for a setting the row toggles. */
sealed interface SenkoMenuTrailing {
    /** The row opens a submenu (or the menu's next page): a chevron that mirrors in right-to-left. */
    data object Submenu : SenkoMenuTrailing

    /** The row toggles a setting shown as a check box (the row's tap toggles it; the box itself is not a target). */
    data class Checkbox(val checked: Boolean) : SenkoMenuTrailing

    /** The row opens more under itself: a chevron that turns down while [open]. */
    data class Disclosure(val open: Boolean) : SenkoMenuTrailing

    /** The row's setting is a switch; the switch also toggles on its own. */
    data class Switch(val checked: Boolean, val onCheckedChange: (Boolean) -> Unit) : SenkoMenuTrailing
}

/**
 * One row of a [SenkoMenu] (or of menu rows listed in a sheet): a [label] in `labelLarge` (`body` emphasis) in the
 * menu's `ink`, an optional [icon] (24, `icon.large`) in `ink`, 12 from the edges and between, at least 48 tall.
 *
 * - [tone]: [SenkoMenuTone.Destructive] draws label and glyph in `error`; [SenkoMenuTone.Senko] the ember mark and an
 *   ember label. [senkoMark] puts the ember Senko mark in the icon column of a row whose label keeps the menu's ink
 *   (an Ask Senko row among editing commands); never a sparkle.
 * - [enabled] `false` stops the row and draws it neutral (label, glyph and mark in the menu's ink) at 40%, whatever its tone.
 * - [selected] (not null) makes the row a choice: it reads as selected, and [check] places the ember check mark.
 * - [trailing]: a submenu chevron, a check box or a switch. [value]: secondary text after the label (an example or a
 *   shortcut), one line; [labelMinWidth] lines the values of a two-column menu up. [detail]: a second, `footnote` line.
 * - [alignsWithIcons] holds the icon column empty, so a row with no glyph lines up with rows that have one.
 * - [labelFont]: the label in a face of its own (a font menu shows each face). [leftToRightLabel]: a name in code (a
 *   machine, a branch) reads left to right in every layout. [labelMaxLines] caps a long label (ending in "…").
 * - [preview]: content drawn in the icon column (a colour's swatch); its drawing is the caller's, under its own class.
 * - [sidePadding]: 0 for rows in a sheet's body, which has its own sides.
 *
 * Semantics are the Material menu row's: one clickable node named by its text, disabled when not [enabled]; tags and
 * other semantics go on [modifier].
 */
@Composable
fun SenkoMenuItem(
    label: String,
    onClick: () -> Unit,
    modifier: Modifier = Modifier,
    icon: ImageVector? = null,
    enabled: Boolean = true,
    tone: SenkoMenuTone = SenkoMenuTone.Default,
    senkoMark: Boolean = false,
    selected: Boolean? = null,
    check: SenkoMenuCheck = SenkoMenuCheck.Leading,
    trailing: SenkoMenuTrailing? = null,
    value: String? = null,
    detail: String? = null,
    alignsWithIcons: Boolean = false,
    labelMinWidth: Dp = SenkoSpace.s0,
    labelMaxLines: Int = Int.MAX_VALUE,
    labelFont: FontFamily? = null,
    leftToRightLabel: Boolean = false,
    preview: (@Composable () -> Unit)? = null,
    sidePadding: Dp = SenkoSpace.s12,
) {
    val colors = menuColors()
    val error = MaterialTheme.colorScheme.error
    val ember = MaterialTheme.colorScheme.primary
    fun Color.disabled() = copy(alpha = alpha * SenkoOpacity.disabled)
    val highlighted = check == SenkoMenuCheck.Highlight && selected == true
    // A disabled row is neutral whatever its tone (a dimmed Delete is not red, a dimmed Ask is not ember).
    val labelColour = when {
        !enabled -> colors.label.disabled()
        tone == SenkoMenuTone.Destructive -> error
        tone == SenkoMenuTone.Senko || highlighted -> ember
        else -> colors.label
    }
    val glyphColour = when {
        !enabled -> colors.glyph.disabled()
        tone == SenkoMenuTone.Destructive -> error
        highlighted -> ember
        else -> colors.glyph
    }
    val markColour = if (enabled) ember else colors.glyph.disabled()
    val checkColour = if (enabled) ember else colors.glyph.disabled()
    val secondary = if (enabled) colors.secondary else colors.secondary.disabled()
    val checkMark = Icons.Outlined.Check
    val leadingCheck = selected != null && check == SenkoMenuCheck.Leading
    val endCheck = selected != null && check != SenkoMenuCheck.Leading

    val leading: (@Composable () -> Unit)? = when {
        preview != null -> preview
        tone == SenkoMenuTone.Senko || senkoMark -> { { SenkoMark(SenkoIconSize.large, markColour) } }
        leadingCheck || icon != null || alignsWithIcons -> { {
            val checked = leadingCheck && selected == true
            val glyph = if (checked) checkMark else icon
            if (glyph != null) Icon(glyph, null, Modifier.size(SenkoIconSize.large), tint = if (checked) checkColour else glyphColour)
            else Spacer(Modifier.size(SenkoIconSize.large))
        } }
        else -> null
    }
    val endChecked = endCheck && selected == true
    val trailingContent: (@Composable () -> Unit)? = if (trailing == null && !endChecked) null else { {
        Row(verticalAlignment = Alignment.CenterVertically) {
            if (endChecked) Icon(checkMark, null, Modifier.size(SenkoIconSize.large), tint = checkColour)
            when (trailing) {
                SenkoMenuTrailing.Submenu ->
                    Icon(Icons.AutoMirrored.Outlined.KeyboardArrowRight, null, Modifier.size(SenkoIconSize.large), tint = glyphColour)
                is SenkoMenuTrailing.Disclosure -> SenkoDisclosureChevron(trailing.open)
                is SenkoMenuTrailing.Checkbox -> SenkoCheckbox(trailing.checked, null, enabled = enabled)
                is SenkoMenuTrailing.Switch -> CompositionLocalProvider(LocalMinimumInteractiveComponentSize provides Dp.Unspecified) {
                    Switch(trailing.checked, trailing.onCheckedChange, enabled = enabled)
                }
                null -> Unit
            }
        }
    } }
    val style = MaterialTheme.typography.labelLarge.let { if (labelFont != null) it.copy(fontFamily = labelFont) else it }
    DropdownMenuItem(
        text = {
            Row(verticalAlignment = Alignment.CenterVertically) {
                Column(Modifier.widthIn(min = labelMinWidth)) {
                    val text = @Composable {
                        Text(label, style = style, color = labelColour, maxLines = labelMaxLines, overflow = TextOverflow.Ellipsis)
                    }
                    if (leftToRightLabel) CompositionLocalProvider(LocalLayoutDirection provides LayoutDirection.Ltr) { text() } else text()
                    if (detail != null) Text(detail, style = MaterialTheme.typography.bodySmall, color = secondary)
                }
                if (value != null) {
                    Text(value, Modifier.padding(start = SenkoSpace.s16).weight(1f, fill = false), color = secondary, style = style,
                        maxLines = 1, overflow = TextOverflow.Ellipsis)
                }
            }
        },
        onClick = onClick,
        modifier = modifier
            .then(if (highlighted) Modifier.background(ember.copy(alpha = SenkoOpacity.bannerTint)) else Modifier)
            .then(if (selected != null) Modifier.semantics { this.selected = selected } else Modifier)
            .heightIn(min = SenkoControl.hitArea),
        leadingIcon = leading,
        trailingIcon = trailingContent,
        enabled = enabled,
        colors = MenuDefaults.itemColors(
            textColor = labelColour, leadingIconColor = glyphColour, trailingIconColor = glyphColour,
            disabledTextColor = labelColour, disabledLeadingIconColor = glyphColour, disabledTrailingIconColor = glyphColour,
        ),
        contentPadding = PaddingValues(horizontal = sidePadding),
    )
}

/**
 * The menu button form: a secondary [SenkoActionButton] that shows its current value (or names its action) with a
 * leading [icon], and opens a [SenkoMenu] of [items] under itself; [items] get the menu's close. [singleLine] keeps
 * the label on one line (a half-width inspector slot); [spoken] is what TalkBack reads instead of the shown label (the
 * value alone shown, "Blend · value" read), the button staying one node with the button role.
 */
@Composable
fun SenkoMenuButton(
    label: String,
    icon: ImageVector,
    enabled: Boolean = true,
    modifier: Modifier = Modifier,
    singleLine: Boolean = false,
    spoken: String? = null,
    items: @Composable (close: () -> Unit) -> Unit,
) {
    var open by remember { mutableStateOf(false) }
    Box {
        if (spoken == null) {
            SenkoActionButton(label, icon, { open = true }, SenkoActionKind.Secondary, enabled = enabled, modifier = modifier, singleLine = singleLine)
        } else {
            Box(modifier.clearAndSetSemantics {
                contentDescription = spoken
                role = Role.Button
                if (!enabled) disabled()
                onClick(label = null) { if (enabled) open = true; enabled }
            }) {
                SenkoActionButton(label, icon, { open = true }, SenkoActionKind.Secondary, enabled = enabled, singleLine = singleLine)
            }
        }
        SenkoMenu(open, { open = false }) { items { open = false } }
    }
}
