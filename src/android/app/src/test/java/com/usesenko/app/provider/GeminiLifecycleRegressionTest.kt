package com.usesenko.app.provider

import com.usesenko.app.data.model.AgentContentPart
import com.usesenko.app.data.model.LLMMessage
import com.usesenko.app.data.model.LLMModel
import com.usesenko.app.data.model.LLMError
import com.usesenko.app.provider.gemini.GeminiProvider
import kotlinx.coroutines.*
import kotlinx.coroutines.flow.collect
import okhttp3.OkHttpClient
import okhttp3.ResponseBody
import okio.Buffer
import okio.ForwardingSource
import okio.buffer
import okhttp3.mockwebserver.MockResponse
import okhttp3.mockwebserver.MockWebServer
import okhttp3.mockwebserver.SocketPolicy
import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Test
import java.util.concurrent.TimeUnit

class GeminiLifecycleRegressionTest {
    @Test fun cancellingWhileWaitingForHeadersClosesRequest() = cancellationCase(
        MockResponse().setSocketPolicy(SocketPolicy.NO_RESPONSE),
    )

    @Test fun cancellingWhileReadingBodyClosesRequest() = cancellationCase(
        MockResponse().setBody("data: {\"candidates\":[]}\n\n")
            .setBodyDelay(3, TimeUnit.SECONDS), waitForBodyRead = true,
    )

    @Test fun readinessFailureIsNotReplacedBySocketError() {
        repeat(100) {
            val error = runCatching {
                cancellationCase(
                    MockResponse().setSocketPolicy(SocketPolicy.NO_RESPONSE),
                    waitForBodyRead = true,
                    readinessTimeoutMillis = 1,
                )
            }.exceptionOrNull()
            assertTrue("readiness assertion must survive socket cleanup, got $error", error is AssertionError)
            assertEquals("headers must be received and body reading must start", error!!.message)
        }
    }

    private fun cancellationCase(
        response: MockResponse,
        waitForBodyRead: Boolean = false,
        readinessTimeoutMillis: Long = 10000,
    ) = runBlocking {
        val server = MockWebServer()
        server.start()
        val provider = GeminiProvider("test", basePath = server.url("/").toString().trimEnd('/'))
        val bodyReadStarted = CompletableDeferred<Unit>()
        val field = GeminiProvider::class.java.getDeclaredField("client").apply { isAccessible = true }
        val client = (field.get(provider) as OkHttpClient).newBuilder().addNetworkInterceptor { chain ->
            val responseWithHeaders = chain.proceed(chain.request())
            val body = responseWithHeaders.body!!
            val source = object : ForwardingSource(body.source()) {
                override fun read(sink: Buffer, byteCount: Long): Long {
                    bodyReadStarted.complete(Unit)
                    return super.read(sink, byteCount)
                }
            }.buffer()
            responseWithHeaders.newBuilder().body(object : ResponseBody() {
                override fun contentType() = body.contentType()
                override fun contentLength() = body.contentLength()
                override fun source() = source
            }).build()
        }.build()
        field.set(provider, client)
        server.enqueue(response)
        val job = launch(Dispatchers.Default) {
            provider.streamMessage(listOf(LLMMessage(LLMMessage.Role.USER, "hello")), null, 100).collect()
        }
        try {
            assertNotNull(withContext(Dispatchers.IO) { server.takeRequest(10, TimeUnit.SECONDS) })
            if (waitForBodyRead) assertTrue(
                "headers must be received and body reading must start",
                withTimeoutOrNull(readinessTimeoutMillis) { bodyReadStarted.await(); true } == true,
            )
            job.cancel()
            assertNotNull("cancel must finish without waiting for the HTTP timeout", withTimeoutOrNull(1000) { job.join(); true })
        } finally {
            // Let the flow's awaitClose cancel its own call and worker before
            // fallback socket cleanup; cancel() alone does not await that teardown.
            job.cancel()
            withContext(NonCancellable) {
                try {
                    withTimeout(10000) { job.join() }
                } finally {
                    client.dispatcher.cancelAll()
                    server.shutdown()
                }
            }
        }
    }

    @Test fun unsignedGemini3ToolHistoryRetainsResultImage() = runBlocking {
        assertToolResultImage(signature = null)
    }

    @Test fun signedGemini3ToolHistoryRetainsResultImage() = runBlocking {
        assertToolResultImage(signature = "opaque-signature")
    }

    private suspend fun assertToolResultImage(signature: String?) {
        val server = MockWebServer()
        server.start()
        try {
            val provider = GeminiProvider("test", LLMModel.gemini25Flash.copy(id = "gemini-3-flash"), server.url("/").toString().trimEnd('/'))
            server.enqueue(MockResponse().setBody("{\"candidates\":[{\"content\":{\"parts\":[{\"text\":\"ok\"}]}}]}"))
            provider.sendMessage(listOf(
                LLMMessage(LLMMessage.Role.ASSISTANT, "", contentParts = listOf(AgentContentPart.ToolUse("call", "read_image", JSONObject(), signature))),
                LLMMessage(LLMMessage.Role.USER, "", contentParts = listOf(AgentContentPart.ToolResult("call", "read_image", "image metadata", imageData = byteArrayOf(1, 2, 3), imageMimeType = "image/png"))),
            ), null, 100)
            val body = JSONObject(server.takeRequest().body.readUtf8())
            val parts = body.getJSONArray("contents").getJSONObject(1).getJSONArray("parts")
            val image = (0 until parts.length()).map { parts.getJSONObject(it) }.firstOrNull { it.has("inlineData") }
            assertNotNull("tool-result image must survive unsigned history conversion", image)
            assertEquals("image/png", image!!.getJSONObject("inlineData").getString("mimeType"))
            assertEquals("AQID", image.getJSONObject("inlineData").getString("data"))
            assertEquals(signature != null, parts.getJSONObject(0).has("functionResponse"))
        } finally { server.shutdown() }
    }

    @Test fun activeStreamIoErrorsRemainNetworkErrors() = runBlocking {
        val provider = GeminiProvider("test", basePath = "http://127.0.0.1:1")
        val field = GeminiProvider::class.java.getDeclaredField("client").apply { isAccessible = true }
        val client = (field.get(provider) as OkHttpClient).newBuilder().addInterceptor {
            throw java.io.IOException("connection interrupted")
        }.build()
        field.set(provider, client)
        val error = runCatching {
            provider.streamMessage(listOf(LLMMessage(LLMMessage.Role.USER, "hello")), null, 100).collect()
        }.exceptionOrNull()
        assertTrue("active IO failures must still propagate, got $error", error is LLMError.NetworkError)
        assertTrue(error!!.message.orEmpty().contains("connection interrupted"))
    }

    @Test fun streamHttpErrorsKeepTheirProviderErrorType() = runBlocking {
        val server = MockWebServer()
        server.start()
        try {
            val provider = GeminiProvider("test", basePath = server.url("/").toString().trimEnd('/'))
            server.enqueue(MockResponse().setResponseCode(403).setBody("denied"))
            val error = runCatching {
                provider.streamMessage(listOf(LLMMessage(LLMMessage.Role.USER, "hello")), null, 100).collect()
            }.exceptionOrNull()
            assertTrue("HTTP authorization errors must propagate, got $error", error is LLMError.InvalidApiKey)
        } finally { server.shutdown() }
    }
}
