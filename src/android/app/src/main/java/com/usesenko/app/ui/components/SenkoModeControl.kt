package com.usesenko.app.ui.components

import androidx.compose.animation.core.Animatable
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.*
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
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import com.usesenko.app.ui.direction.inReadingDirection
import com.usesenko.app.ui.theme.LocalReduceMotion
import com.usesenko.app.ui.theme.SenkoControl
import com.usesenko.app.ui.theme.SenkoMotion

/** The last mode each control showed, keyed by its modes, so a control rebuilt for another mode slides over from it. */
private val modeControlMemory = mutableMapOf<String, Int>()

/** A mode of a [SenkoModeControl]. [iconTint]: the Senko mark's primary (ember) on a Senko surface's mode; null draws the icon in onSurface like the label. */
data class SuiteMode<T>(val value: T, val label: String, val icon: androidx.compose.ui.graphics.vector.ImageVector, val tag: String = "", val iconTint: androidx.compose.ui.graphics.Color? = null)

/** Senko Style 1.0 mode control (moved from `SuiteModeControl`): icon and label modes; the selection pill slides between them. */
@Composable
fun <T> SenkoModeControl(modes: List<SuiteMode<T>>, selection: T, onSelect: (T) -> Unit, modifier: Modifier = Modifier) {
    val colors = MaterialTheme.colorScheme
    val reduceMotion = LocalReduceMotion.current
    val index = modes.indexOfFirst { it.value == selection }.coerceAtLeast(0)
    val key = modes.joinToString("|") { it.tag.ifEmpty { it.label } }
    val position = remember(key) { Animatable((modeControlMemory[key] ?: index).toFloat()) }
    LaunchedEffect(key, index, reduceMotion) {
        modeControlMemory[key] = index
        if (reduceMotion) position.snapTo(index.toFloat())
        else position.animateTo(index.toFloat(), SenkoMotion.tween(SenkoMotion.EMPHASIZED))
    }
    val pill = colors.surfaceContainerHigh
    val pillBorder = colors.outlineVariant
    val outer = RoundedCornerShape(SenkoControl.ModeControl.radius)
    val inner = RoundedCornerShape(SenkoControl.ModeControl.pillRadius)
    Row(modifier.fillMaxWidth().clip(outer).background(colors.surfaceContainer)
        .border(1.dp, colors.outlineVariant, outer).padding(5.dp)
        .drawBehind {
            if (modes.isEmpty()) return@drawBehind
            val gap = 4.dp.toPx()
            val itemWidth = (size.width - gap * (modes.size - 1)) / modes.size
            val topLeft = Offset((itemWidth + gap) * position.value, 0f)
            val corner = CornerRadius(SenkoControl.ModeControl.pillRadius.toPx())
            // Under the selected segment: the segments mirror, so the pill does too.
            inReadingDirection {
                drawRoundRect(pill, topLeft, Size(itemWidth, size.height), corner)
                drawRoundRect(pillBorder, topLeft, Size(itemWidth, size.height), corner, style = Stroke(1.dp.toPx()))
            }
        },
        horizontalArrangement = Arrangement.spacedBy(4.dp)) {
        modes.forEach { mode ->
            val active = mode.value == selection
            Column(Modifier.weight(1f).heightIn(min = SenkoControl.ModeControl.height).clip(inner)
                .clickable(role = Role.Tab) { onSelect(mode.value) }.semantics { selected = active }
                .testTag(mode.tag).padding(horizontal = 4.dp, vertical = 6.dp),
                horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.Center) {
                Icon(mode.icon, null, Modifier.size(20.dp), tint = mode.iconTint ?: colors.onSurface)
                Spacer(Modifier.height(4.dp))
                Text(mode.label, color = colors.onSurface, style = MaterialTheme.typography.labelSmall, textAlign = TextAlign.Center)
            }
        }
    }
}
