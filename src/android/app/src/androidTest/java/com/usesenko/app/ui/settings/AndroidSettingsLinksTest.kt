package com.usesenko.app.ui.settings

import android.content.Context
import android.content.ContextWrapper
import android.content.Intent
import android.provider.Settings
import androidx.test.core.app.ApplicationProvider
import androidx.test.ext.junit.runners.AndroidJUnit4
import org.junit.Assert.*
import org.junit.Test
import org.junit.runner.RunWith

/** Captures real adapter intents without launching Settings or changing OS grants. */
@RunWith(AndroidJUnit4::class)
class AndroidSettingsLinksTest {
    private class RecordingContext : ContextWrapper(ApplicationProvider.getApplicationContext<Context>()) {
        val intents = mutableListOf<Intent>()
        var failNext = false
        override fun startActivity(intent: Intent) {
            intents += intent
            if (failNext) {
                failNext = false
                throw IllegalStateException("Controlled unavailable settings activity")
            }
        }
    }

    @Test fun adapterPublishesPlatformActionsPackageAndNewTask() {
        val context = RecordingContext()
        val links = androidSettingsLinks(context)
        links.offloadAppInfo()
        links.notifications()
        links.overlay(useActivityFallback = true)
        val (info, notifications, overlay) = context.intents
        assertEquals(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, info.action)
        assertEquals("package:${context.packageName}", info.dataString)
        assertEquals(Settings.ACTION_APP_NOTIFICATION_SETTINGS, notifications.action)
        assertEquals(context.packageName, notifications.getStringExtra(Settings.EXTRA_APP_PACKAGE))
        assertNull(notifications.data)
        assertEquals(Settings.ACTION_MANAGE_OVERLAY_PERMISSION, overlay.action)
        assertEquals("package:${context.packageName}", overlay.dataString)
        context.intents.forEach { assertEquals(Intent.FLAG_ACTIVITY_NEW_TASK, it.flags) }
    }

    @Test fun adapterFallsBackToRootAndOverlayListWithoutActivity() {
        val context = RecordingContext()
        val links = androidSettingsLinks(context)
        context.failNext = true
        links.offloadAppInfo()
        assertEquals(listOf(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, Settings.ACTION_SETTINGS), context.intents.map { it.action })
        assertNull(context.intents.last().data)
        context.intents.clear()
        context.failNext = true
        links.overlay(useActivityFallback = true)
        assertEquals(2, context.intents.size)
        assertEquals(Settings.ACTION_MANAGE_OVERLAY_PERMISSION, context.intents.last().action)
        assertNull(context.intents.last().data)
        context.intents.forEach { assertEquals(Intent.FLAG_ACTIVITY_NEW_TASK, it.flags) }
        context.intents.clear()
        context.failNext = true
        links.notifications()
        assertEquals(1, context.intents.size)
        assertEquals(Settings.ACTION_APP_NOTIFICATION_SETTINGS, context.intents.single().action)
    }
}
