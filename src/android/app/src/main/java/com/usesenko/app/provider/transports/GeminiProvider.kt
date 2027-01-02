package com.usesenko.app.provider.gemini

import android.util.Base64
import com.usesenko.app.data.model.*
import com.usesenko.app.logging.AppLogger
import com.usesenko.app.provider.FailureText
import com.usesenko.app.provider.ImageBudget
import com.usesenko.app.provider.LLMProvider
import com.usesenko.app.provider.applyUserAgentOverride
import com.usesenko.app.provider.failOnSilentEmptyCompletion
import com.usesenko.app.provider.gemini.GeminiRequests.geminiKey
import com.usesenko.app.provider.thinking.ThinkingRuleResolver
import kotlinx.coroutines.*
import kotlinx.coroutines.channels.awaitClose
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.callbackFlow
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.RequestBody.Companion.toRequestBody
import okhttp3.MediaType.Companion.toMediaType
import org.json.JSONArray
import org.json.JSONObject
import java.util.concurrent.TimeUnit

class GeminiProvider(
    private val apiKey: String,
    override var model: LLMModel = LLMModel.gemini25Flash,
    private val basePath: String = "https://generativelanguage.googleapis.com/v1beta",
) : LLMProvider {
    override val name = "Google"
    private val client = OkHttpClient.Builder().connectTimeout(30, TimeUnit.SECONDS)
        .readTimeout(600, TimeUnit.SECONDS).writeTimeout(30, TimeUnit.SECONDS)
        .connectionPool(com.usesenko.app.network.NetworkMonitor.sharedLLMConnectionPool)
        .addNetworkInterceptor(com.usesenko.app.network.CredentialRedirects.Guard).build()
    private val decoder = GeminiResultDecoder({ Base64.decode(it, Base64.DEFAULT) }) { AppLogger.debug("ModelUseImage", it) }

    private fun buildRequestBody(messages: List<LLMMessage>, systemPrompt: String?, maxTokens: Int,
        temperature: Double?, imageParts: List<LLMMessage.ImagePart>, tools: List<AgentToolDefinition>,
        thinkingLevel: ThinkingLevel): JSONObject {
        val history = GeminiHistoryEncoder(ImageBudget::compressUnderBudget) { java.util.Base64.getEncoder().encodeToString(it) }
            .encode(messages, imageParts, model.id.contains("gemini-3", ignoreCase = true))
        val config = JSONObject().put("maxOutputTokens", maxTokens)
        temperature?.let { config.put("temperature", it) }
        val thinking = ThinkingRuleResolver.geminiThinkingConfig(model.id, thinkingLevel)
        if (thinking != null) config.put("thinkingConfig", thinking)
        val keys = thinking?.keys()?.asSequence()?.toList()?.sorted()?.joinToString(",") ?: ""
        AppLogger.info("Thinking", "[resolve] provider=gemini model=${model.id} level=$thinkingLevel keys=[$keys]")
        val payload = JSONObject().put("contents", history)
        // Speech models reject a system instruction; they speak the contents as given.
        val outputs = model.outputModalities.orEmpty()
        if ("audio" in outputs) config.put("responseModalities", JSONArray().put("AUDIO"))
        else if ("image" in outputs) config.put("responseModalities", JSONArray().put("TEXT").put("IMAGE"))
        if (!systemPrompt.isNullOrEmpty() && "audio" !in outputs) payload.put("systemInstruction", JSONObject()
            .put("parts", JSONArray().put(JSONObject().put("text", systemPrompt))))
        if (tools.isNotEmpty()) payload.put("tools", JSONArray().put(JSONObject()
            .put("function_declarations", JSONArray(tools.map { it.toGeminiJson() }))))
        return payload.put("generationConfig", config)
    }
    private fun request(messages: List<LLMMessage>, systemPrompt: String?, maxTokens: Int,
        temperature: Double?, imageParts: List<LLMMessage.ImagePart>, tools: List<AgentToolDefinition>,
        thinkingLevel: ThinkingLevel, stream: Boolean): Request {
        val payload = buildRequestBody(messages, systemPrompt, maxTokens, temperature, imageParts, tools, thinkingLevel)
        val operation = if (stream) "streamGenerateContent" else "generateContent"
        return Request.Builder().url(GeminiRequests.url(basePath, "models/${model.id}:$operation", "alt=sse".takeIf { stream }))
            .post(com.usesenko.app.provider.JsonBytes.of(payload).toRequestBody("application/json; charset=utf-8".toMediaType()))
            .geminiKey(apiKey).applyUserAgentOverride(null).build()
    }

    private fun failure(status: Int, body: String, contentType: String? = null): LLMError = when {
        status == 401 || status == 403 -> LLMError.InvalidApiKey()
        status == 429 -> LLMError.RateLimited()
        // Shown and logged: the status and Gemini's own error message (masked), never the answer as it came.
        status >= 500 -> LLMError.TransientError(FailureText.shown(status, body, FailureText.Shape.GEMINI, contentType))
        else -> LLMError.ProviderError(FailureText.shown(status, body, FailureText.Shape.GEMINI, contentType), FailureText.bounded(body))
    }

    override suspend fun sendMessageClamped(messages: List<LLMMessage>, systemPrompt: String?, maxTokens: Int,
        temperature: Double?, imageParts: List<LLMMessage.ImagePart>, tools: List<AgentToolDefinition>,
        thinkingLevel: ThinkingLevel): LLMResponse = withContext(Dispatchers.IO) {
        com.usesenko.app.network.CredentialRedirects.mapped { client.newCall(request(messages, systemPrompt, maxTokens, temperature, imageParts, tools, thinkingLevel, false)).execute() }
            .use { response ->
                if (!response.isSuccessful) throw failure(response.code, FailureText.read(response), response.header("Content-Type"))
                val text = response.body?.string().orEmpty()
                val decoded = decoder.decode(JSONObject(text), includeMedia = true)
                LLMResponse(decoded.text, decoded.finishReason ?: "end_turn", decoded.usage, decoded.media)
            }
    }

    override fun streamMessageClamped(messages: List<LLMMessage>, systemPrompt: String?, maxTokens: Int,
        temperature: Double?, imageParts: List<LLMMessage.ImagePart>, tools: List<AgentToolDefinition>,
        thinkingLevel: ThinkingLevel): Flow<LLMStreamChunk> = callbackFlow {
        val call = client.newCall(request(messages, systemPrompt, maxTokens, temperature, imageParts, tools, thinkingLevel, true))
        val worker = launch(Dispatchers.IO) {
            try {
                call.execute().use { response ->
                    if (!response.isSuccessful) throw failure(response.code, FailureText.read(response), response.header("Content-Type"))
                    var started = false
                    var finish = "end_turn"
                    response.body?.charStream()?.buffered()?.use { reader ->
                        while (true) {
                            ensureActive()
                            val line = reader.readLine() ?: break
                            if (!line.startsWith("data:")) continue
                            val json = runCatching { JSONObject(line.substring(5).trim()) }.getOrNull() ?: continue
                            if (!started) { send(LLMStreamChunk.Started); started = true }
                            val decoded = decoder.decode(json)
                            if (decoded.thinking.isNotEmpty()) send(LLMStreamChunk.ThinkingDelta(decoded.thinking))
                            if (decoded.text.isNotEmpty()) send(LLMStreamChunk.Text(decoded.text))
                            for ((name, args, signature) in decoded.calls) {
                                val id = "gemini_${System.nanoTime()}"
                                send(LLMStreamChunk.ToolUseStart(id, name))
                                send(LLMStreamChunk.ToolCallComplete(id, name, args, signature))
                            }
                            decoded.usage?.let { send(LLMStreamChunk.Usage(it)) }
                            decoded.finishReason?.let { finish = it }
                        }
                        send(LLMStreamChunk.Finished(finish))
                    }
                }
                channel.close()
            } catch (error: Throwable) {
                channel.close(when (error) {
                    is CancellationException, is LLMError -> error
                    is com.usesenko.app.network.CredentialRedirects.Refused -> LLMError.RedirectRefused(error.host, error.message.orEmpty())
                    // Our own cancel (the collector went away) makes OkHttp throw "Canceled": that is a stop, not a network failure.
                    is java.io.IOException -> if (call.isCanceled()) CancellationException("stream cancelled", error) else LLMError.NetworkError(error)
                    else -> LLMError.Unknown(error)
                })
            }
        }
        awaitClose { call.cancel(); worker.cancel() }
    }.failOnSilentEmptyCompletion(name)
}
