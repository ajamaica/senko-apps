package com.usesenko.app.publish

import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.async
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.withTimeout
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Test
import java.util.concurrent.atomic.AtomicInteger

class PublishFromPreviewTest {
    private val folder = "/var/senko/workspace/trip"
    private val deployed = """{"id":"app-1","url":"https://trip-x.apps.example","status":"active"}"""
    private fun account(apps: String = "") =
        """{"apps":[$apps],"limit":10,"terms_version":"2026-11","terms_accepted":true,"can_publish":true}"""

    private class Backend(private val reply: (PublishCall) -> PublishReply?) : PublishTransport {
        val calls = java.util.Collections.synchronizedList(ArrayList<PublishCall>())
        override suspend fun send(call: PublishCall): PublishReply? { calls.add(call); return reply(call) }
        fun deploys() = calls.filter { it.path == "/v1/apps/deploy" }
    }

    private val working = Backend { call -> if (call.method == "GET") PublishReply(200, account()) else PublishReply(200, deployed) }

    private fun environment(
        backend: Backend = working, links: PublishedAppLinks = PublishedAppLinks(null),
        ask: suspend (PublishConsentRequest) -> PublishConsentAnswer = { PublishConsentAnswer.ACCEPTED },
    ) = PublishEnvironment("chat-1", PublishBackend(backend), links, { PublishFixtures.opened("plain") }, ask, inFlight = PublishInFlight())

    @Test fun aPageDirectlyInARootOrOutsideTheChatsFilesHasNoPublishItem() {
        val mounts = listOf(
            "/var/senko/workspace" to "/data/files/senko-sessions/s/workspace",
            "/var/senko/shared" to "/data/files/senko-global/shared",
            "/var/senko/mounts/vault" to "/storage/vault",
        )
        fun folderOf(file: String) = PublishFromPreview.guestFolder(mounts, file)
        assertEquals("/var/senko/workspace/trip", folderOf("/data/files/senko-sessions/s/workspace/trip/index.html"))
        assertEquals("/var/senko/workspace/trip/pages", folderOf("/data/files/senko-sessions/s/workspace/trip/pages/about.html"))
        assertEquals("/var/senko/mounts/vault/site", folderOf("/storage/vault/site/index.html"))
        // Too wide to be one app: the file sits in a root, or at the top of a mount.
        assertNull(folderOf("/data/files/senko-sessions/s/workspace/index.html"))
        assertNull(folderOf("/data/files/senko-global/shared/index.html"))
        assertNull(folderOf("/storage/vault/index.html"))
        // Not the chat's files at all.
        assertNull(folderOf("/data/files/senko-sessions/other/workspace/trip/index.html"))
        assertNull(folderOf("/data/files/senko-sessions/s/workspacex/trip/index.html"))
        assertNull(folderOf("/data/files/senko-global/memory/notes/index.html"))

        val hidden = PublishFromPreview(null, environment())
        assertEquals(PublishFromPreview.State.Hidden, hidden.state.value)
        runBlocking { hidden.publish() }
        assertEquals(PublishFromPreview.State.Hidden, hidden.state.value)
        assertTrue(working.calls.isEmpty())
    }

    @Test fun publishShowsTheSheetThenTheAddress() = runBlocking {
        val asked = ArrayList<PublishConsentRequest>()
        val links = PublishedAppLinks(null)
        val model = PublishFromPreview(folder, environment(links = links, ask = { asked.add(it); PublishConsentAnswer.ACCEPTED }))
        assertEquals(PublishFromPreview.State.CanPublish, model.state.value)

        model.publish()

        assertEquals(PublishFromPreview.State.Done("https://trip-x.apps.example"), model.state.value)
        assertEquals(PublishConsentRequest.Kind.PUBLISH, asked.single().kind)
        assertEquals("app-1", links.appId("chat-1", folder))
        model.dismissResult()
        assertEquals(PublishFromPreview.State.Published("https://trip-x.apps.example"), model.state.value)
        assertEquals("https://trip-x.apps.example", model.link())
    }

    @Test fun cancelGoesBackToPublishAndSaysNothing() = runBlocking {
        val model = PublishFromPreview(folder, environment(ask = { PublishConsentAnswer.CANCELLED }))
        model.publish()
        assertEquals(PublishFromPreview.State.CanPublish, model.state.value)
        assertTrue(working.deploys().isEmpty())
    }

    @Test fun anUpdateShowsNoSheet() = runBlocking {
        val links = PublishedAppLinks(null).apply { set("app-1", "chat-1", folder) }
        val model = PublishFromPreview(folder, environment(links = links, ask = { fail("no sheet for an update"); PublishConsentAnswer.CANCELLED }))
        // The address was never seen on this device; the menu still knows the folder is published.
        assertEquals(PublishFromPreview.State.Published(null), model.state.value)

        model.publish()

        // An update of a folder that was already published says "Updated", not "Published".
        assertEquals(PublishFromPreview.State.Done("https://trip-x.apps.example", updated = true), model.state.value)
        assertEquals("app-1", working.deploys().single().fields!!.getString("app_id"))
    }

