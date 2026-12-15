package com.usesenko.app.sandbox.offload

import android.content.Context
import android.content.ContextWrapper
import android.content.SharedPreferences
import com.usesenko.app.offload.OffloadPermissionManager
import com.usesenko.app.offload.OffloadPermissionManager.Response
import com.usesenko.app.sandbox.NativeOffloadRequest
import com.usesenko.app.sandbox.NativeOffloadResult
import java.lang.reflect.Proxy
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test

/**
 * Location reached through android-maps and android-weather is asked for once, for the chat that runs the command, and
 * a background check never reads it without the person's Allow.
 */
class LocationScopeTest {
    private val prefsField = OffloadPermissionManager::class.java.getDeclaredField("prefs").apply { isAccessible = true }
    private var savedPrefs: Any? = null
    private val stored = mutableMapOf<String, String>()
    private val context = object : ContextWrapper(null) { override fun getApplicationContext(): Context = this }
    private var reads = 0
    private val deviceLocation = { _: LocationPass -> reads++; MapsCommand.Loc.Denied }

    @Before fun store() {
        savedPrefs = prefsField.get(OffloadPermissionManager)
        prefsField.set(OffloadPermissionManager, Proxy.newProxyInstance(javaClass.classLoader, arrayOf(SharedPreferences::class.java)) { _, method, args ->
            if (method.name == "getString") stored[args[0] as String] ?: args[1] else null
        })
    }

    @After fun restore() {
        listOf("chat-a", "chat-b", OffloadPermissionManager.OFFLOAD_GLOBAL_SESSION_ID).forEach(OffloadPermissionManager::clearSessionGrants)
        prefsField.set(OffloadPermissionManager, savedPrefs)
    }

    private data class Prompt(val tool: String, val session: String)

    /** Runs [handle] as the command thread does and answers each prompt it raises with [answer]. */
    private fun run(answer: Response, handle: () -> NativeOffloadResult): Pair<NativeOffloadResult, List<Prompt>> {
        val prompts = mutableListOf<Prompt>()
        var result: NativeOffloadResult? = null
        val worker = Thread { result = handle() }.apply { start() }
        var answered: String? = null
        while (worker.isAlive) {
            val pending = OffloadPermissionManager.pendingRequest.value
            if (pending != null && pending.id != answered) {
                answered = pending.id
                prompts += Prompt(pending.toolName, pending.sessionId)
                OffloadPermissionManager.respondToRequest(answer, pending.id)
            }
            Thread.sleep(5)
        }
        return requireNotNull(result) to prompts
    }

    private fun request(session: String, vararg argv: String) = NativeOffloadRequest(1, argv.toList(), emptyMap(), "/", session)

    @Test fun mapsAsksOnceForItsChat() {
        val maps = MapsOffloadHandler(context, deviceLocation)
        val (result, prompts) = run(Response.ALLOW_ONCE) { maps.handle(request("chat-a", "android-maps", "search", "--query", "cafe")) }
        assertEquals(listOf(Prompt("location", "chat-a")), prompts)
        assertEquals(1, reads)
        assertTrue(result.output.contains("location_denied"))
    }

    @Test fun aChatsGrantDoesNotReachAnotherChat() {
        val weather = WeatherOffloadHandler(context, deviceLocation)
        val (_, first) = run(Response.ALLOW_SESSION) { weather.handle(request("chat-a", "android-weather", "current")) }
        assertEquals(listOf(Prompt("location", "chat-a")), first)
        val (_, again) = run(Response.DENY_SESSION) { weather.handle(request("chat-a", "android-weather", "current")) }
        assertEquals("the chat's own grant holds", emptyList<Prompt>(), again)
        val (result, other) = run(Response.DENY_SESSION) { weather.handle(request("chat-b", "android-weather", "current")) }
        assertEquals(listOf(Prompt("location", "chat-b")), other)
        assertEquals("a refusal reads nothing", 2, reads)
        assertTrue(result.output.contains("location_denied"))
    }

    @Test fun aBackgroundCheckWithoutAllowIsRefusedAtOnce() {
        fun refusal(vararg argv: String) = OffloadGate.backgroundRefusal(argv.first(), argv.toList())
        assertNotNull(refusal("android-weather", "current"))
        assertNotNull(refusal("android-weather", "report", "--block"))
        assertNotNull(refusal("android-contacts", "list"))
        assertNotNull(refusal("android-maps", "search", "--query", "x"))
        assertNull("coordinates read no location", refusal("android-weather", "current", "--lat", "1", "--lon", "2"))
        assertNull(refusal("android-weather", "40.1", "-3.2"))
        assertNull(refusal("android-alarm", "list"))
        stored["level_location"] = "BYPASS"
        assertNull(refusal("android-weather", "current"))
        assertNull(refusal("android-maps", "search", "--query", "x"))
    }
}
