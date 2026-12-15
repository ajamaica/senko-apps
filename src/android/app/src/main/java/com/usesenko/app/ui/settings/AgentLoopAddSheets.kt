package com.usesenko.app.ui.settings

import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.RowScope
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.selection.toggleable
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.CheckCircle
import androidx.compose.material.icons.filled.RadioButtonUnchecked
import androidx.compose.material.icons.outlined.Add
import androidx.compose.material.icons.outlined.Close
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.unit.dp
import com.usesenko.app.R
import com.usesenko.app.data.model.ModelEntry
import com.usesenko.app.data.model.ModelGroup
import com.usesenko.app.data.repository.ProviderRepository
import com.usesenko.app.ui.components.modelEntryPickerItems
import com.usesenko.app.ui.components.SenkoSectionEmpty
import com.usesenko.app.ui.settings.kit.SettingsGroup
import com.usesenko.app.ui.settings.kit.SettingsItem
import com.usesenko.app.ui.settings.kit.SettingsPage
import com.usesenko.app.ui.components.SenkoActionButton
import com.usesenko.app.ui.components.SenkoActionKind
import com.usesenko.app.ui.components.SenkoActionSize
import com.usesenko.app.ui.theme.SenkoIconSize

/**
 * Full-screen multi-select for adding model entries to the agent-loop usable
 * set, sectioned by provider through the shared [modelEntryPickerItems].
 * Mirrors iOS `AddAgentLoopModelsSheet`. Entries already pinned, or reachable
 * through a pinned group, are left out.
 */
@Composable
fun AddAgentLoopModelsScreen(providerRepository: ProviderRepository, onBack: () -> Unit) {
    val config by providerRepository.config.collectAsState()
    val pinnedEntries = config.agentLoopModelEntryIds.toSet()
    // A direct pin on top of group membership wouldn't change the resolved set.
    val groupBackedEntries: Set<String> = config.agentLoopGroupIds
        .mapNotNull { groupId -> config.modelGroups.find { it.id == groupId } }
        .flatMapTo(mutableSetOf()) { it.memberEntryIds }

    val availableEntries: List<ModelEntry> = config.modelEntries.filter {
        !it.isHidden && it.id !in pinnedEntries && it.id !in groupBackedEntries
    }
    val searchQuery = remember { mutableStateOf("") }
    var selectedIds by remember { mutableStateOf(emptySet<String>()) }
    val systemProviderLabel = stringResource(R.string.voice_provider_system)
    // Provider sections open collapsed.
    val collapsedInstanceIds = remember(config) { mutableStateOf(config.instances.map { it.id }.toSet()) }

    SettingsPage(
        title = stringResource(R.string.agent_loop_section_add_models_title),
        onBack = onBack,
        scrollable = false,
        actions = {
            PickerActions(
                // A selected entry can leave the list when config changes.
                count = availableEntries.count { it.id in selectedIds },
                onCancel = onBack,
                onAdd = {
                    // Add in the order the picker shows, not set order.
                    availableEntries.map { it.id }.filter { it in selectedIds }
                        .forEach { providerRepository.addAgentLoopEntry(it) }
                    onBack()
                },
            )
        },
    ) {
        LazyColumn(modifier = Modifier.weight(1f).fillMaxWidth()) {
            modelEntryPickerItems(
                instances = config.instances,
                availableEntries = availableEntries,
                selectedIds = selectedIds,
                onToggleSelection = { id ->
                    selectedIds = if (id in selectedIds) selectedIds - id else selectedIds + id
                },
                searchQuery = searchQuery,
                collapsedInstanceIds = collapsedInstanceIds,
                emptyTextRes = R.string.agent_loop_section_no_available_models,
                emptySearchTextRes = R.string.add_models_to_group_no_match,
                searchPlaceholderRes = R.string.add_models_to_group_search_models,
                clearContentDescriptionRes = R.string.add_models_to_group_clear,
                systemProviderLabel = systemProviderLabel,
            )
        }
    }
}

/**
 * Full-screen multi-select for adding model groups to the agent-loop usable
 * set: one card of every group not already pinned, each with a short preview
 * of its members. Mirrors iOS `AddAgentLoopGroupsSheet`.
 */
@Composable
fun AddAgentLoopGroupsScreen(providerRepository: ProviderRepository, onBack: () -> Unit) {
    val config by providerRepository.config.collectAsState()
    val available = remember(config) { config.modelGroups.filter { it.id !in config.agentLoopGroupIds } }
    var selectedIds by remember { mutableStateOf(emptySet<String>()) }

    SettingsPage(
        title = stringResource(R.string.agent_loop_section_add_groups_title),
        onBack = onBack,
        actions = {
            PickerActions(
                count = available.count { it.id in selectedIds },
                onCancel = onBack,
                onAdd = {
                    // Same stable order as the entries picker.
                    available.map { it.id }.filter { it in selectedIds }
                        .forEach { providerRepository.addAgentLoopGroup(it) }
                    onBack()
                },
            )
        },
    ) {
        SettingsGroup {
            if (available.isEmpty()) {
                SenkoSectionEmpty(title = stringResource(R.string.agent_loop_section_no_available_groups))
            } else {
                available.forEach { group ->
                    val selected = group.id in selectedIds
                    GroupChoiceRow(
                        group = group,
                        preview = memberPreview(group, config.modelEntries),
                        selected = selected,
                        onToggle = {
                            selectedIds = if (selected) selectedIds - group.id else selectedIds + group.id
                        },
                    )
                }
            }
        }
    }
}

/** Cancel and "Add (n)" in the picker's top bar. */
@Composable
private fun RowScope.PickerActions(count: Int, onCancel: () -> Unit, onAdd: () -> Unit) {
    // Add adds and leaves: a second tap before the page has gone adds nothing.
    val addOnce = remember { OnceAction() }
    SenkoActionButton(stringResource(R.string.common_cancel), Icons.Outlined.Close, onClick = onCancel, kind = SenkoActionKind.Secondary, size = SenkoActionSize.Compact)
    SenkoActionButton(stringResource(R.string.add_models_to_group_add_count, count), Icons.Outlined.Add, onClick = { addOnce.run(onAdd) }, size = SenkoActionSize.Compact, enabled = count > 0, modifier = Modifier.padding(end = 8.dp))
}

/** A multi-select group row: ember check circle, name and member preview. */
@Composable
private fun GroupChoiceRow(group: ModelGroup, preview: String, selected: Boolean, onToggle: () -> Unit) {
    SettingsItem(
        title = group.name,
        userContent = true,
        subtitle = preview,
        modifier = Modifier.toggleable(value = selected, role = Role.Checkbox, onValueChange = { onToggle() }),
        leading = {
            Icon(
                if (selected) Icons.Filled.CheckCircle else Icons.Filled.RadioButtonUnchecked,
                contentDescription = null,
                tint = if (selected) {
                    MaterialTheme.colorScheme.primary
                } else {
                    MaterialTheme.colorScheme.onSurfaceVariant.copy(alpha = 0.4f)
                },
                modifier = Modifier.size(SenkoIconSize.large),
            )
        },
    )
}

/** Up to three member names, then "+n", so the user knows what a group holds. */
@Composable
private fun memberPreview(group: ModelGroup, entries: List<ModelEntry>): String {
    val names = group.memberEntryIds.mapNotNull { mid -> entries.find { it.id == mid }?.model?.displayName }
    return when {
        names.isEmpty() -> stringResource(R.string.agent_loop_section_empty_group_subtitle)
        names.size <= 3 -> names.joinToString(", ")
        else -> names.take(3).joinToString(", ") + " +${names.size - 3}"
    }
}
