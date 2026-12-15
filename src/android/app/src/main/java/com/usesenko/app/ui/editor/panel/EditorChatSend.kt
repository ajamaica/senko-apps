package com.usesenko.app.ui.editor.panel

/**
 * What the Ask Senko panel's composer sends (iOS twin: EditorChatSend). [aboutFormat] is the "About: %1$s" string
 * resource (R.string.editor_chat_about) in the user's language; the default is the English wording, for tests.
 */
object EditorChatSend {
    const val DEFAULT_ABOUT = "About: %1\$s"
    private const val LABEL = "%1\$s"

    /** "About: <label>" in the user's language. */
    fun aboutLine(label: String, aboutFormat: String = DEFAULT_ABOUT): String = aboutFormat.replace(LABEL, label)

    /**
     * The typed text, plus "About: <chip>" on its own paragraph when the editor shows a chip, so the saved message says
     * what it was about (spec §4.4). Text that already ends with that exact paragraph is sent as it is. With no typed
     * text (an attachment-only send) the message is just the line.
     */
    fun outgoingText(text: String, chip: EditorPanelChip?, aboutFormat: String = DEFAULT_ABOUT): String {
        chip ?: return text
        val line = aboutLine(chip.label, aboutFormat)
        if (text.isBlank()) return line
        val paragraph = "\n\n" + line
        return if (text == line || text.endsWith(paragraph)) text else text + paragraph
    }

    /**
     * A sent message put back in the composer: its trailing "About: …" paragraph (any label, in the user's language)
     * taken off, so the next send adds the chip's line once. A message that is only that line (an attachment-only send)
     * comes back empty. A last paragraph of several lines, or one that is only the wording without a label, is left
     * alone.
     */
    fun strippingAboutLine(text: String, aboutFormat: String = DEFAULT_ABOUT): String {
        val parts = aboutFormat.split(LABEL)
        if (parts.size != 2) return text
        val split = text.lastIndexOf("\n\n")
        val last = if (split < 0) text else text.substring(split + 2)
        val (before, after) = parts
        if ('\n' in last || !last.startsWith(before) || !last.endsWith(after) || last.length <= before.length + after.length) return text
        return if (split < 0) "" else text.substring(0, split)
    }
}
