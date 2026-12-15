package com.usesenko.app.publish

import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.async
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.withTimeout
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Test

class PublishedAppsModelTest {
    private fun app(id: String, status: String = "active", reason: String? = null, url: String? = "https://$id.apps.example") =
        """{"id":"$id","name":"App $id","url":${url?.let { "\"$it\"" }},"status":"$status","paused_reason":${reason?.let { "\"$it\"" }},"updated_at":"t"}"""

    private fun account(apps: List<String>, canPublish: Boolean = true, limit: Int = 10) =
        """{"apps":[${apps.joinToString(",")}],"limit":$limit,"terms_version":"2026-11","terms_accepted":true,"can_publish":$canPublish}"""

    private fun error(code: String, message: String) = """{"error":{"code":"$code","type":"senko_error","message":"$message"}}"""

    private class Backend(var reply: suspend (PublishCall) -> PublishReply?) : PublishTransport {
        val calls = java.util.Collections.synchronizedList(ArrayList<String>())
        override suspend fun send(call: PublishCall): PublishReply? { calls.add("${call.method} ${call.path}"); return reply(call) }
    }

    private fun model(
        backend: Backend, links: PublishedAppLinks = PublishedAppLinks(null),
        ask: suspend (PublishConsentRequest) -> PublishConsentAnswer = { PublishConsentAnswer.ACCEPTED },
    ) = PublishedAppsModel(PublishEnvironment("", PublishBackend(backend), links, { null }, ask, inFlight = PublishInFlight()))

    private fun loaded(model: PublishedAppsModel) = model.state.value as PublishedAppsModel.State.Loaded

    @Test fun eachStateOfTheList() = runBlocking {
        val backend = Backend { PublishReply(200, account(listOf(
            app("a"), app("b", "paused", "owner"), app("c", "paused", "plan"), app("d", "blocked"), app("e", url = null), app("f", "over_limit"),
        ))) }
        val model = model(backend)
        assertEquals(PublishedAppsModel.State.Loading, model.state.value)
        model.load()
        assertEquals(
            listOf(PublishedAppsModel.Status.LIVE, PublishedAppsModel.Status.PAUSED, PublishedAppsModel.Status.PLAN_ENDED,
                PublishedAppsModel.Status.TAKEN_DOWN, PublishedAppsModel.Status.LIVE, PublishedAppsModel.Status.LIVE),
            loaded(model).apps.map { it.status },
        )
        assertEquals(10, loaded(model).limit)
        assertEquals(null, loaded(model).apps[4].url)
        // A taken-down app is only looked at.
        assertEquals(listOf(true, true, true, false, true, true), loaded(model).apps.map { it.canChange })

        backend.reply = { PublishReply(200, account(emptyList())) }
        model.load()
        assertTrue(loaded(model).apps.isEmpty())

        backend.reply = { PublishReply(200, account(emptyList(), canPublish = false, limit = 0)) }
        model.load()
        assertEquals(PublishedAppsModel.State.NoSubscription, model.state.value)

        // The plan ended, the apps are still the owner's to pause and delete.
        backend.reply = { PublishReply(200, account(listOf(app("c", "paused", "plan")), canPublish = false, limit = 0)) }
        model.load()
        assertEquals(false, loaded(model).canPublish)

        backend.reply = { PublishReply(404, error("not_found", "Publishing is not available.")) }
        model.load()
        assertTrue(model.state.value is PublishedAppsModel.State.Unavailable)
        backend.reply = { null }
        model.load()
        assertTrue((model.state.value as PublishedAppsModel.State.Unavailable).message.isNotBlank())
    }

    @Test fun anActionMarksTheRowBusyThenUpdatesIt() = runBlocking {
        val release = CompletableDeferred<Unit>()
        val entered = CompletableDeferred<Unit>()
        val backend = Backend { call ->
            if (call.method == "GET") PublishReply(200, account(listOf(app("a"), app("b"))))
            else { entered.complete(Unit); release.await(); PublishReply(200, app("a", "paused", "owner")) }
        }
        val model = model(backend)
        model.load()

        val pausing = async(Dispatchers.Default) { model.pause("a") }
        withTimeout(5_000) { entered.await() }
        assertEquals(setOf("a"), model.busy.value)
        // A second tap on the same row while it works does nothing.
        withTimeout(5_000) { model.pause("a") }
        release.complete(Unit)
        withTimeout(5_000) { pausing.await() }

        assertTrue(model.busy.value.isEmpty())
        assertEquals(PublishedAppsModel.Status.PAUSED, loaded(model).apps[0].status)
        assertEquals(PublishedAppsModel.Status.LIVE, loaded(model).apps[1].status)
        assertEquals(1, backend.calls.count { it == "POST /v1/apps/a/pause" })

        backend.reply = { PublishReply(200, app("a")) }
        model.resume("a")
        assertEquals(PublishedAppsModel.Status.LIVE, loaded(model).apps[0].status)
    }

