package com.usesenko.app.ui.components

import androidx.compose.ui.Modifier
import androidx.compose.foundation.lazy.LazyListScope
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.GraphicEq
import androidx.compose.material.icons.outlined.KeyboardArrowDown
import androidx.compose.material.icons.outlined.KeyboardArrowUp
import androidx.compose.material.icons.outlined.Layers
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.platform.LocalClipboardManager
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.pluralStringResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.AnnotatedString
import androidx.compose.ui.unit.dp
import androidx.lifecycle.viewmodel.compose.viewModel
import com.usesenko.app.R
import com.usesenko.app.data.model.ProviderConfig
import com.usesenko.app.data.model.ModelEntry
import com.usesenko.app.data.model.ModelGroup
import com.usesenko.app.data.model.SystemVoiceEntries
import com.usesenko.app.data.model.SystemVoiceIds
import com.usesenko.app.data.repository.ProviderRepository
import com.usesenko.app.speech.SystemTtsVoiceCatalog
import com.usesenko.app.speech.VoiceOutputState

private const val SENKO_MANAGED_INSTANCE = "senko-managed"

/** What a tap does and which rows read as chosen while one picker is open. */
internal class ModelPickerRules(
    private val search: String,
    private val selectedId: String?,
    private val activeGroupMemberId: String?,
    private val onSelect: (String?) -> Unit,
    private val onDismiss: () -> Unit,
) {
    /** The override is stored synchronously, so it has to land before the sheet goes. */
    fun select(id: String?) {
        onSelect(id)
        onDismiss()
    }

    fun matches(text: String): Boolean = search.isBlank() || text.contains(search.trim(), ignoreCase = true)

    /** True for an explicit override, or for the member the group routes to while following it. */
    fun inEffect(id: String): Boolean = if (selectedId != null) selectedId == id else id == activeGroupMemberId
}

/**
 * Single-select model picker for one direction (voice input, voice output, vision), in the visual
 * language of the chat picker. A tap selects and dismisses. The bound group's row clears the
 * override, so null means follow the group.
 */
@Composable
fun UnifiedModelPickerSheet(
    providerRepository: ProviderRepository,
    title: String,
    modalityFilter: PickerModalityFilter,
    boundGroup: ModelGroup?,
    boundGroupName: String?,
    selectedId: String?,
    onSelect: (String?) -> Unit,
    onDismiss: () -> Unit,
) {
    val config by providerRepository.config.collectAsState()
    // Saved across recreation: a rotation keeps the search text and the expanded group. The open quick test is kept
    // with its run in a view model (see OpenQuickTestSheet): a rotation keeps both and sends nothing again.
    val probes = viewModel<ModelProbeHolder>()
    var searchText by rememberSaveable { mutableStateOf("") }
    var groupExpanded by rememberSaveable { mutableStateOf(false) }
    val context = LocalContext.current
    val clipboard = LocalClipboardManager.current
    val testLabel = stringResource(R.string.model_picker_quick_test)
    val copyIdLabel = stringResource(R.string.model_picker_copy_model_id)
    val activeLabel = stringResource(R.string.model_picker_active_badge)
    // Device TTS voices (voice output only) and the one currently picked.
    var systemVoices by remember { mutableStateOf(emptyList<SystemTtsVoiceCatalog.SystemVoice>()) }
    val pickedSystemVoice by VoiceOutputState.systemVoiceName.collectAsState()
    LaunchedEffect(modalityFilter) {
        if (modalityFilter == PickerModalityFilter.AUDIO_OUTPUT) {
            VoiceOutputState.init(context)
            systemVoices = SystemTtsVoiceCatalog.voices(context)
        }
    }
    // Recomputed with the config so it can't go stale after an instance is disabled.
    val activeGroupMemberId = remember(config, modalityFilter) {
        when (modalityFilter) {
            PickerModalityFilter.AUDIO_INPUT -> providerRepository.activeVoiceGroupMemberId(output = false)
            PickerModalityFilter.AUDIO_OUTPUT -> providerRepository.activeVoiceGroupMemberId(output = true)
            else -> null
        }
    }
    val rules = remember(searchText, selectedId, activeGroupMemberId, onSelect, onDismiss) {
        ModelPickerRules(searchText, selectedId, activeGroupMemberId, onSelect, onDismiss)
    }
    val entryActions = { entry: ModelEntry ->
        listOf(
            ModelRowAction(testLabel) { probes.openQuickTest(QUICK_TEST_TAG, entry) },
            ModelRowAction(copyIdLabel) { clipboard.setText(AnnotatedString(entry.model.id)) },
        )
    }

    // Closing the picker closes a quick test left open on it, so the next picker does not reopen it.
    ModelPickerSheetFrame(title, searchText, { searchText = it }, onDismiss) {
        if (boundGroup != null) {
            boundGroupSection(
                group = boundGroup, name = boundGroupName.orEmpty(), config = config, modalityFilter = modalityFilter,
                rules = rules, selectedId = selectedId, activeLabel = activeLabel, expanded = groupExpanded,
                onToggleExpanded = { groupExpanded = !groupExpanded },
                entryActions = entryActions,
            )
        }
        systemSection(modalityFilter, rules, selectedId, activeLabel, systemVoices, pickedSystemVoice)
        providerSections(config, modalityFilter, rules, selectedId, entryActions)
    }

    OpenQuickTestSheet(QUICK_TEST_TAG, providerRepository)
}

