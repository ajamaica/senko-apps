package com.usesenko.app.provider.voice

import kotlinx.coroutines.runBlocking
import okhttp3.mockwebserver.MockResponse
import okhttp3.mockwebserver.MockWebServer
import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Test

class OpenRouterAudioTransportTest {
    private fun <T> withServer(response: MockResponse, action: (MockWebServer, OpenRouterVoiceProvider) -> T): T {
        val server = MockWebServer()
        server.start()
        try {
            server.enqueue(response)
            return action(server, OpenRouterVoiceProvider("test", server.url("/").toString(), "test-key"))
        } finally { server.shutdown() }
    }

    @Test fun transcriptOnlyStreamReportsBoundedPreviewAndPreservesRequestShape() {
        val transcript = "word".repeat(40)
        val body = """data: {"choices":[{"delta":{"audio":{"transcript":"$transcript"}}}]}
data: [DONE]
data: {"choices":[{"delta":{"audio":{"transcript":"ignored"}}}]}
"""
        val error = withServer(MockResponse().setBody(body)) { server, provider ->
            val error = runCatching {
                runBlocking { provider.synthesize(VoiceOutputRequest("hello", model = "openai/gpt-audio", voice = "ALLOY")) }
            }.exceptionOrNull()
            val request = server.takeRequest()
            assertEquals("/v1/chat/completions", request.path)
            val json = JSONObject(request.body.readUtf8())
            assertTrue(json.getBoolean("stream"))
            assertEquals("pcm16", json.getJSONObject("audio").getString("format"))
            assertEquals("alloy", json.getJSONObject("audio").getString("voice"))
            error
        }
        assertEquals("Parse failed: OpenRouter returned no audio data for openai/gpt-audio (transcript: ${transcript.take(80)})",
            error!!.message)
    }

    @Test fun missingAudioStreamHasNoTranscriptSuffix() {
        val error = withServer(MockResponse().setBody("""data: {"choices":[{"delta":{"content":"text"}}]}
data: [DONE]
""")) { _, provider ->
            runCatching { runBlocking { provider.synthesize(VoiceOutputRequest("hello", model = "openai/gpt-audio")) } }
                .exceptionOrNull()
        }
        assertEquals("Parse failed: OpenRouter returned no audio data for openai/gpt-audio", error!!.message)
    }

    @Test fun httpAuthErrorIsNotReplacedWithAudioError() {
        val error = withServer(MockResponse().setResponseCode(401).setBody("denied")) { _, provider ->
            runCatching { runBlocking { provider.synthesize(VoiceOutputRequest("hello", model = "openai/gpt-audio")) } }
                .exceptionOrNull()
        }
        assertTrue(error is VoiceProviderException.Auth)
    }

    @Test fun otherModelsKeepRawSpeechEndpoint() {
        val bytes = withServer(MockResponse().setBody("binary-audio")) { server, provider ->
            val result = runBlocking { provider.synthesize(VoiceOutputRequest("hello", model = "tts-1")) }
            assertEquals("/v1/audio/speech", server.takeRequest().path)
            result
        }
        assertArrayEquals("binary-audio".toByteArray(), bytes)
    }
}
