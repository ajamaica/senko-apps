package com.usesenko.app.provider.openai

import com.usesenko.app.data.model.AgentContentPart
import com.usesenko.app.data.model.LLMMessage
import org.json.JSONArray
import org.json.JSONObject

/** Responses-specific ordering and envelopes; provider options stay outside this encoder. */
internal class ResponsesHistoryEncoder(
    private val supportsImages: Boolean,
    private val imageBlock: (ByteArray, String, String?) -> JSONObject,
) {
    fun encode(messages: List<LLMMessage>, images: List<LLMMessage.ImagePart>): JSONArray {
        val output = JSONArray()
        val lastUser = messages.indexOfLast { it.role == LLMMessage.Role.USER }
        messages.forEachIndexed { index, source ->
            val attachments = if (index == lastUser) images else emptyList()
            when {
                source.contentParts.isEmpty() -> output.put(plain(source, attachments))
                source.role == LLMMessage.Role.ASSISTANT -> appendAssistant(output, source.contentParts)
                else -> appendUser(output, source.contentParts, attachments)
            }
        }
        return output
    }

    private fun appendAssistant(output: JSONArray, parts: List<AgentContentPart>) {
        val text = StringBuilder()
        val calls = ArrayList<JSONObject>()
        parts.forEach { part ->
            when (part) {
                is AgentContentPart.Text -> text.append(part.text)
                is AgentContentPart.ToolUse -> {
                    val (call, item) = ids(part.id)
                    calls.add(JSONObject().put("type", "function_call").put("id", item)
                        .put("call_id", call).put("name", part.name).put("arguments", part.input.toString()))
                }
                else -> Unit
            }
        }
        if (text.isNotEmpty()) output.put(message("assistant", text.toString()))
        calls.forEach(output::put)
    }

    private fun appendUser(output: JSONArray, parts: List<AgentContentPart>, images: List<LLMMessage.ImagePart>) {
        val text = StringBuilder()
        var hasText = false
        var hasImages = false
        val content = ArrayList<AgentContentPart>()
        // Emit results while projecting text/images. Image callbacks for ordinary
        // content run afterwards, preserving result-image-before-caption ordering.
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
                is AgentContentPart.ToolResult -> {
                    output.put(JSONObject().put("type", "function_call_output")
                        .put("call_id", ids(part.id).first).put("output", part.content))
                    val bytes = part.imageData
                    if (supportsImages && bytes != null && bytes.isNotEmpty()) {
                        output.put(message("user", JSONArray().put(textBlock("[Image returned by ${part.name}]"))
                            .put(imageBlock(bytes, part.imageMimeType ?: "image/jpeg", null))))
                    }
                }
                is AgentContentPart.ToolUse -> Unit
            }
        }
        if (hasImages || images.isNotEmpty()) {
            val blocks = JSONArray()
            if (hasImages) {
                content.forEach { part ->
                    when (part) {
                        is AgentContentPart.Text -> if (part.text.isNotEmpty()) blocks.put(textBlock(part.text))
                        is AgentContentPart.ImageData -> blocks.put(imageBlock(part.data, part.mimeType, part.noVisionPlaceholder))
                        else -> Unit
                    }
                }
            } else if (text.isNotEmpty()) {
                blocks.put(textBlock(text.toString()))
            }
            appendImages(blocks, images)
            output.put(message("user", blocks))
        } else if (hasText) {
            output.put(message("user", text.toString()))
        }
    }

    private fun plain(source: LLMMessage, images: List<LLMMessage.ImagePart>): JSONObject {
        if (source.audioParts.isEmpty() && images.isEmpty()) return message(source.role.value, source.content)
        val blocks = JSONArray()
        source.audioParts.forEach { audio ->
            blocks.put(JSONObject().put("type", "input_audio")
                .put("input_audio", JSONObject().put("data", audio.base64Data).put("format", audio.format)))
        }
        if (source.content.isNotEmpty()) blocks.put(textBlock(source.content))
        appendImages(blocks, images)
        return message(source.role.value, blocks)
    }

    private fun appendImages(blocks: JSONArray, images: List<LLMMessage.ImagePart>) {
        images.forEach { blocks.put(imageBlock(it.data, it.mimeType, it.noVisionPlaceholder)) }
    }

    private fun ids(raw: String): Pair<String, String> {
        val separator = raw.indexOf('|')
        val call = raw.substringBefore('|').take(64)
        val item = if (separator < 0) "fc_syn_${call.takeLast(24)}" else raw.substring(separator + 1).take(64)
        return call to item
    }

    private fun textBlock(text: String) = JSONObject().put("type", "input_text").put("text", text)
    private fun message(role: String, content: Any) = JSONObject().put("role", role).put("content", content)
}
