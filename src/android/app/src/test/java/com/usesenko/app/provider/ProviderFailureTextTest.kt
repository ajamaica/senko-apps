package com.usesenko.app.provider

import com.usesenko.app.data.model.LLMError
import com.usesenko.app.data.model.LLMMessage
import com.usesenko.app.data.model.LLMModel
import com.usesenko.app.mcp.oauth.MCPOAuthController
import com.usesenko.app.provider.anthropic.AnthropicProvider
import com.usesenko.app.provider.gemini.GeminiProvider
import com.usesenko.app.provider.openai.OpenAIProvider
import com.usesenko.app.provider.voice.VoiceProviderException
import com.usesenko.app.ui.chat.engine.loop.AttemptFailures
import com.usesenko.app.util.SecretRedaction
import java.io.File
import kotlinx.coroutines.flow.toList
import kotlinx.coroutines.runBlocking
import okhttp3.mockwebserver.MockResponse
import okhttp3.mockwebserver.MockWebServer
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * What a failed request shows in chat and settings: the status, plus the provider's documented
 * error message (masked, at most 300 characters) when the answer has that provider's error
 * shape; the status alone otherwise. Classification that reads the answer (context too large,
 * a permanent 503) still sees it, bounded, whatever is shown. Local stub servers, made-up text.
 */
class ProviderFailureTextTest {
    private val secret = "made-up-secret-5512"
    private val hello = listOf(LLMMessage(LLMMessage.Role.USER, "hi"))

    private fun failure(status: Int, body: String, type: String? = null, call: (String) -> Unit): Throwable {
        val server = MockWebServer()
        server.start()
        try {
            server.enqueue(MockResponse().setResponseCode(status).setBody(body).apply { if (type != null) setHeader("Content-Type", type) })
            val thrown = runCatching { call(server.url("/v1").toString().trimEnd('/')) }.exceptionOrNull()
            return AttemptFailures.unwrap(thrown as Exception) ?: thrown
        } finally { server.shutdown() }
    }

    private fun openAI(status: Int, body: String, type: String? = null) = failure(status, body, type) { base ->
        runBlocking { OpenAIProvider("made-up", LLMModel.gpt4oMini, basePath = base).streamMessage(hello, null, 64).toList() }
    }
    private fun anthropic(status: Int, body: String, type: String? = null) = failure(status, body, type) { base ->
        runBlocking { AnthropicProvider("made-up", basePath = base).streamMessage(hello, null, 64).toList() }
    }
    private fun gemini(status: Int, body: String, type: String? = null) = failure(status, body, type) { base ->
        runBlocking { GeminiProvider("made-up", basePath = base).streamMessage(hello, null, 64).toList() }
    }

    private val plainText = "upstream proxy says: X-Api-Key: $secret internal host db-7.stub.invalid"
    private val html = "<html><body><h1>502 Bad Gateway</h1><p>nginx at 10.0.0.7 $secret</p></body></html>"
    private val otherJson = """{"trace":"stack at Foo.kt:12 $secret","api_key":"$secret"}"""

    // --- OpenAI and compatible servers -----------------------------------------------------------

    @Test fun openAIShowsTheDocumentedMessageWithTheStatus() {
        assertEquals("Provider error: HTTP 400: Invalid model name",
            openAI(400, """{"error":{"message":"Invalid model name","type":"invalid_request_error"}}""").message)
    }

    @Test fun compatibleServersMayAnswerWithATopLevelMessageDetailOrStringError() {
        assertEquals("Provider error: HTTP 400: model not loaded", openAI(400, """{"message":"model not loaded"}""").message)
        assertEquals("Provider error: HTTP 422: Field required", openAI(422, """{"detail":"Field required"}""").message)
        assertEquals("Provider error: HTTP 404: no such route", openAI(404, """{"error":"no such route"}""").message)
    }

    @Test fun openAIShowsTheStatusAloneForAnyOtherAnswer() {
        for (body in listOf(plainText, html, otherJson, """{"detail":[{"loc":["body"],"msg":"x $secret"}]}""", "")) {
            assertEquals(body, "Provider error: HTTP 400", openAI(400, body).message)
        }
        assertEquals("Transient error: HTTP 502", openAI(502, html).message)
    }

