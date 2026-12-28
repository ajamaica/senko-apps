package com.usesenko.app.ui.settings

import com.usesenko.app.ui.components.senkoDisclosure
import com.usesenko.app.ui.settings.kit.SettingsReveal
import com.usesenko.app.ui.components.SenkoDisclosureChevron
import com.usesenko.app.ui.components.SenkoIconTone
import com.usesenko.app.ui.components.SenkoIconButton
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyItemScope
import androidx.compose.foundation.lazy.LazyListScope
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.KeyboardArrowRight
import androidx.compose.material.icons.automirrored.outlined.Article
import androidx.compose.material.icons.automirrored.outlined.Chat
import androidx.compose.material.icons.automirrored.outlined.InsertDriveFile
import androidx.compose.material.icons.automirrored.outlined.VolumeUp
import androidx.compose.material.icons.filled.Add
import androidx.compose.material.icons.filled.Close
import androidx.compose.material.icons.filled.Delete
import androidx.compose.material.icons.filled.DragHandle
import androidx.compose.material.icons.filled.Edit
import androidx.compose.material.icons.outlined.Add
import androidx.compose.material.icons.outlined.AddPhotoAlternate
import androidx.compose.material.icons.outlined.Close
import androidx.compose.material.icons.outlined.ExpandMore
import androidx.compose.material.icons.outlined.Image
import androidx.compose.material.icons.outlined.Layers
import androidx.compose.material.icons.outlined.Mic
import androidx.compose.material.icons.outlined.MovieCreation
import androidx.compose.material.icons.outlined.Tune
import androidx.compose.material.icons.outlined.Videocam
import androidx.compose.material.icons.outlined.Visibility
import androidx.compose.material.icons.outlined.Workspaces
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.RectangleShape
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.res.pluralStringResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.compose.LocalLifecycleOwner
import com.usesenko.app.R
import com.usesenko.app.data.model.ModelGroup
import com.usesenko.app.data.model.ProviderConfig
import com.usesenko.app.data.model.RoutingStrategy
import com.usesenko.app.data.repository.ProviderRepository
import com.usesenko.app.i18n.uppercaseForDisplay
import com.usesenko.app.ui.components.SwipeRowAction
import com.usesenko.app.ui.components.SwipeRowActions
import com.usesenko.app.ui.components.SenkoSectionEmpty
import com.usesenko.app.ui.settings.kit.SettingsGroup
import com.usesenko.app.ui.settings.kit.SettingsItem
import com.usesenko.app.ui.settings.kit.SettingsMetrics
import com.usesenko.app.ui.settings.kit.SettingsPage
import com.usesenko.app.ui.settings.kit.SettingsPageText
import sh.calvin.reorderable.ReorderableItem
import sh.calvin.reorderable.ReorderableLazyListState
import sh.calvin.reorderable.rememberReorderableLazyListState
import com.usesenko.app.ui.components.SenkoDialog
import com.usesenko.app.ui.components.SenkoDialogAction
import com.usesenko.app.ui.components.SenkoActionKind
import androidx.compose.material.icons.outlined.Check
import com.usesenko.app.ui.components.SenkoBadge
import com.usesenko.app.ui.components.SenkoTone
import com.usesenko.app.ui.components.SenkoMenu
import com.usesenko.app.ui.components.SenkoActionButton
import com.usesenko.app.ui.components.SenkoField
import com.usesenko.app.ui.components.SenkoMenuItem
import com.usesenko.app.ui.theme.SenkoIconSize
import com.usesenko.app.ui.theme.rememberSenkoRowsMove

private const val MANAGED_GROUP_PREFIX = "senko-managed-"

// Reorder zones. The prefixes can't cross-match: "agent_group:" does not
// start with "group:".
private const val KEY_GROUP = "group:"
private const val KEY_AGENT_GROUP = "agent_group:"
private const val KEY_AGENT_ENTRY = "agent_entry:"

/**
 * Model groups: the user's groups (drag to reorder, swipe for Edit/Delete, tap
 * to open), the collapsible default assignments (new chats, supporting tasks,
 * voice in/out, vision) and the additional models for tasks (agent-loop pins:
 * groups then entries, each drag-reorderable and removable).
 *
 * Every reorderable row is its own LazyColumn item, because
 * ReorderableLazyListState only sees direct items; the cards around them are
 * painted per row with [lazyCardRow].
 */
