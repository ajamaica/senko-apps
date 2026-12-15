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

internal class ContactsAccess(private val context: Context) {
    fun require(writing: Boolean): NativeOffloadResult? {
        val permissions = buildList {
            add(Manifest.permission.READ_CONTACTS)
            if (writing) add(Manifest.permission.WRITE_CONTACTS)
        }
        fun missing() = permissions.filter { ContextCompat.checkSelfPermission(context, it) != PackageManager.PERMISSION_GRANTED }
        val needed = missing()
        if (needed.isEmpty()) return null
        val result = runBlocking {
            var answer = Permissions.requestAndroidPermission(permissions)
            if (answer == Permissions.AndroidPermissionResult.DENIED) {
                if (Permissions.pollForPermissionGrant({ missing().isEmpty() })) answer = Permissions.AndroidPermissionResult.GRANTED
                else answer = Permissions.requestSettingsGate(Permissions.SettingsGateRequest(
                    id = if (writing) "CONTACTS_RW" else Manifest.permission.READ_CONTACTS,
                    title = LocaleWrap.wrap(context).getString(R.string.offload_gate_contacts_title),
                    message = LocaleWrap.wrap(context).getString(if (writing) R.string.offload_gate_contacts_write_message else R.string.offload_gate_contacts_read_message),
                    settingsAction = Settings.ACTION_APPLICATION_DETAILS_SETTINGS,
                    requiresPackageUri = true,
                    positiveLabel = LocaleWrap.wrap(context).getString(R.string.mic_permission_open_settings)
                ), { missing().isEmpty() })
            }
            answer
        }
        return when (result) {
            Permissions.AndroidPermissionResult.GRANTED -> null
            Permissions.AndroidPermissionResult.DENIED -> contactsError("permission_denied", "The user declined the contacts permission.", 77)
            Permissions.AndroidPermissionResult.TIMEOUT -> contactsError("timeout", "Timed out waiting for the user to grant the contacts permission.", 77)
        }
    }
}
