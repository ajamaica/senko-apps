package com.usesenko.app.ui.chat.messages

import com.usesenko.app.R

/**
 * The divider row for system notices in the chat (compaction, memory, slash
 * command and fallback notices): a centred icon + label on a thin rule.
 */
internal object InfoDivider {

    enum class Glyph { COMPACT, MEMORY, THINKING, INFO }

    fun glyph(kind: String): Glyph = when (kind) {
        "compact" -> Glyph.COMPACT
        "memory" -> Glyph.MEMORY
        "thinking" -> Glyph.THINKING
        else -> Glyph.INFO
    }

    /** A notice carrying a payload (a compaction summary) gets an info button that opens it. */
    fun hasDetail(payload: String): Boolean = payload.isNotEmpty()

    /** The label may take at most this share of the row, so both rules keep some length. */
    const val LABEL_MAX_FRACTION = 0.80f

    /** Pixel layout of the row: the label centred between two equal rules. */
    data class Layout(val labelMaxWidth: Int, val ruleWidth: Int, val labelX: Int, val secondRuleX: Int)

    fun labelMaxWidth(totalWidth: Int): Int = (totalWidth * LABEL_MAX_FRACTION).toInt().coerceAtLeast(0)

    fun layout(totalWidth: Int, labelWidth: Int, gap: Int): Layout {
        val rule = ((totalWidth - labelWidth - 2 * gap).coerceAtLeast(0)) / 2
        return Layout(
            labelMaxWidth = labelMaxWidth(totalWidth),
            ruleWidth = rule,
            labelX = rule + gap,
            secondRuleX = totalWidth - rule,
        )
    }

    /** How long the summary sheet's copy button shows its check mark. */
    const val COPIED_MS = 1500L
}

/** The "Resume" banner under an interrupted agent turn. */
internal object ResumeBannerText {
    /** After a crash the banner warns that resuming re-enters what crashed. */
    fun message(lastCycleCrashed: Boolean): Int =
        if (lastCycleCrashed) R.string.chat_resume_crash_warning else R.string.resume_banner_title
}

/**
 * The floating "release to send" hint while the composer is dragged upward:
 * the arrow fades in with the drag, the capsule over the last 0.4 of the way
 * to [armFraction], where releasing sends.
 */
internal data class SwipeHintLook(val rootAlpha: Float, val capsuleAlpha: Float, val scale: Float, val label: Int) {
    companion object {
        /** Null when nothing should show yet. */
        fun of(progress: Float, armFraction: Float, isEnqueue: Boolean): SwipeHintLook? {
            if (progress <= 0f) return null
            val capsuleStart = (armFraction - 0.4f).coerceAtLeast(0f)
            val capsuleSpan = (armFraction - capsuleStart).coerceAtLeast(0.0001f)
            return SwipeHintLook(
                rootAlpha = (progress * 1.4f).coerceIn(0f, 1f),
                capsuleAlpha = ((progress - capsuleStart) / capsuleSpan).coerceIn(0f, 1f),
                scale = 0.9f + 0.18f * progress,
                label = if (isEnqueue) R.string.composer_swipe_release_to_queue else R.string.composer_swipe_release_to_send,
            )
        }
    }
}
