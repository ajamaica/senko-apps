package com.usesenko.app.code.ui

import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.outlined.NoteAdd
import androidx.compose.material.icons.outlined.CreateNewFolder
import androidx.compose.material.icons.outlined.Delete
import androidx.compose.material.icons.outlined.Search
import androidx.compose.material.icons.outlined.Folder
import androidx.compose.material.icons.outlined.Link
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.dp
import androidx.compose.ui.layout.SubcomposeLayout
import com.usesenko.app.ui.components.SenkoCircleButton
import com.usesenko.app.R
import com.usesenko.app.ui.components.SenkoDialogAction
import com.usesenko.app.ui.components.SenkoDialog
import androidx.compose.material.icons.outlined.Close
import com.usesenko.app.ui.components.SenkoEmptyState
import com.usesenko.app.ui.theme.SenkoIconSize
import kotlinx.coroutines.launch
import com.usesenko.app.ui.theme.LocalReduceMotion
import com.usesenko.app.ui.components.SenkoActionButton
import com.usesenko.app.ui.components.SenkoActionKind
import com.usesenko.app.ui.components.SenkoActionSize

/**
 * The Files tab: Search, New file and New folder above (Go to file is in the workspace's bar) the project tree ([CodeFileTreeState]). Tapping a file opens
 * a preview tab (pinned by a double tap in the tab strip, or an edit); a row's hold menu (or a swipe toward the start
 * for Rename, Move and Delete) creates, renames, moves (a folder picker inside the
 * project) and deletes (asks, names the entry, and says when unsaved edits go with it; it goes to the engine's trash).
 * Every change goes through the engine. iOS twin: Code/UI/CodeFileTree.swift.
 */
@Composable
fun CodeFileTree(model: CodeWorkspaceModel, onSearch: () -> Unit, onOpened: () -> Unit, modifier: Modifier = Modifier) {
    val tree = model.tree
    var ask by remember { mutableStateOf<FileAsk?>(null) }
    var deleting by remember { mutableStateOf<String?>(null) }
    var moving by remember { mutableStateOf<String?>(null) }
    val enabled = model.session != null

    Column(modifier.fillMaxSize()) {
        FilesTools(enabled, onSearch = onSearch, onNewFile = { ask = FileAsk.NewFile("") }, onNewFolder = { ask = FileAsk.NewFolder("") })
        if (tree.rows.isEmpty() && !model.loading) {
            SenkoEmptyState(stringResource(R.string.code_files_empty_title), stringResource(R.string.code_files_empty_message),
                Icons.Outlined.Folder, Modifier.testTag("code.files.empty")) {}
        } else {
            val state = rememberLazyListState()
            val reduceMotion = LocalReduceMotion.current
            LaunchedEffect(tree.revealed, tree.rows) {
                val path = tree.revealed ?: return@LaunchedEffect
                val index = tree.rows.indexOfFirst { it.entry.path == path }
                if (index >= 0) { if (reduceMotion) state.scrollToItem(index) else state.animateScrollToItem(index) }
                tree.revealed = null
            }
            LazyColumn(Modifier.fillMaxSize().testTag("code.files.tree"), state = state) {
                items(tree.rows, key = { it.entry.path }) { row ->
                    row.note?.let { LinkFolderNote(row.depth, it); return@items }
                    FileRow(row, expanded = tree.isExpanded(row.entry.path), active = model.active?.path == row.entry.path,
                        onTap = {
                            if (row.entry.dir) tree.toggle(row.entry.path) else {
                                model.openLater(row.entry.path, preview = true) { if (model.active?.path == row.entry.path) onOpened() }
                            }
                        },
                        onAction = { action ->
                            when (action) {
                                is RowAction.NewFile -> ask = FileAsk.NewFile(action.folder)
                                is RowAction.NewFolder -> ask = FileAsk.NewFolder(action.folder)
                                is RowAction.Rename -> ask = FileAsk.Rename(row.entry.path)
                                RowAction.Move -> moving = row.entry.path
                                RowAction.Delete -> deleting = row.entry.path
                            }
                        })
                }
            }
        }
    }

    ask?.let { current ->
        NameDialog(current, onDismiss = { ask = null }) { name ->
            ask = null
            when (current) {
                is FileAsk.NewFile -> model.createEntry(name, current.folder, dir = false)
                is FileAsk.NewFolder -> model.createEntry(name, current.folder, dir = true)
                is FileAsk.Rename -> model.renameEntry(current.path, name)
            }
        }
    }
    deleting?.let { path ->
        SenkoDialog(stringResource(R.string.code_files_delete_title, path.substringAfterLast('/')),
            stringResource(if (model.hasUnsavedTabs(path)) R.string.code_files_delete_unsaved else R.string.code_files_delete_message), listOf(
                SenkoDialogAction(stringResource(R.string.code_cancel), Icons.Outlined.Close, tag = "code.files.delete.cancel") { deleting = null },
                SenkoDialogAction(stringResource(R.string.code_delete), Icons.Outlined.Delete, SenkoActionKind.Destructive,
                    tag = "code.files.delete.confirm") { deleting = null; model.scope.launch { model.deleteEntry(path) } },
            ), onDismiss = { deleting = null })
    }
    moving?.let { path ->
        CodeMoveDialog(model, path, onDismiss = { moving = null }) { folder ->
            moving = null
            model.moveEntry(path, folder)
        }
    }
}

