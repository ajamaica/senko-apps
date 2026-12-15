package com.usesenko.app.auth

import android.content.Context
import android.net.Uri

class GeminiOAuthManager(context: Context, instanceId: String) : OAuthManager(context, instanceId) {
    override val authURL = "https://accounts.google.com/o/oauth2/v2/auth"
    override val tokenURL = "https://oauth2.googleapis.com/token"
    override val clientId = "681255809395-oo8ft2oprdrnp9e3aqf6av3hmdib135j.apps.googleusercontent.com"
    override val clientSecret = "GOCSPX-xxxxxxxxxxxxxxxxxxxxxxxxxxx"
    override val callbackPort = 8085
    override val redirectPath = "/oauth2callback"
    override val scopes = "https://www.googleapis.com/auth/cloud-platform https://www.googleapis.com/auth/userinfo.email https://www.googleapis.com/auth/userinfo.profile"
    enum class RefreshOutcome { SUCCESS, INVALID_GRANT, TRANSIENT, NO_TOKEN }
    override fun buildAuthorizationUrl(): String {
        val pkce = generateHexPKCE()
        val state = generateAndSaveState()
        return Uri.parse(authURL).buildUpon().appendQueryParameter("client_id", clientId).appendQueryParameter("redirect_uri", redirectUri)
            .appendQueryParameter("response_type", "code").appendQueryParameter("scope", scopes).appendQueryParameter("state", state)
            .appendQueryParameter("code_challenge", pkce.second).appendQueryParameter("code_challenge_method", "S256")
            .appendQueryParameter("access_type", "offline").appendQueryParameter("prompt", "consent").build().toString()
    }
    override suspend fun refreshToken(): Boolean = refreshTokenClassified() == RefreshOutcome.SUCCESS
    suspend fun refreshTokenClassified(): RefreshOutcome = RefreshOutcome.valueOf(VendorOAuth.refresh(this, "Gemini", instanceId).name)
    override suspend fun validAccessToken(): String? = VendorOAuth.valid(this, { VendorOAuth.Refresh.valueOf(refreshTokenClassified().name) })
}
