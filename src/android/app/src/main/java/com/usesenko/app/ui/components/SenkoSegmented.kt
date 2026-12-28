package com.usesenko.app.ui.components

import androidx.compose.animation.core.Animatable
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.size
import androidx.compose.material3.Icon
import androidx.compose.ui.graphics.vector.ImageVector
import com.usesenko.app.ui.theme.SenkoIconSize
import androidx.compose.foundation.layout.IntrinsicSize
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.selection.selectableGroup
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.text.style.TextAlign
import com.usesenko.app.ui.direction.inReadingDirection
import com.usesenko.app.ui.theme.LocalReduceMotion
import com.usesenko.app.ui.theme.SenkoBorder
import com.usesenko.app.ui.theme.SenkoControl
import com.usesenko.app.ui.theme.SenkoMotion
import com.usesenko.app.ui.theme.SenkoRadius
import com.usesenko.app.ui.theme.SenkoSpace
import com.usesenko.app.ui.theme.SenkoType
import androidx.compose.ui.draw.alpha
import com.usesenko.app.ui.theme.SenkoOpacity

/** Left edge and width of the pill for a fractional [position] among [count] equal segments [width] wide in all, each inset by [inset]. */
internal fun segmentedPill(position: Float, count: Int, width: Float, inset: Float): Pair<Float, Float> {
    val segment = width / count
    return segment * position + inset to segment - 2 * inset
}

/**
 * Senko Style 1.0 segmented control for 2 to 4 choices: 48 dp minimum, selected is `raised` with an ink label. The
 * raised pill slides to a new selection, and jumps there under reduced motion. [enabled]
 * false dims the control to 0.4 and stops choosing (a switch that must hold while work runs). [optionTag] gives each segment
 * a test tag of its own (a form whose tests tap one choice by name). [optionIcon] gives a segment a leading glyph
 * (`icon.control`, ink) before its label (Photos' Paint and Erase); the segment's height and semantics are unchanged.
 */
@Composable
fun <T> SenkoSegmented(
    options: List<Pair<T, String>>,
    selection: T,
    onSelect: (T) -> Unit,
    modifier: Modifier = Modifier,
    enabled: Boolean = true,
    optionTag: ((T) -> String)? = null,
    optionIcon: ((T) -> ImageVector?)? = null,
) {
    val colors = MaterialTheme.colorScheme
    val outer = RoundedCornerShape(SenkoRadius.md)
    val reduceMotion = LocalReduceMotion.current
    val values = options.map { it.first }
    val index = values.indexOf(selection)
    // Other options, or a first selection, start the pill under its segment rather than sliding it from an old place.
    val position = remember(values, index >= 0) { Animatable(index.toFloat()) }
    LaunchedEffect(position, index, reduceMotion) {
        if (index < 0) return@LaunchedEffect
        if (reduceMotion) position.snapTo(index.toFloat())
        else position.animateTo(index.toFloat(), SenkoMotion.tween(SenkoMotion.STANDARD))
    }
    val pill = colors.surfaceContainerHigh
    Row(
        modifier.fillMaxWidth().height(IntrinsicSize.Min).heightIn(min = SenkoControl.hitArea).clip(outer)
            .alpha(if (enabled) 1f else SenkoOpacity.disabled)
            .background(colors.surfaceContainer).border(SenkoBorder.regular, colors.outlineVariant, outer)
            .drawBehind {
                if (index < 0) return@drawBehind
                val inset = SenkoSpace.s2.toPx()
                val (left, width) = segmentedPill(position.value, options.size, size.width, inset)
                // Under the selected segment: the segments mirror, so the pill does too.
                inReadingDirection {
                    drawRoundRect(pill, Offset(left, inset), Size(width, size.height - 2 * inset), CornerRadius(SenkoRadius.sm.toPx()))
                }
            }
            .selectableGroup(),
    ) {
        options.forEach { (value, label) ->
            val on = value == selection
            Box(
                // Each segment's touch area fills the 48 dp control; the selected pill is drawn 2 dp inside it.
                Modifier.weight(1f).fillMaxHeight().heightIn(min = SenkoControl.hitArea)
                    .selectable(selected = on, enabled = enabled, role = Role.RadioButton, onClick = { onSelect(value) })
                    .then(if (optionTag != null) Modifier.testTag(optionTag(value)) else Modifier)
                    .padding(SenkoSpace.s2)
                    .padding(horizontal = SenkoSpace.s8, vertical = SenkoSpace.s8),
                contentAlignment = Alignment.Center,
            ) {
                val icon = optionIcon?.invoke(value)
                if (icon == null) Text(label, style = if (on) SenkoType.emphasis(SenkoType.footnote) else SenkoType.footnote, color = colors.onSurface, textAlign = TextAlign.Center)
                else Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(SenkoSpace.s6)) {
                    Icon(icon, null, Modifier.size(SenkoIconSize.control).testTag("senko-segment-icon"), tint = colors.onSurface)
                    Text(label, style = if (on) SenkoType.emphasis(SenkoType.footnote) else SenkoType.footnote, color = colors.onSurface, textAlign = TextAlign.Center)
                }
            }
        }
    }
}
