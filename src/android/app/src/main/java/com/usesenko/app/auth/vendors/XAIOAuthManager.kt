package com.usesenko.app.auth

import android.content.Context
import android.net.Uri
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import okhttp3.Request
import org.json.JSONObject

class XAIOAuthManager(context: Context, instanceId: String) : OAuthManager(context, instanceId) {
    override val authURL = "https://auth.x.ai/oauth/authorize"
    override val tokenURL = "https://auth.x.ai/oauth/token"
    override val clientId = CLIENT_ID
    override val clientSecret: String? = null
    override val callbackPort = LOOPBACK_PORT
    override val redirectPath = LOOPBACK_PATH
    override val scopes = "openid profile email offline_access grok-cli:access api:access"
    // Sent as redirect_uri and must be exactly this string: 127.0.0.1, not the base class's localhost.
    override val redirectUri = "http://127.0.0.1:$LOOPBACK_PORT$LOOPBACK_PATH"
    override fun generateAndSavePKCE(): Pair<String, String> = generateHexPKCE().also {
        saveOAuthString("verifier", it.first); saveOAuthString("challenge", it.second)
    }
    override fun buildTokenParams(code: String): Map<String, String> = linkedMapOf(
        "grant_type" to "authorization_code", "code" to code, "redirect_uri" to redirectUri, "client_id" to clientId,
        "code_verifier" to loadOAuthString("verifier").orEmpty(), "code_challenge" to loadOAuthString("challenge").orEmpty(),
        "code_challenge_method" to "S256",
    )
    private fun trusted(endpoint: String) {
        val uri = java.net.URI(endpoint)
        require(uri.scheme.equals("https", true) && uri.userInfo == null && uri.host?.lowercase()?.endsWith(".x.ai") == true) {
            "Untrusted xAI OAuth endpoint"
        }
    }
    private fun endpoints(): Pair<String, String> {
        val savedAuth = loadOAuthString("auth_endpoint")
        val savedToken = loadOAuthString("token_endpoint")
        if (!savedAuth.isNullOrEmpty() && !savedToken.isNullOrEmpty()) {
            trusted(savedAuth); trusted(savedToken)
            return savedAuth to savedToken
        }
        val request = Request.Builder().url(DISCOVERY_URL).get().build()
        val discovery = httpClient.newCall(request).execute().use { response ->
            check(response.isSuccessful) { "xAI OIDC discovery failed: HTTP ${response.code}" }
            JSONObject(response.body?.string().orEmpty())
        }
        val auth = VendorOAuth.text(discovery, "authorization_endpoint")
        val token = VendorOAuth.text(discovery, "token_endpoint")
        check(auth != null && token != null) { "xAI OIDC discovery missing endpoints" }
        trusted(auth); trusted(token)
        saveOAuthString("auth_endpoint", auth); saveOAuthString("token_endpoint", token)
        return auth to token
    }
    override suspend fun onTokensReceived(json: JSONObject) {
        runCatching { endpoints() }
    }
    override suspend fun refreshToken(): Boolean = withContext(Dispatchers.IO) {
        val stored = loadStoredTokens() ?: return@withContext false
        val refresh = VendorOAuth.text(stored, "refresh_token") ?: return@withContext false
        try {
            val endpoint = endpoints().second
            val params = linkedMapOf("grant_type" to "refresh_token", "refresh_token" to refresh, "client_id" to clientId)
            httpClient.newCall(Request.Builder().url(endpoint).post(VendorOAuth.form(params)).build()).execute().use { response ->
                val raw = if (response.isSuccessful) response.body?.string().orEmpty() else com.usesenko.app.provider.FailureText.read(response)
                if (!response.isSuccessful) { clearRevokedRefreshCredential(response.code, raw); false }
                else {
                    val tokens = JSONObject(raw)
                    if (!tokens.has("refresh_token")) tokens.put("refresh_token", refresh)
                    VendorOAuth.save(this@XAIOAuthManager, tokens)
                    onTokensReceived(tokens)
                    true
                }
            }
        } catch (_: Exception) { false }
    }
    suspend fun performLogin(context: Context): String {
        val (auth, endpoint) = withContext(Dispatchers.IO) { endpoints() }
        val pkce = generateAndSavePKCE()
        val state = generateState().also { saveOAuthString("state", it) }
        val nonce = generateState()
        val url = Uri.parse(auth).buildUpon().appendQueryParameter("response_type", "code").appendQueryParameter("client_id", clientId)
            .appendQueryParameter("redirect_uri", redirectUri).appendQueryParameter("scope", scopes).appendQueryParameter("state", state)
            .appendQueryParameter("nonce", nonce).appendQueryParameter("code_challenge", pkce.second).appendQueryParameter("code_challenge_method", "S256")
            .appendQueryParameter("plan", "generic").appendQueryParameter("referrer", "senko").build().toString()
        val (code, returnedState) = VendorOAuth.callback(context, callbackPort, url, cancelMessage = "xAI OAuth callback cancelled")
        if (returnedState == null || returnedState != state) throw Exception("xAI OAuth state mismatch — possible CSRF, refusing to exchange")
        return withContext(Dispatchers.IO) {
            httpClient.newCall(Request.Builder().url(endpoint).post(VendorOAuth.form(buildTokenParams(code))).build()).execute().use { response ->
                if (!response.isSuccessful) throw tokenExchangeFailure(response.code, com.usesenko.app.provider.FailureText.read(response))
                val raw = response.body?.string().orEmpty()
                val tokens = JSONObject(raw)
                val access = VendorOAuth.text(tokens, "access_token") ?: throw Exception("xAI token exchange: no access_token in response")
                VendorOAuth.save(this@XAIOAuthManager, tokens)
                onTokensReceived(tokens)
                access
            }
        }
    }
    companion object {
        private const val CLIENT_ID = "b1a00492-073a-47ea-816f-4c329264a828"
        private const val LOOPBACK_PORT = 56121
        private const val LOOPBACK_PATH = "/callback"
        private const val DISCOVERY_URL = "https://auth.x.ai/.well-known/openid-configuration"
        suspend fun login(context: Context, instanceId: String, providerRepository: com.usesenko.app.data.repository.ProviderRepository): String =
            XAIOAuthManager(context, instanceId).performLogin(context).also { providerRepository.saveApiKey(instanceId, it) }
    }
}