    @Test fun theShownMessageIsMaskedAndCut() {
        val long = "Bad request api_key=$secret " + "y".repeat(2000)
        val message = openAI(400, """{"error":{"message":"$long"}}""").message!!
        assertFalse(message, message.contains(secret))
        assertTrue(message, message.contains("api_key=${SecretRedaction.MASK}"))
        assertTrue("cut: ${message.length}", message.length <= "Provider error: HTTP 400: ".length + 302)
    }

    @Test fun contextTooLargeIsStillRecognisedWhenOnlyTheStatusIsShown() {
        val error = openAI(400, "error: the request exceeds the available context size, try increasing it")
        assertEquals("Provider error: HTTP 400", error.message)
        assertTrue((error as LLMError).isContextTooLarge)
        val json = openAI(400, """{"error":{"code":"context_length_exceeded","message":"Too long."}}""")
        assertEquals("Provider error: HTTP 400: Too long.", json.message)
        assertTrue((json as LLMError).isContextTooLarge)
    }

    @Test fun aPermanent503IsStillRecognisedFromTheAnswer() {
        val error = openAI(503, "upstream: model_not_found for made-up-model")
        assertTrue(error.toString(), error is LLMError.ProviderError)
        assertEquals("Provider error: HTTP 503", error.message)
        assertTrue(openAI(503, "busy") is LLMError.TransientError)
    }

    @Test fun authAndRateLimitsStayClassifiedByStatus() {
        assertTrue(openAI(401, plainText) is LLMError.InvalidApiKey)
        assertTrue(openAI(429, plainText) is LLMError.RateLimited)
        assertTrue(anthropic(401, plainText) is LLMError.InvalidApiKey)
        assertTrue(gemini(429, plainText) is LLMError.RateLimited)
    }

    // --- Anthropic ---------------------------------------------------------------------------------

    @Test fun anthropicShowsItsErrorTypeAndMessage() {
        assertEquals("Provider error: HTTP 400: [invalid_request_error] max_tokens: 99999 > 64000, the maximum allowed",
            anthropic(400, """{"type":"error","error":{"type":"invalid_request_error","message":"max_tokens: 99999 > 64000, the maximum allowed"}}""").message)
        assertEquals("Transient error: HTTP 529: [overloaded_error] Overloaded",
            anthropic(529, """{"type":"error","error":{"type":"overloaded_error","message":"Overloaded"}}""").message)
    }

    @Test fun anthropicShowsTheStatusAloneForAnyOtherAnswer() {
        for (body in listOf(plainText, html, otherJson, """{"error":{"type":"x"}}""")) {
            assertEquals(body, "Provider error: HTTP 400", anthropic(400, body).message)
        }
        val tooLong = anthropic(400, "<html>prompt is too long: 250000 tokens > 200000 maximum</html>")
        assertEquals("Provider error: HTTP 400", tooLong.message)
        assertTrue((tooLong as LLMError).isContextTooLarge)
    }

    // --- Gemini ------------------------------------------------------------------------------------

    @Test fun geminiShowsItsErrorMessage() {
        assertEquals("Provider error: HTTP 400: API key not valid. Please pass a valid API key.",
            gemini(400, """{"error":{"code":400,"message":"API key not valid. Please pass a valid API key.","status":"INVALID_ARGUMENT"}}""").message)
    }

    @Test fun geminiShowsTheStatusAloneForAnyOtherAnswer() {
        for (body in listOf(plainText, html, otherJson)) assertEquals(body, "Provider error: HTTP 400", gemini(400, body).message)
        assertEquals("Transient error: HTTP 503", gemini(503, html).message)
    }

    // --- Speech ------------------------------------------------------------------------------------

    private fun speech(code: Int, body: String?) = VoiceProviderException.Http(code, body?.toByteArray()).message

    @Test fun speechShowsEachVendorsDocumentedMessage() {
        assertEquals("Request failed (HTTP 400): bad voice", speech(400, """{"error":{"message":"bad voice"}}"""))
        assertEquals("Request failed (HTTP 400): bad voice", speech(400, """{"error":"bad voice"}"""))
        assertEquals("Request failed (HTTP 400): bad voice", speech(400, """{"message":"bad voice"}"""))
        assertEquals("Request failed (HTTP 422): bad voice", speech(422, """{"detail":"bad voice"}"""))
        assertEquals("Request failed (HTTP 401): quota", speech(401, """{"detail":{"status":"quota_exceeded","message":"quota"}}"""))
        assertEquals("Request failed (HTTP 400): bad model", speech(400, """{"err_code":"INVALID","err_msg":"bad model"}"""))
    }

