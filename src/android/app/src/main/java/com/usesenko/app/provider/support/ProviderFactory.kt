package com.usesenko.app.provider

import android.content.Context
import com.usesenko.app.auth.KimiOAuthManager
import com.usesenko.app.auth.OAuthManager
import com.usesenko.app.auth.OpenAIOAuthManager
import com.usesenko.app.auth.XAIOAuthManager
import com.usesenko.app.data.model.LLMError
import com.usesenko.app.data.model.LLMModel
import com.usesenko.app.data.model.ProviderCredential
import com.usesenko.app.data.model.ProviderInstance
import com.usesenko.app.data.model.ProviderType
import com.usesenko.app.managed.SenkoApiClient
import com.usesenko.app.provider.anthropic.AnthropicProvider
import com.usesenko.app.provider.gemini.GeminiProvider
import com.usesenko.app.provider.local.LocalModelProvider
import com.usesenko.app.provider.openai.OpenAIProvider

/** Constructs a provider without sending a request or refreshing its credentials. */
object ProviderFactory {
    fun create(instance: ProviderInstance, apiKey: String, model: LLMModel, context: Context? = null): LLMProvider {
        if (instance.id == SenkoApiClient.INSTANCE_ID) {
            val managed = SenkoApiClient.get(requireNotNull(context))
            check(managed.configured) { "Senko access is not configured in this build." }
            // The destination comes from the build, so an edited provider URL can never receive the account token.
            return OpenAIProvider.oauthOpenAICompat(
                oauthTokenProvider = { managed.validAccessToken() }, model = model,
                basePath = "${managed.baseUrl}/v1", managedAccount = true,
            )
        }
        val oauth = instance.credentialType == ProviderCredential.oauth
        val custom = instance.customBaseURL != null
        val base = instance.effectiveBaseURL ?: when (instance.providerType) {
            ProviderType.xAI -> "https://api.x.ai/v1"
            ProviderType.kimiCode -> "https://api.kimi.com/coding/v1"
            else -> "https://api.openai.com/v1"
        }
        val provider = when (instance.providerType) {
            ProviderType.anthropic -> if (custom) {
                AnthropicProvider(apiKey, model, basePath = base, isOAuth = oauth, customUserAgent = instance.customUserAgent)
            } else {
                AnthropicProvider(apiKey, model, isOAuth = oauth)
            }
            ProviderType.gemini -> if (custom) GeminiProvider(apiKey, model, basePath = base) else GeminiProvider(apiKey, model)
            ProviderType.onDevice -> LocalModelProvider(model, requireNotNull(context))
            ProviderType.openRouter -> OpenAIProvider(
                apiKey, model, basePath = "https://openrouter.ai/api/v1",
                extraHeaders = mapOf("HTTP-Referer" to "https://senko.computer", "X-Title" to "Senko App"),
            )
            ProviderType.openAI, ProviderType.openAIResponses, ProviderType.xAI, ProviderType.kimiCode -> {
                val manual = if (oauth && context != null) {
                    OAuthManager.forInstance(context, instance)?.loadManualBearerToken()?.takeIf { it.isNotEmpty() }
                } else null
                val refresh = oauth && context != null && manual == null
                when (instance.providerType) {
                    ProviderType.openAI, ProviderType.openAIResponses -> {
                        if (refresh && !custom) {
                            val manager = OpenAIOAuthManager(requireNotNull(context), instance.id)
                            OpenAIProvider(
                                oauthTokenProvider = { manager.validAccessToken() ?: throw LLMError.InvalidApiKey() },
                                model = model, codexAccountId = manager.accountId,
                            )
                        } else {
                            OpenAIProvider(
                                manual ?: apiKey, model, basePath = base,
                                useResponsesAPI = instance.providerType == ProviderType.openAIResponses || instance.useResponsesAPI,
                                customUserAgent = instance.customUserAgent,
                                isAzure = instance.azureMode, azureBase = instance.customBaseURL,
                            )
                        }
                    }
                    else -> {
                        val compatible = if (refresh) {
                            val manager = if (instance.providerType == ProviderType.xAI) {
                                XAIOAuthManager(requireNotNull(context), instance.id)
                            } else KimiOAuthManager(requireNotNull(context), instance.id)
                            OpenAIProvider.oauthOpenAICompat(
                                oauthTokenProvider = { manager.validAccessToken() ?: throw LLMError.InvalidApiKey() },
                                model = model, basePath = base,
                            )
                        } else OpenAIProvider(manual ?: apiKey, model, basePath = base)
                        if (instance.providerType == ProviderType.xAI) compatible.supportsPriorityProcessing = true
                        compatible
                    }
                }
            }
            else -> throw LLMError.InvalidApiKey()
        }
        if (provider is OpenAIProvider) provider.thinkingRuleInstanceId = instance.id
        return provider
    }
}
