package com.usesenko.app.ui.chat

import com.usesenko.app.ui.components.senkoDisclosure
import com.usesenko.app.ui.components.SenkoReveal
import com.usesenko.app.ui.components.SenkoIconButton
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.Edit
import androidx.compose.material.icons.outlined.KeyboardArrowDown
import androidx.compose.material.icons.outlined.KeyboardArrowUp
import androidx.compose.material.icons.outlined.Layers
import androidx.compose.material.icons.outlined.SearchOff
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.key
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalClipboardManager
import androidx.compose.ui.graphics.vector.rememberVectorPainter
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.pluralStringResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.AnnotatedString
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.lifecycle.viewmodel.compose.viewModel
import com.usesenko.app.R
import com.usesenko.app.data.model.ModelEntry
import com.usesenko.app.data.model.ModelGroup
import com.usesenko.app.data.model.ProviderConfig
import com.usesenko.app.data.model.ProviderInstance
import com.usesenko.app.data.model.SystemVoiceEntries
import com.usesenko.app.data.repository.ProviderRepository
import com.usesenko.app.ui.chat.screen.ModelSearch
import com.usesenko.app.ui.components.ModelChoiceRow
import com.usesenko.app.ui.components.SenkoActionButton
import com.usesenko.app.ui.components.SenkoActionKind
import com.usesenko.app.ui.components.SenkoActionSize
import com.usesenko.app.ui.components.ModelPickerSection
import com.usesenko.app.ui.components.ModelPickerSelection
import com.usesenko.app.ui.components.ModelPickerSheetFrame
import com.usesenko.app.ui.components.ModelProbeHolder
import com.usesenko.app.ui.components.ModelRowAction
import com.usesenko.app.ui.components.ModelRowDivider
import com.usesenko.app.ui.components.ModelSectionToggleRow
import com.usesenko.app.ui.components.OpenQuickTestSheet
import com.usesenko.app.ui.components.modelCapabilitySummary
import com.usesenko.app.ui.theme.SenkoIconSize
import com.usesenko.app.ui.theme.SenkoSpace

/** A model group's rows, narrowed by the search text. */
private fun groupsMatching(groups: List<ModelGroup>, config: ProviderConfig, query: String): List<ModelGroup> =
    groups.filter { group ->
        ModelSearch.matches(group.name, query) || group.memberEntryIds.any { id ->
            config.modelEntries.firstOrNull { it.id == id }?.let { ModelSearch.matches(it.model.displayName, query) } == true
        }
    }

/** Enabled providers ordered Senko -> on-device -> custom, matching model name, id, or provider name. */
private fun instanceSections(config: ProviderConfig, query: String): List<Pair<ProviderInstance, List<ModelEntry>>> =
    ModelPickerSelection.orderedInstances(config.instances).mapNotNull { instance ->
        val providerMatched = query.isNotBlank() && (
            ModelSearch.matches(instance.label, query) ||
                (instance.id != ModelPickerSelection.MANAGED_INSTANCE_ID && ModelSearch.matches(instance.providerType.displayName, query))
        )
        val entries = config.modelEntries.filter {
            it.providerInstanceId == instance.id && !it.isHidden && (
                providerMatched ||
                    ModelSearch.matches(it.model.displayName, query) ||
                    ModelSearch.matches(it.model.id, query)
                )
        }
        if (entries.isEmpty()) null else instance to entries
    }

/**
 * Senko's model picker for a chat, the default model and scheduled tasks. The
 * sheet only lists choices; callers own what a selection means (bindings, the
 * non-text-output confirmation).
 *
 * @param groups groups to offer. In [recommendedLayout] (the chat) these are the
 *   default group, shown as Recommended, plus the chat's own group if it is a
 *   different one; otherwise a "Model groups" section with expandable members.
 */
