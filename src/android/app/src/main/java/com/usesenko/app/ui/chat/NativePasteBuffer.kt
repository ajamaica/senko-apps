package com.usesenko.app.ui.chat

import androidx.compose.ui.text.TextRange
import androidx.compose.ui.text.input.TextFieldValue

data class PastedText(val id: Int, val text: String) {
    val placeholder get() = placeholderFor(id)
    val preview get() = text.lineSequence().map(String::trim).firstOrNull(String::isNotEmpty).orEmpty().take(60)
    companion object { fun placeholderFor(id: Int) = "[Pasted#$id]" }
}

sealed class PasteChunk {
    data class Text(val value: String) : PasteChunk()
    data class Pasted(val id: Int) : PasteChunk()
}

object PastedMedia {
    const val PASTED_FILENAME_PREFIX = "Pasted#"
    const val MIME = "text/plain"
    const val MISSING_PLACEHOLDER = "[pasted content unavailable — the stored text file is missing]"
    fun fileNameFor(id: Int) = "$PASTED_FILENAME_PREFIX$id.txt"
    fun isPastedRef(mimeType: String?, originalFileName: String?) =
        mimeType == MIME && originalFileName?.startsWith(PASTED_FILENAME_PREFIX) == true
}

const val PASTE_AS_FILE_THRESHOLD = 15_000

fun splitPastePlaceholders(text: String, buffer: List<PastedText>): Pair<List<PasteChunk>, Set<Int>> {
    val known = buffer.mapTo(HashSet()) { it.id }
    val chunks = ArrayList<PasteChunk>()
    val used = linkedSetOf<Int>()
    var literal = 0
    var search = 0
    while (known.isNotEmpty() && search < text.length) {
        val bracket = text.indexOf('[', search)
        if (bracket < 0) break
        search = bracket + 1
        if (!text.startsWith("[Pasted#", bracket) && !text.startsWith("[pasted#", bracket)) continue
        val digits = bracket + 8
        var end = digits
        while (end < text.length && text[end] in '0'..'9') end++
        if (end == digits || end == text.length || text[end] != ']') continue
        val id = text.substring(digits, end).toIntOrNull() ?: continue
        if (id !in known) continue
        if (literal < bracket) chunks += PasteChunk.Text(text.substring(literal, bracket))
        chunks += PasteChunk.Pasted(id)
        used += id
        literal = end + 1
        search = literal
    }
    if (literal < text.length) chunks += PasteChunk.Text(text.substring(literal))
    return chunks to used
}

fun expandPastePlaceholders(text: String, buffer: List<PastedText>): Pair<String, Set<Int>> {
    val (pieces, used) = splitPastePlaceholders(text, buffer)
    if (used.isEmpty()) return text to used
    val entries = buffer.associate { it.id to it.text }
    return buildString {
        pieces.forEach { part ->
            append(when (part) {
                is PasteChunk.Text -> part.value
                is PasteChunk.Pasted -> entries.getValue(part.id)
            })
        }
    } to used
}

fun isLongPastedText(inserted: String): Boolean {
    var letters = 0
    var words = 0
    var previousWasSeparator = true
    inserted.forEach { char ->
        if (char in 'a'..'z' || char in 'A'..'Z') letters++
        val separator = char == ' ' || char == '\n' || char == '\r' || char == '\t'
        if (!separator && previousWasSeparator) words++
        previousWasSeparator = separator
    }
    return if (letters > inserted.length / 2) words > 1000 else inserted.length > 1200
}

fun foldLongPasteIfNeeded(old: TextFieldValue, new: TextFieldValue, stash: (String) -> String): TextFieldValue {
    if (new.text.length <= old.text.length) return new
    val start = old.text.commonPrefixWith(new.text).length
    val unchangedTail = old.text.substring(start).commonSuffixWith(new.text.substring(start)).length
    val end = new.text.length - unchangedTail
    val addition = new.text.substring(start, end)
    if (!isLongPastedText(addition)) return new
    val token = stash(addition)
    return TextFieldValue(new.text.replaceRange(start, end, token), TextRange(start + token.length))
}
