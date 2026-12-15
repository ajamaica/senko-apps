package com.usesenko.app.network

import com.usesenko.app.auth.OAuthManager
import com.usesenko.app.data.model.LLMMessage
import com.usesenko.app.data.model.LLMModel
import com.usesenko.app.mcp.oauth.MCPOAuthController
import com.usesenko.app.provider.anthropic.AnthropicModelsApi
import com.usesenko.app.provider.anthropic.AnthropicProvider
import com.usesenko.app.provider.gemini.GeminiModelsApi
import com.usesenko.app.provider.gemini.GeminiProvider
import com.usesenko.app.provider.openai.OpenAIModelsApi
import com.usesenko.app.provider.openai.OpenAIProvider
import com.usesenko.app.provider.voice.DoubaoVoiceProvider
import com.usesenko.app.provider.voice.ElevenLabsVoiceProvider
import com.usesenko.app.provider.voice.VoiceOutputRequest
import com.usesenko.app.provider.voice.VoiceProvider
import com.usesenko.app.debug.ProviderMutationMethods
import kotlinx.coroutines.flow.toList
import kotlinx.coroutines.runBlocking
import okhttp3.HttpUrl.Companion.toHttpUrl
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.RequestBody.Companion.toRequestBody
import okhttp3.mockwebserver.MockResponse
import okhttp3.mockwebserver.MockWebServer
import okhttp3.mockwebserver.QueueDispatcher
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test

/**
 * A credential-bearing client follows a redirect only to the same host and port. OkHttp itself
 * drops `Authorization` on a cross-host redirect, but not `x-api-key`, `x-goog-api-key`,
 * `api-key` or `xi-api-key`, and a 307/308 resends the body (a token request's secrets) as it is.
 * Two local stub servers: the first answers with a redirect to the second, which must receive
 * nothing. Keys are made up.
 */
class CredentialRedirectsTest {
    private val key = "made-up-redirect-key-0000"
    private lateinit var origin: MockWebServer
    private lateinit var elsewhere: MockWebServer

    @Before fun start() {
        // An empty queue answers 404 at once instead of holding the call open.
        origin = MockWebServer().apply { (dispatcher as QueueDispatcher).setFailFast(true); start() }
        elsewhere = MockWebServer().apply { (dispatcher as QueueDispatcher).setFailFast(true); start() }
        repeat(4) { elsewhere.enqueue(MockResponse().setBody("""{"data":[],"models":[]}""")) }
    }

    @After fun stop() {
        origin.shutdown()
        elsewhere.shutdown()
    }

    private val target get() = elsewhere.url("/captured?made-up-query=1").toString()

    private fun redirect(code: Int = 302, location: String = target) {
        repeat(4) { origin.enqueue(MockResponse().setResponseCode(code).setHeader("Location", location)) }
    }

    private fun failureOf(action: suspend () -> Unit): Throwable? = runCatching { runBlocking { action() } }.exceptionOrNull()

    private fun chain(error: Throwable?): String = generateSequence(error) { it.cause }.joinToString(" <- ") { it.message.orEmpty() }

    private fun assertNothingReachedElsewhere(error: Throwable?) {
        assertEquals("the redirect target received a request", 0, elsewhere.requestCount)
        assertNotNull("a refused redirect is an error", error)
        val text = chain(error)
        assertTrue(text, text.contains(elsewhere.hostName))
        assertFalse("only the host is named: $text", text.contains("/captured") || text.contains("made-up-query"))
        assertFalse(text, text.contains(key))
    }

    private val hello = listOf(LLMMessage(LLMMessage.Role.USER, "hi"))

    @Test fun geminiChatDoesNotFollowToAnotherServer() {
        redirect()
        val provider = GeminiProvider(key, LLMModel.gemini25Flash, basePath = origin.url("/v1beta").toString())
        assertNothingReachedElsewhere(failureOf { provider.sendMessage(hello, null, 10) })
        assertEquals(key, origin.takeRequest().getHeader("x-goog-api-key"))
    }

    @Test fun anthropicChatDoesNotFollowToAnotherServer() {
        redirect(307)
        val provider = AnthropicProvider(key, LLMModel.claudeHaiku45, basePath = origin.url("/").toString().trimEnd('/'))
        assertNothingReachedElsewhere(failureOf { provider.streamMessage(hello, null, 10).toList() })
    }

