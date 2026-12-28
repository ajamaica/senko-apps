package com.usesenko.app.ui.settings

import com.usesenko.app.ui.components.SenkoIconTone
import com.usesenko.app.ui.components.SenkoIconButton
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.selection.selectableGroup
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.Add
import androidx.compose.material.icons.outlined.Delete
import androidx.compose.material.icons.outlined.DragHandle
import androidx.compose.material.icons.outlined.Memory
import androidx.compose.material.icons.outlined.MoreVert
import androidx.compose.material.icons.outlined.Psychology
import androidx.compose.material.icons.outlined.Warning
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.SnackbarHost
import androidx.compose.material3.SnackbarHostState
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.clip
import androidx.compose.ui.focus.onFocusChanged
import androidx.compose.ui.platform.LocalFocusManager
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.unit.dp
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.compose.LocalLifecycleOwner
import com.usesenko.app.R
import com.usesenko.app.data.model.FallbackStrategy
import com.usesenko.app.data.model.ModelEntry
import com.usesenko.app.data.model.ModelGroup
import com.usesenko.app.data.model.ProviderConfig
import com.usesenko.app.data.model.RoutingStrategy
import com.usesenko.app.data.model.SystemVoiceEntries
import com.usesenko.app.data.model.ThinkingLevel
import com.usesenko.app.data.repository.ProviderRepository
import com.usesenko.app.i18n.uppercaseForDisplay
import com.usesenko.app.provider.effectiveMaxThinkingLevel
import com.usesenko.app.ui.components.SenkoMenu
import com.usesenko.app.ui.settings.kit.ChoiceRow
import com.usesenko.app.ui.settings.kit.DestructiveRow
import com.usesenko.app.ui.settings.kit.SettingsBlock
import com.usesenko.app.ui.settings.kit.SettingsGroup
import com.usesenko.app.ui.settings.kit.SettingsListDivider
import com.usesenko.app.ui.settings.kit.SettingsItem
import com.usesenko.app.ui.settings.kit.SettingsMetrics
import com.usesenko.app.ui.settings.kit.SettingsPage
import com.usesenko.app.ui.settings.kit.SwitchRow
import com.usesenko.app.ui.settings.kit.TextFieldRow
import kotlin.math.roundToInt
import kotlinx.coroutines.launch
import sh.calvin.reorderable.ReorderableCollectionItemScope
import sh.calvin.reorderable.ReorderableItem
import sh.calvin.reorderable.rememberReorderableLazyListState
import com.usesenko.app.ui.components.SenkoDialog
import com.usesenko.app.ui.components.SenkoDialogAction
import com.usesenko.app.ui.components.SenkoActionKind
import androidx.compose.material.icons.outlined.Close
import androidx.compose.material.icons.outlined.Check
import com.usesenko.app.ui.components.SenkoSliderRow
import com.usesenko.app.ui.components.SenkoMenuItem
import com.usesenko.app.ui.components.SenkoMenuTone
import com.usesenko.app.ui.theme.senkoReorderMotion

private const val KEY_ADD_MODELS = "__add_models__"
private const val KEY_EMPTY = "__empty__"

/**
 * Edit one ModelGroup: Name (saved when the field loses focus), the members
 * card (drag to reorder, remove, Add models directly under the list it adds
 * to), Routing strategy with the Fallback trigger when it applies, Session
 * defaults (T312) and Delete group, alone at the bottom.
 *
 * The page is a LazyColumn because the members reorder by drag; each settings
 * group is one lazy item and the members card is drawn segment by segment.
 * Senko-managed groups get a read-only member list.
 */