    @Test fun speechShowsTheStatusAloneForAnyOtherAnswer() {
        for (body in listOf(plainText, html, otherJson, """{"error":{"code":5,"detail":"$secret"}}""", "upstream timed out")) {
            assertEquals(body, "Request failed (HTTP 500)", speech(500, body))
        }
        assertEquals("Request failed (HTTP 404) — check the provider's Base URL and model name", speech(404, plainText))
    }

    // --- A local server's or proxy's one-line plain-text answer ----------------------------------

    @Test fun aShortPlainTextLineIsShownAfterTheStatus() {
        val line = "model 'made-up-7b' not found, try pulling it first"
        assertEquals("Provider error: HTTP 404: $line", openAI(404, line, "text/plain; charset=utf-8").message)
        assertEquals("Provider error: HTTP 400: $line", anthropic(400, "$line\n", "text/plain").message)
        assertEquals("Transient error: HTTP 502: Bad gateway", gemini(502, "Bad gateway", "TEXT/PLAIN").message)
        assertEquals("Request failed (HTTP 500): upstream timed out",
            VoiceProviderException.Http(500, "upstream timed out".toByteArray(), "text/plain").message)
    }

    @Test fun aPlainTextLineIsMaskedAndLosesControlCharacters() {
        val message = openAI(401 + 99, "refused key=$secret\u0007\u001b[31m now", "text/plain").message!!
        assertFalse(message, message.contains(secret))
        assertFalse(message, message.any { it.code < 0x20 || it.code == 0x7f })
        assertTrue(message, message.startsWith("Provider error: HTTP 500: ") || message.startsWith("Transient error: HTTP 500: "))
    }

    @Test fun anythingElseStaysTheStatusAlone() {
        assertEquals("Provider error: HTTP 400", openAI(400, "first line\nsecond line $secret", "text/plain").message)
        assertEquals("Provider error: HTTP 400", openAI(400, "x".repeat(201), "text/plain").message)
        assertEquals("Provider error: HTTP 400", openAI(400, "one line", "text/html").message)
        assertEquals("Provider error: HTTP 400", openAI(400, "one line").message)
        assertEquals("Provider error: HTTP 400", openAI(400, "   ", "text/plain").message)
        assertEquals("Request failed (HTTP 500)", VoiceProviderException.Http(500, "a\nb".toByteArray(), "text/plain").message)
    }

    // --- Connected-service sign-in -----------------------------------------------------------------

    @Test fun aConnectedServiceTokenFailureShowsTheOAuthErrorOnly() {
        assertEquals("Token exchange failed (400): invalid_grant: The code has expired.",
            MCPOAuthController.tokenFailure(400, """{"error":"invalid_grant","error_description":"The code has expired."}"""))
        assertEquals("Token exchange failed (400): invalid_client",
            MCPOAuthController.tokenFailure(400, """{"error":"invalid_client"}"""))
        for (body in listOf(plainText, html, otherJson)) assertEquals("Token exchange failed (502)", MCPOAuthController.tokenFailure(502, body))
    }

    @Test fun aConnectedServiceTokenAnswerThatIsNotJsonIsNotQuoted() {
        // Android's JSON parser quotes the text it could not read in its message; the error does not.
        val answer = "access_token=$secret&scope=x"
        assertEquals("Token exchange failed: the answer was not JSON (${answer.length} characters).", MCPOAuthController.unreadableTokenAnswer(answer))
    }

    // --- Provider sign-in --------------------------------------------------------------------------

    /** No sign-in error built in these files quotes the token endpoint's answer, masked or not. */
    @Test fun signInErrorsDoNotQuoteTheAnswer() {
        val root = File("src/main/java/com/usesenko/app/auth")
        val offenders = root.walkTopDown().filter { it.extension == "kt" }.flatMap { file ->
            file.readLines().withIndex().filter { (_, line) -> "Exception(" in line && "sanitizeBody(" in line }
                .map { (index, line) -> "${file.name}:${index + 1}: ${line.trim()}" }
        }.toList()
        assertTrue(root.absolutePath, root.isDirectory)
        assertEquals(emptyList<String>(), offenders)
    }
}
