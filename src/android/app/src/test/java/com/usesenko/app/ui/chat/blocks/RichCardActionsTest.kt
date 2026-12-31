package com.usesenko.app.ui.chat.blocks

import kotlinx.coroutines.test.runTest
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class RichCardActionsTest {
    private val requests = mutableListOf<RichBlockActionRequest>()
    private val busySeen = mutableListOf<Boolean>()
    private var reply: RichBlockActionResult = RichBlockActionResult.Sent
    private var sut: RichCardActions? = null

    private fun make(isHistory: Boolean = false, messageId: String? = "m1", hasHandler: Boolean = true): RichCardActions {
        val handler: (suspend (RichBlockActionRequest) -> RichBlockActionResult)? =
            if (!hasHandler) null else { req -> requests += req; busySeen += (sut?.busy ?: false); reply }
        return RichCardActions("demo", messageId, handler, isHistory).also { sut = it }
    }

    @Test fun liveMessageDoesNotNeedEnable() { assertFalse(make().needsEnable) }

    @Test fun requestCarriesLanguageMessageAndAction() = runTest {
        assertTrue(make().send("Yes"))
        assertEquals(listOf(RichBlockActionRequest("m1", "demo", RichBlockAction.SendPrompt("Yes"), false)), requests)
    }

    @Test fun historyMessageNeedsEnableUntilEnabled() = runTest {
        val a = make(isHistory = true)
        assertTrue(a.needsEnable)
        reply = RichBlockActionResult.CommandOutput("{}", 0)
        a.run("android-calendar", listOf("create"))
        assertEquals(false, requests.last().userEnabledActions)
        a.enable()
        assertFalse(a.needsEnable)
        a.run("android-calendar", listOf("create"))
        assertEquals(true, requests.last().userEnabledActions)
        assertEquals(RichBlockAction.RunCommand("android-calendar", listOf("create")), requests.last().action)
    }

    @Test fun enableRejectionShowsTheEnableButton() = runTest {
        val a = make()
        reply = RichBlockActionResult.Rejected(RichBlockActionPerformer.ENABLE_ACTIONS_REJECTION)
        assertNull(a.run("android-calendar", listOf("create")))
        assertTrue(a.needsEnable)
        assertEquals("Tap Enable actions to use this card.", a.lastError)
    }

    @Test fun noMessageOrHandlerIsRejectedWithoutPerforming() = runTest {
        for (a in listOf(make(messageId = null), make(hasHandler = false))) {
            assertFalse(a.send("x"))
            assertEquals("Open the chat to use this card.", a.lastError)
        }
        assertTrue(requests.isEmpty())
    }

    @Test fun rejectionSetsErrorAndSuccessClearsIt() = runTest {
        val a = make()
        reply = RichBlockActionResult.Rejected("Can't send from this card right now.")
        assertFalse(a.send("Yes"))
        assertEquals("Can't send from this card right now.", a.lastError)
        reply = RichBlockActionResult.Sent
        assertTrue(a.send("Yes"))
        assertNull(a.lastError)
    }

    @Test fun runReturnsExitAndOutputOnSuccess() = runTest {
        val a = make()
        reply = RichBlockActionResult.CommandOutput("""{"id":"42"}""", 0)
        assertEquals(0 to """{"id":"42"}""", a.run("android-calendar", listOf("create")))
        assertNull(a.lastError)
    }

    @Test fun runNonZeroExitSetsErrorFromRawJson() = runTest {
        val a = make()
        reply = RichBlockActionResult.CommandOutput("""{"error":"invalid_args","message":"--start is required"}""", 2)
        assertNull(a.run("android-calendar", listOf("create")))
        assertEquals("--start is required", a.lastError)
    }

    @Test fun permissionRejectionJsonIsMadeReadable() = runTest {
        val a = make()
        reply = RichBlockActionResult.Rejected("""{"error":"permission_denied","message":"Agent is not allowed to use android-calendar."}""")
        assertNull(a.run("android-calendar", listOf("create")))
        assertEquals("Agent is not allowed to use android-calendar.", a.lastError)
    }

    @Test fun openUrl() = runTest {
        val a = make()
        reply = RichBlockActionResult.Opened
        assertTrue(a.open("https://senko.computer"))
        assertEquals(RichBlockAction.OpenUrl("https://senko.computer"), requests.last().action)
    }

    @Test fun openInBrowser() = runTest {
        val a = make()
        reply = RichBlockActionResult.Opened
        assertTrue(a.openInBrowser("https://shop.example.com/c"))
        assertEquals(RichBlockAction.OpenInBrowser("https://shop.example.com/c"), requests.last().action)
    }

    @Test fun busyOnlyWhileInFlight() = runTest {
        val a = make()
        assertFalse(a.busy)
        a.send("x")
        assertEquals(listOf(true), busySeen)
        assertFalse(a.busy)
    }

    @Test fun errorTextShapes() {
        assertEquals("Reminder not found", RichCardActions.errorText("""{"ok":false,"error":{"code":"not_found","message":"Reminder not found"}}""", 1))
        assertEquals("No access", RichCardActions.errorText("""{"code":"denied","message":"No access"}""", 1))
        assertEquals("bad_args", RichCardActions.errorText("""{"error":"bad_args"}""", 2))
        assertEquals("boom", RichCardActions.errorText("\nboom\nmore", 1))
        assertEquals("Command failed (exit 2)", RichCardActions.errorText("  ", 2))
        val long = RichCardActions.errorText("x".repeat(400), 1)
        assertEquals(300, long.length)
        assertTrue(long.endsWith("…"))
    }

    @Test fun errorTextSplitsMarkdownLinks() {
        assertEquals(
            listOf(
                CardErrorText.Segment("Permission denied. To change permissions: "),
                CardErrorText.Segment("Open Permissions", "senko://settings/permissions"),
            ),
            CardErrorText.segments("Permission denied. To change permissions: [Open Permissions](senko://settings/permissions)"),
        )
        assertEquals(listOf(CardErrorText.Segment("[x](javascript:alert)")), CardErrorText.segments("[x](javascript:alert)"))
        assertEquals(listOf(CardErrorText.Segment("plain")), CardErrorText.segments("plain"))
    }
}
