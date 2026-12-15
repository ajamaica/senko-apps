package com.usesenko.app.mcp.oauth

import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class McpOAuthTokenExchangeTest {
    private fun body(
        code: String = "c", redirect: String = "r", clientId: String = "i", verifier: String = "v",
        secret: String? = null, resource: String? = null,
    ) = MCPOAuthController.buildTokenExchangeBody(code, redirect, clientId, verifier, secret, resource)

    @Test
    fun requiredFieldsAreFormEncoded() {
        val text = body(code = "the code", redirect = "http://localhost:54546/callback", clientId = "client-1", verifier = "verifier-xyz")
        listOf(
            "grant_type=authorization_code",
            "code=the+code",
            "client_id=client-1",
            "code_verifier=verifier-xyz",
            "redirect_uri=http%3A%2F%2Flocalhost%3A54546%2Fcallback",
        ).forEach { part -> assertTrue("missing $part in $text", text.contains(part)) }
    }

    @Test
    fun secretAndResourceOnlyWhenGiven() {
        val bare = body()
        assertFalse(bare.contains("client_secret="))
        assertFalse(bare.contains("resource="))

        val full = body(secret = "sekret", resource = "https://mcp.example.com")
        assertTrue(full.contains("client_secret=sekret"))
        assertTrue(full.contains("resource=https%3A%2F%2Fmcp.example.com"))
    }

    @Test
    fun emptySecretIsLeftOut() {
        assertFalse(body(secret = "").contains("client_secret="))
    }
}
