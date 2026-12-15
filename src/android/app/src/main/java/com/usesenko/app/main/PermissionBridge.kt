package com.usesenko.app.main

import android.app.AlertDialog
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import androidx.activity.ComponentActivity
import androidx.activity.result.contract.ActivityResultContracts
import androidx.core.app.ActivityCompat
import androidx.core.content.ContextCompat
import androidx.lifecycle.lifecycleScope
import com.usesenko.app.R
import com.usesenko.app.logging.AppLogger
import com.usesenko.app.offload.OffloadPermissionManager
import com.usesenko.app.offload.OffloadPermissionManager.SettingsGateRequest
import kotlinx.coroutines.flow.filterNotNull
import kotlinx.coroutines.launch

private const val TAG = "PermissionBridge"

/**
 * Serves what agent tools ask of [OffloadPermissionManager]: the system permission prompt and
 * the jump to a settings page. Construct it before the Activity starts.
 *
 * Pending requests are state flows on purpose: after a recreation the new Activity receives the
 * request again, because the old Activity's prompt died with it.
 */
internal class PermissionBridge(private val activity: ComponentActivity) {
    private val permissionPrompt = activity.registerForActivityResult(
        ActivityResultContracts.RequestMultiplePermissions(),
    ) { answers ->
        OffloadPermissionManager.respondToAndroidPermission(answers.isNotEmpty() && answers.values.all { it })
    }

    // The manager polls for the outcome, so nothing reads this result.
    private val settingsPage = activity.registerForActivityResult(
        ActivityResultContracts.StartActivityForResult(),
    ) { }

    fun start() {
        activity.lifecycleScope.launch {
            OffloadPermissionManager.pendingAndroidPermission.filterNotNull().collect { ask(it.permissions) }
        }
        activity.lifecycleScope.launch {
            OffloadPermissionManager.pendingSettingsGate.filterNotNull().collect(::showGate)
        }
    }

    private fun ask(permissions: List<String>) {
        if (permissions.any(::isPermanentlyDenied)) {
            OffloadPermissionManager.respondToAndroidPermission(OffloadPermissionManager.AndroidPermissionResult.DENIED)
            return
        }
        permissions.forEach { OffloadPermissionManager.markPermissionAsked(activity, it) }
        permissionPrompt.launch(permissions.toTypedArray())
    }

    private fun isPermanentlyDenied(permission: String): Boolean =
        ContextCompat.checkSelfPermission(activity, permission) != PackageManager.PERMISSION_GRANTED &&
            !ActivityCompat.shouldShowRequestPermissionRationale(activity, permission) &&
            OffloadPermissionManager.hasAskedForPermission(activity, permission)

    private fun showGate(gate: SettingsGateRequest) {
        AlertDialog.Builder(activity)
            .setCancelable(false)
            .setTitle(gate.title)
            .setMessage(gate.message)
            .setPositiveButton(gate.positiveLabel ?: activity.getString(R.string.mic_permission_open_settings)) { dialog, _ ->
                dialog.dismiss()
                openSettings(gate)
                OffloadPermissionManager.respondToSettingsGate(OffloadPermissionManager.SettingsGateDecision.OPEN)
            }
            .setNegativeButton(gate.negativeLabel ?: activity.getString(R.string.mic_permission_cancel)) { dialog, _ ->
                dialog.dismiss()
                OffloadPermissionManager.respondToSettingsGate(OffloadPermissionManager.SettingsGateDecision.CANCEL)
            }
            .show()
    }

    private fun openSettings(gate: SettingsGateRequest) {
        val page = Intent(gate.settingsAction).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        if (gate.requiresPackageUri) page.data = Uri.fromParts("package", activity.packageName, null)
        try {
            settingsPage.launch(page)
        } catch (error: Exception) {
            // The manager's polling times out and reports this as not granted.
            AppLogger.warning(TAG, "cannot open ${gate.settingsAction}: ${error.javaClass.simpleName}")
        }
    }
}
