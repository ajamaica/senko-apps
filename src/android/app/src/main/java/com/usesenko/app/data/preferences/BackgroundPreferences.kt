package com.usesenko.app.data.repository

import android.content.Context
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow

/** Each setter stores its preference before it publishes the value, so a collector reading the preference sees it. */
class BackgroundSettingsRepository(context: Context) {
    private val preferences = context.getSharedPreferences("background_settings", Context.MODE_PRIVATE)
    private val notifications = MutableStateFlow(preferences.getBoolean("taskNotificationsEnabled", true))
    private val overlay = MutableStateFlow(preferences.getBoolean("backgroundOverlayEnabled", false))
    private val island = MutableStateFlow(preferences.getBoolean("dynamicIslandEnabled", false))
    val taskNotificationsEnabled: StateFlow<Boolean> = notifications.asStateFlow()
    val backgroundOverlayEnabled: StateFlow<Boolean> = overlay.asStateFlow()
    val dynamicIslandEnabled: StateFlow<Boolean> = island.asStateFlow()
    fun setTaskNotificationsEnabled(value: Boolean) {
        preferences.edit().putBoolean("taskNotificationsEnabled", value).apply()
        notifications.value = value
    }
    fun setBackgroundOverlayEnabled(value: Boolean) {
        preferences.edit().putBoolean("backgroundOverlayEnabled", value).apply()
        overlay.value = value
    }
    fun setDynamicIslandEnabled(value: Boolean) {
        preferences.edit().putBoolean("dynamicIslandEnabled", value).apply()
        island.value = value
    }
    fun getOverlayX(): Int = preferences.getInt("backgroundOverlayX", -1)
    fun getOverlayY(): Int = preferences.getInt("backgroundOverlayY", -1)
    fun setOverlayPosition(x: Int, y: Int) {
        preferences.edit().putInt("backgroundOverlayX", x).putInt("backgroundOverlayY", y).apply()
    }
}