@Composable
internal fun ModelPickerSheet(
    groups: List<ModelGroup>,
    selectedGroupId: String?,
    activeEntryId: String?,
    defaultPrimaryGroupId: String?,
    config: ProviderConfig,
    providerRepository: ProviderRepository,
    onSelectGroup: (String) -> Unit,
    onSelectGroupEntry: (groupId: String, entryId: String) -> Unit,
    onSelectEntry: (String) -> Unit,
    onDismiss: () -> Unit,
    /** "Edit" on the Model groups section; null hides it. */
    onEditGroups: (() -> Unit)? = null,
    title: String? = null,
    headerNote: String? = null,
    defaultEntryId: String? = null,
    recommendedLayout: Boolean = false,
) {
    var searchText by remember { mutableStateOf("") }
    var expandedGroupIds by remember { mutableStateOf(setOf<String>()) }
    var expandedInstanceIds by remember { mutableStateOf(setOf<String>()) }
    // The open quick test is kept with its run (OpenQuickTestSheet), so a rotation shows it and sends nothing again.
    val probes = viewModel<ModelProbeHolder>()
    val clipboard = LocalClipboardManager.current
    val testLabel = stringResource(R.string.model_picker_quick_test)
    val copyIdLabel = stringResource(R.string.model_picker_copy_model_id)

    fun entryActions(entry: ModelEntry) = listOf(
        ModelRowAction(testLabel) { probes.openQuickTest("chat-model-picker", entry) },
        ModelRowAction(copyIdLabel) { clipboard.setText(AnnotatedString(entry.model.id)) },
    )

    fun resolveEntry(id: String): ModelEntry? =
        config.modelEntries.firstOrNull { it.id == id } ?: SystemVoiceEntries.resolve(id)

    val filteredGroups = remember(groups, config, searchText) { groupsMatching(groups, config, searchText) }
    val sections = remember(config, searchText) { instanceSections(config, searchText) }

    @Composable
    fun groupSubtitle(group: ModelGroup): String {
        val isSelected = group.id == selectedGroupId
        val resolved = (if (isSelected) activeEntryId?.let(::resolveEntry) else null)
            ?: group.memberEntryIds.firstNotNullOfOrNull(::resolveEntry)
        return resolved?.model?.displayName
            ?: pluralStringResource(R.plurals.model_picker_models_count, group.memberEntryIds.size, group.memberEntryIds.size)
    }

    ModelPickerSheetFrame(
        title = title ?: stringResource(R.string.model_picker_title),
        searchText = searchText,
        onSearchChange = { searchText = it },
        onDismiss = onDismiss,
    ) {
        if (headerNote != null) {
            item("scope_note") {
                Text(
                    headerNote,
                    style = MaterialTheme.typography.bodySmall,
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                    modifier = Modifier.padding(horizontal = SenkoSpace.s24, vertical = SenkoSpace.s8),
                )
            }
        }
        if (recommendedLayout) {
            val recommended = filteredGroups.firstOrNull { it.id == defaultPrimaryGroupId }
            val others = filteredGroups.filter { it.id != defaultPrimaryGroupId }
            if (recommended != null) {
                item("recommended") {
                    ModelPickerSection(stringResource(R.string.recommended)) {
                        ModelChoiceRow(
                            title = recommended.name,
                            subtitle = groupSubtitle(recommended),
                            selected = recommended.id == selectedGroupId,
                            iconPainter = painterResource(R.drawable.senko_mark),
                            onClick = { onSelectGroup(recommended.id) },
                        )
                    }
                }
            }
            if (others.isNotEmpty()) {
                item("chat_groups") {
                    ModelPickerSection(stringResource(R.string.model_picker_groups_section)) {
                        others.forEachIndexed { i, group ->
                            if (i > 0) ModelRowDivider(52.dp)
                            ModelChoiceRow(
                                title = group.name,
                                subtitle = groupSubtitle(group),
                                selected = group.id == selectedGroupId,
                                icon = Icons.Outlined.Layers,
                                onClick = { onSelectGroup(group.id) },
                            )
                        }
                    }
                }
            }
        } else if (filteredGroups.isNotEmpty()) {
            item("groups") {
                ModelPickerSection(
                    title = stringResource(R.string.model_picker_groups_section),
                    trailing = onEditGroups?.let { edit ->
                        {
                            SenkoActionButton(
                                label = stringResource(R.string.model_picker_groups_edit),
                                icon = Icons.Outlined.Edit,
                                onClick = edit,
                                kind = SenkoActionKind.Secondary,
                                size = SenkoActionSize.Compact,
                            )
                        }
                    },
                    footer = stringResource(R.string.model_picker_groups_footer).takeIf { searchText.isEmpty() },
                ) {
                    filteredGroups.forEachIndexed { i, group ->
                        // By group, so a search that moves a group takes its open state and reveal with it.
                        key(group.id) {
                            if (i > 0) ModelRowDivider(52.dp)
                            val expanded = group.id in expandedGroupIds
                            val toggle = {
                                expandedGroupIds = if (expanded) expandedGroupIds - group.id else expandedGroupIds + group.id
                            }
                            ModelChoiceRow(
                                title = group.name,
                                subtitle = groupSubtitle(group),
                                selected = group.id == selectedGroupId,
                                icon = Icons.Outlined.Layers,
                                iconPainter = if (group.id == ModelPickerSelection.MANAGED_DEFAULT_GROUP_ID) painterResource(R.drawable.senko_mark) else null,
                                stateLabel = if (group.id == defaultPrimaryGroupId) stringResource(R.string.model_picker_default_badge) else null,
                                onClick = { onSelectGroup(group.id) },
                                trailing = {
                                    SenkoIconButton(if (expanded) Icons.Outlined.KeyboardArrowUp else Icons.Outlined.KeyboardArrowDown, pluralStringResource(
                                                R.plurals.model_picker_show_models, group.memberEntryIds.size, group.memberEntryIds.size,
                                            ), onClick = toggle, selected = null, modifier = Modifier.senkoDisclosure(expanded, toggle))
                                },
                            )
                            SenkoReveal(expanded) {
                                val members = group.memberEntryIds.mapNotNull(::resolveEntry)
                                if (members.isEmpty()) {
                                    Text(
                                        stringResource(R.string.model_picker_no_linked_models),
                                        style = MaterialTheme.typography.bodySmall,
                                        color = MaterialTheme.colorScheme.onSurfaceVariant,
                                        modifier = Modifier.padding(start = 52.dp, end = 16.dp, bottom = 12.dp),
                                    )
                                }
                                members.forEach { entry ->
                                    ModelRowDivider(52.dp)
                                    ModelChoiceRow(
                                        title = entry.model.displayName,
                                        subtitle = modelCapabilitySummary(entry.model),
                                        selected = group.id == selectedGroupId && entry.id == activeEntryId,
                                        indent = 36.dp,
                                        actions = entryActions(entry),
                                        onClick = { onSelectGroupEntry(group.id, entry.id) },
                                    )
                                }
                            }
                        }
                    }
                }
            }
        }
        sections.forEach { (instance, entries) ->
            item("section_${instance.id}") {
                // Only fold large provider catalogs; normal providers show all models right away.
                val foldable = entries.size > ModelPickerSelection.FOLD_THRESHOLD && searchText.isEmpty()
                val expanded = !foldable || instance.id in expandedInstanceIds
                val visible = if (expanded) entries else ModelPickerSelection.previewEntries(entries, activeEntryId)
                val isSenko = instance.id == ModelPickerSelection.MANAGED_INSTANCE_ID
                val defaultBadge = stringResource(R.string.model_picker_default_badge)
                val activeBadge = stringResource(R.string.model_picker_active_badge)
                ModelPickerSection(instance.label.ifEmpty { instance.providerType.displayName }) {
                    visible.forEachIndexed { i, entry ->
                        if (i > 0) ModelRowDivider()
                        val state = ModelPickerSelection.entryState(entry.id, activeEntryId, selectedGroupId)
                        val stateLabel = listOfNotNull(
                            defaultBadge.takeIf { entry.id == defaultEntryId },
                            activeBadge.takeIf { state == ModelPickerSelection.EntryState.IN_USE },
                        ).joinToString(" · ").ifEmpty { null }
                        ModelChoiceRow(
                            title = entry.model.displayName,
                            subtitle = modelCapabilitySummary(entry.model),
                            selected = state == ModelPickerSelection.EntryState.SELECTED,
                            iconPainter = if (isSenko) painterResource(R.drawable.senko_mark) else null,
                            stateLabel = stateLabel,
                            actions = entryActions(entry),
                            onClick = { onSelectEntry(entry.id) },
                        )
                    }
                    if (foldable) {
                        ModelRowDivider()
                        ModelSectionToggleRow(
                            label = if (expanded) stringResource(R.string.model_picker_show_fewer)
                            else pluralStringResource(R.plurals.model_picker_show_models, entries.size, entries.size),
                            expanded = expanded,
                            onClick = {
                                expandedInstanceIds = if (expanded) expandedInstanceIds - instance.id
                                else expandedInstanceIds + instance.id
                            },
                        )
                    }
                }
            }
        }
        if (filteredGroups.isEmpty() && sections.isEmpty()) {
            item(key = "empty") { ModelPickerEmptyState(searching = searchText.isNotEmpty()) }
        }
    }

    // Keyed by the entry inside, so testing another model never reuses the previous run.
    OpenQuickTestSheet("chat-model-picker", providerRepository)
}

