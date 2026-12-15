package com.usesenko.app.office.core

import org.json.JSONArray
import org.json.JSONObject

/**
 * Writes `senko-docs` output (SPEC.md "Agent tool and Draft with Senko" B.12) as JSON that
 * never escapes `/`. The model reads stdout as text, so a `link` such as
 * `senko://shared/Documents/X.docx` must appear as written. Android's own org.json escapes
 * every `/`, so this writer doesn't use `toString`. Escapes: `"` `\` and the control
 * characters (`\b \f \n \r \t`, else `\u00XX` in lowercase hex); everything else is written
 * as is. The layout is org.json's: `indent` 0 is one line; otherwise one member per line,
 * with `": "`. Pinned by `agent/output-strings.json`. iOS mirror: `.withoutEscapingSlashes`.
 */
object DocsJson {
    fun write(value: Any?, indent: Int = 0): String = StringBuilder().also { append(it, value, indent, 0) }.toString()

    /** One JSON string literal, quotes included. */
    fun quote(text: String): String = StringBuilder().also { quote(it, text) }.toString()

    private fun append(out: StringBuilder, value: Any?, indent: Int, depth: Int) {
        when (value) {
            null, JSONObject.NULL -> out.append("null")
            is String -> quote(out, value)
            is Boolean -> out.append(value)
            is Number -> out.append(JSONObject.numberToString(value))
            is JSONObject -> {
                val keys = value.keys().asSequence().toList()
                if (keys.isEmpty()) {
                    out.append("{}")
                    return
                }
                out.append('{')
                keys.forEachIndexed { i, key ->
                    if (i > 0) out.append(',')
                    newline(out, indent, depth + 1)
                    quote(out, key)
                    out.append(if (indent > 0) ": " else ":")
                    append(out, value.opt(key), indent, depth + 1)
                }
                newline(out, indent, depth)
                out.append('}')
            }
            is JSONArray -> {
                if (value.length() == 0) {
                    out.append("[]")
                    return
                }
                out.append('[')
                for (i in 0 until value.length()) {
                    if (i > 0) out.append(',')
                    newline(out, indent, depth + 1)
                    append(out, value.opt(i), indent, depth + 1)
                }
                newline(out, indent, depth)
                out.append(']')
            }
            is Map<*, *> -> append(out, JSONObject(value), indent, depth)
            is Collection<*> -> append(out, JSONArray(value), indent, depth)
            else -> quote(out, value.toString())
        }
    }

    private fun newline(out: StringBuilder, indent: Int, depth: Int) {
        if (indent <= 0) return
        out.append('\n')
        repeat(indent * depth) { out.append(' ') }
    }

    private fun quote(out: StringBuilder, text: String) {
        out.append('"')
        for (c in text) {
            when (c) {
                '"' -> out.append("\\\"")
                '\\' -> out.append("\\\\")
                '\b' -> out.append("\\b")
                '\u000C' -> out.append("\\f")
                '\n' -> out.append("\\n")
                '\r' -> out.append("\\r")
                '\t' -> out.append("\\t")
                else -> if (c < ' ') out.append("\\u00").append(String.format("%02x", c.code)) else out.append(c)
            }
        }
        out.append('"')
    }
}
