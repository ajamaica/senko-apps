package com.usesenko.app.data

import android.content.Context
import android.os.Build
import com.usesenko.app.util.EncryptedPrefsFactory
import java.util.UUID

object DeviceIdentity {
    @Volatile private var cachedId: String? = null
    @Synchronized fun deviceId(context: Context): String {
        cachedId?.let { return it }
        val preferences = EncryptedPrefsFactory.safeCreate(context, "senko_device_identity")
        val id = preferences.getString("deviceId", null)
            ?: UUID.randomUUID().toString().also { preferences.edit().putString("deviceId", it).apply() }
        cachedId = id
        return id
    }
    fun deviceName(context: Context): String {
        val manufacturer = Build.MANUFACTURER
        val model = Build.MODEL
        val label = if (model.startsWith(manufacturer, ignoreCase = true)) model else manufacturer.replaceFirstChar { it.uppercase() } + " " + model
        return "$label · ${deviceId(context).takeLast(4).uppercase()}"
    }
    fun osVersion(): String = "Android ${Build.VERSION.RELEASE}"
    fun zoneName(context: Context): String = "device-${deviceId(context)}"
}
