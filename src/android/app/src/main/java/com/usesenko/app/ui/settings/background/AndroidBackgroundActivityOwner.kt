package com.usesenko.app.ui.settings.background

import android.app.Activity
import android.content.Context
import android.os.Build
import android.provider.Settings
import androidx.core.app.NotificationManagerCompat
import com.usesenko.app.SenkoApp
import com.usesenko.app.power.PowerOptimizationManager
import com.usesenko.app.service.DynamicIslandSupport
import com.usesenko.app.ui.settings.androidSettingsLinks

class AndroidBackgroundActivityOwner(private val context: Context) : BackgroundActivityOwner {
    private val activity = context as? Activity
    private val repository = (context.applicationContext as SenkoApp).backgroundSettingsRepository
    private val links = androidSettingsLinks(context)
    override val taskNotificationsEnabled = repository.taskNotificationsEnabled
    override val overlayWanted = repository.backgroundOverlayEnabled
    override val liveUpdatesEnabled = repository.dynamicIslandEnabled
    override val environment = BackgroundEnvironment(
        activity != null, PowerOptimizationManager.needsOemAutostartGuidance(),
        PowerOptimizationManager.Vendor.current().displayName,
    )
    override fun readGrants() = BackgroundGrants(
        ignoringBatteryOptimizations = PowerOptimizationManager.isIgnoringBatteryOptimizations(context),
        canDrawOverlays = Build.VERSION.SDK_INT < Build.VERSION_CODES.M || Settings.canDrawOverlays(context),
        notificationsAllowed = NotificationManagerCompat.from(context).areNotificationsEnabled(),
        liveUpdatesCapable = DynamicIslandSupport.isDynamicIslandCapable(context),
    )
    override fun setTaskNotifications(value: Boolean) = repository.setTaskNotificationsEnabled(value)
    override fun setOverlayWanted(value: Boolean) = repository.setBackgroundOverlayEnabled(value)
    override fun setLiveUpdates(value: Boolean) = repository.setDynamicIslandEnabled(value)
    override fun openAppInfo() { if (activity != null) PowerOptimizationManager.openAppDetailsSettings(activity) }
    override fun requestBatteryExemption() { if (activity != null) PowerOptimizationManager.requestBatteryOptimizationExemption(activity) }
    override fun openOemAutostart() {
        if (activity != null && !PowerOptimizationManager.openOemAutostartSettings(activity)) {
            PowerOptimizationManager.openAppDetailsSettings(activity)
        }
    }
    override fun openNotificationSettings() = links.notifications()
    override fun openOverlaySettings(useActivityFallback: Boolean) = links.overlay(useActivityFallback)
}

internal val LocalBackgroundActivityOwner = androidx.compose.runtime.staticCompositionLocalOf<BackgroundActivityOwner?> { null }
