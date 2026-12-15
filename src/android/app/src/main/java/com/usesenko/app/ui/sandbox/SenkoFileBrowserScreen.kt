@file:JvmName("FileBrowserScreenKt")

package com.usesenko.app.ui.sandbox

import com.usesenko.app.ui.components.SenkoCheckbox
import com.usesenko.app.ui.components.SenkoIconTone
import com.usesenko.app.ui.components.SenkoIconButton
import android.content.ClipData
import android.content.ClipboardManager
import android.content.Context
import androidx.activity.compose.BackHandler
import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.shape.RoundedCornerShape
import com.usesenko.app.ui.components.SenkoActionButton
import com.usesenko.app.ui.components.SenkoActionKind
import com.usesenko.app.ui.components.SenkoActionSize
import com.usesenko.app.ui.components.SenkoDialog
import com.usesenko.app.ui.components.SenkoDialogAction
import com.usesenko.app.ui.components.SenkoMenuDivider
import com.usesenko.app.ui.components.SenkoPassingNoteHost
import com.usesenko.app.ui.components.SenkoSectionEmpty
import com.usesenko.app.ui.components.SenkoSpinner
import com.usesenko.app.ui.components.rememberSenkoPassingNoteState
import com.usesenko.app.ui.theme.SenkoBorder
import com.usesenko.app.ui.theme.SenkoRadius
import com.usesenko.app.ui.theme.SenkoSpace
import androidx.compose.foundation.ExperimentalFoundationApi
import androidx.compose.foundation.combinedClickable
import androidx.compose.foundation.clickable
import androidx.compose.foundation.horizontalScroll
import androidx.compose.animation.togetherWith
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.rememberScrollState
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.KeyboardArrowRight
import androidx.compose.material.icons.filled.*
import androidx.compose.material.icons.outlined.*
import androidx.compose.material.icons.automirrored.outlined.InsertDriveFile
import androidx.compose.material.icons.automirrored.outlined.DriveFileMove
import com.usesenko.app.ui.editor.SuiteFileIcon
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import com.usesenko.app.R
import com.usesenko.app.ui.components.SenkoCloseButton
import com.usesenko.app.ui.components.SenkoCircleButton
import com.usesenko.app.ui.components.SenkoMenu
import com.usesenko.app.ui.direction.KeepLtr
import com.usesenko.app.ui.components.SenkoMenuItem
import com.usesenko.app.ui.theme.SenkoIconSize
import com.usesenko.app.ui.components.SenkoMenuTone

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun FileBrowserScreen(viewModel: FileBrowserViewModel, onBack: () -> Unit, onPreviewFile: (FileItem) -> Unit) {
    val state by viewModel.uiState.collectAsState()
    var selecting by remember { mutableStateOf(false) }
    var selected by remember { mutableStateOf(emptySet<String>()) }
    var deleteTarget by remember { mutableStateOf<FileItem?>(null) }
    val breadcrumbScroll = rememberScrollState()
    val choosingDestination = state.pendingTransfer.isNotEmpty()
    val actionsEnabled = !choosingDestination && !state.isTransferring
    val notes = rememberSenkoPassingNoteState()
    val pathCopied = stringResource(R.string.filebrowser_copy_abs_path_toast)
    fun toggle(item: FileItem) {
        val key = item.file.absolutePath
        selected = if (key in selected) selected - key else selected + key
    }
    fun transfer(move: Boolean) {
        viewModel.prepareTransfer(state.items.filter { it.file.absolutePath in selected }, move)
        selecting = false
        selected = emptySet()
    }
    LaunchedEffect(state.currentPath) { selected = emptySet() }
    LaunchedEffect(state.currentPath, breadcrumbScroll.maxValue) {
        breadcrumbScroll.animateScrollTo(breadcrumbScroll.maxValue)
    }
    BackHandler {
        when {
            state.isTransferring -> Unit
            selecting -> { selecting = false; selected = emptySet() }
            choosingDestination -> if (state.canGoBack) viewModel.goBack() else viewModel.cancelTransfer()
            else -> if (!viewModel.goBack()) onBack()
        }
    }
    Scaffold(
        containerColor = MaterialTheme.colorScheme.background,
        topBar = {
            TopAppBar(
                title = { Text(stringResource(R.string.filebrowser_title), style = MaterialTheme.typography.titleMedium) },
                navigationIcon = { SenkoCloseButton({ viewModel.cancelTransfer(); onBack() },
                    Modifier.padding(start = 8.dp).testTag("files.close"), enabled = !state.isTransferring) },
                actions = {
                    SenkoActionButton(stringResource(if (selecting) R.string.filebrowser_done else R.string.filebrowser_select),
                        if (selecting) Icons.Outlined.Check else Icons.Outlined.Checklist,
                        { selecting = !selecting; selected = emptySet() }, kind = SenkoActionKind.Secondary, size = SenkoActionSize.Compact,
                        enabled = actionsEnabled, modifier = Modifier.padding(horizontal = SenkoSpace.s4).testTag("files.select"))
                    if (!selecting && !state.isTransferring) {
                        var sortMenu by remember { mutableStateOf(false) }
                        Box {
                            SenkoCircleButton(Icons.Default.MoreHoriz, stringResource(R.string.filebrowser_more_action),
                                onClick = { sortMenu = true }, modifier = Modifier.testTag("files.options"))
                            SenkoMenu(sortMenu, { sortMenu = false }) { SortMenuRows(state, viewModel) { sortMenu = false } }
                        }
                    }
                    Spacer(Modifier.width(12.dp))
                },
                colors = TopAppBarDefaults.topAppBarColors(containerColor = MaterialTheme.colorScheme.background),
            )
        },
        bottomBar = {
            if (selecting || choosingDestination) {
                Surface(
                    Modifier.fillMaxWidth().navigationBarsPadding().padding(horizontal = 12.dp, vertical = 8.dp),
                    shape = RoundedCornerShape(SenkoRadius.lg),
                    color = MaterialTheme.colorScheme.surfaceContainer,
                    border = BorderStroke(SenkoBorder.hairline, MaterialTheme.colorScheme.outlineVariant),
                ) {
                    Column(Modifier.padding(horizontal = 12.dp, vertical = 8.dp)) {
                        if (selecting) {
                            Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                                Text(stringResource(R.string.filebrowser_selected_count, selected.size),
                                    style = MaterialTheme.typography.bodySmall,
                                    color = MaterialTheme.colorScheme.onSurfaceVariant)
                                Spacer(Modifier.weight(1f))
                                SenkoActionButton(stringResource(R.string.filebrowser_select_all), Icons.Outlined.SelectAll,
                                    { selected = state.items.map { it.file.absolutePath }.toSet() },
                                    kind = SenkoActionKind.Secondary, size = SenkoActionSize.Compact)
                            }
                            Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(SenkoSpace.s8)) {
                                BrowserTransferAction(Icons.Outlined.ContentCopy, R.string.filebrowser_copy,
                                    selected.isNotEmpty(), Modifier.weight(1f)) { transfer(false) }
                                BrowserTransferAction(Icons.Outlined.FolderOpen, R.string.filebrowser_move,
                                    selected.isNotEmpty(), Modifier.weight(1f)) { transfer(true) }
                            }
                        } else {
                            Text(stringResource(if (state.pendingMove) R.string.filebrowser_move_count else R.string.filebrowser_copy_count,
                                state.pendingTransfer.size), style = MaterialTheme.typography.bodyMedium)
                            Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween) {
                                SenkoActionButton(stringResource(R.string.cancel), Icons.Outlined.Close, viewModel::cancelTransfer,
                                    kind = SenkoActionKind.Secondary, size = SenkoActionSize.Compact, enabled = !state.isTransferring)
                                SenkoActionButton(stringResource(if (state.pendingMove) R.string.filebrowser_move_here else R.string.filebrowser_copy_here),
                                    if (state.pendingMove) Icons.AutoMirrored.Outlined.DriveFileMove else Icons.Outlined.ContentPaste,
                                    viewModel::pasteTransfer, kind = SenkoActionKind.Secondary, size = SenkoActionSize.Compact,
                                    enabled = !state.isTransferring)
                            }
                        }
                        if (state.isTransferring) SenkoSpinner()
                    }
                }
            }
        },
    ) { padding ->
      Box(Modifier.fillMaxSize().padding(padding)) {
        Column(Modifier.fillMaxSize()) {
            // A file path reads left-to-right (root first) in every app language, like iOS's FileBreadcrumbBar.
            KeepLtr {
                Row(Modifier.fillMaxWidth().horizontalScroll(breadcrumbScroll).padding(horizontal = 16.dp),
                    verticalAlignment = Alignment.CenterVertically) {
                    state.breadcrumb.forEachIndexed { index, (label, target) ->
                        val last = index == state.breadcrumb.lastIndex
                        if (index > 0) Icon(Icons.AutoMirrored.Filled.KeyboardArrowRight, null, Modifier.size(SenkoIconSize.inline),
                            tint = MaterialTheme.colorScheme.onSurfaceVariant)
                        Text(label, Modifier.clickable(enabled = !selecting && !state.isTransferring) {
                            viewModel.navigateToPathComponent(target)
                        }
                            .defaultMinSize(minWidth = 48.dp, minHeight = 48.dp)
                            .padding(horizontal = 8.dp, vertical = 14.dp),
                            style = MaterialTheme.typography.bodyMedium,
                            fontWeight = if (last) FontWeight.SemiBold else FontWeight.Normal,
                            color = if (last) MaterialTheme.colorScheme.onSurface else MaterialTheme.colorScheme.onSurfaceVariant)
                    }
                }
            }
            HorizontalDivider(Modifier.padding(horizontal = 16.dp), thickness = SenkoBorder.hairline, color = MaterialTheme.colorScheme.outlineVariant)
            // Each folder slides in from the side you're moving toward: deeper from the end edge,
            // back up from the start edge. Reduced motion swaps instantly.
            val reduceMotion = com.usesenko.app.ui.theme.LocalReduceMotion.current
            androidx.compose.animation.AnimatedContent(targetState = state.pathComponents,
                transitionSpec = {
                    val forward = targetState.size >= initialState.size
                    val duration = if (reduceMotion) 0 else com.usesenko.app.ui.theme.SenkoMotion.EMPHASIZED
                    (androidx.compose.animation.slideInHorizontally(com.usesenko.app.ui.theme.SenkoMotion.tween(duration)) { if (forward) it / 4 else -it / 4 } +
                        androidx.compose.animation.fadeIn(com.usesenko.app.ui.theme.SenkoMotion.tween(duration))) togetherWith
                        androidx.compose.animation.fadeOut(com.usesenko.app.ui.theme.SenkoMotion.tween(duration * 3 / 4))
                }, label = "folder") { path -> key(path) {
                when {
                    state.isLoading -> Box(Modifier.fillMaxSize(), contentAlignment = Alignment.Center) { SenkoSpinner() }
                    state.isEmpty -> Box(Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
                        SenkoSectionEmpty(stringResource(R.string.filebrowser_empty_folder), icon = Icons.Default.Folder)
                    }
                    else -> LazyColumn(Modifier.fillMaxSize(), contentPadding = PaddingValues(0.dp)) {
                        items(state.items, key = { it.file.absolutePath }) { item ->
                            BrowserFileRow(item, state.currentLinuxPath, selecting, item.file.absolutePath in selected, actionsEnabled,
                                onClick = {
                                    if (state.isTransferring) Unit
                                    else if (selecting) toggle(item)
                                    else if (item.isDirectory) viewModel.navigateTo(item)
                                    else if (actionsEnabled) viewModel.preview(item, onPreviewFile)
                                },
                                onDelete = { deleteTarget = item },
                                onCopy = { viewModel.prepareTransfer(listOf(item), false) },
                                onMove = { viewModel.prepareTransfer(listOf(item), true) },
                                onPathCopied = { notes.show(pathCopied, Icons.Outlined.ContentCopy) })
                            HorizontalDivider(Modifier.padding(horizontal = 16.dp), thickness = SenkoBorder.hairline, color = MaterialTheme.colorScheme.outlineVariant)
                        }
                    }
                }
            } }
        }
        SenkoPassingNoteHost(notes, Modifier.align(Alignment.BottomCenter).padding(bottom = SenkoSpace.s24))
      }
    }
    deleteTarget?.let { item ->
        SenkoDialog(stringResource(R.string.filebrowser_delete_title, item.name), stringResource(R.string.filebrowser_delete_message), listOf(
            SenkoDialogAction(stringResource(R.string.cancel), Icons.Outlined.Close) { deleteTarget = null },
            SenkoDialogAction(stringResource(R.string.delete), Icons.Outlined.DeleteOutline, SenkoActionKind.Destructive) {
                deleteTarget = null; viewModel.deleteItem(item)
            },
        ), onDismiss = { deleteTarget = null })
    }
    state.errorMessage?.let { error ->
        SenkoDialog(stringResource(R.string.filebrowser_error_title), error, listOf(
            SenkoDialogAction(stringResource(R.string.ok), Icons.Outlined.Check, onClick = viewModel::dismissError),
        ), onDismiss = viewModel::dismissError)
    }
}

