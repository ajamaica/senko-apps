package com.usesenko.app.ui.chat.voice

import com.usesenko.app.speech.correction.CorrectionSuggestion

internal const val WAVEFORM_BARS = 7
internal const val WAVEFORM_BAR_MIN_DP = 5f
internal const val WAVEFORM_BAR_MAX_DP = 26f
private const val WAVEFORM_BAR_RANGE_DP = 21f

/** Finals append to what was there when the capture began. They never replace it. */
internal fun joinCapturedText(base: String, text: String): String =
    if (base.isEmpty() || base.endsWith(" ")) base + text else "$base $text"

/** A correction describes the text it was sent; newer text, or an edit under way, wins. */
internal fun correctionStillCurrent(sent: String, transcript: String, isEditing: Boolean): Boolean =
    !isEditing && transcript.trim() == sent

internal enum class CorrectionResult { APPLY, NONE_NEEDED, FAILED }

/** An outage must not read as "your text was fine". */
internal fun correctionResult(suggestion: CorrectionSuggestion): CorrectionResult = when {
    suggestion.hasChange -> CorrectionResult.APPLY
    suggestion.rejectedReason == null || suggestion.rejectedReason == "empty_input" -> CorrectionResult.NONE_NEEDED
    else -> CorrectionResult.FAILED
}

internal enum class ExternalInputChange { NONE, RESEED, SENT }

/**
 * What a new value of the composer's text means to the panel. Equal text is the panel's own write
 * coming back, which is also why erasing everything in the edit field does not count as a send.
 */
internal fun externalInputChange(inputText: String, transcript: String): ExternalInputChange = when {
    inputText == transcript -> ExternalInputChange.NONE
    inputText.isEmpty() -> ExternalInputChange.SENT
    else -> ExternalInputChange.RESEED
}

internal fun recognitionFailureText(message: String?, fallback: String): String =
    message?.takeIf { it.isNotBlank() } ?: fallback

internal fun waveformBarHeightDp(level: Float): Float {
    val safe = if (level.isFinite()) level.coerceIn(0f, 1f) else 0f
    return (WAVEFORM_BAR_MIN_DP + safe * WAVEFORM_BAR_RANGE_DP).coerceIn(WAVEFORM_BAR_MIN_DP, WAVEFORM_BAR_MAX_DP)
}

/**
 * Holds one microphone permission wait. A second request during it is dropped rather than queued,
 * and [abandon] leaves the wait running while making sure it starts nothing when it ends.
 */
internal class MicRequestGate {
    private var current = 0L
    private var waiting = false

    fun begin(): Long? {
        if (waiting) return null
        waiting = true
        current += 1
        return current
    }

    fun isWanted(request: Long): Boolean = waiting && request == current

    fun abandon() {
        current += 1
    }

    fun finish() {
        waiting = false
    }
}
