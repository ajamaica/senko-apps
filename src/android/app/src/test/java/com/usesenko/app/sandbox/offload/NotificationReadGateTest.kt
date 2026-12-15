package com.usesenko.app.sandbox.offload

import android.content.Context
import android.content.ContextWrapper
import android.content.SharedPreferences
import com.usesenko.app.offload.OffloadPermissionManager
import com.usesenko.app.sandbox.NativeOffloadRequest
import java.lang.reflect.Proxy
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test

/** Reading other apps' notifications goes through the Notifications permission row; posting Senko's own does not. */
class NotificationReadGateTest {
    private val prefsField = OffloadPermissionManager::class.java.getDeclaredField("prefs").apply { isAccessible = true }
    private var savedPrefs: Any? = null
    private val stored = mutableMapOf<String, String>()
    private val prefs = Proxy.newProxyInstance(javaClass.classLoader, arrayOf(SharedPreferences::class.java)) { _, method, args ->
        if (method.name == "getString") stored[args[0] as String] ?: args[1] else null
    } as SharedPreferences
    private val context = object : ContextWrapper(null) {
        override fun getApplicationContext(): Context = this
        override fun getSharedPreferences(name: String?, mode: Int): SharedPreferences = prefs
    }

    @Before fun store() { savedPrefs = prefsField.get(OffloadPermissionManager); prefsField.set(OffloadPermissionManager, prefs) }
    @After fun restore() { prefsField.set(OffloadPermissionManager, savedPrefs) }

    private fun run(vararg args: String) =
        NotificationOffloadHandler(context).handle(NativeOffloadRequest(1, listOf("android-notification") + args, emptyMap(), "/", "chat-a"))

    @Test fun listingIsRefusedWithoutReadingWhenNotAllowed() {
        stored["level_notification"] = "NOT_ALLOWED"
        for (form in listOf(arrayOf("list"), arrayOf(), arrayOf("list", "--max", "5"))) {
            val result = run(*form)
            assertEquals(form.joinToString(), 126, result.exitCode)
            assertTrue(result.output.contains("permission_denied"))
        }
    }

    @Test fun keyedFormsAreRefusedBeforeAnyLookup() {
        // The same answer whether or not the key names a notification: nothing tells which apps have some up.
        stored["level_notification"] = "NOT_ALLOWED"
        for (form in listOf(arrayOf("dismiss", "--key", "0|com.example|1|null|10001"), arrayOf("act", "--key", "k", "--action", "0"),
            arrayOf("reply", "--key", "k", "--text", "hi"))) {
            val result = run(*form)
            assertEquals(form.first(), 126, result.exitCode)
            assertTrue(result.output.contains("permission_denied"))
        }
        assertNotNull(OffloadGate.backgroundRefusal("android-notification", listOf("android-notification", "dismiss", "--key", "k")))
    }

    @Test fun postingIsNotGatedByIt() {
        stored["level_notification"] = "NOT_ALLOWED"
        assertNotEquals(126, run("send").exitCode) // a usage error: --title is missing
        assertNotEquals(126, run("--help").exitCode)
    }

    @Test fun aBackgroundCheckCannotReadThemWithoutAllow() {
        assertNotNull(OffloadGate.backgroundRefusal("android-notification", listOf("android-notification", "list")))
        assertNotNull(OffloadGate.backgroundRefusal("android-notification", listOf("android-notification")))
        assertNull(OffloadGate.backgroundRefusal("android-notification", listOf("android-notification", "pending")))
        stored["level_notification"] = "BYPASS"
        assertNull(OffloadGate.backgroundRefusal("android-notification", listOf("android-notification", "list")))
    }
}
