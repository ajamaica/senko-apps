package com.usesenko.app.ui.settings

import android.app.Activity
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.provider.Settings
import com.usesenko.app.power.PowerOptimizationManager

internal fun androidSettingsLinks(context: Context): SettingsLinks {
    val activity = context as? Activity
    return SettingsLinks(
        launch = { target ->
            val intent = when (target) {
                SettingsLink.AppInfo -> Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS)
                    .setData(Uri.fromParts("package", context.packageName, null))
                SettingsLink.SettingsRoot -> Intent(Settings.ACTION_SETTINGS)
                SettingsLink.Notifications -> Intent(Settings.ACTION_APP_NOTIFICATION_SETTINGS)
                    .putExtra(Settings.EXTRA_APP_PACKAGE, context.packageName)
                SettingsLink.AppOverlay -> Intent(Settings.ACTION_MANAGE_OVERLAY_PERMISSION,
                    Uri.parse("package:" + context.packageName))
                SettingsLink.OverlayList -> Intent(Settings.ACTION_MANAGE_OVERLAY_PERMISSION)
                SettingsLink.DefaultApps -> Intent(Settings.ACTION_MANAGE_DEFAULT_APPS_SETTINGS)
            }.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            context.startActivity(intent)
        },
        activityAppInfo = { if (activity != null) PowerOptimizationManager.openAppDetailsSettings(activity) },
        hasActivity = activity != null,
    )
}
