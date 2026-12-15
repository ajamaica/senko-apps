package com.usesenko.app.ui.editor

import com.usesenko.app.ui.theme.SenkoBorder
import com.usesenko.app.ui.theme.SenkoIconSize
import com.usesenko.app.ui.theme.SenkoRadius
import com.usesenko.app.ui.theme.SenkoType
import androidx.annotation.StringRes
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.text.BasicText
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.IntrinsicSize
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.rememberTextMeasurer
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp

/** One tab of an editor's wide panel (Photos: Properties | History; Videos: Inspector | History). [tag] is the whole test tag. iOS twin: EditorPanelTab. */
interface EditorPanelTab {
    @get:StringRes val titleRes: Int
    val icon: ImageVector
    val tag: String
    /** The icon is the Senko mark: it wears primary (ember) whether selected or not. */
    val senkoMark: Boolean get() = false
}

/** The tabs as a segmented row of icon-and-label buttons, each with its own test tag; the selected one on the primary 12 % fill. iOS twin: EditorPanelTabs. */
@Composable
fun <T : EditorPanelTab> EditorPanelTabs(tabs: List<T>, selection: T, onSelect: (T) -> Unit, modifier: Modifier = Modifier) {
    val primary = MaterialTheme.colorScheme.primary
    val shape = RoundedCornerShape(SenkoRadius.md)
    val style = MaterialTheme.typography.labelLarge
    val titles = tabs.map { stringResource(it.titleRes) }
    val measurer = rememberTextMeasurer()
    val density = LocalDensity.current
    BoxWithConstraints(modifier.fillMaxWidth()) {
        // Icon beside the title when every title fits its share whole (semibold, as when selected); otherwise (long words,
        // such as German's "Eigenschaften", in Videos' 320 dp inspector) the icon goes above the title, so none is cut.
        val share = (maxWidth - 4.dp - 2.dp * (tabs.size - 1)) / tabs.size
        val widest = with(density) { titles.maxOf { measurer.measure(it, style.copy(fontWeight = FontWeight.SemiBold)).size.width }.toDp() }
        val stacked = widest + 18.dp + 6.dp + 16.dp > share
        // Stacked titles step down from labelMedium to the type floor (micro, 11) until each word fits the tab; a title
        // still too wide takes a second line, so no title is ever cut. Tabs share the tallest one's height.
        val small = MaterialTheme.typography.labelMedium
        val room = share - 4.dp
        val stackedSizes = if (!stacked) emptyList() else titles.map { title ->
            val words = title.split(' ').filter { it.isNotEmpty() }
            var size = small.fontSize.value
            val floor = SenkoType.Base.micro.fontSize.value
            fun fits(sp: Float) = words.all { word ->
                with(density) { measurer.measure(word, small.copy(fontSize = sp.sp, fontWeight = FontWeight.SemiBold)).size.width.toDp() } <= room
            }
            while (size > floor && !fits(size)) size = maxOf(floor, size - 0.5f)
            size.sp
        }
        Row(Modifier.fillMaxWidth().height(IntrinsicSize.Min).clip(RoundedCornerShape(SenkoRadius.md))
            .background(MaterialTheme.colorScheme.surfaceContainerHigh).padding(2.dp),
            horizontalArrangement = Arrangement.spacedBy(2.dp)) {
            tabs.forEachIndexed { index, tab ->
                val selected = tab == selection
                val ink = if (selected) primary else MaterialTheme.colorScheme.onSurfaceVariant
                val tabModifier = Modifier.weight(1f).fillMaxHeight().heightIn(min = 48.dp).clip(shape)
                    .background(if (selected) primary.copy(alpha = .12f) else Color.Transparent, shape)
                    .then(if (selected) Modifier.border(SenkoBorder.regular, primary.copy(alpha = .35f), shape) else Modifier)
                    .clickable(role = Role.Tab, onClick = { onSelect(tab) }).semantics { this.selected = selected }
                    .testTag(tab.tag)
                val weight = if (selected) FontWeight.SemiBold else FontWeight.Medium
                if (stacked) {
                    Column(tabModifier.padding(horizontal = 2.dp, vertical = 4.dp), horizontalAlignment = Alignment.CenterHorizontally,
                        verticalArrangement = Arrangement.Center) {
                        Icon(tab.icon, null, Modifier.size(SenkoIconSize.control), tint = if (tab.senkoMark) primary else ink)
                        BasicText(titles[index], style = small.copy(color = ink, fontWeight = weight, fontSize = stackedSizes[index],
                            textAlign = TextAlign.Center), maxLines = 2)
                    }
                } else {
                    Row(tabModifier.padding(horizontal = 8.dp), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.Center) {
                        Icon(tab.icon, null, Modifier.size(SenkoIconSize.control), tint = if (tab.senkoMark) primary else ink); Spacer(Modifier.width(6.dp))
                        BasicText(titles[index], style = style.copy(color = ink, fontWeight = weight), maxLines = 1)
                    }
                }
            }
        }
    }
}
