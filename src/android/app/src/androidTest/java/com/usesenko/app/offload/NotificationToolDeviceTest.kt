package com.usesenko.app.offload

import android.app.NotificationManager
import android.content.Context
import android.content.pm.PackageManager
import android.graphics.Bitmap
import android.os.ParcelFileDescriptor
import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performClick
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import com.usesenko.app.sandbox.NativeOffloadRequest
import com.usesenko.app.sandbox.NativeOffloadResult
import com.usesenko.app.sandbox.offload.NotificationOffloadHandler
import com.usesenko.app.security.AppLock
import com.usesenko.app.security.DeviceAuth
import com.usesenko.app.ui.chat.ActionConfirmationPrompt
import java.io.File
import java.util.concurrent.Callable
import java.util.concurrent.Executors
import java.util.concurrent.Future
import java.util.concurrent.TimeUnit
import kotlinx.coroutines.runBlocking
import org.json.JSONObject
import org.junit.After
import org.junit.AfterClass
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Assume.assumeTrue
import org.junit.Before
import org.junit.BeforeClass
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith

/** The commands end to end, against a notification owned by another app (the shell). */
@RunWith(AndroidJUnit4::class)
class NotificationToolDeviceTest {
    @get:Rule val compose = createComposeRule()

    private val instrumentation = InstrumentationRegistry.getInstrumentation()
    private val context: Context = instrumentation.targetContext
    private val handler = NotificationOffloadHandler(context)
    private val pool = Executors.newSingleThreadExecutor()
    private val title = "Ana_${System.nanoTime()}"

    /** No shell parses this: arguments split on spaces, and quotes are literal. */
    private fun shell(command: String): String = runShell(command)

    private fun run(vararg argv: String): NativeOffloadResult =
        handler.handle(NativeOffloadRequest(1, listOf("android-notification", *argv), emptyMap(), "/"))

    private fun later(vararg argv: String): Future<NativeOffloadResult> = pool.submit(Callable { run(*argv) })

    private fun key(): String? {
        val all = JSONObject(run("list", "--max", "100").output).getJSONArray("notifications")
        return (0 until all.length()).map(all::getJSONObject).firstOrNull { it.getString("title") == title }?.getString("key")
    }

    private fun awaitKey(): String {
        repeat(50) { key()?.let { return it }; Thread.sleep(100) }
        error("notification never appeared")
    }

    private fun awaitPrompt(): OffloadPermissionManager.ActionConfirmation {
        repeat(100) { OffloadPermissionManager.pendingConfirmation.value?.let { return it }; Thread.sleep(50) }
        error("no prompt")
    }

    private val levels get() = context.getSharedPreferences("offload_permissions", android.content.Context.MODE_PRIVATE)
    private var savedReadLevel: String? = null

    @Before fun setUp() {
        // These run the reading and acting paths: the person has allowed reading notifications.
        savedReadLevel = levels.getString("level_notification", null)
        OffloadPermissionManager.setLevel("notification", OffloadPermissionManager.PermissionLevel.BYPASS)
        shell("cmd notification post -t $title senko_test Soon")
    }

    @Test fun listingWithoutTheReadPermissionReadsNothing() {
        awaitKey()
        OffloadPermissionManager.setLevel("notification", OffloadPermissionManager.PermissionLevel.NOT_ALLOWED)
        val refused = run("list", "--max", "100")
        assertEquals(126, refused.exitCode)
        assertTrue(!refused.output.contains(title))
        OffloadPermissionManager.setLevel("notification", OffloadPermissionManager.PermissionLevel.BYPASS)
    }

    @After fun tearDown() {
        OffloadPermissionManager.pendingConfirmation.value?.let { OffloadPermissionManager.respondToConfirmation(false, it.id) }
        pool.shutdownNow()
        key()?.let(SenkoNotificationListenerService::dismiss)
        levels.edit().apply { if (savedReadLevel == null) remove("level_notification") else putString("level_notification", savedReadLevel) }.commit()
    }

    @Test fun dismissAsksEveryTimeAndCancelDoesNothing() {
        val key = awaitKey()

        val refused = later("dismiss", "--key", key)
        val prompt = awaitPrompt()
        assertEquals(title, prompt.subject)
        OffloadPermissionManager.respondToConfirmation(false, prompt.id)
        assertEquals(77, refused.get(5, TimeUnit.SECONDS).exitCode)
        assertTrue(JSONObject(refused.get().output).getString("error") == "not_confirmed")
        assertEquals(key, key())

        val approved = later("dismiss", "--key", key)
        OffloadPermissionManager.respondToConfirmation(true, awaitPrompt().id)
        assertEquals(0, approved.get(5, TimeUnit.SECONDS).exitCode)
        repeat(50) { if (key() != null) Thread.sleep(100) }
        assertNull(key())
    }

