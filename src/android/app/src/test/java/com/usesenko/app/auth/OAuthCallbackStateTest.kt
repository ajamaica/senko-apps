package com.usesenko.app.auth

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertThrows
import org.junit.Test

/** A sign-in callback must echo its own state, and a failed exchange never shows the raw body. */
class OAuthCallbackStateTest {

    @Test
    fun `matching state passes`() {
        OAuthManager.requireMatchingState("abc", "abc")
    }

    @Test
    fun `missing, different or unsent state is rejected`() {
        assertThrows(Exception::class.java) { OAuthManager.requireMatchingState(null, "abc") }
        assertThrows(Exception::class.java) { OAuthManager.requireMatchingState("forged", "abc") }
        assertThrows(Exception::class.java) { OAuthManager.requireMatchingState("abc", null) }
    }

    @Test
    fun `exchange failure uses the error description`() {
        val error = OAuthManager.tokenExchangeFailure(400,
            """{"error": "invalid_grant", "error_description": "Invalid 'code' in request."}""")
        assertEquals("Sign-in failed (HTTP 400): Invalid 'code' in request.", error.message)
    }

    @Test
    fun `exchange failure falls back to the error code or object message`() {
        assertEquals("Sign-in failed (HTTP 400): invalid_grant",
            OAuthManager.tokenExchangeFailure(400, """{"error":"invalid_grant"}""").message)
        assertEquals("Sign-in failed (HTTP 401): Token expired",
            OAuthManager.tokenExchangeFailure(401, """{"error":{"message":"Token expired"}}""").message)
    }

    @Test
    fun `non-json body is not echoed`() {
        val error = OAuthManager.tokenExchangeFailure(502, "<html>upstream secret page</html>")
        assertEquals("Sign-in failed (HTTP 502).", error.message)
        assertFalse(error.message!!.contains("secret"))
    }
}
