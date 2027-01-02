package com.usesenko.app.provider

import okio.Buffer
import okio.ByteString
import org.json.JSONArray
import org.json.JSONObject

/**
 * A JSON value as the UTF-8 bytes of its text: the same text `JSONObject.toString()` gives on Android, written
 * straight into the bytes a request sends. A request's whole history goes through here on every round of a run, so
 * runs of ordinary characters are copied as runs and no second copy of the text is made on the way.
 */
internal object JsonBytes {
    fun of(value: JSONObject): ByteString = Buffer().also { write(it, value) }.readByteString()

    fun write(out: Buffer, value: Any?) {
        when (value) {
            is JSONObject -> {
                out.writeByte('{'.code)
                var first = true
                for (name in value.keys()) {
                    if (first) first = false else out.writeByte(','.code)
                    string(out, name)
                    out.writeByte(':'.code)
                    write(out, value.opt(name))
                }
                out.writeByte('}'.code)
            }
            is JSONArray -> {
                out.writeByte('['.code)
                for (index in 0 until value.length()) {
                    if (index > 0) out.writeByte(','.code)
                    write(out, value.opt(index))
                }
                out.writeByte(']'.code)
            }
            null, JSONObject.NULL -> out.writeUtf8("null")
            is Boolean -> out.writeUtf8(if (value) "true" else "false")
            is Number -> out.writeUtf8(JSONObject.numberToString(value))
            else -> string(out, value.toString())
        }
    }

    /** Quoted as Android's JSON writer quotes: `"`, `\` and `/` behind a backslash, control characters by name or number. */
    private fun string(out: Buffer, text: String) {
        out.writeByte('"'.code)
        var start = 0
        val length = text.length
        var index = 0
        while (index < length) {
            val code = text[index].code
            if (code > '\\'.code || !ESCAPED[code]) { index++; continue }
            if (index > start) out.writeUtf8(text, start, index)
            when (code) {
                '"'.code, '\\'.code, '/'.code -> out.writeByte('\\'.code).writeByte(code)
                '\t'.code -> out.writeUtf8("\\t")
                '\b'.code -> out.writeUtf8("\\b")
                '\n'.code -> out.writeUtf8("\\n")
                '\r'.code -> out.writeUtf8("\\r")
                0x0C -> out.writeUtf8("\\f")
                else -> out.writeUtf8("\\u00").writeByte(HEX[code shr 4].code).writeByte(HEX[code and 15].code)
            }
            index++
            start = index
        }
        if (length > start) out.writeUtf8(text, start, length)
        out.writeByte('"'.code)
    }

    private const val HEX = "0123456789abcdef"
    private val ESCAPED = BooleanArray('\\'.code + 1) { it <= 0x1F || it == '"'.code || it == '\\'.code || it == '/'.code }
}