@Composable
fun ModelGroupDetailScreen(
    groupId: String,
    providerRepository: ProviderRepository,
    onBack: () -> Unit,
    onAddModels: () -> Unit,
) {
    val config by providerRepository.config.collectAsState()
    val group = config.modelGroups.find { it.id == groupId }
    if (group == null) {
        LaunchedEffect(Unit) { onBack() }
        return
    }
    if (group.id.startsWith("senko-managed-")) {
        ManagedGroupDetail(group, config, onBack)
        return
    }

    var showDeleteDialog by remember { mutableStateOf(false) }
    var entryToRemove by remember { mutableStateOf<String?>(null) }
    val snackbarHostState = remember { SnackbarHostState() }
    // The rows move on screen while one is held; the order is written once, when it is let go.
    val memberOrder = remember { DragOrder() }
    // Distinct: a persisted duplicate would give two lazy items the same key.
    val memberIds = memberOrder.shown(group.memberEntryIds.distinct())
    fun edit(change: ModelGroupEdit) = editModelGroup(groupId, change,
        { providerRepository.group(groupId) }, providerRepository::updateGroup)
    val lazyListState = rememberLazyListState()
    val reorderState = rememberReorderableLazyListState(lazyListState) { from, to ->
        // Indices are global to the LazyColumn (other groups are items too), so
        // locate members by their key, the entry id.
        val liveMembers = providerRepository.group(groupId)?.memberEntryIds ?: return@rememberReorderableLazyListState
        val fromId = from.key as? String ?: return@rememberReorderableLazyListState
        val toId = to.key as? String ?: return@rememberReorderableLazyListState
        memberOrder.move(liveMembers, fromId, toId)
    }
    // Written only while the page is started; a drag ended by the page leaving or being recreated is discarded.
    val lifecycle = LocalLifecycleOwner.current.lifecycle
    val releaseMember = {
        memberOrder.releaseTo(lifecycle.currentState.isAtLeast(Lifecycle.State.STARTED)) { edit(ModelGroupEdit.Order(it)) }
    }
    DisposableEffect(Unit) { onDispose { memberOrder.release() } }

    SettingsPage(title = group.name, onBack = onBack, scrollable = false) {
        Box(Modifier.fillMaxSize()) {
            LazyColumn(state = lazyListState, modifier = Modifier.fillMaxSize()) {
                item { GroupNameGroup(group, providerRepository, snackbarHostState) }

                item {
                    MembersHeader(stringResource(R.string.model_group_detail_models_header_count, memberIds.size))
                }
                val segmentCount = memberIds.size.coerceAtLeast(1) + 1
                if (memberIds.isEmpty()) {
                    item(key = KEY_EMPTY) {
                        MemberSegment(index = 0, count = segmentCount) {
                            Text(
                                stringResource(R.string.model_group_detail_empty),
                                style = MaterialTheme.typography.bodyMedium,
                                color = MaterialTheme.colorScheme.onSurfaceVariant,
                                modifier = Modifier.fillMaxWidth().padding(
                                    horizontal = SettingsMetrics.RowHorizontalPadding,
                                    vertical = 20.dp,
                                ),
                            )
                        }
                    }
                } else {
                    items(memberIds, key = { it }) { entryId ->
                        val index = memberIds.indexOf(entryId)
                        ReorderableItem(reorderState, key = entryId, animateItemModifier = Modifier.senkoReorderMotion(this)) { isDragging ->
                            MemberSegment(index = index, count = segmentCount, lifted = isDragging) {
                                // [T-android-provider-voice] System voice sentinels aren't
                                // persisted entries; resolve them to virtual entries so the
                                // default Voice input/output members render normally.
                                val entry = config.modelEntries.find { it.id == entryId }
                                    ?: SystemVoiceEntries.resolve(entryId)
                                if (entry == null) {
                                    // The id no longer resolves to any ModelEntry.
                                    StaleMemberRow(onRemove = { entryToRemove = entryId })
                                } else {
                                    MemberRow(
                                        entry = entry,
                                        config = config,
                                        onRemove = { entryToRemove = entryId },
                                        onDragStopped = releaseMember,
                                    )
                                }
                            }
                        }
                    }
                }
                item(key = KEY_ADD_MODELS) {
                    MemberSegment(index = segmentCount - 1, count = segmentCount) {
                        SettingsItem(
                            icon = Icons.Outlined.Add,
                            title = stringResource(R.string.model_group_detail_add_models),
                            titleColor = MaterialTheme.colorScheme.primary,
                            onClick = onAddModels,
                        )
                    }
                }
                item { RoutingGroups(group, providerRepository) }
                item { SessionDefaultsGroup(group, config, providerRepository) }
                item {
                    SettingsGroup {
                        DestructiveRow(
                            icon = Icons.Outlined.Delete,
                            title = stringResource(R.string.model_group_detail_delete_group),
                            onClick = { showDeleteDialog = true },
                        )
                    }
                    Spacer(Modifier.height(24.dp))
                }
            }
            SnackbarHost(snackbarHostState, Modifier.align(Alignment.BottomCenter))
        }
    }

    entryToRemove?.let { removingId ->
        val name = config.modelEntries.find { it.id == removingId }?.model?.displayName
            ?: stringResource(R.string.model_group_detail_remove_this_model_fallback)
        SenkoDialog(
            title = stringResource(R.string.model_group_detail_remove_model),
            text = stringResource(R.string.model_group_detail_remove_named_model_confirm, name),
            actions = listOf(
                SenkoDialogAction(stringResource(R.string.common_cancel), Icons.Outlined.Close, onClick = { entryToRemove = null }),
                SenkoDialogAction(stringResource(R.string.common_remove), Icons.Outlined.Check, SenkoActionKind.Destructive, onClick = {
                    edit(ModelGroupEdit.Remove(setOf(removingId)))
                    entryToRemove = null
                }),
            ),
            onDismiss = { entryToRemove = null },
        )
    }

    if (showDeleteDialog) {
        SenkoDialog(
            title = stringResource(R.string.model_group_detail_delete_group),
            text = stringResource(R.string.model_group_detail_delete_named_group_confirm, group.name),
            actions = listOf(
                SenkoDialogAction(stringResource(R.string.common_cancel), Icons.Outlined.Close, onClick = { showDeleteDialog = false }),
                SenkoDialogAction(stringResource(R.string.common_delete), Icons.Outlined.Check, SenkoActionKind.Destructive, onClick = {
                    providerRepository.removeGroup(groupId)
                    showDeleteDialog = false
                    onBack()
                }),
            ),
            onDismiss = { showDeleteDialog = false },
        )
    }
}

