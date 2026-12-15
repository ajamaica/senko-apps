package com.usesenko.app.ui.chat

import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.TextSnippet
import androidx.compose.material.icons.filled.Check
import androidx.compose.material.icons.filled.Close
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.role
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.usesenko.app.R
import com.usesenko.app.ui.theme.ChatColors
import com.usesenko.app.ui.components.SenkoDialog
import com.usesenko.app.ui.components.SenkoDialogAction
import com.usesenko.app.ui.theme.SenkoIconSize

@Composable
// style: exception (Chat content: a pasted text kept in the composer as a tile)
fun PastedTextChip(pasted: PastedText, onRemove: () -> Unit) {
    var preview by remember(pasted.id) { mutableStateOf(false) }
    val removeLabel = stringResource(R.string.delete) + " " + pasted.placeholder
    Box(Modifier.size(72.dp, 70.dp).testTag("paste.slot.${pasted.id}")) {
        Surface(
            onClick = { preview = true },
            modifier = Modifier.align(Alignment.BottomStart).size(64.dp)
                .testTag("paste.preview.${pasted.id}").semantics { role = Role.Button },
            // style: exception (Chat content: the pasted-text tile in the composer)
            shape = RoundedCornerShape(8.dp),
            color = MaterialTheme.colorScheme.surfaceVariant,
            // style: exception (Chat content: a pasted text kept in the composer as a tile)
            border = BorderStroke(1.dp, ChatColors.thumbnailBorder),
        ) {
            Column(horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.Center) {
                Icon(Icons.AutoMirrored.Filled.TextSnippet, null, Modifier.size(SenkoIconSize.control))
                // style: exception (Chat content: a pasted text kept in the composer as a tile)
                Text("#${pasted.id}", style = MaterialTheme.typography.labelSmall, fontSize = 10.sp,
                    color = MaterialTheme.colorScheme.onSurface, maxLines = 1)
                // style: exception (Chat content: a pasted text kept in the composer as a tile)
                Text(pasted.text.length.toString(), style = MaterialTheme.typography.labelSmall, fontSize = 9.sp, maxLines = 1)
            }
        }
        Surface(
            onClick = onRemove,
            modifier = Modifier.align(Alignment.TopEnd).size(20.dp).testTag("paste.remove.${pasted.id}")
                .semantics { role = Role.Button; contentDescription = removeLabel },
            // style: exception (Chat content: the pasted-text tile in the composer)
            shape = CircleShape, border = BorderStroke(0.5.dp, ChatColors.thumbnailBorder),
        ) {
            Box(contentAlignment = Alignment.Center) { Icon(Icons.Default.Close, null, Modifier.size(SenkoIconSize.small)) }
        }
    }
    if (preview) {
        SenkoDialog(
            title = "${pasted.placeholder}  ·  ${pasted.text.length}",
            text = null,
            actions = listOf(SenkoDialogAction(stringResource(android.R.string.ok), Icons.Default.Check, onClick = { preview = false })),
            onDismiss = { preview = false },
        ) {
            Text(pasted.text, style = MaterialTheme.typography.bodySmall,
                modifier = Modifier.heightIn(max = 420.dp).verticalScroll(rememberScrollState()).testTag("paste.text"))
        }
    }
}
