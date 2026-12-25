package com.usesenko.app.webhooks

import com.usesenko.app.testing.MemoryPreferences
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.CoroutineStart
import kotlinx.coroutines.async
import kotlinx.coroutines.runBlocking
import org.junit.Assert.assertEquals
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder
import java.util.UUID

class WebhookTapTest {
    @get:Rule val folder = TemporaryFolder()

    private val hook = UUID.randomUUID().toString()
    private val eventId = UUID.randomUUID().toString()
    private val task = WebhookTask(name = "Sentry", prompt = "triage", webhookId = hook, url = "https://example.test/h")

    private val tasks = WebhookTaskStore(MemoryPreferences())
    private val opened = WebhookOpenedStore(MemoryPreferences())
    private val drafted = mutableListOf<Triple<String, String, String>>()
    private var fetches = 0
    private var reply: suspend () -> WebhookResult<WebhookEvent> = { WebhookResult.Ok(event("{}")) }
    private var chats = setOf<String>()
    private var signedIn = true
    private var draftRoute: String? = "chat/__new__draft"

    private fun event(body: String) = WebhookEvent(eventId, 1L, "application/json", body.length, false, body)

    private fun ports() = WebhookTap.Ports(
        tasks = tasks,
        opened = opened,
        now = { 1_000L },
        signedIn = { signedIn },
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

    @Test fun aTaskWithNoPromptNeedsOne() {
        val blank = task.copy(prompt = " \n ")
        assertEquals(WebhookTap.Step.NEEDS_PROMPT, WebhookTap.step(blank, null, claimed = true, trusted = false))
        assertEquals(WebhookTap.Step.NEEDS_PROMPT, WebhookTap.step(blank.copy(enabled = false), null, claimed = false, trusted = true))
        tasks.upsert(blank)
        assertEquals(WebhookRoute.Notice(WebhookNotices.Kind.NEEDS_PROMPT), tap(trusted = true))
        opened.delivered(eventId, hook, 1_000L)
        assertEquals(WebhookRoute.Notice(WebhookNotices.Kind.NEEDS_PROMPT), tap())
        assertEquals(0, fetches)
    }

    @Test fun anEventWithABodyIsFencedFiledAndNoted() {
        assertEquals(
            WebhookTap.Payload(WebhookPrompt.build("triage", "{}"), "webhook-event.json", WebhookPrompt.HIDDEN_NOTE),
            WebhookTap.payload("triage", "{}"),
        )
    }

    @Test fun anEmptyEventSendsOnlyThePrompt() {
        assertEquals(WebhookTap.Payload("triage", null, null), WebhookTap.payload("triage", " \n "))
    }

    @Test fun eventFilesOlderThanAWeekArePruned() {
        val dir = folder.newFolder("webhook_events")
        val week = 7 * 24 * 60 * 60 * 1000L
        val now = 10 * week
        fun event(name: String, age: Long) = java.io.File(dir, name).apply {
            mkdirs()
            java.io.File(this, "webhook-event.txt").writeText("x")
            setLastModified(now - age)
        }
        val old = event("old", week + 60_000L)
        val recent = event("recent", week - 60_000L)
        WebhookTap.prune(dir, now)
        assertEquals(listOf(false, true), listOf(old.exists(), recent.exists()))
    }

    @Test fun aDisabledTaskDoesNotRun() {
        assertEquals(WebhookTap.Step.TURNED_OFF, WebhookTap.step(task.copy(enabled = false), null, claimed = true, trusted = false))
        tasks.upsert(task.copy(enabled = false))
        assertEquals(WebhookRoute.Notice(WebhookNotices.Kind.TURNED_OFF), tap(trusted = true))
        assertEquals(0, fetches)
    }

    @Test fun aDeliveredLinkRunsOnce() {
        tasks.upsert(task)
        opened.delivered(eventId, hook, 1_000L)
        assertEquals(WebhookRoute.Draft("chat/__new__draft"), tap())
        assertEquals(listOf(Triple(task.id, eventId, "{}")), drafted)
        assertEquals(WebhookRoute.Ignore, tap())
        assertEquals(1, fetches)
    }

    @Test fun anOpenedEventLeavesTheClaimAloneAndNeedsNoTask() {
        chats = setOf("s")
        opened.opened(eventId, "s")
        opened.delivered(eventId, hook, 1_000L)
        assertEquals(WebhookRoute.Session("s"), tap())
        assertEquals(true, opened.claim(eventId, hook, 1_000L))
        assertEquals(WebhookRoute.Session("s"), tap())
    }

    @Test fun aSignedOutTapAsksToSignInAndKeepsTheClaim() {
        tasks.upsert(task)
        opened.delivered(eventId, hook, 1_000L)
        signedIn = false
        assertEquals(WebhookRoute.Notice(WebhookNotices.Kind.SIGNED_OUT), tap())
        assertEquals(0, fetches)
        signedIn = true
        assertEquals(WebhookRoute.Draft("chat/__new__draft"), tap())
    }

    @Test fun anOpenedChatOpensSignedOut() {
        chats = setOf("s")
        opened.opened(eventId, "s")
        signedIn = false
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

    @Test fun theTurnThatCarriesTheDraftRecordsTheEventAndTheRun() {
        tasks.upsert(task)
        val origin = WebhookOrigin(eventId, task.id, WebhookPrompt.HIDDEN_NOTE)
        // A message without the event's note is not the event.
        assertEquals(false, origin.recordIfSent(null, opened, tasks, "other"))
        assertEquals(null, opened.sessionId(eventId))
        assertEquals(true, origin.recordIfSent(WebhookPrompt.HIDDEN_NOTE, opened, tasks, "s"))
        assertEquals("s", opened.sessionId(eventId))
        assertEquals(listOf("s"), tasks.get(task.id)?.runs?.map { it.sessionId })
    }

    @Test fun anEmptyEventIsRecordedByItsUnnotedTurn() {
        assertEquals(true, WebhookOrigin(eventId, null, null).recordIfSent(null, opened, tasks, "s"))
        assertEquals("s", opened.sessionId(eventId))
    }
}
