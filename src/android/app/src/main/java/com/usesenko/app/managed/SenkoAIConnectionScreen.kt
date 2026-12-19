package com.usesenko.app.managed

import com.usesenko.app.ui.components.SenkoNavigationBar
import androidx.compose.foundation.Image
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.outlined.ArrowBack
import androidx.compose.material.icons.outlined.Key
import androidx.compose.material.icons.outlined.PhoneAndroid
import androidx.compose.material.icons.outlined.Tune
import androidx.compose.material.icons.outlined.VerifiedUser
import androidx.compose.material3.*
import com.usesenko.app.ui.components.SenkoCircleButton
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import com.usesenko.app.ui.chat.ModelPickerSheet
import com.usesenko.app.ui.components.ModelPickerSelection
import com.usesenko.app.data.model.ProviderConfig
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.unit.dp
import com.usesenko.app.R
import com.usesenko.app.SenkoApp
import com.usesenko.app.privacy.AIDataSharingSheet
import com.usesenko.app.ui.settings.kit.NavigationRow
import com.usesenko.app.ui.settings.kit.SettingsGroup
import com.usesenko.app.ui.settings.settingsContentWidth
import com.usesenko.app.ui.theme.SenkoIconSize

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun SenkoAIConnectionScreen(onBack: () -> Unit, onProvidersClick: () -> Unit) {
    val repository = (LocalContext.current.applicationContext as? SenkoApp)?.providerRepositoryOrNull
    var showDefaultModel by remember { mutableStateOf(false) }
    var showDataSharing by rememberSaveable { mutableStateOf(false) }
    if (showDataSharing) AIDataSharingSheet(onDismiss = { showDataSharing = false })
    val config = repository?.config?.collectAsState()?.value ?: ProviderConfig()
    val excludedSlots = setOfNotNull(config.voiceInputGroupId, config.voiceOutputGroupId, config.visionGroupId)
    val selectableGroups = config.modelGroups.filter { ModelPickerSelection.isSelectableChatGroup(it, excludedSlots) }
    val effectiveDefaultGroupId = ModelPickerSelection.effectiveGroupId(config.defaultPrimaryGroupId, config.modelGroups)
    val defaultEntryId = config.modelGroups.firstOrNull { it.id == config.defaultPrimaryGroupId }?.memberEntryIds?.firstOrNull()
    val defaultModelLabel = ModelPickerSelection.defaultDisplayName(
        defaultGroupId = config.defaultPrimaryGroupId,
        groups = config.modelGroups,
        entryName = { id -> config.modelEntries.firstOrNull { it.id == id }?.model?.displayName },
    )
    if (showDefaultModel && repository != null) {
        ModelPickerSheet(
            groups = selectableGroups,
            selectedGroupId = effectiveDefaultGroupId,
            activeEntryId = defaultEntryId,
            defaultPrimaryGroupId = effectiveDefaultGroupId,
            headerNote = stringResource(R.string.model_picker_default_scope_note),
            config = config.copy(modelEntries = config.modelEntries.filter { ModelPickerSelection.isChatCapable(it) }.toMutableList()),
            providerRepository = repository,
            title = stringResource(R.string.default_model),
            onSelectGroup = { groupId ->
                repository.defaultPrimaryGroupId = groupId
                showDefaultModel = false
            },
            onSelectGroupEntry = { _, id ->
                config.modelEntries.firstOrNull { it.id == id }?.let { repository.useAsDefault(it) }
                showDefaultModel = false
            },
            onSelectEntry = { id ->
                config.modelEntries.firstOrNull { it.id == id }?.let { repository.useAsDefault(it) }
                showDefaultModel = false
            },
            onDismiss = { showDefaultModel = false },
        )
    }
    Scaffold(topBar = {
        SenkoNavigationBar(title = { Text(stringResource(R.string.settings_ai_connection)) }, navigationIcon = {
            SenkoCircleButton(Icons.AutoMirrored.Outlined.ArrowBack, stringResource(R.string.back), onBack)
        })
    }) { padding ->
        Column(Modifier.padding(padding).fillMaxSize().verticalScroll(rememberScrollState()),
            horizontalAlignment = Alignment.CenterHorizontally) {
            Column(Modifier.settingsContentWidth().fillMaxWidth().padding(horizontal = 24.dp, vertical = 16.dp),
                verticalArrangement = Arrangement.spacedBy(16.dp)) {
                Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(14.dp)) {
                    Image(painterResource(R.drawable.senko_mark), contentDescription = null, Modifier.size(48.dp))
                    Column {
                        Text("Senko", style = MaterialTheme.typography.headlineMedium)
                        Text(stringResource(R.string.recommended), style = MaterialTheme.typography.labelMedium, color = MaterialTheme.colorScheme.primary)
                    }
                }
                Text(stringResource(R.string.connection_tagline), style = MaterialTheme.typography.headlineSmall)
                ConnectionBenefit(Icons.Outlined.Key, stringResource(R.string.no_keys_servers))
                ConnectionBenefit(Icons.Outlined.PhoneAndroid, stringResource(R.string.phone_tools))
                ConnectionBenefit(Icons.Outlined.VerifiedUser, stringResource(R.string.device_permissions))
            }
            if (repository != null) {
                Box(Modifier.settingsContentWidth()) { ManagedAccountCard(repository, settingsMode = true) }
            }
            SettingsGroup(footer = stringResource(R.string.default_model_footer)) {
                NavigationRow(userContent = true, title = stringResource(R.string.default_model),
                    subtitle = defaultModelLabel ?: stringResource(R.string.choose_model),
                    onClick = { showDefaultModel = true })
            }
            SettingsGroup(header = stringResource(R.string.other_models), footer = stringResource(R.string.other_models_footer)) {
                NavigationRow(icon = Icons.Outlined.Tune, title = stringResource(R.string.custom_providers),
                    subtitle = stringResource(R.string.custom_providers_subtitle), onClick = onProvidersClick)
            }
            SettingsGroup {
                NavigationRow(title = stringResource(R.string.ai_data_title), onClick = { showDataSharing = true })
            }
            Spacer(Modifier.height(24.dp))
        }
    }
}

@Composable
private fun ConnectionBenefit(icon: ImageVector, title: String) {
    Row(horizontalArrangement = Arrangement.spacedBy(12.dp), verticalAlignment = Alignment.CenterVertically) {
        Icon(icon, contentDescription = null, modifier = Modifier.size(SenkoIconSize.control), tint = MaterialTheme.colorScheme.onSurfaceVariant)
        Text(title, style = MaterialTheme.typography.bodyMedium)
    }
}
