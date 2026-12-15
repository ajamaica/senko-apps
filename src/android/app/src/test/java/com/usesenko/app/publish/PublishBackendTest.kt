package com.usesenko.app.publish

import kotlinx.coroutines.runBlocking
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Test
import java.io.ByteArrayOutputStream
import java.util.Base64

class PublishBackendTest {
    private val sent = ArrayList<PublishCall>()

    private fun backend(status: Int, body: String) = PublishBackend { call -> sent.add(call); PublishReply(status, body) }

    private fun failure(block: suspend () -> Unit): PublishException {
        try { runBlocking { block() } } catch (e: PublishException) { return e }
        fail("Expected a failure"); throw AssertionError()
    }

    private fun error(code: String, message: String = "Why.") =
        """{"error":{"code":"$code","type":"senko_error","message":"$message"}}"""

    @Test fun listReadsTheAccountState() = runBlocking {
        val list = backend(200, """{"apps":[{"id":"a","name":"Trip","url":"https://Trip-x.apps.example","status":"active"},
            {"id":"b","name":"Draft","url":null,"status":"active"}],
            "limit":10,"terms_version":"2026-11","terms_accepted":true,"can_publish":true}""").list()
        assertEquals("GET", sent.single().method)
        assertEquals("/v1/apps", sent.single().path)
        assertEquals(10, list.limit)
        assertTrue(list.canPublish && list.termsAccepted)
        assertEquals("a", list.find("a")!!.getString("id"))
        assertEquals("a", list.find("https://trip-x.apps.example/")!!.getString("id"))
        assertEquals("a", list.find("trip-x.apps.example")!!.getString("id"))
        assertEquals("a", list.find("https://TRIP-x.apps.example/some/page?x=1#top")!!.getString("id"))
        assertEquals("a", list.find("trip-x.apps.example?x=1")!!.getString("id"))
        // A host that only starts the same, and an id in another case, are other things.
        assertNull(list.find("https://trip-x.apps.example.evil.test/"))
        assertNull(list.find("https://evil.test/trip-x.apps.example"))
        assertEquals("b", list.find("b")!!.getString("id"))
        assertNull(list.find("B"))
        // An app whose first deploy failed has no URL yet; "null" must not find it.
        assertNull(list.find("null"))
        assertNull(list.find(""))
    }

    @Test fun eachEndpointUsesItsMethodPathAndTimeout() = runBlocking {
        val backend = backend(200, """{"id":"a","url":"https://x","status":"active","errors":[{"t":1}],"deleted":true}""")
        backend.acceptTerms()
        backend.deploy(null, "Trip", listOf("Old"), listOf(PublishFile("index.html", "hi".toByteArray())))
        backend.pause("a"); backend.resume("a"); backend.delete("a")
        assertEquals(1, backend.errors("a").length())
        assertEquals(
            listOf("POST /v1/apps/terms", "POST /v1/apps/deploy", "POST /v1/apps/a/pause", "POST /v1/apps/a/resume",
                "DELETE /v1/apps/a", "GET /v1/apps/a/errors"),
            sent.map { "${it.method} ${it.path}" },
        )
        assertEquals("2026-11", sent[0].fields!!.getString("version"))
        assertEquals(130L, sent[1].timeoutSeconds)
        assertTrue(sent[1].fields!!.isNull("app_id"))
        assertEquals(30L, sent[2].timeoutSeconds)
    }

    @Test fun aDeployBodyIsTheJsonTheBackendExpects() {
        val files = listOf(
            PublishFile("index.html", "<p>\"hi\"</p>".toByteArray()),
            PublishFile("img/big.bin", ByteArray(100_001) { (it % 251).toByte() }),
            PublishFile("empty.txt", ByteArray(0)),
        )
        val fields = JSONObject().put("app_id", JSONObject.NULL).put("name", "Trip \"planner\"").put("delete_classes", org.json.JSONArray(listOf("Old")))
        val call = PublishCall("POST", "/v1/apps/deploy", fields, files)
        val written = ByteArrayOutputStream().also(call::writeTo).toByteArray()

        assertEquals(written.size.toLong(), call.contentLength())
        val body = JSONObject(String(written, Charsets.UTF_8))
        assertTrue(body.isNull("app_id"))
        assertEquals("Trip \"planner\"", body.getString("name"))
        assertEquals("Old", body.getJSONArray("delete_classes").getString(0))
        val sentFiles = body.getJSONArray("files")
        assertEquals(3, sentFiles.length())
        files.forEachIndexed { index, file ->
            val item = sentFiles.getJSONObject(index)
            assertEquals(file.path, item.getString("path"))
            assertTrue(file.data.contentEquals(Base64.getDecoder().decode(item.getString("base64"))))
        }

        val small = PublishCall("POST", "/v1/apps/terms", JSONObject().put("version", "2026-11"))
        val smallBody = ByteArrayOutputStream().also(small::writeTo).toByteArray()
        assertEquals(smallBody.size.toLong(), small.contentLength())
        assertEquals("2026-11", JSONObject(String(smallBody)).getString("version"))
    }

    @Test fun repliesMapToTheContractsExitStatuses() {
        fun deploy(status: Int, body: String) = failure { backend(status, body).deploy("a", "n", emptyList(), emptyList()) }
        for (code in listOf("subscription_required", "terms_required", "blocked", "app_limit", "not_found")) {
            assertEquals(code, 6, deploy(403, error(code)).exit)
            assertEquals(code, deploy(403, error(code)).code)
        }
        assertEquals(8, deploy(409, error("deploy_in_progress")).exit)
        deploy(400, error("bad_import", "worker.js may not import that.")).let {
            assertEquals(7, it.exit); assertEquals("bad_import", it.code); assertEquals("worker.js may not import that.", it.message)
        }
        assertEquals(7, deploy(413, error("too_large")).exit)
        assertEquals(7, deploy(409, error("republish_required")).exit)
        assertEquals(9, deploy(502, error("publish_failed")).exit)
        deploy(500, "<html>oops</html>").let { assertEquals(9, it.exit); assertEquals("publish_failed", it.code) }
        deploy(401, error("unauthorized")).let { assertEquals(5, it.exit); assertEquals("unavailable", it.code) }
        deploy(200, "not json").let { assertEquals(9, it.exit) }
    }

    @Test fun noReplyOrPublishingOffIsUnavailable() {
        val offline = PublishBackend { null }
        assertEquals("unavailable", failure { offline.list() }.code)
        assertEquals(5, failure { offline.deploy(null, "n", emptyList(), emptyList()) }.exit)
        failure { backend(404, error("not_found", "Publishing is not available.")).list() }.let {
            assertEquals("unavailable", it.code); assertEquals(5, it.exit)
        }
        // A 404 anywhere else is an app that is not there.
        assertEquals(6, failure { backend(404, error("not_found")).pause("a") }.exit)
    }
}
