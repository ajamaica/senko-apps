package com.usesenko.app.code.ui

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
import androidx.compose.material.icons.outlined.Folder
import androidx.compose.material.icons.outlined.Link
import androidx.compose.material.icons.outlined.Search
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.dp
import com.usesenko.app.R
import com.usesenko.app.ui.components.SenkoEmptyState
import com.usesenko.app.ui.theme.LocalReduceMotion
import com.usesenko.app.ui.theme.SenkoIconSize

/**
 * Files: the project tree ([CodeFileTreeState]), under the bar with [CodeFileActions]. Tapping a file opens a preview tab
 * (pinned by a double tap in the tab strip, or an edit); a row's hold menu (or a swipe toward the start for Rename, Move and
 * Delete) creates, renames, moves (a folder picker inside the project) and deletes (asks, names the entry, and says when
 * unsaved edits go with it; it goes to the engine's trash), each asked by [CodeFilePromptDialogs]. iOS twin:
 * Code/UI/CodeFileTree.swift.
 */
@Composable
fun CodeFileTree(model: CodeWorkspaceModel, onOpened: () -> Unit, modifier: Modifier = Modifier) {
    val tree = model.tree
    val prompts = model.filePrompts
    Column(modifier.fillMaxSize()) {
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
                                is RowAction.NewFile -> prompts.ask = FileAsk.NewFile(action.folder)
                                is RowAction.NewFolder -> prompts.ask = FileAsk.NewFolder(action.folder)
                                is RowAction.Rename -> prompts.ask = FileAsk.Rename(row.entry.path)
                                RowAction.Move -> prompts.moving = row.entry.path
                                RowAction.Delete -> prompts.deleting = row.entry.path
                            }
                        })
                }
            }
        }
    }
}

/** Files' actions, in the bar over the tree: Search, New file and New folder ([CodeBarRow]: circles where the labels don't fit). */
@Composable
internal fun CodeFileActions(model: CodeWorkspaceModel, onSearch: () -> Unit) {
    val enabled = model.session != null
    CodeBarRow { form ->
        CodeBarAction(stringResource(R.string.code_search_title), Icons.Outlined.Search, "code.files.search", form.circles, onSearch, enabled = enabled)
        CodeBarAction(stringResource(R.string.code_new_file), Icons.AutoMirrored.Outlined.NoteAdd, "code.files.newFile", form.circles,
            { model.filePrompts.ask = FileAsk.NewFile("") }, enabled = enabled)
        CodeBarAction(stringResource(R.string.code_new_folder), Icons.Outlined.CreateNewFolder, "code.files.newFolder", form.circles,
            { model.filePrompts.ask = FileAsk.NewFolder("") }, enabled = enabled)
    }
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