/**
 * Search, New file and New folder: icon and label while all three fit; in a narrower Files pane (it can be dragged to
 * 200 dp, and German or Japanese labels are long) they become compact circles with their labels for TalkBack, so none is
 * cut off or scrolled out of sight. iOS twin: the tool row in Code/UI/CodeFileTree.swift.
 */
/** Wider than any tool row, in px, so the measuring pass sees each label's full width. */
private const val MEASURE_WIDTH = 100_000

@Composable
internal fun FilesTools(enabled: Boolean, onSearch: () -> Unit, onNewFile: () -> Unit, onNewFolder: () -> Unit) {
    val search = stringResource(R.string.code_search_title)
    val newFile = stringResource(R.string.code_new_file)
    val newFolder = stringResource(R.string.code_new_folder)
    val labelled = @Composable { modifier: Modifier ->
        Row(modifier.padding(horizontal = 16.dp, vertical = 8.dp), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            ToolButton(search, Icons.Outlined.Search, "code.files.search", enabled, onSearch)
            ToolButton(newFile, Icons.AutoMirrored.Outlined.NoteAdd, "code.files.newFile", enabled, onNewFile)
            ToolButton(newFolder, Icons.Outlined.CreateNewFolder, "code.files.newFolder", enabled, onNewFolder)
        }
    }
    SubcomposeLayout(Modifier.fillMaxWidth()) { constraints ->
        // Measured once out of the semantics tree (a copy never placed), then the row that fits is the one composed.
        // A wide but bounded width: a capsule's label is weighted, and a Row gives weighted children nothing when unbounded.
        val needed = subcompose("measure") { labelled(Modifier.clearAndSetSemantics {}) }.single()
            .measure(constraints.copy(minWidth = 0, maxWidth = MEASURE_WIDTH)).width
        val placeable = subcompose(if (needed <= constraints.maxWidth) "labelled" else "compact") {
            if (needed <= constraints.maxWidth) labelled(Modifier) else {
                Row(Modifier.padding(horizontal = 12.dp, vertical = 4.dp), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    SenkoCircleButton(Icons.Outlined.Search, search, onSearch, Modifier.testTag("code.files.search"), enabled)
                    SenkoCircleButton(Icons.AutoMirrored.Outlined.NoteAdd, newFile, onNewFile, Modifier.testTag("code.files.newFile"), enabled)
                    SenkoCircleButton(Icons.Outlined.CreateNewFolder, newFolder, onNewFolder, Modifier.testTag("code.files.newFolder"), enabled)
                }
            }
        }.single().measure(constraints.copy(minWidth = 0))
        layout(constraints.maxWidth, placeable.height) { placeable.placeRelative(0, 0) }
    }
}

@Composable
// style: exception (Style composition: composes SenkoActionButton's dense compact form; draws no control look of its own)
internal fun ToolButton(label: String, icon: ImageVector, tag: String, enabled: Boolean, onClick: () -> Unit) {
    // Three equal tools in one row: the dense compact capsule, so the three fit a phone's Files tab with their labels.
    SenkoActionButton(label, icon, onClick, kind = SenkoActionKind.Secondary, size = SenkoActionSize.Compact, enabled = enabled,
        dense = true, singleLine = true, modifier = Modifier.testTag(tag))
}

/** A folder that became a link (`SE_LIST_DIR` answered `linkInPath`): one quiet row instead of an empty folder. */
@Composable
private fun LinkFolderNote(depth: Int, note: com.usesenko.app.code.core.CodeFileTreeState.Row.Note) {
    Row(Modifier.fillMaxWidth().heightIn(min = 40.dp).padding(start = (16 + depth * 16).dp, end = 16.dp)
        .semantics(mergeDescendants = true) {}.testTag("code.files.linkFolder"),
        verticalAlignment = androidx.compose.ui.Alignment.CenterVertically) {
        Icon(Icons.Outlined.Link, null, Modifier.size(SenkoIconSize.inline), tint = androidx.compose.material3.MaterialTheme.colorScheme.onSurfaceVariant)
        Spacer(Modifier.width(8.dp))
        Text(stringResource(if (note == com.usesenko.app.code.core.CodeFileTreeState.Row.Note.LINK) R.string.code_files_link_folder
            else R.string.code_failure_invalid_path), style = androidx.compose.material3.MaterialTheme.typography.bodySmall,
            color = androidx.compose.material3.MaterialTheme.colorScheme.onSurfaceVariant)
    }
}
