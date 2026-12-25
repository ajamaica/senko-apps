package com.usesenko.app.managed

import kotlinx.serialization.SerialName
import kotlinx.serialization.Serializable

@Serializable data class SenkoAuthConfig(
    val enabled: Boolean = false,
    val mode: String = "oidc",
    val issuer: String? = null,
    @SerialName("authorization_endpoint") val authorizationEndpoint: String? = null,
    @SerialName("token_endpoint") val tokenEndpoint: String? = null,
    @SerialName("client_ids") val clientIds: Map<String, String> = emptyMap(),
    val scopes: List<String> = emptyList(),
) {
    fun isUsable(): Boolean = enabled && (mode == "guest" || isOidcUsable())
    private fun isOidcUsable(): Boolean = mode == "oidc" && !clientIds["android"].isNullOrBlank() &&
        listOf(issuer, authorizationEndpoint, tokenEndpoint).all { value ->
            value != null && runCatching { java.net.URI(value).let { it.scheme == "https" && !it.host.isNullOrBlank() && it.userInfo == null } }.getOrDefault(false)
        } && "openid" in scopes
}
@Serializable data class SenkoModel(
    val id: String, val name: String,
    @SerialName("context_window") val contextWindow: Int,
    @SerialName("max_output_tokens") val maxOutputTokens: Int,
)
@Serializable data class SenkoLimits(
    @SerialName("daily_tokens") val dailyTokens: Long,
    @SerialName("max_output_tokens") val maxOutputTokens: Int,
)
@Serializable data class SenkoMediaModel(val id: String, val name: String)
@Serializable data class SenkoMedia(val image: SenkoMediaModel? = null, val voice: SenkoMediaModel? = null)
@Serializable data class SenkoBootstrap(
    @SerialName("schema_version") val schemaVersion: Int,
    @SerialName("config_version") val configVersion: String,
    @SerialName("default_model") val defaultModel: String,
    val media: SenkoMedia? = null,
    val models: List<SenkoModel>, val capabilities: Map<String, Boolean>, val limits: SenkoLimits,
)
@Serializable data class SenkoAccount(val id: String, val status: String)
@Serializable data class SenkoUsage(
    @SerialName("limit_tokens") val limitTokens: Long,
    @SerialName("used_tokens") val usedTokens: Long,
    @SerialName("reserved_tokens") val reservedTokens: Long,
    @SerialName("remaining_tokens") val remainingTokens: Long,
    @SerialName("resets_at") val resetsAt: String,
)
@Serializable internal data class SenkoTokens(
    @SerialName("access_token") val accessToken: String,
    @SerialName("refresh_token") val refreshToken: String? = null,
    @SerialName("expires_in") val expiresIn: Long,
    @SerialName("token_type") val tokenType: String,
    val attested: Boolean? = null,
)
@Serializable internal data class StoredSenkoSession(
    val accessToken: String, val refreshToken: String?, val expiresAt: Long,
    val tokenEndpoint: String, val clientId: String, val apiBaseUrl: String,
    val mode: String = "oidc",
    /** Guest sessions verified by Play Integrity; null for sessions from older versions. */
    val attested: Boolean? = null,
    /** A random local name for this session, kept across token refreshes. It is never sent anywhere. */
    val accountKey: String? = null,
)

/** Only these verified, first-party origin moves may preserve a stored session. */
private val legacySenkoBackends = setOf(
    "https://senko-api-staging-production.up.railway.app",
    "https://api.usesenko.com",
)

internal fun StoredSenkoSession.forBackend(destination: String): StoredSenkoSession? {
    if (apiBaseUrl == destination) return this
    if (apiBaseUrl !in legacySenkoBackends ||
        destination != "https://api.senko.computer") return null
    return copy(apiBaseUrl = destination,
        tokenEndpoint = if (mode == "guest") "$destination/v1/auth/guest/refresh" else tokenEndpoint)
}

@Serializable data class SenkoUsageWindow(
    @SerialName("used_percent") val usedPercent: Double,
    @SerialName("resets_at") val resetsAt: String? = null,
)
@Serializable data class SenkoUsageWindows(
    @SerialName("five_hour") val fiveHour: SenkoUsageWindow,
    val weekly: SenkoUsageWindow,
)
