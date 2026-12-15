package com.usesenko.app.webapp

import java.io.File
import java.io.IOException

/** Finds the first usable local icon in the bounded HTML prefix. */
object WebAppIconExtractor {
    data class IconCandidate(val localPath: String)

    private val whitespace = Regex("\\s")

    fun extractFromHtml(htmlPath: String): IconCandidate? {
        val source = File(htmlPath)
        if (!source.isFile) return null
        val directory = source.parentFile ?: return null
        val text = try {
            source.inputStream().use { input ->
                val bytes = ByteArray(262144)
                var count = 0
                while (count < bytes.size) {
                    val read = input.read(bytes, count, bytes.size - count)
                    if (read < 0) break
                    count += read
                }
                String(bytes, 0, count, Charsets.UTF_8)
            }
        } catch (_: IOException) {
            return null
        }

        var cursor = 0
        while (cursor < text.length) {
            val start = text.indexOf('<', cursor)
            if (start < 0) return null
            cursor = start + 1
            val afterName = start + 5
            if (!asciiAt(text, start + 1, "link") ||
                afterName >= text.length || !isSpace(text[afterName])
            ) continue
            val end = text.indexOf('>', afterName)
            if (end < 0) return null
            cursor = end + 1
            val attributes = text.substring(afterName, end)
            if (quotedValues(attributes, "rel").none(::isIconRelation)) continue
            val href = quotedValues(attributes, "href").firstOrNull() ?: continue
            if ("://" in href || href.startsWith("data:")) continue
            val icon = File(directory, href)
            if (icon.isFile) return IconCandidate(icon.absolutePath)
        }
        return null
    }

    private fun isIconRelation(value: String): Boolean {
        if (asciiEquals(value, "icon") || asciiEquals(value, "apple-touch-icon")) return true
        if (value.length < 13 || !asciiAt(value, 0, "shortcut") ||
            !asciiAt(value, value.length - 4, "icon")
        ) return false
        return (8 until value.length - 4).all { isSpace(value[it]) }
    }

    // Scan every attribute-name occurrence: legacy saved pages can contain
    // prefixed names and mixed quote delimiters, which remain compatible.
    private fun quotedValues(text: String, name: String): Sequence<String> = sequence {
        for (start in 0..text.length - name.length) {
            if (!asciiAt(text, start, name)) continue
            var position = start + name.length
            while (position < text.length && isSpace(text[position])) position++
            if (position >= text.length || text[position] != '=') continue
            position++
            while (position < text.length && isSpace(text[position])) position++
            if (position >= text.length || !isQuote(text[position])) continue
            val content = ++position
            while (position < text.length && !isQuote(text[position])) position++
            if (position < text.length && position > content) yield(text.substring(content, position))
        }
    }

    private fun isQuote(value: Char) = value == '\'' || value == '"'
    private fun isSpace(value: Char) = whitespace.matches(value.toString())
    private fun asciiEquals(value: String, expected: String) =
        value.length == expected.length && asciiAt(value, 0, expected)

    private fun asciiAt(value: String, start: Int, expected: String): Boolean {
        if (start < 0 || start + expected.length > value.length) return false
        return expected.indices.all { offset ->
            val character = value[start + offset]
            val folded = if (character in 'A'..'Z') character + 32 else character
            folded == expected[offset]
        }
    }
}
