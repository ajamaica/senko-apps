package com.usesenko.app.ui.settings

import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.Bolt
import androidx.compose.material.icons.outlined.Close
import androidx.compose.material.icons.outlined.RestartAlt
import androidx.compose.material.icons.outlined.Save
import androidx.compose.material3.MaterialTheme
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.unit.dp
import androidx.lifecycle.viewmodel.compose.viewModel
import com.usesenko.app.R
import com.usesenko.app.data.model.LLMModel
import com.usesenko.app.data.model.ModelEntry
import com.usesenko.app.provider.ModelEditorPolicy
import com.usesenko.app.provider.ModelEditorAdapter
import com.usesenko.app.data.repository.ProviderRepository
import com.usesenko.app.ui.components.ModelProbeHolder
import com.usesenko.app.ui.components.OpenQuickTestSheet
import com.usesenko.app.ui.settings.kit.DestructiveRow
import com.usesenko.app.ui.settings.kit.SettingsGroup
import com.usesenko.app.ui.settings.kit.SettingsItem
import com.usesenko.app.ui.settings.kit.SettingsMetrics
import com.usesenko.app.ui.settings.kit.SettingsPage
import com.usesenko.app.ui.settings.kit.SwitchRow
import com.usesenko.app.ui.settings.kit.TextFieldRow
import com.usesenko.app.ui.settings.kit.ValueRow
import com.usesenko.app.ui.components.SenkoField
import com.usesenko.app.ui.theme.SenkoSpace
import com.usesenko.app.ui.components.SenkoActionButton
import com.usesenko.app.ui.components.SenkoActionKind
import com.usesenko.app.ui.components.SenkoActionSize

/**
 * Edit one ModelEntry. T210 iOS parity: Identity, Capabilities, Visibility,
 * Input modality and Output modality groups, Quick test, and Reset for a
 * customised built-in model.
 *
 * [T-android-modeldetail-savecancel-ios-parity] Modal pattern: Cancel leads,
 * the title is centred and Save is the one emphasised action. There is no back
 * arrow; Cancel and system back both discard and pop.
 */
@Composable
fun ModelEntryDetailScreen(
    instanceId: String,
    entryId: String,
    providerRepository: ProviderRepository,
    onBack: () -> Unit,
) {
    val config by providerRepository.config.collectAsState()
    val entry = config.modelEntries.find { it.id == entryId && it.providerInstanceId == instanceId }
    val instance = config.instances.find { it.id == instanceId }
    if (entry == null) {
        LaunchedEffect(Unit) { onBack() }
        return
    }
    val baseModel = entry.baseModel
    val form = remember { ModelEntryForm(entry) }
    // The open quick test is kept with its run (OpenQuickTestSheet), so a rotation shows it and sends nothing again.
    val probes = viewModel<ModelProbeHolder>()
    SettingsPage(
        title = stringResource(R.string.model_entry_model_detail),
        onBack = null,
        centerTitle = true,
        navigationIcon = {
            SenkoActionButton(stringResource(R.string.common_cancel), Icons.Outlined.Close, onClick = onBack, kind = SenkoActionKind.Secondary, size = SenkoActionSize.Compact, modifier = Modifier.padding(start = 8.dp))
        },
        actions = {
            SenkoActionButton(stringResource(R.string.common_save), Icons.Outlined.Save, onClick = {
                    providerRepository.updateEntry(form.applyTo(entry))
                    onBack()
                }, size = SenkoActionSize.Compact, modifier = Modifier.padding(end = 8.dp))
        },
    ) {
        SettingsGroup(
            header = stringResource(R.string.add_provider_identity),
            footer = stringResource(
                if (entry.isCustom) R.string.modeldetail_identity_footer_custom else R.string.modeldetail_identity_footer_builtin,
            ),
        ) {
            // Only a custom model's id is editable; a built-in id stays readable and copyable.
            SenkoField(
                label = stringResource(R.string.add_custom_model_model_id),
                value = form.modelId,
                onValueChange = { if (entry.isCustom) form.modelId = it },
                readOnly = !entry.isCustom,
                textStyle = MaterialTheme.typography.bodyMedium.copy(fontFamily = FontFamily.Monospace),
                modifier = Modifier
                    .fillMaxWidth()
                    .padding(horizontal = SettingsMetrics.RowHorizontalPadding, vertical = SenkoSpace.s10),
            )
            TextFieldRow(
                value = form.displayName,
                onValueChange = { form.displayName = it },
                label = stringResource(R.string.model_entry_display_name),
            )
            ValueRow(
                userContent = true,
                title = stringResource(R.string.model_entry_provider),
                value = instance?.label ?: instanceId,
            )
        }

        CapabilitiesGroup(form, baseModel)

        SettingsGroup(
            header = stringResource(R.string.model_entry_visibility),
            footer = stringResource(R.string.model_entry_hidden_models_won_t_appear_in_the_model_),
        ) {
            SwitchRow(
                title = stringResource(R.string.model_entry_hidden),
                checked = form.isHidden,
                onCheckedChange = { form.isHidden = it },
            )
        }

        SettingsGroup(
            header = stringResource(R.string.modeldetail_section_input_modality),
            footer = stringResource(R.string.modeldetail_input_modality_footer),
        ) {
            SwitchRow(stringResource(R.string.modeldetail_image_input), form.imageInput, { form.imageInput = it })
            SwitchRow(stringResource(R.string.modeldetail_pdf_input), form.pdfInput, { form.pdfInput = it })
            SwitchRow(stringResource(R.string.modeldetail_audio_input), form.audioInput, { form.audioInput = it })
            SwitchRow(stringResource(R.string.modeldetail_video_input), form.videoInput, { form.videoInput = it })
        }

        SettingsGroup(
            header = stringResource(R.string.modeldetail_section_output_modality),
            footer = stringResource(R.string.modeldetail_output_modality_footer),
        ) {
            SwitchRow(stringResource(R.string.modeldetail_image_output), form.imageOutput, { form.imageOutput = it })
            SwitchRow(stringResource(R.string.modeldetail_audio_output), form.audioOutput, { form.audioOutput = it })
        }

        SettingsGroup(footer = stringResource(R.string.quicktest_footer)) {
            SettingsItem(
                icon = Icons.Outlined.Bolt,
                title = stringResource(R.string.quicktest_button),
                onClick = { probes.openQuickTest("model-entry-detail", entry) },
            )
        }

        // Reset: only a built-in model that has been customised.
        if (!entry.isCustom && entry.isUserModified) {
            SettingsGroup(footer = stringResource(R.string.model_entry_restores_the_provider_reported_display_n)) {
                DestructiveRow(
                    icon = Icons.Outlined.RestartAlt,
                    title = stringResource(R.string.model_entry_reset_to_default),
                    onClick = {
                        providerRepository.updateEntry(form.reset(entry))
                        onBack()
                    },
                )
            }
        }
    }

    OpenQuickTestSheet("model-entry-detail", providerRepository)
}

