package com.usesenko.app.ui.chat.messages

import com.usesenko.app.R
import com.usesenko.app.ui.chat.ToolBlockStatus

/**
 * How a tool call's status reads on screen: on its pill in the chat list, in the
 * bottom bar of the tool sheet, and in the "copy details" text.
 *
 * PENDING (input received, not yet started) looks like RUNNING. TIMEOUT looks
 * like FAILED everywhere except the sheet's glyph, which is a clock.
 */
internal object ToolStatusLook {

    /** Which palette colour a status glyph takes; the composable resolves it. */
    enum class Tint { ACCENT, CHECK, ERROR, CANCEL }

    /** The glyph at the start of the sheet's bottom bar once the tool has stopped. */
    enum class SheetGlyph { CHECK_CIRCLE, ERROR, CANCEL, CLOCK }

    data class SheetStatus(val glyph: SheetGlyph, val tint: Tint, val label: Int)

    fun isLive(status: ToolBlockStatus?): Boolean =
        status == ToolBlockStatus.RUNNING || status == ToolBlockStatus.STREAMING || status == ToolBlockStatus.PENDING

    fun isFailure(status: ToolBlockStatus?): Boolean =
        status == ToolBlockStatus.FAILED || status == ToolBlockStatus.TIMEOUT

    /** Pill glyph colour: the tool's own accent while running or unknown. */
    fun pillTint(status: ToolBlockStatus?): Tint = when {
        isFailure(status) -> Tint.ERROR
        status == ToolBlockStatus.CANCELLED -> Tint.CANCEL
        status == ToolBlockStatus.SUCCESS -> Tint.CHECK
        else -> Tint.ACCENT
    }

    /** A failure swaps the tool glyph for the error glyph, so it doesn't rely on colour. */
    fun pillUsesErrorGlyph(status: ToolBlockStatus?): Boolean = isFailure(status)

    /** What TalkBack says for the pill's state; null (no state) for an unknown status. */
    fun pillStateLabel(status: ToolBlockStatus?): Int? = when {
        isFailure(status) -> R.string.overlay_completion_failed
        status == ToolBlockStatus.CANCELLED -> R.string.overlay_completion_cancelled
        status == ToolBlockStatus.SUCCESS -> R.string.overlay_completion_completed
        isLive(status) -> R.string.backup_history_running
        else -> null
    }

    /** The sheet's stopped-state glyph; an unknown status reads as completed. */
    fun sheetStatus(status: ToolBlockStatus?): SheetStatus = when (status) {
        ToolBlockStatus.FAILED -> SheetStatus(SheetGlyph.ERROR, Tint.ERROR, R.string.overlay_completion_failed)
        ToolBlockStatus.TIMEOUT -> SheetStatus(SheetGlyph.CLOCK, Tint.ERROR, R.string.overlay_completion_failed)
        ToolBlockStatus.CANCELLED -> SheetStatus(SheetGlyph.CANCEL, Tint.CANCEL, R.string.overlay_completion_cancelled)
        else -> SheetStatus(SheetGlyph.CHECK_CIRCLE, Tint.CHECK, R.string.overlay_completion_completed)
    }

    /** The status word in the clipboard text (not localized: it is meant for pasting back). */
    fun clipboardWord(status: ToolBlockStatus?): String {
        if (status == null) return "unknown"
        return when (status) {
            ToolBlockStatus.CANCELLED -> "cancelled"
            ToolBlockStatus.FAILED -> "error"
            ToolBlockStatus.PENDING, ToolBlockStatus.RUNNING, ToolBlockStatus.STREAMING -> "running"
            ToolBlockStatus.SUCCESS -> "success"
            ToolBlockStatus.TIMEOUT -> "timeout"
        }
    }
}
