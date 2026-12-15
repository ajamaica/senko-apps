package com.usesenko.app.provider.openai

import com.usesenko.app.data.model.LLMModel
import com.usesenko.app.provider.SenkoUserAgent
import kotlinx.coroutines.runBlocking
import okhttp3.MultipartBody
import okhttp3.Request
import okio.Buffer
import org.junit.Assert.*
import org.junit.Test

class OpenAIHttpRequestsTest {
    private val model = LLMModel("deployment", "Example", "test")
    private val url = "https://relay.test/v1"
    private val payload = "{\"text\":\"hello 世界 🌸\"}"

    private fun text(request: Request) = Buffer().also { request.body!!.writeTo(it) }.readUtf8()

    @Test fun `JSON bytes have a bare media type and repeatable exact UTF-8 length`() {
        val body = OpenAIHttpRequests.jsonBody(payload)
        assertEquals("application/json", body.contentType().toString())
        assertEquals(payload.toByteArray(Charsets.UTF_8).size.toLong(), body.contentLength())
        repeat(2) { assertEquals(payload, Buffer().also(body::writeTo).readUtf8()) }
        assertFalse(body.isOneShot())
    }

    @Test fun `Chat and Responses preserve body text without reparsing`() = runBlocking {
        for (responses in listOf(false, true)) {
            val provider = OpenAIProvider("key", model, url, useResponsesAPI = responses)
            val request = provider.buildRequest(payload)
            assertEquals("$url/${if (responses) "responses" else "chat/completions"}", request.url.toString())
            assertEquals("POST", request.method)
            assertEquals("Bearer key", request.header("Authorization"))
            assertEquals("application/json", request.header("Content-Type"))
            assertEquals("application/json", request.body!!.contentType().toString())
            assertEquals(payload, text(request))
        }
    }

    @Test fun `caller headers override constructor headers and auth case insensitively`() = runBlocking {
        val provider = OpenAIProvider("key", model, url, extraHeaders = mapOf("Authorization" to "constructor",
            "X-Value" to "old", "Content-Type" to "application/constructor", "User-Agent" to "constructor-agent"),
            customUserAgent = "  chosen-agent  ")
        provider.chatExtraHeaders = mapOf("authorization" to "caller", "x-value" to "new",
            "content-type" to "application/caller", "user-agent" to "caller-agent")
        val request = provider.buildRequest(payload)
        assertEquals(listOf("caller"), request.headers.values("Authorization"))
        assertEquals(listOf("new"), request.headers.values("X-Value"))
        assertEquals("application/caller", request.header("Content-Type"))
        assertEquals("chosen-agent", request.header("User-Agent"))
    }

    @Test fun `blank custom agent uses app identity after header overrides`() = runBlocking {
        val provider = OpenAIProvider("key", model, url, extraHeaders = mapOf("User-Agent" to "constructor"),
            customUserAgent = " ")
        provider.chatExtraHeaders = mapOf("User-Agent" to "caller")
        assertEquals(SenkoUserAgent.DEFAULT, provider.buildRequest(payload).header("User-Agent"))
    }

    @Test fun `empty API keys omit auth for ordinary and Azure requests`() = runBlocking {
        for (azure in listOf(false, true)) {
            val request = OpenAIProvider("", model, url, isAzure = azure).buildRequest(payload)
            assertNull(request.header("Authorization"))
            assertNull(request.header("api-key"))
        }
    }

    @Test fun `Azure chooses deployment URL and api key while explicit path overrides it`() = runBlocking {
        val provider = OpenAIProvider("key", model, url, isAzure = true,
            azureBase = "https://azure.test/openai/v1?api-version=preview")
        val request = provider.buildRequest(payload)
        assertEquals("https://azure.test/openai/deployments/deployment/chat/completions?api-version=preview", request.url.toString())
        assertEquals("key", request.header("api-key"))
        assertNull(request.header("Authorization"))
        provider.absoluteEndpointOverride = "/custom?key=value"
        assertEquals("https://relay.test/custom?key=value", provider.buildRequest(payload).url.toString())
    }

