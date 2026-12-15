package com.usesenko.app.provider.openai

import com.usesenko.app.data.model.LLMMessage
import com.usesenko.app.data.model.LLMModel
import com.usesenko.app.data.model.LLMStreamChunk
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.cancelAndJoin
import kotlinx.coroutines.flow.collect
import kotlinx.coroutines.launch
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.withContext
import kotlinx.coroutines.withTimeout
import okhttp3.mockwebserver.MockResponse
import okhttp3.mockwebserver.MockWebServer
import org.junit.Assert.*
import org.junit.Test
import java.util.concurrent.TimeUnit

class OpenAIStreamCancellationTest {
    private val history = listOf(LLMMessage(LLMMessage.Role.USER, "hello"))

    @Test fun `stop cancels a call before response headers arrive`() = runBlocking {
        val server = MockWebServer().also { it.start() }
        try {
            server.enqueue(MockResponse().setHeadersDelay(2, TimeUnit.SECONDS)
                .setHeader("Content-Type", "text/event-stream")
                .setBody("data: [DONE]\n\n"))
            val provider = OpenAIProvider("key", LLMModel.gpt4oMini, server.url("/v1").toString())
            val collector = launch(Dispatchers.IO) { runCatching { provider.streamMessage(history, null, 100).collect() } }
            assertNotNull(withContext(Dispatchers.IO) { server.takeRequest(5, TimeUnit.SECONDS) })
            withTimeout(500) { collector.cancelAndJoin() }
            assertTrue(collector.isCompleted)
        } finally { server.shutdown() }
    }

    @Test fun `stop cancels a stream while waiting for the first body byte`() = runBlocking {
        val server = MockWebServer().also { it.start() }
        try {
            server.enqueue(MockResponse().setBodyDelay(2, TimeUnit.SECONDS)
                .setHeader("Content-Type", "text/event-stream")
                .setBody("data: [DONE]\n\n"))
            val provider = OpenAIProvider("key", LLMModel.gpt4oMini, server.url("/v1").toString())
            val started = CompletableDeferred<Unit>()
            val collector = launch(Dispatchers.IO) {
                runCatching {
                    provider.streamMessage(history, null, 100).collect { if (it == LLMStreamChunk.Started) started.complete(Unit) }
                }
            }
            withTimeout(5_000) { started.await() }
            withTimeout(500) { collector.cancelAndJoin() }
            assertTrue(collector.isCompleted)
        } finally { server.shutdown() }
    }
}
