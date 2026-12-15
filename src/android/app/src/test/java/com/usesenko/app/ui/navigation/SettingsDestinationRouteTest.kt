package com.usesenko.app.ui.navigation

import com.usesenko.app.ui.settings.SettingsDestination
import org.junit.Assert.assertEquals
import org.junit.Test

class SettingsDestinationRouteTest {
    @Test
    fun everyDestinationKeepsItsOriginalRoute() {
        val expected = mapOf(
            SettingsDestination.Providers to Routes.PROVIDER_LIST,
            SettingsDestination.ModelGroups to Routes.MODEL_GROUPS,
            SettingsDestination.Storage to Routes.STORAGE,
            SettingsDestination.Backup to Routes.BACKUP,
            SettingsDestination.EnvironmentVariables to Routes.ENV_VARS,
            SettingsDestination.Integrations to Routes.INTEGRATIONS,
            SettingsDestination.BuildMachines to Routes.BUILD_MACHINES,
            SettingsDestination.Skills to Routes.SKILLS,
            SettingsDestination.Memory to Routes.MEMORY,
            SettingsDestination.Mcp to Routes.MCP,
            SettingsDestination.Soul to Routes.SOUL,
            SettingsDestination.Permissions to Routes.PERMISSIONS,
            SettingsDestination.AppLock to Routes.APP_LOCK,
            SettingsDestination.Usage to Routes.USAGE_STATS,
            SettingsDestination.PublishedApps to Routes.PUBLISHED_APPS,
            SettingsDestination.ScheduledTasks to Routes.SCHEDULED_TASKS,
            SettingsDestination.Appearance to Routes.APPEARANCE,
            SettingsDestination.ChatPreferences to Routes.CHAT_PREFERENCES,
            SettingsDestination.Background to Routes.BACKGROUND,
            SettingsDestination.Logs to Routes.LOGS,
            SettingsDestination.About to Routes.ABOUT,
            SettingsDestination.MountedFolders to Routes.MOUNTED_FOLDERS,
            SettingsDestination.SharedFolders to Routes.SHARED_FOLDERS,
        )

        assertEquals(expected.keys, SettingsDestination.entries.toSet())
        for ((destination, route) in expected) {
            assertEquals(route, destination.appRoute())
        }
    }
}