    @Test fun azureChatDoesNotFollowToAnotherServer() {
        redirect(308)
        val provider = OpenAIProvider(key, LLMModel.gpt4oMini, basePath = origin.url("/v1").toString().trimEnd('/'), isAzure = true)
        assertNothingReachedElsewhere(failureOf { provider.streamMessage(hello, null, 10).toList() })
        assertEquals(key, origin.takeRequest().getHeader("api-key"))
    }

    @Test fun openAIImagesDoNotFollowToAnotherServer() {
        redirect()
        val provider = OpenAIProvider(key, LLMModel.gpt4oMini, basePath = origin.url("/v1").toString().trimEnd('/'))
        assertNothingReachedElsewhere(failureOf { provider.generateImage("a made-up picture") })
    }

    @Test fun speechDoesNotFollowToAnotherServer() {
        redirect()
        val eleven = ElevenLabsVoiceProvider("e", origin.url("/").toString(), key)
        assertNothingReachedElsewhere(failureOf { eleven.synthesize(VoiceOutputRequest("hello")) })
        assertEquals(key, origin.takeRequest().getHeader("xi-api-key"))
    }

    @Test fun doubaoSpeechDoesNotFollowToAnotherServer() {
        redirect(307)
        val doubao = object : VoiceProvider("d", origin.url("/").toString(), key) {}
        val request = DoubaoVoiceProvider("d", key).buildVoiceOutputRequest(VoiceOutputRequest("hello")).newBuilder()
            .url(origin.url("/api/v3/tts/unidirectional")).build()
        assertNothingReachedElsewhere(failureOf { doubao.executeRequest(request) })
        assertEquals(key, origin.takeRequest().getHeader("X-Api-Key"))
    }

    @Test fun modelListsDoNotFollowToAnotherServer() {
        redirect()
        runBlocking {
            runCatching { GeminiModelsApi.fetchModels(key, endpoint = origin.url("/v1beta/models").toString()) }
            runCatching { AnthropicModelsApi.fetchModels(key, origin.url("/v1").toString()) }
            runCatching { OpenAIModelsApi.fetchModels(key, origin.url("/v1").toString()) }
        }
        assertEquals("the redirect target received a request", 0, elsewhere.requestCount)
    }

    @Test fun tokenRequestsDoNotResendTheirBodyToAnotherServer() {
        for (client in listOf(OAuthManager.httpClient, MCPOAuthController.transport, ProviderMutationMethods.connectionTestClient(5_000))) {
            redirect(307)
            val request = Request.Builder().url(origin.url("/token"))
                .post("grant_type=refresh_token&refresh_token=$key".toRequestBody("application/x-www-form-urlencoded".toMediaType())).build()
            val error = runCatching { client.newCall(request).execute().close() }.exceptionOrNull()
            assertNothingReachedElsewhere(error)
        }
    }

    @Test fun anotherHostNameOnTheSamePortIsRefused() {
        val other = if (origin.hostName == "127.0.0.1") "localhost" else "127.0.0.1"
        redirect(location = "http://$other:${origin.port}/elsewhere")
        val provider = GeminiProvider(key, LLMModel.gemini25Flash, basePath = origin.url("/v1beta").toString())
        val error = failureOf { provider.sendMessage(hello, null, 10) }
        assertEquals(1, origin.requestCount)
        assertTrue(chain(error), chain(error).contains(other))
    }

    @Test fun aRedirectOnTheSameServerIsStillFollowed() {
        origin.enqueue(MockResponse().setResponseCode(307).setHeader("Location", origin.url("/moved/models/x:generateContent")))
        origin.enqueue(MockResponse().setBody("""{"candidates":[{"content":{"parts":[{"text":"ok"}]}}]}"""))
        val provider = GeminiProvider(key, LLMModel.gemini25Flash, basePath = origin.url("/v1beta").toString())
        val answer = runBlocking { provider.sendMessage(hello, null, 10) }
        assertEquals("ok", answer.text)
        origin.takeRequest()
        val followed = origin.takeRequest()
        assertEquals("/moved/models/x:generateContent", followed.path)
        assertEquals(key, followed.getHeader("x-goog-api-key"))
    }

