package com.usesenko.app.webhooks

import com.usesenko.app.testing.MemoryPreferences
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.CoroutineStart
import kotlinx.coroutines.async
import kotlinx.coroutines.runBlocking
import org.junit.Assert.assertEquals
import org.junit.Test
import java.util.UUID

class WebhookTapTest {
    private val hook = UUID.randomUUID().toString()
    private val eventId = UUID.randomUUID().toString()
    private val task = WebhookTask(name = "Sentry", prompt = "triage", webhookId = hook, url = "https://example.test/h")

    private val tasks = WebhookTaskStore(MemoryPreferences())
    private val opened = WebhookOpenedStore(MemoryPreferences())
    private val drafted = mutableListOf<Triple<String, String, String>>()
    private var fetches = 0
    private var reply: suspend () -> WebhookResult<WebhookEvent> = { WebhookResult.Ok(event("{}")) }
    private var chats = setOf<String>()
    private var draftRoute: String? = "chat/__new__draft"

    private fun event(body: String) = WebhookEvent(eventId, 1L, "application/json", body.length, false, body)

    private fun ports() = WebhookTap.Ports(
        tasks = tasks,
        opened = opened,
        now = { 1_000L },
        sessionExists = { it in chats },
        fetch = { _, _ -> fetches++; reply() },
        draft = { task, id, body -> drafted += Triple(task.id, id, body); draftRoute },
    )

    private fun tap(trusted: Boolean = false) = runBlocking { WebhookTap.resolve(ports(), hook, eventId, trusted) }

    @Test fun anOpenedEventGoesBackToItsChat() {
        assertEquals(WebhookTap.Step.OPEN_EXISTING, WebhookTap.step(null, "s", claimed = false, trusted = false))
        assertEquals(WebhookTap.Step.OPEN_EXISTING, WebhookTap.step(task.copy(enabled = false), "s", claimed = false, trusted = false))
    }

    @Test fun aLinkNobodyDeliveredIsIgnored() {
        assertEquals(WebhookTap.Step.IGNORE, WebhookTap.step(task, null, claimed = false, trusted = false))
        tasks.upsert(task)
        assertEquals(WebhookRoute.Ignore, tap())
        assertEquals(0, fetches)
    }

    @Test fun theInAppListMayStartAnyEvent() {
        assertEquals(WebhookTap.Step.RUN, WebhookTap.step(task, null, claimed = false, trusted = true))
        assertEquals(WebhookTap.Step.RUN, WebhookTap.step(task, null, claimed = true, trusted = false))
    }

    @Test fun aWebhookWithNoTaskHereNeedsAPrompt() {
        assertEquals(WebhookTap.Step.NEEDS_PROMPT, WebhookTap.step(null, null, claimed = true, trusted = false))
        assertEquals(WebhookRoute.Notice(WebhookNotices.Kind.NEEDS_PROMPT), tap(trusted = true))
        assertEquals(0, fetches)
    }

    @Test fun aDisabledTaskDoesNotRun() {
        assertEquals(WebhookTap.Step.TURNED_OFF, WebhookTap.step(task.copy(enabled = false), null, claimed = true, trusted = false))
        tasks.upsert(task.copy(enabled = false))
        assertEquals(WebhookRoute.Notice(WebhookNotices.Kind.TURNED_OFF), tap(trusted = true))
        assertEquals(0, fetches)
    }

    @Test fun aDeliveredLinkRunsOnce() {
        tasks.upsert(task)
        opened.delivered(eventId, 1_000L)
        assertEquals(WebhookRoute.Draft("chat/__new__draft"), tap())
        assertEquals(listOf(Triple(task.id, eventId, "{}")), drafted)
        assertEquals(WebhookRoute.Ignore, tap())
        assertEquals(1, fetches)
    }

    @Test fun anOpenedEventLeavesTheClaimAloneAndNeedsNoTask() {
        chats = setOf("s")
        opened.delivered(eventId, 1_000L)
        opened.opened(eventId, "s")
        assertEquals(WebhookRoute.Session("s"), tap())
        assertEquals(true, opened.claim(eventId, 1_000L))
        assertEquals(WebhookRoute.Session("s"), tap())
    }

    @Test fun aDeletedChatIsNotOpenedAgain() {
        tasks.upsert(task)
        opened.opened(eventId, "gone")
        assertEquals(WebhookRoute.Ignore, tap())
        assertEquals(WebhookRoute.Draft("chat/__new__draft"), tap(trusted = true))
    }

    @Test fun refusalsBecomeNotices() {
        tasks.upsert(task)
        val expected = mapOf(
            WebhookResult.Why.OFFLINE to WebhookNotices.Kind.OFFLINE,
            WebhookResult.Why.SERVER to WebhookNotices.Kind.OFFLINE,
            WebhookResult.Why.SIGNED_OUT to WebhookNotices.Kind.SIGNED_OUT,
            WebhookResult.Why.EVENT_GONE to WebhookNotices.Kind.EXPIRED,
            WebhookResult.Why.NOT_FOUND to WebhookNotices.Kind.EXPIRED,
        )
        for ((why, kind) in expected) {
            reply = { WebhookResult.Refused(why) }
            assertEquals(why.name, WebhookRoute.Notice(kind), tap(trusted = true))
        }
        assertEquals(emptyList<Any>(), drafted)
    }

    @Test fun anEventThatCannotBeWrittenSendsNothing() {
        tasks.upsert(task)
        draftRoute = null
        assertEquals(WebhookRoute.Notice(WebhookNotices.Kind.OFFLINE), tap(trusted = true))
    }

    @Test fun aSecondTapDuringTheFetchDoesNothing() = runBlocking {
        tasks.upsert(task)
        val gate = CompletableDeferred<Unit>()
        reply = { gate.await(); WebhookResult.Ok(event("{}")) }
        val first = async(start = CoroutineStart.UNDISPATCHED) { WebhookTap.resolve(ports(), hook, eventId, true) }
        assertEquals(WebhookRoute.Ignore, WebhookTap.resolve(ports(), hook, eventId, true))
        gate.complete(Unit)
        assertEquals(WebhookRoute.Draft("chat/__new__draft"), first.await())
        assertEquals(1, fetches)
        // Once it is over the event can be started again from the list.
        assertEquals(WebhookRoute.Draft("chat/__new__draft"), WebhookTap.resolve(ports(), hook, eventId, true))
    }

    @Test fun aStoredChatRecordsTheEventAndTheRun() {
        tasks.upsert(task)
        WebhookOrigin(eventId, task.id).record(opened, tasks, "s")
        assertEquals("s", opened.sessionId(eventId))
        assertEquals(listOf("s"), tasks.get(task.id)?.runs?.map { it.sessionId })
    }
}
