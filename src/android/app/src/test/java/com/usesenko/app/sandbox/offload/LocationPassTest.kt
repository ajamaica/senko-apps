package com.usesenko.app.sandbox.offload

import android.content.SharedPreferences
import com.usesenko.app.offload.OffloadPermissionManager
import com.usesenko.app.sandbox.NativeOffloadRequest
import java.lang.reflect.Modifier
import java.lang.reflect.Proxy
import org.junit.After
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test

/** The device location is read only with a pass the location check issued; no other code can make one. */
class LocationPassTest {
    private val prefsField = OffloadPermissionManager::class.java.getDeclaredField("prefs").apply { isAccessible = true }
    private var savedPrefs: Any? = null
    private val stored = mutableMapOf<String, String>()

    @Before fun store() {
        savedPrefs = prefsField.get(OffloadPermissionManager)
        prefsField.set(OffloadPermissionManager, Proxy.newProxyInstance(javaClass.classLoader, arrayOf(SharedPreferences::class.java)) { _, method, args ->
            if (method.name == "getString") stored[args[0] as String] ?: args[1] else null
        })
    }
    @After fun restore() { prefsField.set(OffloadPermissionManager, savedPrefs) }

    private val request = NativeOffloadRequest(1, listOf("android-maps"), emptyMap(), "/", "chat-a")

    @Test fun aPassComesOnlyFromAPassedCheck() {
        stored["level_location"] = "NOT_ALLOWED"
        assertNull(LocationPass.check("android-maps", request))
        stored["level_location"] = "BYPASS"
        assertNotNull(LocationPass.check("android-maps", request))
    }

    @Test fun nothingElseCanConstructOne() {
        // The compiler adds a synthetic accessor for the companion; source code cannot call it.
        assertTrue(LocationPass::class.java.declaredConstructors.filter { !it.isSynthetic }.all { Modifier.isPrivate(it.modifiers) })
    }
}
