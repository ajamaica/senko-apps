package com.usesenko.app.managed

import org.junit.Assert.*
import org.junit.Test

class SenkoDomainMigrationTest {
    private val old = "https://senko-api-staging-production.up.railway.app"
    private val current = "https://api.senko.computer"
    private fun saved(mode: String = "guest") = StoredSenkoSession(
        "test-access", "test-refresh", 12345, "$old/v1/auth/guest/refresh", "client", old, mode,
    )

    @Test fun preservesCredentialsForKnownDomainMove() {
        val original = saved()
        val migrated = requireNotNull(original.forBackend(current))
        assertEquals(original.accessToken, migrated.accessToken)
        assertEquals(original.refreshToken, migrated.refreshToken)
        assertEquals(original.expiresAt, migrated.expiresAt)
        assertEquals("$current/v1/auth/guest/refresh", migrated.tokenEndpoint)
        assertEquals(current, migrated.apiBaseUrl)
        assertEquals(migrated, migrated.forBackend(current))
    }

    @Test fun preservesCredentialsForUseSenkoDomainMove() {
        val original = saved().copy(apiBaseUrl = "https://api.usesenko.com",
            tokenEndpoint = "https://api.usesenko.com/v1/auth/guest/refresh")
        val migrated = requireNotNull(original.forBackend(current))
        assertEquals(original.refreshToken, migrated.refreshToken)
        assertEquals("$current/v1/auth/guest/refresh", migrated.tokenEndpoint)
        assertEquals(current, migrated.apiBaseUrl)
        assertNull(migrated.forBackend("https://api.usesenko.com"))
    }

    @Test fun rejectsOtherOriginsAndDowngrades() {
        listOf("https://example.com", "http://api.senko.computer", "$current.evil.test", "$current/path").forEach {
            assertNull(saved().forBackend(it))
        }
        assertNull(saved().copy(apiBaseUrl = "https://example.com").forBackend(current))
        assertNull(saved().copy(apiBaseUrl = current).forBackend(old))
    }

    @Test fun neverMigratesCredentialsBetweenProductionAndSandbox() {
        val sandbox = "https://senko-apple-sandbox-apple-sandbox.up.railway.app"
        val productionSession = saved().copy(apiBaseUrl = current,
            tokenEndpoint = "$current/v1/auth/guest/refresh")
        val sandboxSession = saved().copy(apiBaseUrl = sandbox,
            tokenEndpoint = "$sandbox/v1/auth/guest/refresh")
        assertNull(productionSession.forBackend(sandbox))
        assertNull(sandboxSession.forBackend(current))
        assertEquals(sandboxSession, sandboxSession.forBackend(sandbox))
    }

    @Test fun keepsOidcProviderEndpoint() {
        val original = saved("oidc").copy(tokenEndpoint = "https://identity.example/token")
        assertEquals(original.tokenEndpoint, original.forBackend(current)?.tokenEndpoint)
    }
}
