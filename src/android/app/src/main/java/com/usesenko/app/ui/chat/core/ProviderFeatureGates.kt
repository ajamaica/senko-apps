package com.usesenko.app.ui.chat.core

import com.usesenko.app.data.model.ModelEntry
import com.usesenko.app.data.model.ProviderConfig
import com.usesenko.app.data.model.ProviderCredential
import com.usesenko.app.data.model.ProviderInstance
import com.usesenko.app.data.model.ProviderType

/**
 * Which provider-specific chat-menu toggles apply to the active model entry.
 * Recomputed whenever the active entry or the provider config changes.
 */
internal object ProviderFeatureGates {

    private fun resolve(entryId: String?, config: ProviderConfig): Pair<ModelEntry, ProviderInstance>? {
        val entry = entryId?.let { id -> config.modelEntries.find { it.id == id } } ?: return null
        val instance = config.instances.find { it.id == entry.providerInstanceId } ?: return null
        return entry to instance
    }

    /**
     * Enhanced Cache (1-hour Anthropic TTL) is offered only on the official
     * Anthropic API: relays do not honour the longer TTL (iOS 57aaf122).
     */
    fun enhancedCache(entryId: String?, config: ProviderConfig): Boolean {
        val (_, instance) = resolve(entryId, config) ?: return false
        return instance.providerType == ProviderType.anthropic && instance.customBaseURL.isNullOrBlank()
    }

    /**
     * Fast Mode (`service_tier: "priority"`) is offered for:
     *  - any xAI model (Priority Processing on Chat Completions), or
     *  - a "gpt" model reached over the Responses API — an instance with
     *    Responses enabled, or the Codex OAuth route (OpenAI + OAuth + no
     *    custom base URL). Chat Completions providers are excluded.
     * Mirrors iOS activeModelSupportsFastMode (838ba929).
     */
    fun fastMode(entryId: String?, config: ProviderConfig): Boolean {
        val (entry, instance) = resolve(entryId, config) ?: return false
        if (instance.providerType == ProviderType.xAI) return true
        val codexOAuth = instance.providerType == ProviderType.openAI &&
            instance.credentialType == ProviderCredential.oauth &&
            instance.customBaseURL.isNullOrBlank()
        return entry.model.id.contains("gpt", ignoreCase = true) && (instance.useResponsesAPI || codexOAuth)
    }
}
