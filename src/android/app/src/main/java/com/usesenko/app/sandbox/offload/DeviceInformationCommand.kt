package com.usesenko.app.sandbox.offload

import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.os.BatteryManager
import android.os.Build
import android.os.Environment
import android.os.StatFs
import com.usesenko.app.sandbox.NativeOffloadHandler
import com.usesenko.app.sandbox.NativeOffloadRequest
import com.usesenko.app.sandbox.NativeOffloadResult
import org.json.JSONObject

class DeviceOffloadHandler(private val context: Context) : NativeOffloadHandler {
    companion object {
        private val help = """
            android-device - print JSON facts about this Android device.

            Usage:
              android-device [all|info|battery|storage] [options]

            Subcommands:
              all       One object with the keys device, battery and storage (default when
                        no subcommand is given)
              info      Model, OS version and memory
              battery   Level, charging state and temperature
              storage   Internal storage, plus the size of the app's data and cache

            Options:
              --compact     Print the JSON on one line
              -q, --quiet   If the output is an object with an "error" key, print only its value
              -h, --help    Show this help
        """.trimIndent() + "\n"
    }

    override fun handle(request: NativeOffloadRequest): NativeOffloadResult {
        val args = OffloadArgs(request.argv.drop(1))
        if (args.hasFlag("help", "h")) return NativeOffloadResult(0, help)
        return try {
            val body = when (val command = args.positional.firstOrNull() ?: "all") {
                "info" -> information()
                "battery" -> battery()
                "storage" -> storage()
                "all" -> JSONObject().put("device", information()).put("battery", battery()).put("storage", storage())
                else -> return NativeOffloadResult(2, "android-device: unknown subcommand '$command'\n$help")
            }
            NativeOffloadResult(0, OffloadOutput.formatBody(body.toString(2), args) + "\n")
        } catch (failure: Exception) {
            val error = JSONObject().put("error", "internal").put("message", failure.message ?: "unknown")
            NativeOffloadResult(1, OffloadOutput.formatBody(error.toString(), args) + "\n")
        }
    }

    private fun identity(vararg values: String?): String =
        values.firstOrNull { !it.isNullOrBlank() && it != "unknown" } ?: "unknown"

    private fun information(): JSONObject {
        val runtime = Runtime.getRuntime()
        return JSONObject()
            .put("manufacturer", identity(Build.MANUFACTURER, Build.BRAND))
            .put("model", identity(Build.MODEL, Build.DEVICE, Build.PRODUCT))
            .put("brand", identity(Build.BRAND))
            .put("device", identity(Build.DEVICE))
            .put("product", identity(Build.PRODUCT))
            .put("android_version", identity(Build.VERSION.RELEASE))
            .put("sdk_level", Build.VERSION.SDK_INT)
            .put("security_patch", identity(Build.VERSION.SECURITY_PATCH))
            .put("board", identity(Build.BOARD))
            .put("hardware", identity(Build.HARDWARE))
            .put("supported_abis", Build.SUPPORTED_ABIS?.joinToString(", ") ?: "")
            .put("available_processors", runtime.availableProcessors())
            .put("total_memory_mb", runtime.totalMemory() / 1_048_576)
            .put("free_memory_mb", runtime.freeMemory() / 1_048_576)
            .put("max_memory_mb", runtime.maxMemory() / 1_048_576)
    }

    /** `BatteryManager.BATTERY_PLUGGED_DOCK`, named only from API 33; older systems never report it. */
    private val BATTERY_PLUGGED_DOCK = 8

    private fun battery(): JSONObject {
        val reading = context.registerReceiver(null, IntentFilter(Intent.ACTION_BATTERY_CHANGED))
            ?: return JSONObject().put("error", "Battery info unavailable")
        val level = reading.getIntExtra(BatteryManager.EXTRA_LEVEL, -1)
        val scale = reading.getIntExtra(BatteryManager.EXTRA_SCALE, -1)
        val status = reading.getIntExtra(BatteryManager.EXTRA_STATUS, -1)
        val plugged = reading.getIntExtra(BatteryManager.EXTRA_PLUGGED, -1)
        // Any temperature is a real reading (a cold battery is below zero), so absence has its own mark.
        val temperature = reading.getIntExtra(BatteryManager.EXTRA_TEMPERATURE, Int.MIN_VALUE)
        val health = reading.getIntExtra(BatteryManager.EXTRA_HEALTH, -1)

        val report = JSONObject()
        report.put("level_percent", if (level >= 0 && scale > 0) level.toLong() * 100 / scale else -1L)
        // A full battery is charging only while it is plugged in.
        report.put("charging", status == BatteryManager.BATTERY_STATUS_CHARGING ||
            (status == BatteryManager.BATTERY_STATUS_FULL && plugged > 0))
        report.put("status", when (status) {
            BatteryManager.BATTERY_STATUS_CHARGING -> "charging"
            BatteryManager.BATTERY_STATUS_DISCHARGING -> "discharging"
            BatteryManager.BATTERY_STATUS_NOT_CHARGING -> "not_charging"
            BatteryManager.BATTERY_STATUS_FULL -> "full"
            else -> "unknown"
        })
        report.put("power_source", when (plugged) {
            BatteryManager.BATTERY_PLUGGED_AC -> "ac"
            BatteryManager.BATTERY_PLUGGED_USB -> "usb"
            BatteryManager.BATTERY_PLUGGED_WIRELESS -> "wireless"
            BATTERY_PLUGGED_DOCK -> "dock"
            else -> "none"
        })
        // The platform reports tenths of a degree Celsius.
        if (temperature != Int.MIN_VALUE) report.put("temperature_celsius", temperature / 10.0)
        report.put("health", when (health) {
            BatteryManager.BATTERY_HEALTH_GOOD -> "good"
            BatteryManager.BATTERY_HEALTH_OVERHEAT -> "overheat"
            BatteryManager.BATTERY_HEALTH_DEAD -> "dead"
            BatteryManager.BATTERY_HEALTH_OVER_VOLTAGE -> "over_voltage"
            BatteryManager.BATTERY_HEALTH_COLD -> "cold"
            BatteryManager.BATTERY_HEALTH_UNSPECIFIED_FAILURE -> "failure"
            else -> "unknown"
        })
        return report
    }

    private fun storage(): JSONObject {
        val result = JSONObject()
        try {
            val partition = StatFs(Environment.getDataDirectory().absolutePath)
            val total = partition.totalBytes
            val available = partition.availableBytes
            result.put("internal_total_gb", "%.1f".format(total / 1e9))
                .put("internal_free_gb", "%.1f".format(available / 1e9))
                .put("internal_used_gb", "%.1f".format((total - available) / 1e9))
                .put("note", "Active partition only; Huawei PrivateSpace / Xiaomi Second Space figures reflect the currently unlocked container.")
        } catch (failure: Exception) {
            result.put("error", failure.message ?: "StatFs unavailable")
        }
        return result
            .put("app_data_mb", "%.1f".format(LogicalDirectorySize.bytes(context.filesDir) / 1e6))
            .put("app_cache_mb", "%.1f".format(LogicalDirectorySize.bytes(context.cacheDir) / 1e6))
    }
}
