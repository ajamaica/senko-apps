package com.usesenko.app.ui.settings

import com.usesenko.app.R
import com.usesenko.app.data.model.ImageEndpointMode
import com.usesenko.app.data.model.ProviderCredential
import com.usesenko.app.data.model.ProviderInstance
import com.usesenko.app.data.model.ProviderType
import okhttp3.HttpUrl.Companion.toHttpUrlOrNull

/** Presentation events apply only their fields to the latest repository value. */
internal sealed interface ProviderDetailSetting {
    data class Label(val text: String) : ProviderDetailSetting
    data class Endpoint(val url: String, val appendVersion: Boolean, val userAgent: String) : ProviderDetailSetting
    data class Enabled(val value: Boolean) : ProviderDetailSetting
    data class Azure(val value: Boolean) : ProviderDetailSetting
    data class Responses(val value: Boolean) : ProviderDetailSetting
    data class ImageEndpoint(val value: ImageEndpointMode) : ProviderDetailSetting

    fun applyingTo(source: ProviderInstance): ProviderInstance = when (this) {
        is Label -> source.copy(label = text)
        // Stored without the white space at the ends, as the setup form stores the same field.
        is Endpoint -> source.copy(customBaseURL = url.trim().takeUnless(String::isEmpty),
            appendV1Suffix = appendVersion, customUserAgent = userAgent.trim().takeUnless(String::isEmpty))
        is Enabled -> source.copy(isEnabled = value)
        is Azure -> if (source.supportsAzureMode) source.copy(azureMode = value) else source
        is Responses -> if (source.providerType == ProviderType.openAI && source.credentialType == ProviderCredential.apiKey)
            source.copy(useResponsesAPI = value) else source
        is ImageEndpoint -> if (source.supportsImageEndpointSetting)
            source.copy(imageEndpointMode = value,
                imageEndpointResolved = if (value == ImageEndpointMode.auto) source.imageEndpointResolved else null)
            else source
    }

    /** Writes the change to the provider [id]; true when something was written (it was there and it changed). */
    fun commit(id: String, read: (String) -> ProviderInstance?, write: (ProviderInstance) -> Unit): Boolean {
        val current = read(id) ?: return false
        val updated = applyingTo(current)
        if (current == updated) return false
        write(updated)
        return true
    }

    companion object {
        fun manualToken(text: String): String = text.replace(Regex("\\s+"), "")
    }
}

/**
 * Why a custom API base cannot be saved as typed, or null: once trimmed, a text that is not blank must be an address
 * the HTTP client itself takes (OkHttp's own parser: http or https with a host; it accepts underscore hosts and
 * encodes what a path or query needs). A blank field means the provider's default address.
 */
internal fun endpointUrlProblem(text: String): Int? {
    val trimmed = text.trim()
    if (trimmed.isEmpty()) return null
    return if (trimmed.toHttpUrlOrNull() != null) null else R.string.provider_detail_url_invalid
}
