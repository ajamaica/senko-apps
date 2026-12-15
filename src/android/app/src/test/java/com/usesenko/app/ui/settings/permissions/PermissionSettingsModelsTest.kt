package com.usesenko.app.ui.settings.permissions

import com.usesenko.app.offload.OffloadPermissionManager.PermissionLevel
import com.usesenko.app.offload.ShizukuManager
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.launch
import kotlinx.coroutines.test.runCurrent
import kotlinx.coroutines.test.runTest
import org.junit.Assert.*
import org.junit.Test

private class Owner : PermissionSettingsOwner {
    val events = mutableListOf<String>()
    override val levelChanges = MutableStateFlow(mapOf("calendar" to PermissionLevel.BYPASS))
    override val configEnabled = MutableStateFlow(false)
    override val privileged = MutableStateFlow(ShizukuManager.Snapshot(ShizukuManager.State.NOT_INSTALLED))
    var correction = false
    override fun levels() = levelChanges.value
    override fun setLevel(tool: String, level: PermissionLevel) { events += "level:$tool:$level"; levelChanges.value += tool to level }
    override fun resetLevels() { events += "reset"; levelChanges.value = mapOf("calendar" to PermissionLevel.BYPASS) }
    override fun setConfigEnabled(enabled: Boolean) { events += "config:$enabled"; configEnabled.value = enabled }
    override fun logReset() { events += "log" }
    override fun openOffloadAppInfo() { events += "offload-info" }
    override fun openDefaultApps() { events += "default_apps" }
    override fun correctionEnabled() = correction
    override fun setCorrectionEnabled(enabled: Boolean) { events += "voice:$enabled"; correction = enabled }
    override fun markCorrectionPrompted() { events += "prompted" }
    override fun clearCorrection() { events += "clear-dispatched" }
    override fun showCorrectionCleared() { events += "toast" }
    override fun refreshPrivileged() { events += "refresh" }
    override fun requestPrivilegedPermission() { events += "authorize" }
    override fun openPrivilegedManager() { events += "manager" }
    override fun openInstallPage(url: String) { events += "install:$url" }
}

@OptIn(ExperimentalCoroutinesApi::class)
class PermissionSettingsModelsTest {
    @Test fun selectionResetCancelAndExternalPublication() = runTest {
        val owner = Owner()
        val model = ToolPermissionsSettingsModel(owner)
        backgroundScope.launch { model.observe() }
        runCurrent()
        model.choose("calendar"); model.dismissChoice()
        assertTrue(owner.events.isEmpty())
        model.choose("calendar"); model.select("calendar", PermissionLevel.NOT_ALLOWED)
        assertNull(model.state.value.choosingTool)
        assertEquals(PermissionLevel.NOT_ALLOWED, model.state.value.levels["calendar"])
        model.choose("calendar")
        owner.levelChanges.value = mapOf("calendar" to PermissionLevel.ASK_ONCE)
        runCurrent()
        assertEquals(PermissionLevel.ASK_ONCE, model.state.value.levels["calendar"])
        assertEquals("calendar", model.state.value.choosingTool)
        model.showReset(); model.dismissReset()
        assertEquals(1, owner.events.size)
        model.showReset(); model.reset(); runCurrent()
        assertEquals(listOf("reset", "config:true", "log"), owner.events.takeLast(3))
        assertFalse(model.state.value.confirmingReset)
        assertTrue(model.state.value.configEnabled)
        assertEquals(PermissionLevel.BYPASS, model.state.value.levels["calendar"])
    }
    @Test fun voiceAndClearOrderingDoNotInventAsyncCompletion() = runTest {
        val owner = Owner()
        val model = SystemPermissionsSettingsModel(owner)
        model.setCorrectionEnabled(true); model.setCorrectionEnabled(false)
        assertEquals(listOf("voice:true", "prompted", "voice:false", "prompted"), owner.events.takeLast(4))
        owner.correction = true
        assertFalse(model.state.value.correctionEnabled)
        model.showClear(); model.dismissClear(); assertFalse(owner.events.contains("clear-dispatched"))
        model.showClear(); model.clearCorrection()
        assertFalse(model.state.value.confirmingClear)
        assertEquals(listOf("clear-dispatched", "toast"), owner.events.takeLast(2))
    }
    @Test fun privilegedCallbacksProjectAllStatesAndSuiWithoutRegisteringListeners() = runTest {
        val owner = Owner()
        val model = PrivilegedBackendSettingsModel(owner)
        backgroundScope.launch { model.observe() }; runCurrent()
        assertEquals(listOf("refresh"), owner.events)
        for (state in ShizukuManager.State.entries) for (sui in listOf(false, true)) {
            owner.privileged.value = ShizukuManager.Snapshot(state, 13, 0, sui)
            runCurrent()
            val view = model.state.value
            assertEquals(state == ShizukuManager.State.NOT_INSTALLED, view.showInstallLinks)
            assertEquals(state == ShizukuManager.State.NOT_RUNNING, view.showRecheck)
            assertEquals(state == ShizukuManager.State.NEED_PERMISSION, view.showAuthorize)
            assertEquals(state == ShizukuManager.State.READY, view.showCapabilities)
            assertEquals(state == ShizukuManager.State.NOT_RUNNING || (!sui && state in setOf(ShizukuManager.State.READY, ShizukuManager.State.NEED_PERMISSION)), view.showManager)
        }
        model.refresh(); model.authorize(); model.openManager(); model.install("provider-url")
        assertEquals(listOf("refresh", "authorize", "manager", "install:provider-url"), owner.events.takeLast(4))
    }
}
