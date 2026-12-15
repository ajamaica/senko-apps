package com.usesenko.app.auth

import com.usesenko.app.auth.KimiDeviceFlow.PollResult
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class KimiDeviceFlowTest {
    private fun json(vararg fields: Pair<String, Any>) = JSONObject().apply { fields.forEach { (key, value) -> put(key, value) } }

    @Test
    fun fullAuthorizationAnswerIsRead() {
        val parsed = KimiDeviceFlow.parseDeviceAuthorization(
            json(
                "device_code" to "dc1",
                "user_code" to "ABCD-1234",
                "verification_uri" to "https://auth.kimi.com/device",
                "verification_uri_complete" to "https://auth.kimi.com/device?code=ABCD-1234",
                "expires_in" to 600,
                "interval" to 7,
            ),
        )!!
        assertEquals("dc1", parsed.deviceCode)
        assertEquals("ABCD-1234", parsed.userCode)
        assertEquals(600L, parsed.expiresInSeconds)
        assertEquals(7L, parsed.intervalSeconds)
        assertEquals("https://auth.kimi.com/device?code=ABCD-1234", parsed.openUrl)
    }

    @Test
    fun alternateUrlSpellingAndDefaultTimings() {
        val parsed = KimiDeviceFlow.parseDeviceAuthorization(
            json("device_code" to "dc1", "user_code" to "XY", "verification_url" to "https://auth.kimi.com/device"),
        )!!
        assertEquals(900L, parsed.expiresInSeconds)
        assertEquals(5L, parsed.intervalSeconds)
        assertEquals("https://auth.kimi.com/device", parsed.openUrl)
    }

    @Test
    fun anyMissingRequiredFieldGivesNoAuthorization() {
        listOf(
            json("user_code" to "X", "verification_uri" to "u"),
            json("device_code" to "d", "verification_uri" to "u"),
            json("device_code" to "d", "user_code" to "X"),
        ).forEach { input -> assertNull(input.toString(), KimiDeviceFlow.parseDeviceAuthorization(input)) }
    }

    @Test
    fun successfulPollCarriesTheTokens() {
        val result = KimiDeviceFlow.classifyPoll(json("access_token" to "at", "refresh_token" to "rt", "expires_in" to 3600), httpOK = true)
        assertEquals(PollResult.Success("at", "rt", 3600L), result)
    }

    @Test
    fun errorCodesMapToPollStates() {
        fun poll(error: String) = KimiDeviceFlow.classifyPoll(json("error" to error), httpOK = false)
        assertEquals(PollResult.Pending, poll("authorization_pending"))
        assertEquals(PollResult.SlowDown, poll("slow_down"))
        assertTrue(poll("access_denied") is PollResult.Denied)
        assertTrue(poll("expired_token") is PollResult.Expired)
        assertEquals(PollResult.Fatal("weird"), poll("weird"))
    }

    @Test
    fun okAnswerWithoutAccessTokenIsFatal() {
        assertTrue(KimiDeviceFlow.classifyPoll(JSONObject(), httpOK = true) is PollResult.Fatal)
    }

    @Test
    fun slowDownAddsFiveSeconds() {
        assertEquals(10L, KimiDeviceFlow.bumpedInterval(5))
    }

    @Test
    fun staleRefreshTokenIsOnlyDeletedWhenStillStored() {
        assertEquals(false, KimiDeviceFlow.shouldDeleteAfterInvalidGrant("old-rt", "new-rt"))
        assertEquals(true, KimiDeviceFlow.shouldDeleteAfterInvalidGrant("old-rt", "old-rt"))
        assertEquals(true, KimiDeviceFlow.shouldDeleteAfterInvalidGrant("old-rt", null))
    }
}
