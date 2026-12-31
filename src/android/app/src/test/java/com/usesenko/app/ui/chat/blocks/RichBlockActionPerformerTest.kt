package com.usesenko.app.ui.chat.blocks

import kotlinx.coroutines.test.runTest
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

class RichBlockActionPerformerTest {
    private val sent = mutableListOf<String>()
    private val opened = mutableListOf<String>()
    private val browsed = mutableListOf<String>()
    private val ran = mutableListOf<List<String>>()
    private val notes = mutableListOf<String>()
    private var streaming = false
    private var permitted = true
    private var granted = true
    private var hasUrlHandler = true
    private val permissionChecks = mutableListOf<String>()

    private fun performer(registered: (String) -> Boolean = { it == "android-reminders" }) = RichBlockActionPerformer(
        isStreaming = { streaming },
        ownsMessage = { it == "mine" || it == "history" },
        isLiveMessage = { it == "mine" },
        sendPrompt = { sent += it },
        openUrl = { if (hasUrlHandler) { opened += it; true } else false },
        openInBrowser = { if (hasUrlHandler) { browsed += it; true } else false },
        isRegisteredOffload = registered,
        checkPermission = { permissionChecks += it; granted },
        execute = { argv -> ran += argv; if (permitted) 0 to "done" else 126 to """{"error":"permission_denied"}""" },
        recordNote = { notes += it },
        allowlist = mapOf("demo" to mapOf("android-reminders" to setOf("complete"))),
    )

    private fun req(action: RichBlockAction, message: String = "mine", enabled: Boolean = false) =
        RichBlockActionRequest(message, "demo", action, enabled)

    @Test fun sendPromptSends() = runTest {
        assertEquals(RichBlockActionResult.Sent, performer().perform(req(RichBlockAction.SendPrompt("Yes"))))
        assertEquals(listOf("Yes"), sent)
    }

    @Test fun sendPromptRejectedWhileStreaming() = runTest {
        streaming = true
        assertEquals(RichBlockActionResult.Rejected("Can't send from this card right now."),
            performer().perform(req(RichBlockAction.SendPrompt("Yes"))))
        assertTrue(sent.isEmpty())
    }

    @Test fun openUrlHandedToHandler() = runTest {
        assertEquals(RichBlockActionResult.Opened, performer().perform(req(RichBlockAction.OpenUrl("https://senko.computer"))))
        assertEquals(listOf("https://senko.computer"), opened)
    }

    @Test fun openUrlWithoutHandlerRejected() = runTest {
        hasUrlHandler = false
        assertEquals(RichBlockActionResult.Rejected("Open the chat to use this card."),
            performer().perform(req(RichBlockAction.OpenUrl("https://senko.computer"))))
        assertTrue(opened.isEmpty())
    }

    @Test fun openInBrowserHandedToHandler() = runTest {
        assertEquals(RichBlockActionResult.Opened, performer().perform(req(RichBlockAction.OpenInBrowser("https://shop.example.com/c"))))
        assertEquals(listOf("https://shop.example.com/c"), browsed)
        assertTrue(opened.isEmpty())
    }

    @Test fun openInBrowserWithoutHandlerRejected() = runTest {
        hasUrlHandler = false
        assertEquals(RichBlockActionResult.Rejected("Open the chat to use this card."),
            performer().perform(req(RichBlockAction.OpenInBrowser("https://shop.example.com/c"))))
        assertTrue(browsed.isEmpty() && opened.isEmpty())
    }

    /** The parser's rule, checked again for a card that didn't come through it. */
    @Test fun openInBrowserOpensOnlyAShopsHttpsPage() = runTest {
        for (url in listOf("http://shop.example.com/c", "https://senko.computer/pay", "https://a.usesenko.com/", "javascript:alert(1)", "")) {
            assertEquals(url, RichBlockActionResult.Rejected("Open the chat to use this card."),
                performer().perform(req(RichBlockAction.OpenInBrowser(url))))
        }
        assertTrue(browsed.isEmpty())
    }

    @Test fun openInBrowserFromAnotherChatRejectedLikeOpenUrl() = runTest {
        val url = "https://shop.example.com/c"
        val rejected = performer().perform(req(RichBlockAction.OpenInBrowser(url), message = "other"))
        assertTrue(rejected is RichBlockActionResult.Rejected)
        assertEquals(performer().perform(req(RichBlockAction.OpenUrl(url), message = "other")), rejected)
        assertTrue(browsed.isEmpty() && opened.isEmpty())
    }

