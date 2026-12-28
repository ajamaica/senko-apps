package com.usesenko.app.ui.sessions

import com.usesenko.app.ui.theme.senkoItemMotion
import com.usesenko.app.ui.components.SenkoCheckbox
import android.content.Intent
import com.usesenko.app.R
import com.usesenko.app.suggestions.SessionSource
import com.usesenko.app.ui.components.ProactiveTag
import com.usesenko.app.ui.components.SenkoActionButton
import com.usesenko.app.ui.components.SenkoActionKind
import com.usesenko.app.ui.components.SenkoActionSize
import com.usesenko.app.ui.components.SenkoMenuCheck
import com.usesenko.app.ui.components.SenkoMenuDivider
import com.usesenko.app.ui.components.SenkoCircleButton
import com.usesenko.app.ui.components.SenkoDialog
import com.usesenko.app.ui.components.SenkoDialogAction
import com.usesenko.app.ui.components.SenkoField
import com.usesenko.app.ui.components.SenkoIconButton
import com.usesenko.app.ui.components.SenkoMenu
import com.usesenko.app.ui.components.SenkoSearchField
import com.usesenko.app.ui.components.SenkoSectionEmpty
import com.usesenko.app.ui.components.SenkoSpinner
import com.usesenko.app.ui.theme.SenkoBorder
import com.usesenko.app.ui.theme.SenkoControl
import com.usesenko.app.ui.theme.SenkoOpacity
import com.usesenko.app.ui.theme.SenkoRadius
import com.usesenko.app.ui.theme.SenkoSpace
import com.usesenko.app.ui.theme.SenkoType
import androidx.activity.compose.BackHandler
import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.background
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.clip
import androidx.compose.foundation.clickable
import androidx.compose.ui.semantics.Role
import androidx.compose.foundation.combinedClickable
import androidx.compose.foundation.ExperimentalFoundationApi
import androidx.compose.foundation.verticalScroll
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.res.painterResource
import com.usesenko.app.ui.editor.host.DocumentRef
import com.usesenko.app.ui.editor.host.EditorDocumentCatalog
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.window.DialogProperties
import com.usesenko.app.data.db.ChatSessionEntity
import com.usesenko.app.data.db.FolderEntity
import com.usesenko.app.data.repository.ChatRepository
import kotlinx.coroutines.launch
import com.usesenko.app.ui.direction.ReadsInOwnDirection
import com.usesenko.app.ui.direction.withContentDirection
import com.usesenko.app.ui.components.SenkoMenuItem
import com.usesenko.app.ui.theme.SenkoIconSize

/** A History row's least height and the slot at its end (tick box or unread count), shared with group chat rows. */
internal val HistoryRowMinHeight = 82.dp
internal val HistoryRowEndSlot = 48.dp

/**
 * Organization lives in History; sheets reuse the existing repository-backed actions.
 * [performHistoryAction] wraps an open that doesn't go through [onOpen] (a document
 * chat reopening its editor) so the drawer closes the same way it does for [onOpen].
 */