    @Test fun aFirstPublishSaysPublishedAndTheNextOneUpdated() = runBlocking {
        val model = PublishFromPreview(folder, environment())
        model.publish()
        assertEquals(PublishFromPreview.State.Done("https://trip-x.apps.example", updated = false), model.state.value)
        // Straight from the result bar, without closing it first.
        model.publish()
        assertEquals(PublishFromPreview.State.Done("https://trip-x.apps.example", updated = true), model.state.value)
    }

    @Test fun aFolderWhoseAppWasDeletedElsewhereIsPublishedAnew() = runBlocking {
        val backend = Backend { call ->
            when {
                call.method == "GET" -> PublishReply(200, account())
                call.fields!!.isNull("app_id") -> PublishReply(200, deployed)
                else -> PublishReply(404, """{"error":{"code":"not_found","type":"senko_error","message":"No such app."}}""")
            }
        }
        val links = PublishedAppLinks(null).apply { set("gone", "chat-1", folder) }
        val model = PublishFromPreview(folder, environment(backend, links))
        model.publish()
        assertEquals(PublishFromPreview.State.Done("https://trip-x.apps.example", updated = false), model.state.value)
    }

    @Test fun tryAgainRunsTheSamePublishAgain() = runBlocking {
        var refuse = true
        val sheets = AtomicInteger()
        val backend = Backend { call ->
            when {
                call.method == "GET" -> PublishReply(200, account())
                refuse -> PublishReply(500, "")
                else -> PublishReply(200, deployed)
            }
        }
        val model = PublishFromPreview(folder, environment(backend, ask = { sheets.incrementAndGet(); PublishConsentAnswer.ACCEPTED }))
        model.publish()
        assertTrue(model.state.value is PublishFromPreview.State.Failed)

        refuse = false
        model.publish()

        assertEquals(PublishFromPreview.State.Done("https://trip-x.apps.example", updated = false), model.state.value)
        // The same publish: the same folder, asked about again as any first publish is.
        assertEquals(2, backend.deploys().size)
        assertEquals(2, sheets.get())

        // And a failed update tried again is still an update.
        refuse = true
        model.publish()
        assertEquals(true, (model.state.value as PublishFromPreview.State.Failed).published)
        refuse = false
        model.publish()
        assertEquals(PublishFromPreview.State.Done("https://trip-x.apps.example", updated = true), model.state.value)
    }

    @Test fun aSecondTapWhileOnePublishRunsDoesNothing() = runBlocking {
        val sheets = AtomicInteger()
        val tap = CompletableDeferred<PublishConsentAnswer>()
        val shown = CompletableDeferred<Unit>()
        val model = PublishFromPreview(folder, environment(ask = { sheets.incrementAndGet(); shown.complete(Unit); tap.await() }))

        val first = async(Dispatchers.Default) { model.publish() }
        withTimeout(5_000) { shown.await() }
        assertEquals(PublishFromPreview.State.Working(updating = false), model.state.value)
        withTimeout(5_000) { model.publish() }
        assertEquals(PublishFromPreview.State.Working(updating = false), model.state.value)

        tap.complete(PublishConsentAnswer.ACCEPTED)
        withTimeout(5_000) { first.await() }
        assertEquals(1, sheets.get())
        assertEquals(1, working.deploys().size)
        assertTrue(model.state.value is PublishFromPreview.State.Done)
    }

    @Test fun aFailureShowsTheBackendsOwnMessageAndKeepsTheRightMenu() = runBlocking {
        val refusing = Backend { call ->
            if (call.method == "GET") PublishReply(200, account())
            else PublishReply(400, """{"error":{"code":"bad_import","type":"senko_error","message":"worker.js may import only from cloudflare:workers."}}""")
        }
        val fresh = PublishFromPreview(folder, environment(refusing))
        fresh.publish()
        assertEquals(PublishFromPreview.State.Failed("worker.js may import only from cloudflare:workers.", published = false), fresh.state.value)
        fresh.dismissResult()
        assertEquals(PublishFromPreview.State.CanPublish, fresh.state.value)

        val links = PublishedAppLinks(null).apply { set("app-1", "chat-1", folder, "https://trip-x.apps.example") }
        val offline = PublishFromPreview(folder, environment(Backend { null }, links))
        offline.publish()
        val failed = offline.state.value as PublishFromPreview.State.Failed
        assertTrue(failed.published)
        assertTrue(failed.message.isNotBlank())
        offline.dismissResult()
        assertEquals(PublishFromPreview.State.Published("https://trip-x.apps.example"), offline.state.value)
        // The address is known without asking the backend, which could not answer anyway.
        assertEquals("https://trip-x.apps.example", offline.link())
    }

    @Test fun anAddressNeverSeenHereIsLookedUpOnce() = runBlocking {
        val listed = account("""{"id":"app-1","name":"Trip","url":"https://trip-x.apps.example","status":"active","paused_reason":null,"updated_at":"t"}""")
        val backend = Backend { PublishReply(200, listed) }
        val links = PublishedAppLinks(null).apply { set("app-1", "chat-1", folder) }
        val model = PublishFromPreview(folder, environment(backend, links))
        assertEquals("https://trip-x.apps.example", model.link())
        assertEquals("https://trip-x.apps.example", model.link())
        assertEquals(1, backend.calls.size)
    }
}