@OptIn(ExperimentalFoundationApi::class)
@Composable
private fun BrowserFileRow(item: FileItem, linuxPath: String?, selecting: Boolean, selected: Boolean,
    actionsEnabled: Boolean, onClick: () -> Unit, onDelete: () -> Unit, onCopy: () -> Unit, onMove: () -> Unit,
    onPathCopied: () -> Unit) {
    var menu by remember { mutableStateOf(false) }
    val context = LocalContext.current
    Box {
        Row(Modifier.fillMaxWidth().combinedClickable(onClick = onClick,
            onLongClick = { if (!selecting && actionsEnabled) menu = true })
            .heightIn(min = 64.dp)
            .padding(start = 16.dp, end = 16.dp, top = 8.dp, bottom = 8.dp),
            verticalAlignment = Alignment.CenterVertically) {
            if (selecting) SenkoCheckbox(checked = selected, onCheckedChange = { onClick() })
            Box(Modifier.width(36.dp).height(40.dp), contentAlignment = Alignment.Center) {
                Icon(browserFileIcon(item), null, Modifier.size(SenkoIconSize.large), tint = if (item.isDirectory)
                    MaterialTheme.colorScheme.onSurfaceVariant else MaterialTheme.colorScheme.onSurface)
            }
            Spacer(Modifier.width(12.dp))
            Column(Modifier.weight(1f)) {
                Row(verticalAlignment = Alignment.CenterVertically) {
                    Text(item.name, modifier = Modifier.weight(1f, fill = false), style = MaterialTheme.typography.bodyMedium,
                        fontWeight = FontWeight.Normal,
                        maxLines = 2, overflow = TextOverflow.Ellipsis)
                    if (item.isSymlink) {
                        Spacer(Modifier.width(4.dp))
                        Text(stringResource(R.string.filebrowser_symlink_badge), style = MaterialTheme.typography.labelSmall,
                            color = MaterialTheme.colorScheme.tertiary)
                    }
                }
                val date = item.formattedDate(stringResource(R.string.time_yesterday))
                if (!item.isDirectory || date.isNotEmpty()) {
                    Spacer(Modifier.height(2.dp))
                    val metadata = listOf(if (item.isDirectory) "" else item.formattedSize, date)
                        .filter { it.isNotBlank() }.joinToString(" · ")
                    Text(metadata, style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
                }
            }
            if (!selecting) {
                SenkoIconButton(Icons.Default.MoreHoriz, stringResource(R.string.filebrowser_more_action), onClick = { menu = true }, selected = null, enabled = actionsEnabled, tone = SenkoIconTone.Muted)
                if (item.isDirectory) Icon(Icons.AutoMirrored.Filled.KeyboardArrowRight, null, Modifier.size(SenkoIconSize.small),
                    tint = MaterialTheme.colorScheme.onSurfaceVariant)
            }
        }
        SenkoMenu(expanded = menu, onDismissRequest = { menu = false }) {
            SenkoMenuItem(
                stringResource(R.string.filebrowser_copy_abs_path),
                onClick = {
                    menu = false
                    val path = linuxPath?.let { it.trimEnd('/') + "/" + item.name } ?: item.file.absolutePath
                    (context.getSystemService(Context.CLIPBOARD_SERVICE) as ClipboardManager)
                        .setPrimaryClip(ClipData.newPlainText("Path", path))
                    onPathCopied()
                },
                icon = Icons.Default.ContentCopy,
            )
            SenkoMenuItem(stringResource(R.string.filebrowser_copy), onClick = { menu = false; onCopy() })
            SenkoMenuItem(stringResource(R.string.filebrowser_move), onClick = { menu = false; onMove() })
            if (!item.isDirectory) SenkoMenuItem(
                stringResource(R.string.delete),
                onClick = { menu = false; onDelete() },
                icon = Icons.Default.Delete,
                tone = SenkoMenuTone.Destructive,
            )
        }
    }
}

@Composable
private fun BrowserTransferAction(icon: ImageVector, label: Int, enabled: Boolean, modifier: Modifier, onClick: () -> Unit) {
    SenkoActionButton(stringResource(label), icon, onClick, kind = SenkoActionKind.Secondary, enabled = enabled,
        fillWidth = true, modifier = modifier)
}

/** The rows of the Files options menu (sort, order, folders first, hidden files); [close] dismisses the menu. */
@Composable
private fun ColumnScope.SortMenuRows(state: FileBrowserUiState, model: FileBrowserViewModel, close: () -> Unit) {
    for ((key, label) in listOf(FileSortKey.NAME to R.string.filebrowser_sort_name,
        FileSortKey.MODIFIED to R.string.filebrowser_sort_modified, FileSortKey.SIZE to R.string.filebrowser_sort_size,
        FileSortKey.KIND to R.string.filebrowser_sort_kind)) {
        SenkoMenuItem(stringResource(label), onClick = { close(); model.setSort(key = key) }, selected = state.sortKey == key)
    }
    SenkoMenuDivider()
    SenkoMenuItem(
        stringResource(if (state.sortAscending) R.string.filebrowser_sort_ascending else R.string.filebrowser_sort_descending),
        onClick = { close(); model.setSort(ascending = !state.sortAscending) },
        icon = if (state.sortAscending) Icons.Default.ArrowUpward else Icons.Default.ArrowDownward,
    )
    SenkoMenuItem(stringResource(R.string.filebrowser_sort_folders_first), onClick = { close(); model.setSort(foldersFirst = !state.foldersFirst) },
        selected = state.foldersFirst)
    SenkoMenuItem(
        stringResource(if (state.showHidden) R.string.filebrowser_hide_hidden else R.string.filebrowser_show_hidden),
        onClick = { close(); model.setShowHidden(!state.showHidden) },
        icon = if (state.showHidden) Icons.Default.VisibilityOff else Icons.Default.Visibility,
    )
}

private fun browserFileIcon(item: FileItem): ImageVector = SuiteFileIcon.icon(item.iconRes)
