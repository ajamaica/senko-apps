package com.usesenko.app.ui.chat.screen

import androidx.compose.ui.text.TextRange
import androidx.compose.ui.text.input.TextFieldValue
import com.usesenko.app.ui.chat.ComposerSendState
import com.usesenko.app.ui.chat.PASTE_AS_FILE_THRESHOLD
import com.usesenko.app.ui.chat.foldLongPasteIfNeeded

/**
 * What the chat composer's send circle shows, and when a keypress or an edit counts as a send.
 *
 * Content is non-blank text or at least one attachment (an image-only "look at this" is a valid
 * message, iOS parity). While a reply streams, content queues behind it and an empty composer
 * offers Stop instead.
 */
internal object ComposerSendRules {

    /** IME commits that arrive this soon after a send are leftovers of the cleared text (T217-2). */
    const val IME_RESIDUE_WINDOW_MS = 300L

    fun hasContent(text: String, attachmentCount: Int): Boolean = text.isNotBlank() || attachmentCount > 0

    fun buttonState(text: String, attachmentCount: Int, streaming: Boolean): ComposerSendState {
        val content = hasContent(text, attachmentCount)
        return when {
            streaming && !content -> ComposerSendState.STOP
            !content -> ComposerSendState.SEND_DISABLED
            streaming -> ComposerSendState.ENQUEUE
            else -> ComposerSendState.SEND
        }
    }

    fun testTag(state: ComposerSendState): String =
        if (state == ComposerSendState.STOP) "chat.composer.stop" else "chat.composer.send"

    /** Voice / Pinyin IMEs replay their pending candidate after the field was cleared by a send. */
    fun isImeResidue(nowMs: Long, lastSendMs: Long, newText: String): Boolean =
        newText.isNotEmpty() && nowMs - lastSendMs < IME_RESIDUE_WINDOW_MS

    /**
     * A soft keyboard in multi-line mode delivers Return as a plain '\n' through onValueChange.
     * Exactly one new character, a newline, sitting just before the caret, is one Return press; a
     * paste with newlines adds more than one character and stays an edit.
     */
    fun isSoftEnterSend(oldText: String, newText: String, caret: Int, sendOnEnter: Boolean, mentionOpen: Boolean): Boolean {
        if (!sendOnEnter || mentionOpen) return false
        if (newText.length != oldText.length + 1) return false
        if (newlines(newText) != newlines(oldText) + 1) return false
        return caret >= 1 && caret <= newText.length && newText[caret - 1] == '\n'
    }

    private fun newlines(s: String): Int = s.count { it == '\n' }

    /** Whether a folded paste of [length] chars first tries to become a file chip. */
    fun pasteGoesToFile(length: Int): Boolean = length > PASTE_AS_FILE_THRESHOLD
}

/** The effects a send performs, in the order the composer needs them. */
internal interface ComposerSendEffects {
    /** Runs [text] as a slash command when it is one (the VM's tryExecuteInputAsSlashCommand). */
    fun runAsSlashCommand(text: String): Boolean
    fun stampSendTime()
    fun endSlashSession()
    fun clearInput()
    fun releaseComposer()
    fun sendMessage(text: String)
    fun noteInputMode()
    /** Drop the scrolled-away intent and pin the list twice under [source]/initial and /settle. */
    fun followNewTurn(source: String)
}

/**
 * The composer's two send paths. Both run a slash command locally when the text is one; otherwise
 * they clear the field before sending so IME residue lands in an empty field, then follow the new
 * turn. The tap / swipe path also ends the slash session first (T-android-slash-send-keeps-text);
 * the Return path never did, and keeps not doing so.
 */
internal object ComposerSend {

    const val TAP_SOURCE = "SEND-PATH"
    const val RETURN_SOURCE = "SEND-PATH(keyboard-imeAction)"

