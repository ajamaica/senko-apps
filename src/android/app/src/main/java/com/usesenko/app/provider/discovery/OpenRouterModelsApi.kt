package com.usesenko.app.provider.openrouter

import com.usesenko.app.data.model.LLMModel
import com.usesenko.app.provider.ModelsDevApi
import com.usesenko.app.provider.applyUserAgentOverride
import com.usesenko.app.provider.discovery.modalities
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import okhttp3.OkHttpClient
import okhttp3.Request
import org.json.JSONObject

object OpenRouterModelsApi {
    private val http = OkHttpClient.Builder().addNetworkInterceptor(com.usesenko.app.network.CredentialRedirects.Guard).build()

    suspend fun fetchModels(
        apiKey: String,
    ): List<LLMModel> = withContext(Dispatchers.IO) {
        val request = Request.Builder()
            .url("https://openrouter.ai/api/v1/models")
            .header("Authorization", "Bearer $apiKey")
            .header("HTTP-Referer", "https://senko.computer")
            .header("X-Title", "Senko App")
            .applyUserAgentOverride(null)
            .build()
        val parsed = http.newCall(request).execute().use { response ->
            val body = response.body?.string() ?: return@withContext emptyList()
            if (!response.isSuccessful) return@withContext emptyList()
            try {
                val data = JSONObject(body).getJSONArray("data")
                (0 until data.length()).mapNotNull { index ->
                    val item = data.getJSONObject(index)
                    val id = item.optString("id", "")
                    if (id.isEmpty()) return@mapNotNull null
                    val parameters = item.optJSONArray("supported_parameters")
                    LLMModel(
                        id, item.optString("name", id), "OpenRouter",
                        contextWindow = item.optInt("context_length").takeIf { it > 0 },
                        maxOutputTokens = item.optJSONObject("top_provider")?.optInt("max_completion_tokens")?.takeIf { it > 0 },
                        supportsReasoning = true.takeIf {
                            parameters != null && (0 until parameters.length()).any { parameters.optString(it) == "reasoning" }
                        },
                        inputModalities = item.modalities("input_modalities"),
                        outputModalities = item.modalities("output_modalities"),
                    )
                }
            } catch (_: Exception) {
                return@withContext emptyList()
            }
        }
        ModelsDevApi.enrichModels(parsed)
    }
}
