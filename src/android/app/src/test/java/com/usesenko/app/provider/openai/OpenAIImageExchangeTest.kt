package com.usesenko.app.provider.openai

import com.usesenko.app.data.model.LLMError
import com.usesenko.app.data.model.LLMMessage
import com.usesenko.app.data.model.LLMModel
import kotlinx.coroutines.runBlocking
import okhttp3.mockwebserver.MockResponse
import okhttp3.mockwebserver.MockWebServer
import okhttp3.mockwebserver.SocketPolicy
import org.json.JSONObject
import org.junit.After
import org.junit.Assert.*
import org.junit.Before
import org.junit.Test

class OpenAIImageExchangeTest {
    private lateinit var server: MockWebServer
    private lateinit var provider: OpenAIProvider
    private val image = LLMMessage.ImagePart(byteArrayOf(1, 2, 3), "image/png")
    @Before fun start() {
        server = MockWebServer().also { it.start() }
        provider = OpenAIProvider("key", LLMModel.gpt4oMini, server.url("/v1").toString())
    }
    @After fun stop() { server.shutdown() }
    private fun success() = MockResponse().setBody("""{"data":[]}""")
    private suspend fun invoke(edit: Boolean) = if (edit) provider.editImage("prompt", listOf(image), n = 2)
        else provider.generateImage("prompt", n = 2)

    @Test fun `generation retries once and preserves all other JSON fields`() = runBlocking {
        provider.imageExtraBody = mapOf("model" to "wrong", "custom" to true)
        server.enqueue(MockResponse().setResponseCode(400).setBody("RESPONSE_FORMAT unsupported"))
        server.enqueue(success())
        assertEquals(0, provider.generateImage("hello 世界", n = 2, quality = "high").mediaAttachments.size)
        val first = JSONObject(server.takeRequest().body.readUtf8())
        val second = JSONObject(server.takeRequest().body.readUtf8())
        assertEquals(2, server.requestCount)
        assertEquals("b64_json", first.remove("response_format"))
        assertTrue(first.similar(second))
        assertEquals(LLMModel.gpt4oMini.id, second.getString("model"))
        assertTrue(second.getBoolean("custom"))
    }

    @Test fun `explicit format including null never triggers fallback on either endpoint`() = runBlocking {
        for (edit in listOf(false, true)) for (format in listOf(null, "url", "b64_json")) {
            provider.imageExtraBody = mapOf("response_format" to format)
            server.enqueue(MockResponse().setResponseCode(400).setBody("response_format not supported"))
            val before = server.requestCount
            assertNotNull(runCatching { invoke(edit) }.exceptionOrNull())
            assertEquals(before + 1, server.requestCount)
            val body = server.takeRequest().body.readUtf8()
            if (!edit) {
                val json = JSONObject(body)
                assertTrue(json.has("response_format"))
                if (format == null) assertTrue(json.isNull("response_format"))
                else assertEquals(format, json.getString("response_format"))
            } else assertTrue(body.contains("name=\"response_format\""))
        }
    }

    @Test fun `second rejection is surfaced without a third attempt`() = runBlocking {
        for (edit in listOf(false, true)) {
            repeat(2) { server.enqueue(MockResponse().setResponseCode(400).setBody("b64_json unsupported")) }
            val before = server.requestCount
            assertNotNull(runCatching { invoke(edit) }.exceptionOrNull())
            assertEquals(before + 2, server.requestCount)
            assertTrue(server.takeRequest().body.readUtf8().contains("b64_json"))
            assertFalse(server.takeRequest().body.readUtf8().contains("response_format"))
        }
    }

    @Test fun `only the historical status and case matching allow fallback`() = runBlocking {
        for (edit in listOf(false, true)) for ((status, body) in listOf(
            401 to "response_format", 422 to "response_format", 500 to "b64_json",
            400 to "B64_JSON unsupported", 400 to "invalid prompt",
        )) {
            server.enqueue(MockResponse().setResponseCode(status).setBody(body))
            val before = server.requestCount
            assertNotNull(runCatching { invoke(edit) }.exceptionOrNull())
            assertEquals(before + 1, server.requestCount)
            server.takeRequest()
        }
    }

    @Test fun `lowercase b64 marker alone enables fallback`() = runBlocking {
        for (edit in listOf(false, true)) {
            server.enqueue(MockResponse().setResponseCode(400).setBody("b64_json unsupported"))
            server.enqueue(success())
            assertEquals(0, invoke(edit).mediaAttachments.size)
            server.takeRequest()
            assertFalse(server.takeRequest().body.readUtf8().contains("response_format"))
        }
    }

    @Test fun `non JSON success retains endpoint-specific error context`() = runBlocking {
        for (edit in listOf(false, true)) {
            server.enqueue(MockResponse().setBody("not JSON"))
            val error = runCatching { invoke(edit) }.exceptionOrNull()
            assertTrue(error is LLMError.ProviderError)
            assertTrue(error!!.message.orEmpty().contains("images/${if (edit) "edits" else "generations"} returned non-JSON body"))
            server.takeRequest()
        }
    }

    @Test fun `response read failure is not mistaken for a format rejection`() = runBlocking {
        for (edit in listOf(false, true)) {
            server.enqueue(MockResponse().setResponseCode(400).setBody("response_format ".repeat(1000))
                .setSocketPolicy(SocketPolicy.DISCONNECT_DURING_RESPONSE_BODY))
            val before = server.requestCount
            val error = runCatching { invoke(edit) }.exceptionOrNull()
            assertTrue("Unexpected failure: $error", error is java.io.IOException)
            assertEquals(before + 1, server.requestCount)
            server.takeRequest()
        }
    }

    @Test fun `managed empty edits reject before credentials or network`() = runBlocking {
        var tokens = 0
        val managed = OpenAIProvider.oauthOpenAICompat({ tokens++; "token" }, LLMModel.gpt4oMini,
            server.url("/v1").toString(), managedAccount = true)
        val error = runCatching { managed.editImage("prompt", emptyList()) }.exceptionOrNull()
        assertEquals("Attach a reference image to edit.", error?.message)
        assertEquals(0, tokens)
        assertEquals(0, server.requestCount)
    }

    @Test fun `invalid multipart metadata fails before sending request`() = runBlocking {
        val error = runCatching { provider.editImage("prompt", listOf(image.copy(mimeType = "not a media type"))) }.exceptionOrNull()
        assertTrue(error is IllegalArgumentException)
        assertEquals(0, server.requestCount)
    }
}
