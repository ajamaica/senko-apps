package com.usesenko.app.offload

import android.content.SharedPreferences
import com.usesenko.app.offload.OffloadPermissionManager.PermissionLevel
import com.usesenko.app.sandbox.offload.OffloadArgs
import com.usesenko.app.sandbox.offload.OffloadGate
import java.lang.reflect.Proxy
import kotlin.time.Duration.Companion.seconds
import kotlinx.coroutines.CoroutineStart
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.async
import kotlinx.coroutines.test.advanceTimeBy
import kotlinx.coroutines.test.runCurrent
import kotlinx.coroutines.test.runTest
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test

/**
 * The privacy tools the agent reaches on the phone (calendar, location, clipboard, contacts, photos) ask first unless
 * the person chose otherwise; a stored choice stays exactly as it is; and an ask nobody answers is a no.
 */
@OptIn(ExperimentalCoroutinesApi::class)
class PermissionDefaultsTest {
    private val manager = OffloadPermissionManager
    private val five = listOf("calendar", "location", "clipboard", "contacts", "photos")
    private val prefsField = OffloadPermissionManager::class.java.getDeclaredField("prefs").apply { isAccessible = true }
    private var savedPrefs: Any? = null
    private val stored = mutableMapOf<String, String>()
    private val session = "permission-defaults-test"

    @Before fun storeOnly() {
        savedPrefs = prefsField.get(manager)
        // Answers getString from [stored] only, as the real store does: a key is there only once the person chose.
        val prefs = Proxy.newProxyInstance(javaClass.classLoader, arrayOf(SharedPreferences::class.java)) { _, method, args ->
            when (method.name) {
                "getString" -> stored[args[0] as String] ?: args[1]
                "contains" -> stored.containsKey(args[0] as String)
                else -> null
            }
        } as SharedPreferences
        prefsField.set(manager, prefs)
    }

    @After fun restore() {
        manager.clearSessionGrants(session)
        manager.clearSessionGrants(OffloadPermissionManager.OFFLOAD_GLOBAL_SESSION_ID)
        prefsField.set(manager, savedPrefs)
    }

    @Test fun withNoStoredChoiceTheFiveAskFirst() {
        for (tool in five) assertEquals(tool, PermissionLevel.ASK_ONCE, manager.getLevel(tool))
        for (tool in five) assertEquals(tool, PermissionLevel.ASK_ONCE, manager.toolRegistry.single { it.toolName == tool }.defaultLevel)
    }

    @Test fun aStoredChoiceStaysExactlyAsItIs() {
        stored["level_calendar"] = "BYPASS"
        stored["level_location"] = "NOT_ALLOWED"
        stored["level_contacts"] = "ASK_ONCE"
        assertEquals(PermissionLevel.BYPASS, manager.getLevel("calendar"))
        assertEquals(PermissionLevel.NOT_ALLOWED, manager.getLevel("location"))
        assertEquals(PermissionLevel.ASK_ONCE, manager.getLevel("contacts"))
        // Not chosen: the new default.
        assertEquals(PermissionLevel.ASK_ONCE, manager.getLevel("clipboard"))
        assertEquals(PermissionLevel.ASK_ONCE, manager.getLevel("photos"))
    }

    @Test fun anUnreadableStoredValueFallsBackToAskingFirst() {
        stored["level_photos"] = "SOMETHING_ELSE"
        assertEquals(PermissionLevel.ASK_ONCE, manager.getLevel("photos"))
    }

    @Test fun aStoredAllowStillLetsTheAgentThroughWithoutAPrompt() = runTest(timeout = 5.seconds) {
        stored["level_contacts"] = "BYPASS"
        assertEquals(true, manager.ask("contacts", "android-contacts", session, 1_000))
        assertNull(manager.pendingRequest.value)
    }

    @Test fun anAskNobodyAnswersIsANo() = runTest(timeout = 5.seconds) {
        for (tool in five) {
            val check = async(start = CoroutineStart.UNDISPATCHED) { manager.checkPermission(tool, "android-$tool", session) }
            runCurrent()
            assertNotNull("$tool asks", manager.pendingRequest.value)
            assertFalse("$tool waits for the person", check.isCompleted)
            advanceTimeBy(OffloadPermissionManager.PROMPT_TIMEOUT_MS + 1)
            runCurrent()
            assertEquals(tool, false, check.await())
            assertNull("$tool's prompt is gone", manager.pendingRequest.value)
        }
        // A late answer to a prompt that timed out grants nothing.
        manager.respondToRequest(OffloadPermissionManager.Response.ALLOW_SESSION)
        val again = async(start = CoroutineStart.UNDISPATCHED) { manager.ask("calendar", "android-calendar", session, 100) }
        advanceTimeBy(101); runCurrent()
        assertNull(again.await())
    }

    @Test fun aToolTheRegistryDoesNotKnowIsNotAllowed() = runTest(timeout = 5.seconds) {
        assertEquals(PermissionLevel.NOT_ALLOWED, manager.getLevel("no-such-tool"))
        assertEquals(false, manager.ask("no-such-tool", "no-such-tool", session, 1_000))
        assertNull("nothing is shown for it", manager.pendingRequest.value)
        assertEquals(false, manager.checkPermission("", "", session))
    }

    @Test fun readingOtherAppsNotificationsAsksFirst() {
        val row = manager.toolRegistry.single { it.toolName == "notification" }
        assertEquals(PermissionLevel.ASK_ONCE, row.defaultLevel)
        assertTrue("the person can change it in settings", row.showInSettings)
        assertEquals(PermissionLevel.ASK_ONCE, manager.getLevel("notification"))
        stored["level_notification"] = "BYPASS"
        assertEquals(PermissionLevel.BYPASS, manager.getLevel("notification"))
    }

    @Test fun theCommandGateTurnsANoIntoARefusalThatRunsNothing() {
        // A prompt nobody answers within the command's time is a refusal, never a run.
        val unanswered = OffloadGate.enforceWithin("calendar", "android-calendar", OffloadArgs(emptyList()), null, 50)
        assertNotNull(unanswered)
        assertEquals(126, unanswered!!.exitCode)
        assertTrue(unanswered.output.contains("permission_denied"))
        stored["level_contacts"] = "NOT_ALLOWED"
        val refused = OffloadGate.enforce("contacts", "android-contacts", OffloadArgs(emptyList()))
        assertEquals(126, refused!!.exitCode)
        stored["level_location"] = "BYPASS"
        assertNull(OffloadGate.enforce("location", "android-location", OffloadArgs(emptyList())))
    }
}
