package com.usesenko.app.provider

import com.usesenko.app.data.model.AgentToolDefinition
import org.json.JSONObject

/** Conservative compatibility repairs for incomplete tool argument objects. */
object ToolJsonRepair {
    fun repair(toolName: String, args: JSONObject, rawTail: String?, tools: List<AgentToolDefinition>): List<String> {
        val changes = mutableListOf<String>()
        val tool = tools.firstOrNull { it.name == toolName } ?: return changes
        if (args.length() == 0 && rawTail != null) {
            // Android accepts some unquoted values that the host JSON parser rejects;
            // preserve candidate order even when more than one suffix can parse.
            for (suffix in listOf("", "\"", "\"}", "\"]}", "}", "}}", "]}", "]}}", "]", "]]")) {
                val parsed = runCatching { JSONObject(rawTail.trim() + suffix) }.getOrNull() ?: continue
                parsed.keys().forEach { key -> args.put(key, parsed.get(key)) }
                changes += "truncation+${suffix.ifEmpty { "noop" }}"
                break
            }
        }
        // Existing repair behavior stringifies required values regardless of schema type.
        for (key in tool.required) {
            val value = args.opt(key)
            if (value != null && value != JSONObject.NULL && value !is String && value.toString().isNotBlank()) {
                args.put(key, value.toString())
                changes += "type-coerce:$key"
            }
        }
        // A missing required field takes over a sibling one edit away, unless that sibling is itself a schema field.
        for (key in tool.required) {
            if (args.has(key)) continue
            val near = args.keys().asSequence().toList().firstOrNull { it !in tool.parameters.keys && oneEditApart(it, key) } ?: continue
            args.put(key, args.opt(near))
            args.remove(near)
            changes += "fuzzy:$near->$key"
        }
        return changes
    }

    private fun oneEditApart(first: String, second: String): Boolean {
        val a = first.lowercase()
        val b = second.lowercase()
        if (a == b || kotlin.math.abs(a.length - b.length) > 1) return false
        if (a.length == b.length) return a.indices.count { a[it] != b[it] } == 1
        val long = if (a.length > b.length) a else b
        val short = if (a.length > b.length) b else a
        // Dropping one character from the longer name must give the shorter one.
        val split = short.indices.firstOrNull { long[it] != short[it] } ?: short.length
        return long.removeRange(split, split + 1) == short
    }
}
