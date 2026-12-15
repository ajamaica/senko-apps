package com.usesenko.app.ui.settings

import com.usesenko.app.data.model.ProviderCredential
import com.usesenko.app.data.model.ProviderInstance
import com.usesenko.app.data.model.ProviderType

/** Native unsaved values and their validated persistence contract. */
internal data class ProviderSetupDraft(
    val type: ProviderType,
    val credential: ProviderCredential,
    val name: String,
    val key: String = "",
    val endpoint: String = "",
    val appendVersion: Boolean = type != ProviderType.gemini,
    val responses: Boolean = false,
    val bearer: String = "",
) {
    data class Save(val instance: ProviderInstance, val key: String?)

    fun prepare(id: String, authenticated: Boolean): Save? {
        val stored: String?
        val custom: Boolean
        when (credential) {
            ProviderCredential.apiKey -> {
                stored = key.trim().takeIf { it.isNotEmpty() }
                if (stored == null && !(endpoint.isNotBlank() && type in setOf(ProviderType.openAI, ProviderType.anthropic))) return null
                custom = true
            }
            ProviderCredential.oauth -> {
                if (authenticated) { stored = null; custom = false }
                else { stored = bearer.trim().takeIf { it.isNotEmpty() } ?: return null; custom = true }
            }
        }
        return Save(ProviderInstance(id, name.ifBlank { type.displayName }, type, credential,
            customBaseURL = if (custom) endpoint.trim().takeIf { it.isNotEmpty() } else null,
            appendV1Suffix = if (custom) appendVersion else true,
            useResponsesAPI = credential == ProviderCredential.apiKey && type == ProviderType.openAI && responses), stored)
    }

    companion object {
        fun suggestedName(base: String, existing: List<ProviderInstance>): String {
            val labels = existing.map { it.label }.toSet()
            return generateSequence(1) { it + 1 }.map { if (it == 1) base else "$base $it" }.first { it !in labels }
        }
    }
}
