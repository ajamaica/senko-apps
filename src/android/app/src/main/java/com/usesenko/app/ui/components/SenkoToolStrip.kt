package com.usesenko.app.ui.components

import androidx.compose.foundation.ScrollState
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.material3.VerticalDivider
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.layout.boundsInParent
import androidx.compose.ui.layout.onPlaced
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.disabled
import androidx.compose.ui.semantics.role
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.stateDescription
import androidx.compose.ui.text.style.Hyphens
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.Density
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import com.usesenko.app.office.editor.hand
import com.usesenko.app.ui.editor.EditorTip
import com.usesenko.app.ui.theme.LocalReduceMotion
import com.usesenko.app.ui.theme.SenkoBorder
import com.usesenko.app.ui.theme.SenkoIconSize
import com.usesenko.app.ui.theme.SenkoMotion
import com.usesenko.app.ui.theme.SenkoRadius
import com.usesenko.app.ui.theme.SenkoSpace
import com.usesenko.app.ui.theme.SenkoType
import kotlin.math.floor
import kotlin.math.roundToInt

/** One tool or mode of a [SenkoToolStrip]. [tag] is its test tag; [hint] is what TalkBack adds (why the tool is off). */
class SenkoToolStripItem(
    val tag: String,
    val label: String,
    val icon: ImageVector,
    val selected: Boolean = false,
    val enabled: Boolean = true,
    val hint: String? = null,
    val onClick: () -> Unit,
)

enum class SenkoToolStripAxis { Strip, Column, Rail }

/** The strip's documented sizes, in dp (docs/design/senko-style.md, "Studio chrome"). */
object SenkoToolStripMetrics {
    /** The strip along the bottom: its height. */
    const val STRIP = 64f
    /** What a tile of a scrolling strip starts from, at the default text size. */
    const val STRIP_TILE = 64f
    /** The least width of a tile that shares the strip, at the default text size: under it the strip scrolls. */
    const val STRIP_TILE_MIN = 56f
    const val COLUMN = 60f
    const val TILE = 52f
    const val RAIL = 80f
    /** The labels stop growing here, as the system's navigation bars do; a long press shows the name. */
    const val FONT_CAP = 1.3f

    /**
     * A tile's room in a strip [available] wide at [fontScale]: an equal share of it while every share is wide enough, else
     * the width split into the most whole tiles that fit, so no label is cut at the edge.
     */
    fun cell(available: Float, count: Int, fontScale: Float): Float {
        if (count <= 0 || available <= 0f) return STRIP_TILE
        val share = available / count
        if (share >= STRIP_TILE_MIN * fontScale) return share
        val whole = floor(available / (STRIP_TILE * fontScale)).toInt().coerceIn(1, count)
        return available / whole
    }
}

/**
 * A studio editor's tools or modes (docs/design/senko-style.md, "Studio chrome"): icon over label on `surface`, as a strip
 * along the bottom, a column beside the stage or a rail in landscape. Selected: the tile on `raised`, icon and label in
 * `ink`, the label in its medium form. The selected tile is brought into view. iOS twin: SenkoToolStrip.
 */
@Composable
fun SenkoToolStrip(items: List<SenkoToolStripItem>, label: String, tag: String, modifier: Modifier = Modifier, axis: SenkoToolStripAxis = SenkoToolStripAxis.Strip) {
    val colors = MaterialTheme.colorScheme
    val density = LocalDensity.current
    CompositionLocalProvider(LocalDensity provides Density(density.density, minOf(density.fontScale, SenkoToolStripMetrics.FONT_CAP))) {
        val frame = modifier.background(colors.surfaceContainer).semantics { contentDescription = label }.testTag(tag)
        if (axis == SenkoToolStripAxis.Strip) Column(frame.fillMaxWidth()) {
            HorizontalDivider(thickness = SenkoBorder.regular, color = colors.outlineVariant)
            StripRow(items)
        } else Row(frame.width((if (axis == SenkoToolStripAxis.Column) SenkoToolStripMetrics.COLUMN else SenkoToolStripMetrics.RAIL).dp)) {
            if (axis == SenkoToolStripAxis.Rail) VerticalDivider(thickness = SenkoBorder.regular, color = colors.outlineVariant)
            StripColumn(items, axis, Modifier.weight(1f))
            if (axis == SenkoToolStripAxis.Column) VerticalDivider(thickness = SenkoBorder.regular, color = colors.outlineVariant)
        }
    }
}

