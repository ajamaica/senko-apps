package com.usesenko.app.speech

import org.junit.Assert.*
import org.junit.Test

class VoiceTurnGateTest {
    @Test fun duplicateFinalSendsOnlyOnce() {
        val gate = VoiceTurnGate()
        val token = gate.begin()
        assertTrue(gate.acceptFinal(token, "Hello"))
        assertFalse(gate.acceptFinal(token, "Hello"))
    }
    @Test fun cancelledCaptureCannotSendEvenAfterRestart() {
        val gate = VoiceTurnGate()
        val old = gate.begin()
        gate.cancel()
        assertFalse(gate.acceptFinal(old, "Late result"))
        val current = gate.begin()
        assertFalse(gate.isCurrent(old))
        assertTrue(gate.isCurrent(current))
        assertFalse(gate.acceptFinal(old, "Still late"))
        assertTrue(gate.acceptFinal(current, "Yes"))
    }
    /** Refused words are not taken at all: once in the draft, they would go out with the next message. */
    @Test fun wordsHeardWhileTheBrowserCoversTheChatAreDropped() {
        val gate = VoiceTurnGate()
        val token = gate.begin()
        assertFalse(gate.acceptFinal(token, "ok", covered = true))
        assertFalse("nor when it is heard again", gate.acceptFinal(token, "ok"))
        assertTrue(gate.acceptFinal(gate.begin(), "I paid"))
    }
    @Test fun silenceDoesNotConsumeTheTurn() {
        val gate = VoiceTurnGate()
        val token = gate.begin()
        assertFalse(gate.acceptFinal(token, "  "))
        assertTrue(gate.acceptFinal(token, "No"))
    }
}