/** A Senko-managed group: its members, read-only. */
@Composable
private fun ManagedGroupDetail(group: ModelGroup, config: ProviderConfig, onBack: () -> Unit) {
    SettingsPage(title = group.name, onBack = onBack) {
        SettingsGroup(
            header = stringResource(R.string.model_group_detail_managed_header),
            footer = stringResource(R.string.model_group_detail_managed_footer),
        ) {
            group.memberEntryIds.distinct().forEach { id ->
                config.modelEntries.find { it.id == id }?.let { entry ->
                    SettingsItem(userContent = true, title = entry.model.displayName)
                }
            }
        }
    }
}

/** The group name. It saves, with a snackbar, when the field loses focus. */
@Composable
private fun GroupNameGroup(
    group: ModelGroup,
    providerRepository: ProviderRepository,
    snackbarHostState: SnackbarHostState,
) {
    var name by remember(group.id) { mutableStateOf<String?>(null) }
    val focusManager = LocalFocusManager.current
    val scope = rememberCoroutineScope()
    val savedMessage = stringResource(R.string.model_group_detail_name_saved)
    SettingsGroup(
        header = stringResource(R.string.model_group_detail_name),
        footer = stringResource(R.string.model_group_detail_the_label_shown_in_the_model_picker_save),
    ) {
        TextFieldRow(
            value = name ?: group.name,
            onValueChange = { name = it },
            label = stringResource(R.string.model_group_detail_name),
            keyboardOptions = KeyboardOptions(imeAction = ImeAction.Done),
            keyboardActions = KeyboardActions(onDone = { focusManager.clearFocus() }),
            modifier = Modifier.onFocusChanged { state ->
                if (!state.isFocused) {
                    val edited = name
                    val latest = providerRepository.group(group.id)
                    if (edited != null && edited.isNotBlank() && edited != latest?.name) {
                        editModelGroup(group.id, ModelGroupEdit.Name(edited), { providerRepository.group(group.id) }, providerRepository::updateGroup)
                        scope.launch { snackbarHostState.showSnackbar(savedMessage) }
                    }
                    name = null
                }
            },
        )
    }
}

