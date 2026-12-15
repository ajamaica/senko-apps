package com.usesenko.app.ui.settings.background

import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.combine
import kotlinx.coroutines.flow.collect
import kotlinx.coroutines.flow.update

data class BackgroundGrants(
    val ignoringBatteryOptimizations: Boolean,
    val canDrawOverlays: Boolean,
    val notificationsAllowed: Boolean,
    val liveUpdatesCapable: Boolean,
)
data class BackgroundEnvironment(val hasActivity: Boolean, val needsOemGuidance: Boolean, val vendorName: String)
interface BackgroundActivityOwner {
    val taskNotificationsEnabled: StateFlow<Boolean>
    val overlayWanted: StateFlow<Boolean>
    val liveUpdatesEnabled: StateFlow<Boolean>
    val environment: BackgroundEnvironment
    fun readGrants(): BackgroundGrants
    fun setTaskNotifications(value: Boolean)
    fun setOverlayWanted(value: Boolean)
    fun setLiveUpdates(value: Boolean)
    fun openAppInfo()
    fun requestBatteryExemption()
    fun openOemAutostart()
    fun openNotificationSettings()
    fun openOverlaySettings(useActivityFallback: Boolean)
}
data class BackgroundActivityState(
    val taskNotificationsEnabled: Boolean,
    val overlayWanted: Boolean,
    val liveUpdatesEnabled: Boolean,
    val grants: BackgroundGrants,
) {
    val needsOverlayGrant get() = overlayWanted && !grants.canDrawOverlays
}
class BackgroundActivitySettingsModel(private val owner: BackgroundActivityOwner) {
    val environment = owner.environment
    private val mutable = MutableStateFlow(BackgroundActivityState(
        owner.taskNotificationsEnabled.value, owner.overlayWanted.value,
        owner.liveUpdatesEnabled.value, owner.readGrants(),
    ))
    val state = mutable.asStateFlow()
    suspend fun observe() {
        combine(owner.taskNotificationsEnabled, owner.overlayWanted, owner.liveUpdatesEnabled) { task, overlay, live ->
            Triple(task, overlay, live)
        }.collect { (task, overlay, live) ->
            mutable.update { it.copy(taskNotificationsEnabled = task, overlayWanted = overlay, liveUpdatesEnabled = live) }
        }
    }
    fun onResume() { mutable.update { it.copy(grants = owner.readGrants()) } }
    fun battery() {
        if (!environment.hasActivity) return
        if (state.value.grants.ignoringBatteryOptimizations) owner.openAppInfo() else owner.requestBatteryExemption()
    }
    fun oemAutostart() { if (environment.hasActivity) owner.openOemAutostart() }
    fun setTaskNotifications(value: Boolean) = owner.setTaskNotifications(value)
    fun notifications() = owner.openNotificationSettings()
    fun setOverlayWanted(value: Boolean) {
        if (value && !state.value.grants.canDrawOverlays) owner.openOverlaySettings(useActivityFallback = false)
        owner.setOverlayWanted(value)
    }
    fun overlayGrant() = owner.openOverlaySettings(useActivityFallback = true)
    fun setLiveUpdates(value: Boolean) = owner.setLiveUpdates(value)
}
