package com.usesenko.app.mcp.oauth

import java.security.MessageDigest
import java.util.Base64
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class McpOAuthPhase1Test {
    private val redirect = "http://127.0.0.1:54546/callback"

    @Test
    fun challengeIsUnpaddedUrlSafeSha256OfTheVerifier() {
        val verifier = "abc123-verifier_value.test~"
        val digest = MessageDigest.getInstance("SHA-256").digest(verifier.toByteArray(Charsets.UTF_8))
        val expected = Base64.getUrlEncoder().withoutPadding().encodeToString(digest)
        val challenge = McpPkce.codeChallengeS256(verifier)
        assertEquals(expected, challenge)
        assertTrue(challenge.none { it in "+/=" })
    }

    @Test
    fun freshProofKeysAreWellFormedAndUnique() {
        val first = McpPkce.newPkce()
        val second = McpPkce.newPkce()
        for (pkce in listOf(first, second)) {
            assertEquals(64, pkce.verifier.length)
            assertTrue(pkce.verifier, pkce.verifier.all { it.isLetterOrDigit() || it in "-._~" })
            assertEquals(McpPkce.codeChallengeS256(pkce.verifier), pkce.challenge)
        }
        assertNotEquals(first.verifier, second.verifier)
        assertNotEquals(first.state, second.state)
    }

    @Test
    fun resourceUrisAreCanonicalised() {
        val expectations = mapOf(
            "https://mcp.example.com/api/" to "https://mcp.example.com/api",
            "https://mcp.example.com/#frag" to "https://mcp.example.com",
            "  https://mcp.example.com/v1  " to "https://mcp.example.com/v1",
            null to null,
            "" to null,
            "   " to null,
            "/just/a/path" to null,
            "not a uri" to null,
        )
        expectations.forEach { (input, expected) -> assertEquals("input <$input>", expected, McpPkce.canonicalResourceUri(input)) }
    }

    @Test
    fun authorizationUrlCarriesEveryParameterEncoded() {
        val url = McpPkce.buildAuthorizationUrl(
            "https://auth.example.com/authorize", "client-42", redirect,
            McpPkce.PkceParams("v", "CHAL", "STATE123"), "https://mcp.example.com", "openid email",
        )
        assertTrue(url, url.startsWith("https://auth.example.com/authorize?"))
        listOf(
            "response_type=code", "client_id=client-42", "code_challenge=CHAL", "code_challenge_method=S256",
            "state=STATE123", "access_type=offline", "prompt=consent", "resource=https%3A%2F%2Fmcp.example.com",
            "scope=openid%20email", "redirect_uri=http%3A%2F%2F127.0.0.1%3A54546%2Fcallback",
        ).forEach { part -> assertTrue("missing $part in $url", url.contains(part)) }
    }

    @Test
    fun existingQueryIsKeptAndOptionalPartsLeftOut() {
        val url = McpPkce.buildAuthorizationUrl(
            "https://auth.example.com/authorize?audience=x", "c", redirect,
            McpPkce.PkceParams("v", "CHAL", "S"), resource = null, scopes = null,
        )
        assertTrue(url, url.contains("authorize?audience=x&"))
        assertFalse(url, url.contains("resource="))
        assertFalse(url, url.contains("scope="))
    }

    @Test
    fun configSurvivesAJsonRoundTrip() {
        val config = MCPOAuthConfig(
            clientId = "cid", authorizationEndpoint = "https://a/authorize", tokenEndpoint = "https://a/token",
            scopes = "openid", redirectUri = redirect,
        )
        assertEquals(config, MCPOAuthConfig.fromJson(config.toJson()))
        assertTrue(config.isConfigured)
    }

    @Test
    fun emptyOrModeOnlyJsonIsNoConfig() {
        assertNull(MCPOAuthConfig.fromJson(null))
        assertNull(MCPOAuthConfig.fromJson(JSONObject()))
        assertNull(MCPOAuthConfig.fromJson(JSONObject().put("mode", "static")))
    }

    @Test
    fun configNeedsClientAndBothEndpoints() {
        assertFalse(MCPOAuthConfig(clientId = "cid").isConfigured)
        assertFalse(MCPOAuthConfig().isConfigured)
    }
}
