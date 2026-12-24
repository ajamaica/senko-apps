package com.usesenko.app.webhooks

import com.usesenko.app.testing.MemoryPreferences
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class WebhookTaskStoreTest {
    private val hour = 60 * 60 * 1000L

    private fun task(id: String = "t1") = WebhookTask(
        id = id, name = "Deploys", prompt = "Check it", webhookId = "wh1", url = "https://example.test/h/wh1",
    )

    @Test fun aTaskSurvivesSaveAndReload() {
        val prefs = MemoryPreferences()
        val saved = task().copy(enabled = false, needsSync = true)
        WebhookTaskStore(prefs).upsert(saved)

        val reloaded = WebhookTaskStore(prefs)
        assertEquals(listOf(saved), reloaded.all())
        assertEquals(saved, reloaded.get("t1"))
        assertEquals(saved, reloaded.byWebhook("wh1"))
        reloaded.delete("t1")
        assertNull(reloaded.get("t1"))
    }

    @Test fun aBrokenRowIsSkippedAndTheRestLoad() {
        val prefs = MemoryPreferences()
        prefs.edit().putString("tasks_json", "[{},${task().toJson()}]").apply()

        assertEquals(listOf(task()), WebhookTaskStore(prefs).all())
    }

    @Test fun runsAreNewestFirstAndCappedAtTwenty() {
        val store = WebhookTaskStore(MemoryPreferences())
        store.upsert(task())
        repeat(25) { store.recordRun("t1", "session-$it") }

        val runs = store.get("t1")!!.runs
        assertEquals(20, runs.size)
        assertEquals("session-24", runs.first().sessionId)
        assertEquals("session-5", runs.last().sessionId)
    }

    @Test fun updateChangesOneTaskAndReturnsIt() {
        val store = WebhookTaskStore(MemoryPreferences())
        store.upsert(task("t1"))
        store.upsert(task("t2"))

        val updated = store.update("t1") { it.copy(name = "Builds") }

        assertEquals(task("t1").copy(name = "Builds"), updated)
        assertEquals(updated, store.get("t1"))
        assertEquals(task("t2"), store.get("t2"))
        assertNull(store.update("gone") { it.copy(name = "Never") })
        assertEquals(2, store.all().size)
    }

    @Test fun anEventIsClaimedOnceWithinTwoDaysOfDelivery() {
        val store = WebhookOpenedStore(MemoryPreferences())
        val now = 1_000 * hour
        assertFalse(store.claim("never", "hook", now))

        store.delivered("fresh", "hook", now - hour)
        assertTrue(store.claim("fresh", "hook", now))
        assertFalse(store.claim("fresh", "hook", now))

        store.delivered("stale", "hook", now - 49 * hour)
        assertFalse(store.claim("stale", "hook", now))
    }

    @Test fun openedEventsAreCappedAtFiveHundred() {
        val prefs = MemoryPreferences()
        val store = WebhookOpenedStore(prefs)
        repeat(501) { store.opened("event-$it", "session-$it") }

        val reloaded = WebhookOpenedStore(prefs)
        assertNull(reloaded.sessionId("event-0"))
        assertEquals("session-1", reloaded.sessionId("event-1"))
        assertEquals("session-500", reloaded.sessionId("event-500"))
    }

    @Test fun thePushTokenIsKept() {
        val prefs = MemoryPreferences()
        assertNull(WebhookOpenedStore(prefs).pushToken)
        WebhookOpenedStore(prefs).pushToken = "token"
        assertEquals("token", WebhookOpenedStore(prefs).pushToken)
    }
}
