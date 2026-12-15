package com.usesenko.app.data.repository

import com.usesenko.app.auth.KimiDeviceFlow
import com.usesenko.app.data.model.*
import com.usesenko.app.provider.ModelsDevApi
import com.usesenko.app.provider.anthropic.AnthropicModelsApi
import com.usesenko.app.provider.gemini.GeminiModelsApi
import com.usesenko.app.provider.openai.OpenAIModelsApi
import com.usesenko.app.provider.openrouter.OpenRouterModelsApi
import com.usesenko.app.provider.xai.XAIModelsApi
import kotlinx.coroutines.CancellationException

/** Select credentials and catalogs before publishing a nonempty refresh. */
internal class ProviderModelRefresh(
    private val managedId: String,
    private val managed: suspend () -> Unit,
    private val key: (ProviderInstance) -> String?,
    private val refreshToken: suspend (ProviderInstance) -> String?,
    private val saveKey: (String, String) -> Unit,
    private val replace: (String, List<LLMModel>) -> Unit,
    private val catalogs: Catalogs = Catalogs(),
    private val info: (String) -> Unit = {},
    private val warn: (String) -> Unit = {},
    private val error: (String, Exception) -> Unit = { _, _ -> },
) {
    data class Request(val type: ProviderType, val key: String, val base: String?, val oauth: Boolean, val userAgent: String?)

    companion object {
        /**
         * Where Gemini's models are listed: beside the chat ([request]'s base is the one chat
         * uses, a relay the user configured keeping its own query), or Google's host by default.
         */
        fun geminiModelsEndpoint(request: Request): String = request.base
            ?.let { com.usesenko.app.provider.gemini.GeminiRequests.url(it, "models") }
            ?: "https://generativelanguage.googleapis.com/v1beta/models"
    }

    class Catalogs(
        val live: suspend (Request) -> List<LLMModel> = { request ->
            when (request.type) {
                ProviderType.anthropic -> AnthropicModelsApi.fetchModels(
                    request.key, request.base, isOAuth = request.oauth, customUserAgent = request.userAgent,
                )
                ProviderType.gemini -> GeminiModelsApi.fetchModels(request.key, geminiModelsEndpoint(request))
                ProviderType.openRouter -> OpenRouterModelsApi.fetchModels(request.key)
                ProviderType.openAI, ProviderType.openAIResponses, ProviderType.xAI, ProviderType.kimiCode ->
                    OpenAIModelsApi.fetchModels(request.key, request.base, customUserAgent = request.userAgent)
                ProviderType.antigravity, ProviderType.unsupported, ProviderType.onDevice -> emptyList()
            }
        },
        val codex: () -> List<LLMModel> = OpenAIModelsApi::fetchModelsOAuth,
        val grok: () -> List<LLMModel> = XAIModelsApi::fetchModelsOAuth,
        val registry: suspend (String) -> List<LLMModel> = { ModelsDevApi.fetchModels(it) },
    )

    suspend fun refresh(instance: ProviderInstance) {
        if (instance.id == managedId) {
            managed()
            return
        }
        // Installed on-device models are the list (LocalModelStore syncs it);
        // the registry fallback below would fill it with OpenAI's models.
        if (instance.providerType == ProviderType.onDevice) return
        val credential = credential(instance)
        info("refreshModels: id=${instance.id} type=${instance.providerType} credential=${instance.credentialType} hasKey=${credential != null} keyLen=${credential?.length ?: 0} baseURL=${com.usesenko.app.util.SecretRedaction.address(instance.effectiveBaseURL.toString())}")
        if (instance.providerType == ProviderType.openAI && instance.credentialType == ProviderCredential.oauth) {
            if (publish(instance, catalogs.codex())) return
        }
        val thirdParty = instance.customBaseURL?.lowercase()?.let { base ->
            listOf("api.openai.com", "chatgpt.com", "openrouter.ai").none(base::contains)
        } ?: false
        if (credential != null) {
            val models = try {
                val request = request(instance, credential)
                if (request == null) emptyList() else catalogs.live(request).let {
                    if (it.isEmpty() && instance.providerType == ProviderType.xAI) catalogs.grok() else it
                }
            } catch (cancelled: CancellationException) {
                throw cancelled
            } catch (failure: Exception) {
                error("refreshModels fetch error: ${failure.message}", failure)
                emptyList()
            }
            info("refreshModels: got ${models.size} models")
            if (publish(instance, models)) return
        }
        val fallback = catalogs.registry(registryBase(instance))
        if (fallback.isNotEmpty()) {
            info("models.dev fallback returned ${fallback.size} models for ${instance.label}")
            publish(instance, fallback)
        } else if (thirdParty) {
            info("Third-party endpoint, no models.dev match — preserving existing models for ${instance.label}")
        }
    }

    private suspend fun credential(instance: ProviderInstance): String? {
        val previous = key(instance)
        if (previous == null || instance.credentialType != ProviderCredential.oauth) return previous
        var current = previous
        try {
            val fresh = refreshToken(instance)
            if (fresh != null && fresh != previous) {
                saveKey(instance.id, fresh)
                current = fresh
                info("refreshModels: OAuth token refreshed")
            }
        } catch (cancelled: CancellationException) {
            throw cancelled
        } catch (failure: Exception) {
            warn("OAuth token refresh failed: ${failure.message}")
        }
        return current
    }

    private fun publish(instance: ProviderInstance, models: List<LLMModel>): Boolean {
        if (models.isEmpty()) return false
        replace(instance.id, models)
        return true
    }

    private fun request(instance: ProviderInstance, credential: String): Request? {
        val type = instance.providerType
        if (type == ProviderType.antigravity || type == ProviderType.unsupported) return null
        if (type == ProviderType.openRouter) return Request(type, credential, null, false, null)
        // The chat's own base (ProviderFactory): the key goes only where chat sends it.
        if (type == ProviderType.gemini) return Request(type, credential, instance.effectiveBaseURL, false, null)
        val base = instance.effectiveBaseURL ?: when (type) {
            ProviderType.xAI -> "https://api.x.ai/v1"
            ProviderType.kimiCode -> "${KimiDeviceFlow.CODING_API_BASE}/v1"
            else -> null
        }
        return Request(type, credential, base,
            type == ProviderType.anthropic && instance.credentialType == ProviderCredential.oauth, instance.customUserAgent)
    }

    private fun registryBase(instance: ProviderInstance): String = instance.effectiveBaseURL ?: when (instance.providerType) {
        ProviderType.anthropic -> "https://api.anthropic.com/v1"
        ProviderType.gemini -> "https://generativelanguage.googleapis.com"
        ProviderType.openRouter -> "https://openrouter.ai/api/v1"
        ProviderType.xAI -> "https://api.x.ai/v1"
        ProviderType.kimiCode -> "${KimiDeviceFlow.CODING_API_BASE}/v1"
        else -> "https://api.openai.com/v1"
    }
}
