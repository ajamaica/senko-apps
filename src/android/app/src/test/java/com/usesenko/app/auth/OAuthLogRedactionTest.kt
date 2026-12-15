package com.usesenko.app.auth

import com.usesenko.app.util.SecretRedaction
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class OAuthLogRedactionTest {
    private val mask = SecretRedaction.MASK

    @Test
    fun tokenFieldsAreMaskedAndOtherFieldsKept() {
        val body = JSONObject().put("access_token", "sk-live-SECRET").put("refresh_token", "rt-SECRET2").put("token_type", "bearer").toString()
        val shown = OAuthManager.sanitizeBody(body)
        assertFalse(shown.contains("sk-live-SECRET"))
        assertFalse(shown.contains("rt-SECRET2"))
        assertTrue(shown, shown.contains("\"access_token\":\"$mask\""))
        assertTrue(shown, shown.contains("\"refresh_token\":\"$mask\""))
        assertTrue(shown.contains("token_type"))
    }

    @Test
    fun deviceCodeKeyAndClientSecretAreMasked() {
        val body = JSONObject().put("device_code", "dc-SECRET").put("key", "or-KEY").put("client_secret", "cs-SECRET").toString()
        val shown = OAuthManager.sanitizeBody(body)
        listOf("dc-SECRET", "or-KEY", "cs-SECRET").forEach { assertFalse("$it leaked: $shown", shown.contains(it)) }
    }

    @Test
    fun harmlessErrorIsUnchanged() {
        val body = """{"error":"invalid_grant"}"""
        assertEquals(body, OAuthManager.sanitizeBody(body))
    }

    @Test
    fun longBodiesAreCutWithTheirLength() {
        val shown = OAuthManager.sanitizeBody("x".repeat(1000))
        assertTrue(shown.length < 340)
        assertTrue(shown, shown.endsWith("…(1000 chars)"))
    }

    @Test
    fun secretsInOtherShapesDoNotLeak() {
        val secret = "made-up-secret-5150"
        listOf(
            JSONObject().put("password", secret).toString(),
            JSONObject().put("apiKey", secret).toString(),
            JSONObject().put("error", "bad").put("session", JSONObject().put("id", secret)).toString(),
            "upstream said Authorization: Bearer $secret",
            "token=$secret&x=1",
            JSONObject().put("error", "bad key sk-$secret").toString(),
        ).forEach { body -> assertFalse("leaked from $body", OAuthManager.sanitizeBody(body).contains(secret)) }
    }

    @Test
    fun tokenExchangeFailureMasksTheProviderMessage() {
        val secret = "made-up-secret-5151"
        listOf(
            JSONObject().put("error", JSONObject().put("message", "refused api_key=$secret")).toString(),
            JSONObject().put("error", "x").put("error_description", "Bearer $secret was refused").toString(),
        ).forEach { body ->
            val message = OAuthManager.tokenExchangeFailure(400, body).message.orEmpty()
            assertFalse("leaked: $message", message.contains(secret))
            assertTrue(message, message.startsWith("Sign-in failed (HTTP 400): "))
        }
    }
}
