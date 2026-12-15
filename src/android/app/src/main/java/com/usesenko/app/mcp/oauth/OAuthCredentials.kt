package com.usesenko.app.mcp.oauth

import android.content.Context
import android.content.SharedPreferences
import com.usesenko.app.util.EncryptedPrefsFactory
import org.json.JSONObject

/** Keeps the on-disk credential schema stable across authorization attempts. */
object MCPOAuthStore {
    data class StoredTokens(val accessToken: String, val refreshToken: String?, val expiresAtMs: Long)

    @Volatile private var cached: SharedPreferences? = null

    private fun preferences(context: Context): SharedPreferences = cached ?: synchronized(this) {
        cached ?: EncryptedPrefsFactory.safeCreate(context, "mcp_oauth_secrets").also { cached = it }
    }

    fun setClientSecret(context: Context, server: String, secret: String?) {
        val editor = preferences(context).edit()
        if (secret.isNullOrEmpty()) editor.remove("secret::$server")
        else editor.putString("secret::$server", secret)
        editor.apply()
    }

    fun clientSecret(context: Context, server: String): String? =
        preferences(context).getString("secret::$server", null)

    fun setTokens(context: Context, server: String, tokens: StoredTokens) {
        val document = JSONObject().put("access_token", tokens.accessToken)
            .put("refresh_token", tokens.refreshToken).put("expires_at_ms", tokens.expiresAtMs)
        preferences(context).edit().putString("tokens::$server", document.toString()).apply()
    }

    fun tokens(context: Context, server: String): StoredTokens? {
        val encoded = preferences(context).getString("tokens::$server", null) ?: return null
        return try {
            val document = JSONObject(encoded)
            val access = document.opt("access_token") as? String ?: return null
            val refreshValue = document.opt("refresh_token")
            val refresh = when (refreshValue) {
                null, JSONObject.NULL -> null
                is String -> refreshValue.takeIf { it.isNotBlank() }
                else -> return null
            }
            StoredTokens(access, refresh, document.optLong("expires_at_ms", 0))
        } catch (_: org.json.JSONException) { null }
    }

    fun isAuthorized(context: Context, server: String): Boolean =
        !tokens(context, server)?.accessToken.isNullOrEmpty()

    fun signOut(context: Context, server: String) {
        preferences(context).edit().remove("tokens::$server").apply()
    }

    fun purge(context: Context, server: String) {
        preferences(context).edit().remove("tokens::$server").remove("secret::$server").apply()
    }
}
