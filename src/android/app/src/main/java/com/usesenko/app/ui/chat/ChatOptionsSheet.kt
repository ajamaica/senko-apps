package com.usesenko.app.ui.chat

import com.usesenko.app.ui.components.senkoDisclosure
import com.usesenko.app.ui.theme.SenkoIconSize
import com.usesenko.app.ui.components.SenkoReveal
import com.usesenko.app.ui.components.SenkoDisclosureChevron
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.VolumeUp
import androidx.compose.material.icons.filled.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.unit.dp
import com.usesenko.app.R
import com.usesenko.app.SenkoApp
import com.usesenko.app.speech.VoiceOutputState
import com.usesenko.app.ui.chat.voice.VoiceOutputPickerSheet
import com.usesenko.app.ui.components.SenkoCloseButton
import com.usesenko.app.ui.components.SenkoMenuItem

@OptIn(ExperimentalMaterial3Api::class)
@Composable
internal fun ChatOptionsSheet(onDismiss: () -> Unit, content: @Composable ColumnScope.() -> Unit) {
    ModalBottomSheet(
        onDismissRequest = onDismiss,
        sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true),
        containerColor = MaterialTheme.colorScheme.background,
    ) {
        Column(Modifier.fillMaxWidth().verticalScroll(rememberScrollState()).padding(horizontal = 20.dp)) {
            Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                Text(stringResource(R.string.chat_options_title), style = MaterialTheme.typography.titleLarge, modifier = Modifier.weight(1f))
                SenkoCloseButton(onClick = onDismiss, description = stringResource(R.string.done))
            }
            Spacer(Modifier.height(8.dp))
            content()
            Spacer(Modifier.height(24.dp))
        }
    }
}

@Composable
internal fun ChatOptionsSection(title: String, content: @Composable ColumnScope.() -> Unit) {
    var expanded by remember { mutableStateOf(false) }
    Column {
        ListItem(
            headlineContent = { Text(title) },
            trailingContent = { SenkoDisclosureChevron(expanded, size = SenkoIconSize.large) },
            modifier = Modifier.senkoDisclosure(expanded) { expanded = !expanded }
                .clickable(onClickLabel = stringResource(if (expanded) R.string.hide else R.string.show)) { expanded = !expanded },
            colors = ListItemDefaults.colors(containerColor = MaterialTheme.colorScheme.background),
        )
        SenkoReveal(expanded) { Column { content() } }
    }
}

@Composable
internal fun SpokenRepliesToggle() {
    val enabled by VoiceOutputState.isEnabled.collectAsState()
    ListItem(
        headlineContent = { Text(stringResource(R.string.model_groups_voice_output)) },
        leadingContent = { Icon(Icons.AutoMirrored.Filled.VolumeUp, null) },
        trailingContent = {
            Switch(checked = enabled, onCheckedChange = {
                VoiceOutputState.setEnabled(it)
                if (it) VoiceOutputState.setMuted(false)
            })
        },
        colors = ListItemDefaults.colors(containerColor = MaterialTheme.colorScheme.background),
    )
}

/**
 * The spoken-replies controls the top bar's speaker opens: on/off, mute, the voice (automatic on Senko's managed models),
 * the speed and Stop. The voice row closes this sheet and opens the voice picker; [onDismiss] runs when both are gone.
 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
internal fun SpokenRepliesSheet(activeEntryId: String?, onDismiss: () -> Unit) {
    val context = LocalContext.current
    val repository = (context.applicationContext as? SenkoApp)?.providerRepository
    val managed = repository?.config?.collectAsState()?.value?.modelEntries?.any {
        it.id == activeEntryId && it.providerInstanceId == "senko-managed"
    } == true
    val enabled by VoiceOutputState.isEnabled.collectAsState()
    val muted by VoiceOutputState.isMuted.collectAsState()
    val speed by VoiceOutputState.speed.collectAsState()
    val speaking by VoiceOutputState.isSpeaking.collectAsState()
    val synthesizing by VoiceOutputState.isSynthesizing.collectAsState()
    var voicePicker by remember { mutableStateOf(false) }
    if (voicePicker) {
        if (repository != null) VoiceOutputPickerSheet(providerRepository = repository, onDismiss = { voicePicker = false; onDismiss() })
        else onDismiss()
        return
    }
    ModalBottomSheet(onDismissRequest = onDismiss, containerColor = MaterialTheme.colorScheme.background) {
        Column(Modifier.fillMaxWidth().verticalScroll(rememberScrollState()).padding(horizontal = 20.dp)) {
            Text(stringResource(R.string.model_groups_voice_output), style = MaterialTheme.typography.titleLarge)
            SpokenRepliesToggle()
            ListItem(headlineContent = { Text(stringResource(R.string.chat_options_mute)) }, trailingContent = {
                Switch(checked = muted, onCheckedChange = VoiceOutputState::setMuted, enabled = enabled)
            }, colors = ListItemDefaults.colors(containerColor = MaterialTheme.colorScheme.background))
            if (managed) {
                ListItem(headlineContent = { Text(stringResource(R.string.chat_options_senko_voice_automatic)) },
                    leadingContent = { Icon(Icons.Default.RecordVoiceOver, null) },
                    colors = ListItemDefaults.colors(containerColor = MaterialTheme.colorScheme.background))
            } else {
                SenkoMenuItem(
                    stringResource(R.string.home_voice_title),
                    onClick = { voicePicker = true },
                    icon = Icons.Default.RecordVoiceOver,
                )
            }
            SenkoMenuItem(
                stringResource(R.string.chat_options_speed, VoiceOutputState.speedLabel(speed)),
                onClick = VoiceOutputState::nextSpeed,
                icon = Icons.Default.Speed,
            )
            if (speaking || synthesizing) {
                SenkoMenuItem(
                    stringResource(R.string.chat_options_stop_reading),
                    onClick = { VoiceOutputState.activePlayer?.stop() },
                    icon = Icons.Default.Stop,
                )
            }
            Spacer(Modifier.height(24.dp))
        }
    }
}