@Composable
fun ModelGroupsScreen(
    providerRepository: ProviderRepository,
    onBack: () -> Unit,
    onGroupClick: (String) -> Unit,
    /** T185: opens the entries picker for the agent-loop set. */
    onAddAgentLoopModels: () -> Unit = {},
    /** T185: opens the groups picker for the agent-loop set. */
    onAddAgentLoopGroups: () -> Unit = {},
) {
    val saved by providerRepository.config.collectAsState()
    // One drag order per zone: the rows move on screen while one is held, and the order is
    // written once, when it is let go.
    val groupOrder = remember { DragOrder() }
    val pinnedGroupOrder = remember { DragOrder() }
    val pinnedEntryOrder = remember { DragOrder() }
    val config = saved.copy(
        modelGroups = saved.modelGroups.inOrder(groupOrder.shown(saved.modelGroups.map { it.id })) { it.id }.toMutableList(),
        agentLoopGroupIds = pinnedGroupOrder.shown(saved.agentLoopGroupIds).toMutableList(),
        agentLoopModelEntryIds = pinnedEntryOrder.shown(saved.agentLoopModelEntryIds).toMutableList(),
    )
    val groups = config.modelGroups
    var showAssignments by remember { mutableStateOf(false) }
    // The rows below the assignments are pushed by them, and at the end of the page the rows above are brought down.
    val rowsMove = rememberSenkoRowsMove(
        listOf(groups.map { it.id }, config.agentLoopGroupIds.toList(), config.agentLoopModelEntryIds.toList()), open = showAssignments)
    var showNewGroupDialog by rememberSaveable { mutableStateOf(false) }
    // [T-android-swipe-row-actions] Hoisted so the confirmation survives
    // recomposition and reorder.
    var groupToDelete by remember { mutableStateOf<ModelGroup?>(null) }
    // A pinned group or model the user asked to remove from the task models; removed only on confirm.
    var pinToRemove by remember { mutableStateOf<PinnedRemoval?>(null) }
    val lazyListState = rememberLazyListState()
    val reorderState = rememberReorderableLazyListState(lazyListState) { dragged, passed ->
        val draggedKey = dragged.key as? String ?: return@rememberReorderableLazyListState
        val passedKey = passed.key as? String ?: return@rememberReorderableLazyListState
        // The repository's own value: the collected one can lag a frame mid-drag.
        val live = providerRepository.config.value
        fun bothIn(zone: String) = draggedKey.startsWith(zone) && passedKey.startsWith(zone)
        fun DragOrder.pass(ids: List<String>, zone: String) = move(ids, draggedKey.removePrefix(zone), passedKey.removePrefix(zone))
        // A row stays in its zone; the order it reaches is saved when it is let go.
        when {
            bothIn(KEY_AGENT_ENTRY) -> pinnedEntryOrder.pass(live.agentLoopModelEntryIds, KEY_AGENT_ENTRY)
            bothIn(KEY_AGENT_GROUP) -> pinnedGroupOrder.pass(live.agentLoopGroupIds, KEY_AGENT_GROUP)
            bothIn(KEY_GROUP) -> groupOrder.pass(live.modelGroups.map { it.id }, KEY_GROUP)
        }
    }
    // A drag is written only while the page is started: one ended by the page leaving or being recreated (the
    // reorder library ends a held drag when its row is disposed) is discarded, and the list shows the stored order.
    val lifecycle = LocalLifecycleOwner.current.lifecycle
    fun started() = lifecycle.currentState.isAtLeast(Lifecycle.State.STARTED)
    DisposableEffect(Unit) { onDispose { groupOrder.release(); pinnedGroupOrder.release(); pinnedEntryOrder.release() } }
    val releaseGroup = { groupOrder.releaseTo(started(), providerRepository::reorderModelGroups) }
    val releasePinnedGroup = { pinnedGroupOrder.releaseTo(started(), providerRepository::reorderAgentLoopGroups) }
    val releasePinnedEntry = { pinnedEntryOrder.releaseTo(started(), providerRepository::reorderAgentLoopEntries) }

    SettingsPage(
        title = stringResource(R.string.model_groups_model_groups),
        onBack = onBack,
        scrollable = false,
        actions = {
            SenkoIconButton(Icons.Default.Add, stringResource(R.string.model_groups_new_group), onClick = { showNewGroupDialog = true }, selected = null, tone = SenkoIconTone.Ember)
        },
    ) {
        LazyColumn(state = lazyListState, modifier = Modifier.weight(1f).fillMaxWidth()) {
            item("introduction") { SettingsPageText(stringResource(R.string.model_groups_intro)) }

            if (groups.isEmpty()) {
                item("empty_state") {
                    SenkoSectionEmpty(
                        icon = Icons.Outlined.Layers,
                        title = stringResource(R.string.model_groups_no_model_groups),
                        message = stringResource(R.string.model_groups_groups_let_you_combine_models_for_fallba),
                    )
                }
            } else {
                groupItems(
                    groups = groups,
                    config = config,
                    reorderState = reorderState,
                    rowsMove = rowsMove,
                    onDragStopped = releaseGroup,
                    onOpen = onGroupClick,
                    onDelete = { groupToDelete = it },
                )
                item("defaults_section") {
                    AssignmentsGroup(
                        groups = groups,
                        config = config,
                        providerRepository = providerRepository,
                        expanded = showAssignments,
                        onToggle = { showAssignments = !showAssignments },
                    )
                }
            }

            agentLoopItems(
                providerRepository = providerRepository,
                config = config,
                reorderState = reorderState,
                rowsMove = rowsMove,
                onGroupDragStopped = releasePinnedGroup,
                onEntryDragStopped = releasePinnedEntry,
                onRemove = { pinToRemove = it },
                onAddModels = onAddAgentLoopModels,
                onAddGroups = onAddAgentLoopGroups,
            )
            item("bottom_gap") { Spacer(Modifier.height(SettingsMetrics.GroupSpacing)) }
        }
    }

    if (showNewGroupDialog) {
        NewGroupPrompt(
            onDismiss = { showNewGroupDialog = false },
            onCreate = { name ->
                val newGroup = createModelGroup(providerRepository, name)
                showNewGroupDialog = false
                onGroupClick(newGroup.id)
            },
        )
    }

    pinToRemove?.let { target ->
        SenkoDialog(
            title = stringResource(R.string.agent_loop_section_remove),
            text = stringResource(R.string.agent_loop_remove_confirm_text, target.name),
            actions = listOf(
                SenkoDialogAction(stringResource(R.string.common_cancel), Icons.Outlined.Close, onClick = { pinToRemove = null }),
                SenkoDialogAction(stringResource(R.string.common_remove), Icons.Outlined.Check, SenkoActionKind.Destructive, onClick = {
                    if (target.isGroup) providerRepository.removeAgentLoopGroup(target.id) else providerRepository.removeAgentLoopEntry(target.id)
                    pinToRemove = null
                }),
            ),
            onDismiss = { pinToRemove = null },
        )
    }

    // The swipe's Delete is a shortcut to ModelGroupDetailScreen's Delete group:
    // same copy, same removeGroup() (which also clears it from default slots).
    groupToDelete?.let { target ->
        SenkoDialog(
            title = stringResource(R.string.model_group_detail_delete_group),
            text = stringResource(R.string.model_group_detail_delete_named_group_confirm, target.name),
            actions = listOf(
                SenkoDialogAction(stringResource(R.string.common_cancel), Icons.Outlined.Close, onClick = { groupToDelete = null }),
                SenkoDialogAction(stringResource(R.string.common_delete), Icons.Outlined.Check, SenkoActionKind.Destructive, onClick = {
                    providerRepository.removeGroup(target.id)
                    groupToDelete = null
                }),
            ),
            onDismiss = { groupToDelete = null },
        )
    }
}

