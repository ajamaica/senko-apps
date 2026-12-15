package com.usesenko.app.ui.chat.voice

import androidx.compose.ui.res.vectorResource
import com.usesenko.app.ui.components.SenkoActionSize
import com.usesenko.app.ui.components.SenkoActionKind
import com.usesenko.app.ui.components.SenkoActionButton
import androidx.annotation.StringRes
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.selection.toggleable
import androidx.compose.ui.semantics.Role
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.outlined.ArrowBack
import androidx.compose.material.icons.outlined.Check
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Modifier
import androidx.compose.ui.Alignment
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.unit.dp
import com.usesenko.app.speech.SpeechRecognitionManager
import com.usesenko.app.ui.theme.ChatColors
import com.usesenko.app.R
import com.usesenko.app.data.model.ProviderConfig
import com.usesenko.app.data.repository.ProviderRepository
import com.usesenko.app.ui.components.PickerModalityFilter
import com.usesenko.app.ui.components.UnifiedModelPickerSheet

/** What separates the input model picker from the output one. */
private class VoicePickerDirection(
    @StringRes val title: Int,
    val modality: PickerModalityFilter,
    val groupId: (ProviderConfig) -> String?,
    val groupName: ProviderRepository.() -> String?,
    val selectedId: ProviderRepository.() -> String?,
    val select: ProviderRepository.(String?) -> Unit,
)

private val VoiceInputDirection = VoicePickerDirection(
    title = R.string.model_groups_voice_input,
    modality = PickerModalityFilter.AUDIO_INPUT,
    groupId = { it.voiceInputGroupId },
    groupName = { voiceInputGroupName() },
    selectedId = { voiceInputOverrideEntryId },
    select = { voiceInputOverrideEntryId = it },
)

private val VoiceOutputDirection = VoicePickerDirection(
    title = R.string.tts_capsule_picker_title,
    modality = PickerModalityFilter.AUDIO_OUTPUT,
    groupId = { it.voiceOutputGroupId },
    groupName = { voiceOutputGroupName() },
    selectedId = { voiceOutputOverrideEntryId },
    select = { voiceOutputOverrideEntryId = it },
)

@Composable
private fun VoiceModelPicker(
    providerRepository: ProviderRepository,
    direction: VoicePickerDirection,
    onDismiss: () -> Unit,
) {
    val config by providerRepository.config.collectAsState()
    val groupId = direction.groupId(config)
    UnifiedModelPickerSheet(
        providerRepository = providerRepository,
        title = stringResource(direction.title),
        modalityFilter = direction.modality,
        boundGroup = config.modelGroups.firstOrNull { it.id == groupId },
        boundGroupName = direction.groupName(providerRepository),
        selectedId = direction.selectedId(providerRepository),
        onSelect = { direction.select(providerRepository, it) },
        onDismiss = onDismiss,
    )
}

@Composable
private fun SheetHeaderAction(icon: ImageVector, label: String, onClick: () -> Unit) {
    SenkoActionButton(label, icon, onClick, kind = SenkoActionKind.Secondary, size = SenkoActionSize.Compact)
}

