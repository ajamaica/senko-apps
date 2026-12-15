package com.usesenko.app.provider

import android.content.ContextWrapper
import com.usesenko.app.auth.OpenAIOAuthManager
import com.usesenko.app.data.model.ThinkingLevel
import com.usesenko.app.provider.openai.ResponsesStreamDecoder
import com.usesenko.app.provider.thinking.ThinkingRequestPolicy
import com.usesenko.app.provider.thinking.ThinkingRuleResolver
import com.usesenko.app.provider.voice.AlibabaVoiceProvider
import com.usesenko.app.provider.voice.AzureTTSVoiceProvider
import com.usesenko.app.provider.voice.DoubaoVoiceProvider
import com.usesenko.app.provider.voice.GeminiVoiceProvider
import com.usesenko.app.provider.voice.MimoVoiceProvider
import com.usesenko.app.provider.voice.MiniMaxVoiceProvider
import com.usesenko.app.provider.voice.OpenRouterVoiceProvider
import com.usesenko.app.provider.voice.VoiceInputRequest
import com.usesenko.app.provider.voice.VoiceOutputRequest
import com.usesenko.app.provider.voice.VoiceProvider
import com.usesenko.app.provider.voice.VoiceProviderException
import com.usesenko.app.provider.voice.VoiceProviderFactory
import com.usesenko.app.provider.voice.XAIVoiceProvider
import com.usesenko.app.provider.voice.azureDefaultVoice
import com.usesenko.app.speech.correction.ConversationContext
import com.usesenko.app.speech.correction.CorrectionCandidate
import com.usesenko.app.speech.correction.CorrectionContextBudget
import com.usesenko.app.speech.correction.CorrectionError
import com.usesenko.app.speech.correction.CorrectionOutcome
import com.usesenko.app.speech.correction.CorrectionStrategy
import com.usesenko.app.speech.correction.PinyinNormalizer
import com.usesenko.app.speech.correction.VocabularyFilter
import com.usesenko.app.speech.correction.VoiceCorrectionEngine
import java.io.File
import java.nio.file.Files
import java.util.Base64
import kotlin.coroutines.Continuation
import kotlin.coroutines.EmptyCoroutineContext
import kotlinx.coroutines.runBlocking
import okhttp3.Request
import okhttp3.mockwebserver.MockResponse
import okhttp3.mockwebserver.MockWebServer
import okhttp3.mockwebserver.RecordedRequest
import okio.Buffer
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertSame
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * Contract for the provider, sign-in and speech holes of `docs/cleanroom/android/tail-providers.md`.
 * Requests go to a local stub server or are read in memory; keys and tokens are made up.
 */
class TailProvidersTest {

    // --- Helpers ---------------------------------------------------------------------------------

    private fun <T> withServer(vararg answers: MockResponse, action: (MockWebServer) -> T): T {
        val server = MockWebServer()
        answers.forEach(server::enqueue)
        server.start()
        try { return action(server) } finally { server.shutdown() }
    }

    private fun bodyOf(request: Request): String = Buffer().also { request.body!!.writeTo(it) }.readUtf8()

    private fun sent(provider: VoiceProvider, request: Request, server: MockWebServer): RecordedRequest {
        runBlocking { provider.executeRequest(request) }
        return server.takeRequest()
    }

    /** A context whose secure preferences fall back to the in-memory store, kept apart per test. */
    private fun context(): ContextWrapper {
        val dir: File = Files.createTempDirectory("tail-providers").toFile().also { it.deleteOnExit() }
        return object : ContextWrapper(null) {
            override fun getDataDir(): File = dir
            override fun getApplicationContext() = this
        }
    }

    private fun jwt(claims: JSONObject): String {
        val encoder = Base64.getUrlEncoder().withoutPadding()
        return "${encoder.encodeToString("{}".toByteArray())}.${encoder.encodeToString(claims.toString().toByteArray())}.sig"
    }

    private fun callTokensReceived(manager: Any, tokens: JSONObject) {
        val method = generateSequence<Class<*>>(manager.javaClass) { it.superclass }
            .mapNotNull { type -> type.declaredMethods.firstOrNull { it.name == "onTokensReceived" } }.first()
        method.isAccessible = true
        val done = object : Continuation<Unit> {
            override val context = EmptyCoroutineContext
            override fun resumeWith(result: Result<Unit>) { result.getOrThrow() }
        }
        method.invoke(manager, tokens, done)
    }

