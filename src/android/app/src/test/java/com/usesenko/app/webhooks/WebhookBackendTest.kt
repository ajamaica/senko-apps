package com.usesenko.app.webhooks

import com.usesenko.app.publish.PublishReply
import com.usesenko.app.testing.MemoryPreferences
import com.usesenko.app.webhooks.WebhookResult.Why
import kotlinx.coroutines.runBlocking
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test
import java.time.Instant

class WebhookBackendTest {
    private val id = "0b6f2a52-3c1d-4f0e-9a7b-1d2e3f405162"
    private val eventId = "7c9e6679-7425-40de-944b-e07fc1f90ae7"

    private class Sent(val method: String, val path: String, val fields: JSONObject?)

    private class Server(private val reply: PublishReply?) : WebhookTransport {
        val sent = mutableListOf<Sent>()
        override suspend fun call(method: String, path: String, fields: JSONObject?): PublishReply? {
            sent += Sent(method, path, fields)
            return reply
        }
    }

    private fun server(body: String, status: Int = 200) = Server(PublishReply(status, body))

    private fun assertSent(server: Server, method: String, path: String, fields: String? = null) {
        val sent = server.sent.single()
        assertEquals(method, sent.method)
        assertEquals(path, sent.path)
        if (fields == null) assertNull(sent.fields)
        else assertEquals(JSONObject(fields).entries(), sent.fields!!.entries())
    }

    private fun JSONObject.entries() = keys().asSequence().associateWith { get(it) }

    private fun <T> ok(result: WebhookResult<T>): T = (result as WebhookResult.Ok<T>).value

    private fun hook(extra: String = "") =
        """{"id":"$id","name":"Deploys","enabled":true,"created_at":"2026-12-24T10:00:00+00:00","last_event_at":null,"event_count":3$extra}"""

    private val remote = RemoteWebhook(id, "Deploys", true, "2026-12-24T10:00:00+00:00", null, 3, null)

    private fun event(receivedAt: String, extra: String = "") =
        """{"id":"$eventId","received_at":"$receivedAt","content_type":"application/json","size":7,"truncated":false$extra}"""

    @Test fun listReadsTheSubscriptionAndTheWebhooks() = runBlocking {
        val server = server("""{"subscriber":true,"webhooks":[${hook()}]}""")
        assertEquals(true to listOf(remote), ok(WebhookBackend(server).list()))
        assertSent(server, "GET", "/v1/webhooks")
    }

