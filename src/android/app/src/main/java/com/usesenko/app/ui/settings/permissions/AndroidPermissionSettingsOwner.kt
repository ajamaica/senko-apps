package com.usesenko.app.ui.settings.permissions

import android.content.Context
import android.content.SharedPreferences
import com.usesenko.app.R
import com.usesenko.app.config.SenkoConfigPermissionStore
import com.usesenko.app.logging.AppLogger
import com.usesenko.app.offload.OffloadPermissionManager
import com.usesenko.app.offload.OffloadPermissionManager.PermissionLevel
import com.usesenko.app.offload.ShizukuManager
import com.usesenko.app.speech.correction.VoiceCorrection
import com.usesenko.app.speech.correction.VoiceCorrectionConsent
import com.usesenko.app.ui.settings.androidSettingsLinks
import kotlinx.coroutines.channels.awaitClose
import kotlinx.coroutines.flow.callbackFlow
import kotlinx.coroutines.flow.conflate

/** [showNote] shows a passing note on the settings page that owns this (voice corrections cleared). */
class AndroidPermissionSettingsOwner(
    private val context: Context,
    private val showNote: (String) -> Unit,
) : PermissionSettingsOwner {
    private val links = androidSettingsLinks(context)
    override fun levels(): Map<String, PermissionLevel> = OffloadPermissionManager.toolRegistry
        .associate { it.toolName to OffloadPermissionManager.getLevel(it.toolName) }
    override val levelChanges = callbackFlow {
        val prefs = context.getSharedPreferences("offload_permissions", Context.MODE_PRIVATE)
        val listener = SharedPreferences.OnSharedPreferenceChangeListener { _, _ -> trySend(levels()) }
        prefs.registerOnSharedPreferenceChangeListener(listener)
        trySend(levels())
        awaitClose { prefs.unregisterOnSharedPreferenceChangeListener(listener) }
    }.conflate()
    override val configEnabled = SenkoConfigPermissionStore.enabled
    override val privileged = ShizukuManager.snapshot
    override fun setLevel(tool: String, level: PermissionLevel) = OffloadPermissionManager.setLevel(tool, level)
    override fun resetLevels() = OffloadPermissionManager.resetAll()
    override fun setConfigEnabled(enabled: Boolean) = SenkoConfigPermissionStore.setEnabled(enabled)
    override fun logReset() = AppLogger.info("PermissionsScreen", "user confirmed Reset All — all tool permissions cleared, senko-config switch reset to default")
    override fun openOffloadAppInfo() = links.offloadAppInfo()
    override fun openDefaultApps() = links.defaultApps()
    override fun correctionEnabled() = VoiceCorrectionConsent.isEnabled(context)
    override fun setCorrectionEnabled(enabled: Boolean) = VoiceCorrectionConsent.setEnabled(context, enabled)
    override fun markCorrectionPrompted() = VoiceCorrectionConsent.setPrompted(context, true)
    override fun clearCorrection() = VoiceCorrection.clearAllData(context)
    override fun showCorrectionCleared() {
        showNote(context.getString(R.string.voice_correction_cleared))
    }
    override fun refreshPrivileged() = ShizukuManager.refresh()
    override fun requestPrivilegedPermission() { ShizukuManager.requestPermission() }
    override fun openPrivilegedManager() = ShizukuManager.openShizukuApp(context)
    override fun openInstallPage(url: String) = ShizukuManager.openInstallPage(context, url)
}

internal val LocalPermissionSettingsOwner = androidx.compose.runtime.staticCompositionLocalOf<PermissionSettingsOwner?> { null }