    fun sendOrEnqueue(text: String, fx: ComposerSendEffects) {
        if (fx.runAsSlashCommand(text)) {
            fx.clearInput()
            fx.releaseComposer()
            return
        }
        fx.stampSendTime()
        fx.endSlashSession()
        fx.clearInput()
        fx.releaseComposer()
        fx.sendMessage(text)
        fx.noteInputMode()
        fx.followNewTurn(TAP_SOURCE)
    }

    /** Return / IME-send. False when there is nothing to send, so the key falls through. */
    fun returnSend(text: String, attachmentCount: Int, fx: ComposerSendEffects): Boolean {
        if (!ComposerSendRules.hasContent(text, attachmentCount)) return false
        if (fx.runAsSlashCommand(text)) {
            fx.clearInput()
            fx.releaseComposer()
            return true
        }
        fx.stampSendTime()
        fx.clearInput()
        fx.releaseComposer()
        fx.sendMessage(text)
        fx.noteInputMode()
        fx.followNewTurn(RETURN_SOURCE)
        return true
    }
}

/** What one edit of the composer field does, step by step (the field's onValueChange). */
internal interface ComposerEditEffects {
    fun captureReplacement(old: TextFieldValue, new: TextFieldValue)
    fun returnSend()
    /** Stores [pasted] as a file chip; false when the write failed. */
    fun stashAsFile(pasted: String): Boolean
    /** Stores [pasted] behind a `[Pasted#N]` marker and returns the marker. */
    fun stashAsPlaceholder(pasted: String): String
    fun showField(value: TextFieldValue)
    fun publishText(text: String)
    fun refreshMentions(text: String, caret: Int)
}

internal object ComposerEdit {

    /**
     * Applies [new] after [old]. Drops IME residue, learns from select-and-replace edits, turns a
     * soft Return into a send, folds a long paste before the menus see it, then publishes the text
     * (only when it changed) and refreshes the mention picker on every edit and caret move.
     */
    fun apply(
        old: TextFieldValue,
        new: TextFieldValue,
        publishedText: String,
        nowMs: Long,
        lastSendMs: Long,
        sendOnEnter: Boolean,
        mentionOpen: Boolean,
        fx: ComposerEditEffects,
    ) {
        if (ComposerSendRules.isImeResidue(nowMs, lastSendMs, new.text)) return
        fx.captureReplacement(old, new)
        if (ComposerSendRules.isSoftEnterSend(old.text, new.text, new.selection.end, sendOnEnter, mentionOpen)) {
            fx.returnSend()
            return
        }
        val value = foldLongPasteIfNeeded(old, new) { pasted ->
            when {
                ComposerSendRules.pasteGoesToFile(pasted.length) && fx.stashAsFile(pasted) -> ""
                else -> fx.stashAsPlaceholder(pasted)
            }
        }
        fx.showField(value)
        if (value.text != publishedText) fx.publishText(value.text)
        fx.refreshMentions(value.text, value.selection.end)
    }

    /** The field value to show for the VM's [text], or null when the field already shows it. */
    fun synced(fieldText: String, text: String, pendingCaret: Int?): TextFieldValue? {
        if (fieldText == text) return null
        val caret = pendingCaret?.coerceIn(0, text.length) ?: text.length
        return TextFieldValue(text = text, selection = TextRange(caret), composition = null)
    }

    /** The field after removing a folded paste's [marker] (first occurrence), or null when absent. */
    fun withoutMarker(text: String, marker: String): TextFieldValue? {
        val at = text.indexOf(marker)
        if (at < 0) return null
        return TextFieldValue(text = text.removeRange(at, at + marker.length), selection = TextRange(at))
    }
}

/** Hardware keys the composer field claims. */
internal enum class ComposerKey { TAB, UP, DOWN, ENTER, ESCAPE, OTHER }