/** A pinned task group or model whose removal waits for a confirmation. */
private data class PinnedRemoval(val id: String, val name: String, val isGroup: Boolean)

/** Adds a group named [name]; the first group of an empty configuration becomes the new-chat default. */
internal fun createModelGroup(repository: ProviderRepository, name: String): ModelGroup {
    val group = ModelGroup(name = name)
    repository.addGroup(group)
    // The repository's value after the add: the collected one does not hold the new group yet.
    val live = repository.config.value
    if (live.modelGroups.singleOrNull()?.id == group.id && live.defaultPrimaryGroupId == null) {
        repository.defaultPrimaryGroupId = group.id
    }
    return group
}

/** [list] with the item keyed [fromKey] moved to [toKey]'s slot, or null if either is gone. */
internal fun moved(list: List<String>, fromKey: String, toKey: String, prefix: String): List<String>? =
    reorderedMembers(list, fromKey.removePrefix(prefix), toKey.removePrefix(prefix))

/** These items in the order of [ids]; items [ids] does not name follow in their own order. */
internal fun <T> List<T>.inOrder(ids: List<String>, id: (T) -> String): List<T> {
    val byId = associateBy(id)
    val named = ids.distinct().mapNotNull { byId[it] }
    return named + filterNot { it in named }
}

/** The reorder library's own row animation, without the slide while the rows are only pushed. */
private fun LazyItemScope.reorderMotion(moves: Boolean): Modifier =
    if (moves) Modifier.animateItem() else Modifier.animateItem(placementSpec = null)

// ─── Groups ───────────────────────────────────────────────────────────────────

/**
 * The groups card. [T-android-modelgroup-reorder] Rows are individual items
 * keyed `group:<id>` and drag on an explicit leading handle, which keeps tap
 * (open) and horizontal swipe (Edit/Delete) free of conflicts.
 */
