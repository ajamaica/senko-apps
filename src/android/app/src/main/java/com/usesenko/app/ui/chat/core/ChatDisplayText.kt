package com.usesenko.app.ui.chat.core

/**
 * Text that lives in persisted parts for the MODEL but must never show in a
 * chat bubble. Applied only when rows are turned into UI messages; the DB and
 * the agent history keep the raw text (iOS behaves the same way).
 */
internal object ChatDisplayText {

    private const val REMINDER_OPEN = "<system-reminder>"
    private const val FILES_OPEN = "<user-attached-files>"
    private const val FILES_CLOSE = "</user-attached-files>"

    /** A whole reminder block plus the whitespace around it, across lines. */
    private val reminderBlock =
        Regex("\\s*<system-reminder>.*?</system-reminder>\\s*", RegexOption.DOT_MATCHES_ALL)

    /** [text] without any `<system-reminder>…</system-reminder>` blocks. */
    fun withoutReminders(text: String): String =
        if (REMINDER_OPEN in text) reminderBlock.replace(text, "") else text

    /**
     * [text] without its first `<user-attached-files>` inventory. An unclosed
     * inventory drops everything from the opening tag on.
     */
    fun withoutAttachedFiles(text: String): String {
        val open = text.indexOf(FILES_OPEN)
        if (open < 0) return text
        val close = text.indexOf(FILES_CLOSE, open)
        val tail = if (close < 0) "" else text.substring(close + FILES_CLOSE.length)
        return text.substring(0, open) + tail
    }

    /** True when [text] carries an attached-files inventory. */
    fun hasAttachedFiles(text: String): Boolean = FILES_OPEN in text

    /**
     * What a persisted text part shows in a bubble: both kinds of hidden text
     * removed, trimmed only if something was actually removed (untouched
     * text keeps its own spacing).
     */
    fun forBubble(raw: String): String {
        val cleaned = withoutAttachedFiles(withoutReminders(raw))
        return if (cleaned == raw) raw else cleaned.trim()
    }
}
