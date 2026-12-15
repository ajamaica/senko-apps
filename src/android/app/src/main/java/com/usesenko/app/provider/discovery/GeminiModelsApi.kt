package com.usesenko.app.provider.gemini

import com.usesenko.app.data.model.LLMModel
import com.usesenko.app.provider.ModelsDevApi
import com.usesenko.app.provider.applyUserAgentOverride
import com.usesenko.app.provider.gemini.GeminiRequests.geminiKey
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import okhttp3.OkHttpClient
import okhttp3.Request
import org.json.JSONObject

object GeminiModelsApi {
    private val http = OkHttpClient.Builder().addNetworkInterceptor(com.usesenko.app.network.CredentialRedirects.Guard).build()

    suspend fun fetchModels(
        apiKey: String,
        endpoint: String = "https://generativelanguage.googleapis.com/v1beta/models",
    ): List<LLMModel> = withContext(Dispatchers.IO) {
        val request = Request.Builder()
            .url(endpoint)
            .geminiKey(apiKey)
            .applyUserAgentOverride(null)
            .build()
        http.newCall(request).execute().use { response ->
            val body = response.body?.string() ?: return@withContext LLMModel.allGemini
            if (!response.isSuccessful) return@withContext LLMModel.allGemini
            try {
                val data = JSONObject(body).getJSONArray("models")
                val parsed = (0 until data.length()).mapNotNull { index ->
                    val item = data.getJSONObject(index)
                    val id = item.getString("name").removePrefix("models/")
                    val methods = item.optJSONArray("supportedGenerationMethods") ?: return@mapNotNull null
                    if (!(0 until methods.length()).any { methods.getString(it).contains("generateContent") }) {
                        return@mapNotNull null
                    }
                    LLMModel(id, item.optString("displayName", id), "Google")
                }
                if (parsed.isEmpty()) return@withContext LLMModel.allGemini
                ModelsDevApi.enrichModels(parsed)
            } catch (_: Exception) {
                return@withContext LLMModel.allGemini
            }
        }
    }
}