/** The members card's header, styled like a [SettingsGroup] header. */
@Composable
private fun MembersHeader(text: String) {
    Text(
        text = text.uppercaseForDisplay(),
        style = MaterialTheme.typography.labelSmall,
        fontWeight = FontWeight.Medium,
        color = MaterialTheme.colorScheme.onSurfaceVariant,
        modifier = Modifier
            .settingsContentWidth()
            .padding(start = 20.dp, end = 20.dp, top = SettingsMetrics.GroupSpacing, bottom = 8.dp)
            .semantics { heading() },
    )
}

/**
 * One lazy item's slice of the members card: rounded on the outer corners of
 * the first and last slices, with an inset divider above every slice but the
 * first. A [lifted] slice (being dragged) takes the higher container tone.
 */
@Composable
private fun MemberSegment(
    index: Int,
    count: Int,
    lifted: Boolean = false,
    content: @Composable () -> Unit,
) {
    val corner = SettingsMetrics.CardCorner
    val shape = RoundedCornerShape(
        topStart = if (index == 0) corner else 0.dp,
        topEnd = if (index == 0) corner else 0.dp,
        bottomStart = if (index == count - 1) corner else 0.dp,
        bottomEnd = if (index == count - 1) corner else 0.dp,
    )
    Column(
        Modifier
            .settingsContentWidth()
            .padding(horizontal = SettingsMetrics.PageGutter)
            .clip(shape)
            .background(
                if (lifted) MaterialTheme.colorScheme.surfaceContainerHighest else MaterialTheme.colorScheme.surfaceContainer,
            ),
    ) {
        if (index > 0 && !lifted) SettingsListDivider()
        content()
    }
}

/** A member: drag handle, name, provider (flagged when disabled) and a remove menu. */
@Composable
private fun ReorderableCollectionItemScope.MemberRow(
    entry: ModelEntry,
    config: ProviderConfig,
    onRemove: () -> Unit,
    onDragStopped: () -> Unit,
) {
    val instance = config.instances.find { it.id == entry.providerInstanceId }
    val providerDisabled = instance?.isEnabled == false
    var showMenu by remember { mutableStateOf(false) }
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .heightIn(min = SettingsMetrics.RowMinHeight)
            .padding(start = 4.dp, end = 4.dp)
            .alpha(if (providerDisabled) 0.4f else 1f),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        SenkoIconButton(Icons.Outlined.DragHandle, stringResource(R.string.model_group_detail_drag_to_reorder), onClick = {}, selected = null, tone = SenkoIconTone.Muted, modifier = Modifier.draggableHandle(onDragStopped = onDragStopped))
        Spacer(Modifier.width(2.dp))
        Column(Modifier.weight(1f).padding(vertical = 10.dp), verticalArrangement = Arrangement.spacedBy(2.dp)) {
            Text(entry.model.displayName, style = MaterialTheme.typography.bodyLarge)
            Row(verticalAlignment = Alignment.CenterVertically) {
                Text(
                    instance?.label ?: "",
                    style = MaterialTheme.typography.bodySmall,
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                )
                if (providerDisabled) {
                    Text(
                        " · " + stringResource(R.string.model_group_detail_provider_disabled),
                        style = MaterialTheme.typography.bodySmall,
                        color = MaterialTheme.colorScheme.error,
                    )
                }
            }
        }
        Box {
            SenkoIconButton(Icons.Outlined.MoreVert, stringResource(R.string.model_group_detail_more_options), onClick = { showMenu = true }, selected = null, tone = SenkoIconTone.Muted)
            SenkoMenu(expanded = showMenu, onDismissRequest = { showMenu = false }) {
                SenkoMenuItem(
                    stringResource(R.string.model_group_detail_remove_from_group),
                    onClick = {
                        showMenu = false
                        onRemove()
                    },
                    tone = SenkoMenuTone.Destructive,
                )
            }
        }
    }
}