    // --- Hole: the ChatGPT account id --------------------------------------------------------------

    @Test fun openAIAccountIdComesFromTheIdTokenAndIsStoredUnderItsKey() {
        val context = context()
        val manager = OpenAIOAuthManager(context, "inst-o")
        assertNull(manager.accountId)
        callTokensReceived(manager, JSONObject().put("id_token", jwt(JSONObject().put("chatgpt_account_id", "acct-made-up").put("chatgpt_plan_type", "plus"))))
        assertEquals("acct-made-up", manager.accountId)
        assertEquals("acct-made-up", manager.exportOAuthString("account_id"))
        callTokensReceived(manager, JSONObject().put("id_token", jwt(JSONObject().put("other", "x"))))
        assertEquals("a token without the claim keeps the stored id", "acct-made-up", manager.accountId)
        callTokensReceived(manager, JSONObject().put("id_token", jwt(JSONObject().put("chatgpt_account_id", ""))))
        assertEquals("acct-made-up", manager.accountId)
        manager.importOAuthString("account_id", "restored")
        assertEquals("restored", manager.accountId)
        assertNull(OpenAIOAuthManager(context, "other").accountId)
    }

    // --- Hole: a Responses function call is announced ------------------------------------------

    @Test fun aFunctionCallIsAnnouncedOnceWithTheJoinedIdAndOnlyWhenComplete() = runBlocking {
        val events = mutableListOf<ResponsesStreamDecoder.Event>()
        val decoder = ResponsesStreamDecoder { events += it }
        suspend fun added(id: String?, call: String?, name: String?) = decoder.accept(JSONObject().put("type", "response.output_item.added")
            .put("item", JSONObject().put("type", "function_call").apply { id?.let { put("id", it) }; call?.let { put("call_id", it) }; name?.let { put("name", it) } }), false)
        assertFalse(added("item-1", "call-1", "lookup"))
        added(null, "call-2", "lookup"); added("item-3", null, "lookup"); added("item-4", "call-4", null)
        val starts = events.filterIsInstance<ResponsesStreamDecoder.Event.Chunk>().map { it.value }
        assertEquals(listOf(com.usesenko.app.data.model.LLMStreamChunk.ToolUseStart("call-1|item-1", "lookup")), starts)
        decoder.accept(JSONObject().put("type", "response.function_call_arguments.delta").put("item_id", "item-1").put("delta", "{}"), false)
        decoder.accept(JSONObject().put("type", "response.function_call_arguments.delta").put("item_id", "item-4").put("delta", "{}"), false)
        assertEquals(ResponsesStreamDecoder.Event.UnknownTool("item-4"), events.last())
        decoder.finishInput()
        val done = events.filterIsInstance<ResponsesStreamDecoder.Event.Chunk>().map { it.value }
            .filterIsInstance<com.usesenko.app.data.model.LLMStreamChunk.ToolCallComplete>().single()
        assertEquals("call-1|item-1", done.id)
        assertEquals("lookup", done.name)
    }

    // --- Hole: an image's identity in a request plan ----------------------------------------------

    @Test fun anImageIdNamesOneArrayInstance() {
        val image = byteArrayOf(1, 2, 3)
        assertEquals(ImageBudget.ImagePartId.of(image), ImageBudget.ImagePartId.of(image))
        val map = mapOf(ImageBudget.ImagePartId.of(image) to "kept")
        assertEquals("kept", map[ImageBudget.ImagePartId.of(image)])
        image[0] = 9
        assertEquals("changing the content keeps the id", "kept", map[ImageBudget.ImagePartId.of(image)])
        val old = ByteArray(10)
        val plan = ImageBudget.planRequestBudget(
            listOf(ImageBudget.BudgetImage(old, "/old", "image/png"), ImageBudget.BudgetImage(image, "/new", "image/png")),
            maxBytes = 5,
        )
        assertEquals(setOf(ImageBudget.ImagePartId.of(old)), plan.droppedIds)
        assertEquals("/old", plan.droppedPaths[ImageBudget.ImagePartId.of(old)])
    }

    // --- Hole: the effort value sent for a thinking level ---------------------------------------

