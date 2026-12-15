package com.usesenko.app.provider

import com.usesenko.app.data.model.LLMMessage
import com.usesenko.app.data.model.LLMModel
import com.usesenko.app.logging.AppLogCapture
import com.usesenko.app.provider.anthropic.AnthropicProvider
import com.usesenko.app.provider.gemini.GeminiProvider
import com.usesenko.app.provider.openai.OpenAIProvider
import com.usesenko.app.util.SecretRedaction
import kotlinx.coroutines.flow.toList
import kotlinx.coroutines.runBlocking
import okhttp3.mockwebserver.MockResponse
import okhttp3.mockwebserver.MockWebServer
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * The error a provider throws for a failed request is what later log lines
 * and the screen show. It carries the provider's answer masked: a made-up key
 * the answer quotes never reaches the message, whichever shape the answer has.
 * Real providers, a local stub.
 */
class ProviderFailureMaskTest {
    private val secret = "made-up-secret-4471"
    private val mask = SecretRedaction.MASK
    private val messages = listOf(LLMMessage(LLMMessage.Role.USER, "hi"))

    /** Answers a provider gives: its documented error shape, another JSON, and no JSON at all. */
    private val answers = listOf(
        """{"error":{"type":"invalid_request_error","message":"Bad request with Authorization: Bearer $secret and api_key=$secret"}}""",
        """{"detail":"rejected","api_key":"$secret","headers":{"x-api-key":"$secret"}}""",
        "upstream said: X-Api-Key: $secret\nAuthorization: Token $secret",
    )

    private fun failures(status: Int, call: (String) -> Unit): List<Pair<Throwable, List<String>>> = answers.map { answer ->
        val server = MockWebServer()
        server.start()
        try {
            server.enqueue(MockResponse().setResponseCode(status).setBody(answer))
            val (thrown, lines) = AppLogCapture.during { runCatching { call(server.url("/v1").toString().trimEnd('/')) }.exceptionOrNull() }
            assertNotNull("the request must fail", thrown)
            thrown!! to lines
        } finally { server.shutdown() }
    }

    private fun assertMasked(results: List<Pair<Throwable, List<String>>>) {
        for ((thrown, lines) in results) {
            var cause: Throwable? = thrown
            while (cause != null) {
                assertFalse("the error carries the secret: ${cause.message}", cause.message.orEmpty().contains(secret))
                cause = cause.cause
            }
            assertEquals("no log line carries it either", emptyList<String>(), lines.filter { secret in it })
        }
        // The answer is still there, masked: the first shape keeps its sentence.
        assertTrue(results.first().first.message, results.first().first.message.orEmpty().contains("Bad request with Authorization: $mask"))
    }

    @Test fun theOpenAiStyleProviderMasksTheAnswerInTheErrorItThrows() {
        for (status in listOf(400, 500)) assertMasked(failures(status) { base ->
            runBlocking { OpenAIProvider(apiKey = "made-up", model = LLMModel.gpt4oMini, basePath = base).streamMessage(messages, null, 1024).toList() }
        })
    }

    @Test fun theAnthropicProviderMasksTheAnswerInTheErrorItThrows() {
        for (status in listOf(400, 500)) assertMasked(failures(status) { base ->
            runBlocking { AnthropicProvider("made-up", basePath = base).streamMessage(messages, null, 1024).toList() }
        })
    }

    @Test fun theGeminiProviderMasksTheAnswerInTheErrorItThrows() {
        for (status in listOf(400, 500)) assertMasked(failures(status) { base ->
            runBlocking { GeminiProvider("made-up", basePath = base).streamMessage(messages, null, 1024).toList() }
        })
    }

    @Test fun anErrorEventInsideAStreamIsMaskedToo() {
        val server = MockWebServer()
        server.start()
        try {
            server.enqueue(MockResponse().setHeader("Content-Type", "text/event-stream")
                .setBody("""data: {"error":{"code":400,"message":"refused: api_key=$secret"}}""" + "\n\n"))
            val (thrown, lines) = AppLogCapture.during {
                runCatching { runBlocking {
                    OpenAIProvider(apiKey = "made-up", model = LLMModel.gpt4oMini, basePath = server.url("/v1").toString().trimEnd('/'))
                        .streamMessage(messages, null, 1024).toList()
                } }.exceptionOrNull()
            }
            // The provider wraps a stream's error; the whole chain of causes is what a later line may log.
            val chain = generateSequence(thrown) { it.cause }.take(6).joinToString(" / ") { it.toString() }
            assertTrue("the error carries the stream's answer: $chain", chain.contains("refused: api_key=$mask"))
            assertFalse(chain, chain.contains(secret))
            assertEquals(emptyList<String>(), lines.filter { secret in it })
        } finally { server.shutdown() }
    }

    @Test fun aResponsesApiFailureInsideAStreamIsMaskedAndCut() {
        for (code in listOf("invalid_request", "server_error")) {
            val server = MockWebServer()
            server.start()
            try {
                val long = "x".repeat(2000)
                val event = org.json.JSONObject().put("type", "response.failed").put("response", org.json.JSONObject()
                    .put("error", org.json.JSONObject().put("code", code).put("message", "refused: api_key=$secret Bearer $secret $long")))
                server.enqueue(MockResponse().setHeader("Content-Type", "text/event-stream").setBody("data: $event\n\n"))
                val (thrown, lines) = AppLogCapture.during {
                    runCatching { runBlocking {
                        OpenAIProvider(apiKey = "made-up", model = LLMModel.gpt4oMini, basePath = server.url("/v1").toString().trimEnd('/'),
                            useResponsesAPI = true).streamMessage(messages, null, 1024).toList()
                    } }.exceptionOrNull()
                }
                val chain = generateSequence(thrown) { it.cause }.take(6).toList()
                assertTrue("the request must fail", chain.isNotEmpty())
                val text = chain.joinToString(" / ") { it.toString() }
                assertTrue("the error carries the masked answer: $text", text.contains("refused: api_key=$mask Bearer $mask"))
                assertFalse(text, text.contains(secret))
                for (cause in chain) assertTrue("cut like the other failure builders", cause.message.orEmpty().length < 700)
                assertEquals(emptyList<String>(), lines.filter { secret in it })
            } finally { server.shutdown() }
        }
    }

    @Test fun anImageAnswerThatIsNotJsonDoesNotPutItsTextIntoTheError() {
        val server = MockWebServer()
        server.start()
        try {
            server.enqueue(MockResponse().setBody("not json but api_key=$secret $secret"))
            val provider = OpenAIProvider("made-up", LLMModel.gpt4oMini, server.url("/v1").toString())
            provider.imageExtraBody = mapOf("response_format" to "url")
            val thrown = runCatching { runBlocking { provider.generateImage("made-up prompt", n = 1) } }.exceptionOrNull()
            assertNotNull(thrown)
            assertFalse(thrown!!.message, thrown.message.orEmpty().contains(secret))
            assertTrue(thrown.message, thrown.message.orEmpty().contains("returned non-JSON body"))
        } finally { server.shutdown() }
    }
}
