package com.usesenko.app.ui.settings

import android.content.Intent
import androidx.activity.compose.BackHandler
import androidx.compose.ui.platform.LocalContext
import com.usesenko.app.BuildConfig
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.Backup
import androidx.compose.material.icons.outlined.BarChart
import androidx.compose.material.icons.outlined.BatteryFull
import androidx.compose.material.icons.outlined.ChatBubbleOutline
import androidx.compose.material.icons.outlined.Dashboard
import androidx.compose.material.icons.outlined.Description
import androidx.compose.material.icons.outlined.Dns
import androidx.compose.material.icons.outlined.Extension
import androidx.compose.material.icons.outlined.Folder
import androidx.compose.material.icons.outlined.FolderShared
import androidx.compose.material.icons.outlined.Fingerprint
import androidx.compose.material.icons.outlined.FrontHand
import androidx.compose.material.icons.outlined.Hub
import androidx.compose.material.icons.outlined.Info
import androidx.compose.material.icons.outlined.Inventory2
import androidx.compose.material.icons.outlined.Lock
import androidx.compose.material.icons.outlined.Palette
import androidx.compose.material.icons.outlined.Public
import androidx.compose.material.icons.outlined.Schedule
import androidx.compose.material.icons.outlined.PersonOutline
import androidx.compose.material.icons.outlined.Psychology
import androidx.compose.material.icons.outlined.Settings
import androidx.compose.material.icons.outlined.Terminal
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.saveable.listSaver
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import com.usesenko.app.R
import com.usesenko.app.ui.settings.kit.NavigationRow
import com.usesenko.app.ui.settings.kit.SettingsGroup
import com.usesenko.app.ui.settings.kit.SettingsPage

@Composable
fun SettingsScreen(
    onBack: () -> Unit,
    onNavigate: (SettingsDestination) -> Unit,
    /** Senko Code's rows (Build machines); with it off, Settings is what it always was. */
    codeEnabled: Boolean = com.usesenko.app.code.core.CodeFeature.isEnabled,
) {
    var navigation by rememberSaveable(
        stateSaver = listSaver<SettingsNavigationState, Boolean>(
            save = { it.savedFields() },
            restore = { SettingsNavigationState.restore(it) },
        ),
    ) { mutableStateOf(SettingsNavigationState()) }
    if (navigation.page == SettingsRootPage.Access) {
        BackHandler { navigation = navigation.back() ?: navigation }
        com.usesenko.app.managed.SenkoAIConnectionScreen(
            onBack = { navigation = navigation.back() ?: navigation }, onProvidersClick = { onNavigate(SettingsDestination.Providers) },
        )
        return
    }
    BackHandler(navigation.page == SettingsRootPage.Advanced) { navigation = navigation.back() ?: navigation }
    if (navigation.page == SettingsRootPage.Advanced) {
        AdvancedSettings(
            onBack = { navigation = navigation.back() ?: navigation },
            onModelGroupsClick = { onNavigate(SettingsDestination.ModelGroups) },
            onSkillsClick = { onNavigate(SettingsDestination.Skills) },
            onSoulClick = { onNavigate(SettingsDestination.Soul) },
            onMemoryClick = { onNavigate(SettingsDestination.Memory) },
            onMcpClick = { onNavigate(SettingsDestination.Mcp) },
            onEnvVarsClick = { onNavigate(SettingsDestination.EnvironmentVariables) },
            onRootfsClick = { onNavigate(SettingsDestination.Storage) },
            onSharedFoldersClick = { onNavigate(SettingsDestination.SharedFolders) },
            onMountedFoldersClick = { onNavigate(SettingsDestination.MountedFolders) },
            onLogsClick = { onNavigate(SettingsDestination.Logs) },
        )
        return
    }
    SettingsPage(title = stringResource(R.string.settings_title), onBack = onBack,
        navigationIcon = { com.usesenko.app.ui.components.SenkoCloseButton(onClick = onBack) }) {
        com.usesenko.app.managed.SenkoSettingsPlanCard()
        SettingsGroup(header = stringResource(R.string.settings_your_senko)) {
            NavigationRow(
                icon = Icons.Outlined.Lock,
                title = stringResource(R.string.settings_ai_connection),
                subtitle = stringResource(R.string.settings_ai_connection_subtitle),
                onClick = { navigation = navigation.showAccess() },
            )
            NavigationRow(
                icon = Icons.Outlined.Extension,
                title = stringResource(R.string.settings_integrations),
                subtitle = stringResource(R.string.settings_integrations_subtitle),
                onClick = { onNavigate(SettingsDestination.Integrations) },
            )
            if (codeEnabled) {
                NavigationRow(
                    icon = Icons.Outlined.Dns,
                    title = stringResource(R.string.code_machines_title),
                    subtitle = stringResource(R.string.code_machines_subtitle),
                    onClick = { onNavigate(SettingsDestination.BuildMachines) },
                    modifier = androidx.compose.ui.Modifier.testTag("settings.buildMachines"),
                )
            }
            NavigationRow(icon = Icons.Outlined.Palette, title = stringResource(R.string.settings_appearance), onClick = { onNavigate(SettingsDestination.Appearance) })
            NavigationRow(icon = Icons.Outlined.ChatBubbleOutline, title = stringResource(R.string.appearance_chat_preferences), onClick = { onNavigate(SettingsDestination.ChatPreferences) })
            NavigationRow(icon = Icons.Outlined.Schedule, title = stringResource(R.string.scheduled_tasks_title), onClick = { onNavigate(SettingsDestination.ScheduledTasks) })
            NavigationRow(icon = Icons.Outlined.BarChart, title = stringResource(R.string.usage_title), onClick = { onNavigate(SettingsDestination.Usage) })
            NavigationRow(icon = Icons.Outlined.Public, title = stringResource(R.string.published_apps_title), onClick = { onNavigate(SettingsDestination.PublishedApps) })
        }
        SettingsGroup(header = stringResource(R.string.settings_on_device)) {
            NavigationRow(icon = Icons.Outlined.FrontHand, title = stringResource(R.string.settings_permissions), onClick = { onNavigate(SettingsDestination.Permissions) })
            if (com.usesenko.app.security.DeviceAuth.isAvailable(androidx.compose.ui.platform.LocalContext.current)) {
                NavigationRow(icon = Icons.Outlined.Fingerprint, title = stringResource(R.string.settings_app_lock), onClick = { onNavigate(SettingsDestination.AppLock) })
            }
            NavigationRow(
                icon = Icons.Outlined.BatteryFull,
                title = stringResource(R.string.settings_background_activity),
                subtitle = stringResource(R.string.settings_background_activity_subtitle),
                onClick = { onNavigate(SettingsDestination.Background) },
            )
            NavigationRow(icon = Icons.Outlined.Backup, title = stringResource(R.string.settings_backup_and_restore), onClick = { onNavigate(SettingsDestination.Backup) })
        }
        SettingsGroup(header = stringResource(R.string.settings_more)) {
            NavigationRow(
                icon = Icons.Outlined.Settings,
                title = stringResource(R.string.settings_advanced),
                subtitle = stringResource(R.string.settings_advanced_subtitle),
                onClick = { navigation = navigation.showAdvanced() },
            )
            if (BuildConfig.DEBUG) {
                // Debug builds only; the activity lives in the debug source set, so it is started by class name.
                val context = LocalContext.current
                NavigationRow(
                    icon = Icons.Outlined.Palette, title = "Style",
                    onClick = { context.startActivity(Intent().setClassName(context, "com.usesenko.app.ui.style.StyleGalleryActivity")) },
                )
            }
            NavigationRow(icon = Icons.Outlined.Info, title = stringResource(R.string.settings_about_senko), onClick = { onNavigate(SettingsDestination.About) })
        }
    }
}