    @Test fun everyThinkingLevelHasOneWireEffort() {
        val expected = mapOf(
            ThinkingLevel.OFF to "low", ThinkingLevel.LOW to "low", ThinkingLevel.MEDIUM to "medium",
            ThinkingLevel.HIGH to "high", ThinkingLevel.XHIGH to "xhigh", ThinkingLevel.MAX to "max", ThinkingLevel.ULTRA to "max",
        )
        assertEquals(ThinkingLevel.entries.toSet(), expected.keys)
        for ((level, effort) in expected) {
            assertEquals(level.name, effort, ThinkingRequestPolicy.wireEffort(level))
            assertEquals(level.name, effort, ThinkingRuleResolver.wireEffort(level))
        }
    }

    // --- Hole: compound voice credentials -----------------------------------------------------------

    @Test fun compoundCredentialsSplitOnSemicolonsTrimmedWithoutEmptyParts() {
        assertEquals(emptyList<String>(), VoiceProviderFactory.splitCompound(null))
        assertEquals(emptyList<String>(), VoiceProviderFactory.splitCompound(""))
        assertEquals(emptyList<String>(), VoiceProviderFactory.splitCompound(" ; ;;"))
        assertEquals(listOf("app"), VoiceProviderFactory.splitCompound("app"))
        assertEquals(listOf("app id", "key", "secret"), VoiceProviderFactory.splitCompound("  app id ;key;; secret ;"))
        assertEquals(listOf("a,b", "c"), VoiceProviderFactory.splitCompound("a,b;\tc\n"))
    }

    // --- Hole: the shared voice HTTP client --------------------------------------------------------

    @Test fun voiceRequestsShareOneClientWithTheseTimeouts() {
        val client = VoiceProvider.httpClient
        assertSame(client, VoiceProvider.httpClient)
        assertEquals(30_000, client.connectTimeoutMillis)
        // Two minutes of silence either way end a request; there is no overall limit, so a five-minute dictation
        // uploading on a slow link, or a long reply read aloud while it streams, is never cut off.
        assertEquals(120_000, client.readTimeoutMillis)
        assertEquals(120_000, client.writeTimeoutMillis)
        assertEquals(0, client.callTimeoutMillis)
        assertTrue(client.retryOnConnectionFailure)
        assertTrue(client.followRedirects)
        assertTrue(client.interceptors.isEmpty())
    }

    // --- Holes: vendor defaults, observed in the requests they produce -------------------------

    @Test fun geminiVoiceSpeaksOnlyAndAsksForItsDefaultModel() = withServer(MockResponse().setBody("{}")) { server ->
        val provider = GeminiVoiceProvider("g", server.url("/").toString(), "made-up-key")
        assertFalse(provider.supportsVoiceInput)
        assertTrue(provider.supportsVoiceOutput)
        assertEquals("gemini-2.5-flash-preview-tts", provider.defaultVoiceOutputModel())
        val recorded = sent(provider, provider.buildVoiceOutputRequest(VoiceOutputRequest("hello")), server)
        assertEquals("POST", recorded.method)
        assertEquals("/v1beta/models/gemini-2.5-flash-preview-tts:generateContent", recorded.path)
        assertEquals("made-up-key", recorded.getHeader("x-goog-api-key"))
        val failure = runCatching { runBlocking { provider.transcribe(VoiceInputRequest(byteArrayOf())) } }.exceptionOrNull()
        assertTrue(failure is VoiceProviderException.Unsupported)
        assertEquals("Unsupported: GeminiVoiceProvider does not support voice input", failure!!.message)
    }

    @Test fun azureSpeaksOnlyWithItsDefaultVoice() = withServer(MockResponse().setBody("x")) { server ->
        val provider = AzureTTSVoiceProvider("a", server.url("/").toString(), "made-up-key")
        assertFalse(provider.supportsVoiceInput)
        assertEquals("azure-tts", provider.defaultVoiceOutputModel())
        // Fixed after the rewrite: the default voice follows the app's language; this request is made in Chinese.
        val saved = java.util.Locale.getDefault()
        java.util.Locale.setDefault(java.util.Locale.SIMPLIFIED_CHINESE)
        val recorded = try {
            assertEquals("zh-CN-XiaoxiaoNeural", provider.defaultVoiceOutputVoice())
            sent(provider, provider.buildVoiceOutputRequest(VoiceOutputRequest("a<b")), server)
        } finally {
            java.util.Locale.setDefault(saved)
        }
        assertEquals("/cognitiveservices/v1", recorded.path)
        assertEquals("audio-24khz-48kbitrate-mono-mp3", recorded.getHeader("X-Microsoft-OutputFormat"))
        assertEquals("made-up-key", recorded.getHeader("Ocp-Apim-Subscription-Key"))
        assertEquals(
            "<speak version=\"1.0\" xmlns=\"http://www.w3.org/2001/10/synthesis\" xml:lang=\"zh-CN\"><voice name=\"zh-CN-XiaoxiaoNeural\">a&lt;b</voice></speak>",
            recorded.body.readUtf8(),
        )
    }

