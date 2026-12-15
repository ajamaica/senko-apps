package com.usesenko.app.ui.settings

import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.outlined.VolumeUp
import androidx.compose.material.icons.outlined.Mic
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.ui.res.stringResource
import androidx.lifecycle.viewmodel.compose.viewModel
import com.usesenko.app.R
import com.usesenko.app.data.model.ModelEntry
import com.usesenko.app.data.model.ProviderInstance
import com.usesenko.app.data.model.hasAudioInput
import com.usesenko.app.data.model.hasAudioOutput
import com.usesenko.app.data.repository.ProviderRepository
import com.usesenko.app.ui.components.ModelProbeHolder
import com.usesenko.app.ui.components.OpenQuickTestSheet
import com.usesenko.app.ui.settings.kit.SettingsGroup
import com.usesenko.app.ui.settings.kit.SettingsItem
import com.usesenko.app.ui.settings.kit.SettingsPage
import com.usesenko.app.ui.settings.kit.SwitchRow
import com.usesenko.app.ui.settings.kit.ValueRow

/**
 * [T-android-provider-voice] Read-only detail of a shadow Voice Service, the
 * Android port of iOS ShadowVoiceProviderDetailView: where the credential and
 * endpoint come from (the underlying text provider instance), the speech-to-text
 * and text-to-speech models, and the per-instance "Show in Voice Services"
 * switch. Tapping a model opens its modality-matched Quick Test.
 */
@Composable
fun ShadowVoiceDetailScreen(instanceId: String, providerRepository: ProviderRepository, onBack: () -> Unit) {
    val config by providerRepository.config.collectAsState()
    val instance = config.instances.find { it.id == instanceId }
    if (instance == null) {
        // The provider is unknown or was removed: leave, and draw nothing.
        LaunchedEffect(Unit) { onBack() }
        return
    }
    val providerEntries = voiceProviderEntries(config.modelEntries, instanceId)
    val inputModels = providerEntries.filter { it.model.hasAudioInput }
    val outputModels = providerEntries.filter { it.model.hasAudioOutput }
    // Stored in prefs, not config. The setter bumps config, so reading this on
    // every composition is what moves the switch; it must not be remembered.
    val shadowDisabled = providerRepository.isVoiceShadowDisabled(instanceId)
    // The open quick test is kept with its run (OpenQuickTestSheet), so a rotation shows it and sends nothing again.
    val probes = viewModel<ModelProbeHolder>()

    SettingsPage(title = instance.label, onBack = onBack) {
        // Provenance: this mirrors the text provider; it is not a stored entity.
        SettingsGroup(header = stringResource(R.string.voice_service_source)) {
            ValueRow(
                userContent = true,
                title = stringResource(R.string.voice_service_credential_from),
                value = instance.label,
            )
            ValueRow(
                userContent = true,
                title = stringResource(R.string.voice_service_endpoint),
                value = voiceEndpointLabel(instance),
            )
        }

        VoiceModelGroup(
            header = stringResource(R.string.voice_service_speech_to_text),
            entries = inputModels,
            isInput = true,
            onTest = { probes.openQuickTest("shadow-voice-detail", it) },
        )
        VoiceModelGroup(
            header = stringResource(R.string.voice_service_text_to_speech),
            entries = outputModels,
            isInput = false,
            onTest = { probes.openQuickTest("shadow-voice-detail", it) },
        )

        SettingsGroup(footer = stringResource(R.string.voice_service_shared_credential_note)) {
            SwitchRow(
                title = stringResource(R.string.voice_service_show_in_voice_services),
                checked = !shadowDisabled,
                onCheckedChange = { shown -> providerRepository.setVoiceShadowDisabled(instanceId, !shown) },
            )
        }
    }

    OpenQuickTestSheet("shadow-voice-detail", providerRepository)
}

/** The custom base URL when one is set, else the provider type's name. */
internal fun voiceEndpointLabel(instance: ProviderInstance): String =
    instance.customBaseURL?.takeIf { it.isNotBlank() } ?: instance.providerType.displayName

/** One modality's models; hidden when the provider has none. */
@Composable
private fun VoiceModelGroup(
    header: String,
    entries: List<ModelEntry>,
    isInput: Boolean,
    onTest: (ModelEntry) -> Unit,
) {
    if (entries.isEmpty()) return
    SettingsGroup(header = header) {
        entries.forEach { entry ->
            SettingsItem(
                userContent = true,
                icon = if (isInput) Icons.Outlined.Mic else Icons.AutoMirrored.Outlined.VolumeUp,
                title = entry.model.displayName,
                subtitle = entry.baseModel.id,
                onClick = { onTest(entry) },
            )
        }
    }
}
