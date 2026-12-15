package com.usesenko.app.ui.chat.text

/** The primary clip, as the round trip in [SelectionClipboard] touches it. [C] is a whole clip. */
internal interface ClipSlot<C> {
    fun read(): C?
    fun readText(): String?
    fun write(clip: C)
    fun clear()
}

/**
 * Compose hands a text toolbar the selection only through its copy callback, so reading the selected
 * text means going through the clipboard and leaving it as it was found.
 */
internal object SelectionClipboard {

    /** Runs [write] and calls [confirm] only if it succeeded, so a failed copy never reads as copied. */
    inline fun confirmWrite(write: () -> Boolean, report: (RuntimeException) -> Unit, confirm: () -> Unit) {
        val wrote = try {
            write()
        } catch (e: RuntimeException) {
            report(e)
            false
        }
        if (wrote) confirm()
    }

    /**
     * Runs [copy] and returns the trimmed text it put on the clipboard, or null when it put nothing
     * there. The clip is emptied first, so a [copy] that does nothing cannot pass off the user's own
     * clip as the selection; afterwards the saved clip returns, or the clipboard stays empty if it was.
     * A clipboard that can't be read is left alone, because the clip could not be put back. Never throws.
     */
    fun <C> selectedText(slot: ClipSlot<C>, report: (RuntimeException) -> Unit = {}, copy: () -> Unit): String? {
        val saved = try {
            slot.read()
        } catch (e: RuntimeException) {
            report(e)
            return null
        }
        try {
            slot.clear()
            copy()
            return slot.readText()?.trim()?.takeIf { it.isNotEmpty() }
        } catch (e: RuntimeException) {
            report(e)
            return null
        } finally {
            try {
                if (saved != null) slot.write(saved) else slot.clear()
            } catch (e: RuntimeException) {
                report(e)
            }
        }
    }
}
