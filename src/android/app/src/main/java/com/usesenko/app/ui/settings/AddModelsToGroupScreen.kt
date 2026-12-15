package com.usesenko.app.ui.settings

import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.Add
import androidx.compose.material.icons.outlined.Close
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.unit.dp
import androidx.lifecycle.viewmodel.compose.viewModel
import com.usesenko.app.R
import com.usesenko.app.data.model.SystemVoiceEntries
import com.usesenko.app.data.repository.ProviderRepository
import com.usesenko.app.ui.components.ModelProbeHolder
import com.usesenko.app.ui.components.OpenQuickTestSheet
import com.usesenko.app.ui.components.PickerModalityFilter
import com.usesenko.app.ui.components.modelEntryPickerItems
import com.usesenko.app.ui.settings.kit.SettingsPage
import com.usesenko.app.ui.components.SenkoActionButton
import com.usesenko.app.ui.components.SenkoActionKind
import com.usesenko.app.ui.components.SenkoActionSize

/**
 * Multi-select of the models not yet in [groupId], sectioned by provider with
 * search and a per-model quick test. Add appends the selection to the group.
 * Senko-managed groups can't be edited, so they bounce straight back.
 */
@Composable
fun AddModelsToGroupScreen(groupId: String, providerRepository: ProviderRepository, onBack: () -> Unit) {
    val config by providerRepository.config.collectAsState()
    val group = config.modelGroups.find { it.id == groupId }
    if (group == null || group.id.startsWith("senko-managed-")) {
        LaunchedEffect(Unit) { onBack() }
        return
    }
    val existingIds = group.memberEntryIds.toSet()
    // [T-android-provider-voice] A group bound to voice input/output (or
    // [T-android-vision-group] vision) only offers models of that modality.
    // Filtering and the injected System voice entries live in
    // modelEntryPickerItems, mirroring iOS UnifiedModelPicker.
    val modalityFilter: PickerModalityFilter? = when (groupId) {
        config.voiceInputGroupId -> PickerModalityFilter.AUDIO_INPUT
        config.voiceOutputGroupId -> PickerModalityFilter.AUDIO_OUTPUT
        config.visionGroupId -> PickerModalityFilter.IMAGE_INPUT
        else -> null
    }
    val availableEntries = config.modelEntries.filter { entry ->
        !entry.isHidden && entry.id !in existingIds && entry.providerInstanceId != "senko-managed"
    }
    val searchQuery = remember { mutableStateOf("") }
    var selectedIds by remember { mutableStateOf(emptySet<String>()) }
    // The open quick test is kept with its run (OpenQuickTestSheet), so a rotation shows it and sends nothing again.
    val probes = viewModel<ModelProbeHolder>()
    // T185: provider sections start collapsed (search expands its hits). A
    // voice picker starts expanded, so a many-voice provider (Azure ~39) isn't
    // folded behind one disclosure.
    val collapsedInstanceIds = remember(config) {
        mutableStateOf<Set<String>>(
            if (modalityFilter != null) emptySet() else config.instances.map { it.id }.toSet(),
        )
    }
    val systemProviderLabel = stringResource(R.string.voice_provider_system)

    val addOnce = remember { OnceAction() }
    SettingsPage(
        title = stringResource(R.string.model_group_detail_add_models),
        onBack = onBack,
        scrollable = false,
        actions = {
            SenkoActionButton(stringResource(R.string.common_cancel), Icons.Outlined.Close, onClick = onBack, kind = SenkoActionKind.Secondary, size = SenkoActionSize.Compact)
            SenkoActionButton(stringResource(R.string.add_models_to_group_add_count, selectedIds.size), Icons.Outlined.Add, onClick = {
                    // Adds and leaves: a second tap before the page has gone adds nothing.
                    addOnce.run {
                        editModelGroup(groupId, ModelGroupEdit.Add(selectedIds),
                            { providerRepository.group(groupId) }, providerRepository::updateGroup)
                        onBack()
                    }
                }, size = SenkoActionSize.Compact, enabled = selectedIds.isNotEmpty(), modifier = Modifier.padding(end = 8.dp))
        },
    ) {
        LazyColumn(Modifier.weight(1f).fillMaxWidth()) {
            modelEntryPickerItems(
                instances = config.instances,
                availableEntries = availableEntries,
                selectedIds = selectedIds,
                onToggleSelection = { id ->
                    selectedIds = if (id in selectedIds) selectedIds - id else selectedIds + id
                },
                searchQuery = searchQuery,
                collapsedInstanceIds = collapsedInstanceIds,
                emptyTextRes = R.string.add_models_to_group_all_in_group,
                emptySearchTextRes = R.string.add_models_to_group_no_match,
                searchPlaceholderRes = R.string.add_models_to_group_search_models,
                clearContentDescriptionRes = R.string.add_models_to_group_clear,
                // The system voices have nothing to test.
                onQuickTest = { entry ->
                    if (!SystemVoiceEntries.isSystemEntryId(entry.id)) probes.openQuickTest("add-models-to-group", entry)
                },
                modalityFilter = modalityFilter,
                excludeIds = existingIds,
                systemProviderLabel = systemProviderLabel,
            )
        }
    }

    OpenQuickTestSheet("add-models-to-group", providerRepository)
}