private fun LazyListScope.groupItems(
    groups: List<ModelGroup>,
    config: ProviderConfig,
    reorderState: ReorderableLazyListState,
    rowsMove: Boolean,
    onDragStopped: () -> Unit,
    onOpen: (String) -> Unit,
    onDelete: (ModelGroup) -> Unit,
) {
    item("groups_section_header") { LazyGroupHeader(stringResource(R.string.agent_loop_models_groups)) }
    itemsIndexed(groups, key = { _, g -> KEY_GROUP + g.id }) { index, group ->
        ReorderableItem(state = reorderState, key = KEY_GROUP + group.id, animateItemModifier = reorderMotion(rowsMove)) {
            val handle = Modifier.draggableHandle(onDragStopped = onDragStopped)
            LazyCardRow(isFirst = index == 0, isLast = index == groups.lastIndex, dividerStart = HandleLabelInset) {
                val colors = MaterialTheme.colorScheme
                val swipeActions = if (group.id.startsWith(MANAGED_GROUP_PREFIX)) {
                    emptyList()
                } else {
                    listOf(
                        SwipeRowAction(
                            label = stringResource(R.string.common_edit),
                            icon = Icons.Filled.Edit,
                            containerColor = colors.secondaryContainer,
                            contentColor = colors.onSecondaryContainer,
                            onClick = { onOpen(group.id) },
                        ),
                        // The page asks before anything is deleted.
                        SwipeRowAction(
                            label = stringResource(R.string.common_delete),
                            icon = Icons.Filled.Delete,
                            containerColor = colors.errorContainer,
                            contentColor = colors.onErrorContainer,
                            onClick = { onDelete(group) },
                        ),
                    )
                }
                SwipeRowActions(actions = swipeActions, rowColor = colors.surfaceContainer) {
                    GroupRow(group = group, config = config, onClick = { onOpen(group.id) }, dragHandle = handle)
                }
            }
        }
    }
}

/** What a group row shows, derived from the config once per row. */
internal class GroupRowSummary(group: ModelGroup, config: ProviderConfig) {
    // Distinct, so these counts match the group page.
    private val memberIds = group.memberEntryIds.distinct()
    private val memberNames = memberIds.mapNotNull { id ->
        config.modelEntries.find { it.id == id }?.model?.displayName
    }

    /** Up to three member names, then "+N" for the resolved members not named. */
    val preview: String = memberNames.take(3).joinToString(", ") +
        if (memberNames.size > 3) " +${memberNames.size - 3}" else ""
    val isPrimary = config.defaultPrimaryGroupId == group.id
    val isSub = config.defaultSubGroupId == group.id
    val totalMembers = memberIds.size

    // [T-disabled-provider-via-group-android] Members whose provider is
    // enabled are what the runtime resolver actually considers.
    private val enabledInstanceIds = config.instances.filter { it.isEnabled }.map { it.id }.toSet()
    val enabledMembers = memberIds.count { id ->
        config.modelEntries.find { it.id == id }?.providerInstanceId in enabledInstanceIds
    }
    val disabledCount = totalMembers - enabledMembers
    val allDisabled = totalMembers > 0 && enabledMembers == 0
}

/**
 * One group: drag handle, name with its top modalities, default and warning
 * badges, "strategy · N models (M unavailable)", a member preview, chevron.
 */
@OptIn(ExperimentalLayoutApi::class)
@Composable
private fun GroupRow(
    group: ModelGroup,
    config: ProviderConfig,
    onClick: () -> Unit,
    dragHandle: Modifier,
) {
    val summary = remember(group, config) { GroupRowSummary(group, config) }
    val modalities = remember(group, config) { groupTopModalities(group, config) }
    val strategyLabel = when {
        group.id.startsWith(MANAGED_GROUP_PREFIX) -> stringResource(R.string.model_group_detail_managed_header)
        group.strategy == RoutingStrategy.fallback -> stringResource(R.string.model_group_detail_fallback)
        else -> stringResource(R.string.model_group_detail_load_balance)
    }
    // In the app's language, with its plural forms (Arabic has six).
    val countText = pluralStringResource(R.plurals.model_picker_models_count, summary.totalMembers, summary.totalMembers)
    val unavailableText = if (summary.disabledCount > 0) {
        " (" + stringResource(R.string.model_groups_unavailable_count, summary.disabledCount) + ")"
    } else {
        ""
    }
    val subtitle = "$strategyLabel · $countText$unavailableText"

    HandleRow(dragHandle = dragHandle, modifier = Modifier.clickable(onClick = onClick)) {
        Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
            Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                Text(
                    group.name,
                    modifier = Modifier.weight(1f, fill = false),
                    maxLines = 2,
                    overflow = TextOverflow.Ellipsis,
                    style = MaterialTheme.typography.bodyLarge,
                    color = MaterialTheme.colorScheme.onSurface,
                )
                // [T-android-modelgroup-modality-icons] What the group is for, at a glance.
                modalities.forEach { GroupModalityIcon(it) }
            }
            if (summary.isPrimary || summary.isSub || summary.allDisabled) {
                FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalArrangement = Arrangement.spacedBy(4.dp)) {
                    if (summary.isPrimary) SenkoBadge(stringResource(R.string.model_groups_new_chats), SenkoTone.Ember)
                    if (summary.isSub) SenkoBadge(stringResource(R.string.model_groups_supporting_tasks), SenkoTone.Ember)
                    if (summary.allDisabled) SenkoBadge(stringResource(R.string.model_group_no_usable_models_badge), SenkoTone.Error)
                }
            }
            Text(
                subtitle,
                style = MaterialTheme.typography.bodySmall,
                color = if (summary.allDisabled) MaterialTheme.colorScheme.error else MaterialTheme.colorScheme.onSurfaceVariant,
            )
            if (summary.preview.isNotEmpty() && summary.preview != group.name) {
                Text(
                    summary.preview,
                    style = MaterialTheme.typography.bodySmall,
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                )
            }
        }
        Spacer(Modifier.width(4.dp))
        Icon(
            Icons.AutoMirrored.Filled.KeyboardArrowRight,
            contentDescription = null,
            tint = MaterialTheme.colorScheme.onSurfaceVariant.copy(alpha = 0.5f),
            modifier = Modifier.size(SenkoIconSize.control),
        )
    }
}