    @Test fun `mutable model and header overrides are read on each request`() = runBlocking {
        val provider = OpenAIProvider("key", model, url, isAzure = true, azureBase = "https://azure.test")
        provider.buildRequest(payload)
        provider.model = model.copy(id = "next")
        provider.chatExtraHeaders = mapOf("X-Turn" to "second")
        val request = provider.buildRequest(payload)
        assertEquals("https://azure.test/openai/deployments/next/chat/completions", request.url.toString())
        assertEquals("second", request.header("X-Turn"))
    }

    @Test fun `compatible OAuth obtains a fresh token and stays on the configured Chat route`() = runBlocking {
        var calls = 0
        val provider = OpenAIProvider.oauthOpenAICompat({ "token-${++calls}" }, model, url)
        val first = provider.buildRequest(payload)
        val second = provider.buildRequest(payload)
        assertEquals(2, calls)
        assertEquals("$url/chat/completions", second.url.toString())
        assertEquals("Bearer token-1", first.header("Authorization"))
        assertEquals("Bearer token-2", second.header("Authorization"))
        assertNull(second.header("Originator"))
    }

    @Test fun `token failure propagates before request construction`() = runBlocking {
        val expected = IllegalStateException("refresh failed")
        val provider = OpenAIProvider.oauthOpenAICompat({ throw expected }, model, "invalid-base")
        val error = runCatching { provider.buildRequest(payload) }.exceptionOrNull()
        assertSame(expected, error)
    }

    @Test fun `Codex keeps fixed endpoint fingerprint and mutable account identity`() = runBlocking {
        val provider = OpenAIProvider(oauthTokenProvider = { "token" }, model = model, codexAccountId = "first")
        provider.absoluteEndpointOverride = "/ignored"
        provider.chatExtraHeaders = mapOf("Authorization" to "ignored", "Version" to "ignored")
        val request = provider.buildRequest(payload)
        assertEquals("https://chatgpt.com/backend-api/codex/responses", request.url.toString())
        assertEquals("Bearer token", request.header("Authorization"))
        assertEquals("responses=experimental", request.header("Openai-Beta"))
        assertEquals("codex_cli_rs", request.header("Originator"))
        assertEquals("codex_cli_rs/${request.header("Version")} (Android; arm64)", request.header("User-Agent"))
        assertEquals("first", request.header("Chatgpt-Account-Id"))
        assertNull(request.header("Content-Type")) // OkHttp adds it from the body when sending.
        assertEquals("application/json", request.body!!.contentType().toString())
        assertEquals(payload, text(request))
        provider.codexAccountId = "second"
        assertEquals("second", provider.buildRequest(payload).header("Chatgpt-Account-Id"))
    }

    @Test fun `Codex factory ignores generic headers and honors only explicit agent customization`() {
        val factory = OpenAIHttpRequests(true, mapOf("Version" to "ignored", "Authorization" to "ignored"), "  custom  ")
        val request = factory.codex(payload, "", "test-version", null)
        assertEquals("Bearer", request.header("Authorization"))
        assertEquals("test-version", request.header("Version"))
        assertEquals("custom", request.header("User-Agent"))
        assertNull(request.header("api-key"))
        assertNull(request.header("Chatgpt-Account-Id"))
    }

    @Test fun `multipart preserves its body content type and caller header priority`() {
        val factory = OpenAIHttpRequests(false, emptyMap(), null)
        val body = MultipartBody.Builder().setType(MultipartBody.FORM).addFormDataPart("prompt", "edit").build()
        val request = factory.post(url, body, "key", emptyMap(), json = false)
        assertSame(body, request.body)
        assertNull(request.header("Content-Type"))
        assertTrue(request.body!!.contentType().toString().startsWith("multipart/form-data; boundary="))
        val override = factory.post(url, body, "key", mapOf("Content-Type" to "custom/type"), json = false)
        assertEquals("custom/type", override.header("Content-Type"))
    }

    @Test fun `raw header assembly leaves caller agent intact`() {
        val factory = OpenAIHttpRequests(false, mapOf("User-Agent" to "constructor"), "ignored-custom")
        val request = factory.finish(Request.Builder().url(url).get(), "key",
            mapOf("User-Agent" to "caller", "Authorization" to "override"), json = true, brandedUserAgent = false)
        assertEquals("caller", request.header("User-Agent"))
        assertEquals("override", request.header("Authorization"))
        assertNull(request.body)
    }
}
