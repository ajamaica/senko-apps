package com.usesenko.app.ui.chat.blocks.checklist

import com.usesenko.app.ui.components.SenkoCheckbox
import com.usesenko.app.ui.components.SenkoIconTone
import com.usesenko.app.ui.components.SenkoIconButton
import androidx.compose.ui.graphics.Color
import com.usesenko.app.ui.components.senkoCard
import android.text.format.DateUtils
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.selection.toggleable
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Checklist
import androidx.compose.material.icons.filled.OpenInFull
import androidx.compose.material3.Checkbox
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
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextDecoration
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import com.usesenko.app.R
import com.usesenko.app.ui.chat.blocks.RichBlockRenderer
import com.usesenko.app.ui.components.SenkoCloseButton
import com.usesenko.app.ui.theme.SenkoIconSize
import com.usesenko.app.ui.theme.SenkoSpace
import com.usesenko.app.ui.chat.blocks.RichFullScreenDialog

object ChecklistBlockRenderer : RichBlockRenderer {
    override val language = ChecklistBlock.LANGUAGE
    override val maxBytes = ChecklistBlock.MAX_BYTES
    @Composable override fun Render(body: String): Boolean = ChecklistCard(body)
}

/**
 * Renders a ```checklist block with local ticks (Android has no reminders command, so even an
 * `apple-reminders` block is ticked locally). Returns false when the body is not a valid block.
 */
@Composable
fun ChecklistCard(body: String, modifier: Modifier = Modifier): Boolean {
    val block = remember(body) { ChecklistBlock.parse(body) } ?: return false
    val context = LocalContext.current
    val store = remember { ChecklistTicks.get(context) }
    val model = remember(body) { ChecklistTickModel(block, body, store) }
    val done = model.done
    var fullScreen by remember { mutableStateOf(false) }
    val toggle: (Int) -> Unit = model::toggle
    val heading = block.title ?: block.list ?: stringResource(R.string.chat_checklist_title)
    val progress = "${model.doneCount}/${done.size}"

    // The card look is senkoCard; Surface stays for its content colour, its touch handling and its semantics.
    Surface(
        modifier.fillMaxWidth().padding(bottom = 8.dp).height(ChecklistLayout.cardHeightDp(block).dp).senkoCard(),
        color = Color.Transparent,
        contentColor = MaterialTheme.colorScheme.onSurface,
    ) {
        Column(Modifier.fillMaxSize()) {
            Row(
                Modifier.fillMaxWidth().height(ChecklistLayout.HEADER_DP.dp).padding(start = 12.dp, end = 4.dp),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                Icon(Icons.Default.Checklist, contentDescription = null, tint = MaterialTheme.colorScheme.onSurfaceVariant,
                    modifier = Modifier.size(SenkoIconSize.control))
                Spacer(Modifier.width(6.dp))
                Text(heading, style = MaterialTheme.typography.titleSmall, fontWeight = FontWeight.SemiBold,
                    maxLines = 1, overflow = TextOverflow.Ellipsis, modifier = Modifier.weight(1f))
                Text(progress, style = MaterialTheme.typography.labelMedium, color = MaterialTheme.colorScheme.onSurfaceVariant)
                SenkoIconButton(Icons.Default.OpenInFull, stringResource(R.string.chat_checklist_open), onClick = { fullScreen = true }, selected = null, tone = SenkoIconTone.Muted)
            }
            block.items.take(ChecklistBlock.INLINE_ITEMS).forEachIndexed { i, item ->
                ChecklistRow(item, done[i]) { toggle(i) }
            }
            val more = block.items.size - ChecklistBlock.INLINE_ITEMS
            if (more > 0) {
                Text(
                    stringResource(R.string.chat_checklist_more, more),
                    style = MaterialTheme.typography.labelMedium,
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                    modifier = Modifier.fillMaxWidth().height(ChecklistLayout.MORE_DP.dp)
                        .clickable { fullScreen = true }.padding(horizontal = 12.dp, vertical = 8.dp),
                )
            }
        }
    }
    if (fullScreen) {
        RichFullScreenDialog(onDismiss = { fullScreen = false }) {
            Row(Modifier.fillMaxWidth().padding(start = 16.dp), verticalAlignment = Alignment.CenterVertically) {
                Text(heading, style = MaterialTheme.typography.titleMedium, maxLines = 1, overflow = TextOverflow.Ellipsis,
                    modifier = Modifier.weight(1f))
                Text(progress, style = MaterialTheme.typography.labelLarge, color = MaterialTheme.colorScheme.onSurfaceVariant)
                SenkoCloseButton({ fullScreen = false }, Modifier.padding(SenkoSpace.s8), description = stringResource(R.string.chat_checklist_close))
            }
            LazyColumn(Modifier.fillMaxSize()) {
                items(block.items.size) { i -> ChecklistRow(block.items[i], done[i]) { toggle(i) } }
            }
        }
    }
    return true
}

@Composable
private fun ChecklistRow(item: ChecklistItem, done: Boolean, onToggle: () -> Unit) {
    val context = LocalContext.current
    Row(
        Modifier.fillMaxWidth().height(ChecklistLayout.ROW_DP.dp)
            .toggleable(value = done, role = Role.Checkbox, onValueChange = { onToggle() })
            .padding(horizontal = 4.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        SenkoCheckbox(checked = done, onCheckedChange = null, modifier = Modifier.padding(horizontal = 8.dp))
        Column(Modifier.weight(1f)) {
            Text(
                item.title,
                style = MaterialTheme.typography.bodyMedium,
                textDecoration = if (done) TextDecoration.LineThrough else null,
                color = if (done) MaterialTheme.colorScheme.onSurfaceVariant else MaterialTheme.colorScheme.onSurface,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
            )
            ChecklistFormat.dueText(
                item,
                formatDate = { DateUtils.formatDateTime(context, it, DateUtils.FORMAT_SHOW_DATE or DateUtils.FORMAT_ABBREV_MONTH) },
                formatDateTime = {
                    DateUtils.formatDateTime(context, it,
                        DateUtils.FORMAT_SHOW_DATE or DateUtils.FORMAT_SHOW_TIME or DateUtils.FORMAT_ABBREV_MONTH)
                },
            )?.let { due ->
                Text(
                    due,
                    style = MaterialTheme.typography.labelSmall,
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                    maxLines = 1,
                )
            }
        }
    }
}
