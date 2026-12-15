package com.usesenko.app.data.model

import org.json.JSONObject

sealed class AgentContentPart {
    data class Text(val text: String) : AgentContentPart()
    data class ToolUse(val id: String, val name: String, val input: JSONObject, val thoughtSignature: String? = null) : AgentContentPart()
    data class ToolResult(
        val id: String,
        val name: String,
        val content: String,
        val isError: Boolean = false,
        val imageData: ByteArray? = null,
        val imageMimeType: String? = null,
        val imageLinuxPath: String? = null,
    ) : AgentContentPart() {
        override fun equals(other: Any?): Boolean = other is ToolResult && id == other.id && name == other.name &&
            content == other.content && isError == other.isError && imageData.contentEquals(other.imageData) &&
            imageMimeType == other.imageMimeType && imageLinuxPath == other.imageLinuxPath
        override fun hashCode(): Int = listOf(id.hashCode(), name.hashCode(), content.hashCode(), isError.hashCode(),
            imageData?.contentHashCode() ?: 0, imageMimeType?.hashCode() ?: 0, imageLinuxPath?.hashCode() ?: 0).reduce { hash, field -> hash * 31 + field }
    }
    data class ImageData(
        val data: ByteArray,
        val mimeType: String,
        val linuxPath: String? = null,
        val noVisionPlaceholder: String? = null,
    ) : AgentContentPart() {
        override fun equals(other: Any?): Boolean = other is ImageData && data.contentEquals(other.data) &&
            mimeType == other.mimeType && linuxPath == other.linuxPath && noVisionPlaceholder == other.noVisionPlaceholder
        override fun hashCode(): Int = listOf(data.contentHashCode(), mimeType.hashCode(), linuxPath?.hashCode() ?: 0,
            noVisionPlaceholder?.hashCode() ?: 0).reduce { hash, field -> hash * 31 + field }
    }
}