    @Test fun azuresDefaultVoiceSpeaksTheAppsLanguageAndFallsBackToEnglish() {
        fun voice(tag: String) = azureDefaultVoice(java.util.Locale.forLanguageTag(tag))
        assertEquals("en-US-JennyNeural", voice("en"))
        assertEquals("en-GB-SoniaNeural", voice("en-GB"))
        assertEquals("de-DE-KatjaNeural", voice("de-AT"))
        assertEquals("ja-JP-NanamiNeural", voice("ja"))
        assertEquals("zh-CN-XiaoxiaoNeural", voice("zh-CN"))
        assertEquals("zh-TW-HsiaoChenNeural", voice("zh-TW"))
        assertEquals("zh-TW-HsiaoChenNeural", voice("zh-Hant"))
        assertEquals("zh-HK-HiuMaanNeural", voice("zh-HK"))
        assertEquals("pt-BR-FranciscaNeural", voice("pt-BR"))
        assertEquals("id-ID-GadisNeural", voice("id"))
        assertEquals("id-ID-GadisNeural", azureDefaultVoice(java.util.Locale("in")))
        assertEquals("fil-PH-BlessicaNeural", voice("fil"))
        // A language without a voice here, and no language at all, speak English.
        assertEquals("en-US-JennyNeural", voice("eu"))
        assertEquals("en-US-JennyNeural", azureDefaultVoice(java.util.Locale.ROOT))
        // Every language the app ships has its own voice.
        for (tag in listOf("ar", "de", "es", "fil", "fr", "hi", "id", "it", "ja", "ko", "ms", "nl", "pl", "pt-BR", "ro", "ru",
            "th", "tr", "uk", "vi", "zh-CN", "zh-TW")) {
            assertTrue(tag, voice(tag).startsWith(tag.substringBefore('-') + "-"))
        }
    }

    @Test fun mimoDefaultsNameItsRecognitionAndSpeechModels() = withServer(
        MockResponse().setBody("""{"choices":[{"message":{"content":"ok"}}]}"""),
    ) { server ->
        val provider = MimoVoiceProvider("m", server.url("/").toString(), "made-up-key")
        assertEquals("mimo-v2.5-asr", provider.defaultVoiceInputModel())
        assertEquals("mimo-v2.5-tts", provider.defaultVoiceOutputModel())
        assertEquals("mimo_default", provider.defaultVoiceOutputVoice())
        assertTrue(provider.supportsVoiceInput)
        runBlocking { provider.transcribe(VoiceInputRequest(byteArrayOf(), language = "en-US")) }
        val body = JSONObject(server.takeRequest().body.readUtf8())
        assertEquals("mimo-v2.5-asr", body.getString("model"))
        assertEquals("en", body.getJSONObject("asr_options").getString("language"))
    }

    @Test fun miniMaxSpeechDefaultsAppearInItsRequest() = withServer(MockResponse().setBody("{}")) { server ->
        val provider = MiniMaxVoiceProvider("mm", server.url("/").toString(), "made-up-key")
        assertEquals("/v1/t2a_v2", provider.voiceOutputEndpointPath())
        assertEquals("speech-2.8-hd", provider.defaultVoiceOutputModel())
        assertEquals("female-shaonv", provider.defaultVoiceOutputVoice())
        val recorded = sent(provider, provider.buildVoiceOutputRequest(VoiceOutputRequest("hello")), server)
        assertEquals("/v1/t2a_v2", recorded.path)
        val body = JSONObject(recorded.body.readUtf8())
        assertEquals("speech-2.8-hd", body.getString("model"))
        assertEquals("female-shaonv", body.getJSONObject("voice_setting").getString("voice_id"))
    }

