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
    @Test fun silenceDoesNotConsumeTheTurn() {
        val gate = VoiceTurnGate()
        val token = gate.begin()
        assertFalse(gate.acceptFinal(token, "  "))
        assertTrue(gate.acceptFinal(token, "No"))
    }
}
