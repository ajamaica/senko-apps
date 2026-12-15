package com.usesenko.app.provider.openai

import android.content.Context
import com.usesenko.app.data.model.LLMModel
import com.usesenko.app.logging.AppLogger
import com.usesenko.app.provider.ModelsDevApi
import com.usesenko.app.provider.ProviderModelsCache
import com.usesenko.app.provider.applyUserAgentOverride
import com.usesenko.app.provider.discovery.modalities
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import okhttp3.OkHttpClient
import okhttp3.Request
import org.json.JSONObject

object OpenAIModelsApi {
    private val http = OkHttpClient.Builder().addNetworkInterceptor(com.usesenko.app.network.CredentialRedirects.Guard).build()
    private val cache = ProviderModelsCache("openai")

    fun fetchModelsOAuth(): List<LLMModel> {
        val models = listOf(
            "gpt-5.6-sol" to "GPT-5.6 Sol",
            "gpt-5.6-terra" to "GPT-5.6 Terra",
            "gpt-5.6-luna" to "GPT-5.6 Luna",
            "gpt-5.5" to "GPT-5.5",
            "gpt-5.4" to "GPT-5.4",
            "gpt-5.4-mini" to "GPT-5.4 Mini",
        ).map { (id, label) -> LLMModel(id, label, "OpenAI", supportsReasoning = true) }
        AppLogger.info("OpenAIModelsApi", "Codex OAuth model list (${models.size} models): ${models.joinToString(", ") { it.id }}")
        return ModelsDevApi.enrichModels(models) + LLMModel(
            "gpt-image-2", "GPT Image 2", "OpenAI",
            inputModalities = listOf("text", "image"), outputModalities = listOf("image"),
        )
    }

    suspend fun fetchModels(
        apiKey: String,
        baseURL: String? = null,
        context: Context? = null,
        forceRefresh: Boolean = false,
        customUserAgent: String? = null,
    ): List<LLMModel> = withContext(Dispatchers.IO) {
        val key = "${baseURL.orEmpty()}|$apiKey"
        if (context != null && !forceRefresh) cache.load(context, key)?.let { return@withContext it }
        val request = Request.Builder()
            .url((baseURL ?: "https://api.openai.com/v1").trimEnd('/') + "/models")
            .header("Authorization", "Bearer $apiKey")
            .applyUserAgentOverride(customUserAgent)
            .build()
        val models = http.newCall(request).execute().use { response ->
            val body = response.body?.string() ?: return@withContext fallback(baseURL)
            if (!response.isSuccessful) {
                if (context != null && response.code in listOf(401, 403)) cache.invalidate(context, key)
                return@withContext fallback(baseURL)
            }
            // Parsing and enrichment share the fallback boundary; transport and cache errors propagate.
            try {
                val data = JSONObject(body).getJSONArray("data")
                val parsed = (0 until data.length()).map { index ->
                    val item = data.getJSONObject(index)
                    val id = item.getString("id")
                    val lower = id.lowercase()
                    LLMModel(
                        id, item.optString("name", id), if (isOpenAI(baseURL)) "OpenAI" else "Custom",
                        contextWindow = item.reportedContextWindow(),
                        maxOutputTokens = item.reportedMaxOutputTokens(),
                        supportsReasoning = true.takeIf {
                            lower.startsWith("gpt-5") || lower.startsWith("o1") ||
                                lower.startsWith("o3") || lower.startsWith("o4") || lower.contains("codex")
                        },
                        inputModalities = item.modalities("input_modalities"),
                        outputModalities = item.modalities("output_modalities"),
                    )
                }.filter { !isOpenAI(baseURL) || availableAtOpenAI(it.id) }
                if (parsed.isEmpty()) return@withContext fallback(baseURL)
                // The server's own limits describe the running instance; the
                // catalog's describe the model family, so the server's win.
                ModelsDevApi.enrichModels(parsed).zip(parsed) { enriched, server ->
                    enriched.copy(
                        contextWindow = server.contextWindow ?: enriched.contextWindow,
                        maxOutputTokens = server.maxOutputTokens ?: enriched.maxOutputTokens,
                    )
                }
            } catch (_: Exception) {
                return@withContext fallback(baseURL)
            }
        }
        if (context != null) cache.save(context, key, models)
        models
    }

    /**
     * The context size the server reports for a model, in the spellings
     * OpenAI-compatible servers use: OpenRouter-style `context_length`,
     * `context_window`, vLLM's `max_model_len`, and llama.cpp's `meta.n_ctx`
     * (the loaded size) or `meta.n_ctx_train`. Null when none is above 0.
     */
    private fun JSONObject.reportedContextWindow(): Int? {
        val meta = optJSONObject("meta")
        return listOf(
            optInt("context_length"), optInt("context_window"), optInt("max_model_len"),
            meta?.optInt("n_ctx") ?: 0, meta?.optInt("n_ctx_train") ?: 0,
        ).firstOrNull { it > 0 }
    }

    /** `top_provider.max_completion_tokens` (OpenRouter-style) or a top-level `max_completion_tokens`. */
    private fun JSONObject.reportedMaxOutputTokens(): Int? =
        listOf(optJSONObject("top_provider")?.optInt("max_completion_tokens") ?: 0, optInt("max_completion_tokens"))
            .firstOrNull { it > 0 }

    // Preserve endpoint classification separately from URL construction and raw cache keys.
    private fun isOpenAI(baseURL: String?): Boolean = baseURL == null || baseURL.contains("api.openai.com", ignoreCase = true)

    private fun fallback(baseURL: String?): List<LLMModel> = if (isOpenAI(baseURL)) LLMModel.allOpenAI else emptyList()

    private fun availableAtOpenAI(id: String): Boolean =
        (id.startsWith("gpt-") || id.startsWith("o1") || id.startsWith("o3") ||
            id.startsWith("o4-") || id.startsWith("codex-")) &&
            listOf("audio", "realtime", "transcribe", "tts", "embedding").none { id.contains(it) }
}