    @Test fun aFailedActionLeavesTheRowAsItWasAndSaysWhy() = runBlocking {
        val backend = Backend { call ->
            when {
                call.method == "GET" -> PublishReply(200, account(listOf(app("a"), app("gone"))))
                call.path.contains("/gone/") -> PublishReply(404, error("not_found", "No such app."))
                call.path.endsWith("/pause") -> PublishReply(409, error("deploy_in_progress", "This app is being published. Try again shortly."))
                else -> null
            }
        }
        val model = model(backend)
        model.load()
        val before = loaded(model).apps

        model.pause("a")
        assertEquals(before, loaded(model).apps)
        assertEquals("This app is being published. Try again shortly.", model.rowError.value["a"])
        assertTrue(model.busy.value.isEmpty())

        // A row for an app the agent deleted meanwhile: a message, not a crash.
        model.pause("gone")
        assertEquals("No such app.", model.rowError.value["gone"])

        // Offline.
        model.resume("a")
        assertTrue(model.rowError.value.getValue("a").isNotBlank())
        assertEquals(before, loaded(model).apps)

        // A refresh that no longer has the app drops its message with it.
        backend.reply = { PublishReply(200, account(listOf(app("a")))) }
        model.load()
        assertEquals(setOf("a"), model.rowError.value.keys)
    }

    @Test fun deleteAsksThroughTheSheetThenRemovesTheRowAndItsFolderRecords() = runBlocking {
        val backend = Backend { call ->
            if (call.method == "GET") PublishReply(200, account(listOf(app("a"), app("b")))) else PublishReply(200, """{"deleted":true}""")
        }
        val links = PublishedAppLinks(null).apply {
            set("a", "chat-1", "/var/senko/workspace/trip")
            set("a", "chat-2", "/var/senko/workspace/copy")
            set("b", "chat-1", "/var/senko/workspace/other")
        }
        val asked = ArrayList<PublishConsentRequest>()
        var answer = PublishConsentAnswer.CANCELLED
        val model = model(backend, links, ask = { asked.add(it); answer })
        model.load()

        // Cancel: nothing deleted, nothing said.
        model.delete("a")
        assertEquals(2, loaded(model).apps.size)
        assertTrue(model.rowError.value.isEmpty())
        assertTrue(backend.calls.none { it.startsWith("DELETE") })

        answer = PublishConsentAnswer.ACCEPTED
        model.delete("a")
        assertEquals(listOf("b"), loaded(model).apps.map { it.id })
        assertEquals(PublishConsentRequest.Kind.DELETE, asked.last().kind)
        assertEquals("https://a.apps.example", asked.last().url)
        assertEquals(emptyMap<String, String>(), links.all("chat-2"))
        assertEquals(mapOf("/var/senko/workspace/other" to "b"), links.all("chat-1"))
    }

    @Test fun aRefusedDeleteKeepsTheRow() = runBlocking {
        val backend = Backend { call ->
            if (call.method == "GET") PublishReply(200, account(listOf(app("a"))))
            else PublishReply(403, error("blocked", "This app was taken down and cannot be changed."))
        }
        val model = model(backend)
        model.load()
        model.delete("a")
        assertEquals(listOf("a"), loaded(model).apps.map { it.id })
        assertEquals("This app was taken down and cannot be changed.", model.rowError.value["a"])

        val unlocked = model(backend, ask = { PublishConsentAnswer.NEEDS_SCREEN_LOCK })
        unlocked.load()
        unlocked.delete("a")
        assertTrue(unlocked.rowError.value.getValue("a").startsWith("Set a screen lock"))
        if (backend.calls.count { it.startsWith("DELETE") } != 1) fail("Only the accepted delete may reach the backend")
    }
}