/** Voice preferences first; the full recognition-engine picker remains under Advanced. */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun VoiceInputPickerSheet(
    providerRepository: ProviderRepository,
    conversational: Boolean,
    onConversationChange: (Boolean) -> Unit,
    onDismiss: () -> Unit,
    onCorrectTranscript: (() -> Unit)? = null,
) {
    var advanced by remember { mutableStateOf(false) }
    var languages by remember { mutableStateOf(false) }
    val locale by SpeechRecognitionManager.locale.collectAsState()
    val supported by SpeechRecognitionManager.supportedLocales.collectAsState()
    if (!advanced) {
        ModalBottomSheet(onDismissRequest = onDismiss, containerColor = ChatColors.inputBg,
            sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true)) {
            Column(Modifier.fillMaxWidth().verticalScroll(rememberScrollState())
                .padding(horizontal = 24.dp).padding(bottom = 28.dp),
                verticalArrangement = Arrangement.spacedBy(16.dp)) {
                Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                    Text(stringResource(if (languages) R.string.voice_panel_language else R.string.voice_panel_settings),
                        style = MaterialTheme.typography.headlineSmall, modifier = Modifier.weight(1f))
                    if (languages) SheetHeaderAction(Icons.AutoMirrored.Outlined.ArrowBack, stringResource(R.string.common_back)) { languages = false }
                    else SheetHeaderAction(Icons.Outlined.Check, stringResource(R.string.voice_input_picker_done), onDismiss)
                }
                if (languages) {
                    (supported + locale).distinctBy { it.toLanguageTag() }.forEach { option ->
                        Row(Modifier.fillMaxWidth().heightIn(min = 56.dp).selectable(
                            selected = option.toLanguageTag() == locale.toLanguageTag(), role = Role.RadioButton,
                            onClick = {
                                SpeechRecognitionManager.selectLocale(option)
                                languages = false
                            }), verticalAlignment = Alignment.CenterVertically) {
                            RadioButton(selected = option.toLanguageTag() == locale.toLanguageTag(), onClick = null)
                            Text(option.getDisplayName(java.util.Locale.getDefault()), Modifier.padding(start = 12.dp))
                        }
                    }
                } else {
                    // One toggle for touch and TalkBack, so the state is announced with the label.
                    Row(Modifier.fillMaxWidth().toggleable(value = conversational, role = Role.Switch, onValueChange = onConversationChange),
                        verticalAlignment = Alignment.CenterVertically) {
                        Column(Modifier.weight(1f).padding(end = 16.dp)) {
                            Text(stringResource(R.string.voice_settings_conversation_mode), style = MaterialTheme.typography.titleMedium)
                            Text(stringResource(R.string.voice_settings_conversation_mode_desc),
                                style = MaterialTheme.typography.bodyMedium, color = ChatColors.secondaryText)
                        }
                        Switch(checked = conversational, onCheckedChange = null)
                    }
                    Text(stringResource(R.string.voice_settings_conversation_mode_off_hint),
                        style = MaterialTheme.typography.bodySmall, color = ChatColors.secondaryText)
                    HorizontalDivider()
                    Column(Modifier.fillMaxWidth().heightIn(min = 48.dp).clickable(role = Role.Button) { languages = true }.padding(vertical = 12.dp)) {
                        Text(stringResource(R.string.voice_panel_language), style = MaterialTheme.typography.titleMedium)
                        Text(locale.getDisplayName(java.util.Locale.getDefault()), color = ChatColors.secondaryText)
                    }
                    onCorrectTranscript?.let { correct ->
                        SenkoActionButton(stringResource(R.string.voice_settings_improve_transcript),
                            ImageVector.vectorResource(R.drawable.senko_mark), correct, kind = SenkoActionKind.Secondary, emberIcon = true)
                    }
                    Text(stringResource(R.string.settings_advanced), style = MaterialTheme.typography.labelLarge, color = ChatColors.secondaryText)
                    Column(Modifier.fillMaxWidth().heightIn(min = 48.dp).clickable(role = Role.Button) { advanced = true }.padding(vertical = 12.dp)) {
                        Text(stringResource(R.string.model_groups_voice_input), style = MaterialTheme.typography.titleMedium)
                        Text(stringResource(R.string.voice_settings_speech_recognition_desc), style = MaterialTheme.typography.bodyMedium,
                            color = ChatColors.secondaryText)
                    }
                }
            }
        }
        return
    }
    VoiceModelPicker(providerRepository, VoiceInputDirection, onDismiss = { advanced = false })
}

@Composable
fun VoiceOutputPickerSheet(providerRepository: ProviderRepository, onDismiss: () -> Unit) {
    VoiceModelPicker(providerRepository, VoiceOutputDirection, onDismiss)
}
