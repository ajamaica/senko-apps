package com.usesenko.app.data.model

import kotlinx.serialization.Serializable
import org.json.JSONObject

data class LLMMessage(
    val role: Role,
    val content: String,
    val imageParts: List<ImagePart> = emptyList(),
    val audioParts: List<AudioPart> = emptyList(),
    val contentParts: List<AgentContentPart> = emptyList(),
    val dbMessageId: String? = null,
    val reasoningContent: String? = null,
) {
    enum class Role(val value: String) { USER("user"), ASSISTANT("assistant") }
    data class ImagePart(val data: ByteArray, val mimeType: String, val linuxPath: String? = null, val noVisionPlaceholder: String? = null)
    data class AudioPart(val format: String, val base64Data: String)
}

data class LLMResponse(val text: String, val stopReason: String?, val usage: LLMUsage?, val mediaAttachments: List<LLMMediaAttachment> = emptyList())
data class LLMMediaAttachment(val type: MediaType, val mimeType: String, val data: ByteArray) {
    enum class MediaType(val value: String) { IMAGE("image"), AUDIO("audio"), VIDEO("video") }
}

@Serializable
data class LLMUsage(
    val inputTokens: Int,
    val outputTokens: Int,
    val cacheCreationInputTokens: Int? = null,
    val cacheReadInputTokens: Int? = null,
    val latestContextTokens: Int = 0,
)

data class ModelAttributionSnapshot(val modelId: String, val displayName: String, val providerTypeRaw: String, val providerInstanceId: String?)

fun sanitizeToolId(id: String): String = id.map { if (it.isLetterOrDigit() || it == '_' || it == '-') it else '-' }.joinToString("")

sealed class LLMStreamChunk {
    data object Started : LLMStreamChunk()
    data class Text(val text: String) : LLMStreamChunk()
    data class Usage(val usage: LLMUsage) : LLMStreamChunk()
    data class Finished(val stopReason: String?) : LLMStreamChunk()
    data class ThinkingDelta(val text: String) : LLMStreamChunk()
    data class ReasoningContent(val content: String) : LLMStreamChunk()
    data class ToolUseStart(val id: String, val name: String) : LLMStreamChunk()
    data class ToolInputDelta(val id: String, val accumulated: String) : LLMStreamChunk()
    data class ToolCallComplete(val id: String, val name: String, val args: JSONObject, val thoughtSignature: String? = null) : LLMStreamChunk()
    data class MediaAttachment(val attachment: LLMMediaAttachment) : LLMStreamChunk()
}
