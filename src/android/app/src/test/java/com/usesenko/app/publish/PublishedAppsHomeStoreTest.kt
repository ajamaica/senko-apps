package com.usesenko.app.publish

import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.runBlocking
import org.json.JSONArray
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class PublishedAppsHomeStoreTest {
    private fun app(id: String, status: String = "active", reason: String? = null, url: String? = "https://$id.senko.website") =
        """{"id":"$id","name":"App $id","url":${url?.let { "\"$it\"" }},"status":"$status","paused_reason":${reason?.let { "\"$it\"" }},"updated_at":"t","secret":"x"}"""

    private fun account(vararg apps: String) =
        """{"apps":[${apps.joinToString(",")}],"limit":10,"terms_version":"2026-11","terms_accepted":true,"can_publish":true}"""

    private class Backend(var reply: (PublishCall) -> PublishReply?) : PublishTransport {
        val calls = java.util.Collections.synchronizedList(ArrayList<String>())
        override suspend fun send(call: PublishCall): PublishReply? { calls.add("${call.method} ${call.path}"); return reply(call) }
        fun lists() = calls.count { it == "GET /v1/apps" }
    }

    private class Memory(var value: String? = null) : PublishedAppsHomeStore.Saved {
        override fun read() = value
        override fun write(value: String?) { this.value = value }
    }

    private var now = 1_000_000L

    /** Unconfined, so a refresh asked for by a change has run by the time the call returns. */
    private fun store(backend: Backend, saved: Memory = Memory()) =
        PublishedAppsHomeStore(saved, { PublishBackend(backend).list() }, { now }, CoroutineScope(Dispatchers.Unconfined))

    @Test fun theLastListIsShownAtLaunchWithNoNetwork() = runBlocking {
        val saved = Memory()
        val first = store(Backend { PublishReply(200, account(app("a"), app("b", "paused", "plan"), app("c", "blocked"))) }, saved)
        assertTrue(first.apps.value.isEmpty())
        first.homeVisible()
        assertEquals(listOf("a", "b", "c"), first.apps.value.map { it.id })

        // A new process: nothing answers, and the list is there before anyone asks.
        val offline = Backend { null }
        val second = store(offline, saved)
        assertEquals(first.apps.value, second.apps.value)
        assertEquals("App a", second.apps.value[0].name)
        assertEquals("https://a.senko.website", second.apps.value[0].url)
        assertEquals(
            listOf(PublishedAppsModel.Status.LIVE, PublishedAppsModel.Status.PLAN_ENDED, PublishedAppsModel.Status.TAKEN_DOWN),
            second.apps.value.map { it.status },
        )
        assertEquals(0, offline.lists())
    }

    @Test fun onlyTheFiveFieldsAreKept() = runBlocking {
        val saved = Memory()
        store(Backend { PublishReply(200, account(app("a", "paused", "owner"))) }, saved).homeVisible()
        val kept = JSONArray(saved.value).getJSONObject(0)
        assertEquals(setOf("id", "name", "url", "status", "paused_reason"), kept.keys().asSequence().toSet())
        assertEquals("owner", kept.getString("paused_reason"))
    }

    @Test fun anAppWithNoAddressIsNotShown() = runBlocking {
        val store = store(Backend { PublishReply(200, account(app("a", url = null), app("b"))) })
        store.homeVisible()
        assertEquals(listOf("b"), store.apps.value.map { it.id })
    }

    @Test fun homeAsksAtMostOnceAMinute() = runBlocking {
        val backend = Backend { PublishReply(200, account(app("a"))) }
        val store = store(backend)
        store.homeVisible()
        store.homeVisible()
        now += 59_000
        store.homeVisible()
        assertEquals(1, backend.lists())
        now += 1_000
        store.homeVisible()
        assertEquals(2, backend.lists())
    }

    @Test fun aFailedTryAlsoWaitsAMinute() = runBlocking {
        val backend = Backend { null }
        val store = store(backend)
        store.homeVisible()
        store.homeVisible()
        assertEquals(1, backend.lists())
    }

    @Test fun aFailedRefreshKeepsWhatWasThere() = runBlocking {
        val saved = Memory()
        val backend = Backend { PublishReply(200, account(app("a"))) }
        val store = store(backend, saved)
        store.homeVisible()
        val kept = saved.value

        for (failure in listOf<(PublishCall) -> PublishReply?>(
            { null }, { PublishReply(404, "") }, { PublishReply(500, "oops") }, { PublishReply(200, "not json") },
            { throw IllegalStateException("boom") },
        )) {
            backend.reply = failure
            now += 60_000
            store.homeVisible()
            assertEquals(listOf("a"), store.apps.value.map { it.id })
            assertEquals(kept, saved.value)
        }
    }

    @Test fun anEmptyListClearsTheSection() = runBlocking {
        val saved = Memory()
        val backend = Backend { PublishReply(200, account(app("a"))) }
        val store = store(backend, saved)
        store.homeVisible()
        assertFalse(store.apps.value.isEmpty())

        backend.reply = { PublishReply(200, account()) }
        now += 60_000
        store.homeVisible()
        assertTrue(store.apps.value.isEmpty())
        assertNull(saved.value)
        assertTrue(store(Backend { null }, saved).apps.value.isEmpty())
    }

    @Test fun aChangeRefreshesAtOnceAndStartsTheMinuteAgain() = runBlocking {
        val backend = Backend { PublishReply(200, account(app("a"))) }
        val store = store(backend)
        store.homeVisible()

        backend.reply = { PublishReply(200, account(app("b"), app("a"))) }
        store.appsChanged()
        assertEquals(2, backend.lists())
        assertEquals(listOf("b", "a"), store.apps.value.map { it.id })

        now += 59_000
        store.homeVisible()
        assertEquals(2, backend.lists())
    }

    @Test fun publishPauseResumeAndDeleteEachSayTheAppsChanged() = runBlocking {
        val deployed = """{"id":"a","url":"https://a.senko.website","status":"active"}"""
        var failing = false
        val backend = Backend { call ->
            when {
                failing -> PublishReply(500, "")
                call.method == "GET" -> PublishReply(200, account(app("a")))
                call.path == "/v1/apps/deploy" -> PublishReply(200, deployed)
                call.method == "DELETE" -> PublishReply(200, "{}")
                else -> PublishReply(200, app("a"))
            }
        }
        var changes = 0
        val environment = PublishEnvironment(
            "chat-1", PublishBackend(backend), PublishedAppLinks(null), { PublishFixtures.opened("plain") },
            { PublishConsentAnswer.ACCEPTED }, inFlight = PublishInFlight(), changed = { changes++ },
        )
        PublishFlow.deploy(PublishFlow.Deploy("/var/senko/workspace/trip"), environment)
        assertEquals(1, changes)
        PublishFlow.pause(environment) { "a" }
        assertEquals(2, changes)
        PublishFlow.resume(environment) { "a" }
        assertEquals(3, changes)
        PublishFlow.delete("a", environment)
        assertEquals(4, changes)

        // Nothing changed, so nothing is said.
        failing = true
        runCatching { PublishFlow.pause(environment) { "a" } }
        runCatching { PublishFlow.deploy(PublishFlow.Deploy("/var/senko/workspace/trip"), environment) }
        assertEquals(4, changes)
    }

    @Test fun whenTheAccountChangesItsAppsAreGoneFromHomeAndFromTheDevice() = runBlocking {
        val saved = Memory()
        val home = store(Backend { PublishReply(200, account(app("a"))) }, saved)
        home.homeVisible()
        assertEquals(listOf("a"), home.apps.value.map { it.id })
        home.accountChanged()
        assertTrue(home.apps.value.isEmpty())
        assertNull(saved.value)
        // And the next account's list is asked for at once, not after a minute.
        home.homeVisible()
        assertEquals(listOf("a"), home.apps.value.map { it.id })
    }

    @Test fun anAnswerForThePreviousAccountIsDropped() = runBlocking {
        val saved = Memory()
        val gate = kotlinx.coroutines.CompletableDeferred<Unit>()
        var home: PublishedAppsHomeStore? = null
        val slow = PublishedAppsHomeStore(saved, {
            gate.await()
            PublishBackend(Backend { PublishReply(200, account(app("old"))) }).list()
        }, { now }, CoroutineScope(Dispatchers.Unconfined))
        home = slow
        val asking = kotlinx.coroutines.GlobalScope.launch(Dispatchers.Unconfined) { home.homeVisible() }
        slow.accountChanged()
        gate.complete(Unit)
        asking.join()
        assertTrue(slow.apps.value.isEmpty())
        assertNull(saved.value)
    }

    @Test fun aFetchCancelledByLeavingHomeIsTriedAgainOnReturn() = runBlocking {
        val gate = kotlinx.coroutines.CompletableDeferred<Unit>()
        var first = true
        val backend = Backend { PublishReply(200, account(app("a"))) }
        val home = PublishedAppsHomeStore(Memory(), {
            if (first) { first = false; gate.await() }
            PublishBackend(backend).list()
        }, { now }, CoroutineScope(Dispatchers.Unconfined))
        val visit = kotlinx.coroutines.GlobalScope.launch(Dispatchers.Unconfined) { home.homeVisible() }
        visit.cancel()
        visit.join()
        // Back within the minute: the cancelled try does not count.
        now += 1_000
        home.homeVisible()
        assertEquals(listOf("a"), home.apps.value.map { it.id })
    }
}
