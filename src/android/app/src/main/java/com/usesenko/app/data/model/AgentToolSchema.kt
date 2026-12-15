package com.usesenko.app.data.model

import org.json.JSONObject

/** Public tool schema values shared by the provider encoders. */
data class AgentToolDefinition(
    val name: String,
    val description: String,
    val parameters: Map<String, AgentToolParam>,
    val required: List<String> = emptyList(),
    val propertyOrdering: List<String>? = null,
) {
    fun toAnthropicJson(): JSONObject = AgentToolJson.encode(this, AgentToolJson.Format.ANTHROPIC)
    fun toGeminiJson(): JSONObject = AgentToolJson.encode(this, AgentToolJson.Format.GEMINI)
    fun toOpenAIJson(): JSONObject = AgentToolJson.encode(this, AgentToolJson.Format.CHAT)
    fun toResponsesJson(): JSONObject = AgentToolJson.encode(this, AgentToolJson.Format.RESPONSES)
}

data class AgentToolParam(
    val type: String,
    val description: String,
    val enumValues: List<String>? = null,
) {
    fun toJson(): JSONObject = AgentToolJson.parameter(this, false)
    fun toGeminiJson(): JSONObject = AgentToolJson.parameter(this, true)
}