@OptIn(ExperimentalFoundationApi::class, ExperimentalMaterial3Api::class)
@Composable
internal fun SenkoHistory(vm: SessionListViewModel, repository: ChatRepository, onOpen: (String) -> Unit, onStartTask: () -> Unit, modifier: Modifier = Modifier, resetFiltersKey: Int = 0, sidebarHeader: (@Composable () -> Unit)? = null, activeSessionId: String? = null, performHistoryAction: (() -> Unit) -> Unit = { it() }) {
    val sidebar = sidebarHeader != null
    val sessions by vm.displayedSessions.collectAsState()
    val folders by vm.folders.collectAsState()
    val counts by vm.folderMemberCounts.collectAsState()
    val query by vm.searchQuery.collectAsState()
    val searching by vm.isSearching.collectAsState()
    val loaded by vm.isInitialLoadComplete.collectAsState()
    val snippets by vm.searchSnippets.collectAsState()
    val selected by vm.selectedIds.collectAsState()
    val selecting by vm.isSelecting.collectAsState()
    val picker by vm.groupPickerRequest.collectAsState()
    val regenerating by vm.regeneratingIds.collectAsState()
    var group by rememberSaveable(resetFiltersKey) { mutableStateOf<String?>(null) }
    var pinned by rememberSaveable(resetFiltersKey) { mutableStateOf(false) }
    var actionSession by remember { mutableStateOf<ChatSessionEntity?>(null) }
    var edit by remember { mutableStateOf<ChatSessionEntity?>(null) }
    var delete by remember { mutableStateOf<Set<String>>(emptySet()) }
    var renameGroup by remember { mutableStateOf<FolderEntity?>(null) }
    var removeGroup by remember { mutableStateOf<FolderEntity?>(null) }
    var groupName by rememberSaveable { mutableStateOf("") }
    var exporting by remember { mutableStateOf(false) }
    var error by remember { mutableStateOf<String?>(null) }
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    BackHandler(selecting) { vm.clearSelection() }
    DisposableEffect(Unit) { onDispose { vm.clearSelection() } }
    LaunchedEffect(folders, loaded) { if (loaded && group != null && group != "ungrouped" && folders.none { it.id == group }) group = null }
    val visible = sessions.filter { s ->
        (!pinned || s.pinnedAt != null) && when(group) {
            null -> true
            "ungrouped" -> folders.none { it.id == s.folderId }
            else -> s.folderId == group
        }
    }.sortedByDescending { it.pinnedAt ?: 0L }
    // Group chats sit among the person's own chats by date. They have no pin, group or selection, so they step
    // aside while one of those narrows the list.
    val peopleChatStore = remember { com.usesenko.app.peoplechat.PeopleChatStore.get(context) }
    val peopleChatState by peopleChatStore.state.collectAsState()
    val groupChats = if (pinned || group != null || selecting || !peopleChatState.available) emptyList()
        else peopleChatState.chats.filter { com.usesenko.app.ui.peoplechat.PeopleChatText.matches(it, query) }
    val entries = com.usesenko.app.ui.peoplechat.PeopleChatHistoryEntry.merged(visible, groupChats, { it.id }, { it.pinnedAt != null }, { it.updatedAt })
    fun export(ids: Set<String>, format: String = "json") {
        if (exporting || ids.isEmpty()) return
        exporting = true
        scope.launch {
            try {
                val uri = if (ids.size == 1) {
                    val row = repository.getSession(ids.first()) ?: error("Conversation unavailable")
                    com.usesenko.app.share.ChatExporter.exportToZip(context, row, repository, format).first
                } else com.usesenko.app.share.ChatExporter.exportSelectionToZip(context, ids.toList(), repository)
                val intent = Intent(Intent.ACTION_SEND).apply {
                    type = "application/zip"
                    putExtra(Intent.EXTRA_STREAM, uri)
                    clipData = android.content.ClipData.newRawUri(context.getString(R.string.history_conversations), uri)
                    addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                }
                context.startActivity(Intent.createChooser(intent, context.getString(R.string.history_export_conversations)))
            } catch (e: kotlinx.coroutines.CancellationException) { throw e
            } catch (_: Exception) { error = context.getString(R.string.history_couldn_t_export_please_try_again) }
            finally { exporting = false }
        }
    }
    val hasFilters = group != null || pinned
    val filterNames = listOfNotNull(
        context.getString(R.string.sessionlist_section_pinned).takeIf { pinned },
        if (group == "ungrouped") context.getString(R.string.history_ungrouped) else folders.firstOrNull { it.id == group }?.name,
    )
    Column(modifier) {
        LazyColumn(Modifier.weight(1f), contentPadding = PaddingValues(
            horizontal = if (sidebar) SenkoSpace.s16 else SenkoSpace.s18, vertical = SenkoSpace.s8,
        )) {
            if (sidebarHeader != null) item(key = "history.sidebar") { Box(Modifier.senkoItemMotion(this)) { sidebarHeader() } }
            item(key = "history.title") {
                Column(Modifier.senkoItemMotion(this)) {
                    Row(verticalAlignment = Alignment.CenterVertically) {
                        Text(if (selecting) context.getString(R.string.history_select_chats) else if (sidebar) context.getString(R.string.history_conversations) else context.getString(R.string.history_your_history), Modifier.weight(1f), style = SenkoType.title)
                        if (selecting) SenkoActionButton(context.getString(R.string.done), Icons.Outlined.Check, { vm.clearSelection() },
                            kind = SenkoActionKind.Secondary, size = SenkoActionSize.Compact)
                        if (!selecting) SenkoCircleButton(Icons.Outlined.Edit, context.getString(R.string.scheduled_task_target_new), onStartTask)
                    }
                    Row(Modifier.fillMaxWidth().padding(top = SenkoSpace.s8),
                        horizontalArrangement = Arrangement.spacedBy(SenkoSpace.s8), verticalAlignment = Alignment.CenterVertically) {
                        SenkoSearchField(query, { vm.searchQuery.value = it; vm.isSearchActive.value = it.isNotBlank() },
                            context.getString(R.string.browser_history_search), Modifier.weight(1f),
                            trailing = if (query.isEmpty()) null else ({
                                SenkoIconButton(Icons.Outlined.Close, context.getString(R.string.history_clear_search),
                                    { vm.searchQuery.value = ""; vm.isSearchActive.value = false })
                            }))
                        HistoryFilters(folders, pinned, group, { pinned = !pinned }, { group = it })
                    }
                    // Loading with no measure: the Style spinner, under the field where the bar was.
                    if (searching || !loaded) Box(Modifier.fillMaxWidth().padding(top = SenkoSpace.s8), contentAlignment = Alignment.Center) {
                        SenkoSpinner(size = SenkoControl.Spinner.small)
                    }
                }
            }
            item(key = "history.count") {
                Column(Modifier.senkoItemMotion(this)) {
                    Row(Modifier.heightIn(min = SenkoSpace.s32), verticalAlignment = Alignment.CenterVertically) {
                        val count = context.resources.getQuantityString(R.plurals.history_conversation_count, entries.size, entries.size)
                        Text(if (selecting) context.getString(R.string.sessionlist_n_selected, selected.size)
                            else (filterNames + count).joinToString(" · "),
                            Modifier.weight(1f), style = SenkoType.micro,
                            color = if (!selecting && hasFilters) MaterialTheme.colorScheme.primary else MaterialTheme.colorScheme.onSurfaceVariant)
                        if (hasFilters && !selecting) {
                            SenkoIconButton(Icons.Outlined.Close, context.getString(R.string.history_clear_filters),
                                { pinned = false; group = null })
                        }
                        if (selecting) {
                            val allSelected = visible.isNotEmpty() && visible.all { it.id in selected }
                            SenkoActionButton(if (allSelected) context.getString(R.string.history_deselect_all) else context.getString(R.string.history_select_all),
                                if (allSelected) Icons.Outlined.Deselect else Icons.Outlined.SelectAll,
                                { vm.selectedIds.value = if (allSelected) selected - visible.map { it.id }.toSet() else selected + visible.map { it.id } },
                                kind = SenkoActionKind.Secondary, size = SenkoActionSize.Compact)
                        }
                    }
                    folders.firstOrNull { it.id == group }?.let { folder ->
                        var groupMenu by remember { mutableStateOf(false) }
                        Box {
                            SenkoActionButton(context.getString(R.string.history_group_options), Icons.Outlined.MoreHoriz, { groupMenu = true },
                                kind = SenkoActionKind.Secondary, size = SenkoActionSize.Compact)
                            SenkoMenu(groupMenu, { groupMenu = false }) {
                                SenkoMenuItem(
                                    if (folder.isPinned) context.getString(R.string.history_unpin_group) else context.getString(R.string.history_pin_group),
                                    onClick = { groupMenu = false; vm.toggleFolderPin(folder.id) },
                                )
                                SenkoMenuItem(
                                    context.getString(R.string.history_rename_group),
                                    onClick = { groupMenu = false; renameGroup = folder; groupName = folder.name },
                                )
                                SenkoMenuItem(
                                    context.getString(R.string.history_new_conversation_in_group),
                                    onClick = { groupMenu = false; vm.createNewSession(folderId = folder.id)?.let(onOpen) },
                                )
                                SenkoMenuItem(
                                    context.getString(R.string.history_remove_group),
                                    onClick = { groupMenu = false; removeGroup = folder },
                                )
                            }
                        }
                    }
                }
            }
            items(entries, key = { it.key }) { entry ->
                Column(Modifier.senkoItemMotion(this)) {
                    if (entry is com.usesenko.app.ui.peoplechat.PeopleChatHistoryEntry.Group) {
                        com.usesenko.app.ui.peoplechat.PeopleChatHistoryRow(entry.chat) {
                            peopleChatStore.present(com.usesenko.app.peoplechat.PeopleChatRoute.Chat(entry.chat.id))
                        }
                        HorizontalDivider(thickness = SenkoBorder.hairline, color = MaterialTheme.colorScheme.outlineVariant)
                        return@Column
                    }
                    val session = (entry as com.usesenko.app.ui.peoplechat.PeopleChatHistoryEntry.Own).session
                    HistorySwipeRow(
                        enabled = !selecting,
                        pinned = session.pinnedAt != null,
                        onPin = { vm.togglePin(session.id) },
                        onMore = { actionSession = session },
                        onDelete = { delete = setOf(session.id) },
                        onSelect = { vm.enterSelection(session.id) },
                    ) {
                        val docRef = session.documentRef?.let(DocumentRef::fromJson)
                        Row(Modifier.fillMaxWidth().heightIn(min = HistoryRowMinHeight)
                            .background(if ((selecting && session.id in selected) || (sidebar && session.id == activeSessionId)) MaterialTheme.colorScheme.primary.copy(alpha = 0.09f) else androidx.compose.ui.graphics.Color.Transparent)
                            .combinedClickable(
                            onClick = {
                                if (selecting) vm.toggleSelect(session.id)
                                // A document chat reopens its editor; when the document is gone the chat opens as before.
                                else if (docRef != null) performHistoryAction {
                                    if (!EditorDocumentCatalog.open(context, docRef)) onOpen(session.id)
                                }
                                else onOpen(session.id)
                            },
                            onLongClick = { vm.enterSelection(session.id) },
                            onLongClickLabel = context.getString(R.string.history_select_conversation),
                        ), verticalAlignment = Alignment.CenterVertically) {
                            Column(Modifier.weight(1f).padding(vertical = 12.dp)) {
                                val title = session.title?.takeIf { it.isNotBlank() } ?: context.getString(R.string.untitled_conversation)
                                // The title and its pin start on the title's own start edge (an English title in an Arabic UI).
                                ReadsInOwnDirection(title) { Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                                    if (docRef != null) Icon(painterResource(DocumentSessionRow.icon(docRef.kind)), null, Modifier.size(SenkoIconSize.inline), tint = MaterialTheme.colorScheme.primary)
                                    Text(title, modifier = Modifier.weight(1f, fill = false).then(if (docRef != null) { val spoken = context.getString(R.string.history_document_chat_label, title, context.getString(DocumentSessionRow.appNameRes(docRef.kind))); Modifier.semantics { contentDescription = spoken } } else Modifier), style = MaterialTheme.typography.titleSmall, maxLines = 2, overflow = TextOverflow.Ellipsis)
                                    if (SessionSource.isProactive(session.source)) ProactiveTag()
                                    if (session.pinnedAt != null) Icon(Icons.Outlined.PushPin, context.getString(R.string.history_pinned_conversation), Modifier.size(SenkoIconSize.inline), tint = MaterialTheme.colorScheme.onSurfaceVariant)
                                } }
                                // Previews and search snippets align by their own text.
                                val preview = snippets[session.id] ?: session.lastMessage.orEmpty()
                                Text(if (docRef != null) "${context.getString(DocumentSessionRow.appNameRes(docRef.kind))} · $preview" else preview, Modifier.fillMaxWidth(), color = MaterialTheme.colorScheme.onSurfaceVariant, style = MaterialTheme.typography.bodySmall.withContentDirection(), maxLines = if (query.isBlank()) 1 else 2, overflow = TextOverflow.Ellipsis)
                                folders.firstOrNull { it.id == session.folderId }?.let { Text(it.name, color = MaterialTheme.colorScheme.onSurfaceVariant, style = MaterialTheme.typography.labelSmall) }
                            }
                            // Keep this slot in both modes so selection never reflows titles.
                            Box(Modifier.size(HistoryRowEndSlot), contentAlignment = Alignment.Center) {
                                if (selecting) SenkoCheckbox(session.id in selected, { vm.toggleSelect(session.id) })
                            }
                        }
                    }
                    HorizontalDivider(thickness = SenkoBorder.hairline, color = MaterialTheme.colorScheme.outlineVariant)
                }
            }
            if (entries.isEmpty() && loaded && !searching) item(key = "history.empty") {
                val filtered = query.isNotBlank() || hasFilters
                val actionTitle = when {
                    hasFilters -> R.string.history_clear_filters
                    filtered -> R.string.history_clear_search
                    else -> R.string.history_start_a_task
                }
                SenkoSectionEmpty(
                    modifier = Modifier.senkoItemMotion(this),
                    title = if (filtered) context.getString(R.string.history_no_matches) else context.getString(R.string.history_no_tasks_yet),
                    message = if (filtered) context.getString(R.string.history_try_another_search_or_filter) else context.getString(R.string.history_your_conversations_will_appear_here),
                    icon = if (filtered) Icons.Outlined.SearchOff else Icons.Outlined.History,
                    action = {
                        SenkoActionButton(context.getString(actionTitle),
                            if (filtered) Icons.Outlined.FilterAltOff else Icons.Outlined.Edit, {
                                if (hasFilters) { group = null; pinned = false }
                                else if (filtered) { vm.searchQuery.value = ""; vm.isSearchActive.value = false }
                                else onStartTask()
                            }, kind = SenkoActionKind.Secondary, size = SenkoActionSize.Compact)
                    },
                )
            }
            if (exporting) item(key = "history.exporting") { Text(context.getString(R.string.export_preparing), Modifier.senkoItemMotion(this)) }
            error?.let { item(key = "history.error") { Text(it, Modifier.senkoItemMotion(this), color = MaterialTheme.colorScheme.error) } }
        }
        if (selecting) Surface(
            modifier = Modifier.fillMaxWidth().navigationBarsPadding().padding(horizontal = 12.dp, vertical = 8.dp),
            shape = RoundedCornerShape(SenkoRadius.lg), color = MaterialTheme.colorScheme.surfaceContainer,
            border = BorderStroke(SenkoBorder.hairline, MaterialTheme.colorScheme.outlineVariant),
        ) {
            Row(Modifier.padding(8.dp), verticalAlignment = Alignment.CenterVertically) {
                HistorySelectionAction(context.getString(R.string.provider_detail_export), Icons.Outlined.IosShare, selected.isNotEmpty() && !exporting, Modifier.weight(1f)) { export(selected) }
                HistorySelectionAction(context.getString(R.string.group_move_action), Icons.Outlined.FolderOpen, selected.isNotEmpty(), Modifier.weight(1f)) { vm.requestGroupPickerForSelection() }
                HistorySelectionAction(context.getString(R.string.scheduled_task_menu_delete), Icons.Outlined.DeleteOutline, selected.isNotEmpty(), Modifier.weight(1f), destructive = true) { delete = selected }
            }
        }
    }
    picker?.let { p ->
        val suggesting by vm.groupSuggesting.collectAsState()
        val failed by vm.groupSuggestFailed.collectAsState()
        val suggestion by vm.groupSuggestion.collectAsState()
        val applyFailed by vm.groupApplyFailed.collectAsState()
        GroupPickerSheet(folders, counts, p.sessionIds.size, p.anyFiled, vm::applyGroupChoice, vm::dismissGroupPicker,
            suggesting, failed, suggestion, vm::suggestGroup, applyFailed)
    }
    actionSession?.let { row ->
        ModalBottomSheet(onDismissRequest = { actionSession = null }, sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true)) {
            Column(Modifier.fillMaxWidth().verticalScroll(rememberScrollState()).padding(horizontal = 20.dp).padding(bottom = 24.dp)) {
                Text(context.getString(R.string.history_conversation_actions), style = MaterialTheme.typography.titleLarge, modifier = Modifier.padding(bottom = 12.dp))
                fun act(action: () -> Unit) { actionSession = null; action() }
                SenkoMenuItem(context.getString(R.string.history_rename_chat), onClick = { act { edit = row } }, icon = Icons.Outlined.Edit)
                SenkoMenuItem(
                    context.getString(R.string.history_regenerate_title),
                    onClick = { act { vm.regenerateTitle(row.id) } },
                    icon = Icons.Outlined.Refresh,
                    enabled = row.id !in regenerating,
                )
                SenkoMenuItem(
                    context.getString(R.string.sessionlist_duplicate),
                    onClick = { act { vm.duplicateSession(row.id) } },
                    icon = Icons.Outlined.ContentCopy,
                )
                SenkoMenuItem(
                    context.getString(R.string.history_move_to_group),
                    onClick = { act { vm.requestGroupPicker(row.id) } },
                    icon = Icons.Outlined.Folder,
                )
                SenkoMenuItem(
                    context.getString(R.string.history_export_json),
                    onClick = { act { export(setOf(row.id)) } },
                    icon = Icons.Outlined.Code,
                    enabled = !exporting,
                )
                SenkoMenuItem(
                    context.getString(R.string.history_export_text),
                    onClick = { act { export(setOf(row.id), "text") } },
                    icon = Icons.Outlined.Description,
                    enabled = !exporting,
                )
            }
        }
    }
    edit?.let { row ->
        var title by remember(row.id) { mutableStateOf(row.title.orEmpty()) }
        SenkoDialog(context.getString(R.string.history_rename_chat), null, listOf(
            SenkoDialogAction(context.getString(R.string.logs_config_dialog_cancel), Icons.Outlined.Close) { edit = null },
            SenkoDialogAction(context.getString(R.string.image_action_save), Icons.Outlined.Check, SenkoActionKind.Primary, enabled = title.isNotBlank()) {
                vm.updateTitleAndCategory(row.id, title.trim(), row.category); edit = null
            },
        ), onDismiss = { edit = null }) {
            SenkoField(context.getString(R.string.history_conversation_title), title, { title = it })
        }
    }
    if (delete.isNotEmpty()) {
        val ids = delete
        val choice = rememberChatFilesChoice(ids, vm)
        SenkoDialog(
            if (ids.size == 1) context.getString(R.string.sessionlist_delete_one_title) else context.getString(R.string.sessionlist_delete_n_title, ids.size),
            context.getString(if (ids.size == 1) R.string.history_delete_messages_one else R.string.history_delete_messages_many),
            listOf(
                SenkoDialogAction(context.getString(R.string.logs_config_dialog_cancel), Icons.Outlined.Close) { delete = emptySet() },
                SenkoDialogAction(context.getString(R.string.scheduled_task_menu_delete), Icons.Outlined.DeleteOutline, SenkoActionKind.Destructive,
                    enabled = choice.loaded) {
                    vm.deleteSessions(ids, choice.files, choice.marked); delete = emptySet(); vm.clearSelection()
                },
            ),
            onDismiss = { delete = emptySet() },
            // Wide and tall like a full modal, so the file list has room.
            properties = DialogProperties(usePlatformDefaultWidth = false),
            modifier = Modifier.fillMaxWidth().padding(horizontal = SenkoSpace.s16),
        ) { ChatFilesChoiceList(choice, ids.size) }
    }
    renameGroup?.let { folder ->
        SenkoDialog(context.getString(R.string.history_rename_group), null, listOf(
            SenkoDialogAction(context.getString(R.string.logs_config_dialog_cancel), Icons.Outlined.Close) { renameGroup = null },
            SenkoDialogAction(context.getString(R.string.image_action_save), Icons.Outlined.Check, SenkoActionKind.Primary, enabled = groupName.isNotBlank()) {
                vm.renameFolder(folder.id, groupName.trim(), folder.description); renameGroup = null
            },
        ), onDismiss = { renameGroup = null }) {
            SenkoField(context.getString(R.string.model_groups_group_name), groupName, { groupName = it }, singleLine = false)
        }
    }
    removeGroup?.let { folder ->
        SenkoDialog(context.getString(R.string.history_remove_named_group, folder.name),
            context.getString(R.string.history_keep_its_conversations_in_history_or_delete_the_group_and_its_con), listOf(
                SenkoDialogAction(context.getString(R.string.logs_config_dialog_cancel), Icons.Outlined.Close) { removeGroup = null },
                SenkoDialogAction(context.getString(R.string.history_delete_group_conversations), Icons.Outlined.DeleteOutline, SenkoActionKind.Destructive) {
                    vm.deleteFolderWithSessions(folder.id); removeGroup = null; group = null
                },
                SenkoDialogAction(context.getString(R.string.history_keep_conversations), Icons.Outlined.FolderOff) {
                    vm.dissolveFolder(folder.id); removeGroup = null; group = null
                },
            ), onDismiss = { removeGroup = null })
    }
}


