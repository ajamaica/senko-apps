package com.usesenko.app.provider.openai

import com.usesenko.app.data.model.LLMMessage
import com.usesenko.app.data.model.LLMModel
import com.usesenko.app.provider.SenkoUserAgent
import kotlinx.coroutines.runBlocking
import okhttp3.mockwebserver.MockResponse
import okhttp3.mockwebserver.MockWebServer
import org.json.JSONObject
import org.junit.After
import org.junit.Assert.*
import org.junit.Before
import org.junit.Test

class OpenAIHttpTransportTest {
    private lateinit var server: MockWebServer
    private val model = LLMModel("deployment", "Example", "test")

    @Before fun start() { server = MockWebServer().also { it.start() } }
    @After fun stop() { server.shutdown() }

    private fun provider(azure: Boolean = false) = OpenAIProvider(
        "key", model, server.url("/compatible/v1").toString(),
        extraHeaders = mapOf("X-Layer" to "constructor", "User-Agent" to "constructor-agent"),
        isAzure = azure, azureBase = server.url("/openai/v1?api-version=test").toString(),
        customUserAgent = "chosen-agent",
    )

    @Test fun `raw GET ignores supplied body and preserves caller agent and auth`() = runBlocking {
        server.enqueue(MockResponse().setResponseCode(207).setHeader("Content-Type", "application/custom").setBody("raw result"))
        val response = provider(true).rawPassthroughRequest("/jobs?q=1", "get",
            mapOf("User-Agent" to "caller-agent", "api-key" to "caller-key", "X-Layer" to "caller"),
            JSONObject().put("ignored", true))
        val request = server.takeRequest()
        assertEquals("/jobs?q=1", request.path)
        assertEquals("GET", request.method)
        assertEquals(0L, request.bodySize)
        assertEquals("caller-key", request.getHeader("api-key"))
        assertEquals("caller-agent", request.getHeader("User-Agent"))
        assertEquals("caller", request.getHeader("X-Layer"))
        assertEquals(207, response.status)
        assertEquals("application/custom", response.contentType)
        assertEquals("raw result", response.data.toString(Charsets.UTF_8))
        assertEquals(server.url("/jobs?q=1").toString(), response.url)
    }

    @Test fun `raw relative POST bypasses Azure and sends exact JSON media type`() = runBlocking {
        server.enqueue(MockResponse().setBody("ok"))
        val body = JSONObject().put("text", "🌸 世界")
        provider(true).rawPassthroughRequest("jobs", "post", emptyMap(), body)
        val request = server.takeRequest()
        assertEquals("/compatible/v1/jobs", request.path)
        assertEquals(body.toString(), request.body.readUtf8())
        assertEquals("application/json", request.getHeader("Content-Type"))
        assertEquals(body.toString().toByteArray(Charsets.UTF_8).size.toString(), request.getHeader("Content-Length"))
        assertEquals("constructor-agent", request.getHeader("User-Agent"))
    }

    @Test fun `raw default path observes absolute override but not modeled header overrides`() = runBlocking {
        server.enqueue(MockResponse().setBody("ok"))
        val provider = provider(true)
        provider.absoluteEndpointOverride = "/raw-default"
        provider.chatExtraHeaders = mapOf("X-Layer" to "chat")
        provider.imageExtraHeaders = mapOf("X-Layer" to "image")
        provider.rawPassthroughRequest(null, "GET", emptyMap(), null)
        val request = server.takeRequest()
        assertEquals("/raw-default", request.path)
        assertEquals("constructor", request.getHeader("X-Layer"))
    }

    @Test fun `invalid raw method-body pairing fails before OAuth token retrieval`() = runBlocking {
        var tokens = 0
        val provider = OpenAIProvider.oauthOpenAICompat({ tokens++; "token" }, model, server.url("/v1").toString())
        val error = runCatching { provider.rawPassthroughRequest("/jobs", "POST", emptyMap(), null) }.exceptionOrNull()
        assertTrue(error is IllegalArgumentException)
        assertEquals(0, tokens)
        assertEquals(0, server.requestCount)
    }

    @Test fun `managed accounts still reject passthrough before token retrieval`() = runBlocking {
        var tokens = 0
        val provider = OpenAIProvider.oauthOpenAICompat({ tokens++; "token" }, model, server.url("/v1").toString(), true)
        val error = runCatching { provider.rawPassthroughRequest("/jobs", "GET", emptyMap(), null) }.exceptionOrNull()
        assertEquals("Custom endpoints are unavailable for Senko access.", error?.message)
        assertEquals(0, tokens)
        assertEquals(0, server.requestCount)
    }

    @Test fun `image generation uses shared Azure route and image-specific headers`() = runBlocking {
        server.enqueue(MockResponse().setResponseCode(503).setBody("unavailable"))
        val provider = provider(true)
        provider.imageExtraHeaders = mapOf("X-Layer" to "image", "User-Agent" to "ignored")
        provider.chatExtraHeaders = mapOf("X-Layer" to "chat")
        assertNotNull(runCatching { provider.generateImage("hello 世界") }.exceptionOrNull())
        val request = server.takeRequest()
        assertEquals("/openai/deployments/deployment/images/generations?api-version=test", request.path)
        assertEquals("key", request.getHeader("api-key"))
        assertEquals("image", request.getHeader("X-Layer"))
        assertEquals("chosen-agent", request.getHeader("User-Agent"))
        assertEquals("application/json", request.getHeader("Content-Type"))
        assertEquals("hello 世界", JSONObject(request.body.readUtf8()).getString("prompt"))
    }

    @Test fun `image edit honors absolute override and retains multipart boundary`() = runBlocking {
        server.enqueue(MockResponse().setResponseCode(503).setBody("unavailable"))
        val provider = provider(true)
        provider.absoluteEndpointOverride = "/edit-here?mode=test"
        provider.imagePathOverride = "/ignored"
        provider.imageExtraHeaders = mapOf("X-Layer" to "image")
        assertNotNull(runCatching { provider.editImage("edit",
            listOf(LLMMessage.ImagePart(byteArrayOf(1, 2, 3), "image/png"))) }.exceptionOrNull())
        val request = server.takeRequest()
        assertEquals("/edit-here?mode=test", request.path)
        assertEquals("key", request.getHeader("api-key"))
        assertEquals("image", request.getHeader("X-Layer"))
        val contentType = request.getHeader("Content-Type")!!
        assertTrue(contentType.startsWith("multipart/form-data; boundary="))
        val body = request.body.readUtf8()
        assertTrue(body.contains("--${contentType.substringAfter("boundary=")}"))
        assertTrue(body.contains("filename=\"image0.png\""))
    }

    @Test fun `text request sends bare JSON type and actual UTF-8 byte count`() = runBlocking {
        server.enqueue(MockResponse().setBody("ok"))
        val provider = OpenAIProvider("key", model, server.url("/v1").toString())
        val payload = "{\"text\":\"🌸 世界\"}"
        val request = provider.buildRequest(payload)
        okhttp3.OkHttpClient().newCall(request).execute().close()
        val recorded = server.takeRequest()
        assertEquals("/v1/chat/completions", recorded.path)
        assertEquals(payload, recorded.body.readUtf8())
        assertEquals("application/json", recorded.getHeader("Content-Type"))
        assertEquals(payload.toByteArray(Charsets.UTF_8).size.toString(), recorded.getHeader("Content-Length"))
        assertEquals(SenkoUserAgent.DEFAULT, recorded.getHeader("User-Agent"))
    }
}