    @Test fun createSendsTheNameAndReadsTheUrl() = runBlocking {
        val server = server(hook(""","url":"https://api.senko.computer/hooks/t""""), 201)
        assertEquals(remote.copy(url = "https://api.senko.computer/hooks/t"), ok(WebhookBackend(server).create("Deploys")))
        assertSent(server, "POST", "/v1/webhooks", """{"name":"Deploys"}""")
    }

    @Test fun updateSendsOnlyWhatChanges() = runBlocking {
        val renamed = server(hook())
        assertEquals(remote, ok(WebhookBackend(renamed).update(id, "Deploys", null)))
        assertSent(renamed, "PATCH", "/v1/webhooks/$id", """{"name":"Deploys"}""")

        val paused = server(hook())
        WebhookBackend(paused).update(id, null, false)
        assertSent(paused, "PATCH", "/v1/webhooks/$id", """{"enabled":false}""")
    }

    @Test fun regenerateAsksForANewUrl() = runBlocking {
        val server = server(hook(""","url":"https://api.senko.computer/hooks/u""""))
        assertEquals("https://api.senko.computer/hooks/u", ok(WebhookBackend(server).regenerate(id)).url)
        assertSent(server, "POST", "/v1/webhooks/$id/regenerate")
    }

    @Test fun deleteNeedsNoAnswerBody() = runBlocking {
        val server = server("", 204)
        assertEquals(WebhookResult.Ok(Unit), WebhookBackend(server).delete(id))
        assertSent(server, "DELETE", "/v1/webhooks/$id")
    }

    @Test fun eventsReadTimesWithAndWithoutFractions() = runBlocking {
        val server = server(
            """{"events":[${event("2026-12-24T10:00:00.250000+00:00")},${event("2026-12-24T11:00:00+01:00")}]}""",
        )
        val events = ok(WebhookBackend(server).events(id))
        val ten = Instant.parse("2026-12-24T10:00:00Z").toEpochMilli()
        assertEquals(
            listOf(
                WebhookEvent(eventId, ten + 250, "application/json", 7, false, null),
                WebhookEvent(eventId, ten, "application/json", 7, false, null),
            ),
            events,
        )
        assertSent(server, "GET", "/v1/webhooks/$id/events")
    }

    @Test fun oneEventComesWithItsBody() = runBlocking {
        val server = server(event("2026-12-24T10:00:00Z", ""","body":"{\"a\":1}""""))
        assertEquals("{\"a\":1}", ok(WebhookBackend(server).event(id, eventId)).body)
        assertSent(server, "GET", "/v1/webhooks/$id/events/$eventId")
    }

    @Test fun aDeviceIsRegisteredForProduction() = runBlocking {
        val server = server("", 204)
        assertEquals(WebhookResult.Ok(Unit), WebhookBackend(server).registerDevice("tok"))
        assertSent(server, "PUT", "/v1/push/devices", """{"platform":"android","token":"tok","environment":"production"}""")
    }

    @Test fun aDeviceIsRemoved() = runBlocking {
        val server = server("", 204)
        assertEquals(WebhookResult.Ok(Unit), WebhookBackend(server).removeDevice("tok"))
        assertSent(server, "DELETE", "/v1/push/devices", """{"platform":"android","token":"tok"}""")
    }

    private fun storeWith(pushToken: String?) = WebhookOpenedStore(MemoryPreferences()).also { it.pushToken = pushToken }

    @Test fun aValidSessionPlansTheRemovalAndForgetsTheToken() {
        val store = storeWith("push")
        assertEquals(DeviceRemoval("push", "access"), takeDeviceRemoval(store, "access", stillValid = true))
        assertNull(store.pushToken)
    }

    @Test fun anExpiredAccessTokenPlansNoRemovalAndForgetsTheToken() {
        val store = storeWith("push")
        assertNull(takeDeviceRemoval(store, "access", stillValid = false))
        assertNull(store.pushToken)
    }

    @Test fun noSessionPlansNoRemovalAndForgetsTheToken() {
        val store = storeWith("push")
        assertNull(takeDeviceRemoval(store, null, stillValid = false))
        assertNull(store.pushToken)
    }

    @Test fun noPushTokenPlansNoRemoval() {
        val store = storeWith(null)
        assertNull(takeDeviceRemoval(store, "access", stillValid = true))
        assertNull(store.pushToken)
    }

    @Test fun everyRefusalMapsToItsReason() = runBlocking {
        fun error(code: String) = """{"error":{"code":"$code","message":"no"}}"""
        val cases = listOf(
            null to Why.OFFLINE,
            PublishReply(401, error("sign_in_required")) to Why.SIGNED_OUT,
            PublishReply(402, error("subscription_required")) to Why.SUBSCRIPTION,
            PublishReply(409, error("webhook_limit")) to Why.LIMIT,
            PublishReply(409, error("other")) to Why.SERVER,
            PublishReply(404, error("event_gone")) to Why.EVENT_GONE,
            PublishReply(404, error("webhook_not_found")) to Why.NOT_FOUND,
            PublishReply(404, "not json") to Why.NOT_FOUND,
            PublishReply(500, "") to Why.SERVER,
            PublishReply(200, "<html>") to Why.SERVER,
            PublishReply(200, "{}") to Why.SERVER,
        )
        cases.forEach { (reply, why) ->
            val backend = WebhookBackend(Server(reply))
            assertEquals("${reply?.status} ${reply?.body}", WebhookResult.Refused(why), backend.create("Deploys"))
        }
        assertEquals(WebhookResult.Refused(Why.OFFLINE), WebhookBackend(Server(null)).delete(id))
    }

    @Test fun anIdThatIsNotAUuidIsRefusedWithoutARequest() = runBlocking {
        val server = server(hook())
        val backend = WebhookBackend(server)
        val refused = WebhookResult.Refused(Why.NOT_FOUND)
        val bad = "../push/devices"
        assertEquals(refused, backend.update(bad, "x", null))
        assertEquals(refused, backend.regenerate(bad))
        assertEquals(refused, backend.delete(""))
        assertEquals(refused, backend.events("$id?x=1"))
        assertEquals(refused, backend.event(bad, eventId))
        assertEquals(refused, backend.event(id, bad))
        assertEquals(0, server.sent.size)
    }
}
