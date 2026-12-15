package com.usesenko.app.provider

import com.usesenko.app.data.model.LLMError
import com.usesenko.app.data.model.LLMMessage
import com.usesenko.app.data.model.LLMModel
import com.usesenko.app.provider.openai.OpenAIProvider
import kotlinx.coroutines.runBlocking
import okhttp3.mockwebserver.MockResponse
import okhttp3.mockwebserver.MockWebServer
import okhttp3.mockwebserver.RecordedRequest
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Before
import org.junit.Test
import java.util.concurrent.TimeUnit

class OpenAIEditImageTest {

    private lateinit var server: MockWebServer
    private lateinit var provider: OpenAIProvider

    @Before fun start() {
        server = MockWebServer().apply { start() }
        provider = OpenAIProvider(apiKey = "test-key", model = LLMModel.gpt4oMini, basePath = server.url("/").toString().trimEnd('/'))
    }

    @After fun stop() = server.shutdown()

    private val png = byteArrayOf(0x89.toByte(), 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A)
    private val jpeg = byteArrayOf(0xFF.toByte(), 0xD8.toByte(), 0xFF.toByte(), 0xE0.toByte())

    private fun pngPart() = LLMMessage.ImagePart(png, "image/png")
    private fun jpegPart() = LLMMessage.ImagePart(jpeg, "image/jpeg")

    /** The JVM Base64 stub cannot decode, so a success carries no image items. */
    private fun emptySuccess() = MockResponse().setHeader("Content-Type", "application/json").setBody("""{"data":[]}""")

    private fun error(status: Int, message: String) = MockResponse().setResponseCode(status)
        .setHeader("Content-Type", "application/json").setBody("""{"error":{"message":"$message"}}""")

    private fun next(): RecordedRequest = server.takeRequest(5, TimeUnit.SECONDS)!!

    private fun count(text: String, part: String) = Regex("name=\"${Regex.escape(part)}\"").findAll(text).count()

    @Test
    fun `one image is posted as multipart to the edits route`() {
        server.enqueue(emptySuccess())
        val response = runBlocking { provider.editImage("make it a white studio backdrop", listOf(pngPart())) }
        val request = next()
        val body = request.body.readUtf8()

        assertEquals("POST", request.method)
        assertTrue(request.path!!, request.path!!.endsWith("/images/edits"))
        assertFalse(request.path!!.contains("generations"))
        assertTrue(request.getHeader("Content-Type")!!.startsWith("multipart/form-data"))
        assertTrue(Regex("name=\"image\"; filename=").containsMatchIn(body))
        assertTrue(body.contains("make it a white studio backdrop"))
        assertTrue(body.contains("gpt-4o-mini"))
        assertEquals(1, count(body, "n"))
        assertEquals(0, response.mediaAttachments.size)
    }

    @Test
    fun `base64 json is asked for by default`() {
        server.enqueue(emptySuccess())
        runBlocking { provider.editImage("p", listOf(pngPart())) }
        assertTrue(next().body.readUtf8().contains("b64_json"))
    }

    @Test
    fun `extra images go in image array parts with typed file names`() {
        server.enqueue(emptySuccess())
        runBlocking { provider.editImage("blend these", listOf(pngPart(), jpegPart(), pngPart())) }
        val body = next().body.readUtf8()
        assertEquals(1, count(body, "image"))
        assertEquals(2, count(body, "image[]"))
        assertTrue(body.contains("image/jpeg"))
        assertTrue(body.contains("image/png"))
        assertTrue(body.contains("image0.png"))
        assertTrue(body.contains("image1.jpeg"))
    }

    @Test
    fun `a rejected response_format is retried without it`() {
        server.enqueue(error(400, "response_format is not supported"))
        server.enqueue(emptySuccess())
        val response = runBlocking { provider.editImage("p", listOf(pngPart())) }

        assertEquals(2, server.requestCount)
        assertTrue(next().body.readUtf8().contains("b64_json"))
        assertFalse(next().body.readUtf8().contains("response_format"))
        assertEquals(0, response.mediaAttachments.size)
    }

    @Test
    fun `an empty image list fails before any request`() {
        try {
            runBlocking { provider.editImage("p", emptyList()) }
            fail("expected a provider error")
        } catch (expected: LLMError.ProviderError) {
            assertEquals(0, server.requestCount)
        }
    }

    @Test
    fun `an auth failure is raised, not swallowed`() {
        server.enqueue(error(401, "Missing scopes"))
        val outcome = runCatching { runBlocking { provider.editImage("p", listOf(pngPart())) } }
        assertTrue("expected a failure, got $outcome", outcome.isFailure)
    }
}