    @Test fun doubaoDefaultsAppearInItsRequest() {
        val provider = DoubaoVoiceProvider("d", "made-up-key")
        assertEquals("/api/v3/tts/unidirectional", provider.voiceOutputEndpointPath())
        assertEquals("bigmodel", provider.defaultVoiceInputModel())
        assertEquals("zh_female_cancan_uranus_bigtts", provider.defaultVoiceOutputModel())
        assertEquals("zh_female_cancan_uranus_bigtts", provider.defaultVoiceOutputVoice())
        val request = provider.buildVoiceOutputRequest(VoiceOutputRequest("hello"))
        assertEquals("/api/v3/tts/unidirectional", request.url.encodedPath)
        assertEquals("made-up-key", request.header("X-Api-Key"))
        assertTrue(bodyOf(request), bodyOf(request).contains("zh_female_cancan_uranus_bigtts"))
    }

    @Test fun alibabaDefaultsAppearInTheOpenAIShapedRequests() = withServer(MockResponse().setBody("{}"), MockResponse().setBody("{\"text\":\"t\"}")) { server ->
        val provider = AlibabaVoiceProvider("al", server.url("/").toString(), "made-up-key")
        assertEquals("paraformer-realtime-v2", provider.defaultVoiceInputModel())
        assertEquals("cosyvoice-v2", provider.defaultVoiceOutputModel())
        assertEquals("longxiaochun", provider.defaultVoiceOutputVoice())
        val speech = sent(provider, provider.buildVoiceOutputRequest(VoiceOutputRequest("hello")), server)
        assertEquals("/v1/audio/speech", speech.path)
        val body = JSONObject(speech.body.readUtf8())
        assertEquals("cosyvoice-v2", body.getString("model")); assertEquals("longxiaochun", body.getString("voice"))
        val recognition = sent(provider, provider.buildVoiceInputRequest(VoiceInputRequest(byteArrayOf(1))), server)
        assertEquals("/v1/audio/transcriptions", recognition.path)
        assertTrue(recognition.body.readUtf8().contains("paraformer-realtime-v2"))
    }

    @Test fun xaiDefaultsAppearInItsRequests() = withServer(MockResponse().setBody("{}"), MockResponse().setBody("{\"text\":\"t\"}")) { server ->
        val provider = XAIVoiceProvider("x", server.url("/").toString(), "made-up-key")
        assertEquals("/v1/stt", provider.voiceInputEndpointPath())
        assertEquals("grok-stt", provider.defaultVoiceInputModel())
        assertEquals("grok-tts-1", provider.defaultVoiceOutputModel())
        assertEquals("eve", provider.defaultVoiceOutputVoice())
        val speech = sent(provider, provider.buildVoiceOutputRequest(VoiceOutputRequest("hello")), server)
        val body = JSONObject(speech.body.readUtf8())
        assertEquals("grok-tts-1", body.getString("model")); assertEquals("eve", body.getString("voice"))
        val recognition = sent(provider, provider.buildVoiceInputRequest(VoiceInputRequest(byteArrayOf(1))), server)
        assertEquals("/v1/stt", recognition.path)
        assertTrue(recognition.body.readUtf8().contains("grok-stt"))
        assertEquals("Bearer made-up-key", recognition.getHeader("Authorization"))
    }

    // --- Hole: OpenRouter chat audio refused for the key ---------------------------------------

    @Test fun openRouterChatAudioMapsARefusedKeyToAuthAndOtherFailuresToHttp() {
        for (code in listOf(401, 403)) withServer(MockResponse().setResponseCode(code).setBody("{\"error\":{\"message\":\"no\"}}")) { server ->
            val provider = OpenRouterVoiceProvider("or", server.url("/").toString(), "made-up-key")
            val failure = runCatching { runBlocking { provider.synthesize(VoiceOutputRequest("hello", model = "openai/gpt-4o-audio-preview")) } }.exceptionOrNull()
            assertTrue("$code gave $failure", failure is VoiceProviderException.Auth)
            assertEquals("Authentication failed, please check the API key", failure!!.message)
            val recorded = server.takeRequest()
            assertEquals("POST", recorded.method)
            assertEquals("/v1/chat/completions", recorded.path)
            assertEquals("Bearer made-up-key", recorded.getHeader("Authorization"))
            val body = JSONObject(recorded.body.readUtf8())
            assertEquals("openai/gpt-4o-audio-preview", body.getString("model"))
            assertEquals("alloy", body.getJSONObject("audio").getString("voice"))
            assertEquals("pcm16", body.getJSONObject("audio").getString("format"))
            assertTrue(body.getBoolean("stream"))
        }
        withServer(MockResponse().setResponseCode(500).setBody("{\"error\":{\"message\":\"made-up outage\"}}")) { server ->
            val provider = OpenRouterVoiceProvider("or", server.url("/").toString(), "made-up-key")
            val failure = runCatching { runBlocking { provider.synthesize(VoiceOutputRequest("hello", model = "openai/gpt-4o-audio-preview")) } }.exceptionOrNull()
            assertTrue(failure is VoiceProviderException.Http)
            assertEquals(500, (failure as VoiceProviderException.Http).code)
        }
    }

