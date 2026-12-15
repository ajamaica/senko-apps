package com.usesenko.app.ui.chat.screen

import com.usesenko.app.speech.RecognitionState
import com.usesenko.app.ui.chat.AssistantBlock

/** The composer's voice controls outside and inside the inline voice panel. */
internal object VoiceRules {

    private fun capturing(state: RecognitionState) = state == RecognitionState.RECORDING || state == RecognitionState.STARTING

    /** The tappable two-letter language pill shows beside the mic while it records outside the panel. */
    fun languagePillShown(sttAvailable: Boolean, voiceActive: Boolean, state: RecognitionState): Boolean =
        sttAvailable && !voiceActive && capturing(state)

    fun languageCode(language: String): String = language.uppercase().take(2)

    fun micShowsRecording(voiceActive: Boolean, state: RecognitionState): Boolean = !voiceActive && capturing(state)

    /** A capture started outside the panel replaces the field with a waveform until it is done. */
    fun waveformShown(state: RecognitionState): Boolean = capturing(state) || state == RecognitionState.FINISHING

    /** The read-replies pill shares the bottom row with the Exit Edit pill and yields to it. */
    fun readRepliesPillShown(voiceActive: Boolean, editing: Boolean): Boolean = voiceActive && !editing

    /** What the mic button does (the mode switch itself; capture lives in the panel). */
    sealed interface Toggle {
        /** Back to the keyboard, keeping the transcript in the composer. */
        data class ToKeyboard(val stopCapture: Boolean) : Toggle
        /** Into voice mode: a fresh start for every engine. */
        data object ToVoice : Toggle
    }

    fun toggle(voiceActive: Boolean, state: RecognitionState): Toggle =
        if (voiceActive) Toggle.ToKeyboard(stopCapture = state != RecognitionState.IDLE) else Toggle.ToVoice
}

/** The read-replies player as the feeder sees it. */
internal interface ReplySpeaker {
    fun stop()
    fun flush()
    fun announce(block: AssistantBlock)
    fun append(text: String)
}

/**
 * Feeds one reply to the read-aloud player AS IT STREAMS: new text is appended (the player speaks
 * whole sentences and flushes the tail at stream end), and each newly started tool first flushes
 * the half sentence before it, then is announced in the queue. History is never read: a reply is
 * followed only when it is live or a turn is running when it is first seen, and only once.
 */
internal class ReadRepliesFeeder(private val speaker: ReplySpeaker) {

    private var toolsAnnounced = 0
    private var spoken = 0

    /** Whether to follow this reply at all; the caller marks it seen either way. */
    fun begin(alreadySeen: Boolean, streaming: Boolean, live: Boolean): Boolean {
        if (alreadySeen || (!streaming && !live)) return false
        // A new reply silences the previous one instead of queueing behind it.
        speaker.stop()
        return true
    }

    /** One tick: the live text (null once drained), the turn's streaming flag and the live tools. */
    fun onTick(live: String?, streaming: Boolean, tools: List<AssistantBlock>, canonical: () -> String?) {
        if (tools.size > toolsAnnounced) {
            speaker.flush()
            tools.subList(toolsAnnounced, tools.size).forEach(speaker::announce)
            toolsAnnounced = tools.size
        }
        // After the turn ends the side-channel drains; the canonical message holds the tail.
        val text = live ?: canonical() ?: return
        if (text.length > spoken) {
            speaker.append(text.substring(spoken))
            spoken = text.length
        }
        if (!streaming && live == null) speaker.flush()
    }

    val spokenLength: Int get() = spoken
}

/** RECORD_AUDIO, asked the way every mic entry point asks it. */
internal interface MicPermissionSteps {
    fun granted(): Boolean
    suspend fun requestSystem(): Boolean?
    suspend fun pollGranted(): Boolean
    suspend fun settingsGate(): Boolean
}

internal object MicPermissionFlow {

    /**
     * The system dialog first; when it reports DENIED (or the dialog was skipped), a short poll for
     * a grant that landed late, then the in-app gate that sends the user to Settings. A timed-out
     * system dialog ([MicPermissionSteps.requestSystem] null) is neither granted nor denied.
     */
    suspend fun ensure(steps: MicPermissionSteps): Boolean {
        if (steps.granted()) return true
        val system = steps.requestSystem()
        if (system == true) return true
        if (system == null) return false
        if (steps.pollGranted()) return true
        return steps.settingsGate()
    }
}