private const val QUICK_TEST_TAG = "unified-model-picker"

private fun LazyListScope.boundGroupSection(
    group: ModelGroup,
    name: String,
    config: ProviderConfig,
    modalityFilter: PickerModalityFilter,
    rules: ModelPickerRules,
    selectedId: String?,
    activeLabel: String,
    expanded: Boolean,
    onToggleExpanded: () -> Unit,
    entryActions: (ModelEntry) -> List<ModelRowAction>,
) {
    if (!rules.matches(name)) return
    item("group") {
        val members = group.memberEntryIds.mapNotNull { id ->
            config.modelEntries.find { it.id == id } ?: SystemVoiceEntries.resolve(id)
        }.filter { modalityFilter != PickerModalityFilter.AUDIO_OUTPUT || it.providerInstanceId != SENKO_MANAGED_INSTANCE }
        ModelPickerSection(
            title = stringResource(R.string.model_picker_groups_section),
            footer = stringResource(R.string.voice_input_picker_group_footer),
        ) {
            ModelChoiceRow(
                title = name,
                subtitle = pluralStringResource(R.plurals.model_picker_models_count, members.size, members.size),
                // Binding and member choice are separate: pinning a member keeps the group checked.
                selected = selectedId == null || group.memberEntryIds.contains(selectedId),
                icon = Icons.Outlined.Layers,
                onClick = { rules.select(null) },
                trailing = {
                    SenkoIconButton(
                        if (expanded) Icons.Outlined.KeyboardArrowUp else Icons.Outlined.KeyboardArrowDown,
                        pluralStringResource(R.plurals.model_picker_show_models, members.size, members.size),
                        onToggleExpanded, selected = null,
                        modifier = Modifier.senkoDisclosure(expanded, onToggleExpanded),
                    )
                },
            )
            SenkoReveal(expanded) {
                members.forEach { entry ->
                    ModelRowDivider(52.dp)
                    val active = rules.inEffect(entry.id)
                    ModelChoiceRow(
                        title = entry.model.displayName.ifBlank { entry.model.id },
                        subtitle = modelCapabilitySummary(entry.model),
                        selected = active,
                        // Explains a check the user didn't place themselves.
                        stateLabel = activeLabel.takeIf { active && selectedId == null },
                        indent = 36.dp,
                        actions = entryActions(entry),
                        onClick = { rules.select(entry.id) },
                    )
                }
            }
        }
    }
}

