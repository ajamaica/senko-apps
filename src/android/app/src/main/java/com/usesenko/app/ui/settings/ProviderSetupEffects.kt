package com.usesenko.app.ui.settings

import android.content.Context
import com.usesenko.app.R
import com.usesenko.app.auth.*
import com.usesenko.app.data.model.ProviderCredential
import com.usesenko.app.data.model.ProviderInstance
import com.usesenko.app.data.model.ProviderType
import com.usesenko.app.data.repository.ProviderRepository
import kotlinx.coroutines.CancellationException

internal fun providerSetupEffects(context: Context, type: ProviderType, repository: ProviderRepository) =
    ProviderSetupSession.Effects(login = { id, deviceCode ->
        try {
            when (type) {
                ProviderType.anthropic -> ClaudeOAuthManager.login(context, id, repository)
                ProviderType.openAI, ProviderType.openAIResponses -> OpenAIOAuthManager.login(context, id, repository)
                ProviderType.openRouter -> OpenRouterOAuthManager.login(context, id, repository)
                ProviderType.xAI -> XAIOAuthManager.login(context, id, repository)
                ProviderType.kimiCode -> KimiOAuthManager.login(context, id, repository,
                    onDeviceCode = { deviceCode(it.userCode, it.openUrl) })
                else -> error("OAuth not yet implemented for ${type.displayName}")
            }
        } catch (cancelled: CancellationException) { throw cancelled }
        catch (failure: Exception) {
            val message = if (failure is OAuthNetworkUnreachableException) context.getString(R.string.add_provider_oauth_network_unreachable)
                else failure.message ?: context.getString(R.string.add_provider_auth_failed)
            throw IllegalStateException(message, failure)
        }
    }, discard = { id ->
        val authType = if (type == ProviderType.openAIResponses) ProviderType.openAI else type
        OAuthManager.forInstance(context, ProviderInstance(id, "", authType, ProviderCredential.oauth))?.logout()
        repository.deleteApiKey(id)
    }, save = { plan ->
        repository.addInstance(plan.instance)
        plan.key?.let { repository.saveApiKey(plan.instance.id, it) }
        // The existing model-choice screen owns discovery on entry. Starting a
        // second request here used to cancel it as this form left composition.
    })
