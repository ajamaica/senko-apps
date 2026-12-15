package com.usesenko.app.provider.openai

import com.usesenko.app.data.model.LLMError
import okhttp3.HttpUrl.Companion.toHttpUrlOrNull

/** Routes stay on the configured authority; model and overrides are read for each call. */
internal class OpenAIEndpoints(
    private val base: String,
    private val azure: Boolean,
    private val azureBase: String?,
) {
    fun hostRoot(path: String): String? {
        val url = base.toHttpUrlOrNull() ?: return null
        val parts = path.split('?', limit = 2)
        return url.newBuilder().encodedPath(parts.first()).encodedQuery(parts.getOrNull(1))
            .fragment(null).build().toString()
    }

    fun modeled(path: String, model: String, override: String?): String {
        // An explicit override wins even when its invalid base forces the fallback.
        if (override?.startsWith('/') == true) return hostRoot(override) ?: base + path
        return if (azure) deployment(path, model) ?: base + path else base + path
    }

    fun passthrough(endpoint: String?, override: String?): String = when {
        endpoint == null -> if (override?.startsWith('/') == true) {
            hostRoot(override) ?: "$base/chat/completions"
        } else "$base/chat/completions"
        endpoint.startsWith('/') -> hostRoot(endpoint)
            ?: throw LLMError.ProviderError("Invalid passthrough endpoint: $endpoint")
        else -> "$base/${endpoint.trimStart('/')}"
    }

    private fun deployment(path: String, model: String): String? {
        val raw = azureBase?.trim()?.takeIf(String::isNotEmpty) ?: return null
        val root = raw.substringBefore('?').trimEnd('/')
            .removeSuffix("/v1").trimEnd('/').removeSuffix("/openai").trimEnd('/')
        val query = raw.indexOf('?').takeIf { it >= 0 }?.let(raw::substring).orEmpty()
        return "$root/openai/deployments/$model/${path.removePrefix("/")}$query"
    }
}