// ─── Default assignments ──────────────────────────────────────────────────────

/** Which group each default slot uses. Collapsed behind its header row. */
@Composable
private fun AssignmentsGroup(
    groups: List<ModelGroup>,
    config: ProviderConfig,
    providerRepository: ProviderRepository,
    expanded: Boolean,
    onToggle: () -> Unit,
) {
    SettingsGroup(footer = stringResource(R.string.model_groups_primary_is_used_for_main_agent_tasks_sub)) {
        SettingsItem(
            icon = Icons.Outlined.Tune,
            title = stringResource(R.string.model_groups_assignments),
            subtitle = stringResource(R.string.model_groups_assignments_hint),
            onClick = onToggle,
            modifier = Modifier.senkoDisclosure(expanded, onToggle),
            trailing = {
                SenkoDisclosureChevron(expanded, size = SenkoIconSize.large)
            },
            onClickLabel = stringResource(if (expanded) R.string.hide else R.string.show),
        )
        SettingsReveal(expanded, dividerStart = SettingsMetrics.RowHorizontalPadding) {
            GroupChoiceRow(
                icon = Icons.AutoMirrored.Outlined.Chat,
                label = stringResource(R.string.model_groups_new_chats),
                groups = groups,
                selectedId = config.defaultPrimaryGroupId,
                onSelect = { providerRepository.defaultPrimaryGroupId = it },
            )
            GroupChoiceRow(
                icon = Icons.Outlined.Workspaces,
                label = stringResource(R.string.model_groups_supporting_tasks),
                groups = groups,
                selectedId = config.defaultSubGroupId,
                onSelect = { providerRepository.defaultSubGroupId = it },
            )
            GroupChoiceRow(
                icon = Icons.Outlined.Mic,
                label = stringResource(R.string.model_groups_voice_input),
                groups = groups,
                selectedId = config.voiceInputGroupId,
                onSelect = { providerRepository.voiceInputGroupId = it },
            )
            GroupChoiceRow(
                icon = Icons.AutoMirrored.Outlined.VolumeUp,
                label = stringResource(R.string.model_groups_voice_output),
                groups = groups,
                selectedId = config.voiceOutputGroupId,
                onSelect = { providerRepository.voiceOutputGroupId = it },
            )
            GroupChoiceRow(
                icon = Icons.Outlined.Visibility,
                label = stringResource(R.string.model_groups_vision),
                groups = groups,
                selectedId = config.visionGroupId,
                onSelect = { providerRepository.visionGroupId = it },
            )
        }
    }
}

/** A slot row showing its group; tapping opens a menu of None plus every group. */
@Composable
private fun GroupChoiceRow(
    icon: ImageVector,
    label: String,
    groups: List<ModelGroup>,
    selectedId: String?,
    onSelect: (String?) -> Unit,
) {
    var menuOpen by remember { mutableStateOf(false) }
    val none = stringResource(R.string.model_groups_none)
    val selectedName = groups.find { it.id == selectedId }?.name ?: none
    Box {
        SettingsItem(
            userContent = true,
            icon = icon,
            title = label,
            onClick = { menuOpen = true },
            trailing = {
                Row(verticalAlignment = Alignment.CenterVertically) {
                    Text(
                        selectedName,
                        modifier = Modifier.widthIn(max = 160.dp),
                        style = MaterialTheme.typography.bodyMedium,
                        color = MaterialTheme.colorScheme.onSurfaceVariant,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                    )
                    Icon(
                        Icons.Outlined.ExpandMore,
                        contentDescription = null,
                        tint = MaterialTheme.colorScheme.onSurfaceVariant,
                        modifier = Modifier.size(SenkoIconSize.control),
                    )
                }
            },
        )
        SenkoMenu(expanded = menuOpen, onDismissRequest = { menuOpen = false }) {
            SenkoMenuItem(none, onClick = { onSelect(null); menuOpen = false })
            groups.forEach { group ->
                SenkoMenuItem(group.name, onClick = { onSelect(group.id); menuOpen = false })
            }
        }
    }
}

