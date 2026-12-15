package com.usesenko.app.auth

import android.content.Context
import com.usesenko.app.BuildConfig
import com.usesenko.app.data.repository.ProviderRepository
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import okhttp3.Request
import org.json.JSONObject

class ClaudeOAuthManager(context: Context, instanceId: String) : OAuthManager(context, instanceId) {
    override val authURL = "https://claude.ai/oauth/authorize"
    override val tokenURL = "https://console.anthropic.com/v1/oauth/token"
    override val clientId = "9d1c250a-e61b-44d9-88ed-5944d1962f5e"
    override val clientSecret: String? = null
    override val callbackPort = 54545
    override val redirectPath = "/callback"
    override val scopes = "org:create_api_key user:profile user:inference"
    enum class RefreshOutcome { SUCCESS, INVALID_GRANT, TRANSIENT, NO_TOKEN }
    override fun generateAndSavePKCE(): Pair<String, String> = generatePKCE(96).also { saveOAuthString("verifier", it.first) }
    override fun generateAndSaveState(): String = generateState().also { saveOAuthString("state", it) }
    suspend fun performLogin(context: Context): String {
        val url = buildAuthorizationUrl()
        val (code, state) = VendorOAuth.callback(context, callbackPort, url)
        requireMatchingState(state, loadOAuthString("state"))
        return withContext(Dispatchers.IO) {
            val body = JSONObject().put("grant_type", "authorization_code").put("client_id", clientId).put("code", code)
                .put("redirect_uri", redirectUri)
                .put("code_verifier", loadOAuthString("verifier").orEmpty()).put("state", state)
            httpClient.newCall(Request.Builder().url(tokenURL).post(VendorOAuth.json(body)).build()).execute().use { response ->
                val raw = response.body?.string().orEmpty()
                if (!response.isSuccessful) throw tokenExchangeFailure(response.code, raw)
                val tokens = JSONObject(raw)
                val access = VendorOAuth.text(tokens, "access_token") ?: throw Exception("No access_token in response")
                VendorOAuth.save(this@ClaudeOAuthManager, tokens)
                access
            }
        }
    }
    override suspend fun refreshToken(): Boolean = refreshTokenClassified() == RefreshOutcome.SUCCESS
    suspend fun refreshTokenClassified(): RefreshOutcome = RefreshOutcome.valueOf(VendorOAuth.refresh(this, "Claude", instanceId).name)
    override suspend fun validAccessToken(): String? = VendorOAuth.valid(this, { VendorOAuth.Refresh.valueOf(refreshTokenClassified().name) })
    companion object {
        val ANTHROPIC_OAUTH_IDENTIFIER_PROMPT: String get() = BuildConfig.ANTHROPIC_OAUTH_IDENTIFIER_PROMPT.also { check(it.isNotEmpty()) { "ANTHROPIC_OAUTH_IDENTIFIER_PROMPT is not configured. Copy app/provider-customization.properties.example to app/provider-customization.properties and set ANTHROPIC_OAUTH_IDENTIFIER_PROMPT before using Claude OAuth." } }
        suspend fun login(context: Context, instanceId: String, providerRepository: ProviderRepository): String =
            ClaudeOAuthManager(context, instanceId).performLogin(context).also { providerRepository.saveApiKey(instanceId, it) }
    }
}
