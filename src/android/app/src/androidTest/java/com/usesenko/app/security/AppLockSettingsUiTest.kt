package com.usesenko.app.security

import android.graphics.Bitmap
import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.assertIsNotSelected
import androidx.compose.ui.test.assertIsSelected
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performClick
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import com.usesenko.app.R
import com.usesenko.app.ui.settings.AppLockSettingsScreen
import com.usesenko.app.ui.theme.SenkoTheme
import java.io.File
import kotlinx.coroutines.runBlocking
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith

@RunWith(AndroidJUnit4::class)
class AppLockSettingsUiTest {
    @get:Rule val compose = createComposeRule()

    private val instrumentation = InstrumentationRegistry.getInstrumentation()
    private val context = instrumentation.targetContext
    private val lockSenko get() = compose.onNodeWithText(context.getString(R.string.app_lock_lock_senko))

    @After fun turnOff() {
        DeviceAuth.testResult = true
        runBlocking { AppLock.setEnabled(context, false) }
        AppLock.setIdleSeconds(context, AppLockState.LOCK_ON_EXIT)
        DeviceAuth.testResult = null
    }

    @Test fun aFailedProofLeavesTheSwitchOff() {
        DeviceAuth.testResult = false
        compose.setContent { SenkoTheme { AppLockSettingsScreen(onBack = {}) } }

        lockSenko.performClick()
        compose.waitForIdle()
        assertFalse(AppLock.isEnabled(context))
    }

    @Test fun turningItOnOffersTheTimeoutsAndSavesTheChoice() {
        DeviceAuth.testResult = true
        compose.setContent { SenkoTheme { AppLockSettingsScreen(onBack = {}) } }

        lockSenko.performClick()
        compose.waitUntil(5_000) { AppLock.enabled.value }
        assertTrue(AppLock.isEnabled(context))

        val onExit = compose.onNodeWithText(context.getString(R.string.app_lock_on_exit))
        val minute = compose.onNodeWithText(context.getString(R.string.app_lock_1_minute))
        onExit.assertIsDisplayed().assertIsSelected()
        minute.assertIsNotSelected().performClick()
        minute.assertIsSelected()
        assertEquals(60, AppLock.idleSeconds(context))

        compose.waitForIdle()
        val shots = File(context.getExternalFilesDir(null), "shots").apply { mkdirs() }
        File(shots, "app_lock_settings.png").outputStream().use {
            instrumentation.uiAutomation.takeScreenshot().compress(Bitmap.CompressFormat.PNG, 100, it)
        }
    }
}