/** Context window, max output tokens and the thinking switch. */

@Composable
private fun CapabilitiesGroup(form: ModelEntryForm, baseModel: LLMModel) {
    val providerDefault = stringResource(R.string.modeldetail_provider_default)
    val numberKeyboard = KeyboardOptions(keyboardType = KeyboardType.Number)
    // Flag a value above the provider-reported limit; Save still accepts it so
    // power users can probe a higher cap.
    val baseLimit = baseModel.maxOutputTokens
    val exceedsLimit = form.exceedsLimit

    SettingsGroup(
        header = stringResource(R.string.modeldetail_section_capabilities),
        footer = stringResource(R.string.modeldetail_capabilities_footer),
    ) {
        TextFieldRow(
            value = form.contextWindowText,
            onValueChange = { form.contextWindowText = it.filter(Char::isDigit) },
            label = stringResource(R.string.modeldetail_context_window),
            placeholder = baseModel.contextWindow?.toString() ?: providerDefault,
            keyboardOptions = numberKeyboard,
        )
        TextFieldRow(
            value = form.maxOutputTokensText,
            onValueChange = { form.maxOutputTokensText = it.filter(Char::isDigit) },
            label = stringResource(R.string.model_entry_max_output_tokens),
            placeholder = baseLimit?.toString() ?: providerDefault,
            keyboardOptions = numberKeyboard,
            isError = exceedsLimit,
            supportingText = if (exceedsLimit) {
                stringResource(R.string.modeldetail_max_tokens_exceeds_warning, baseLimit!!)
            } else {
                null
            },
        )
        SwitchRow(
            title = stringResource(R.string.modeldetail_thinking),
            checked = form.thinkingEnabled,
            onCheckedChange = { form.thinkingEnabled = it },
        )
    }
}

/** Compose observes one draft; native policy owns initialization, warnings and save/reset decisions. */

private class ModelEntryForm(entry: ModelEntry) {
    private val snapshot = ModelEditorAdapter.snapshot(entry)
    private var draft by mutableStateOf(ModelEditorPolicy.evaluate("seed", snapshot).draft)
    val exceedsLimit: Boolean get() = ModelEditorPolicy.evaluate("review", snapshot, draft).exceedsLimit

    fun applyTo(entry: ModelEntry): ModelEntry = ModelEditorAdapter.apply(
        requireNotNull(ModelEditorPolicy.evaluate("save", snapshot, draft).patch), entry,
    )
    fun reset(entry: ModelEntry): ModelEntry = ModelEditorAdapter.apply(
        requireNotNull(ModelEditorPolicy.evaluate("reset", snapshot, draft).patch), entry,
    )
    var modelId: String
        get() = draft.modelId
        set(value) { draft = draft.copy(modelId = value) }
    var displayName: String
        get() = draft.displayName
        set(value) { draft = draft.copy(displayName = value) }
    var maxOutputTokensText: String
        get() = draft.maxTokensText
        set(value) { draft = draft.copy(maxTokensText = value) }
    var contextWindowText: String
        get() = draft.contextWindowText
        set(value) { draft = draft.copy(contextWindowText = value) }
    var thinkingEnabled: Boolean
        get() = draft.thinking
        set(value) { draft = draft.copy(thinking = value) }
    var isHidden: Boolean
        get() = draft.hidden
        set(value) { draft = draft.copy(hidden = value) }
    var imageInput: Boolean
        get() = draft.modalities[0]
        set(value) { setModality(0, value) }
    var pdfInput: Boolean
        get() = draft.modalities[1]
        set(value) { setModality(1, value) }
    var audioInput: Boolean
        get() = draft.modalities[2]
        set(value) { setModality(2, value) }
    var videoInput: Boolean
        get() = draft.modalities[3]
        set(value) { setModality(3, value) }
    var imageOutput: Boolean
        get() = draft.modalities[4]
        set(value) { setModality(4, value) }
    var audioOutput: Boolean
        get() = draft.modalities[5]
        set(value) { setModality(5, value) }
    private fun setModality(index: Int, value: Boolean) {
        draft = draft.copy(modalities = draft.modalities.mapIndexed { position, current -> if (position == index) value else current })
    }
}