    // --- Holes: correction budgets, distance, scores and errors ----------------------------------

    @Test fun correctionBudgetsHaveTheseValues() {
        assertEquals(5000, CorrectionContextBudget.MESSAGE_CONTEXT_TOTAL)
        assertEquals(200, CorrectionContextBudget.RARE_DIGEST)
        assertEquals(4800, CorrectionContextBudget.MESSAGE_EXCERPTS)
        assertEquals(600, CorrectionContextBudget.PER_MESSAGE_EXCERPT)
        assertEquals(500, CorrectionContextBudget.GROUNDING_EXCERPT)
        assertEquals(800, CorrectionContextBudget.CONFUSION_BLOCK)
        assertEquals(400, CorrectionContextBudget.VOCAB_BLOCK)
        assertEquals(12, CorrectionContextBudget.MAX_MESSAGES_SCANNED)
        assertEquals(2000, CorrectionContextBudget.PER_MESSAGE_SCAN_CAP)
    }

    @Test fun editDistanceCountsSingleCharacterEdits() {
        val cases = listOf(
            Triple("", "", 0), Triple("a", "", 1), Triple("", "abc", 3), Triple("abc", "abc", 0),
            Triple("kitten", "sitting", 3), Triple("flaw", "lawn", 2), Triple("abc", "acb", 2),
            Triple("zhangsan", "zhangshan", 1), Triple("你好世界", "你们世界", 1), Triple("intention", "execution", 5),
            Triple("😀", "", 2), Triple("a😀", "a😁", 1),
        )
        for ((a, b, distance) in cases) {
            assertEquals("$a/$b", distance, PinyinNormalizer.levenshtein(a, b))
            assertEquals("$b/$a", distance, PinyinNormalizer.levenshtein(b, a))
        }
        assertEquals(1.0, PinyinNormalizer.similarity("", ""), 0.0)
        assertEquals(1.0 - 3.0 / 7, PinyinNormalizer.similarity("kitten", "sitting"), 1e-9)
    }

    @Test fun phoneticKeysAreEmptyForBlankTextAndOffDevice() {
        assertEquals("", PinyinNormalizer.normalize(""))
        assertEquals("", PinyinNormalizer.normalize("  \n\t "))
        // The JVM reports API level 0, below the transliterator's minimum, so text gives no key here.
        assertEquals("", PinyinNormalizer.normalize("你好"))
        assertEquals("zh", PinyinNormalizer.locale)
    }

    @Test fun aVocabularyScoreIsTheSumOfItsPartsReadLive() {
        val breakdown = VocabularyFilter.ScoreBreakdown(backgroundRank = 1, posTag = 2, hasLatinOrDigit = 4, lengthOk = 8)
        assertEquals(15, breakdown.total)
        breakdown.posTag = -2
        assertEquals(11, breakdown.total)
        assertEquals(0, VocabularyFilter.ScoreBreakdown().total)
    }

    private class Throwing(private val error: Exception) : CorrectionStrategy {
        override val strategyIdentifier = "made-up"
        override suspend fun correct(transcript: String, candidates: List<CorrectionCandidate>, context: ConversationContext, locale: String): CorrectionOutcome = throw error
    }

    @Test fun correctionErrorsAreNamedSingletonsWhoseNameReachesTheRejection() = runBlocking {
        assertSame(CorrectionError.NoModelAvailable, CorrectionError.NoModelAvailable)
        assertEquals("no correction model configured", CorrectionError.NoModelAvailable.message)
        assertEquals("model returned nothing usable", CorrectionError.EmptyResponse.message)
        for ((error, name) in listOf(CorrectionError.NoModelAvailable to "NoModelAvailable", CorrectionError.EmptyResponse to "EmptyResponse")) {
            assertTrue(error is Exception)
            val engine = VoiceCorrectionEngine(emptyList(), Throwing(error), null, { listOf(it) }, { false })
            val result = engine.correct("made-up words")
            assertFalse(result.hasChange)
            assertEquals("llm_error:$name", result.rejectedReason)
        }
    }

