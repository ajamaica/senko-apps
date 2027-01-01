package com.usesenko.app.code.ui

import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.outlined.ArrowBack
import androidx.compose.material.icons.automirrored.outlined.DriveFileMove
import androidx.compose.material.icons.outlined.Check
import androidx.compose.material.icons.outlined.Close
import androidx.compose.material.icons.outlined.Delete
import androidx.compose.material.icons.outlined.Folder
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.Stable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.unit.dp
import com.usesenko.app.R
import com.usesenko.app.code.core.codePathIsWithin
import com.usesenko.app.ui.components.SenkoActionKind
import com.usesenko.app.ui.components.SenkoChoiceRow
import com.usesenko.app.ui.components.SenkoDialog
import com.usesenko.app.ui.components.SenkoDialogAction
import com.usesenko.app.ui.components.SenkoField
import kotlinx.coroutines.launch

/** What Files asks a name for: its bar's New file and New folder, or a row's hold menu. */
internal sealed interface FileAsk {
    data class NewFile(val folder: String) : FileAsk
    data class NewFolder(val folder: String) : FileAsk
    data class Rename(val path: String) : FileAsk
}

/**
 * What Files is asking for: a name, a folder to move to, or Delete's confirmation. The workspace keeps it, so a fold or a
 * change of mode doesn't put the question away ([CodeFilePromptDialogs] shows it).
 */
@Stable
internal class CodeFilePrompts {
    var ask by mutableStateOf<FileAsk?>(null)
    /** Paths inside the project. */
    var deleting by mutableStateOf<String?>(null)
    var moving by mutableStateOf<String?>(null)
}

/** The dialogs of [CodeFilePrompts], on the workspace. Every change goes through the engine. */
@Composable
// style: exception (Style composition: composes SenkoDialog for the delete confirmation beside this file's own dialogs; draws no control look of its own)
internal fun CodeFilePromptDialogs(model: CodeWorkspaceModel) {
    val prompts = model.filePrompts
    prompts.ask?.let { current ->
        NameDialog(current, onDismiss = { prompts.ask = null }) { name ->
            prompts.ask = null
            when (current) {
                is FileAsk.NewFile -> model.createEntry(name, current.folder, dir = false)
                is FileAsk.NewFolder -> model.createEntry(name, current.folder, dir = true)
                is FileAsk.Rename -> model.renameEntry(current.path, name)
            }
        }
    }
    prompts.deleting?.let { path ->
        SenkoDialog(stringResource(R.string.code_files_delete_title, path.substringAfterLast('/')),
            stringResource(if (model.hasUnsavedTabs(path)) R.string.code_files_delete_unsaved else R.string.code_files_delete_message), listOf(
                SenkoDialogAction(stringResource(R.string.code_cancel), Icons.Outlined.Close, tag = "code.files.delete.cancel") { prompts.deleting = null },
                SenkoDialogAction(stringResource(R.string.code_delete), Icons.Outlined.Delete, SenkoActionKind.Destructive,
                    tag = "code.files.delete.confirm") { prompts.deleting = null; model.scope.launch { model.deleteEntry(path) } },
            ), onDismiss = { prompts.deleting = null })
    }
    prompts.moving?.let { path ->
        CodeMoveDialog(model, path, onDismiss = { prompts.moving = null }) { folder ->
            prompts.moving = null
            model.moveEntry(path, folder)
        }
    }
}

/** New file, New folder or Rename: a name, confirmed when it isn't blank. */
@Composable
// style: exception (Style composition: composes SenkoDialog with a SenkoField; draws no control look of its own)
internal fun NameDialog(ask: FileAsk, onDismiss: () -> Unit, onConfirm: (String) -> Unit) {
    var name by remember(ask) { mutableStateOf(if (ask is FileAsk.Rename) ask.path.substringAfterLast('/') else "") }
    val title = when (ask) {
        is FileAsk.NewFile -> R.string.code_new_file
        is FileAsk.NewFolder -> R.string.code_new_folder
        is FileAsk.Rename -> R.string.code_rename
    }
    val typed = name.trim()
    SenkoDialog(stringResource(title), null, listOf(
        SenkoDialogAction(stringResource(R.string.code_cancel), Icons.Outlined.Close, tag = "code.files.name.cancel", onClick = onDismiss),
        SenkoDialogAction(stringResource(if (ask is FileAsk.Rename) R.string.code_rename else R.string.code_files_create), Icons.Outlined.Check,
            SenkoActionKind.Primary, enabled = typed.isNotEmpty(), tag = "code.files.name.confirm") { onConfirm(typed) },
    ), onDismiss = onDismiss) {
        SenkoField(stringResource(R.string.code_name), name, { name = it }, placeholder = stringResource(R.string.code_name), singleLine = true,
            testTag = "code.files.name", showsLabel = false)
    }
}
/** The Move dialog's folder list stops growing here and scrolls (the dialog keeps its buttons on a phone in landscape):
 *  a layout cap, not a control metric. */
private val MOVE_LIST_MAX_HEIGHT = 320.dp

/**
 * Move: picks a folder inside the project, one level at a time (SE_LIST_DIR), starting at the root. The folder being
 * moved and what is under it can't be picked, nor can the folder the entry is already in. iOS twin:
 * Code/UI/CodeFolderPicker.swift.
 */
@Composable
// style: exception (Style composition: composes SenkoDialog with a list of SenkoChoiceRows, capped by the MOVE_LIST_MAX_HEIGHT layout limit (320 dp); draws no control look of its own)
internal fun CodeMoveDialog(model: CodeWorkspaceModel, moving: String, onDismiss: () -> Unit, onPick: (String) -> Unit) {
    var folder by remember { mutableStateOf("") }
    val folders = remember(folder) { model.folders(folder) }
    val current = moving.substringBeforeLast('/', "")
    SenkoDialog(stringResource(R.string.code_files_move), null, listOf(
        SenkoDialogAction(stringResource(R.string.code_cancel), Icons.Outlined.Close, tag = "code.move.close", onClick = onDismiss),
        SenkoDialogAction(stringResource(R.string.code_files_move_here), Icons.AutoMirrored.Outlined.DriveFileMove, SenkoActionKind.Primary,
            enabled = folder != current, tag = "code.move.here") { onPick(folder) },
    ), onDismiss = onDismiss) {
            Column {
                Text(if (folder.isEmpty()) stringResource(R.string.code_files_project_root) else folder,
                    style = MaterialTheme.typography.labelLarge, color = MaterialTheme.colorScheme.onSurfaceVariant)
                LazyColumn(Modifier.heightIn(max = MOVE_LIST_MAX_HEIGHT)) {
                    if (folder.isNotEmpty()) {
                        item {
                            PickerRow(stringResource(R.string.code_files_up), Icons.AutoMirrored.Outlined.ArrowBack, "code.move.up", true) {
                                folder = folder.substringBeforeLast('/', "")
                            }
                        }
                    }
                    items(folders, key = { it.path }) { entry ->
                        PickerRow(entry.path.substringAfterLast('/'), Icons.Outlined.Folder, "code.move.folder.${entry.path}",
                            !codePathIsWithin(entry.path, moving)) { folder = entry.path }
                    }
                }
            }
    }
}

/** A folder to open, or Up: the Style row that acts at once, its glyph muted, dimmed and inert when it can't be picked. */
@Composable
internal fun PickerRow(label: String, icon: ImageVector, tag: String, enabled: Boolean, onClick: () -> Unit) {
    SenkoChoiceRow(label, onClick, Modifier.testTag(tag), icon = icon, userContent = true, enabled = enabled)
}
