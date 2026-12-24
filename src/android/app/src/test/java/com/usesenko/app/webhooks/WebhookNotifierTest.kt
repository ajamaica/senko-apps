package com.usesenko.app.webhooks

import com.usesenko.app.webhooks.push.WebhookNotifier
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

class WebhookNotifierTest {
    private val hook = "0b6f3c1e-2a4d-4f7a-9c11-5d2e8a7b9c01"
    private val event = "7a1d9e42-6b3c-4a8e-bf05-1c4d2e9f8a73"
    private val message = mapOf("kind" to "webhook", "webhook_id" to hook, "event_id" to event, "title" to "Deploys")

    @Test fun aWebhookMessageParses() {
        assertEquals(WebhookNotifier.Push(hook, event, "Deploys"), WebhookNotifier.parse(message))
    }

    @Test fun otherMessagesAndBadIdsAreIgnored() {
        assertNull(WebhookNotifier.parse(message + ("kind" to "other")))
        assertNull(WebhookNotifier.parse(message - "kind"))
        assertNull(WebhookNotifier.parse(message - "webhook_id"))
        assertNull(WebhookNotifier.parse(message - "event_id"))
        assertNull(WebhookNotifier.parse(message + ("webhook_id" to "../x")))
        assertNull(WebhookNotifier.parse(message + ("event_id" to "../x")))
    }

    @Test fun theLinkCarriesBothIds() {
        assertEquals(
            "senko://action/webhook?hook=$hook&event=$event",
            WebhookNotifier.linkText(WebhookNotifier.Push(hook, event, "Deploys")),
        )
    }

    @Test fun aTitleWithNewlinesBecomesOneShortLine() {
        assertEquals("Build failed on main", WebhookNotifier.title(null, " Build failed\r\n\non\tmain "))
        assertEquals("a".repeat(80), WebhookNotifier.title(null, "a".repeat(200)))
    }

    @Test fun theLocalNameWinsOverThePushedTitle() {
        assertEquals("My task", WebhookNotifier.title("My task", "Deploys"))
        assertEquals("Deploys", WebhookNotifier.title("  ", "Deploys"))
    }

    @Test fun aPushForASignedOutOrForgottenDeviceIsDropped() {
        assertEquals(true, WebhookNotifier.accepts("account", "token"))
        assertEquals(false, WebhookNotifier.accepts(null, "token"))
        assertEquals(false, WebhookNotifier.accepts("account", null))
    }
}
