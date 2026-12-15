package com.usesenko.app.share

import com.usesenko.app.share.ShareHandoffPolicy.Outcome
import org.junit.Assert.assertEquals
import org.junit.Test

class ShareHandoffPolicyTest {
    /** The shape seen in the device crash: a start failure wrapping a message-less NPE. */
    private fun startFailure() = RuntimeException(
        "Unable to start activity ComponentInfo{com.usesenko.app/…ShareReceiverActivity}",
        NullPointerException(null),
    )

    @Test
    fun primarySuccessSkipsTheFallback() {
        var primaryCalls = 0
        var fallbackCalls = 0
        val outcome = ShareHandoffPolicy.handOff({ primaryCalls++ }, { fallbackCalls++ })
        assertEquals(Outcome.LAUNCHED, outcome)
        assertEquals(1, primaryCalls)
        assertEquals(0, fallbackCalls)
    }

    @Test
    fun failedPrimaryUsesTheFallback() {
        var fallbackCalls = 0
        val outcome = ShareHandoffPolicy.handOff({ throw startFailure() }, { fallbackCalls++ })
        assertEquals(Outcome.LAUNCHED_VIA_FALLBACK, outcome)
        assertEquals(1, fallbackCalls)
    }

    @Test
    fun bothFailingIsReportedNotThrown() {
        assertEquals(Outcome.FAILED, ShareHandoffPolicy.handOff({ throw startFailure() }, { throw startFailure() }))
        val npe = NullPointerException(null)
        assertEquals(Outcome.FAILED, ShareHandoffPolicy.handOff({ throw npe }, { throw npe }))
    }

    @Test
    fun errorsAreCaughtToo() {
        val outcome = ShareHandoffPolicy.handOff({ throw StackOverflowError("deep OEM stack") }, { throw AssertionError("boom") })
        assertEquals(Outcome.FAILED, outcome)
    }

    @Test
    fun errorCallbackSeesEachStageInOrder() {
        val stages = mutableListOf<String>()
        ShareHandoffPolicy.handOff({ throw startFailure() }, { throw startFailure() }) { stage, _ -> stages += stage }
        assertEquals(listOf("primary", "fallback"), stages)
    }

    @Test
    fun throwingErrorCallbackDoesNotEscape() {
        val outcome = ShareHandoffPolicy.handOff({ throw startFailure() }, { throw startFailure() }) { _, _ ->
            throw IllegalStateException("logger died")
        }
        assertEquals(Outcome.FAILED, outcome)
    }

    @Test
    fun everyCombinationReturnsAnOutcome() {
        val behaviours: List<Pair<String, () -> Unit>> = listOf(
            "nothing" to {},
            "start failure" to { throw startFailure() },
            "null NPE" to { throw NullPointerException(null) },
            "assertion" to { throw AssertionError("x") },
        )
        for ((primaryName, primary) in behaviours) for ((fallbackName, fallback) in behaviours) {
            // Any escaping throwable fails the test here.
            val outcome = ShareHandoffPolicy.handOff(primary, fallback)
            assertEquals("$primaryName / $fallbackName", true, outcome in Outcome.values())
        }
    }
}
