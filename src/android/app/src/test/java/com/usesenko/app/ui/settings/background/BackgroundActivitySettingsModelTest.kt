package com.usesenko.app.ui.settings.background

import com.usesenko.app.ui.settings.SettingsLink
import com.usesenko.app.ui.settings.SettingsLinks
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.launch
import kotlinx.coroutines.test.runCurrent
import kotlinx.coroutines.test.runTest
import org.junit.Assert.*
import org.junit.Test

private class BackgroundOwner(hasActivity: Boolean = true) : BackgroundActivityOwner {
    val events = mutableListOf<String>()
    override val taskNotificationsEnabled = MutableStateFlow(true)
    override val overlayWanted = MutableStateFlow(false)
    override val liveUpdatesEnabled = MutableStateFlow(true)
    override val environment = BackgroundEnvironment(hasActivity, false, "Other")
    var grants = BackgroundGrants(false, false, false, false)
    override fun readGrants() = grants
    override fun setTaskNotifications(value: Boolean) { events += "task:$value"; taskNotificationsEnabled.value = value }
    override fun setOverlayWanted(value: Boolean) { events += "overlay:$value"; overlayWanted.value = value }
    override fun setLiveUpdates(value: Boolean) { events += "live:$value"; liveUpdatesEnabled.value = value }
    override fun openAppInfo() { events += "info" }
    override fun requestBatteryExemption() { events += "battery" }
    override fun openOemAutostart() { events += "oem" }
    override fun openNotificationSettings() { events += "notifications" }
    override fun openOverlaySettings(useActivityFallback: Boolean) { events += "grant:$useActivityFallback" }
}

@OptIn(ExperimentalCoroutinesApi::class)
class BackgroundActivitySettingsModelTest {
    @Test fun intentPublicationAndGrantRefreshAreIndependent() = runTest {
        val owner = BackgroundOwner()
        val model = BackgroundActivitySettingsModel(owner)
        backgroundScope.launch { model.observe() }; runCurrent()
        assertTrue(model.state.value.liveUpdatesEnabled)
        assertFalse(model.state.value.grants.liveUpdatesCapable)
        model.setOverlayWanted(true); runCurrent()
        assertEquals(listOf("grant:false", "overlay:true"), owner.events)
        assertTrue(model.state.value.needsOverlayGrant)
        model.overlayGrant(); assertEquals("grant:true", owner.events.last())
        owner.grants = BackgroundGrants(true, true, true, true)
        assertTrue(model.state.value.needsOverlayGrant)
        model.onResume(); assertFalse(model.state.value.needsOverlayGrant)
        assertTrue(model.state.value.overlayWanted)
        assertTrue(model.state.value.liveUpdatesEnabled)
        model.setOverlayWanted(false); runCurrent(); assertEquals("overlay:false", owner.events.last())
        model.setTaskNotifications(false); model.setLiveUpdates(false); runCurrent()
        assertFalse(model.state.value.taskNotificationsEnabled)
        assertFalse(model.state.value.liveUpdatesEnabled)
    }
    @Test fun batteryUsesCurrentGrantAndMissingActivityIsNoOp() {
        val owner = BackgroundOwner()
        val model = BackgroundActivitySettingsModel(owner)
        model.battery(); assertEquals(listOf("battery"), owner.events)
        owner.grants = owner.grants.copy(ignoringBatteryOptimizations = true)
        model.onResume(); model.battery(); assertEquals("info", owner.events.last())
        val missing = BackgroundOwner(false)
        val missingModel = BackgroundActivitySettingsModel(missing)
        missingModel.battery(); missingModel.oemAutostart(); assertTrue(missing.events.isEmpty())
    }
    @Test fun fallbackFamiliesPreservePrimarySecondaryAndExceptionBoundaries() {
        val events = mutableListOf<String>()
        val links = SettingsLinks({ events += it.name; throw IllegalStateException("missing") }, { events += "activity-info" }, true)
        links.offloadAppInfo(); assertEquals(listOf("AppInfo", "SettingsRoot"), events)
        events.clear(); links.notifications(); assertEquals(listOf("Notifications", "activity-info"), events)
        events.clear(); links.overlay(false); assertEquals(listOf("AppOverlay", "OverlayList"), events)
        events.clear(); links.overlay(true); assertEquals(listOf("AppOverlay", "activity-info"), events)
        val noActivity = SettingsLinks({ events += it.name; throw IllegalStateException("missing") }, { fail("no activity") }, false)
        events.clear(); noActivity.notifications(); assertEquals(listOf("Notifications"), events)
        events.clear(); noActivity.overlay(true); assertEquals(listOf("AppOverlay", "OverlayList"), events)
        var propagated = false
        val fatal = SettingsLinks({ throw AssertionError("fatal") }, {}, true)
        try { fatal.notifications() } catch (_: AssertionError) { propagated = true }
        assertTrue(propagated)
        fatal.offloadAppInfo(); fatal.overlay(false)
        val successes = mutableListOf<SettingsLink>()
        val succeeds = SettingsLinks({ successes += it }, { fail("no fallback on success") }, true)
        succeeds.offloadAppInfo(); succeeds.notifications(); succeeds.overlay(true)
        assertEquals(listOf(SettingsLink.AppInfo, SettingsLink.Notifications, SettingsLink.AppOverlay), successes)
    }
}
