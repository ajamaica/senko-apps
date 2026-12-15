package com.usesenko.app.ui.chat.voice

import com.usesenko.app.speech.VoiceTurnGate
import com.usesenko.app.speech.correction.CorrectionSuggestion
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class VoiceTranscriptRulesTest {
    private fun suggestion(hasChange: Boolean, reason: String?) = CorrectionSuggestion(
        original = "a", corrected = if (hasChange) "b" else "a", hasChange = hasChange,
        modelGroupUsed = "none", durationMs = 0, rejectedReason = reason,
    )

    @Test fun finalsJoinWithOneSpace() {
        assertEquals("hello world", joinCapturedText("hello", "world"))
        assertEquals("world", joinCapturedText("", "world"))
        assertEquals("hello world", joinCapturedText("hello ", "world"))
    }

    @Test fun lateCorrectionDoesNotOverwriteNewerText() {
        assertTrue(correctionStillCurrent("sent", "  sent ", isEditing = false))
        assertFalse(correctionStillCurrent("sent", "sent and more", isEditing = false))
        assertFalse(correctionStillCurrent("sent", "", isEditing = false))
    }

    @Test fun correctionDuringAnEditIsDropped() {
        // Applied, it would be recorded as the user's own fix when the edit ends.
        assertFalse(correctionStillCurrent("sent", "sent", isEditing = true))
    }

    @Test fun outageDoesNotReadAsCleanText() {
        assertEquals(CorrectionResult.APPLY, correctionResult(suggestion(true, null)))
        assertEquals(CorrectionResult.NONE_NEEDED, correctionResult(suggestion(false, null)))
        assertEquals(CorrectionResult.NONE_NEEDED, correctionResult(suggestion(false, "empty_input")))
        assertEquals(CorrectionResult.FAILED, correctionResult(suggestion(false, "llm_error")))
    }

    @Test fun recognitionFailureNeverShowsAnEnumName() {
        assertEquals("Mic busy", recognitionFailureText("Mic busy", "Try again"))
        assertEquals("Try again", recognitionFailureText(null, "Try again"))
        assertEquals("Try again", recognitionFailureText("  ", "Try again"))
    }

    @Test fun barStaysInRangeForAnyLevel() {
        assertEquals(5f, waveformBarHeightDp(0f), 0f)
        assertEquals(26f, waveformBarHeightDp(1f), 0f)
        assertEquals(5f, waveformBarHeightDp(-3f), 0f)
        assertEquals(26f, waveformBarHeightDp(7f), 0f)
        assertEquals(5f, waveformBarHeightDp(Float.NaN), 0f)
        assertEquals(5f, waveformBarHeightDp(Float.POSITIVE_INFINITY), 0f)
    }

    @Test fun panelsOwnWriteComingBackIsNotAChange() {
        assertEquals(ExternalInputChange.NONE, externalInputChange("draft", "draft"))
    }

    @Test fun erasingTheEditFieldIsNotASend() {
        assertEquals(ExternalInputChange.NONE, externalInputChange("", ""))
    }

    @Test fun externalTextReseedsAndEmptyMeansSent() {
        assertEquals(ExternalInputChange.RESEED, externalInputChange("from outside", "draft"))
        assertEquals(ExternalInputChange.SENT, externalInputChange("", "draft"))
    }

    @Test fun conversationSendSurvivesTheLateEmissionOfTheSentText() {
        // The panel clears transcript at the send, then inputText emits the sent text for a frame.
        var transcript = ""
        val emissions = listOf("what time is it", "")
        val changes = emissions.map { input ->
            externalInputChange(input, transcript).also { if (it != ExternalInputChange.NONE) transcript = input }
        }
        assertEquals(listOf(ExternalInputChange.RESEED, ExternalInputChange.SENT), changes)
        assertEquals("", transcript)
    }

    @Test fun secondTapDuringAPermissionWaitIsDropped() {
        val gate = MicRequestGate()
        val first = gate.begin()
        assertNotNull(first)
        assertNull(gate.begin())
        assertTrue(gate.isWanted(first!!))
        gate.finish()
        assertNotNull(gate.begin())
    }

    @Test fun sendDuringAPermissionWaitCallsTheCaptureOff() {
        val gate = MicRequestGate()
        val request = gate.begin()!!
        gate.abandon()
        assertFalse(gate.isWanted(request))
        // The system dialog is still up, so a tap cannot open a second one.
        assertNull(gate.begin())
        gate.finish()
        val retry = gate.begin()!!
        assertTrue(gate.isWanted(retry))
    }

    @Test fun cancelledCaptureCannotCompleteAfterRetry() {
        // Cancel then retry: the first capture's late final must not join the second's text.
        val turns = VoiceTurnGate()
        val first = turns.begin()
        turns.cancel()
        val second = turns.begin()
        assertFalse(turns.acceptFinal(first, "late"))
        assertTrue(turns.acceptFinal(second, "current"))
    }
}
