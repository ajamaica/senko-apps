package com.usesenko.app.deeplink

import org.junit.Assert.assertEquals
import org.junit.Test

class DeepLinkHandlerTest {
    private fun parse(vararg params: Pair<String, String?>) = DeepLinkHandler.parseSuggestion(params.toMap())

    @Test fun aSuggestionLinkCarriesKindTaskSessionAndTime() {
        assertEquals(
            DeepLinkAction.Suggestion("make-routine", "agenda", null, 99L),
            parse("kind" to "make-routine", "task" to "agenda", "session" to null, "at" to "99"),
        )
        assertEquals(
            DeepLinkAction.Suggestion("pick-up", null, "s-1", 7L),
            parse("kind" to "pick-up", "session" to "s-1", "at" to "7"),
        )
        assertEquals(DeepLinkAction.Suggestion("tomorrow-brief", null, null, 1234L), parse("kind" to "tomorrow-brief", "at" to "1234"))
    }

    @Test fun anUnknownKindIsUnknown() {
        assertEquals(DeepLinkAction.Unknown, parse("kind" to "nope", "at" to "1"))
        assertEquals(DeepLinkAction.Unknown, parse("at" to "1"))
    }

    @Test fun aMissingOrMalformedTimeIsUnknown() {
        assertEquals(DeepLinkAction.Unknown, parse("kind" to "try-this", "task" to "web"))
        assertEquals(DeepLinkAction.Unknown, parse("kind" to "try-this", "task" to "web", "at" to "soon"))
    }

    @Test fun aTerminalLinksCommandIsTypedButNeverEntered() {
        // Any app or web page can open senko://open_terminal; its command fills the prompt and waits for the person.
        assertEquals("ssh user@host", DeepLinkHandler.terminalPrefill("ssh user@host"))
        // Cut at the first control character, as iOS does for a link (TerminalInput.linkPrefill).
        assertEquals("rm -rf ~", DeepLinkHandler.terminalPrefill("rm -rf ~\n"))
        assertEquals("a", DeepLinkHandler.terminalPrefill("a\rb\r\nc\u0003d"))
        assertEquals("x", DeepLinkHandler.terminalPrefill("x\u001b[201~\u0085y"))
        assertEquals("ls -la", DeepLinkHandler.terminalPrefill("ls      -la"))
        assertEquals(null, DeepLinkHandler.terminalPrefill(null))
        assertEquals(null, DeepLinkHandler.terminalPrefill("\n\n"))
        assertEquals("ünïcode – ok", DeepLinkHandler.terminalPrefill("ünïcode – ok"))
    }

    @Test fun anEmptyTargetIsAbsent() {
        assertEquals(
            DeepLinkAction.Suggestion("try-this", null, null, 5L),
            parse("kind" to "try-this", "task" to "", "at" to "5"),
        )
    }

    @Test fun theWebhookLinkParses() {
        val hook = "0f8fad5b-d9cb-469f-a165-70867728950e"
        val event = "7c9e6679-7425-40de-944b-e07fc1f90ae7"
        assertEquals(DeepLinkAction.Webhook(hook, event), DeepLinkHandler.parseWebhook(hook, event))
        assertEquals(DeepLinkAction.Unknown, DeepLinkHandler.parseWebhook(hook, null))
        assertEquals(DeepLinkAction.Unknown, DeepLinkHandler.parseWebhook(null, event))
        assertEquals(DeepLinkAction.Unknown, DeepLinkHandler.parseWebhook(hook, "../x"))
        assertEquals(DeepLinkAction.Unknown, DeepLinkHandler.parseWebhook("abc", event))
    }
}