    @Test fun theRuleIsSameHostAndPortWithAnUpgradeToHttps() {
        fun allows(from: String, to: String) = CredentialRedirects.allows(from.toHttpUrl(), to.toHttpUrl())
        assertTrue(allows("https://api.stub.invalid/v1/a", "https://api.stub.invalid/v2/b?x=1"))
        assertTrue(allows("https://api.stub.invalid/a", "https://API.stub.invalid:443/b"))
        assertTrue(allows("http://api.stub.invalid/a", "https://api.stub.invalid/b"))
        assertTrue(allows("http://api.stub.invalid:8080/a", "https://api.stub.invalid:8080/b"))
        assertTrue(allows("http://api.stub.invalid:8080/a", "http://api.stub.invalid:8080/b"))
        assertFalse(allows("https://api.stub.invalid/a", "http://api.stub.invalid/b"))
        assertFalse(allows("https://api.stub.invalid/a", "https://other.stub.invalid/a"))
        assertFalse(allows("https://api.stub.invalid/a", "https://api.stub.invalid.evil.invalid/a"))
        assertFalse(allows("https://api.stub.invalid/a", "https://api.stub.invalid:8443/a"))
        assertFalse(allows("http://api.stub.invalid:8080/a", "https://api.stub.invalid/a"))
        assertFalse(allows("http://api.stub.invalid/a", "http://api.stub.invalid:8080/a"))
    }

    @Test fun aRefusedRedirectIsAProtocolErrorThatNamesTheHostOnly() {
        val refused = CredentialRedirects.Refused("other.stub.invalid")
        assertTrue(refused is java.net.ProtocolException)
        assertTrue(refused.message!!, refused.message!!.contains("other.stub.invalid"))
    }

    @Test fun theSharedCredentialClientsAreGuarded() {
        val guarded = listOf(OAuthManager.httpClient, MCPOAuthController.transport, VoiceProvider.httpClient,
            ProviderMutationMethods.connectionTestClient(5_000))
        for (client in guarded) assertTrue(CredentialRedirects.isGuarded(client))
    }

    /** A reverse proxy on its own port that upgrades to HTTPS on that same port is followed; nothing broader. */
    @Test fun anUpgradeOnTheSameNonDefaultPortIsFollowed() {
        fun allows(from: String, to: String) = CredentialRedirects.allows(from.toHttpUrl(), to.toHttpUrl())
        assertTrue(allows("http://proxy.stub.invalid:8080/v1", "https://proxy.stub.invalid:8080/v1"))
        assertTrue(allows("http://proxy.stub.invalid:8443/v1", "https://PROXY.stub.invalid:8443/v2"))
        assertFalse(allows("http://proxy.stub.invalid:8080/v1", "https://proxy.stub.invalid:8443/v1"))
        assertFalse(allows("http://proxy.stub.invalid:8080/v1", "https://proxy.stub.invalid/v1"))
        assertFalse(allows("http://proxy.stub.invalid/v1", "https://proxy.stub.invalid:8443/v1"))
        assertFalse(allows("https://proxy.stub.invalid:8443/v1", "http://proxy.stub.invalid:8443/v1"))
        assertFalse(allows("http://proxy.stub.invalid:8080/v1", "https://other.stub.invalid:8080/v1"))
    }

    @Test fun aProxyUpgradeIsFollowedEndToEnd() {
        // The stub speaks plain HTTP, so the upgraded hop fails to connect; what matters is that the
        // rule let it through (no refusal) and no other host was asked.
        origin.enqueue(MockResponse().setResponseCode(301).setHeader("Location", "https://${origin.hostName}:${origin.port}/v1beta/x"))
        val provider = GeminiProvider(key, LLMModel.gemini25Flash, basePath = origin.url("/v1beta").toString())
        val error = failureOf { provider.sendMessage(hello, null, 10) }
        assertFalse(chain(error), generateSequence(error) { it.cause }.any { it is CredentialRedirects.Refused || it is com.usesenko.app.data.model.LLMError.RedirectRefused })
        assertEquals(0, elsewhere.requestCount)
    }
}