// ─── Additional models for tasks ──────────────────────────────────────────────

/**
 * T182/T186: the agent-loop usable set, mirroring iOS AgentLoopModelsSection.
 * Pinned groups come first (a group pins all its members), then entries. The
 * pickers behind Add models / Add groups are separate screens (T185).
 */
private fun LazyListScope.agentLoopItems(
    providerRepository: ProviderRepository,
    config: ProviderConfig,
    reorderState: ReorderableLazyListState,
    rowsMove: Boolean,
    onGroupDragStopped: () -> Unit,
    onEntryDragStopped: () -> Unit,
    onRemove: (PinnedRemoval) -> Unit,
    onAddModels: () -> Unit,
    onAddGroups: () -> Unit,
) {
    // [T-android-agentloop-dup-key-crash] distinctBy: a config persisted with a
    // duplicate id would otherwise give two items the same key and crash.
    val pinnedGroups = config.agentLoopGroupIds
        .mapNotNull { id -> config.modelGroups.find { it.id == id } }
        .distinctBy { it.id }
    val pinnedEntries = config.agentLoopModelEntryIds
        .mapNotNull { id -> config.modelEntries.find { it.id == id } }
        .distinctBy { it.id }
    val totalRows = pinnedGroups.size + pinnedEntries.size

    item("agent_loop_section_header") { LazyGroupHeader(stringResource(R.string.agent_loop_section_title)) }

    if (totalRows == 0) {
        item("agent_loop_section_empty") {
            LazyCardRow(isFirst = true, isLast = true) {
                SettingsItem(
                    title = stringResource(R.string.agent_loop_section_empty_hint),
                    titleColor = MaterialTheme.colorScheme.onSurfaceVariant,
                )
            }
        }
    }

    itemsIndexed(pinnedGroups, key = { _, g -> KEY_AGENT_GROUP + g.id }) { index, group ->
        ReorderableItem(state = reorderState, key = KEY_AGENT_GROUP + group.id, animateItemModifier = reorderMotion(rowsMove)) {
            val handle = Modifier.draggableHandle(onDragStopped = onGroupDragStopped)
            val resolved = resolvedMemberCount(group, config)
            LazyCardRow(isFirst = index == 0, isLast = index == totalRows - 1, dividerStart = HandleLabelInset) {
                AgentLoopRow(
                    title = group.name,
                    subtitle = if (resolved == 1) {
                        stringResource(R.string.agent_loop_models_model_count_singular)
                    } else {
                        stringResource(R.string.agent_loop_models_model_count_plural, resolved)
                    },
                    badge = stringResource(R.string.agent_loop_section_group_badge),
                    onRemove = { onRemove(PinnedRemoval(group.id, group.name, isGroup = true)) },
                    dragHandle = handle,
                )
            }
        }
    }

    itemsIndexed(pinnedEntries, key = { _, e -> KEY_AGENT_ENTRY + e.id }) { index, entry ->
        ReorderableItem(state = reorderState, key = KEY_AGENT_ENTRY + entry.id, animateItemModifier = reorderMotion(rowsMove)) {
            val handle = Modifier.draggableHandle(onDragStopped = onEntryDragStopped)
            val row = pinnedGroups.size + index
            LazyCardRow(isFirst = row == 0, isLast = row == totalRows - 1, dividerStart = HandleLabelInset) {
                AgentLoopRow(
                    title = entry.model.displayName,
                    subtitle = config.instances.find { it.id == entry.providerInstanceId }?.label,
                    badge = null,
                    onRemove = { onRemove(PinnedRemoval(entry.id, entry.model.displayName, isGroup = false)) },
                    dragHandle = handle,
                )
            }
        }
    }

    item("agent_loop_section_add_buttons") {
        Row(
            Modifier
                .fillMaxWidth()
                .padding(horizontal = SettingsMetrics.PageGutter)
                .padding(top = 12.dp),
            horizontalArrangement = Arrangement.spacedBy(8.dp),
        ) {
            SenkoActionButton(stringResource(R.string.agent_loop_section_add_models), Icons.Default.Add, onAddModels,
                kind = SenkoActionKind.Secondary, fillWidth = true, modifier = Modifier.weight(1f))
            SenkoActionButton(stringResource(R.string.agent_loop_section_add_groups), Icons.Default.Add, onAddGroups,
                kind = SenkoActionKind.Secondary, fillWidth = true, modifier = Modifier.weight(1f))
        }
    }
    item("agent_loop_section_footer") { LazyGroupFooter(stringResource(R.string.agent_loop_section_footer)) }
}

