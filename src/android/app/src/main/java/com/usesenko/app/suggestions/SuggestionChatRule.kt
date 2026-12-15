package com.usesenko.app.suggestions

/** Decides whether a chat ended on Senko's question. */
object SuggestionChatRule {
    /** One message in order; [text] is the message's text, null when it has none (tool-only rows). */
    data class Row(val isAssistant: Boolean, val text: String?)

    /**
     * True when the last assistant message with text ends in a question mark and the person has not
     * replied since.
     */
    fun endedOpen(messages: List<Row>): Boolean {
        val index = messages.indexOfLast { it.isAssistant && !it.text.isNullOrBlank() }
        if (index < 0) return false
        if (messages.drop(index + 1).any { !it.isAssistant }) return false
        val text = messages[index].text.orEmpty().trim()
        return listOf("?", "？", "؟").any { text.endsWith(it) }
    }
}
