package com.usesenko.app.ui.settings

enum class SettingsRootPage { Basic, Advanced, Access }

enum class SettingsDestination {
    Providers,
    ModelGroups,
    Storage,
    Backup,
    EnvironmentVariables,
    Integrations,
    /** Settings › Build machines (Senko Code): shown only while CodeFeature.isEnabled. */
    BuildMachines,
    Skills,
    Memory,
    Mcp,
    Soul,
    Permissions,
    AppLock,
    Usage,
    PublishedApps,
    ScheduledTasks,
    Appearance,
    ChatPreferences,
    Background,
    Logs,
    About,
    MountedFolders,
    SharedFolders,
}

data class SettingsNavigationState(
    val advanced: Boolean = false,
    val accessDetails: Boolean = false,
) {
    val page: SettingsRootPage
        get() = when {
            accessDetails -> SettingsRootPage.Access
            advanced -> SettingsRootPage.Advanced
            else -> SettingsRootPage.Basic
        }

    fun showAdvanced() = copy(advanced = true)

    fun showAccess() = copy(accessDetails = true)

    fun back(): SettingsNavigationState? = when {
        accessDetails -> copy(accessDetails = false)
        advanced -> copy(advanced = false)
        else -> null
    }

    fun savedFields(): List<Boolean> = listOf(advanced, accessDetails)

    companion object {
        fun restore(fields: List<Boolean>) = SettingsNavigationState(fields[0], fields[1])
    }
}
