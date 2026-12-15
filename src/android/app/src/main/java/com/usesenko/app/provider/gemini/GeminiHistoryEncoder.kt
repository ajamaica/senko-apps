package com.usesenko.app.provider.gemini

import com.usesenko.app.data.model.AgentContentPart
import com.usesenko.app.data.model.LLMMessage
import com.usesenko.app.ui.editor.host.EditorContextNote
import org.json.JSONArray
import org.json.JSONObject

/** Projects history independently of request configuration and transport. */
internal class GeminiHistoryEncoder(
    private val compress: (ByteArray) -> ByteArray,
    private val base64: (ByteArray) -> String,
) {
    fun encode(
        messages: List<LLMMessage>,
        images: List<LLMMessage.ImagePart>,
        requiresSignature: Boolean,
    ): JSONArray {
        val unsigned = HashSet<String>()
        var lastUser = -1
        messages.forEachIndexed { index, message ->
            if (message.role == LLMMessage.Role.USER) lastUser = index
            if (requiresSignature) message.contentParts.forEach { part ->
                if (part is AgentContentPart.ToolUse && part.thoughtSignature.isNullOrEmpty()) {
                    unsigned.add(part.id)
                }
            }
        }
        return JSONArray().apply {
            messages.forEachIndexed { index, message ->
                // The editor's note after a tool round folds into the
                // functionResponse turn, so the request keeps one user turn there.
                val previous = if (length() > 0) getJSONObject(length() - 1) else null
                if (previous?.optString("role") == "user" && EditorContextNote.isNoteOnly(message)) {
                    previous.getJSONArray("parts").put(text((message.contentParts[0] as AgentContentPart.Text).text))
                    return@forEachIndexed
                }
                val parts = JSONArray()
                if (message.contentParts.isEmpty()) {
                    if (index == lastUser) images.forEach { parts.put(image(it.data, it.mimeType)) }
                    parts.put(text(message.content.ifEmpty { " " }))
                } else {
                    message.contentParts.forEach { part ->
                        when (part) {
                            is AgentContentPart.Text -> if (part.text.isNotEmpty()) parts.put(text(part.text))
                            is AgentContentPart.ImageData -> parts.put(image(part.data, part.mimeType))
                            is AgentContentPart.ToolUse -> parts.put(call(part, part.id in unsigned, requiresSignature))
                            is AgentContentPart.ToolResult -> {
                                parts.put(result(part, part.id in unsigned))
                                // Only tool-result pixels use the compression backstop in this protocol.
                                part.imageData?.takeIf { it.isNotEmpty() }?.let { original ->
                                    val compressed = compress(original)
                                    val mime = if (compressed === original) part.imageMimeType ?: "image/jpeg"
                                        else "image/jpeg"
                                    parts.put(image(compressed, mime))
                                }
                            }
                        }
                    }
                }
                if (parts.length() == 0) parts.put(text("(empty)"))
                put(JSONObject()
                    .put("role", if (message.role == LLMMessage.Role.USER) "user" else "model")
                    .put("parts", parts))
            }
        }
    }

    private fun text(value: String) = JSONObject().put("text", value)
    private fun image(bytes: ByteArray, mime: String) = JSONObject().put("inlineData",
        JSONObject().put("mimeType", mime).put("data", base64(bytes)))

    private fun abbreviated(value: String, limit: Int) =
        if (value.length <= limit) value else value.take(limit) + "…"

    private fun call(part: AgentContentPart.ToolUse, unsigned: Boolean, requiresSignature: Boolean): JSONObject {
        if (unsigned) return text("[Called ${part.name} with: ${abbreviated(part.input.toString(), 500)}]")
        val call = JSONObject().put("name", part.name).put("args", part.input)
        return JSONObject().put("functionCall", call).apply {
            if (requiresSignature && !part.thoughtSignature.isNullOrEmpty()) {
                put("thoughtSignature", part.thoughtSignature)
            }
        }
    }

    private fun result(part: AgentContentPart.ToolResult, unsigned: Boolean): JSONObject {
        val value = part.content.ifEmpty { " " }
        if (unsigned) {
            val label = if (part.isError) "Error from" else "Result of"
            return text("[$label ${part.name}: ${abbreviated(value, 1000)}]")
        }
        val response = JSONObject().put("result", value).apply { if (part.isError) put("error", true) }
        return JSONObject().put("functionResponse", JSONObject().put("name", part.name).put("response", response))
    }
}
