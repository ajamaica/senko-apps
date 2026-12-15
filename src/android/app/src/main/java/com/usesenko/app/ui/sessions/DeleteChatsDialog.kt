package com.usesenko.app.ui.sessions

import com.usesenko.app.ui.components.SenkoCheckbox
import android.text.format.Formatter
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.foundation.selection.toggleable
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.outlined.*
import androidx.compose.material.icons.outlined.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.stateDescription
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import com.usesenko.app.R
import com.usesenko.app.data.storage.ChatArtifact
import com.usesenko.app.ui.components.SenkoActionButton
import com.usesenko.app.ui.components.SenkoActionKind
import com.usesenko.app.ui.components.SenkoActionSize
import com.usesenko.app.ui.components.SenkoSpinner
import com.usesenko.app.ui.components.senkoCard
import com.usesenko.app.ui.theme.SenkoIconSize
import com.usesenko.app.ui.theme.SenkoSpace

/**
 * What the delete confirmation asks about the files the chats made. They are listed with a tick box each; nothing is
 * ticked, so they're kept (moved to shared/Kept from chats) unless the user ticks them. [loaded] is false until the
 * list is read; the caller's `SenkoDialog` holds Delete until then.
 */
@Stable
internal class ChatFilesChoice {
    var artifacts by mutableStateOf<List<ChatArtifact>?>(null)
    var marked by mutableStateOf(emptySet<String>())
    val loaded: Boolean get() = artifacts != null
    val files: List<ChatArtifact> get() = artifacts.orEmpty()
}

@Composable
internal fun rememberChatFilesChoice(ids: Set<String>, vm: SessionListViewModel): ChatFilesChoice {
    val choice = remember(ids) { ChatFilesChoice() }
    LaunchedEffect(ids) { choice.artifacts = vm.chatArtifacts(ids) }
    return choice
}

/** The body of the delete confirmation: the files the [chatCount] chats made, each kept unless ticked. */
@Composable
internal fun ChatFilesChoiceList(choice: ChatFilesChoice, chatCount: Int) {
    val context = LocalContext.current
    val files = choice.files
    val allMarked = files.isNotEmpty() && choice.marked.size == files.size
    when {
        // Loading with no measure.
        !choice.loaded -> Box(Modifier.fillMaxWidth(), contentAlignment = Alignment.Center) { SenkoSpinner() }
        files.isNotEmpty() -> Column(verticalArrangement = Arrangement.spacedBy(SenkoSpace.s12)) {
            Row(verticalAlignment = Alignment.CenterVertically) {
                Text(context.getString(if (chatCount == 1) R.string.history_delete_files_from_chat else R.string.history_delete_files_from_chats),
                    Modifier.weight(1f).semantics { heading() }, style = MaterialTheme.typography.labelLarge)
                SenkoActionButton(context.getString(if (allMarked) R.string.history_delete_keep_all else R.string.history_delete_delete_all),
                    if (allMarked) Icons.AutoMirrored.Outlined.Undo else Icons.Outlined.Checklist,
                    { choice.marked = if (allMarked) emptySet() else files.mapTo(mutableSetOf()) { it.id } },
                    kind = SenkoActionKind.Secondary, size = SenkoActionSize.Compact)
            }
            Box(Modifier.senkoCard(large = true)) {
                LazyColumn(Modifier.heightIn(max = 480.dp)) {
                    itemsIndexed(files, key = { _, it -> it.id }) { index, item ->
                        if (index > 0) HorizontalDivider(Modifier.padding(start = 56.dp), color = MaterialTheme.colorScheme.outlineVariant)
                        FileRow(item, item.id in choice.marked, showChat = chatCount > 1) { on ->
                            choice.marked = if (on) choice.marked + item.id else choice.marked - item.id
                        }
                    }
                }
            }
            Row(verticalAlignment = Alignment.Top, horizontalArrangement = Arrangement.spacedBy(SenkoSpace.s8)) {
                Icon(if (allMarked) Icons.Outlined.DeleteOutline else Icons.Outlined.FolderOpen, null, Modifier.size(SenkoIconSize.inline),
                    tint = MaterialTheme.colorScheme.onSurfaceVariant)
                Text(context.getString(if (allMarked) R.string.history_delete_ticked_note else R.string.history_delete_kept_note),
                    style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
            }
        }
    }
}

@Composable
private fun FileRow(item: ChatArtifact, on: Boolean, showChat: Boolean, onToggle: (Boolean) -> Unit) {
    val context = LocalContext.current
    val size = Formatter.formatShortFileSize(context, item.size)
    val detail = if (item.isDirectory) context.resources.getQuantityString(R.plurals.history_delete_folder_files, item.fileCount, item.fileCount, size) else size
    val state = context.getString(if (on) R.string.history_delete_will_delete else R.string.history_delete_will_keep)
    Row(
        Modifier.fillMaxWidth().heightIn(min = 56.dp)
            .toggleable(on, role = Role.Checkbox, onValueChange = onToggle)
            .semantics { stateDescription = state }
            .padding(horizontal = 8.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        SenkoCheckbox(on, onCheckedChange = null, Modifier.padding(8.dp), destructive = true)
        Icon(icon(item), null, Modifier.size(SenkoIconSize.control), tint = MaterialTheme.colorScheme.onSurface)
        Spacer(Modifier.width(10.dp))
        Column(Modifier.weight(1f)) {
            Text(item.name, style = MaterialTheme.typography.bodyMedium, fontWeight = FontWeight.Medium, maxLines = 1, overflow = TextOverflow.MiddleEllipsis)
            Text(if (showChat && item.chatTitle.isNotBlank()) "$detail · ${item.chatTitle}" else detail,
                style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant, maxLines = 1, overflow = TextOverflow.Ellipsis)
        }
        Spacer(Modifier.width(8.dp))
        Text(context.getString(if (on) R.string.scheduled_task_menu_delete else R.string.history_delete_keep), style = MaterialTheme.typography.labelSmall,
            color = if (on) MaterialTheme.colorScheme.error else MaterialTheme.colorScheme.onSurfaceVariant)
    }
}

private fun icon(item: ChatArtifact): ImageVector {
    if (item.isDirectory) return Icons.Outlined.Folder
    return when (item.name.substringAfterLast('.', "").lowercase()) {
        "html", "htm" -> Icons.Outlined.Language
        "png", "jpg", "jpeg", "gif", "webp", "heic", "svg" -> Icons.Outlined.Image
        "mp4", "mov", "m4v", "webm" -> Icons.Outlined.Movie
        "mp3", "m4a", "wav", "aac", "ogg", "flac" -> Icons.Outlined.Audiotrack
        "pdf", "doc", "docx", "xls", "xlsx", "ppt", "pptx", "csv" -> Icons.Outlined.Description
        "md", "markdown", "txt", "json", "log" -> Icons.AutoMirrored.Outlined.Article
        "py", "js", "ts", "swift", "kt", "sh", "css", "c", "cpp", "h", "java", "go", "rs", "rb" -> Icons.Outlined.Code
        else -> Icons.AutoMirrored.Outlined.InsertDriveFile
    }
}
