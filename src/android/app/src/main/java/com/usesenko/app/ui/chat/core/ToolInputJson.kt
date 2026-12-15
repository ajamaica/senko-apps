package com.usesenko.app.ui.chat.core

import org.json.JSONObject

/**
 * Small JSON helpers for tool calls: escaping text for hand-assembled
 * parts_json, reading a string field out of tool input that is still
 * streaming (and so not yet valid JSON), and flattening arguments for the
 * loop detector.
 */
internal object ToolInputJson {

    /** [text] as a JSON string literal, quotes included. */
    fun quote(text: String): String = buildString(text.length + 2) {
        append('"')
        for (c in text) {
            when {
                c == '"' -> append("\\\"")
                c == '\\' -> append("\\\\")
                c == '\n' -> append("\\n")
                c == '\r' -> append("\\r")
                c == '\t' -> append("\\t")
                c.code < 0x20 -> append(String.format("\\u%04x", c.code))
                else -> append(c)
            }
        }
        append('"')
    }

    /**
     * The value of string field [key] in possibly truncated JSON, read up to
     * its closing quote or to the end of what has arrived. Null when the key
     * has not appeared yet. Tries `"key": "` before `"key":"` (iOS
     * `extractPartialStringValue`).
     */
    fun partialString(key: String, json: String): String? {
        for (opening in arrayOf("\"$key\": \"", "\"$key\":\"")) {
            val at = json.indexOf(opening)
            if (at < 0) continue
            return unescape(untilClosingQuote(json, at + opening.length))
        }
        return null
    }

    /** Characters from [from] up to the first quote not preceded by a backslash escape. */
    private fun untilClosingQuote(s: String, from: Int): String {
        var i = from
        while (i < s.length) {
            when (s[i]) {
                '\\' -> i += 2
                '"' -> return s.substring(from, i)
                else -> i++
            }
        }
        return s.substring(from)
    }

    /**
     * Sequential replace of the common escapes. Order is significant and
     * kept from the original: `\\n` (escaped backslash + n) therefore comes
     * out as a backslash followed by a real newline.
     */
    private fun unescape(s: String): String = sequenceOf(
        "\\n" to "\n",
        "\\t" to "\t",
        "\\\"" to "\"",
        "\\/" to "/",
        "\\\\" to "\\",
    ).fold(s) { acc, (from, to) -> acc.replace(from, to) }

    /**
     * Tool arguments as a map for loop detection. Blank or unparseable input
     * gives an empty map; JSON null values become Kotlin null.
     */
    fun params(argsJson: String): Map<String, Any?> {
        if (argsJson.isBlank()) return emptyMap()
        val obj = runCatching { JSONObject(argsJson) }.getOrNull() ?: return emptyMap()
        val out = HashMap<String, Any?>(obj.length())
        for (key in obj.keys()) {
            val value = obj.get(key)
            out[key] = value.takeUnless { it == JSONObject.NULL }
        }
        return out
    }
}
