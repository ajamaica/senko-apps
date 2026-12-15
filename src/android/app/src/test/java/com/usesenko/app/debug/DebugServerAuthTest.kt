package com.usesenko.app.debug

import org.junit.Assert.assertEquals
import org.junit.Test

class DebugServerAuthTest {
    private val token = "a1b2c3d4e5f6a7b8c9d0e1f2a3b4c5d6e7f8a9b0c1d2e3f4"

    private data class Case(val loopback: Boolean, val provided: String?, val expected: String, val allowed: Boolean)

    @Test
    fun loopbackClientsAreAlwaysLetIn() {
        check(Case(loopback = true, provided = null, expected = token, allowed = true))
        check(Case(loopback = true, provided = "wrong", expected = token, allowed = true))
    }

    @Test
    fun remoteClientsNeedTheExactToken() {
        val nearMiss = token.dropLast(1) + "X"
        listOf(
            Case(false, null, token, false),
            Case(false, "", token, false),
            Case(false, "deadbeef", token, false),
            Case(false, nearMiss, token, false),
            Case(false, token, token, true),
        ).forEach(::check)
    }

    @Test
    fun anEmptyInstallTokenNeverLetsARemoteClientIn() {
        check(Case(false, "", "", false))
        check(Case(false, "x", "", false))
    }

    private fun check(case: Case) {
        assertEquals(case.toString(), case.allowed, DebugServer.isAuthorized(case.loopback, case.provided, case.expected))
    }
}