/** A member whose entry no longer exists. Removing it asks first, as for any member. */
@Composable
private fun StaleMemberRow(onRemove: () -> Unit) {
    SettingsItem(
        title = stringResource(R.string.model_group_detail_stale_title),
        titleColor = MaterialTheme.colorScheme.onSurfaceVariant,
        subtitle = stringResource(R.string.model_group_detail_stale_subtitle),
        leading = {
            Icon(
                Icons.Outlined.Warning,
                contentDescription = stringResource(R.string.model_group_detail_unavailable),
                tint = MaterialTheme.colorScheme.error,
                modifier = Modifier.padding(1.dp),
            )
        },
        trailing = {
            SenkoIconButton(Icons.Outlined.Delete, stringResource(R.string.common_remove), onRemove, selected = null, tone = SenkoIconTone.Error)
        },
    )
}

@Composable
private fun RoutingGroups(group: ModelGroup, providerRepository: ProviderRepository) {
    fun edit(change: ModelGroupEdit) = editModelGroup(group.id, change,
        { providerRepository.group(group.id) }, providerRepository::updateGroup)
    RoutingChoices(group.strategy, R.string.model_group_detail_routing_strategy,
        if (group.strategy == RoutingStrategy.fallback) R.string.model_group_detail_fallback_footer else R.string.model_group_detail_load_balance_footer,
        listOf(RoutingStrategy.fallback to R.string.model_group_detail_fallback,
            RoutingStrategy.loadBalance to R.string.model_group_detail_load_balance)) { edit(ModelGroupEdit.Strategy(it)) }
    if (group.strategy == RoutingStrategy.fallback) {
        RoutingChoices(group.fallbackStrategy, R.string.model_group_detail_fallback_trigger,
            if (group.fallbackStrategy == FallbackStrategy.default) R.string.model_group_detail_trigger_default_footer else R.string.model_group_detail_trigger_always_footer,
            listOf(FallbackStrategy.default to R.string.model_group_provider_issues,
                FallbackStrategy.always to R.string.model_group_detail_always)) { edit(ModelGroupEdit.Fallback(it)) }
    }
}

@Composable
private fun <T> RoutingChoices(selected: T, header: Int, footer: Int, options: List<Pair<T, Int>>, onSelect: (T) -> Unit) {
    SettingsGroup(modifier = Modifier.selectableGroup(), header = stringResource(header), footer = stringResource(footer)) {
        options.forEach { (value, title) ->
            ChoiceRow(title = stringResource(title), selected = selected == value, onSelect = { onSelect(value) })
        }
    }
}

/** T312 Session defaults, mirroring iOS ModelGroupDetailView: reasoning and the context cap. */
@Composable
private fun SessionDefaultsGroup(group: ModelGroup, config: ProviderConfig, providerRepository: ProviderRepository) {
    val defaultThinkingLevel = group.defaultThinkingLevel
    val contextLimitTokens = group.contextLimitTokens
    fun edit(change: ModelGroupEdit) = editModelGroup(group.id, change,
        { providerRepository.group(group.id) }, providerRepository::updateGroup)

    SettingsGroup(
        header = stringResource(R.string.model_group_detail_session_defaults),
        footer = stringResource(R.string.model_group_detail_session_defaults_footer),
    ) {
        SwitchRow(
            icon = Icons.Outlined.Psychology,
            title = stringResource(R.string.model_group_detail_enable_reasoning),
            checked = defaultThinkingLevel != null,
            onCheckedChange = { on ->
                edit(ModelGroupEdit.Thinking(if (on) ThinkingLevel.MEDIUM else null))
            },
        )
        if (defaultThinkingLevel != null) {
            ThinkingIntensityBlock(
                selected = defaultThinkingLevel,
                ceiling = groupThinkingCeiling(group, config),
                onSelect = { level ->
                    edit(ModelGroupEdit.Thinking(level))
                },
            )
        }

        // T-android-ctx-slider-cap (iOS fa77f493): a fixed ladder, independent of
        // member metadata; the runtime still applies min(groupLimit, modelLimit).
        SwitchRow(
            icon = Icons.Outlined.Memory,
            title = stringResource(R.string.model_group_detail_limit_context_window),
            checked = contextLimitTokens != null,
            onCheckedChange = { on ->
                edit(ModelGroupEdit.ContextEnabled(on))
            },
        )
        if (contextLimitTokens != null) {
            ContextLimitRow(
                value = contextLimitTokens,
                unlimitedLabel = stringResource(R.string.model_group_detail_unlimited),
                maxContextLabel = stringResource(R.string.model_group_detail_max_context),
                onValueChange = { newTokens -> edit(ModelGroupEdit.ContextValue(newTokens)) },
            )
        }
    }
}