/** Advanced settings: assistant behaviour, files and storage, diagnostics. */
@Composable
private fun AdvancedSettings(
    onBack: () -> Unit,
    onModelGroupsClick: () -> Unit,
    onSkillsClick: () -> Unit,
    onSoulClick: () -> Unit,
    onMemoryClick: () -> Unit,
    onMcpClick: () -> Unit,
    onEnvVarsClick: () -> Unit,
    onRootfsClick: () -> Unit,
    onSharedFoldersClick: () -> Unit,
    onMountedFoldersClick: () -> Unit,
    onLogsClick: () -> Unit,
) {
    SettingsPage(title = stringResource(R.string.settings_advanced_title), onBack = onBack) {
        SettingsGroup(header = stringResource(R.string.settings_assistant_behavior)) {
            NavigationRow(
                title = stringResource(R.string.settings_model_groups),
                subtitle = stringResource(R.string.settings_model_groups_subtitle),
                icon = Icons.Outlined.Dashboard,
                onClick = onModelGroupsClick,
            )
            NavigationRow(
                title = stringResource(R.string.settings_skills),
                subtitle = stringResource(R.string.settings_skills_subtitle),
                icon = Icons.Outlined.Extension,
                onClick = onSkillsClick,
            )
            NavigationRow(
                title = stringResource(R.string.settings_assistant_identity),
                subtitle = stringResource(R.string.settings_soul_subtitle),
                icon = Icons.Outlined.PersonOutline,
                onClick = onSoulClick,
            )
            NavigationRow(
                title = stringResource(R.string.settings_memory),
                subtitle = stringResource(R.string.settings_memory_subtitle),
                icon = Icons.Outlined.Psychology,
                onClick = onMemoryClick,
            )
            NavigationRow(
                title = stringResource(R.string.settings_connected_services),
                subtitle = stringResource(R.string.settings_mcp_subtitle),
                icon = Icons.Outlined.Hub,
                onClick = onMcpClick,
            )
            NavigationRow(
                title = stringResource(R.string.settings_env_vars),
                subtitle = stringResource(R.string.settings_env_vars_subtitle),
                icon = Icons.Outlined.Terminal,
                onClick = onEnvVarsClick,
            )
        }
        SettingsGroup(header = stringResource(R.string.settings_files_storage)) {
            NavigationRow(
                title = stringResource(R.string.settings_section_storage),
                subtitle = stringResource(R.string.settings_storage_subtitle),
                icon = Icons.Outlined.Inventory2,
                onClick = onRootfsClick,
            )
            NavigationRow(
                title = stringResource(R.string.settings_shared_folders),
                subtitle = stringResource(R.string.settings_shared_folders_subtitle),
                icon = Icons.Outlined.Folder,
                onClick = onSharedFoldersClick,
            )
            NavigationRow(
                title = stringResource(R.string.settings_mount_external_folders),
                subtitle = stringResource(R.string.settings_mount_external_folders_subtitle),
                icon = Icons.Outlined.FolderShared,
                onClick = onMountedFoldersClick,
            )
        }
        SettingsGroup(header = stringResource(R.string.settings_diagnostics)) {
            NavigationRow(
                title = stringResource(R.string.settings_section_logs),
                subtitle = stringResource(R.string.settings_logs_subtitle),
                icon = Icons.Outlined.Description,
                onClick = onLogsClick,
            )
        }
    }
}
