package com.usesenko.app.ui.settings

enum class SettingsLink { AppInfo, SettingsRoot, Notifications, AppOverlay, OverlayList, DefaultApps }

class SettingsLinks(
    private val launch: (SettingsLink) -> Unit,
    private val activityAppInfo: () -> Unit,
    private val hasActivity: Boolean,
) {
    fun offloadAppInfo() {
        try { launch(SettingsLink.AppInfo) }
        catch (_: Throwable) {
            try { launch(SettingsLink.SettingsRoot) } catch (_: Throwable) { }
        }
    }
    fun defaultApps() {
        try { launch(SettingsLink.DefaultApps) }
        catch (_: Throwable) {
            try { launch(SettingsLink.SettingsRoot) } catch (_: Throwable) { }
        }
    }
    fun notifications() {
        try { launch(SettingsLink.Notifications) }
        catch (_: Exception) { if (hasActivity) activityAppInfo() }
    }
    fun overlay(useActivityFallback: Boolean) {
        try { launch(SettingsLink.AppOverlay) }
        catch (_: Throwable) {
            if (useActivityFallback && hasActivity) activityAppInfo()
            else { try { launch(SettingsLink.OverlayList) } catch (_: Throwable) { } }
        }
    }
}
