package com.usesenko.app.ui.components

import androidx.compose.animation.animateColorAsState
import androidx.compose.foundation.selection.toggleable
import androidx.compose.foundation.clickable
import androidx.compose.foundation.combinedClickable
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.sizeIn
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.Check
import androidx.compose.material3.Icon
import androidx.compose.material3.LocalContentColor
import androidx.compose.material3.MaterialTheme
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.semantics.LiveRegionMode
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.liveRegion
import androidx.compose.ui.semantics.stateDescription
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.unit.Dp
import com.usesenko.app.ui.theme.SenkoControl
import com.usesenko.app.ui.theme.SenkoIconSize
import com.usesenko.app.ui.theme.SenkoMotion
import com.usesenko.app.ui.theme.SenkoOpacity
import com.usesenko.app.ui.theme.senkoSpec

/**
 * Senko Style 1.0 bare toolbar icon: an 18 dp ink glyph in a 48 dp target. Selected draws [selectedIcon] (pass the
 * filled glyph) on a `raised` 40 dp circle. The circle fades in and out over `quick` as [selected] changes (at once under
 * reduced motion, and no fade for a button first shown selected), and a [selectedIcon] that differs from [icon] takes
 * its place with the icon toggle ([SenkoGlyphSwap]). [selected] null is a plain action (a pager step): drawn unselected,
 * with no selected state for screen readers to announce. [fillSlot] makes the target the whole space [modifier] gives
 * it, at least 48 dp (a weighted tool bar slot, such as the browser's back and forward), instead of a 48 dp circle.
 * [tone] keeps a glyph's colour role: ink by default, ember for an editor header's actions, muted for secondary
 * actions and hidden states, error for a destructive one (see [SenkoIconTone]).
 * [toggle] true is the toggle form (Videos' Ripple): [selected] is the checked state, drawn as the selected look, and
 * TalkBack hears a checkbox that is checked or not checked (Material's icon toggle button's role) instead of a button
 * with a selected state.
 * [iconSize] is the glyph's size, one of the icon tokens only (`SenkoIconSize`; 18, `control`, by default): `large` 24
 * for a glyph that must match a list's icons beside it (the chat top bar's sidebar toggle).
 * [confirmation] swaps the glyph for a check for a moment after [SenkoConfirmationState.confirm]
 * ([rememberSenkoConfirmation]). The button keeps [contentDescription] and reads the word out.
 */
@Composable
fun SenkoIconButton(
    icon: ImageVector,
    contentDescription: String,
    onClick: () -> Unit,
    selected: Boolean? = null,
    enabled: Boolean = true,
    selectedIcon: ImageVector = icon,
    modifier: Modifier = Modifier,
    fillSlot: Boolean = false,
    tone: SenkoIconTone = SenkoIconTone.Ink,
    toggle: Boolean = false,
    iconSize: Dp = SenkoIconSize.control,
    confirmation: SenkoConfirmationState? = null,
    onLongClick: (() -> Unit)? = null,
) {
    require(!toggle || selected != null) { "The toggle form of SenkoIconButton needs a checked state" }
    SenkoIconSize.requireToken(iconSize)
    val word = confirmation?.takeIf { it.showing }?.word
    SenkoIconButtonFrame(contentDescription, onClick, selected, enabled, fillSlot, modifier, toggle, word, onLongClick) {
        val tint = tone.color()
        val draw: @Composable (ImageVector) -> Unit = { Icon(it, null, Modifier.size(iconSize).testTag("senko-icon-glyph"), tint = tint) }
        val resting: @Composable () -> Unit = {
            if (selected != null && selectedIcon != icon) SenkoGlyphSwap(on = selected, off = { draw(icon) }, onGlyph = { draw(selectedIcon) })
            else draw(icon)
        }
        if (confirmation == null) resting()
        else SenkoGlyphSwap(on = confirmation.showing, off = resting, onGlyph = { draw(Icons.Outlined.Check) })
    }
}

