package com.usesenko.app.provider.openai

import android.util.Base64
import com.usesenko.app.data.FastModePrefs
import com.usesenko.app.data.model.*
import com.usesenko.app.logging.AppLogger
import com.usesenko.app.managed.SenkoApiClient
import com.usesenko.app.managed.asProviderError
import com.usesenko.app.provider.*
import com.usesenko.app.provider.thinking.*
import kotlinx.coroutines.*
import kotlinx.coroutines.flow.*
import okhttp3.*
import org.json.JSONArray
import org.json.JSONObject
import java.io.IOException
import java.util.concurrent.TimeUnit

class OpenAIProvider private constructor(
    private val apiKey: String?,
    private val oauthTokenProvider: (suspend () -> String)?,
    override var model: LLMModel,
    private val basePath: String = "https://api.openai.com/v1",
    private val extraHeaders: Map<String, String> = emptyMap(),
    var codexAccountId: String? = null,
    private val useResponsesAPI: Boolean = false,
    private val forceChatCompletions: Boolean = false,
    private val customUserAgent: String? = null,
    private val isAzure: Boolean = false,
    private val azureBase: String? = null,
    private val managedAccount: Boolean = false,
) : LLMProvider {
    constructor(apiKey: String, model: LLMModel = LLMModel.gpt4oMini,
        basePath: String = "https://api.openai.com/v1", extraHeaders: Map<String, String> = emptyMap(),
        useResponsesAPI: Boolean = false, customUserAgent: String? = null,
        isAzure: Boolean = false, azureBase: String? = null) :
        this(apiKey, null, model, basePath, extraHeaders, useResponsesAPI = useResponsesAPI,
            customUserAgent = customUserAgent, isAzure = isAzure, azureBase = azureBase)
    constructor(oauthTokenProvider: suspend () -> String, model: LLMModel = LLMModel.codexMini,
        codexAccountId: String? = null) : this(null, oauthTokenProvider, model, codexAccountId = codexAccountId)
    companion object {
        fun oauthOpenAICompat(oauthTokenProvider: suspend () -> String, model: LLMModel,
            basePath: String, managedAccount: Boolean = false): OpenAIProvider =
            OpenAIProvider(null, oauthTokenProvider, model, basePath, forceChatCompletions = true, managedAccount = managedAccount)
    }
    override val name = "OpenAI"
    override val streamTextIsMonolithic = true
    var thinkingRuleInstanceId: String? = null
    var supportsPriorityProcessing = false
    var imageExtraBody: Map<String, Any?> = emptyMap()
    var imageExtraHeaders: Map<String, String> = emptyMap()
    var imagePathOverride: String? = null
    var chatExtraBody: Map<String, Any?> = emptyMap()
    var chatExtraHeaders: Map<String, String> = emptyMap()
    var absoluteEndpointOverride: String? = null
    private val codex get() = oauthTokenProvider != null && !forceChatCompletions
    private val responses get() = useResponsesAPI || codex
    // A Codex sign-in cannot call the Images API; gpt-image-2 goes through the Codex image tool instead.
    private val codexImage get() = codex && model.id == "gpt-image-2"
    private val routes get() = OpenAIEndpoints(basePath, isAzure, azureBase)
    private val http get() = OpenAIHttpRequests(isAzure, extraHeaders, customUserAgent)
    private suspend fun token() = oauthTokenProvider?.invoke() ?: apiKey.orEmpty()
    fun hostRootURL(path: String): String? = routes.hostRoot(path)

    private val client = OkHttpClient.Builder().followRedirects(!managedAccount).followSslRedirects(!managedAccount).connectTimeout(30, TimeUnit.SECONDS)
        .readTimeout(600, TimeUnit.SECONDS).writeTimeout(30, TimeUnit.SECONDS)
        .connectionPool(com.usesenko.app.network.NetworkMonitor.sharedLLMConnectionPool)
        .eventListenerFactory { call -> object : EventListener() {
            private val started = System.nanoTime()
            private val session get() = call.request().tag(OpenAIStreamCall::class.java)
            private fun trace(message: String) = AppLogger.info("OkHttpNetTrace",
                "[call#${System.identityHashCode(call).toString(16)}] +${(System.nanoTime() - started) / 1_000_000}ms $message")
            override fun callStart(call: Call) { trace("callStart url=${com.usesenko.app.util.SecretRedaction.address(call.request().url.toString())}") }
            override fun callEnd(call: Call) { trace("callEnd") }
            override fun canceled(call: Call) { trace("canceled") }
            override fun callFailed(call: Call, ioe: IOException) { AppLogger.warning("OkHttpNetTrace", "[call#${System.identityHashCode(call).toString(16)}] +${(System.nanoTime() - started) / 1_000_000}ms callFailed err=${ioe.javaClass.simpleName}:${ioe.message}") }
            override fun requestBodyEnd(call: Call, byteCount: Long) { session?.uploadFinished() }
            override fun connectionAcquired(call: Call, connection: Connection) { session?.connected(connection) }
            override fun connectionReleased(call: Call, connection: Connection) { session?.released(connection) }
        } }
        .addNetworkInterceptor(com.usesenko.app.network.CredentialRedirects.Guard).build()
    // An image the server links to carries no credential and may sit behind a CDN redirect.
    private val downloads by lazy { client.newBuilder().apply { networkInterceptors().remove(com.usesenko.app.network.CredentialRedirects.Guard) }.build() }

    private fun imageURL(data: ByteArray, mime: String): String {
        val compressed = ImageBudget.compressUnderBudget(data)
        val type = if (compressed !== data) "image/jpeg" else mime
        return "data:$type;base64,${Base64.encodeToString(compressed, Base64.NO_WRAP)}"
    }
    private fun encoder(): OpenAIRequestEncoder {
        val base = basePath.lowercase()
        val openRouter = base.contains("openrouter.ai")
        val mistral = base.contains("mistral.ai")
        val off = when {
            isAzure -> null
            base.contains("api.openai.com") -> "none"
            base.contains("ark.") -> "minimal"
            else -> null
        }
        val policy = OpenAIRequestPolicy(model, when {
            managedAccount -> OpenAIRequestPolicy.Auth.MANAGED
            codex -> OpenAIRequestPolicy.Auth.CODEX
            oauthTokenProvider != null -> OpenAIRequestPolicy.Auth.OAUTH_COMPAT
            else -> OpenAIRequestPolicy.Auth.API_KEY
        }, openRouter, mistral, FastModePrefs.isEnabled(), supportsPriorityProcessing, off, chatExtraBody)
        return OpenAIRequestEncoder(policy,
            ::imageURL,
            { data, mime, placeholder -> if (!model.hasImageInput) JSONObject().put("type", "input_text").put("text", placeholder ?: "[Image attached but this model does not support vision input]")
                else JSONObject().put("type", "input_image")
                .put("image_url", imageURL(data, mime)) },
            { body, level, maxTokens ->
                val context = ThinkingResolveContext(model.id, thinkingRuleInstanceId, model.supportsReasoning,
                    model.reasoningEffortValues, model.declaresNoEffortTiers == true, level, maxTokens, openRouter,
                    isAzure || listOf("ark.", "venice.ai").any(base::contains), mistral, base.contains("dashscope"), base.contains("api.x.ai"), off)
                val trace = ThinkingRuleResolver.apply(body, context)
                AppLogger.info("Thinking", "[resolve] model=${model.id} level=$level ${trace.logLine}")
            }, { count -> AppLogger.warning("OpenAIProvider", "[dedupe-tool-call-id] renamed $count duplicate tool_call_id(s) across messages — likely DB-loaded history or cross-provider switch") })
    }
    internal fun clampEffort(effort: String, values: List<String>?): String = ThinkingRuleResolver.clampEffort(effort, values)
    internal fun buildRequestBody(messages: List<LLMMessage>, systemPrompt: String?, maxTokens: Int,
        stream: Boolean, temperature: Double?, imageParts: List<LLMMessage.ImagePart>,
        tools: List<AgentToolDefinition> = emptyList(), thinkingLevel: ThinkingLevel = ThinkingLevel.OFF): JSONObject =
        encoder().chat(OpenAIRequestInput(messages, systemPrompt, maxTokens, stream, imageParts, tools, thinkingLevel), temperature)
    internal fun buildResponsesAPIBody(messages: List<LLMMessage>, systemPrompt: String?, maxTokens: Int,
        stream: Boolean, imageParts: List<LLMMessage.ImagePart> = emptyList(), tools: List<AgentToolDefinition> = emptyList(),
        thinkingLevel: ThinkingLevel = ThinkingLevel.OFF): JSONObject =
        encoder().responses(OpenAIRequestInput(messages, systemPrompt, maxTokens, stream, imageParts, tools, thinkingLevel))
    internal suspend fun buildRequest(bodyStr: String): Request = buildRequest(OpenAIHttpRequests.jsonBody(bodyStr))
    private suspend fun buildRequest(body: okhttp3.RequestBody): Request {
        val credential = token()
        return if (codex) http.codex(body, credential, "0.144.1", codexAccountId)
        else http.post(routes.modeled(if (responses) "/responses" else "/chat/completions", model.id, absoluteEndpointOverride),
            body, credential, chatExtraHeaders, true)
    }

    private suspend fun handleCodexImageStream(reader: java.io.BufferedReader, emit: (LLMStreamChunk) -> Unit) {
        CodexImageStreamDecoder({ Base64.decode(it, Base64.DEFAULT) }, OpenAIImageResultDecoder::detectMime, emit).consume(reader)
    }
    private fun info(message: String) = AppLogger.info("OpenAIProvider", message)
    private fun warn(message: String) = AppLogger.warning("OpenAIProvider", message)
    private fun failure(status: Int, raw: String, contentType: String? = null): LLMError {
        if (managedAccount) {
            // Senko access reports its own codes; surface the allowance notice and a safe message.
            val code = runCatching { JSONObject(raw).getJSONObject("error").getString("code") }.getOrDefault("request_failed")
            com.usesenko.app.managed.SenkoAllowanceNotice.report(status, code)
            val safe = code.takeIf { it.matches(Regex("[a-z_]{1,64}")) } ?: "request_failed"
            AppLogger.warning("SenkoManaged", "response status=$status code=$safe")
            return com.usesenko.app.managed.SenkoApiException(status, safe).asProviderError()
        }
        if (status == 401 || status == 403) return LLMError.InvalidApiKey()
        if (status == 429) return LLMError.RateLimited()
        // Shown and logged: the status and the server's own error message (masked), never the answer as it came.
        val answer = FailureText.bounded(raw)
        // An error event inside a stream has no HTTP status of its own (its `code` may be a word).
        val message = if (status > 0) FailureText.shown(status, answer, FailureText.Shape.OPENAI_COMPATIBLE, contentType)
            else FailureText.message(answer, FailureText.Shape.OPENAI_COMPATIBLE)?.let { "stream error: $it" } ?: "stream error"
        // A 503 that names a missing model or route is permanent, so the group fallback can take over.
        val permanent = status == 503 && (answer.contains("no_available_providers") || answer.contains("model_not_found"))
        return if (status in setOf(500, 502, 503, 504, 529) && !permanent) LLMError.TransientError(message) else LLMError.ProviderError(message, answer)
    }
    private fun mapError(error: Throwable): LLMError = when (error) {
        is LLMError -> error
        is com.usesenko.app.managed.SenkoApiException -> error.asProviderError()
        is com.usesenko.app.network.CredentialRedirects.Refused -> LLMError.RedirectRefused(error.host, error.message.orEmpty())
        is IOException -> LLMError.NetworkError(error)
        else -> LLMError.Unknown(error)
    }
    private fun buildCodexImageBody(messages: List<LLMMessage>): JSONObject {
        val last = messages.lastOrNull { it.role == LLMMessage.Role.USER }
        val prompt = last?.let { message -> message.content.takeIf { it.isNotBlank() }
            ?: message.contentParts.filterIsInstance<AgentContentPart.Text>().joinToString(" ") { it.text }.trim() }.orEmpty()
        return JSONObject().put("model", "gpt-5.5")
            .put("instructions", "You are a helpful assistant. Use tools when available.")
            .put("input", JSONArray().put(JSONObject().put("role", "user").put("content", "Use the image generation tool to create: $prompt")))
            .put("store", false)
            .put("tools", JSONArray().put(JSONObject().put("type", "image_generation")))
            .put("reasoning", JSONObject().put("effort", "low"))
            .put("include", JSONArray())
            .put("tool_choice", "auto")
            .put("parallel_tool_calls", true)
            .put("stream", true)
    }
    override fun streamMessageClamped(messages: List<LLMMessage>, systemPrompt: String?, maxTokens: Int,
        temperature: Double?, imageParts: List<LLMMessage.ImagePart>, tools: List<AgentToolDefinition>,
        thinkingLevel: ThinkingLevel): Flow<LLMStreamChunk> = openAIStreamFlow<LLMStreamChunk> { session ->
        val body = if (codexImage) buildCodexImageBody(messages)
            else if (responses) buildResponsesAPIBody(messages, systemPrompt, maxTokens, true, imageParts, tools, thinkingLevel)
            else buildRequestBody(messages, systemPrompt, maxTokens, true, temperature, imageParts, tools, thinkingLevel)
        val serialized = OpenAIHttpRequests.jsonBody(body)
        if (managedAccount && com.usesenko.app.BuildConfig.DEBUG) AppLogger.info("SenkoManaged",
            "request bytes=${serialized.contentLength()} fields=${body.keys().asSequence().toList()} max_completion_tokens=${body.optInt("max_completion_tokens")} max_tokens=${body.optInt("max_tokens")}")
        val request = buildRequest(serialized)
        info("[T321] → REQ url=${com.usesenko.app.util.SecretRedaction.address(request.url.toString())} model=${model.id} stream=true headerKeys=${request.headers.names()} authPresent=${request.header("Authorization") != null || request.header("api-key") != null} messages=${(body.optJSONArray("messages") ?: body.optJSONArray("input"))?.length() ?: 0} tools=${body.optJSONArray("tools")?.length() ?: 0} temp=${body.opt("temperature")} maxTokens=${body.optInt("max_completion_tokens", body.optInt("max_tokens", -1))} hasSystem=${systemPrompt != null} useResponsesAPI=$responses bodyLen=${serialized.contentLength()}")
        val response = com.usesenko.app.network.CredentialRedirects.mapped { session.execute(client, request) }
        info("[T321] ← RSP status=${response.code} content-type=${response.header("content-type").orEmpty()} x-request-id=${response.header("x-request-id").orEmpty()} headerKeys=${response.headers.names()} openAiHeaders=${response.headers.names().filter { it.startsWith("openai", true) }}")
        if (!response.isSuccessful) {
            val raw = FailureText.read(response)
            AppLogger.error("OpenAIProvider", "[T321] ← HTTP ${response.code} error bodyLen=${raw.length}")
            throw failure(response.code, raw, response.header("Content-Type"))
        }
        if (codexImage) {
            // The image arrives as one base64 item, not as a text or tool stream.
            try { response.body?.charStream()?.buffered()?.let { reader -> handleCodexImageStream(reader) { trySend(it) } } }
            catch (error: CancellationException) { throw error }
            catch (error: Exception) { throw CancellationException("Image stream error", mapError(error)) }
            return@openAIStreamFlow
        }
        val decoder = OpenAIStreamEvents(if (responses) OpenAIStreamEvents.Format.RESPONSES else OpenAIStreamEvents.Format.CHAT,
            { model.id }, ::failure, { send(it) }, { level, message -> when (level) {
                OpenAIStreamEvents.Level.DEBUG -> AppLogger.debug("OpenAIProvider", message)
                OpenAIStreamEvents.Level.INFO -> info(message)
                OpenAIStreamEvents.Level.WARNING -> warn(message)
                OpenAIStreamEvents.Level.ERROR -> AppLogger.error("OpenAIProvider", message)
                OpenAIStreamEvents.Level.TOOL -> AppLogger.debug("ToolChain[Provider]", message)
            } })
        try { response.body?.charStream()?.buffered()?.let { reader -> decoder.read { reader.readLine() } } }
        catch (error: CancellationException) { throw error }
        // Wrap the mapped error so a dropped stream is still seen as a retryable network failure.
        catch (error: Exception) { throw CancellationException("Stream error", mapError(error)) }
    }.failOnSilentEmptyCompletion(name)

    override suspend fun sendMessageClamped(messages: List<LLMMessage>, systemPrompt: String?, maxTokens: Int,
        temperature: Double?, imageParts: List<LLMMessage.ImagePart>, tools: List<AgentToolDefinition>,
        thinkingLevel: ThinkingLevel): LLMResponse {
        val text = StringBuilder()
        var stop: String? = null
        var usage: LLMUsage? = null
        val media = mutableListOf<LLMMediaAttachment>()
        // The one-shot API also applies the streaming entry point's model ceiling.
        streamMessage(messages, systemPrompt, maxTokens, temperature, imageParts, tools, thinkingLevel).collect { chunk ->
            when (chunk) {
                is LLMStreamChunk.Text -> text.append(chunk.text)
                is LLMStreamChunk.Finished -> stop = chunk.stopReason
                is LLMStreamChunk.Usage -> usage = chunk.usage
                is LLMStreamChunk.MediaAttachment -> media += chunk.attachment
                else -> Unit
            }
        }
        return LLMResponse(text.toString(), stop, usage, media)
    }
    class RawPassthroughResult(val data: ByteArray, val status: Int, val contentType: String?, val url: String)
    suspend fun rawPassthroughRequest(endpoint: String?, method: String, headers: Map<String, String>, bodyObject: JSONObject?): RawPassthroughResult = withContext(Dispatchers.IO) {
        check(!managedAccount) { "Custom endpoints are unavailable for Senko access." }
        val url = routes.passthrough(endpoint, absoluteEndpointOverride)
        val verb = method.uppercase()
        val body = if (verb == "GET") null else bodyObject?.let { OpenAIHttpRequests.jsonBody(it.toString()) }
        val request = http.finish(Request.Builder().url(url).method(verb, body), token(), headers, true, false)
        info("[ModelUseRoute] route=raw-passthrough method=$verb url=${com.usesenko.app.util.SecretRedaction.address(url.toString())} bodyKeys=${bodyObject?.keys()?.asSequence()?.toList() ?: emptyList<String>()} headerOverrides=${headers.keys.sorted()}")
        com.usesenko.app.network.CredentialRedirects.mapped { client.newCall(request).execute() }.use { RawPassthroughResult(it.body?.bytes() ?: byteArrayOf(), it.code, it.header("Content-Type"), it.request.url.toString()) }
    }
    suspend fun generateImage(prompt: String, n: Int = 1, size: String? = null, quality: String? = null): LLMResponse =
        image(OpenAIImageRequest(prompt, n, size, quality), null)
    suspend fun editImage(prompt: String, images: List<LLMMessage.ImagePart>, n: Int = 1, size: String? = null, quality: String? = null): LLMResponse =
        image(OpenAIImageRequest(prompt, n, size, quality), images)
    private suspend fun image(input: OpenAIImageRequest, images: List<LLMMessage.ImagePart>?): LLMResponse = withContext(Dispatchers.IO) {
        val endpoint = if (images == null) "images/generations" else "images/edits"
        if (images?.isEmpty() == true) {
            if (managedAccount) throw IllegalArgumentException("Attach a reference image to edit.")
            throw LLMError.ProviderError("images/edits requires at least one input image")
        }
        val result = if (managedAccount) {
            val body = if (images == null) input.managed() else input.managedEdit(images) { Base64.encodeToString(it, Base64.NO_WRAP) }
            JSONObject(SenkoApiClient.mediaRequest(endpoint, body).toString(Charsets.UTF_8))
        } else {
            val credential = token()
            val url = routes.modeled(imagePathOverride?.takeIf { it.isNotEmpty() } ?: "/$endpoint", model.id, absoluteEndpointOverride)
            OpenAIImageExchange(client, ::failure, ::info, ::warn).execute(endpoint, imageExtraBody.containsKey("response_format")) { defaultFormat ->
                val suffix = if (images == null) "" else " images=${images.size}"
                info("[ModelUseRoute] → $endpoint url=${com.usesenko.app.util.SecretRedaction.address(url.toString())} model=${model.id} n=${input.count} size=${input.size} quality=${input.quality}$suffix respFormat=${imageExtraBody["response_format"] ?: if (defaultFormat) "b64_json" else "<none>"}")
                val body = if (images == null) OpenAIHttpRequests.jsonBody(input.json(model.id, imageExtraBody, defaultFormat).toString())
                    else input.multipart(model.id, images, imageExtraBody, defaultFormat)
                http.post(url, body, credential, imageExtraHeaders, images == null)
            }
        }
        OpenAIImageResultDecoder.decode(result, { Base64.decode(it, Base64.DEFAULT) }, { url ->
            downloads.newCall(Request.Builder().url(url).get().build()).execute().use { response ->
                OpenAIImageResultDecoder.Download(response.body?.bytes(), response.header("Content-Type"))
            }
        }, ::warn)
    }
}
