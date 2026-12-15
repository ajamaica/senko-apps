package com.usesenko.app.auth

import android.content.ContextWrapper
import com.usesenko.app.testing.MemoryPreferences
import kotlinx.coroutines.runBlocking
import okhttp3.mockwebserver.MockResponse
import okhttp3.mockwebserver.MockWebServer
import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Test

class OAuthRefreshRecoveryTest {
    private class Manager(private val prefs: MemoryPreferences, override val tokenURL: String) : OAuthManager(ContextWrapper(null), "test") {
        override val authURL = "https://example.invalid/auth"
        override val clientId = "test"
        override val clientSecret: String? = null
        override val callbackPort = 12345
        override val redirectPath = "/callback"
        override val scopes = "test"
        override fun getEncryptedPrefs() = prefs
    }

    @Test fun transientRefreshFailurePreservesExpiredTokenBundleForRetry() = runBlocking {
        val server = MockWebServer()
        server.start()
        try {
            val manager = Manager(MemoryPreferences(), server.url("/token").toString())
            manager.importStoredTokensJson(JSONObject().put("access_token", "expired").put("refresh_token", "refresh").put("expire_at", 1L).toString())
            server.enqueue(MockResponse().setResponseCode(503).setBody("{\"error\":\"temporarily_unavailable\"}"))
            assertNull(manager.validAccessToken())
            assertTrue("refresh credentials must survive a transient outage", manager.isAuthenticated())
            assertEquals("refresh", JSONObject(manager.exportStoredTokensJson()!!).getString("refresh_token"))
            server.enqueue(MockResponse().setBody("{\"access_token\":\"renewed\",\"expires_in\":3600}"))
            assertEquals("renewed", manager.validAccessToken())
        } finally { server.shutdown() }
    }

    @Test fun anExplicitRevocationClearsCredentialsButRateLimitsDoNot() = runBlocking {
        val server = MockWebServer()
        server.start()
        try {
            val manager = Manager(MemoryPreferences(), server.url("/token").toString())
            manager.importStoredTokensJson(JSONObject().put("access_token", "still-valid").put("refresh_token", "refresh").put("expire_at", System.currentTimeMillis() + 60000).toString())
            server.enqueue(MockResponse().setResponseCode(429).setBody("{\"error\":\"rate_limit\"}"))
            assertEquals("still-valid", manager.validAccessToken())
            assertTrue(manager.isAuthenticated())
            server.enqueue(MockResponse().setResponseCode(400).setBody("{\"error\":\"invalid_grant\"}"))
            assertNull(manager.validAccessToken())
            assertFalse(manager.isAuthenticated())
            assertNull(manager.exportStoredTokensJson())
        } finally { server.shutdown() }
    }
}