/** How many different members of [group] still resolve to a model entry. */
internal fun resolvedMemberCount(group: ModelGroup, config: ProviderConfig): Int =
    group.memberEntryIds.distinct().count { id -> config.modelEntries.any { it.id == id } }

/** One pinned group or entry: drag handle, title (+ Group badge), subtitle, remove. */
@Composable
private fun AgentLoopRow(
    title: String,
    subtitle: String?,
    badge: String?,
    onRemove: () -> Unit,
    dragHandle: Modifier,
) {
    HandleRow(dragHandle = dragHandle) {
        Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
            Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                Text(
                    title,
                    modifier = Modifier.weight(1f, fill = false),
                    style = MaterialTheme.typography.bodyLarge,
                    color = MaterialTheme.colorScheme.onSurface,
                )
                if (badge != null) SenkoBadge(badge, SenkoTone.Ember)
            }
            if (!subtitle.isNullOrEmpty()) {
                Text(subtitle, style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
            }
        }
        SenkoIconButton(Icons.Default.Close, stringResource(R.string.agent_loop_section_remove), onRemove, selected = null, tone = SenkoIconTone.Muted)
    }
}


// ─── New group ────────────────────────────────────────────────────────────────

/**
 * Name a new group. Create is enabled once the name isn't blank; the name is trimmed. The keyboard's Done key
 * creates as the button does; a pasted line break becomes a space; the name outlives a rotation.
 */
@Composable
private fun NewGroupPrompt(onDismiss: () -> Unit, onCreate: (String) -> Unit) {
    var name by rememberSaveable { mutableStateOf("") }
    val create = { if (name.isNotBlank()) onCreate(name.trim()) }
    SenkoDialog(
        title = stringResource(R.string.model_groups_new_group),
        text = stringResource(R.string.model_groups_new_group_message),
        actions = listOf(
            SenkoDialogAction(stringResource(R.string.common_cancel), Icons.Outlined.Close, onClick = onDismiss),
            SenkoDialogAction(stringResource(R.string.model_groups_create), Icons.Outlined.Add, SenkoActionKind.Primary,
                enabled = name.isNotBlank(), onClick = create),
        ),
        onDismiss = onDismiss,
    ) {
        SenkoField(
            label = stringResource(R.string.model_groups_group_name),
            value = name,
            onValueChange = { name = singleLineName(it) },
            keyboardOptions = KeyboardOptions(imeAction = ImeAction.Done),
            keyboardActions = KeyboardActions(onDone = { create() }),
            modifier = Modifier.fillMaxWidth(),
        )
    }
}

/** [text] on one line: every run of line breaks, with the white space around it, becomes one space. */
internal fun singleLineName(text: String): String = text.replace(LINE_BREAKS, " ")

private val LINE_BREAKS = Regex("\\s*[\\r\\n]+\\s*")

// ─── Modality markers ─────────────────────────────────────────────────────────

/**
 * [T-android-modelgroup-modality-icons] One modality after a group's name:
 * [kind] is "image"/"audio"/"video"/"pdf"/"text"; [isOutput] separates what
 * the group generates from what it accepts. Ports iOS ModelGroupsView.GroupRow.
 */
private data class GroupModalityMarker(val kind: String, val isOutput: Boolean)

/**
 * Every modality a group row can show, most telling first: what the group
 * generates, then what it accepts (speech before the rest), and plain text
 * generation last. Text input and pdf output are never marked.
 */
private val GROUP_MODALITY_PRIORITY: List<GroupModalityMarker> = listOf(
    GroupModalityMarker("video", isOutput = true),
    GroupModalityMarker("image", isOutput = true),
    GroupModalityMarker("audio", isOutput = true),
    GroupModalityMarker("audio", isOutput = false),
    GroupModalityMarker("video", isOutput = false),
    GroupModalityMarker("image", isOutput = false),
    GroupModalityMarker("pdf", isOutput = false),
    GroupModalityMarker("text", isOutput = true),
)

/**
 * The group's two most distinctive modalities across its members' inputs and
 * outputs. Missing output modalities count as text output.
 */
private fun groupTopModalities(group: ModelGroup, config: ProviderConfig): List<GroupModalityMarker> {
    val members = group.memberEntryIds.mapNotNull { id -> config.modelEntries.find { it.id == id } }
    val inputs = members.flatMap { it.model.inputModalities.orEmpty() }.map { it.lowercase() }.toSet()
    val outputs = members
        .flatMap { member -> member.model.outputModalities.orEmpty().ifEmpty { listOf("text") } }
        .map { it.lowercase() }
        .toSet()
    return GROUP_MODALITY_PRIORITY.filter { if (it.isOutput) it.kind in outputs else it.kind in inputs }.take(2)
}

