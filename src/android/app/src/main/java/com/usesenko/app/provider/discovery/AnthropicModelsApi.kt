package com.usesenko.app.provider.anthropic

import android.util.Log
import com.usesenko.app.data.model.LLMModel
import com.usesenko.app.provider.ModelsDevApi
import com.usesenko.app.provider.applyUserAgentOverride
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import okhttp3.HttpUrl.Companion.toHttpUrlOrNull
import okhttp3.OkHttpClient
import okhttp3.Request
import org.json.JSONObject

object AnthropicModelsApi {
    private val http = OkHttpClient.Builder().addNetworkInterceptor(com.usesenko.app.network.CredentialRedirects.Guard).build()
    private const val TAG = "AnthropicModels"

    suspend fun fetchModels(
        apiKey: String,
        baseURL: String? = null,
        isOAuth: Boolean = false,
        customUserAgent: String? = null,
    ): List<LLMModel> = withContext(Dispatchers.IO) {
        val bases = candidates(baseURL)
        var lastCode = -1
        for ((level, base) in bases.withIndex()) {
            val endpoint = base + (if (level == 0) "/models?limit=512" else "/v1/models?limit=512")
            val request = Request.Builder()
                .url(endpoint)
                .header("anthropic-version", "2023-06-01")
                .applyUserAgentOverride(customUserAgent)
                .apply {
                    if (isOAuth || baseURL != null) header("Authorization", "Bearer $apiKey")
                    else header("x-api-key", apiKey)
                    if (isOAuth) header("anthropic-beta", "oauth-2025-04-20")
                }
                .build()
            // OkHttp masks Authorization in Headers.toString(), but not x-api-key.
            val safeHeaders = request.headers.toString().replace(Regex("(?m)^x-api-key:.*$"), "x-api-key: ██")
            Log.d(TAG, "Fetching models (level=$level): ${com.usesenko.app.util.SecretRedaction.address(request.url.toString())} isOAuth=$isOAuth headers=$safeHeaders")
            val response = try {
                http.newCall(request).execute()
            } catch (error: Exception) {
                Log.e(TAG, "Fetch error (level=$level): ${error.message}")
                continue
            }
            response.use {
                val body = response.body?.string().orEmpty()
                lastCode = response.code
                if (!response.isSuccessful) {
                    Log.e(TAG, "Fetch failed (level=$level): ${response.code} bodyLen=${body.length}")
                } else {
                    if (level > 0) Log.i(TAG, "Parent-path fallback succeeded at level=$level base=${com.usesenko.app.util.SecretRedaction.address(base.toString())}")
                    Log.d(TAG, "Response ${response.code}, body length: ${body.length}")
                    val models = decode(body)
                    if (models == null) return@withContext fallback(baseURL)
                    return@withContext models
                }
            }
        }
        Log.e(TAG, "All ${bases.size} fallback levels failed; lastCode=$lastCode")
        fallback(baseURL)
    }

    private fun fallback(baseURL: String?): List<LLMModel> = if (baseURL == null) LLMModel.allAnthropic else emptyList()

    /** Parsing/enrichment failure ends discovery; only request failures try parent paths. */
    private fun decode(body: String): List<LLMModel>? = try {
        val data = JSONObject(body).getJSONArray("data")
        val models = (0 until data.length()).map { index ->
            val item = data.getJSONObject(index)
            val id = item.getString("id")
            LLMModel(id, item.optString("display_name", id), "Anthropic", supportsReasoning = true.takeIf { AnthropicProvider.supportsThinking(id) })
        }
        Log.i(TAG, "Parsed ${models.size} models: ${models.joinToString(", ") { it.id }}")
        if (models.isEmpty()) null else ModelsDevApi.enrichModels(models)
    } catch (_: Exception) {
        null
    }

    private fun candidates(baseURL: String?): List<String> {
        val initial = (baseURL ?: "https://api.anthropic.com/v1").trimEnd('/')
        if (baseURL == null) return listOf(initial)
        val url = initial.toHttpUrlOrNull() ?: return listOf(initial)
        val segments = url.encodedPathSegments.filter { it.isNotEmpty() }
        return listOf(initial) + (1..minOf(3, segments.size)).map { removed ->
            url.newBuilder().encodedPath("/" + segments.dropLast(removed).joinToString("/"))
                .build().toString().trimEnd('/')
        }
    }
}
