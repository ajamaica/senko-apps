package com.usesenko.app.security

import android.app.Activity
import android.content.Context
import android.content.Intent
import android.os.Build
import android.provider.DocumentsContract
import android.view.WindowManager
import androidx.activity.ComponentActivity
import androidx.test.core.app.ActivityScenario
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import androidx.test.runner.lifecycle.ActivityLifecycleMonitorRegistry
import androidx.test.runner.lifecycle.Stage
import com.usesenko.app.deeplink.DeepLinkCoordinator
import kotlinx.coroutines.runBlocking
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Assume.assumeTrue
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith

@RunWith(AndroidJUnit4::class)
class AppLockDeviceTest {
    private val instrumentation = InstrumentationRegistry.getInstrumentation()
    private val context: Context = instrumentation.targetContext

    private fun resumed(): Activity? {
        var top: Activity? = null
        instrumentation.runOnMainSync {
            top = ActivityLifecycleMonitorRegistry.getInstance().getActivitiesInStage(Stage.RESUMED).firstOrNull()
        }
        return top
    }

    private fun awaitTop(type: Class<*>) {
        repeat(100) {
            if (type.isInstance(resumed())) return
            Thread.sleep(50)
        }
        error("expected ${type.simpleName} on top, got ${resumed()}")
    }

    private fun roots(): Int = context.contentResolver.query(
        DocumentsContract.buildRootsUri("${context.packageName}.documents"), null, null, null, null,
    )!!.use { it.count }

    private fun setEnabled(value: Boolean) = runBlocking { AppLock.setEnabled(context, value) }

    @Before fun allowAuthentication() {
        DeviceAuth.testResult = true
    }

    @After fun turnOff() {
        DeviceAuth.testResult = true
        instrumentation.runOnMainSync { runBlocking { AppLock.setEnabled(context, false) } }
        DeepLinkCoordinator.consumePendingChatAction()
        DeviceAuth.testResult = null
    }

    @Test fun aFailedProofLeavesTheLockOff() {
        DeviceAuth.testResult = false
        instrumentation.runOnMainSync { assertFalse(runBlocking { AppLock.setEnabled(context, true) }) }
        assertFalse(AppLock.isEnabled(context))
    }

    @Test fun theLockCoversSenkoUntilUnlocked() {
        instrumentation.runOnMainSync { setEnabled(true) }
        DeviceAuth.testResult = false
        instrumentation.runOnMainSync { AppLock.lockForTesting() }

        ActivityScenario.launch(ComponentActivity::class.java).use {
            awaitTop(AppLockActivity::class.java)
            assertTrue(AppLock.locked.value)

            DeviceAuth.testResult = true
            instrumentation.runOnMainSync { AppLock.noteUnlock() }
            awaitTop(ComponentActivity::class.java)
            assertFalse(AppLock.locked.value)
        }
    }

    @Test fun backNeverRevealsTheAppBehindTheLock() {
        instrumentation.runOnMainSync { setEnabled(true) }
        DeviceAuth.testResult = false
        instrumentation.runOnMainSync { AppLock.lockForTesting() }

        ActivityScenario.launch(ComponentActivity::class.java).use {
            awaitTop(AppLockActivity::class.java)
            val lock = resumed() as ComponentActivity
            instrumentation.runOnMainSync { lock.onBackPressedDispatcher.onBackPressed() }
            Thread.sleep(500)
            assertFalse(resumed() is ComponentActivity && resumed() !is AppLockActivity)
            assertTrue(AppLock.locked.value)
        }
    }

    @Test fun aRelaunchThatClearsTheTaskCannotRemoveTheLock() {
        instrumentation.runOnMainSync { setEnabled(true) }
        DeviceAuth.testResult = false
        instrumentation.runOnMainSync { AppLock.lockForTesting() }

        ActivityScenario.launch(ComponentActivity::class.java).use {
            awaitTop(AppLockActivity::class.java)
            context.startActivity(
                Intent(context, ComponentActivity::class.java)
                    .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TASK),
            )
            Thread.sleep(1_000)
            awaitTop(AppLockActivity::class.java)
            assertTrue(AppLock.locked.value)

            DeviceAuth.testResult = true
            instrumentation.runOnMainSync { AppLock.noteUnlock() }
            awaitTop(ComponentActivity::class.java)
        }
    }

    @Test fun theAppSwitcherNeverGetsAPictureBeforeAndroid13() {
        assumeTrue(Build.VERSION.SDK_INT < Build.VERSION_CODES.TIRAMISU)
        instrumentation.runOnMainSync { setEnabled(true) }
        ActivityScenario.launch(ComponentActivity::class.java).use { scenario ->
            scenario.onActivity { activity ->
                assertTrue(activity.window.attributes.flags and WindowManager.LayoutParams.FLAG_SECURE != 0)
            }
        }
    }

    @Test fun voiceWaitsForUnlock() {
        instrumentation.runOnMainSync { setEnabled(true) }
        instrumentation.runOnMainSync { AppLock.lockForTesting() }
        DeepLinkCoordinator.consumePendingChatAction()

        instrumentation.runOnMainSync { DeepLinkCoordinator.setPendingChatAction(DeepLinkCoordinator.ChatAction.START_VOICE, "draft") }
        assertNull(DeepLinkCoordinator.pendingChatAction.value)

        instrumentation.runOnMainSync { AppLock.noteUnlock() }
        assertEquals(
            DeepLinkCoordinator.PendingChatAction(DeepLinkCoordinator.ChatAction.START_VOICE, "draft"),
            DeepLinkCoordinator.pendingChatAction.value,
        )
    }

    @Test fun filesHideWhileLocked() {
        assertEquals(1, roots())
        instrumentation.runOnMainSync { setEnabled(true) }
        instrumentation.runOnMainSync { AppLock.lockForTesting() }
        assertEquals(0, roots())
        instrumentation.runOnMainSync { AppLock.noteUnlock() }
        assertEquals(1, roots())
    }
}
