package com.usesenko.app.network

import com.usesenko.app.auth.OpenAIOAuthManager
import com.usesenko.app.data.model.FallbackStrategy
import com.usesenko.app.data.model.LLMError
import com.usesenko.app.data.model.LLMMessage
import com.usesenko.app.data.model.LLMModel
import com.usesenko.app.provider.anthropic.AnthropicProvider
import com.usesenko.app.provider.gemini.GeminiProvider
import com.usesenko.app.provider.openai.OpenAIProvider
import com.usesenko.app.ui.chat.engine.loop.AttemptFailures
import kotlinx.coroutines.flow.toList
import kotlinx.coroutines.runBlocking
import okhttp3.mockwebserver.MockResponse
import okhttp3.mockwebserver.MockWebServer
import okhttp3.mockwebserver.QueueDispatcher
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * A refused redirect is its own error kind at every chat transport: never retried, never read as
 * a server error (a host such as `s3-512…` once matched the 5xx pattern), never handed to the
 * next model by the default strategy. Local stub server, made-up key.
 */
class RedirectRefusalMappingTest {
    private val hello = listOf(LLMMessage(LLMMessage.Role.USER, "hi"))
    private val host = "s3-512.stub.invalid"

    private fun refusal(call: (String) -> Unit): Throwable {
        val server = MockWebServer().apply { (dispatcher as QueueDispatcher).setFailFast(true); start() }
        try {
            server.enqueue(MockResponse().setResponseCode(302).setHeader("Location", "https://$host/elsewhere"))
            val thrown = runCatching { call(server.url("/v1").toString().trimEnd('/')) }.exceptionOrNull() as Exception
            return AttemptFailures.unwrap(thrown) ?: thrown
        } finally { server.shutdown() }
    }

    private fun assertRefusal(error: Throwable) {
        assertTrue(error.toString(), error is LLMError.RedirectRefused)
        assertEquals(host, (error as LLMError.RedirectRefused).host)
        assertTrue(error.message!!, error.message!!.contains(host))
        assertFalse("retried", AttemptFailures.isTransient(error))
        assertFalse("read as a server error", AttemptFailures.isServerError(error))
        assertFalse("handed to the next model", AttemptFailures.fallsBack(error, FallbackStrategy.default))
        assertFalse("handed to the next model under always", AttemptFailures.fallsBack(error, FallbackStrategy.always))
        assertFalse(error.isRetryable)
    }

    @Test fun anthropicStreamAndOneShot() {
        assertRefusal(refusal { base -> runBlocking { AnthropicProvider("made-up", basePath = base).streamMessage(hello, null, 8).toList() } })
        assertRefusal(refusal { base -> runBlocking { AnthropicProvider("made-up", basePath = base).sendMessage(hello, null, 8) } })
    }

    @Test fun openAIStreamAndOneShot() {
        assertRefusal(refusal { base -> runBlocking { OpenAIProvider("made-up", LLMModel.gpt4oMini, basePath = base).streamMessage(hello, null, 8).toList() } })
        assertRefusal(refusal { base -> runBlocking { OpenAIProvider("made-up", LLMModel.gpt4oMini, basePath = base).sendMessage(hello, null, 8) } })
    }

    @Test fun geminiStreamAndOneShot() {
        assertRefusal(refusal { base -> runBlocking { GeminiProvider("made-up", basePath = base).streamMessage(hello, null, 8).toList() } })
        assertRefusal(refusal { base -> runBlocking { GeminiProvider("made-up", basePath = base).sendMessage(hello, null, 8) } })
    }

    @Test fun theOpenAISignInDoesNotRetryARefusedRedirect() {
        var attempts = 0
        val error = runCatching {
            OpenAIOAuthManager.tokenAttempts(sleep = {}) { attempts++; throw CredentialRedirects.Refused(host) }
        }.exceptionOrNull()
        assertTrue(error.toString(), error is CredentialRedirects.Refused)
        assertEquals(1, attempts)
        var flaky = 0
        assertEquals("ok", OpenAIOAuthManager.tokenAttempts(sleep = {}) { if (++flaky < 3) throw java.net.UnknownHostException("made-up") else "ok" })
    }
}
