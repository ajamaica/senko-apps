package com.usesenko.app.provider.openai

import com.usesenko.app.data.model.AgentContentPart
import com.usesenko.app.data.model.LLMMessage
import org.json.JSONArray
import org.json.JSONObject

/** Builds Chat history; provider policy, image compression and ID repair stay at the boundary. */
internal class ChatHistoryEncoder(
    private val supportsImages: Boolean,
    private val echoReasoning: Boolean,
    private val capToolId: (String) -> String,
    private val imageURL: (ByteArray, String) -> String,
) {
    fun encode(
        messages: List<LLMMessage>,
        systemPrompt: String?,
        images: List<LLMMessage.ImagePart>,
    ): JSONArray {
        val output = JSONArray()
        if (systemPrompt != null) output.put(message("system", systemPrompt))
        val lastUser = messages.indexOfLast { it.role == LLMMessage.Role.USER }
        messages.forEachIndexed { index, source ->
            if (source.contentParts.isEmpty()) {
                val attachments = if (index == lastUser) images else emptyList()
                output.put(plain(source, attachments))
            } else {
                val parts = Parts(source.contentParts)
                if (source.role == LLMMessage.Role.ASSISTANT) {
                    val item = assistant(source)
                    if (parts.hasText) item.put("content", parts.text.toString())
                    if (parts.calls.isNotEmpty()) {
                        item.put("tool_calls", JSONArray(parts.calls.map { call ->
                            JSONObject().put("id", capToolId(call.id)).put("type", "function")
                                .put("function", JSONObject().put("name", call.name)
                                    .put("arguments", call.input.toString()))
                        }))
                    }
                    output.put(item)
                } else {
                    appendUser(output, parts)
                }
            }
        }
        return output
    }

    private fun plain(source: LLMMessage, images: List<LLMMessage.ImagePart>): JSONObject {
        val item = if (source.role == LLMMessage.Role.ASSISTANT) assistant(source)
            else JSONObject().put("role", source.role.value)
        if (images.isEmpty() && source.audioParts.isEmpty()) return item.put("content", source.content)
        val content = JSONArray()
        images.forEach { content.put(image(it.data, it.mimeType, it.noVisionPlaceholder)) }
        source.audioParts.forEach { audio ->
            content.put(JSONObject().put("type", "input_audio")
                .put("input_audio", JSONObject().put("data", audio.base64Data).put("format", audio.format)))
        }
        // Legacy image messages retain an empty caption; audio-only messages omit it.
        if (images.isNotEmpty() || source.content.isNotEmpty()) content.put(text(source.content))
        return item.put("content", content)
    }

    private fun appendUser(output: JSONArray, parts: Parts) {
        parts.results.forEach { result ->
            output.put(message("tool", result.content).put("tool_call_id", capToolId(result.id)))
            val bytes = result.imageData
            if (supportsImages && bytes != null && bytes.isNotEmpty()) {
                output.put(message("user", JSONArray()
                    .put(text("[Image returned by ${result.name}]"))
                    .put(image(bytes, result.imageMimeType ?: "image/jpeg", null))))
            }
        }
        if (parts.hasImages) {
            val content = JSONArray()
            parts.content.forEach { part ->
                when (part) {
                    is AgentContentPart.Text -> if (part.text.isNotEmpty()) content.put(text(part.text))
                    is AgentContentPart.ImageData -> content.put(image(part.data, part.mimeType, part.noVisionPlaceholder))
                    else -> Unit
                }
            }
            output.put(message("user", content))
        } else if (parts.hasText) {
            output.put(message("user", parts.text.toString()))
        }
    }

    private fun assistant(source: LLMMessage): JSONObject =
        JSONObject().put("role", "assistant").also {
            if (echoReasoning) it.put("reasoning_content", source.reasoningContent ?: "")
        }

    private fun image(bytes: ByteArray, mime: String, placeholder: String?): JSONObject =
        if (supportsImages) JSONObject().put("type", "image_url")
            .put("image_url", JSONObject().put("url", imageURL(bytes, mime)))
        else text(placeholder ?: "[Image attached but this model does not support vision input]")

    private fun text(value: String) = JSONObject().put("type", "text").put("text", value)
    private fun message(role: String, content: Any) = JSONObject().put("role", role).put("content", content)

    /** Project once without encoding images early: result images must be emitted first. */
    private class Parts(parts: List<AgentContentPart>) {
        val text = StringBuilder()
        var hasText = false
        var hasImages = false
        val content = ArrayList<AgentContentPart>()
        val calls = ArrayList<AgentContentPart.ToolUse>()
        val results = ArrayList<AgentContentPart.ToolResult>()

        init {
            parts.forEach { part ->
                when (part) {
                    is AgentContentPart.Text -> {
                        hasText = true
                        text.append(part.text)
                        content.add(part)
                    }
                    is AgentContentPart.ImageData -> {
                        hasImages = true
                        content.add(part)
                    }
                    is AgentContentPart.ToolUse -> calls.add(part)
                    is AgentContentPart.ToolResult -> results.add(part)
                }
            }
        }
    }
}
