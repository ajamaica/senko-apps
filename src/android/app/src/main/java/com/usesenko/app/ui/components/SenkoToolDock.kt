package com.usesenko.app.ui.components

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.MaterialTheme
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.ExperimentalComposeUiApi
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.testTagsAsResourceId
import androidx.compose.ui.unit.dp
import com.usesenko.app.ui.theme.SenkoBorder
import com.usesenko.app.ui.theme.SenkoSpace

/**
 * One item of a [SenkoToolDock]: a tool group ([selected] while its panel is open) or, with [isAction], the app's own
 * action in ember. [holdMenu] is what a long press opens, given the menu's close; null: nothing.
 */
class SenkoToolDockItem(
    val label: String,
    val icon: ImageVector,
    val tag: String,
    val selected: Boolean = false,
    val enabled: Boolean = true,
    val isAction: Boolean = false,
    val holdMenu: (@Composable (close: () -> Unit) -> Unit)? = null,
    val onClick: () -> Unit,
)

/**
 * Tool dock: a document editor's tool groups along the bottom of a phone, icon over label, sharing the width, then its one
 * action in ember at the end; at least 52 tall on `paper` under a `line` hairline. A label shrinks to its tile before it
 * cuts. iOS twin: SenkoToolDock.
 */
@Composable
fun SenkoToolDock(items: List<SenkoToolDockItem>, modifier: Modifier = Modifier) {
    val colors = MaterialTheme.colorScheme
    Column(modifier.fillMaxWidth().background(colors.background)) {
        HorizontalDivider(thickness = SenkoBorder.regular, color = colors.outlineVariant)
        Row(
            Modifier.fillMaxWidth().heightIn(min = SenkoToolDockHeight).padding(horizontal = SenkoSpace.s8),
            horizontalArrangement = Arrangement.spacedBy(SenkoSpace.s4), verticalAlignment = Alignment.CenterVertically,
        ) {
            for (item in items.filter { !it.isAction } + items.filter { it.isAction }) DockTile(item, Modifier.weight(1f))
        }
    }
}

@OptIn(ExperimentalComposeUiApi::class)
@Composable
private fun DockTile(item: SenkoToolDockItem, modifier: Modifier) {
    var held by remember { mutableStateOf(false) }
    Box(modifier) {
        SenkoStackedToolButton(
            item.icon, item.label, item.label, enabled = item.enabled, modifier = Modifier.fillMaxWidth().testTag(item.tag),
            tint = if (item.isAction) MaterialTheme.colorScheme.primary else Color.Unspecified,
            selected = if (item.isAction) null else item.selected, singleLine = true, fitLabel = true,
            onLongClick = if (item.holdMenu != null) ({ held = true }) else null, onClick = item.onClick,
        )
        item.holdMenu?.let { rows -> SenkoMenu(held, { held = false }, Modifier.semantics { testTagsAsResourceId = true }, alignEnd = true) { rows { held = false } } }
    }
}

private val SenkoToolDockHeight = 52.dp
