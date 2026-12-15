package com.usesenko.app.provider.voice

import kotlinx.coroutines.runBlocking
import okhttp3.mockwebserver.MockResponse
import okhttp3.mockwebserver.MockWebServer
import org.junit.Assert.*
import org.junit.Test

class VoiceResponseTransportTest {
    private fun <T> withServer(body: String, action: (MockWebServer) -> T): T {
        val server = MockWebServer()
        server.start()
        try {
            server.enqueue(MockResponse().setBody(body))
            return action(server)
        } finally { server.shutdown() }
    }

    @Test fun miniMaxProviderDecodesHexAfterSendingVendorRequest() {
        val bytes = withServer("""{"data":{"audio":"0102ff"}}""") { server ->
            val provider = MiniMaxVoiceProvider("minimax", server.url("/").toString(), "test")
            val result = runBlocking { provider.synthesize(VoiceOutputRequest("hello")) }
            val request = server.takeRequest()
            assertEquals("/v1/t2a_v2", request.path)
            assertEquals("Bearer test", request.getHeader("Authorization"))
            result
        }
        assertArrayEquals(byteArrayOf(1, 2, -1), bytes)
    }

    @Test fun miniMaxVendorErrorSurvivesHttpSuccess() {
        val error = withServer("""{"base_resp":{"status_code":2054,"status_msg":"voice missing"}}""") { server ->
            runCatching {
                runBlocking {
                    MiniMaxVoiceProvider("minimax", server.url("/").toString(), "test")
                        .synthesize(VoiceOutputRequest("hello"))
                }
            }.exceptionOrNull()
        }
        assertTrue(error is VoiceProviderException.Parse)
        assertEquals("Parse failed: MiniMax TTS error [2054]: voice missing", error!!.message)
    }

    @Test fun doubaoProviderRoutesTranscriptAndDuration() {
        val data = """{"result":{"text":"hello"},"audio_info":{"duration":1250}}""".toByteArray()
        val result = DoubaoVoiceProvider("doubao", "test")
            .parseVoiceInputResponse(data, VoiceInputRequest(byteArrayOf(), language = "zh"))
        assertEquals(VoiceInputResponse("hello", "zh", 1.25), result)
    }

    @Test fun deepgramProviderRoutesTranscriptAndLanguage() {
        val data = """{"results":{"channels":[{"alternatives":[{"transcript":"hello"}]}]}}""".toByteArray()
        val result = DeepgramVoiceProvider("deepgram", "https://example.invalid", "test")
            .parseVoiceInputResponse(data, VoiceInputRequest(byteArrayOf(), language = "en"))
        assertEquals(VoiceInputResponse("hello", "en"), result)
    }

    @Test fun mimoProviderRoutesChatTranscriptAndDuration() {
        val result = withServer("""{"choices":[{"message":{"content":" hello "}}],"usage":{"seconds":2.5}}""") { server ->
            val provider = MimoVoiceProvider("mimo", server.url("/").toString(), "test")
            val response = runBlocking { provider.transcribe(VoiceInputRequest(byteArrayOf(), language = "zh-CN")) }
            assertEquals("/v1/chat/completions", server.takeRequest().path)
            response
        }
        assertEquals(VoiceInputResponse(" hello ", durationSeconds = 2.5), result)
    }
}