private fun LazyListScope.systemSection(
    modalityFilter: PickerModalityFilter,
    rules: ModelPickerRules,
    selectedId: String?,
    activeLabel: String,
    systemVoices: List<SystemTtsVoiceCatalog.SystemVoice>,
    pickedSystemVoice: String?,
) {
    val speaking = modalityFilter == PickerModalityFilter.AUDIO_OUTPUT
    val entries = modalityFilter.systemEntries().filter { rules.matches(it.model.displayName) }
    if (entries.isEmpty()) return
    item("system") {
        ModelPickerSection(stringResource(R.string.voice_input_picker_system)) {
            entries.forEachIndexed { index, entry ->
                if (index > 0) ModelRowDivider(52.dp)
                // Once a device voice is picked, the check belongs to that voice's row, not to Auto.
                val active = rules.inEffect(entry.id) && (!speaking || pickedSystemVoice == null)
                ModelChoiceRow(
                    title = entry.model.displayName,
                    subtitle = systemEntrySubtitle(entry),
                    selected = active,
                    stateLabel = activeLabel.takeIf { active && selectedId == null },
                    icon = Icons.Outlined.GraphicEq,
                    onClick = {
                        if (speaking) VoiceOutputState.setSystemVoice(null, null)
                        rules.select(entry.id)
                    },
                )
            }
            if (speaking) {
                val systemId = entries.firstOrNull()?.id
                systemVoices.filter { rules.matches(it.label) }.forEach { voice ->
                    ModelRowDivider(52.dp)
                    ModelChoiceRow(
                        title = voice.label,
                        subtitle = null,
                        selected = selectedId == systemId && pickedSystemVoice == voice.name,
                        indent = 36.dp,
                        onClick = {
                            VoiceOutputState.setSystemVoice(voice.name, voice.label)
                            rules.select(systemId)
                        },
                    )
                }
            }
        }
    }
}

private fun LazyListScope.providerSections(
    config: ProviderConfig,
    modalityFilter: PickerModalityFilter,
    rules: ModelPickerRules,
    selectedId: String?,
    entryActions: (ModelEntry) -> List<ModelRowAction>,
) {
    val offered = config.instances
        .filter { it.isEnabled && (modalityFilter != PickerModalityFilter.AUDIO_OUTPUT || it.id != SENKO_MANAGED_INSTANCE) }
        .mapNotNull { instance ->
            val entries = config.modelEntries.filter { entry ->
                entry.providerInstanceId == instance.id && !entry.isHidden && modalityFilter.matches(entry.model) &&
                    (rules.matches(entry.model.displayName) || rules.matches(entry.model.id))
            }
            entries.takeIf { it.isNotEmpty() }?.let { instance to it }
        }
    // Voice providers can carry dozens of voices. They stay open so every one is visible.
    offered.forEach { (instance, entries) ->
        item("p_${instance.id}") {
            ModelPickerSection(instance.label.ifEmpty { instance.providerType.displayName }) {
                entries.forEachIndexed { index, entry ->
                    if (index > 0) ModelRowDivider()
                    ModelChoiceRow(
                        title = entry.model.displayName.ifBlank { entry.model.id },
                        subtitle = modelCapabilitySummary(entry.model),
                        selected = selectedId == entry.id,
                        actions = entryActions(entry),
                        onClick = { rules.select(entry.id) },
                    )
                }
            }
        }
    }
}

/** Subtitle for the System virtual rows, keyed on the model id. */
@Composable
private fun systemEntrySubtitle(entry: ModelEntry): String? = when (entry.model.id) {
    SystemVoiceIds.SYSTEM_TTS -> stringResource(R.string.voice_system_tts_subtitle)
    SystemVoiceIds.SYSTEM_ASR_ONLINE -> stringResource(R.string.voice_system_online_subtitle)
    SystemVoiceIds.SYSTEM_ASR_OFFLINE -> stringResource(R.string.voice_system_offline_subtitle)
    else -> null
}
