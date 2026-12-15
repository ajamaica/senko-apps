package com.usesenko.app.auth

import android.content.Context
import com.usesenko.app.data.repository.ProviderRepository
import java.util.UUID
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.delay
import kotlinx.coroutines.withContext
import okhttp3.Request
import org.json.JSONObject

class KimiOAuthManager(context: Context, instanceId: String) : OAuthManager(context, instanceId) {
    override val authURL = KimiDeviceFlow.AUTH_HOST
    override val tokenURL = KimiDeviceFlow.TOKEN_URL
    override val clientId: String get() = runCatching {
        context.packageManager.getApplicationInfo(context.packageName, android.content.pm.PackageManager.GET_META_DATA)
            .metaData?.getString("KimiOAuthClientID")
    }.getOrNull() ?: OFFICIAL_CLIENT_ID
    override val clientSecret: String? = null
    override val callbackPort = 0
    override val redirectPath = ""
    override val scopes = ""
    val isLoginAvailable: Boolean get() = clientId.isNotEmpty()
    enum class RefreshOutcome { SUCCESS, INVALID_GRANT, TRANSIENT, NO_TOKEN }
    suspend fun requestDeviceAuthorization(): KimiDeviceFlow.DeviceAuthorization = withContext(Dispatchers.IO) {
        if (!isLoginAvailable) throw Exception("Kimi login unavailable — client id override is empty")
        val request = Request.Builder().url(KimiDeviceFlow.DEVICE_AUTHORIZATION_URL)
            .post(VendorOAuth.form(linkedMapOf("client_id" to clientId))).build()
        httpClient.newCall(request).execute().use { response ->
            val json = runCatching { JSONObject(response.body?.string().orEmpty()) }.getOrElse { JSONObject() }
            if (!response.isSuccessful) throw Exception("Kimi device authorization failed: ${com.usesenko.app.provider.FailureText.message(json.toString(), com.usesenko.app.provider.FailureText.Shape.OAUTH) ?: "HTTP ${response.code}"}")
            KimiDeviceFlow.parseDeviceAuthorization(json) ?: throw Exception("Kimi device authorization response missing required fields")
        }
    }
    suspend fun pollForToken(auth: KimiDeviceFlow.DeviceAuthorization): String = withContext(Dispatchers.IO) {
        val deadline = System.currentTimeMillis() + auth.expiresInSeconds * 1000
        var interval = auth.intervalSeconds
        while (System.currentTimeMillis() < deadline) {
            delay(interval * 1000)
            val request = Request.Builder().url(tokenURL).post(VendorOAuth.form(linkedMapOf(
                "grant_type" to "urn:ietf:params:oauth:grant-type:device_code", "device_code" to auth.deviceCode, "client_id" to clientId,
            ))).build()
            val result = httpClient.newCall(request).execute().use { response ->
                KimiDeviceFlow.classifyPoll(runCatching { JSONObject(response.body?.string().orEmpty()) }.getOrElse { JSONObject() }, response.isSuccessful)
            }
            when (result) {
                is KimiDeviceFlow.PollResult.Success -> {
                    val tokens = JSONObject().put("access_token", result.accessToken)
                    result.refreshToken?.let { tokens.put("refresh_token", it) }
                    result.expiresInSeconds?.let { tokens.put("expire_at", System.currentTimeMillis() + it * 1000) }
                    tokens.put("device_id", UUID.randomUUID().toString()).put("last_refresh", System.currentTimeMillis())
                    importStoredTokensJson(tokens.toString())
                    return@withContext result.accessToken
                }
                KimiDeviceFlow.PollResult.Pending -> Unit
                KimiDeviceFlow.PollResult.SlowDown -> interval = KimiDeviceFlow.bumpedInterval(interval)
                is KimiDeviceFlow.PollResult.Denied -> throw Exception("Kimi login denied: ${com.usesenko.app.util.SecretRedaction.errorAnswer(result.description, com.usesenko.app.provider.FailureText.SHOWN)}")
                is KimiDeviceFlow.PollResult.Expired -> throw Exception("Kimi login code expired: ${com.usesenko.app.util.SecretRedaction.errorAnswer(result.description, com.usesenko.app.provider.FailureText.SHOWN)}")
                is KimiDeviceFlow.PollResult.Fatal -> throw Exception("Kimi login failed: ${com.usesenko.app.util.SecretRedaction.errorAnswer(result.description, com.usesenko.app.provider.FailureText.SHOWN)}")
            }
        }
        throw Exception("Kimi login timed out")
    }
    suspend fun performDeviceLogin(onDeviceCode: (KimiDeviceFlow.DeviceAuthorization) -> Unit): String {
        val authorization = requestDeviceAuthorization()
        withContext(Dispatchers.Main) { onDeviceCode(authorization) }
        return pollForToken(authorization)
    }
    suspend fun refreshTokenClassified(): RefreshOutcome = RefreshOutcome.valueOf(VendorOAuth.refresh(this, "Kimi", instanceId).name)
    override suspend fun validAccessToken(): String? = VendorOAuth.valid(this, { VendorOAuth.Refresh.valueOf(refreshTokenClassified().name) }, kimi = true)
    companion object {
        const val OFFICIAL_CLIENT_ID = "17e5f671-d194-4dfb-9706-5516cb48c098"
        suspend fun login(context: Context, instanceId: String, providerRepository: ProviderRepository, onDeviceCode: (KimiDeviceFlow.DeviceAuthorization) -> Unit): String =
            KimiOAuthManager(context, instanceId).performDeviceLogin(onDeviceCode).also { providerRepository.saveApiKey(instanceId, it) }
    }
}
