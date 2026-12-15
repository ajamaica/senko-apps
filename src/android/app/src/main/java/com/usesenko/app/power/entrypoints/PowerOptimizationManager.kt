package com.usesenko.app.power

import android.app.Activity
import android.content.ActivityNotFoundException
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.os.PowerManager
import android.provider.Settings

object PowerOptimizationManager {
    enum class Vendor(val displayName: String) {
        XIAOMI("Xiaomi / Redmi"), HUAWEI("Huawei / Honor"), OPPO("OPPO / OnePlus / Realme"),
        VIVO("Vivo / iQOO"), SAMSUNG("Samsung"), OTHER("Other");

        companion object {
            fun current(): Vendor {
                val maker = Build.MANUFACTURER.lowercase()
                val brand = Build.BRAND.lowercase()
                return when {
                    maker.contains("xiaomi") || maker.contains("redmi") || brand.contains("xiaomi") -> XIAOMI
                    maker.contains("huawei") || maker.contains("honor") || brand.contains("huawei") -> HUAWEI
                    listOf("oppo", "oneplus", "realme").any(maker::contains) -> OPPO
                    maker.contains("vivo") || maker.contains("iqoo") -> VIVO
                    maker.contains("samsung") -> SAMSUNG
                    else -> OTHER
                }
            }
        }
    }

    fun isIgnoringBatteryOptimizations(context: Context): Boolean =
        Build.VERSION.SDK_INT < Build.VERSION_CODES.M ||
            (context.getSystemService(Context.POWER_SERVICE) as PowerManager).isIgnoringBatteryOptimizations(context.packageName)

    fun requestBatteryOptimizationExemption(activity: Activity): Boolean {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.M) return false
        val request = Intent(Settings.ACTION_REQUEST_IGNORE_BATTERY_OPTIMIZATIONS, Uri.parse("package:${activity.packageName}"))
        return launch(activity, request) || launch(activity, Intent(Settings.ACTION_IGNORE_BATTERY_OPTIMIZATION_SETTINGS))
    }

    fun needsOemAutostartGuidance(): Boolean = Vendor.current() != Vendor.OTHER

    fun openOemAutostartSettings(activity: Activity): Boolean {
        val screens = when (Vendor.current()) {
            Vendor.XIAOMI -> listOf(
                "com.miui.securitycenter" to "com.miui.permcenter.autostart.AutoStartManagementActivity",
                "com.miui.securitycenter" to "com.miui.powercenter.PowerSettings")
            Vendor.HUAWEI -> listOf(
                "com.huawei.systemmanager" to "com.huawei.systemmanager.startupmgr.ui.StartupNormalAppListActivity",
                "com.huawei.systemmanager" to "com.huawei.systemmanager.optimize.process.ProtectActivity")
            Vendor.OPPO -> listOf(
                "com.coloros.safecenter" to "com.coloros.safecenter.permission.startup.StartupAppListActivity",
                "com.coloros.safecenter" to "com.coloros.safecenter.startupapp.StartupAppListActivity",
                "com.oppo.safe" to "com.oppo.safe.permission.startup.StartupAppListActivity")
            Vendor.VIVO -> listOf(
                "com.iqoo.secure" to "com.iqoo.secure.ui.phoneoptimize.AddWhiteListActivity",
                "com.vivo.permissionmanager" to "com.vivo.permissionmanager.activity.BgStartUpManagerActivity")
            Vendor.SAMSUNG -> listOf(
                "com.samsung.android.lool" to "com.samsung.android.sm.battery.ui.BatteryActivity",
                "com.samsung.android.lool" to "com.samsung.android.sm.ui.battery.BatteryActivity")
            Vendor.OTHER -> emptyList()
        }
        return screens.any { (pkg, name) ->
            launch(activity, Intent().setComponent(ComponentName(pkg, name)).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
        }
    }

    fun openAppDetailsSettings(activity: Activity): Boolean = launch(activity,
        Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, Uri.parse("package:${activity.packageName}")).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))

    private fun launch(activity: Activity, intent: Intent): Boolean = try {
        activity.startActivity(intent)
        true
    } catch (_: ActivityNotFoundException) {
        false
    } catch (_: SecurityException) {
        false
    }
}
