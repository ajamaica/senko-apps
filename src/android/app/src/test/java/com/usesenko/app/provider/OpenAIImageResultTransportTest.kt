package com.usesenko.app.provider

import com.usesenko.app.data.model.LLMError
import com.usesenko.app.data.model.LLMModel
import com.usesenko.app.provider.openai.OpenAIProvider
import kotlinx.coroutines.runBlocking
import okhttp3.mockwebserver.MockResponse
import okhttp3.mockwebserver.MockWebServer
import okhttp3.mockwebserver.SocketPolicy
import okio.Buffer
import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Test

class OpenAIImageResultTransportTest {
    private val jpeg = byteArrayOf(0xff.toByte(), 0xd8.toByte(), 0, 0)
    private fun provider(server: MockWebServer) = OpenAIProvider(apiKey = "test", model = LLMModel.gpt4oMini,
        basePath = server.url("/v1").toString().trimEnd('/'))

    @Test fun downloadedImageRetainsBytesHeaderAndPrompt() = runBlocking {
        val server = MockWebServer(); server.start()
        try {
            val item = JSONObject().put("url", server.url("/image")).put("revised_prompt", "revised")
            server.enqueue(MockResponse().setBody(JSONObject().put("data", JSONArray().put(item)).toString()))
            server.enqueue(MockResponse().setHeader("Content-Type", "image/custom; variant=x").setBody(Buffer().write(jpeg)))
            val result = provider(server).generateImage("draw")
            assertEquals("revised", result.text); assertEquals("image/custom; variant=x", result.mediaAttachments.single().mimeType)
            assertArrayEquals(jpeg, result.mediaAttachments.single().data)
            assertEquals("/v1/images/generations", server.takeRequest().path)
            val download = server.takeRequest(); assertEquals("/image", download.path); assertEquals("GET", download.method)
            assertNull(download.getHeader("Authorization"))
        } finally { server.shutdown() }
    }

    @Test fun mimeHintAndSignatureFallbackRemainDistinctAndHttpStatusIsNotFiltered() = runBlocking {
        val server = MockWebServer(); server.start()
        try {
            val items = JSONArray().put(JSONObject().put("url", server.url("/hint")).put("mime_type", "hint"))
                .put(JSONObject().put("url", server.url("/signature")))
            server.enqueue(MockResponse().setBody(JSONObject().put("data", items).toString()))
            server.enqueue(MockResponse().setResponseCode(503).setHeader("Content-Type", "other").setBody(Buffer().write(jpeg)))
            server.enqueue(MockResponse().setBody(Buffer().write(jpeg)))
            val result = provider(server).generateImage("draw")
            assertEquals(listOf("hint", "image/jpeg"), result.mediaAttachments.map { it.mimeType })
            assertEquals(3, server.requestCount)
        } finally { server.shutdown() }
    }

    @Test fun truncatedDownloadKeepsPromptAndContinuesToNextImage() = runBlocking {
        val server = MockWebServer(); server.start()
        try {
            val items = JSONArray().put(JSONObject().put("url", server.url("/broken")).put("revised_prompt", "first"))
                .put(JSONObject().put("url", server.url("/ok")).put("revised_prompt", "second"))
            server.enqueue(MockResponse().setBody(JSONObject().put("data", items).toString()))
            server.enqueue(MockResponse().setBody(Buffer().write(ByteArray(100))).setSocketPolicy(SocketPolicy.DISCONNECT_DURING_RESPONSE_BODY))
            server.enqueue(MockResponse().setBody(Buffer().write(jpeg)))
            val result = provider(server).generateImage("draw")
            assertEquals("first\nsecond", result.text); assertEquals(1, result.mediaAttachments.size)
            assertArrayEquals(jpeg, result.mediaAttachments.single().data)
        } finally { server.shutdown() }
    }

    @Test fun emptyDownloadAndInvalidUrlKeepPromptsWithoutAttachments() = runBlocking {
        val server = MockWebServer(); server.start()
        try {
            val items = JSONArray().put(JSONObject().put("url", server.url("/empty")).put("revised_prompt", "empty"))
                .put(JSONObject().put("url", "invalid url").put("revised_prompt", "invalid"))
            server.enqueue(MockResponse().setBody(JSONObject().put("data", items).toString()))
            server.enqueue(MockResponse().setBody(""))
            val result = provider(server).generateImage("draw")
            assertEquals("empty\ninvalid", result.text); assertTrue(result.mediaAttachments.isEmpty())
            assertEquals(2, server.requestCount)
        } finally { server.shutdown() }
    }

    @Test fun chatResponseOnImageRouteKeepsFallbackError() = runBlocking {
        val server = MockWebServer(); server.start()
        try {
            server.enqueue(MockResponse().setBody("""{"choices":[]}"""))
            val caught = try { provider(server).generateImage("draw"); null } catch (e: LLMError.ProviderError) { e }
            assertEquals("[404] /images/generations not supported (got chat completions response)", caught?.detail)
        } finally { server.shutdown() }
    }
}
