package com.usesenko.app.office.core

import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.booleanOrNull
import kotlinx.serialization.json.doubleOrNull
import kotlinx.serialization.json.longOrNull

/**
 * The `document` card: the fence `senko-docs` prints and its parsing
 * (src/shared/blocks/document/README.md). iOS mirror: DocsCard.swift.
 */
object DocsCard {
    const val LANGUAGE = "document"
    const val MAX_BYTES = 4096
    const val MAX_TITLE = 120
    const val MAX_PREVIEW = 280
    const val MAX_WORDS = 2_147_483_647L
    const val FOLDER = "/var/senko/shared/Documents/"
    const val LINK_PREFIX = "senko://shared/Documents/"

    data class Card(val path: String, val title: String, val preview: String?, val words: Int?) {
        /** The file name `F` after the Documents folder. */
        val fileName: String get() = path.substring(FOLDER.length)

        /** What Open passes to `openURL`. */
        val link: String get() = LINK_PREFIX + percentEncoded(fileName)
    }

    // The fence

    /** The whole fence, keys in the order v, path, title, preview, words, from the body's plain text as the Rust core
     *  gives it (`plainText` of WD_OUTLINE and the AI edits). */
    fun fence(path: String, title: String, plainText: String): String {
        var shown = trimmed(cut(trimmed(title), MAX_TITLE))
        if (shown.isEmpty()) shown = stem(path.substringAfterLast('/'))
        val preview = trimmed(cut(trimmed(plainText), MAX_PREVIEW))
        val json = StringBuilder("{\"v\":1,\"path\":\"").append(quoted(path)).append("\",\"title\":\"").append(quoted(shown)).append('"')
        if (preview.isNotEmpty()) json.append(",\"preview\":\"").append(quoted(preview)).append('"')
        json.append(",\"words\":").append(words(plainText)).append('}')
        return "```$LANGUAGE\n$json\n```"
    }

    /** Tokens of [plainText] separated by `White_Space`. */
    fun words(plainText: String): Int {
        var count = 0
        var inWord = false
        plainText.codePoints().forEach { cp ->
            if (isWhiteSpace(cp)) {
                inWord = false
            } else if (!inWord) {
                inWord = true
                count++
            }
        }
        return count
    }

    // Parsing

    /** The card, or null when the body breaks a rule (it then renders as a code block). */
    fun parse(body: String): Card? {
        if (body.toByteArray(Charsets.UTF_8).size > MAX_BYTES) return null
        val obj = try {
            Json.parseToJsonElement(body) as? JsonObject
        } catch (e: Exception) {
            null
        } ?: return null
        obj["v"]?.let { v ->
            if (v !is JsonPrimitive || v.isString || v.booleanOrNull != null || v.doubleOrNull != 1.0) return null
        }
        val path = (obj["path"] as? JsonPrimitive)?.takeIf { it.isString }?.content ?: return null
        val name = fileName(path) ?: return null
        var title = (obj["title"] as? JsonPrimitive)?.takeIf { it.isString }?.content?.let { cut(trimmed(it), MAX_TITLE) } ?: ""
        if (title.isEmpty()) title = stem(name)
        val preview = (obj["preview"] as? JsonPrimitive)?.takeIf { it.isString }?.content?.let { cut(trimmed(it), MAX_PREVIEW) }
        val words = (obj["words"] as? JsonPrimitive)
            ?.takeIf { !it.isString && it.booleanOrNull == null && INTEGER.matches(it.content) }
            ?.longOrNull?.takeIf { it in 0..MAX_WORDS }?.toInt()
        return Card(path, title, preview?.takeIf { it.isNotEmpty() }, words)
    }

    private val INTEGER = Regex("-?[0-9]+")

    /** The file name of a card path, or null when the path isn't a `.docx` directly in the Documents folder. */
    fun fileName(path: String): String? {
        if (!path.startsWith(FOLDER)) return null
        val name = path.substring(FOLDER.length)
        if (name.contains('/') || name.contains('\u0000') || !hasDocxExtension(name)) return null
        val stem = stem(name)
        return if (stem.isEmpty() || stem == "." || stem == "..") null else name
    }

    // Shared helpers

    fun hasDocxExtension(name: String): Boolean {
        val count = name.codePointCount(0, name.length)
        if (count < 5) return false
        return name.substring(name.offsetByCodePoints(0, count - 5)).lowercase() == ".docx"
    }

    /** The name without a trailing `.docx` (any case). */
    fun stem(name: String): String =
        if (hasDocxExtension(name)) name.substring(0, name.offsetByCodePoints(0, name.codePointCount(0, name.length) - 5)) else name

    /** Every UTF-8 byte outside the RFC 3986 unreserved characters as `%XX`. */
    fun percentEncoded(text: String): String = buildString {
        for (byte in text.toByteArray(Charsets.UTF_8)) {
            val b = byte.toInt() and 0xFF
            val c = b.toChar()
            if (c in 'A'..'Z' || c in 'a'..'z' || c in '0'..'9' || c == '-' || c == '.' || c == '_' || c == '~') {
                append(c)
            } else {
                append('%').append(HEX_UPPER[b shr 4]).append(HEX_UPPER[b and 0xF])
            }
        }
    }

    private const val HEX_UPPER = "0123456789ABCDEF"
    private const val HEX_LOWER = "0123456789abcdef"

    /** Unicode NFC. */
    fun precomposed(text: String): String = java.text.Normalizer.normalize(text, java.text.Normalizer.Form.NFC)

    /** Unicode `White_Space`. */
    fun isWhiteSpace(cp: Int): Boolean = when (cp) {
        in 0x09..0x0D, 0x20, 0x85, 0xA0, 0x1680, in 0x2000..0x200A, 0x2028, 0x2029, 0x202F, 0x205F, 0x3000 -> true
        else -> false
    }

    fun trimmed(text: String): String {
        var start = 0
        var end = text.length
        while (start < end) {
            val cp = text.codePointAt(start)
            if (!isWhiteSpace(cp)) break
            start += Character.charCount(cp)
        }
        while (end > start) {
            val cp = text.codePointBefore(end)
            if (!isWhiteSpace(cp)) break
            end -= Character.charCount(cp)
        }
        return text.substring(start, end)
    }

    /** The first [limit] code points. */
    fun cut(text: String, limit: Int): String =
        if (text.codePointCount(0, text.length) <= limit) text else text.substring(0, text.offsetByCodePoints(0, limit))

    /** JSON string content: `"`, `\` and control characters escaped; everything else raw. */
    fun quoted(text: String): String = buildString {
        for (c in text) {
            when {
                c == '"' -> append("\\\"")
                c == '\\' -> append("\\\\")
                c == '\b' -> append("\\b")
                c == '\u000C' -> append("\\f")
                c == '\n' -> append("\\n")
                c == '\r' -> append("\\r")
                c == '\t' -> append("\\t")
                c.code < 0x20 -> append("\\u00").append(HEX_LOWER[c.code shr 4]).append(HEX_LOWER[c.code and 0xF])
                else -> append(c)
            }
        }
    }
}
