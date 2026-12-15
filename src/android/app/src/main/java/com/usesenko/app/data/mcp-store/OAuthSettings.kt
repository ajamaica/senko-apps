package com.usesenko.app.mcp.oauth

import org.json.JSONObject

data class MCPOAuthConfig(
    val mode: String = "static",
    val clientId: String = "",
    val authorizationEndpoint: String = "",
    val tokenEndpoint: String = "",
    val scopes: String? = null,
    val redirectUri: String? = null,
) {
    val isConfigured: Boolean get() = clientId.isNotBlank() && authorizationEndpoint.isNotBlank() && tokenEndpoint.isNotBlank()
    fun toJson(): JSONObject = JSONObject().put("mode", mode).put("client_id", clientId)
        .put("authorization_endpoint", authorizationEndpoint).put("token_endpoint", tokenEndpoint).also { result ->
            scopes?.takeIf { it.isNotBlank() }?.let { result.put("scopes", it) }
            redirectUri?.takeIf { it.isNotBlank() }?.let { result.put("redirect_uri", it) }
        }
    companion object {
        fun fromJson(obj: JSONObject?): MCPOAuthConfig? {
            if (obj == null) return null
            val config = MCPOAuthConfig(
                mode = obj.optString("mode").takeIf { it.isNotBlank() } ?: "static",
                clientId = obj.optString("client_id"), authorizationEndpoint = obj.optString("authorization_endpoint"),
                tokenEndpoint = obj.optString("token_endpoint"), scopes = obj.optString("scopes").takeIf { it.isNotBlank() },
                redirectUri = obj.optString("redirect_uri").takeIf { it.isNotBlank() },
            )
            return config.takeIf { it.clientId.isNotBlank() || it.authorizationEndpoint.isNotBlank() || it.tokenEndpoint.isNotBlank() }
        }
    }
}