/** Outputs are ember, inputs muted; each glyph carries its accessible label. */
@Composable
private fun GroupModalityIcon(marker: GroupModalityMarker) {
    val (vector, labelRes) = when {
        marker.isOutput && marker.kind == "video" -> Icons.Outlined.MovieCreation to R.string.modeldetail_video_output
        marker.isOutput && marker.kind == "image" -> Icons.Outlined.AddPhotoAlternate to R.string.modeldetail_image_output
        marker.isOutput && marker.kind == "audio" -> Icons.AutoMirrored.Outlined.VolumeUp to R.string.modelgroup_speech_output
        marker.isOutput && marker.kind == "text" -> Icons.AutoMirrored.Outlined.Article to R.string.modelgroup_text_generation
        marker.kind == "audio" -> Icons.Outlined.Mic to R.string.modelgroup_speech_transcription
        marker.kind == "video" -> Icons.Outlined.Videocam to R.string.modeldetail_video_input
        marker.kind == "image" -> Icons.Outlined.Image to R.string.modeldetail_image_input
        marker.kind == "pdf" -> Icons.AutoMirrored.Outlined.InsertDriveFile to R.string.modeldetail_pdf_input
        else -> return
    }
    Icon(
        vector,
        contentDescription = stringResource(labelRes),
        tint = if (marker.isOutput) MaterialTheme.colorScheme.primary else MaterialTheme.colorScheme.onSurfaceVariant,
        modifier = Modifier.size(SenkoIconSize.inline),
    )
}

// ─── Lazy card pieces ─────────────────────────────────────────────────────────
//
// The kit's SettingsGroup is a Column; reorderable rows must be LazyColumn
// items. These paint the same card per row: header and footer text match the
// kit's, rows share the card fill and the 20dp corners on the ends.

/** Where a handle row's label starts: 4dp + the 48dp handle + 4dp. */
private val HandleLabelInset: Dp = 56.dp

@Composable
private fun LazyGroupHeader(text: String) {
    Text(
        text = text.uppercaseForDisplay(),
        style = MaterialTheme.typography.labelSmall,
        fontWeight = FontWeight.Medium,
        color = MaterialTheme.colorScheme.onSurfaceVariant,
        modifier = Modifier
            .fillMaxWidth()
            .padding(start = 20.dp, end = 20.dp, top = SettingsMetrics.GroupSpacing, bottom = 8.dp)
            .semantics { heading() },
    )
}

@Composable
private fun LazyGroupFooter(text: String) {
    Text(
        text = text,
        style = MaterialTheme.typography.bodySmall,
        color = MaterialTheme.colorScheme.onSurfaceVariant,
        modifier = Modifier.padding(start = 20.dp, end = 20.dp, top = 8.dp),
    )
}

/**
 * One row of a card split across lazy items. Rows after the first draw an
 * inset hairline above themselves, so a dragged row carries its divider.
 */
@Composable
private fun LazyCardRow(
    isFirst: Boolean,
    isLast: Boolean,
    dividerStart: Dp = SettingsMetrics.RowHorizontalPadding,
    content: @Composable () -> Unit,
) {
    val corner = SettingsMetrics.CardCorner
    val shape = when {
        isFirst && isLast -> RoundedCornerShape(corner)
        isFirst -> RoundedCornerShape(topStart = corner, topEnd = corner)
        isLast -> RoundedCornerShape(bottomStart = corner, bottomEnd = corner)
        else -> RectangleShape
    }
    Column(
        Modifier
            .fillMaxWidth()
            .padding(horizontal = SettingsMetrics.PageGutter)
            .clip(shape)
            .background(MaterialTheme.colorScheme.surfaceContainer),
    ) {
        if (!isFirst) {
            Box(
                Modifier
                    .fillMaxWidth()
                    .padding(start = dividerStart, end = SettingsMetrics.RowHorizontalPadding)
                    .height(0.5.dp)
                    .background(MaterialTheme.colorScheme.outlineVariant.copy(alpha = 0.6f)),
            )
        }
        content()
    }
}

/**
 * A 60dp row led by a drag handle. T198: the handle is an IconButton because
 * reorderable's draggableHandle() needs a pointer-consuming container.
 */
@Composable
private fun HandleRow(
    dragHandle: Modifier,
    modifier: Modifier = Modifier,
    content: @Composable androidx.compose.foundation.layout.RowScope.() -> Unit,
) {
    Row(
        modifier = modifier
            .fillMaxWidth()
            .heightIn(min = SettingsMetrics.RowMinHeight)
            .padding(start = 4.dp, end = 8.dp, top = 6.dp, bottom = 6.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        SenkoIconButton(Icons.Default.DragHandle, stringResource(R.string.model_group_detail_drag_to_reorder), onClick = {}, selected = null, tone = SenkoIconTone.Muted, modifier = dragHandle)
        Spacer(Modifier.width(4.dp))
        content()
    }
}