/** Where a key goes. [CommitMention] says what happens when no mention row is selected. */
internal sealed interface KeyRoute {
    data object CompleteSlash : KeyRoute
    data object MentionUp : KeyRoute
    data object MentionDown : KeyRoute
    data class CommitMention(val otherwise: KeyRoute) : KeyRoute
    data object DismissMention : KeyRoute
    data object ReturnSend : KeyRoute
    /** Swallowed with no effect. */
    data object Consume : KeyRoute
    data object Unhandled : KeyRoute
}

internal object ComposerKeys {

    /**
     * Tab fills in the first slash row (shell convention); the mention picker owns the arrows,
     * Return, Tab and Escape while it is open; an unclaimed Return sends when the preference is on
     * and Shift is up. Only key-down events are claimed.
     */
    fun route(
        key: ComposerKey,
        keyDown: Boolean,
        shift: Boolean,
        slashOpen: Boolean,
        hasSlashRow: Boolean,
        mentionOpen: Boolean,
        sendOnEnter: Boolean,
    ): KeyRoute {
        if (!keyDown) return KeyRoute.Unhandled
        if (key == ComposerKey.TAB && slashOpen && hasSlashRow) return KeyRoute.CompleteSlash
        val returnRoute = if (key == ComposerKey.ENTER && !shift && sendOnEnter) KeyRoute.ReturnSend else KeyRoute.Unhandled
        if (mentionOpen) {
            when (key) {
                ComposerKey.UP -> return KeyRoute.MentionUp
                ComposerKey.DOWN -> return KeyRoute.MentionDown
                ComposerKey.ESCAPE -> return KeyRoute.DismissMention
                ComposerKey.TAB -> return KeyRoute.CommitMention(otherwise = KeyRoute.Consume)
                ComposerKey.ENTER -> return KeyRoute.CommitMention(otherwise = returnRoute)
                ComposerKey.OTHER -> Unit
            }
        }
        return returnRoute
    }
}

/** How a swipe on the composer ended. */
internal enum class SwipeEnd { SEND, FOCUS, NONE }

/**
 * Swipe-up-to-send on the composer (iOS parity). The drag is claimed once it travelled [slopPx]
 * vertically and more vertically than sideways; from then on an upward drag with text shows
 * progress toward [triggerPx], with one haptic each time it crosses [ARM_FRACTION]. Releasing armed
 * sends; an upward swipe on an empty, unfocused composer opens the keyboard instead.
 */
internal class SwipeToSendTracker(private val slopPx: Float, private val triggerPx: Float) {

    var progress: Float = 0f
        private set
    private var dx = 0f
    private var dy = 0f
    private var claimed = false

    /** Feeds one pointer delta; true when the gesture is claimed (the change must be consumed). */
    fun onDelta(deltaX: Float, deltaY: Float, hasText: Boolean, haptic: () -> Unit): Boolean {
        dx += deltaX
        dy += deltaY
        if (!claimed) {
            val vertical = kotlin.math.abs(dy)
            if (vertical < slopPx || vertical <= kotlin.math.abs(dx)) return false
            claimed = true
        }
        progress = when {
            dy >= 0f || !hasText -> 0f
            else -> {
                val next = (-dy / triggerPx).coerceIn(0f, 1f)
                if (next >= ARM_FRACTION && progress < ARM_FRACTION) haptic()
                next
            }
        }
        return true
    }

    /** Ends the gesture; progress always returns to zero. Only a swipe with text can send. */
    fun finish(hasText: Boolean, inputFocused: Boolean): SwipeEnd {
        val armed = progress >= ARM_FRACTION
        progress = 0f
        val swipedUp = claimed && dy < 0f && kotlin.math.abs(dy) > kotlin.math.abs(dx)
        return when {
            !swipedUp -> SwipeEnd.NONE
            hasText -> if (armed) SwipeEnd.SEND else SwipeEnd.NONE
            !inputFocused -> SwipeEnd.FOCUS
            else -> SwipeEnd.NONE
        }
    }

    companion object {
        const val ARM_FRACTION = 0.8f
    }
}
