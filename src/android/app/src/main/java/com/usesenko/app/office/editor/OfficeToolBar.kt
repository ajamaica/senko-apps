package com.usesenko.app.office.editor

import androidx.compose.foundation.background
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.isImeVisible
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.widthIn
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.MaterialTheme
import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.unit.dp
import com.usesenko.app.ui.components.SenkoStackedToolButton

/**
 * One tab of the editors' bottom tool bar: its icon and label, its test tag, whether its tools are open ([selected]),
 * and whether it can be used now.
 */
data class OfficeToolBarItem(
    val icon: ImageVector,
    val label: String,
    val tag: String,
    val selected: Boolean = false,
    val enabled: Boolean = true,
    val onClick: () -> Unit,
)

/**
 * The editors' phone shell (Docs, Slides, Sheets; iOS twin `OfficeToolBar`): the ribbon's tabs at the bottom, each an
 * icon over its name, as Videos' and Photos' tool strips. A hairline over it ([divider]: off where the chrome draws its
 * own), on [background]. The keyboard covers it: it never rides up on the keyboard, so it draws nothing while the
 * keyboard is up (the editors' keyboard bars hold the formatting row then). Tabs share the width equally; with
 * [equalWidths] off each takes its label's width and the room left over is spread between them (Docs' five tabs: a
 * long name such as German "Formatvorlagen" shows whole), and the row scrolls if even that is too wide.
 */
@OptIn(ExperimentalLayoutApi::class)
@Composable
fun OfficeToolBar(
    items: List<OfficeToolBarItem>,
    modifier: Modifier = Modifier,
    background: androidx.compose.ui.graphics.Color = MaterialTheme.colorScheme.surface,
    divider: Boolean = true,
    equalWidths: Boolean = true,
) {
    if (WindowInsets.isImeVisible) return
    Column(modifier.fillMaxWidth().background(background).testTag("office.toolBar")) {
        if (divider) HorizontalDivider(color = MaterialTheme.colorScheme.outlineVariant)
        val row = if (equalWidths) Modifier.fillMaxWidth() else Modifier.fillMaxWidth().horizontalScroll(rememberScrollState())
        Row(
            row.padding(horizontal = 8.dp, vertical = 4.dp),
            horizontalArrangement = if (equalWidths) Arrangement.spacedBy(4.dp) else Arrangement.SpaceAround,
        ) {
            items.forEach { item ->
                SenkoStackedToolButton(
                    item.icon, item.label, item.label, enabled = item.enabled,
                    modifier = (if (equalWidths) Modifier.weight(1f) else Modifier.widthIn(min = 56.dp)).heightIn(min = 52.dp).testTag(item.tag),
                    selected = item.selected, singleLine = true, onClick = item.onClick,
                )
            }
        }
    }
}