    @Test fun rejectsForeignMessage() = runTest {
        listOf(RichBlockAction.SendPrompt("x"), RichBlockAction.OpenUrl("https://senko.computer"),
            RichBlockAction.RunCommand("android-reminders", listOf("complete"))).forEach {
            assertTrue(performer().perform(req(it, message = "other")) is RichBlockActionResult.Rejected)
        }
        assertTrue(sent.isEmpty() && opened.isEmpty() && ran.isEmpty())
    }

    @Test fun allowedCommandRunsWithVerbatimArgv() = runTest {
        val r = performer().perform(req(RichBlockAction.RunCommand("android-reminders", listOf("complete", "--title", "Buy milk; rm -rf ~"))))
        assertEquals(RichBlockActionResult.CommandOutput("done", 0), r)
        assertEquals(listOf(listOf("android-reminders", "complete", "--title", "Buy milk; rm -rf ~")), ran)
        assertEquals(listOf("[Card action] ran android-reminders complete --title 'Buy milk; rm -rf ~' (exit 0)"), notes)
    }

    @Test fun permissionCheckedBeforeExecute() = runTest {
        performer().perform(req(RichBlockAction.RunCommand("android-reminders", listOf("complete"))))
        assertEquals(listOf("android-reminders"), permissionChecks)
        assertEquals(1, ran.size)
    }

    @Test fun deniedByPermissionManagerIsRejectedWithoutExecuting() = runTest {
        granted = false
        val r = performer().perform(req(RichBlockAction.RunCommand("android-reminders", listOf("complete"))))
        assertTrue(r is RichBlockActionResult.Rejected)
        assertTrue((r as RichBlockActionResult.Rejected).reason.startsWith("Permission denied: "))
        assertTrue("android-reminders" in r.reason)
        assertTrue(ran.isEmpty() && notes.isEmpty())
    }

    @Test fun allowlistedButNotRegisteredOffloadRejected() = runTest {
        val r = performer(registered = { false }).perform(req(RichBlockAction.RunCommand("android-reminders", listOf("complete"))))
        assertEquals(RichBlockActionResult.Rejected("This card can't run that command."), r)
        assertTrue(ran.isEmpty() && notes.isEmpty() && permissionChecks.isEmpty())
    }

    @Test fun noteEscapesNewlinesInArgs() = runTest {
        performer().perform(req(RichBlockAction.RunCommand("android-reminders", listOf("complete", "a\nb"))))
        assertEquals(listOf(listOf("android-reminders", "complete", "a\nb")), ran)
        assertEquals(listOf("[Card action] ran android-reminders complete 'a\\nb' (exit 0)"), notes)
        assertTrue(notes.single().none { it == '\n' || it == '\r' })
    }

    @Test fun noteEscapesOtherControlCharacters() = runTest {
        performer().perform(req(RichBlockAction.RunCommand("android-reminders", listOf("complete", "x\ty\rz\u001B\u007F\u2028"))))
        assertEquals(listOf("[Card action] ran android-reminders complete 'x\\ty\\rz\\u001B\\u007F\\u2028' (exit 0)"), notes)
    }

    @Test fun longNoteIsCappedAt300Characters() = runTest {
        performer().perform(req(RichBlockAction.RunCommand("android-reminders", listOf("complete", "x".repeat(500)))))
        val note = notes.single()
        assertEquals(300, note.length)
        assertTrue(note.startsWith("[Card action] ran android-reminders complete xxx"))
        assertTrue(note.endsWith("x… (exit 0)"))
    }

    @Test fun deniedPermissionIsRejectedWithoutNote() = runTest {
        permitted = false
        val r = performer().perform(req(RichBlockAction.RunCommand("android-reminders", listOf("complete"))))
        assertTrue(r is RichBlockActionResult.Rejected)
        assertTrue(notes.isEmpty())
    }

    @Test fun historyCardNeedsEnableActions() = runTest {
        val cmd = RichBlockAction.RunCommand("android-reminders", listOf("complete"))
        assertTrue(performer().perform(req(cmd, message = "history")) is RichBlockActionResult.Rejected)
        assertTrue(ran.isEmpty())
        assertEquals(RichBlockActionResult.CommandOutput("done", 0), performer().perform(req(cmd, message = "history", enabled = true)))
    }

    @Test fun commandNotOnAllowlistRejected() = runTest {
        assertTrue(performer().perform(req(RichBlockAction.RunCommand("android-reminders", listOf("delete")))) is RichBlockActionResult.Rejected)
        assertTrue(ran.isEmpty())
    }
}