private fun groupThinkingCeiling(group: ModelGroup, config: ProviderConfig): ThinkingLevel =
    group.memberEntryIds.mapNotNull { id -> config.modelEntries.find { it.id == id }?.effectiveMaxThinkingLevel }
        .filter { it != ThinkingLevel.OFF }.maxByOrNull { it.rank } ?: ThinkingLevel.XHIGH

internal fun thinkingChoiceRows(ceiling: ThinkingLevel) =
    ThinkingLevel.entries.filter { it != ThinkingLevel.OFF && it.rank <= ceiling.rank }

/** Intensity steps up to [ceiling]; OFF is the switch above, not a step. */
@Composable
private fun ThinkingIntensityBlock(selected: ThinkingLevel?, ceiling: ThinkingLevel, onSelect: (ThinkingLevel) -> Unit) {
    val levels = thinkingChoiceRows(ceiling)
    SettingsBlock {
        Text(
            stringResource(R.string.model_group_detail_intensity),
            style = MaterialTheme.typography.bodySmall,
            color = MaterialTheme.colorScheme.onSurfaceVariant,
        )
        levels.forEach { level ->
            ChoiceRow(title = thinkingLevelLabel(level), selected = selected == level, onSelect = { onSelect(level) })
        }
    }
}

@Composable
private fun thinkingLevelLabel(level: ThinkingLevel): String = stringResource(
    when (level) {
        ThinkingLevel.LOW, ThinkingLevel.OFF -> R.string.model_group_detail_thinking_low
        ThinkingLevel.MEDIUM -> R.string.model_group_detail_thinking_medium
        ThinkingLevel.HIGH -> R.string.model_group_detail_thinking_high
        ThinkingLevel.XHIGH -> R.string.model_group_detail_thinking_xhigh
        ThinkingLevel.MAX -> R.string.model_group_detail_thinking_max
        ThinkingLevel.ULTRA -> R.string.model_group_detail_thinking_ultra
    },
)

/**
 * [members] as the page shows them, distinct, with [fromId] moved to [toId]'s
 * slot. Null when either id is gone, so a drag can't act on a list it never saw.
 */
internal fun reorderedMembers(members: List<String>, fromId: String, toId: String): List<String>? {
    val shown = members.distinct()
    val fromIdx = shown.indexOf(fromId)
    val toIdx = shown.indexOf(toId)
    if (fromIdx < 0 || toIdx < 0) return null
    return shown.toMutableList().apply { add(toIdx, removeAt(fromIdx)) }
}

internal sealed interface ModelGroupEdit {
    data class Name(val value: String) : ModelGroupEdit
    data class Strategy(val value: RoutingStrategy) : ModelGroupEdit
    data class Fallback(val value: FallbackStrategy) : ModelGroupEdit
    data class Thinking(val value: ThinkingLevel?) : ModelGroupEdit
    data class ContextEnabled(val enabled: Boolean) : ModelGroupEdit
    data class ContextValue(val value: Int?) : ModelGroupEdit
    data class Add(val ids: Set<String>) : ModelGroupEdit
    data class Remove(val ids: Set<String>) : ModelGroupEdit
    data class Order(val ids: List<String>) : ModelGroupEdit
}

