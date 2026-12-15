package com.usesenko.app.provider

import com.usesenko.app.data.model.LLMMessage
import com.usesenko.app.data.model.LLMModel
import com.usesenko.app.data.model.ProviderType
import com.usesenko.app.debug.ProviderMutationMethods
import com.usesenko.app.provider.gemini.GeminiModelsApi
import com.usesenko.app.provider.gemini.GeminiProvider
import com.usesenko.app.provider.voice.GeminiVoiceProvider
import com.usesenko.app.provider.voice.VoiceOutputRequest
import kotlinx.coroutines.flow.toList
import kotlinx.coroutines.runBlocking
import okhttp3.mockwebserver.MockResponse
import okhttp3.mockwebserver.MockWebServer
import okhttp3.mockwebserver.RecordedRequest
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Test

/**
 * The Gemini API key travels in the `x-goog-api-key` header, never in the address: an address
 * ends up in proxy, server and crash logs. Requests are read as the stub server received them;
 * the key is made up.
 */
class GeminiKeyHeaderTest {
    private val key = "made-up-gemini-key-0000"
    private val reply = """{"candidates":[{"content":{"parts":[{"text":"ok"}]}}]}"""

    private fun <T> withServer(vararg answers: MockResponse, action: (MockWebServer) -> T): T {
        val server = MockWebServer()
        answers.forEach(server::enqueue)
        server.start()
        try { return action(server) } finally { server.shutdown() }
    }

    private fun assertKeyInHeaderOnly(recorded: RecordedRequest, expected: String? = key) {
        assertEquals(expected, recorded.getHeader("x-goog-api-key"))
        assertFalse(recorded.path!!, recorded.path!!.contains("key="))
        assertFalse(recorded.path!!, recorded.path!!.contains(key))
        assertNull(recorded.getHeader("Authorization"))
    }

    private val hello = listOf(LLMMessage(LLMMessage.Role.USER, "hi"))

    @Test fun aOneShotChatSendsTheKeyAsAHeader() = withServer(MockResponse().setBody(reply)) { server ->
        val provider = GeminiProvider(key, LLMModel.gemini25Flash, basePath = server.url("/v1beta").toString())
        runBlocking { provider.sendMessage(hello, null, 100) }
        val recorded = server.takeRequest()
        assertEquals("/v1beta/models/${LLMModel.gemini25Flash.id}:generateContent", recorded.path)
        assertKeyInHeaderOnly(recorded)
    }

    @Test fun aStreamedChatSendsTheKeyAsAHeaderAndKeepsTheStreamParameter() =
        withServer(MockResponse().setBody("data: $reply\n\n")) { server ->
            val provider = GeminiProvider(key, LLMModel.gemini25Flash, basePath = server.url("/v1beta").toString())
            runBlocking { provider.streamMessage(hello, null, 100).toList() }
            val recorded = server.takeRequest()
            assertEquals("/v1beta/models/${LLMModel.gemini25Flash.id}:streamGenerateContent?alt=sse", recorded.path)
            assertKeyInHeaderOnly(recorded)
        }

    @Test fun noKeyMeansNoHeader() = withServer(MockResponse().setBody(reply)) { server ->
        val provider = GeminiProvider("", LLMModel.gemini25Flash, basePath = server.url("/v1beta").toString())
        runBlocking { provider.sendMessage(hello, null, 100) }
        val recorded = server.takeRequest()
        assertEquals("/v1beta/models/${LLMModel.gemini25Flash.id}:generateContent", recorded.path)
        assertKeyInHeaderOnly(recorded, expected = null)
    }

    @Test fun aCustomBaseKeepsItsOwnQuery() = withServer(MockResponse().setBody("data: $reply\n\n")) { server ->
        val base = server.url("/proxy/v1beta").toString() + "?tenant=made-up-tenant"
        val provider = GeminiProvider(key, LLMModel.gemini25Flash, basePath = base)
        runBlocking { provider.streamMessage(hello, null, 100).toList() }
        val recorded = server.takeRequest()
        assertEquals("/proxy/v1beta/models/${LLMModel.gemini25Flash.id}:streamGenerateContent?tenant=made-up-tenant&alt=sse", recorded.path)
        assertKeyInHeaderOnly(recorded)
    }

    @Test fun theModelListSendsTheKeyAsAHeader() =
        withServer(MockResponse().setBody("""{"models":[]}""")) { server ->
            runBlocking { GeminiModelsApi.fetchModels(key, endpoint = server.url("/v1beta/models").toString()) }
            val recorded = server.takeRequest()
            assertEquals("/v1beta/models", recorded.path)
            assertKeyInHeaderOnly(recorded)
        }

    @Test fun speechSendsTheKeyAsAHeader() = withServer(MockResponse().setBody("{}")) { server ->
        val provider = GeminiVoiceProvider("g", server.url("/").toString(), key)
        runBlocking { provider.executeRequest(provider.buildVoiceOutputRequest(VoiceOutputRequest("hello"))) }
        val recorded = server.takeRequest()
        assertEquals("/v1beta/models/gemini-2.5-flash-preview-tts:generateContent", recorded.path)
        assertKeyInHeaderOnly(recorded)
    }

    @Test fun speechWithoutAKeySendsNoHeader() {
        val request = GeminiVoiceProvider("g", "https://speech.stub.invalid/v1beta?tenant=t", null)
            .buildVoiceOutputRequest(VoiceOutputRequest("hello"))
        assertNull(request.header("x-goog-api-key"))
        assertEquals("https://speech.stub.invalid/v1beta/models/gemini-2.5-flash-preview-tts:generateContent?tenant=t", request.url.toString())
    }

    @Test fun theDebugConnectionTestSendsTheKeyAsAHeader() {
        val request = ProviderMutationMethods.connectionTestRequest(ProviderType.gemini, null, key)
        assertEquals("https://generativelanguage.googleapis.com/v1beta/models", request.url.toString())
        assertEquals(key, request.header("x-goog-api-key"))
        val keyless = ProviderMutationMethods.connectionTestRequest(ProviderType.gemini, "https://g.stub.invalid/", null)
        assertEquals("https://g.stub.invalid/v1beta/models", keyless.url.toString())
        assertNull(keyless.header("x-goog-api-key"))
    }

    @Test fun theDebugConnectionTestDoesNotDoubleTheVersionSegment() {
        assertEquals("https://g.stub.invalid/v1beta/models",
            ProviderMutationMethods.connectionTestRequest(ProviderType.gemini, "https://g.stub.invalid/v1beta", key).url.toString())
        assertEquals("https://g.stub.invalid/v1beta/models",
            ProviderMutationMethods.connectionTestRequest(ProviderType.gemini, "https://g.stub.invalid/v1beta/", key).url.toString())
    }
}
