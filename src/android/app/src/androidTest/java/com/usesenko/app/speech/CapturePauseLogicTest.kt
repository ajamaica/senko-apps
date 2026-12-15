package com.usesenko.app.speech

import android.content.Context
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assume.assumeTrue
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith

/**
 * Pausing read-aloud for microphone capture, on the real [ReadAloudPlayer].
 *
 * Every step runs inside one main-thread block: the player's worker is dispatched to the main
 * thread, so it cannot take a queued sentence until the block returns, and what the test sees
 * is the queue's state, not how fast the device speaks. No audio has to play.
 *
 * What is observable is [ReadAloudPlayer.isSpeaking]: the player shows it when it starts on a
 * non-empty queue, so "speaking again after resume" means the held sentences were kept. The
 * queue itself is private, so a duplicated sentence cannot be seen from outside.
 */
@RunWith(AndroidJUnit4::class)
class CapturePauseLogicTest {
    private val instrumentation = InstrumentationRegistry.getInstrumentation()
    private val context: Context = instrumentation.targetContext
    private lateinit var player: ReadAloudPlayer
    private var enabledBefore = false
    private var mutedBefore = false

    private fun onMain(block: () -> Unit) = instrumentation.runOnMainSync(block)

    @Before
    fun createPlayer() {
        assumeTrue("a recognition capture is running", SpeechRecognitionManager.state.value == RecognitionState.IDLE)
        onMain { player = ReadAloudPlayer(context) }
        enabledBefore = VoiceOutputState.isEnabled.value
        mutedBefore = VoiceOutputState.isMuted.value
        VoiceOutputState.setEnabled(true)
        VoiceOutputState.setMuted(false)
    }

    @After
    fun releasePlayer() {
        if (!::player.isInitialized) return
        onMain { player.shutdown() }
        VoiceOutputState.setEnabled(enabledBefore)
        VoiceOutputState.setMuted(mutedBefore)
    }

    /** Runs [steps] on the main thread; each `seen()` call records whether the player shows speech at that point. */
    private fun observe(steps: (seen: () -> Unit) -> Unit): List<Boolean> {
        val seen = mutableListOf<Boolean>()
        onMain { steps { seen += player.isSpeaking.value } }
        return seen
    }

    @Test
    fun suspendHoldsTheQueueAndResumeSpeaksIt() {
        val seen = observe { seen ->
            player.speakQueued("Hello there.")
            seen()
            player.suspendForCapture()
            seen()
            player.resumeAfterCapture()
            seen()
        }
        assertEquals("queued, during capture, after resume", listOf(true, false, true), seen)
    }

    @Test
    fun textQueuedDuringCaptureWaitsForResume() {
        val seen = observe { seen ->
            player.suspendForCapture()
            player.speakQueued("First sentence.")
            player.speakQueued("Second sentence.")
            seen()
            player.resumeAfterCapture()
            seen()
        }
        assertEquals("during capture, after resume", listOf(false, true), seen)
    }

    @Test
    fun secondResumeChangesNothing() {
        val seen = observe { seen ->
            player.suspendForCapture()
            player.speakQueued("Only once.")
            player.resumeAfterCapture()
            seen()
            player.resumeAfterCapture()
            seen()
        }
        assertEquals(listOf(true, true), seen)
    }

    @Test
    fun stopDuringCaptureLeavesNothingToResume() {
        val seen = observe { seen ->
            player.suspendForCapture()
            player.speakQueued("Stale sentence.")
            player.stop()
            player.resumeAfterCapture()
            seen()
        }
        assertEquals("a stopped sentence came back", listOf(false), seen)
    }

    @Test
    fun resumeWithoutSuspendDoesNothing() {
        val seen = observe { seen ->
            player.resumeAfterCapture()
            seen()
        }
        assertEquals(listOf(false), seen)
    }
}
