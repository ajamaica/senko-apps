package com.usesenko.app.ui.navigation

import com.usesenko.app.ui.settings.SettingsDestination

internal fun SettingsDestination.appRoute(): String = when (this) {
    SettingsDestination.Providers -> Routes.PROVIDER_LIST
    SettingsDestination.ModelGroups -> Routes.MODEL_GROUPS
    SettingsDestination.Storage -> Routes.STORAGE
    SettingsDestination.Backup -> Routes.BACKUP
    SettingsDestination.EnvironmentVariables -> Routes.ENV_VARS
    SettingsDestination.Integrations -> Routes.INTEGRATIONS
    SettingsDestination.BuildMachines -> Routes.BUILD_MACHINES
    SettingsDestination.Skills -> Routes.SKILLS
    SettingsDestination.Memory -> Routes.MEMORY
    SettingsDestination.Mcp -> Routes.MCP
    SettingsDestination.Soul -> Routes.SOUL
    SettingsDestination.Permissions -> Routes.PERMISSIONS
    SettingsDestination.AppLock -> Routes.APP_LOCK
    SettingsDestination.Usage -> Routes.USAGE_STATS
    SettingsDestination.PublishedApps -> Routes.PUBLISHED_APPS
    SettingsDestination.ScheduledTasks -> Routes.SCHEDULED_TASKS
    SettingsDestination.Appearance -> Routes.APPEARANCE
    SettingsDestination.ChatPreferences -> Routes.CHAT_PREFERENCES
    SettingsDestination.Background -> Routes.BACKGROUND
    SettingsDestination.Logs -> Routes.LOGS
    SettingsDestination.About -> Routes.ABOUT
    SettingsDestination.MountedFolders -> Routes.MOUNTED_FOLDERS
    SettingsDestination.SharedFolders -> Routes.SHARED_FOLDERS
}