/**
 * A toolbar glyph's colour role, limited to Style colours: [Ink] (`onSurface`, the default), [Ember] (`primary`, an
 * editor header's Undo, Redo, Share and ⋯), [Muted] (`onSurfaceVariant`, secondary actions and a hidden item's eye) and
 * [Error] (`error`, a destructive action such as Delete layer). A disabled button draws its tone at the disabled opacity.
 */
enum class SenkoIconTone {
    Ink, Ember, Muted, Error;

    @Composable
    fun color(): Color = when (this) {
        Ink -> MaterialTheme.colorScheme.onSurface
        Ember -> MaterialTheme.colorScheme.primary
        Muted -> MaterialTheme.colorScheme.onSurfaceVariant
        Error -> MaterialTheme.colorScheme.error
    }
}

/**
 * The same button around a drawn glyph that no vector can be (the browser's open-tabs count): [glyph] is drawn in
 * the 18 dp glyph box, at least that size, in its [tone] ([LocalContentColor]; ink by default).
 */
@Composable
fun SenkoIconButton(
    contentDescription: String,
    onClick: () -> Unit,
    selected: Boolean? = null,
    enabled: Boolean = true,
    modifier: Modifier = Modifier,
    fillSlot: Boolean = false,
    tone: SenkoIconTone = SenkoIconTone.Ink,
    glyph: @Composable () -> Unit,
) {
    SenkoIconButtonFrame(contentDescription, onClick, selected, enabled, fillSlot, modifier) {
        CompositionLocalProvider(LocalContentColor provides tone.color()) {
            Box(Modifier.sizeIn(minWidth = SenkoIconSize.control, minHeight = SenkoIconSize.control), contentAlignment = Alignment.Center) { glyph() }
        }
    }
}

@Composable
private fun SenkoIconButtonFrame(
    contentDescription: String,
    onClick: () -> Unit,
    selected: Boolean?,
    enabled: Boolean,
    fillSlot: Boolean,
    modifier: Modifier,
    toggle: Boolean = false,
    announcement: String? = null,
    onLongClick: (() -> Unit)? = null,
    glyph: @Composable () -> Unit,
) {
    val colors = MaterialTheme.colorScheme
    // Only a button with a selected state has a circle. Clear keeps the raised colour's channels, so the fade does not
    // pass through a darker tint.
    val circle = if (selected == null) null else animateColorAsState(
        if (selected) colors.surfaceContainerHigh else colors.surfaceContainerHigh.copy(alpha = 0f),
        senkoSpec(SenkoMotion.QUICK), label = "iconCircle",
    )
    val target = if (fillSlot) modifier.sizeIn(minWidth = SenkoControl.hitArea, minHeight = SenkoControl.hitArea)
    else modifier.size(SenkoControl.hitArea).clip(CircleShape)
    Box(
        // The tagged node is the one TalkBack stop with the name, role and click. Any glyph node under a merging node
        // makes Compose give the name to a child accessibility node instead (the tagged node reads no name), so the
        // glyph's semantics are cleared here; the caller's own semantics (state, tag) sit before this and stay.
        // The toggle form's role and checked state come from toggleable; the name is set here as for the button.
        (if (toggle) target.toggleable(selected == true, enabled = enabled, role = Role.Checkbox) { onClick() }
        else if (onLongClick == null) target.clickable(enabled = enabled, role = Role.Button, onClick = onClick)
        else target.combinedClickable(enabled = enabled, role = Role.Button, onLongClick = onLongClick, onClick = onClick))
            .clearAndSetSemantics {
                this.contentDescription = contentDescription
                if (selected != null && !toggle) this.selected = selected
                // The confirmation word, read out while it shows; the name stays.
                if (announcement != null) { stateDescription = announcement; liveRegion = LiveRegionMode.Polite }
            }
            .alpha(if (enabled) 1f else SenkoOpacity.disabled),
        contentAlignment = Alignment.Center,
    ) {
        Box(
            Modifier.size(SenkoControl.Circle.diameter).drawBehind { circle?.let { drawCircle(it.value) } },
            contentAlignment = Alignment.Center,
        ) { glyph() }
    }
}
