package com.usesenko.app.auth

import org.json.JSONObject

/** Wire values for device authorization and the token polling state machine. */
object KimiDeviceFlow {
    const val AUTH_HOST = "https://auth.kimi.com"
    const val DEVICE_AUTHORIZATION_URL = "$AUTH_HOST/api/oauth/device_authorization"
    const val TOKEN_URL = "$AUTH_HOST/api/oauth/token"
    const val CODING_API_BASE = "https://api.kimi.com/coding"
    data class DeviceAuthorization(
        val deviceCode: String, val userCode: String, val verificationUri: String,
        val verificationUriComplete: String?, val expiresInSeconds: Long, val intervalSeconds: Long,
    ) { val openUrl: String get() = verificationUriComplete ?: verificationUri }
    sealed class PollResult {
        data class Success(val accessToken: String, val refreshToken: String?, val expiresInSeconds: Long?) : PollResult()
        object Pending : PollResult()
        object SlowDown : PollResult()
        data class Denied(val description: String) : PollResult()
        data class Expired(val description: String) : PollResult()
        data class Fatal(val description: String) : PollResult()
    }
    private fun JSONObject.text(key: String): String? = optString(key, "").takeIf { it.isNotEmpty() }
    private fun JSONObject.positive(key: String): Long? = optLong(key, 0).takeIf { it > 0 }
    fun parseDeviceAuthorization(json: JSONObject): DeviceAuthorization? {
        return DeviceAuthorization(
        json.text("device_code") ?: return null,
        json.text("user_code") ?: return null,
        json.text("verification_uri") ?: json.text("verification_url") ?: return null,
        json.text("verification_uri_complete"),
        json.positive("expires_in") ?: 900,
        json.positive("interval") ?: 5,
        )
    }
    fun classifyPoll(json: JSONObject, httpOK: Boolean): PollResult {
        val access = json.text("access_token")
        if (httpOK && access != null) return PollResult.Success(access, json.text("refresh_token"), json.positive("expires_in"))
        val error = json.text("error") ?: "unknown_error"
        val description = json.text("error_description") ?: error
        return when (error) {
            "authorization_pending" -> PollResult.Pending
            "slow_down" -> PollResult.SlowDown
            "access_denied" -> PollResult.Denied(description)
            "expired_token" -> PollResult.Expired(description)
            else -> PollResult.Fatal(description)
        }
    }
    fun bumpedInterval(currentSeconds: Long): Long = currentSeconds + 5
    fun shouldDeleteAfterInvalidGrant(staleRefreshToken: String, currentStoredRefreshToken: String?): Boolean =
        currentStoredRefreshToken == null || currentStoredRefreshToken == staleRefreshToken
}
