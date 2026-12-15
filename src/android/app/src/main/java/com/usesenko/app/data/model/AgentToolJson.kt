package com.usesenko.app.data.model

import org.json.JSONArray
import org.json.JSONObject

/** Shared schema projection; each format supplies its own outer tool shape. */
internal object AgentToolJson {
    enum class Format { CHAT, RESPONSES, ANTHROPIC, GEMINI }

    fun encode(tool: AgentToolDefinition, format: Format): JSONObject {
        val gemini = format == Format.GEMINI
        val properties = JSONObject()
        tool.parameters.forEach { (name, value) -> properties.put(name, parameter(value, gemini)) }
        val schema = JSONObject().put("type", if (gemini) "OBJECT" else "object")
            .put("properties", properties)
        if (tool.required.isNotEmpty()) schema.put("required", JSONArray(tool.required))
        if (gemini && tool.propertyOrdering != null) schema.put("propertyOrdering", JSONArray(tool.propertyOrdering))
        val declaration = JSONObject().put("name", tool.name).put("description", tool.description)
            .put(if (format == Format.ANTHROPIC) "input_schema" else "parameters", schema)
        return when (format) {
            Format.CHAT -> JSONObject().put("type", "function").put("function", declaration)
            Format.RESPONSES -> declaration.put("type", "function")
            Format.ANTHROPIC, Format.GEMINI -> declaration
        }
    }

    fun parameter(value: AgentToolParam, uppercaseType: Boolean = false): JSONObject {
        val result = JSONObject().put("type", if (uppercaseType) value.type.uppercase() else value.type)
            .put("description", value.description)
        value.enumValues?.let { result.put("enum", JSONArray(it)) }
        return result
    }
}
