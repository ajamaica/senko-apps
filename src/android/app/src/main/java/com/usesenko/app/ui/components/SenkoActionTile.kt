package com.usesenko.app.ui.components

import androidx.compose.foundation.LocalIndication
import androidx.compose.foundation.clickable
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.runtime.Composable
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.stateDescription
import androidx.compose.ui.unit.dp
import com.usesenko.app.ui.theme.SenkoIconSize
import com.usesenko.app.ui.theme.SenkoOpacity
import com.usesenko.app.ui.theme.SenkoSpace
import com.usesenko.app.ui.theme.SenkoType
import com.usesenko.app.ui.theme.senkoPress

/**
 * Action tile: one of an app shell menu's actions (Share, Export, Print, Copy), an ember glyph over its `caption` label on
 * a card, at least 62 tall; the caller shares its row's width out. The label shrinks before it cuts. Disabled dims to
 * `opacity.disabled`; [note] is why, read by TalkBack after the label. iOS twin: SenkoActionTile.
 */
@Composable
fun SenkoActionTile(
    label: String,
    icon: ImageVector,
    onClick: () -> Unit,
    modifier: Modifier = Modifier,
    enabled: Boolean = true,
    note: String? = null,
) {
    val colors = MaterialTheme.colorScheme
    val presses = remember { MutableInteractionSource() }
    Column(
        modifier.senkoPress(presses).senkoCard()
            .clickable(presses, LocalIndication.current, enabled = enabled, role = Role.Button, onClick = onClick)
            .then(if (note != null) Modifier.semantics { stateDescription = note } else Modifier)
            .heightIn(min = SenkoActionTileMinHeight).padding(SenkoSpace.s4)
            .alpha(if (enabled) 1f else SenkoOpacity.disabled),
        horizontalAlignment = Alignment.CenterHorizontally,
        verticalArrangement = Arrangement.spacedBy(SenkoSpace.s4, Alignment.CenterVertically),
    ) {
        Icon(icon, null, Modifier.size(SenkoIconSize.control), tint = colors.primary)
        SenkoFitText(label, SenkoType.caption, colors.onSurface)
    }
}

private val SenkoActionTileMinHeight = 62.dp