@Composable
private fun HistorySelectionAction(title: String, icon: androidx.compose.ui.graphics.vector.ImageVector, enabled: Boolean, modifier: Modifier, destructive: Boolean = false, action: () -> Unit) {
    // An icon over its label: the selection bar's tile. No Style component draws this shape yet, so it is built from
    // tokens here (a plain clickable column with the button role, as the text button it replaces).
    val tint = if (destructive) MaterialTheme.colorScheme.error else MaterialTheme.colorScheme.onSurface
    Column(modifier.heightIn(min = 64.dp).clip(RoundedCornerShape(SenkoRadius.md))
        .clickable(enabled = enabled, role = Role.Button, onClick = action)
        .alpha(if (enabled) 1f else SenkoOpacity.disabled).padding(SenkoSpace.s8),
        horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(SenkoSpace.s4, Alignment.CenterVertically)) {
        Icon(icon, null, Modifier.size(SenkoIconSize.large), tint = tint)
        Text(title, style = MaterialTheme.typography.labelMedium, color = tint)
    }
}

@Composable
private fun HistoryFilters(
    folders: List<FolderEntity>, pinned: Boolean, group: String?,
    togglePinned: () -> Unit, selectGroup: (String?) -> Unit,
) {
    var expanded by remember { mutableStateOf(false) }
    val context = LocalContext.current
    fun choose(id: String?) {
        selectGroup(id)
        expanded = false
    }
    Box {
        SenkoCircleButton(Icons.Outlined.Tune, context.getString(R.string.history_filters),
            { expanded = true }, filled = pinned || group != null)
        SenkoMenu(expanded, { expanded = false }, alignEnd = true) {
            SenkoMenuItem(context.getString(R.string.done), { expanded = false })
            SenkoMenuItem(context.getString(R.string.history_pinned_only), togglePinned,
                icon = Icons.Outlined.PushPin, selected = pinned, check = SenkoMenuCheck.Highlight)
            SenkoMenuDivider()
            Text(context.getString(R.string.history_group),
                Modifier.padding(horizontal = SenkoSpace.s16, vertical = SenkoSpace.s8),
                style = SenkoType.caption, color = MaterialTheme.colorScheme.onSurfaceVariant)
            SenkoMenuItem(context.getString(R.string.history_all_groups), { choose(null) },
                icon = Icons.Outlined.AllInbox, selected = group == null, check = SenkoMenuCheck.Highlight)
            SenkoMenuItem(context.getString(R.string.history_ungrouped), { choose("ungrouped") },
                icon = Icons.Outlined.FolderOpen, selected = group == "ungrouped", check = SenkoMenuCheck.Highlight)
            folders.sortedByDescending { it.isPinned }.forEach { folder ->
                SenkoMenuItem(folder.name, { choose(folder.id) },
                    icon = Icons.Outlined.Folder, selected = group == folder.id, check = SenkoMenuCheck.Highlight)
            }
        }
    }
}
