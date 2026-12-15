package com.usesenko.app.sandbox.offload

import android.Manifest
import android.content.Context
import android.content.pm.PackageManager
import android.provider.Settings
import androidx.core.content.ContextCompat
import com.usesenko.app.R
import com.usesenko.app.i18n.LocaleWrap
import com.usesenko.app.offload.OffloadPermissionManager as Permissions
import com.usesenko.app.sandbox.NativeOffloadResult
import kotlinx.coroutines.runBlocking

internal class LocationAccess(private val context: Context) {
    fun fine() = granted(Manifest.permission.ACCESS_FINE_LOCATION)
    private fun granted(permission: String) = ContextCompat.checkSelfPermission(context, permission) == PackageManager.PERMISSION_GRANTED
    private fun any() = fine() || granted(Manifest.permission.ACCESS_COARSE_LOCATION)
    fun require(): NativeOffloadResult? {
        if (any()) return null
        val answer = runBlocking {
            var result = Permissions.requestAndroidPermission(listOf(Manifest.permission.ACCESS_FINE_LOCATION, Manifest.permission.ACCESS_COARSE_LOCATION))
            if (result == Permissions.AndroidPermissionResult.DENIED) {
                if (Permissions.pollForPermissionGrant(::any)) result = Permissions.AndroidPermissionResult.GRANTED
                else {
                    val strings = LocaleWrap.wrap(context)
                    result = Permissions.requestSettingsGate(Permissions.SettingsGateRequest(
                        id = Manifest.permission.ACCESS_FINE_LOCATION,
                        title = strings.getString(R.string.offload_gate_location_title),
                        message = strings.getString(R.string.offload_gate_location_message),
                        settingsAction = Settings.ACTION_APPLICATION_DETAILS_SETTINGS,
                        requiresPackageUri = true,
                        positiveLabel = strings.getString(R.string.mic_permission_open_settings)
                    ), ::any)
                }
            }
            result
        }
        return when (answer) {
            Permissions.AndroidPermissionResult.GRANTED -> null
            Permissions.AndroidPermissionResult.DENIED -> locationError("permission_denied", "The user declined the location permission.", 77)
            Permissions.AndroidPermissionResult.TIMEOUT -> locationError("timeout", "Timed out waiting for the user to grant location permission.", 77)
        }
    }
}
