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

internal class CalendarAccess(private val context: Context) {
    fun require(writing: Boolean, alsoRead: Boolean): NativeOffloadResult? {
        val permission = if (writing) Manifest.permission.WRITE_CALENDAR else Manifest.permission.READ_CALENDAR
        fun granted() = ContextCompat.checkSelfPermission(context, permission) == PackageManager.PERMISSION_GRANTED
        if (granted()) return null
        val result = runBlocking {
            var answer = Permissions.requestAndroidPermission(
                if (writing && alsoRead) listOf(permission, Manifest.permission.READ_CALENDAR) else listOf(permission)
            )
            if (answer == Permissions.AndroidPermissionResult.DENIED) {
                if (Permissions.pollForPermissionGrant(::granted)) answer = Permissions.AndroidPermissionResult.GRANTED
                else {
                    val strings = LocaleWrap.wrap(context)
                    answer = Permissions.requestSettingsGate(Permissions.SettingsGateRequest(
                        id = permission,
                        title = strings.getString(R.string.offload_gate_calendar_title),
                        message = strings.getString(if (writing) R.string.offload_gate_calendar_write_message else R.string.offload_gate_calendar_read_message),
                        settingsAction = Settings.ACTION_APPLICATION_DETAILS_SETTINGS,
                        requiresPackageUri = true,
                        positiveLabel = strings.getString(R.string.mic_permission_open_settings)
                    ), ::granted)
                }
            }
            answer
        }
        val access = if (writing) "write" else "read"
        return when (result) {
            Permissions.AndroidPermissionResult.GRANTED -> null
            Permissions.AndroidPermissionResult.DENIED -> calendarError("permission_denied", "The user declined the $access permission.", 77)
            Permissions.AndroidPermissionResult.TIMEOUT -> calendarError("timeout", "Timed out waiting for the user to grant the $access permission.", 77)
        }
    }
}
