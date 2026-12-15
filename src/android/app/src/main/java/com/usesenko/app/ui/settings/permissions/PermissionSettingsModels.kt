package com.usesenko.app.ui.settings.permissions

import com.usesenko.app.offload.OffloadPermissionManager.PermissionLevel
import com.usesenko.app.offload.ShizukuManager
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.collect
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.launch

interface PermissionSettingsOwner {
    fun levels(): Map<String, PermissionLevel>
    val levelChanges: Flow<Map<String, PermissionLevel>>
    val configEnabled: StateFlow<Boolean>
    val privileged: StateFlow<ShizukuManager.Snapshot>
    fun setLevel(tool: String, level: PermissionLevel)
    fun resetLevels()
    fun setConfigEnabled(enabled: Boolean)
    fun logReset()
    fun openOffloadAppInfo()
    fun openDefaultApps()
    fun correctionEnabled(): Boolean
    fun setCorrectionEnabled(enabled: Boolean)
    fun markCorrectionPrompted()
    fun clearCorrection()
    fun showCorrectionCleared()
    fun refreshPrivileged()
    fun requestPrivilegedPermission()
    fun openPrivilegedManager()
    fun openInstallPage(url: String)
}

data class ToolPermissionsState(
    val levels: Map<String, PermissionLevel>,
    val configEnabled: Boolean,
    val privileged: ShizukuManager.Snapshot,
    val choosingTool: String? = null,
    val confirmingReset: Boolean = false,
)

class ToolPermissionsSettingsModel(private val owner: PermissionSettingsOwner) {
    private val mutable = MutableStateFlow(ToolPermissionsState(
        owner.levels(), owner.configEnabled.value, owner.privileged.value,
    ))
    val state = mutable.asStateFlow()

    suspend fun observe() = coroutineScope {
        launch { owner.levelChanges.collect { levels -> mutable.update { it.copy(levels = levels) } } }
        launch { owner.configEnabled.collect { enabled -> mutable.update { it.copy(configEnabled = enabled) } } }
        launch { owner.privileged.collect { snapshot -> mutable.update { it.copy(privileged = snapshot) } } }
    }

    fun choose(tool: String) { mutable.update { it.copy(choosingTool = tool) } }
    fun dismissChoice() { mutable.update { it.copy(choosingTool = null) } }
    fun select(tool: String, level: PermissionLevel) {
        owner.setLevel(tool, level)
        mutable.update { it.copy(levels = it.levels + (tool to level), choosingTool = null) }
    }
    fun setConfigEnabled(value: Boolean) = owner.setConfigEnabled(value)
    fun showReset() { mutable.update { it.copy(confirmingReset = true) } }
    fun dismissReset() { mutable.update { it.copy(confirmingReset = false) } }
    fun reset() {
        owner.resetLevels()
        owner.setConfigEnabled(true)
        owner.logReset()
        dismissReset()
    }
    fun openAppInfo() = owner.openOffloadAppInfo()
    fun openDefaultApps() = owner.openDefaultApps()
}

data class SystemPermissionsState(
    val correctionEnabled: Boolean,
    val confirmingClear: Boolean = false,
)

class SystemPermissionsSettingsModel(private val owner: PermissionSettingsOwner) {
    private val mutable = MutableStateFlow(SystemPermissionsState(owner.correctionEnabled()))
    val state = mutable.asStateFlow()
    fun setCorrectionEnabled(value: Boolean) {
        mutable.update { it.copy(correctionEnabled = value) }
        owner.setCorrectionEnabled(value)
        owner.markCorrectionPrompted()
    }
    fun showClear() { mutable.update { it.copy(confirmingClear = true) } }
    fun dismissClear() { mutable.update { it.copy(confirmingClear = false) } }
    fun clearCorrection() {
        dismissClear()
        owner.clearCorrection()
        owner.showCorrectionCleared()
    }
}

data class PrivilegedBackendSettingsState(val snapshot: ShizukuManager.Snapshot) {
    val showInstallLinks get() = snapshot.state == ShizukuManager.State.NOT_INSTALLED
    val showRecheck get() = snapshot.state == ShizukuManager.State.NOT_RUNNING
    val showAuthorize get() = snapshot.state == ShizukuManager.State.NEED_PERMISSION
    val showCapabilities get() = snapshot.state == ShizukuManager.State.READY
    val showManager get() = snapshot.state == ShizukuManager.State.NOT_RUNNING ||
        (!snapshot.isSui && snapshot.state in setOf(ShizukuManager.State.NEED_PERMISSION, ShizukuManager.State.READY))
}

class PrivilegedBackendSettingsModel(private val owner: PermissionSettingsOwner) {
    private val mutable = MutableStateFlow(PrivilegedBackendSettingsState(owner.privileged.value))
    val state = mutable.asStateFlow()
    suspend fun observe() {
        owner.refreshPrivileged()
        owner.privileged.collect { mutable.value = PrivilegedBackendSettingsState(it) }
    }
    fun refresh() = owner.refreshPrivileged()
    fun authorize() = owner.requestPrivilegedPermission()
    fun openManager() = owner.openPrivilegedManager()
    fun install(url: String) = owner.openInstallPage(url)
}