internal fun editModelGroup(id: String, edit: ModelGroupEdit, read: () -> ModelGroup?, write: (ModelGroup) -> Unit): Boolean {
    val group = read()?.takeIf { it.id == id && !id.startsWith("senko-managed-") } ?: return false
    val updated = when (edit) {
        is ModelGroupEdit.Name -> group.copy(name = edit.value)
        is ModelGroupEdit.Strategy -> group.copy(strategy = edit.value)
        is ModelGroupEdit.Fallback -> group.copy(fallbackStrategy = edit.value)
        is ModelGroupEdit.Thinking -> group.copy(defaultThinkingLevel = edit.value)
        is ModelGroupEdit.ContextValue -> group.copy(contextLimitTokens = edit.value,
            lastContextLimitTokens = edit.value ?: group.lastContextLimitTokens)
        is ModelGroupEdit.ContextEnabled -> if (edit.enabled) {
            val restored = group.lastContextLimitTokens ?: 128_000
            group.copy(contextLimitTokens = restored, lastContextLimitTokens = restored)
        } else group.copy(contextLimitTokens = null, lastContextLimitTokens = group.contextLimitTokens ?: group.lastContextLimitTokens)
        is ModelGroupEdit.Add -> group.copy(memberEntryIds = (group.memberEntryIds + edit.ids).distinct().toMutableList())
        is ModelGroupEdit.Remove -> group.copy(memberEntryIds = group.memberEntryIds.filterNot { it in edit.ids }.toMutableList())
        is ModelGroupEdit.Order -> group.copy(memberEntryIds = (edit.ids + group.memberEntryIds)
            .filter { it in group.memberEntryIds }.distinct().toMutableList())
    }
    write(updated)
    return true
}

internal object GroupContext {
    val stops = listOf(32_000, 64_000, 128_000, 200_000, 400_000, 1_000_000, Int.MAX_VALUE)
    fun index(tokens: Int?) = if (tokens == null) 6 else stops.indexOfLast { it <= tokens }.coerceAtLeast(0)
    fun value(index: Float) = stops[index.roundToInt().coerceIn(0, 6)]
    fun label(tokens: Int?, unlimited: String) = when (tokens) {
        null, Int.MAX_VALUE -> unlimited
        1_000_000 -> "1M"
        else -> "${tokens / 1000}K"
    }
}

/**
 * The stop the context slider shows while its thumb is held. [drag] only moves it; [finish] writes
 * the stop it was let go on, once, and nothing when that is the saved stop.
 */
internal class ContextSliderDrag {
    private var held by mutableStateOf<Int?>(null)

    fun shownIndex(saved: Int): Int = held ?: saved

    fun drag(raw: Float) {
        held = raw.roundToInt().coerceIn(0, 6)
    }

    fun finish(savedIndex: Int? = null, write: (Int) -> Unit) {
        val index = held ?: return
        held = null
        if (index != savedIndex) write(GroupContext.stops[index])
    }
}

@Composable
private fun ContextLimitRow(value: Int?, unlimitedLabel: String, maxContextLabel: String, onValueChange: (Int) -> Unit) {
    val savedIndex = GroupContext.index(value)
    // The thumb and the label follow the drag; the limit is written when the thumb is let go.
    val drag = remember { ContextSliderDrag() }
    val shownIndex = drag.shownIndex(savedIndex)
    val shownValue = if (shownIndex == savedIndex) value else GroupContext.stops[shownIndex]
    SettingsBlock(spacing = 0.dp) {
        SenkoSliderRow(
            label = maxContextLabel, value = shownIndex.toFloat(), onValueChange = drag::drag,
            valueRange = 0f..6f, valueText = GroupContext.label(shownValue, unlimitedLabel), steps = 5,
            onValueChangeFinished = { drag.finish(savedIndex, onValueChange) },
        )
        Row {
            Text("32K", style = MaterialTheme.typography.labelSmall,
                color = MaterialTheme.colorScheme.onSurfaceVariant, modifier = Modifier.weight(1f))
            Text(unlimitedLabel, style = MaterialTheme.typography.labelSmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
        }
    }
}
