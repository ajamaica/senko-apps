package com.usesenko.app.browser

import org.json.JSONArray
import org.json.JSONObject
import org.json.JSONTokener

/** Converts DOM action records to the existing textual tool protocol. */
internal object BrowserToolResultText {
    fun decode(raw: String): Any? {
        var value: Any? = raw
        repeat(3) {
            if (value !is String) return value
            val text = value as String
            value = try { JSONTokener(text).nextValue() } catch (_: Exception) { return text }
            if (value == text) return value
        }
        return value
    }

    fun render(raw: String): BrowserActionResult {
        val value = try { JSONTokener(raw).nextValue() } catch (_: Exception) { raw }
        val record = value as? JSONObject ?: return BrowserActionResult(value?.toString() ?: "null")
        if (record.has("error")) return BrowserActionResult.error(record.optString("error"))
        val text = when {
            record.has("clicked") -> buildString {
                append("Clicked <${record.optString("tag")}>")
                if (record.has("x") && record.has("y")) append("\n  Position: (${record.optInt("x")}, ${record.optInt("y")})")
                record.optString("text").takeIf(String::isNotEmpty)?.let { append("\n  Text: $it") }
            }
            record.has("hovered") -> buildString {
                append("Hovered <${record.optString("tag")}>")
                record.optString("text").takeIf(String::isNotEmpty)?.let { append("\n  Text: $it") }
            }
            record.has("typed") -> "Typed ${record.optInt("length")} chars into ${record.optString("selector")}"
            record.has("scrolled") -> "Scrolled ${record.optString("direction")} ${record.optInt("amount")}px\n  Page height: ${record.optInt("scrollHeight")}"
            record.has("text") && record.has("length") -> buildString {
                record.optString("title").takeIf(String::isNotEmpty)?.let { append("Title: $it\n") }
                append("Text (${record.optInt("length")} chars):\n${record.optString("text")}")
            }
            record.optJSONArray("elements") != null -> elements(record)
            record.optJSONArray("backbone") != null -> backbone(record)
            else -> record.keys().asSequence().joinToString("\n") { "  $it: ${record.opt(it)}" }
        }
        return BrowserActionResult(text)
    }

    private fun elements(record: JSONObject): String = buildString {
        val rows = record.getJSONArray("elements")
        append("Found ${record.optInt("count")} element(s) (showing ${record.optInt("shown", rows.length())}):")
        for (index in 0 until rows.length()) {
            val row = rows.getJSONObject(index)
            append("\n  [${row.optInt("index", index)}] <${row.optString("tag")}>")
            row.optString("id").takeIf(String::isNotEmpty)?.let { append(" #$it") }
            row.optString("text").takeIf(String::isNotEmpty)?.let { append(" \"$it\"") }
            row.optString("href").takeIf(String::isNotEmpty)?.let { append(" -> $it") }
        }
    }

    private fun backbone(record: JSONObject): String = buildString {
        append("Page backbone: ${record.optInt("nodeCount")} nodes, depth ${record.optInt("depth")}, ${record.optInt("merged")} merged")
        fun nodes(rows: JSONArray, depth: Int) {
            val indent = "  ".repeat(depth)
            for (index in 0 until rows.length()) {
                val row = rows.getJSONObject(index)
                append("\n$indent<${row.optString("tag")}>")
                row.optString("id").takeIf(String::isNotEmpty)?.let { append(" #$it") }
                row.optString("cls").takeIf(String::isNotEmpty)?.let { append(" .${it.replace(' ', '.')}") }
                row.optString("role").takeIf(String::isNotEmpty)?.let { append(" [$it]") }
                for (field in listOf("sel", "rect")) row.optString(field).takeIf(String::isNotEmpty)?.let { append(" | $it") }
                row.optString("text").takeIf(String::isNotEmpty)?.let { append("\n$indent  \"$it\"") }
                row.optString("href").takeIf(String::isNotEmpty)?.let { append("\n$indent  -> $it") }
                for (field in listOf("img", "input")) row.optString(field).takeIf(String::isNotEmpty)?.let { append("\n$indent  $field: $it") }
                row.optJSONArray("children")?.let { nodes(it, depth + 1) }
            }
        }
        nodes(record.getJSONArray("backbone"), 0)
    }
}