    // --- Second pass: holes on names and contents the audit judged authored ---------------------

    @Test fun xaiSignInUsesTheRegisteredClientValues() {
        val manager = com.usesenko.app.auth.XAIOAuthManager(context(), "inst-x")
        assertEquals("https://auth.x.ai/oauth/authorize", manager.authURL)
        assertEquals("https://auth.x.ai/oauth/token", manager.tokenURL)
        assertEquals("b1a00492-073a-47ea-816f-4c329264a828", manager.clientId)
        assertNull(manager.clientSecret)
        assertEquals(56121, manager.callbackPort)
        assertEquals("/callback", manager.redirectPath)
        assertEquals("http://127.0.0.1:56121/callback", manager.redirectUri)
        assertEquals("openid profile email offline_access grok-cli:access api:access", manager.scopes)
    }

    @Test fun catalogueEffortNamesBecomeTheLevelsOfTheSameName() {
        val model = com.usesenko.app.data.model.LLMModel("m", "M", "p",
            reasoningEffortValues = listOf("MAX", "low", "bogus", "High", "xhigh", "medium", "low", "minimal", "none", "off", "ultra"))
        assertEquals(listOf(ThinkingLevel.LOW, ThinkingLevel.MEDIUM, ThinkingLevel.HIGH, ThinkingLevel.XHIGH, ThinkingLevel.MAX), model.selectableThinkingLevels)
        assertEquals(emptyList<ThinkingLevel>(), com.usesenko.app.data.model.LLMModel("m", "M", "p").selectableThinkingLevels)
    }

    private fun entry(id: String, window: Int) = ModelsDevApi.ModelDevEntry(id = id, name = null, family = null, contextWindow = window, maxOutputTokens = null, reasoning = null,
        interleavedField = null, inputModalities = null, outputModalities = null, reasoningEffortValues = null, releaseDate = null, outputCost = null)
    private fun provider(id: String, vararg models: ModelsDevApi.ModelDevEntry) = ModelsDevApi.ProviderEntry(id, null, null, models.associateBy { it.id })

    @Test fun aTransportsModelsAreEnrichedFromItsOwnCatalogueProvidersFirst() {
        val registry = mapOf(
            "aaa-other" to provider("aaa-other", entry("m", 1)),
            "anthropic" to provider("anthropic", entry("m", 2)),
            "google-vertex" to provider("google-vertex", entry("m", 3)),
            "openai" to provider("openai", entry("m", 4)),
            "openrouter" to provider("openrouter", entry("m", 5)),
        )
        val catalog = ModelCatalog(registry)
        fun window(provider: String) = catalog.enrich(com.usesenko.app.data.model.LLMModel("m", "M", provider)).contextWindow
        assertEquals(2, window("Anthropic"))
        assertEquals("google-vertex is read when google has no entry", 3, window("Google"))
        assertEquals(4, window("OpenAI"))
        assertEquals(5, window("OpenRouter"))
        assertEquals("no own keys: the sorted fallback", 1, window("xAI"))
        val both = ModelCatalog(registry + ("google" to provider("google", entry("m", 6))))
        assertEquals("google before google-vertex", 6, both.enrich(com.usesenko.app.data.model.LLMModel("m", "M", "Google")).contextWindow)
    }

    @Test fun transportsDefaultToTheseModels() {
        assertEquals(com.usesenko.app.data.model.LLMModel.claudeHaiku45, com.usesenko.app.provider.anthropic.AnthropicProvider("made-up").model)
        assertEquals(com.usesenko.app.data.model.LLMModel.gemini25Flash, com.usesenko.app.provider.gemini.GeminiProvider("made-up").model)
        assertEquals(com.usesenko.app.data.model.LLMModel.gpt4oMini, com.usesenko.app.provider.openai.OpenAIProvider(apiKey = "made-up").model)
        assertEquals(com.usesenko.app.data.model.LLMModel.codexMini, com.usesenko.app.provider.openai.OpenAIProvider(oauthTokenProvider = { "t" }).model)
        assertEquals("Anthropic", com.usesenko.app.provider.anthropic.AnthropicProvider("made-up").name)
        assertEquals("Google", com.usesenko.app.provider.gemini.GeminiProvider("made-up").name)
        assertEquals("OpenAI", com.usesenko.app.provider.openai.OpenAIProvider(apiKey = "made-up").name)
    }

