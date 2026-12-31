package com.usesenko.app.browser

import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/** How long a tab's links stay the agent's after Senko used it: a page often redirects well after the action returned. */
class BrowserAgentActivityTest {
    private var clock = 100_000L
    private val activity = BrowserAgentActivity { clock }

    private fun act() { activity.started(); activity.ended() }

    @Test fun theDecision() {
        assertTrue(agentDriven(running = true, sinceEndedMs = null, touchedSince = false))
        assertTrue(agentDriven(running = true, sinceEndedMs = 60_000, touchedSince = true))
        assertTrue(agentDriven(running = false, sinceEndedMs = 1_000, touchedSince = false))
        assertFalse(agentDriven(running = false, sinceEndedMs = 1_000, touchedSince = true))
        assertFalse(agentDriven(running = false, sinceEndedMs = 16_000, touchedSince = false))
        assertFalse(agentDriven(running = false, sinceEndedMs = null, touchedSince = false))
    }

    @Test fun aTabSenkoNeverUsedIsThePersons() = assertFalse(isAgentDriven(activity))

    @Test fun aTabThatIsGoneCountsAsTheAgents() = assertTrue(isAgentDriven(null))

    @Test fun aPopupStartsAsItsOpenersIs() {
        fun popup(opener: BrowserAgentActivity?) = BrowserAgentActivity { clock }.apply { openedFrom(opener) }
        assertFalse(isAgentDriven(popup(activity)))
        act()
        assertTrue(isAgentDriven(popup(activity)))
        assertTrue("the opener is gone", isAgentDriven(popup(null)))
        activity.personTouched()
        assertFalse(isAgentDriven(popup(activity)))
    }

    @Test fun drivenWhileAnActionRunsEvenAfterATouch() {
        activity.started()
        activity.personTouched()
        clock += 60_000
        assertTrue(isAgentDriven(activity))
    }

    @Test fun drivenForFifteenSecondsAfterAnAction() {
        act()
        clock += 1_000
        assertTrue(isAgentDriven(activity))
        clock += 15_000
        assertFalse(isAgentDriven(activity))
    }

    @Test fun aTouchAfterTheActionEndsTheWindowUntilTheNextAction() {
        act()
        activity.personTouched()
        clock += 1_000
        assertFalse(isAgentDriven(activity))
        act()
        assertTrue(isAgentDriven(activity))
    }

    @Test fun aTouchDuringAnActionDoesNotCountOnceItEnds() {
        activity.started()
        activity.personTouched()
        activity.ended()
        assertTrue(isAgentDriven(activity))
    }

    @Test fun anActionOutsideTheLaneKeepsARunningOneRunning() {
        activity.started()
        activity.acted()
        clock += 60_000
        assertTrue(isAgentDriven(activity))
    }
}