@Composable
private fun StripRow(items: List<SenkoToolStripItem>) = BoxWithConstraints(Modifier.fillMaxWidth().padding(horizontal = SenkoSpace.s8)) {
    val scale = LocalDensity.current.fontScale
    val cell = SenkoToolStripMetrics.cell(maxWidth.value, items.size, scale).dp
    val scroll = rememberScrollState()
    val selected = items.indexOfFirst { it.selected }
    val places = remember { HashMap<Int, Rect>() }
    SelectedInView(scroll, selected, cell, places, horizontal = true)
    Row(
        Modifier.horizontalScroll(scroll).heightIn(min = SenkoToolStripMetrics.STRIP.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        items.forEachIndexed { i, item ->
            Box(Modifier.width(cell).onPlaced { places[i] = it.boundsInParent() }, contentAlignment = Alignment.Center) {
                Box(Modifier.width(cell - SenkoSpace.s2)) { Tile(item, SenkoToolStripAxis.Strip) }
            }
        }
    }
}

@Composable
private fun StripColumn(items: List<SenkoToolStripItem>, axis: SenkoToolStripAxis, modifier: Modifier) = BoxWithConstraints(modifier.fillMaxHeight()) {
    val scroll = rememberScrollState()
    val selected = items.indexOfFirst { it.selected }
    val places = remember { HashMap<Int, Rect>() }
    SelectedInView(scroll, selected, maxHeight, places, horizontal = false)
    Column(
        Modifier.fillMaxWidth().verticalScroll(scroll).padding(horizontal = SenkoSpace.s4, vertical = SenkoSpace.s8),
        verticalArrangement = Arrangement.spacedBy(SenkoSpace.s4),
    ) {
        items.forEachIndexed { i, item -> Box(Modifier.onPlaced { places[i] = it.boundsInParent() }) { Tile(item, axis) } }
    }
}

/** Scrolls to the selected tile: at once when the tiles are laid out or their [room] changes, gliding when the choice does. */
@Composable
private fun SelectedInView(scroll: ScrollState, selected: Int, room: Dp, places: Map<Int, Rect>, horizontal: Boolean) {
    val reduceMotion = LocalReduceMotion.current
    val shown = remember { arrayOfNulls<Dp>(1) }
    LaunchedEffect(selected, room, scroll.maxValue) {
        val place = places[selected] ?: return@LaunchedEffect
        val start = if (horizontal) place.left else place.top
        val end = if (horizontal) place.right else place.bottom
        val target = when {
            start < scroll.value -> start
            end > scroll.value + scroll.viewportSize -> end - scroll.viewportSize
            else -> null
        }?.roundToInt()?.coerceIn(0, scroll.maxValue)
        val relaid = shown[0] != room
        shown[0] = room
        if (target == null) return@LaunchedEffect
        if (relaid || reduceMotion) scroll.scrollTo(target) else scroll.animateScrollTo(target, SenkoMotion.tween(SenkoMotion.STANDARD))
    }
}

@Composable
private fun Tile(item: SenkoToolStripItem, axis: SenkoToolStripAxis) = EditorTip(item.label) { tip ->
    val colors = MaterialTheme.colorScheme
    val ink = if (item.enabled) colors.onSurface else colors.onSurfaceVariant
    Column(
        Modifier.fillMaxWidth().heightIn(min = SenkoToolStripMetrics.TILE.dp).clip(RoundedCornerShape(SenkoRadius.md)).then(tip)
            .background(if (item.selected) colors.surfaceContainerHigh else Color.Transparent)
            .clickable(enabled = item.enabled, onClick = item.onClick).hand()
            .semantics(mergeDescendants = true) {
                contentDescription = item.label; role = Role.Tab; selected = item.selected
                item.hint?.let { stateDescription = it }
                if (!item.enabled) disabled()
            }.testTag(item.tag),
        horizontalAlignment = Alignment.CenterHorizontally,
        verticalArrangement = Arrangement.spacedBy(if (axis == SenkoToolStripAxis.Column) SenkoSpace.s2 else SenkoSpace.s4, Alignment.CenterVertically),
    ) {
        Icon(item.icon, null, Modifier.size(SenkoIconSize.control), tint = ink)
        val caption = if (item.selected) SenkoType.emphasis(SenkoType.caption) else SenkoType.caption
        when (axis) {
            SenkoToolStripAxis.Strip -> SenkoFitText(item.label, caption, ink)
            SenkoToolStripAxis.Column -> Label(item.label, SenkoType.micro, ink)
            SenkoToolStripAxis.Rail -> Label(item.label, caption, ink)
        }
    }
}

@Composable
private fun Label(text: String, style: androidx.compose.ui.text.TextStyle, ink: Color) =
    Text(text, color = ink, style = style.copy(hyphens = Hyphens.Auto), maxLines = 2, textAlign = TextAlign.Center)