    @Test fun anLcsDiffGroupsEditsBetweenUnchangedRunsAndPrefersRemovalOnTies() {
        val d = com.usesenko.app.speech.correction.LcsDiff
        fun l(vararg s: String) = s.toList()
        assertEquals(emptyList<Any>(), d.diff(emptyList(), emptyList()))
        assertEquals(listOf(com.usesenko.app.speech.correction.LcsDiff.Op.Equal(l("a", "b", "c"))), d.diff(l("a", "b", "c"), l("a", "b", "c")))
        assertEquals(listOf(com.usesenko.app.speech.correction.LcsDiff.Op.Replace(l("x"), l("y"))), d.diff(l("x"), l("y")))
        assertEquals(listOf(com.usesenko.app.speech.correction.LcsDiff.Op.Delete(l("a")), com.usesenko.app.speech.correction.LcsDiff.Op.Equal(l("b")),
            com.usesenko.app.speech.correction.LcsDiff.Op.Insert(l("a"))), d.diff(l("a", "b"), l("b", "a")))
        assertEquals(listOf(com.usesenko.app.speech.correction.LcsDiff.Op.Equal(l("a")), com.usesenko.app.speech.correction.LcsDiff.Op.Replace(l("x"), l("y")),
            com.usesenko.app.speech.correction.LcsDiff.Op.Equal(l("b"))), d.diff(l("a", "x", "b"), l("a", "y", "b")))
        assertEquals(listOf(com.usesenko.app.speech.correction.LcsDiff.Op.Replace(l("p", "q"), l("r")), com.usesenko.app.speech.correction.LcsDiff.Op.Equal(l("z"))),
            d.diff(l("p", "q", "z"), l("r", "z")))
    }

    // --- Review follow-ups: gaps the first pass left open --------------------------------------

    @Test fun editDistanceOfLongStringsUsesBoundedMemory() {
        // A full table for these would hold 400 million cells.
        val a = "a".repeat(20_000)
        val b = "b".repeat(20_000)
        assertEquals(20_000, PinyinNormalizer.levenshtein(a, b))
    }

    @Test fun anLcsDiffAgainstAnEmptySideIsOneInsertOrOneDelete() {
        val d = com.usesenko.app.speech.correction.LcsDiff
        assertEquals(listOf(com.usesenko.app.speech.correction.LcsDiff.Op.Insert(listOf("a"))), d.diff(emptyList(), listOf("a")))
        assertEquals(listOf(com.usesenko.app.speech.correction.LcsDiff.Op.Delete(listOf("a"))), d.diff(listOf("a"), emptyList()))
        assertEquals(listOf(com.usesenko.app.speech.correction.LcsDiff.Op.Equal(listOf("a")), com.usesenko.app.speech.correction.LcsDiff.Op.Delete(listOf("b", "c"))),
            d.diff(listOf("a", "b", "c"), listOf("a")))
    }

    @Test fun aFunctionCallWithANumericItemIdIsAnnouncedWithThatNumbersText() = runBlocking {
        val events = mutableListOf<ResponsesStreamDecoder.Event>()
        val decoder = ResponsesStreamDecoder { events += it }
        decoder.accept(JSONObject().put("type", "response.output_item.added")
            .put("item", JSONObject().put("type", "function_call").put("id", 42).put("call_id", "call-1").put("name", "lookup")), false)
        val starts = events.filterIsInstance<ResponsesStreamDecoder.Event.Chunk>().map { it.value }
        assertEquals(listOf(com.usesenko.app.data.model.LLMStreamChunk.ToolUseStart("call-1|42", "lookup")), starts)
    }

    /**
     * The route seam (`hostRootURL`) shows the host of the default base; the base's own path has no
     * accessor, so the private base value is read by reflection. No request is sent.
     */
    @Test fun theSignInConstructorDefaultsToTheVendorsV1Address() {
        val provider = com.usesenko.app.provider.openai.OpenAIProvider(oauthTokenProvider = { "made-up-token" })
        assertEquals("https://api.openai.com/models", provider.hostRootURL("/models"))
        val base = com.usesenko.app.provider.openai.OpenAIProvider::class.java.getDeclaredField("basePath")
            .apply { isAccessible = true }.get(provider)
        assertEquals("https://api.openai.com/v1", base)
    }
}
