package com.usesenko.app.sandbox.offload

import android.Manifest
import android.content.Context
import android.content.pm.PackageManager
import android.os.Build
import android.provider.Settings
import androidx.core.content.ContextCompat
import com.usesenko.app.R
import com.usesenko.app.i18n.LocaleWrap
import com.usesenko.app.offload.OffloadPermissionManager as Permissions
import com.usesenko.app.sandbox.NativeOffloadResult
import kotlinx.coroutines.runBlocking

internal class PhotosAccess(private val context: Context) {
    private fun granted(permission: String) = ContextCompat.checkSelfPermission(context, permission) == PackageManager.PERMISSION_GRANTED
    fun originalLocation() = Build.VERSION.SDK_INT >= 29 && granted(Manifest.permission.ACCESS_MEDIA_LOCATION)

    fun requireMedia(): NativeOffloadResult? {
        val permissions = when {
            Build.VERSION.SDK_INT >= 34 -> listOf(Manifest.permission.READ_MEDIA_IMAGES, Manifest.permission.READ_MEDIA_VISUAL_USER_SELECTED)
            Build.VERSION.SDK_INT >= 33 -> listOf(Manifest.permission.READ_MEDIA_IMAGES)
            else -> listOf(Manifest.permission.READ_EXTERNAL_STORAGE)
        }
        return require(permissions, "photos_media", R.string.offload_gate_photos_title,
            R.string.offload_gate_photos_message, "photos/media", "") { permissions.any(::granted) }
    }

    fun requireLocation(): NativeOffloadResult? {
        if (Build.VERSION.SDK_INT < 29) return null
        return require(listOf(Manifest.permission.ACCESS_MEDIA_LOCATION), "ACCESS_MEDIA_LOCATION",
            R.string.offload_gate_photo_location_title, R.string.offload_gate_photo_location_message,
            "photo-location", " Without it, GPS EXIF is redacted and `near` cannot match any photos.") {
            granted(Manifest.permission.ACCESS_MEDIA_LOCATION)
        }
    }

    private fun require(permissions: List<String>, id: String, title: Int, message: Int, label: String,
                        deniedSuffix: String, check: () -> Boolean): NativeOffloadResult? {
        if (check()) return null
        val result = runBlocking {
            var answer = Permissions.requestAndroidPermission(permissions)
            if (answer == Permissions.AndroidPermissionResult.DENIED) {
                if (Permissions.pollForPermissionGrant(check)) answer = Permissions.AndroidPermissionResult.GRANTED
                else {
                    val strings = LocaleWrap.wrap(context)
                    answer = Permissions.requestSettingsGate(Permissions.SettingsGateRequest(
                        id, strings.getString(title), strings.getString(message), Settings.ACTION_APPLICATION_DETAILS_SETTINGS,
                        requiresPackageUri = true, positiveLabel = strings.getString(R.string.mic_permission_open_settings)
                    ), check)
                }
            }
            answer
        }
        return when (result) {
            Permissions.AndroidPermissionResult.GRANTED -> null
            Permissions.AndroidPermissionResult.DENIED -> photosError("permission_denied", "The user declined the $label permission.$deniedSuffix", 77)
            Permissions.AndroidPermissionResult.TIMEOUT -> photosError("timeout", "Timed out waiting for the user to grant the $label permission.", 77)
        }
    }
}