    @Test fun anUpdateWhileThePromptIsOpenVoidsTheApproval() {
        val key = awaitKey()
        val before = SenkoNotificationListenerService.findActive(key)!!.postTime

        val pending = later("dismiss", "--key", key)
        val prompt = awaitPrompt()
        Thread.sleep(10)
        shell("cmd notification post -t $title senko_test Changed")
        repeat(50) { if (SenkoNotificationListenerService.findActive(key)?.postTime == before) Thread.sleep(100) }
        OffloadPermissionManager.respondToConfirmation(true, prompt.id)

        assertEquals("notification_changed", JSONObject(pending.get(5, TimeUnit.SECONDS).output).getString("error"))
        assertEquals(key, key())
    }

    @Test fun promptShowsExactlyWhatWillHappen() {
        val key = awaitKey()
        val pending = later("dismiss", "--key", key)
        val prompt = awaitPrompt()

        compose.setContent { ActionConfirmationPrompt() }
        compose.onNodeWithText(prompt.title).assertIsDisplayed()
        compose.onNodeWithText(title).assertIsDisplayed()
        compose.waitForIdle()
        val shots = File(context.getExternalFilesDir(null), "shots").apply { mkdirs() }
        File(shots, "confirmation.png").outputStream().use {
            instrumentation.uiAutomation.takeScreenshot().compress(Bitmap.CompressFormat.PNG, 100, it)
        }
        compose.onNodeWithTag("confirmation.deny").performClick()
        assertEquals(77, pending.get(5, TimeUnit.SECONDS).exitCode)
        assertEquals(key, key())
    }

    @Test fun approvingNeedsTheOwnerWhileTheAppLockIsOn() {
        DeviceAuth.testResult = true
        runBlocking { AppLock.setEnabled(context, true) }
        try {
            DeviceAuth.testResult = false
            val key = awaitKey()
            val pending = later("dismiss", "--key", key)
            awaitPrompt()

            compose.setContent { ActionConfirmationPrompt() }
            compose.onNodeWithTag("confirmation.allow").performClick()

            assertEquals(77, pending.get(5, TimeUnit.SECONDS).exitCode)
            assertEquals(key, key())
        } finally {
            DeviceAuth.testResult = true
            runBlocking { AppLock.setEnabled(context, false) }
            DeviceAuth.testResult = null
        }
    }

    @Test fun refusesWithoutPromptingWhenThereIsNothingToDo() {
        val key = awaitKey()

        val noReply = run("reply", "--key", key, "--text", "On my way")
        assertEquals("no_reply_action", JSONObject(noReply.output).getString("error"))
        val noAction = run("act", "--key", key, "--action", "0")
        assertEquals("no_such_action", JSONObject(noAction.output).getString("error"))
        val gone = run("dismiss", "--key", "0|nothing|1|null|2000")
        assertEquals("notification_gone", JSONObject(gone.output).getString("error"))
        assertEquals(2, run("reply", "--key", key).exitCode)
        assertEquals(2, run("reply", "--key", key, "--text", "Hi", "--action", "abc").exitCode)
        assertNull(OffloadPermissionManager.pendingConfirmation.value)
    }

    @Test fun neverTouchesSenkosOwnNotifications() {
        // Not granted here: revoking it afterwards would kill this process.
        val permission = android.Manifest.permission.POST_NOTIFICATIONS
        assumeTrue(context.checkSelfPermission(permission) == PackageManager.PERMISSION_GRANTED)
        val own = "Own ${System.nanoTime()}"
        assertEquals(0, run("send", "--title", own).exitCode)
        val all = JSONObject(run("list", "--max", "100").output).getJSONArray("notifications")
        val entry = (0 until all.length()).map(all::getJSONObject).first { it.getString("title") == own }

        assertFalse(entry.has("actions"))
        val refused = run("dismiss", "--key", entry.getString("key"))
        assertEquals("own_notification", JSONObject(refused.output).getString("error"))

        context.getSystemService(NotificationManager::class.java).cancelAll()
    }

    companion object {
        private val targetContext: Context get() = InstrumentationRegistry.getInstrumentation().targetContext
        private val listener get() = "${targetContext.packageName}/com.usesenko.app.offload.SenkoNotificationListenerService"
        private var hadListenerAccess = false

        private fun runShell(command: String): String =
            InstrumentationRegistry.getInstrumentation().uiAutomation.executeShellCommand(command).let { fd ->
                ParcelFileDescriptor.AutoCloseInputStream(fd).bufferedReader().readText()
            }

        private fun ready() = SenkoNotificationListenerService.isEnabled(targetContext) && SenkoNotificationListenerService.isConnected()

        /** Once per class: the setting changes asynchronously, so a per-test reading can be stale. */
        @JvmStatic @BeforeClass fun allowListener() {
            hadListenerAccess = SenkoNotificationListenerService.isEnabled(targetContext)
            runShell("cmd notification allow_listener $listener")
            repeat(50) { if (!ready()) Thread.sleep(100) }
            assertTrue(ready())
        }

        @JvmStatic @AfterClass fun restoreListener() {
            if (hadListenerAccess) return
            runShell("cmd notification disallow_listener $listener")
            repeat(50) { if (SenkoNotificationListenerService.isEnabled(targetContext)) Thread.sleep(100) }
        }
    }
}
