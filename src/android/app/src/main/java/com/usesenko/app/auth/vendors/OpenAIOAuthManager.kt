package com.usesenko.app.auth

import android.content.Context
import android.net.Uri
import com.usesenko.app.data.repository.ProviderRepository
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import okhttp3.Request
import org.json.JSONObject

class OAuthNetworkUnreachableException(cause: Throwable) : Exception(cause.message, cause)
class OpenAIOAuthManager(context: Context, instanceId: String) : OAuthManager(context, instanceId) {
    override val authURL = "https://auth.openai.com/oauth/authorize"
    override val tokenURL = "https://auth.openai.com/oauth/token"
    override val clientId = "app_EMoamEEZ73f0CkXaXp7hrann"
    override val clientSecret: String? = null
    override val callbackPort = 1455
    override val redirectPath = "/auth/callback"
    override val scopes = "openid profile email offline_access"
    override fun buildAuthorizationUrl(): String {
        val pkce = generatePKCE()
        saveOAuthString("verifier", pkce.first)
        val state = generateState()
        return Uri.parse(authURL).buildUpon().appendQueryParameter("client_id", clientId).appendQueryParameter("redirect_uri", redirectUri)
            .appendQueryParameter("response_type", "code").appendQueryParameter("scope", scopes).appendQueryParameter("state", state)
            .appendQueryParameter("code_challenge", pkce.second).appendQueryParameter("code_challenge_method", "S256")
            .appendQueryParameter("codex_cli_simplified_flow", "true").appendQueryParameter("originator", "codex_cli_rs")
            .appendQueryParameter("id_token_add_organizations", "true").build().toString()
    }
    var accountId: String?
        get() = loadOAuthString("account_id")
        private set(value) { if (value != null) saveOAuthString("account_id", value) }
    override suspend fun onTokensReceived(json: JSONObject) {
        VendorOAuth.claims(json.optString("id_token"))?.let { claims ->
            VendorOAuth.text(claims, "chatgpt_account_id")?.let { accountId = it }
        }
    }
    suspend fun performLogin(context: Context): String {
        val url = buildAuthorizationUrl()
        val expected = Uri.parse(url).getQueryParameter("state")
        val (code, state) = VendorOAuth.callback(context, callbackPort, url)
        requireMatchingState(state, expected)
        return withContext(Dispatchers.IO) {
            val body = JSONObject().put("grant_type", "authorization_code").put("client_id", clientId).put("code", code)
                .put("redirect_uri", redirectUri).put("code_verifier", loadOAuthString("verifier").orEmpty())
            try {
                val request = Request.Builder().url(tokenURL).post(VendorOAuth.json(body)).build()
                tokenAttempts { httpClient.newCall(request).execute() }.use { response ->
                    val raw = response.body?.string().orEmpty()
                    if (!response.isSuccessful) throw tokenExchangeFailure(response.code, raw)
                    val tokens = JSONObject(raw)
                    val access = VendorOAuth.text(tokens, "access_token") ?: throw Exception("No access_token in response")
                    VendorOAuth.save(this@OpenAIOAuthManager, tokens)
                    onTokensReceived(tokens)
                    access
                }
            } catch (error: java.net.UnknownHostException) { throw OAuthNetworkUnreachableException(error) }
              catch (error: java.net.SocketTimeoutException) { throw OAuthNetworkUnreachableException(error) }
        }
    }
    companion object {
        /**
         * The token request, tried three times: name lookup can fail briefly right after the
         * browser tab closes. A refused redirect is a setting, not a blip, and is not tried again.
         */
        internal fun <T> tokenAttempts(sleep: (Long) -> Unit = Thread::sleep, attempt: () -> T): T {
            var failure: Exception? = null
            for (index in 1..3) {
                try { return attempt() }
                catch (refused: com.usesenko.app.network.CredentialRedirects.Refused) { throw refused }
                catch (error: Exception) { failure = error; if (index < 3) sleep(1000L * index) }
            }
            throw failure ?: Exception("Token exchange failed")
        }

        suspend fun login(context: Context, instanceId: String, providerRepository: ProviderRepository): String =
            OpenAIOAuthManager(context, instanceId).performLogin(context).also { providerRepository.saveApiKey(instanceId, it) }
    }
}
