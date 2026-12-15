package com.usesenko.app.ui.components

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
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.text.style.TextAlign
import com.usesenko.app.ui.theme.SenkoBorder
import com.usesenko.app.ui.theme.SenkoControl
import com.usesenko.app.ui.theme.SenkoRadius
import com.usesenko.app.ui.theme.SenkoSpace
import com.usesenko.app.ui.theme.SenkoType
import androidx.compose.ui.draw.alpha
import com.usesenko.app.ui.theme.SenkoOpacity

/**
 * Senko Style 1.0 segmented control for 2 to 4 choices: 48 dp minimum, selected is `raised` with an ink label. [enabled]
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
    Row(
        modifier.fillMaxWidth().height(IntrinsicSize.Min).heightIn(min = SenkoControl.hitArea).clip(outer)
            .alpha(if (enabled) 1f else SenkoOpacity.disabled)
            .background(colors.surfaceContainer).border(SenkoBorder.regular, colors.outlineVariant, outer)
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
                    .clip(RoundedCornerShape(SenkoRadius.sm))
                    .background(if (on) colors.surfaceContainerHigh else colors.surfaceContainer)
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
