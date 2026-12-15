package com.usesenko.app.auth

import android.content.Context
import android.content.Intent
import android.content.SharedPreferences
import android.net.Uri
import android.util.Log
import com.usesenko.app.data.model.ProviderInstance
import com.usesenko.app.data.model.ProviderType
import com.usesenko.app.util.EncryptedPrefsFactory
import java.security.MessageDigest
import java.security.SecureRandom
import java.util.Base64
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicBoolean
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.RequestBody.Companion.toRequestBody
import org.json.JSONObject

abstract class OAuthManager(protected val context: Context, protected val instanceId: String) {
    abstract val authURL: String
    abstract val tokenURL: String
    abstract val clientId: String
    abstract val clientSecret: String?
    abstract val callbackPort: Int
    abstract val redirectPath: String
    abstract val scopes: String
    open val redirectUri: String get() = "http://localhost:$callbackPort$redirectPath"
    private var verifier = ""
    private var expectedState: String? = null
    private var callbackServer: OAuthCallbackServer? = null

    private fun randomBytes(size: Int) = ByteArray(size).also { SecureRandom().nextBytes(it) }
    private fun url64(bytes: ByteArray) = Base64.getUrlEncoder().withoutPadding().encodeToString(bytes)
    private fun challenge(value: String) = url64(MessageDigest.getInstance("SHA-256").digest(value.toByteArray(Charsets.US_ASCII)))
    protected fun generatePKCE(): Pair<String, String> = generatePKCE(64)
    protected fun generatePKCE(byteLength: Int): Pair<String, String> = url64(randomBytes(byteLength)).let { it to challenge(it) }
    protected fun generateHexPKCE(): Pair<String, String> = randomBytes(32).joinToString("") { "%02x".format(it) }.let { it to challenge(it) }
    protected fun generateState(): String = url64(randomBytes(32))
    open fun generateAndSavePKCE(): Pair<String, String> = generatePKCE().also { verifier = it.first }
    open fun generateAndSaveState(): String = generateState().also { expectedState = it }
    open fun buildAuthorizationUrl(): String {
        val pkce = generateAndSavePKCE()
        val state = generateAndSaveState()
        return Uri.parse(authURL).buildUpon()
            .appendQueryParameter("client_id", clientId).appendQueryParameter("redirect_uri", redirectUri)
            .appendQueryParameter("response_type", "code").appendQueryParameter("scope", scopes)
            .appendQueryParameter("state", state).appendQueryParameter("code_challenge", pkce.second)
            .appendQueryParameter("code_challenge_method", "S256").build().toString()
    }
    suspend fun startLogin(onComplete: (Boolean) -> Unit) {
        val completed = AtomicBoolean(false)
        lateinit var server: OAuthCallbackServer
        var loginState: String? = null
        server = OAuthCallbackServer(callbackPort) { code, state ->
            if (completed.compareAndSet(false, true)) CoroutineScope(Dispatchers.IO).launch {
                val success = if (state == null || state != loginState) {
                    Log.w("OAuthManager", "State mismatch"); false
                } else exchangeCode(code)
                server.stop()
                withContext(Dispatchers.Main) { onComplete(success) }
            }
        }
        callbackServer?.stop()
        callbackServer = server
        server.start()
        try {
            val url = buildAuthorizationUrl()
            loginState = expectedState
            withContext(Dispatchers.Main) { context.startActivity(Intent(Intent.ACTION_VIEW, Uri.parse(url)).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)) }
        } catch (error: Throwable) { server.stop(); throw error }
    }
    protected open fun buildTokenParams(code: String): Map<String, String> = linkedMapOf(
        "grant_type" to "authorization_code", "code" to code, "redirect_uri" to redirectUri,
        "client_id" to clientId, "code_verifier" to verifier,
    ).also { params -> clientSecret?.let { params["client_secret"] = it } }
    private fun request(parameters: Map<String, String>): Request = Request.Builder().url(tokenURL).post(
        parameters.entries.joinToString("&") { "${Uri.encode(it.key)}=${Uri.encode(it.value)}" }
            .toRequestBody("application/x-www-form-urlencoded".toMediaType())
    ).build()
    private fun saveTokens(json: JSONObject) {
        val lifetime = json.optLong("expires_in", 0)
        if (lifetime > 0) json.put("expire_at", System.currentTimeMillis() + lifetime * 1000)
        saveOAuthString("tokens", json.toString())
    }
    suspend fun exchangeCode(code: String): Boolean = withContext(Dispatchers.IO) {
        try {
            httpClient.newCall(request(buildTokenParams(code))).execute().use { response ->
                if (!response.isSuccessful) {
                    Log.e("OAuthManager", "Token exchange failed: ${response.code} bodyLen=${com.usesenko.app.provider.FailureText.read(response).length}")
                    false
                } else {
                    val tokens = JSONObject(response.body?.string().orEmpty())
                    saveTokens(tokens)
                    onTokensReceived(tokens)
                    true
                }
            }
        } catch (error: Exception) { Log.e("OAuthManager", "Token exchange error", error); false }
    }
    suspend open fun refreshToken(): Boolean = withContext(Dispatchers.IO) {
        val stored = loadStoredTokens() ?: return@withContext false
        val refresh = stored.optString("refresh_token", "").takeIf { it.isNotEmpty() } ?: return@withContext false
        try {
            val parameters = linkedMapOf("grant_type" to "refresh_token", "refresh_token" to refresh, "client_id" to clientId)
            clientSecret?.let { parameters["client_secret"] = it }
            httpClient.newCall(request(parameters)).execute().use { response ->
                // A refusal is read bounded: only its OAuth error code is looked at.
                val raw = if (response.isSuccessful) response.body?.string().orEmpty() else com.usesenko.app.provider.FailureText.read(response)
                if (!response.isSuccessful) {
                    Log.e("OAuthManager", "Token refresh failed: ${response.code}")
                    clearRevokedRefreshCredential(response.code, raw)
                    false
                } else {
                    val tokens = JSONObject(raw)
                    if (!tokens.has("refresh_token")) tokens.put("refresh_token", refresh)
                    saveTokens(tokens)
                    true
                }
            }
        } catch (error: Exception) { Log.e("OAuthManager", "Token refresh error", error); false }
    }
    protected fun clearRevokedRefreshCredential(responseCode: Int, responseBody: String) {
        if (responseCode in setOf(400, 401) && runCatching { JSONObject(responseBody).optString("error") }.getOrNull() == "invalid_grant") logout()
    }
    suspend open fun validAccessToken(): String? {
        loadManualBearerToken()?.takeIf { it.isNotEmpty() }?.let { return it }
        val tokens = loadStoredTokens() ?: return null
        val expiry = tokens.optLong("expire_at", 0)
        val now = System.currentTimeMillis()
        if (expiry > 0 && expiry - now < 4L * 60 * 60 * 1000) {
            if (refreshToken()) return loadStoredTokens()?.optString("access_token", "")?.takeIf { it.isNotEmpty() }
            if (loadStoredTokens() == null) return null
            if (expiry > now) return tokens.optString("access_token", "").takeIf { it.isNotEmpty() }
            Log.w("OAuthManager", "Token expired and refresh failed — retaining credentials for retry")
            return null
        }
        return tokens.optString("access_token", "").takeIf { it.isNotEmpty() }
    }
    fun isAuthenticated(): Boolean = !loadManualBearerToken().isNullOrEmpty() || !loadStoredTokens()?.optString("access_token", "").isNullOrEmpty()
    fun logout() { getEncryptedPrefs().edit().remove(key("tokens")).remove(key("manual_bearer_token")).apply() }
    private fun key(name: String) = "oauth_${name}_$instanceId"
    protected fun loadStoredTokens(): JSONObject? = loadOAuthString("tokens")?.let { runCatching { JSONObject(it) }.getOrNull() }
    protected fun saveOAuthString(key: String, value: String) { getEncryptedPrefs().edit().putString(key(key), value).apply() }
    protected fun loadOAuthString(key: String): String? = getEncryptedPrefs().getString(key(key), null)
    fun saveManualBearerToken(token: String) = saveOAuthString("manual_bearer_token", token)
    fun loadManualBearerToken(): String? = loadOAuthString("manual_bearer_token")
    fun deleteManualBearerToken() { getEncryptedPrefs().edit().remove(key("manual_bearer_token")).apply() }
    fun exportStoredTokensJson(): String? = loadOAuthString("tokens")
    fun importStoredTokensJson(json: String) { runCatching { JSONObject(json) }.getOrNull()?.let { saveOAuthString("tokens", normalizeImportedTokens(it).toString()) } }
    // Backups made on iOS use camelCase names and count the expiry in seconds from 2001.
    private fun normalizeImportedTokens(tokens: JSONObject): JSONObject {
        val names = mapOf("accessToken" to "access_token", "refreshToken" to "refresh_token", "idToken" to "id_token",
            "expireDate" to "expire_at", "lastRefresh" to "last_refresh", "accountId" to "account_id",
            "planType" to "plan_type", "tokenEndpoint" to "token_endpoint")
        if (names.keys.none(tokens::has)) return tokens
        val result = JSONObject()
        for (name in tokens.keys()) {
            val mapped = names[name] ?: name
            val value = tokens.get(name)
            result.put(mapped, if (mapped == "expire_at" && value is Number) value.toDouble().let { stamp ->
                if (stamp < 2_000_000_000) (stamp * 1000).toLong() + 978_307_200_000L else stamp.toLong()
            } else value)
        }
        return result
    }
    fun exportOAuthString(key: String): String? = loadOAuthString(key)
    fun importOAuthString(key: String, value: String) = saveOAuthString(key, value)
    protected open fun getEncryptedPrefs(): SharedPreferences = EncryptedPrefsFactory.safeCreate(context, "oauth_prefs")
    protected open suspend fun onTokensReceived(json: JSONObject) = Unit

    companion object {
        internal val httpClient = OkHttpClient.Builder().connectTimeout(15, TimeUnit.SECONDS).readTimeout(15, TimeUnit.SECONDS)
            .addNetworkInterceptor(com.usesenko.app.network.CredentialRedirects.Guard).build()
        /** A token endpoint's answer as a log line or an error may hold it: the provider answer mask, cut at [maxLen]. */
        fun sanitizeBody(body: String, maxLen: Int = 300): String {
            val shown = com.usesenko.app.util.SecretRedaction.errorAnswer(body, maxLen)
            return if (body.length > maxLen) shown + "…(${body.length} chars)" else shown
        }
        fun requireMatchingState(received: String?, expected: String?) {
            if (received == null || expected == null || received != expected) throw Exception("The sign-in response didn't match this request. Try again.")
        }
        fun tokenExchangeFailure(responseCode: Int, body: String): Exception {
            val json = runCatching { JSONObject(body) }.getOrNull()
            val error = json?.opt("error")
            val message = when (error) {
                is JSONObject -> error.optString("message", "")
                else -> json?.optString("error_description", "")?.takeIf { it.isNotEmpty() } ?: (error as? String).orEmpty()
            }.orEmpty()
            return Exception("Sign-in failed (HTTP $responseCode)" + if (message.isEmpty()) "." else ": ${com.usesenko.app.util.SecretRedaction.errorAnswer(message, 160)}")
        }
        fun hasStoredCredential(context: Context, instanceId: String): Boolean {
            val prefs = EncryptedPrefsFactory.safeCreate(context, "oauth_prefs")
            return !prefs.getString("oauth_tokens_$instanceId", null).isNullOrEmpty() || !prefs.getString("oauth_manual_bearer_token_$instanceId", null).isNullOrEmpty()
        }
        /** Whether [type] has a credential manager ([forInstance] is not null), so a sign-in or a manual token can be stored. */
        fun hasCredentialManager(type: ProviderType): Boolean =
            type == ProviderType.anthropic || type == ProviderType.openAI || type == ProviderType.xAI || type == ProviderType.kimiCode

        fun forInstance(context: Context, instance: ProviderInstance): OAuthManager? = when (instance.providerType) {
            ProviderType.anthropic -> ClaudeOAuthManager(context, instance.id)
            ProviderType.openAI -> OpenAIOAuthManager(context, instance.id)
            ProviderType.xAI -> XAIOAuthManager(context, instance.id)
            ProviderType.kimiCode -> KimiOAuthManager(context, instance.id)
            else -> null
        }
    }
}
