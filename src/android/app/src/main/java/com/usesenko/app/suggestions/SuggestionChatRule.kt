package com.usesenko.app.suggestions

/** Decides whether a chat ended on Senko's question or unanswered choices card. */
object SuggestionChatRule {
    /** One message in order; [text] is the message's text, null when it has none (tool-only rows). */
    data class Row(val isAssistant: Boolean, val text: String?)

    private val questionMarks = setOf('?', '？', '؟')
    private val trailingWrappers = setOf('*', '_', '~', '`', '"', '\'', '”', '’', '»', '」', '』', ')', ']', '}')
    private val sentenceBreakers = setOf('.', '!', '。', '！', '\n')
    private const val MAX_TRAILING_NOTE_LENGTH = 80

    /**
     * True when the last assistant message with text ends on a question (including trailing markdown,
     * quotes, emoji, or a brief closing remark) or a `choices` card, and the person has not replied since.
     */
    fun endedOpen(messages: List<Row>): Boolean {
        val index = messages.indexOfLast { it.isAssistant && !it.text.isNullOrBlank() }
        if (index < 0) return false
        if (messages.drop(index + 1).any { !it.isAssistant }) return false
        val text = messages[index].text.orEmpty().trim()
        if (endsWithChoicesCard(text)) return true
        if (endsWithQuestion(text)) return true
        return finalParagraphHasOpenQuestion(text)
    }

    private fun endsWithChoicesCard(text: String): Boolean {
        if (!text.endsWith("```")) return false
        val body = text.dropLast(3)
        val openIndex = body.lastIndexOf("```")
        if (openIndex < 0) return false
        val afterOpen = body.substring(openIndex + 3)
        val header = afterOpen.takeWhile { it != '\n' && it != '{' }.trim().lowercase()
        return header == "choices"
    }

    private fun endsWithQuestion(text: String): Boolean {
        var end = text.length
        while (end > 0) {
            val cp = Character.codePointBefore(text, end)
            val charCount = Character.charCount(cp)
            val isIgnorable = if (charCount == 1) {
                val ch = cp.toChar()
                ch.isWhitespace() || ch in trailingWrappers || isTrailingSymbol(cp)
            } else {
                isTrailingSymbol(cp)
            }
            if (isIgnorable) end -= charCount else break
        }
        if (end == 0) return false
        val lastCp = Character.codePointBefore(text, end)
        return Character.charCount(lastCp) == 1 && lastCp.toChar() in questionMarks
    }

    private fun finalParagraphHasOpenQuestion(text: String): Boolean {
        val lastParagraph = text.split("\n\n").map { it.trim() }.lastOrNull { it.isNotEmpty() } ?: return false
        if (lastParagraph.contains("```")) return false
        val qIndex = lastParagraph.indexOfLast { it in questionMarks }
        if (qIndex < 0) return false
        val after = lastParagraph.substring(qIndex + 1).trim()
        if (after.isEmpty() || after.length > MAX_TRAILING_NOTE_LENGTH || after.contains('\n')) return false
        var end = after.length
        while (end > 0 && (after[end - 1] in sentenceBreakers || after[end - 1] in trailingWrappers)) {
            end--
        }
        return after.substring(0, end).none { it in sentenceBreakers }
    }

    private fun isTrailingSymbol(codePoint: Int): Boolean {
        if (codePoint == 0xFE0F || codePoint == 0x200D) return true
        val type = Character.getType(codePoint)
        return type == Character.OTHER_SYMBOL.toInt() || (codePoint >= 0x1F000)
    }
}
