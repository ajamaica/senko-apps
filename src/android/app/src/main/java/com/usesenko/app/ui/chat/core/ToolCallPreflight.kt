package com.usesenko.app.ui.chat.core

import com.usesenko.app.data.model.AgentToolDefinition
import org.json.JSONObject

/**
 * Rejects malformed tool calls before they run (iOS
 * preflightValidateToolCall). Driven by each tool's published `required`
 * list so it can never drift from the schema the model sees.
 */
internal object ToolCallPreflight {

    /**
     * Required in the schema (it nudges the model to send a pill title) but
     * never a reason to block: it carries no execution meaning.
     */
    private val nonBlocking = setOf("tool_title")

    /**
     * Fields that must be present but may legitimately be "" — e.g.
     * `file_edit.new_string`, where "" is the documented way to delete.
     */
    private val emptyAllowed: Map<String, Set<String>> = mapOf("file_edit" to setOf("new_string"))

    /** True when "" is a valid value for [field] of [tool]. */
    fun emptyStringAllowed(tool: String, field: String): Boolean = emptyAllowed[tool]?.contains(field) == true

    /**
     * Null when the call may run, else the reason shown to the model.
     *
     * Unknown tools pass (execution reports them). A required field is
     * missing when absent, JSON null, or exactly "" (whitespace is valid —
     * think `new_string: "\n"`) unless "" is allowed for it. Types beyond
     * that are left to each tool.
     */
    fun validate(name: String, args: JSONObject, tools: List<AgentToolDefinition>): String? {
        val tool = tools.firstOrNull { it.name == name } ?: return null
        val enforced = tool.required.filterNot { it in nonBlocking }
        if (args.length() == 0 && enforced.isNotEmpty()) {
            return "Tool '$name' was called with empty arguments {} but requires: ${enforced.joinToString(", ")}."
        }
        val missing = enforced.filter { field -> isMissing(name, field, args) }
        if (missing.isEmpty()) return null
        return "Tool '$name' is missing required parameter(s): ${missing.joinToString(", ")}."
    }

    private fun isMissing(tool: String, field: String, args: JSONObject): Boolean {
        if (!args.has(field) || args.isNull(field)) return true
        val value = args.opt(field)
        return value is String && value.isEmpty() && !emptyStringAllowed(tool, field)
    }
}
