package com.usesenko.app.provider.anthropic

import com.usesenko.app.data.model.AgentContentPart
import com.usesenko.app.data.model.LLMMessage
import com.usesenko.app.data.model.sanitizeToolId
import com.usesenko.app.ui.editor.host.EditorContextNote
import org.json.JSONArray
import org.json.JSONObject

/** Outbound history projection. Platform image work and cache policy belong to the caller. */
internal class AnthropicHistoryEncoder(
    private val compress: (ByteArray) -> ByteArray,
    private val base64: (ByteArray) -> String,
    private val cacheControl: () -> JSONObject,
    private val droppedResults: (index: Int, count: Int) -> Unit,
) {
    fun encode(
        history: List<LLMMessage>,
        images: List<LLMMessage.ImagePart>,
        echoThinking: Boolean,
    ): JSONArray {
        val messages = sanitize(history)
        val lastUser = messages.indexOfLast { it.role == LLMMessage.Role.USER }
        val serialized = JSONArray()
        messages.forEachIndexed { index, message ->
            val content: Any = when {
                message.contentParts.isNotEmpty() -> JSONArray().apply {
                    if (echoThinking && message.role == LLMMessage.Role.ASSISTANT) put(thinking(message))
                    message.contentParts.forEach { put(block(it)) }
                }
                index == lastUser && images.isNotEmpty() -> JSONArray().apply {
                    images.forEach { put(image(it.data, it.mimeType)) }
                    put(text(message.content))
                }
                echoThinking && message.role == LLMMessage.Role.ASSISTANT -> JSONArray().apply {
                    put(thinking(message))
                    if (message.content.isNotEmpty()) put(text(message.content))
                }
                else -> message.content
            }
            serialized.put(JSONObject().put("role", message.role.value).put("content", content))
        }
        return merge(serialized).also(::markCache)
    }

    private fun sanitize(history: List<LLMMessage>): List<LLMMessage> {
        var live = emptySet<String>()
        return buildList {
            history.forEachIndexed { index, message ->
                val retained = when (message.role) {
                    LLMMessage.Role.ASSISTANT -> {
                        live = buildSet {
                            message.contentParts.forEach { if (it is AgentContentPart.ToolUse) add(it.id) }
                        }
                        message
                    }
                    LLMMessage.Role.USER -> {
                        val parts = message.contentParts.filter {
                            it !is AgentContentPart.ToolResult || it.id in live
                        }
                        live = emptySet()
                        if (parts.size == message.contentParts.size) message
                        else {
                            droppedResults(index, message.contentParts.size - parts.size)
                            message.copy(contentParts = parts)
                        }
                    }
                }
                if (retained.contentParts.isNotEmpty() || retained.content.isNotEmpty()) add(retained)
            }
        }
    }

    private fun text(value: String) = JSONObject().put("type", "text").put("text", value)
    private fun thinking(message: LLMMessage) = JSONObject()
        .put("type", "thinking").put("thinking", message.reasoningContent ?: "")

    private fun image(bytes: ByteArray, mime: String): JSONObject {
        val compressed = compress(bytes)
        val source = JSONObject().put("type", "base64")
            .put("media_type", if (compressed === bytes) mime else "image/jpeg")
            .put("data", base64(compressed))
        return JSONObject().put("type", "image").put("source", source)
    }

    private fun block(part: AgentContentPart): JSONObject = when (part) {
        is AgentContentPart.Text -> text(part.text)
        is AgentContentPart.ImageData -> image(part.data, part.mimeType)
        is AgentContentPart.ToolUse -> JSONObject().put("type", "tool_use")
            .put("id", sanitizeToolId(part.id)).put("name", part.name).put("input", part.input)
        is AgentContentPart.ToolResult -> {
            val content = JSONArray().put(text(part.content))
            if (part.imageData != null && part.imageMimeType != null) {
                content.put(image(part.imageData, part.imageMimeType))
            }
            JSONObject().put("type", "tool_result").put("tool_use_id", sanitizeToolId(part.id))
                .put("content", content).apply { if (part.isError) put("is_error", true) }
        }
    }

    /** Keep the single-message shortcut; otherwise normalize each consecutive role run. */
    private fun merge(messages: JSONArray): JSONArray {
        if (messages.length() < 2) return messages
        val result = JSONArray()
        var cursor = 0
        while (cursor < messages.length()) {
            val first = messages.getJSONObject(cursor)
            val role = first.getString("role")
            val thinking = ArrayList<JSONObject>()
            val ordinary = ArrayList<JSONObject>()
            val tools = ArrayList<JSONObject>()
            fun add(block: JSONObject) {
                val destination = if (role != "assistant") ordinary else when (block.optString("type")) {
                    "thinking" -> thinking
                    "tool_use" -> tools
                    else -> ordinary
                }
                destination.add(block)
            }
            val start = cursor
            do {
                when (val content = messages.getJSONObject(cursor).opt("content")) {
                    is String -> add(text(content))
                    is JSONArray -> for (index in 0 until content.length()) add(content.getJSONObject(index))
                }
                cursor++
            } while (cursor < messages.length() && messages.getJSONObject(cursor).getString("role") == role)
            if (cursor == start + 1 && thinking.isEmpty() && ordinary.isEmpty() && tools.isEmpty()) {
                result.put(first)
            } else {
                val blocks = JSONArray()
                for (group in listOf(thinking, ordinary, tools)) group.forEach(blocks::put)
                result.put(JSONObject().put("role", role).put("content", blocks))
            }
        }
        return result
    }

    private fun markCache(messages: JSONArray) {
        var remaining = 2
        for (index in messages.length() - 1 downTo 0) {
            val message = messages.getJSONObject(index)
            if (message.getString("role") != "user") continue
            val blocks = message.optJSONArray("content")
            // The editor's per-request note changes every request, so a cache
            // point on it would never be read back: use the block before it.
            // A turn holding only the note isn't counted.
            val target = blocks?.let { cacheTarget(it) }
            if (blocks != null && blocks.length() != 0 && target == null) continue
            if (remaining-- == 0) break
            if (target != null) blocks.getJSONObject(target).put("cache_control", cacheControl())
        }
    }

    /** The last block, or the one before a trailing editor note; null when there is none. */
    private fun cacheTarget(blocks: JSONArray): Int? {
        val last = blocks.length() - 1
        if (last < 0) return null
        val block = blocks.getJSONObject(last)
        val isNote = block.optString("type") == "text" && EditorContextNote.isNoteText(block.optString("text"))
        return if (!isNote) last else (last - 1).takeIf { it >= 0 }
    }
}