/**
 * What the picker shows with nothing to list: the Senko mark and a setup hint when no models are
 * configured, a no-results glyph and hint while a search matches nothing.
 */
@Composable
private fun ModelPickerEmptyState(searching: Boolean) {
    val title = if (searching) R.string.model_picker_no_results else R.string.model_picker_no_models
    val hint = if (searching) R.string.model_picker_try_different_search else R.string.model_picker_configure_hint
    val glyph = if (searching) rememberVectorPainter(Icons.Outlined.SearchOff) else painterResource(R.drawable.senko_mark)
    val colors = MaterialTheme.colorScheme
    Column(
        Modifier.fillMaxWidth().padding(horizontal = 32.dp, vertical = 40.dp),
        horizontalAlignment = Alignment.CenterHorizontally,
    ) {
        Icon(glyph, contentDescription = null, tint = colors.primary, modifier = Modifier.size(SenkoIconSize.large))
        Spacer(Modifier.height(12.dp))
        Text(stringResource(title), color = colors.onSurface, style = MaterialTheme.typography.titleMedium)
        Spacer(Modifier.height(4.dp))
        Text(
            stringResource(hint),
            textAlign = TextAlign.Center,
            color = colors.onSurfaceVariant,
            style = MaterialTheme.typography.bodyMedium,
        )
    }
}
