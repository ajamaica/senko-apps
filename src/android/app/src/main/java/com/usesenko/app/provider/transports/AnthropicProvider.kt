package com.usesenko.app.provider.anthropic

import android.util.Base64
import com.usesenko.app.auth.ClaudeOAuthManager
import com.usesenko.app.data.model.*
import com.usesenko.app.logging.AppLogger
import com.usesenko.app.provider.ImageBudget
import com.usesenko.app.provider.LLMProvider
import com.usesenko.app.provider.applyUserAgentOverride
import com.usesenko.app.provider.failOnSilentEmptyCompletion
import com.usesenko.app.provider.safeOptString
import com.usesenko.app.provider.thinking.ThinkingRuleResolver
import kotlinx.coroutines.*
import kotlinx.coroutines.channels.awaitClose
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.callbackFlow
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.RequestBody.Companion.toRequestBody
import org.json.JSONArray
import org.json.JSONObject
import java.util.concurrent.TimeUnit

class AnthropicProvider(
    private val apiKey: String,
    override var model: LLMModel = LLMModel.claudeHaiku45,
    private val basePath: String = "https://api.anthropic.com",
    val isOAuth: Boolean = false,
    private val customUserAgent: String? = null,
    private val oauthIdentifierPrompt: () -> String = { ClaudeOAuthManager.ANTHROPIC_OAUTH_IDENTIFIER_PROMPT },
) : LLMProvider {
    companion object {
        private fun version(modelId: String): Pair<Int, Int>? {
            val lower = modelId.lowercase()
            val marker = lower.indexOf("claude-")
            if (marker < 0) return null
            val match = Regex("(\\d+)(?:[-.](\\d+))?").find(lower.substring(marker + 7)) ?: return null
            return (match.groupValues[1].toIntOrNull() ?: return null) to (match.groupValues[2].toIntOrNull() ?: 0)
        }
        fun modelRejectsTemperature(modelId: String): Boolean = modelUsesAdaptiveThinking(modelId)
        fun modelUsesAdaptiveThinking(modelId: String): Boolean = version(modelId)?.let { (major, minor) -> major > 4 || major == 4 && minor >= 6 } ?: false
        fun supportsThinking(modelId: String): Boolean = version(modelId)?.let { (major, minor) -> major > 3 || major == 3 && minor >= 7 } ?: false
        fun thinkingBudget(maxTokens: Int, level: ThinkingLevel): Int {
            val wanted = when (level) {
                ThinkingLevel.OFF -> 0
                ThinkingLevel.LOW -> 8192
                ThinkingLevel.MEDIUM -> 32768
                ThinkingLevel.HIGH -> 65536
                else -> Int.MAX_VALUE
            }
            return minOf(wanted, if (maxTokens > 1) maxTokens - 1 else maxTokens)
        }
        fun thinkingEffort(level: ThinkingLevel): String = when (level) {
            ThinkingLevel.OFF, ThinkingLevel.LOW -> "low"
            ThinkingLevel.MEDIUM -> "medium"
            ThinkingLevel.HIGH -> "high"
            else -> "max"
        }
    }
    override val name = "Anthropic"
    override val defaultMaxOutputTokens: Int get() = 64000
    var enhancedCache = false
    private val client = OkHttpClient.Builder().connectTimeout(30, TimeUnit.SECONDS)
        .readTimeout(600, TimeUnit.SECONDS).writeTimeout(30, TimeUnit.SECONDS)
        .connectionPool(com.usesenko.app.network.NetworkMonitor.sharedLLMConnectionPool)
        .addNetworkInterceptor(com.usesenko.app.network.CredentialRedirects.Guard).build()

    private fun cacheControl(): JSONObject = JSONObject().put("type", "ephemeral").also {
        if (enhancedCache) it.put("ttl", "1h")
    }
    internal fun resolveSystemPrompt(userPrompt: String?): JSONArray? {
        val blocks = JSONArray()
        var prompt = userPrompt
        if (isOAuth) {
            val identity = oauthIdentifierPrompt()
            blocks.put(JSONObject().put("type", "text").put("text", identity))
            if (prompt?.startsWith(identity) == true) prompt = prompt.removePrefix(identity).trimStart('\n')
        }
        if (!prompt.isNullOrEmpty()) blocks.put(JSONObject().put("type", "text").put("text", prompt).put("cache_control", cacheControl()))
        return blocks.takeIf { it.length() > 0 }
    }

    private fun buildRequestBody(messages: List<LLMMessage>, systemPrompt: String?, maxTokens: Int,
        stream: Boolean, temperature: Double?, imageParts: List<LLMMessage.ImagePart>, tools: List<AgentToolDefinition>,
        thinkingLevel: ThinkingLevel): JSONObject {
        val traceShape = ThinkingRuleResolver.anthropicThinkingShape(model.id, model.supportsReasoning, thinkingLevel, maxTokens)
        val shape = ThinkingRuleResolver.anthropicThinkingShape(model.id, null, thinkingLevel, maxTokens)
        AppLogger.info("Thinking", "[resolve] provider=anthropic model=${model.id} level=$thinkingLevel shape=[${traceShape.keys.sorted().joinToString(",")}]")
        val payload = JSONObject().put("model", model.id).put("max_tokens", maxTokens).put("stream", stream)
        when {
            "effort" in shape -> {
                payload.put("thinking", JSONObject().put("type", "adaptive").put("display", "summarized"))
                payload.put("output_config", JSONObject().put("effort", shape.getValue("effort")))
            }
            "disabled" in shape -> payload.put("thinking", JSONObject().put("type", "disabled"))
            "budget_tokens" in shape -> payload.put("thinking", JSONObject().put("type", "enabled").put("budget_tokens", shape.getValue("budget_tokens")))
        }
        if (!modelRejectsTemperature(model.id)) {
            if ("budget_tokens" in shape) payload.put("temperature", 1) else temperature?.let { payload.put("temperature", it) }
        }
        resolveSystemPrompt(systemPrompt)?.let { payload.put("system", it) }
        if (tools.isNotEmpty()) {
            val encoded = tools.map { it.toAnthropicJson().put("eager_input_streaming", true) }
            encoded.last().put("cache_control", cacheControl())
            payload.put("tools", JSONArray(encoded)).put("tool_choice", JSONObject().put("type", "auto"))
        }
        val history = AnthropicHistoryEncoder(ImageBudget::compressUnderBudget,
            { Base64.encodeToString(it, Base64.NO_WRAP) }, ::cacheControl,
            { index, count -> AppLogger.info("AnthropicProvider", "Stripped $count orphan tool_result block(s) from outbound payload (idx=$index)") })
            .encode(messages, imageParts, echoThinking = model.interleavedReasoningField != null && model.supportsReasoning != false)
        payload.put("messages", history)
        return payload
    }
    private fun request(messages: List<LLMMessage>, systemPrompt: String?, maxTokens: Int,
        temperature: Double?, imageParts: List<LLMMessage.ImagePart>, tools: List<AgentToolDefinition>,
        thinkingLevel: ThinkingLevel, stream: Boolean): Request {
        val payload = buildRequestBody(messages, systemPrompt, maxTokens, stream, temperature, imageParts, tools, thinkingLevel)
        val shape = ThinkingRuleResolver.anthropicThinkingShape(model.id, null, thinkingLevel, maxTokens)
        val base = basePath.trimEnd('/').removeSuffix("/v1")
        val builder = Request.Builder().url("$base/v1/messages")
            .header("anthropic-version", "2023-06-01").header("content-type", "application/json")
            .post(com.usesenko.app.provider.JsonBytes.of(payload).toRequestBody("application/json; charset=utf-8".toMediaType()))
        if (isOAuth) {
            builder.header("anthropic-beta", "claude-code-20250219,oauth-2025-04-20,interleaved-thinking-2025-05-14,prompt-caching-scope-2026-01-05,effort-2025-11-24,context-management-2025-06-27,extended-cache-ttl-2025-04-11")
                .header("User-Agent", "claude-cli/2.1.195 (external, cli)")
            linkedMapOf("X-Stainless-Lang" to "js", "X-Stainless-Package-Version" to "0.106.0",
                "X-Stainless-OS" to "Linux", "X-Stainless-Arch" to "arm64", "X-Stainless-Runtime" to "node",
                "X-Stainless-Runtime-Version" to "v24.18.0", "X-Stainless-Retry-Count" to "0", "X-Stainless-Timeout" to "600",
                "X-App" to "cli", "Anthropic-Dangerous-Direct-Browser-Access" to "true").forEach { (key, value) -> builder.header(key, value) }
        } else {
            val beta = when {
                "effort" in shape -> "effort-2025-11-24"
                payload.has("thinking") -> "interleaved-thinking-2025-05-14"
                else -> null
            }
            val flags = listOfNotNull(beta, "extended-cache-ttl-2025-04-11".takeIf { enhancedCache })
            if (flags.isNotEmpty()) builder.header("anthropic-beta", flags.joinToString(","))
        }
        if (!isOAuth && basePath == "https://api.anthropic.com") builder.header("x-api-key", apiKey)
        else if (isOAuth || apiKey.isNotEmpty()) builder.header("Authorization", "Bearer $apiKey")
        if (isOAuth) builder.applyUserAgentOverride(customUserAgent, null) else builder.applyUserAgentOverride(customUserAgent)
        return builder.build()
    }

    private fun usage(json: JSONObject): LLMUsage = LLMUsage(json.optInt("input_tokens"), json.optInt("output_tokens"),
        json.optInt("cache_creation_input_tokens").takeIf { it > 0 }, json.optInt("cache_read_input_tokens").takeIf { it > 0 }, json.optInt("input_tokens"))

    private fun failure(status: Int, body: String, contentType: String? = null): LLMError {
        if (status == 401 || status == 403) return LLMError.InvalidApiKey()
        if (status == 429) return LLMError.RateLimited()
        // Shown and logged: the status and Anthropic's own error message (masked), never the answer as it came.
        val message = com.usesenko.app.provider.FailureText.shown(status, body, com.usesenko.app.provider.FailureText.Shape.ANTHROPIC, contentType)
        return if (status >= 500) LLMError.TransientError(message)
            else LLMError.ProviderError(message, com.usesenko.app.provider.FailureText.bounded(body))
    }
    private fun mapError(error: Throwable): LLMError = when (error) {
        is LLMError -> error
        is com.usesenko.app.network.CredentialRedirects.Refused -> LLMError.RedirectRefused(error.host, error.message.orEmpty())
        is java.io.IOException -> LLMError.NetworkError(error)
        else -> LLMError.Unknown(error)
    }

    override suspend fun sendMessageClamped(messages: List<LLMMessage>, systemPrompt: String?, maxTokens: Int,
        temperature: Double?, imageParts: List<LLMMessage.ImagePart>, tools: List<AgentToolDefinition>,
        thinkingLevel: ThinkingLevel): LLMResponse = withContext(Dispatchers.IO) {
        com.usesenko.app.network.CredentialRedirects.mapped { client.newCall(request(messages, systemPrompt, maxTokens, temperature, imageParts, tools, thinkingLevel, false)).execute() }.use { response ->
            if (!response.isSuccessful) throw failure(response.code, com.usesenko.app.provider.FailureText.read(response), response.header("Content-Type"))
            val raw = response.body?.string().orEmpty()
            val json = JSONObject(raw)
            val blocks = json.optJSONArray("content")
            val text = buildString {
                for (i in 0 until (blocks?.length() ?: 0)) {
                    val part = blocks!!.getJSONObject(i)
                    if (part.safeOptString("type") == "text") append(part.safeOptString("text"))
                }
            }
            LLMResponse(text, json.safeOptString("stop_reason").ifEmpty { null }, json.optJSONObject("usage")?.let(::usage))
        }
    }

    override fun streamMessageClamped(messages: List<LLMMessage>, systemPrompt: String?, maxTokens: Int,
        temperature: Double?, imageParts: List<LLMMessage.ImagePart>, tools: List<AgentToolDefinition>,
        thinkingLevel: ThinkingLevel): Flow<LLMStreamChunk> = callbackFlow {
        val call = client.newCall(request(messages, systemPrompt, maxTokens, temperature, imageParts, tools, thinkingLevel, true))
        val worker = launch(Dispatchers.IO) {
            try {
                com.usesenko.app.network.CredentialRedirects.mapped { call.execute() }.use { response ->
                    if (!response.isSuccessful) {
                        val raw = com.usesenko.app.provider.FailureText.read(response)
                        AppLogger.error("AnthropicProvider", "Stream failed: ${response.code} isOAuth=$isOAuth bodyLen=${raw.length}")
                        throw failure(response.code, raw, response.header("Content-Type"))
                    }
                    val decoder = AnthropicStreamDecoder(::usage, { AppLogger.debug("ToolChain[Provider]", it) }, { send(it) })
                    response.body?.charStream()?.buffered()?.use { reader ->
                        try { while (true) {
                            ensureActive()
                            val line = reader.readLine() ?: break
                            if (!line.startsWith("data:")) continue
                            val raw = line.substring(5).trim()
                            if (raw == "[DONE]") break
                            decoder.acceptPayload(raw)
                        } } catch (error: CancellationException) { throw error }
                        // Wrap the mapped error so a dropped stream is still seen as a retryable network failure.
                        catch (error: Exception) { throw CancellationException("Stream error", mapError(error)) }
                    }
                }
                channel.close()
            } catch (error: Throwable) { channel.close(error) }
        }
        awaitClose { call.cancel(); worker.cancel() }
    }.failOnSilentEmptyCompletion(name)
}
