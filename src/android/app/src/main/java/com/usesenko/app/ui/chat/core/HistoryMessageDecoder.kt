package com.usesenko.app.ui.chat.core

import com.usesenko.app.data.db.MessageEntity
import com.usesenko.app.data.model.AgentContentPart
import com.usesenko.app.data.model.LLMMessage
import com.usesenko.app.ui.chat.PastedMedia
import org.json.JSONArray
import org.json.JSONObject
import java.io.File

/**
 * Rebuilds the model-facing [LLMMessage] for one persisted row. Every replay
 * path (reload, retry, rerun, edit-resend, compaction) goes through here, so
 * pasted blocks and images come back exactly as the original send put them.
 *
 * @param mediaRoot directory `mediaRef.relativePath` is resolved against.
 * @param visionPlaceholder text carried on an image the current model cannot
 *   see (null when it can, or when no Vision Group is configured).
 * @param warn receives one line per pasted block that could not be read.
 */
internal class HistoryMessageDecoder(
    private val mediaRoot: File,
    private val visionPlaceholder: (linuxPath: String?) -> String?,
    private val warn: (String) -> Unit,
) {

    private class Collected {
        var content = ""
        val parts = mutableListOf<AgentContentPart>()
        val images = mutableListOf<LLMMessage.ImagePart>()

        fun text(value: String, intoContent: Boolean = true) {
            if (intoContent) content += value
            parts += AgentContentPart.Text(value)
        }
    }

    fun decode(row: MessageEntity): LLMMessage {
        val got = Collected()
        try {
            val array = JSONArray(row.partsJson)
            for (i in 0 until array.length()) read(array.getJSONObject(i), got)
        } catch (_: Exception) {
            // Pinned quirk: parts gathered before the failure stay, the raw
            // JSON is appended after them, and `content` becomes the raw JSON.
            got.content = row.partsJson
            got.parts += AgentContentPart.Text(row.partsJson)
        }
        return LLMMessage(
            role = if (row.role == "user") LLMMessage.Role.USER else LLMMessage.Role.ASSISTANT,
            content = got.content,
            imageParts = got.images,
            contentParts = got.parts,
            dbMessageId = row.id,
            reasoningContent = row.reasoningContent,
        )
    }

    private fun read(part: JSONObject, got: Collected) {
        when (part.optString("type")) {
            // The attached-files inventory reaches the model as a part but stays
            // out of `content`, so restored rows match a fresh send byte-for-byte.
            "text" -> part.optString("value", "").let { got.text(it, intoContent = !ChatDisplayText.hasAttachedFiles(it)) }
            "toolUse" -> got.parts += toolUse(part.getJSONObject("value"))
            "toolResult" -> got.parts += toolResult(part.getJSONObject("value"))
            "mediaRef" -> part.optJSONObject("value")?.let { media(it, got) }
        }
    }

    private fun toolUse(v: JSONObject) = AgentContentPart.ToolUse(
        id = v.optString("toolUseId", ""),
        name = v.optString("name", ""),
        input = runCatching { JSONObject(v.optString("input", "{}")) }.getOrElse { JSONObject() },
        thoughtSignature = v.optString("thoughtSignature", "").ifEmpty { null },
    )

    private fun toolResult(v: JSONObject) = AgentContentPart.ToolResult(
        id = v.optString("toolUseId", ""),
        name = v.optString("name", ""),
        content = v.optString("output", ""),
        isError = !v.optBoolean("success", true),
    )

    private fun media(v: JSONObject, got: Collected) {
        val relative = v.optString("relativePath", "")
        if (relative.isEmpty()) return
        val mime = v.optString("mimeType", "image/jpeg")
        val file = File(mediaRoot, relative)
        if (PastedMedia.isPastedRef(mime, v.optString("originalFileName", null))) {
            got.text(pastedBody(file, relative))
            return
        }
        // Documents are not re-inlined: the original turn's inventory still
        // names them, and the agent can open them from the sandbox.
        if (!mime.startsWith("image/") || !file.exists()) return
        val bytes = runCatching { file.readBytes() }.getOrNull() ?: return
        val linuxPath = v.optString("linuxPath", "").ifEmpty { null }
        val placeholder = visionPlaceholder(linuxPath)
        got.images += LLMMessage.ImagePart(bytes, mime, linuxPath = linuxPath, noVisionPlaceholder = placeholder)
        got.parts += AgentContentPart.ImageData(bytes, mime, linuxPath = linuxPath, noVisionPlaceholder = placeholder)
    }

    /**
     * The pasted text, or an explicit marker when its file is gone — never
     * silence, or the model would answer about text it never saw.
     */
    private fun pastedBody(file: File, relative: String): String {
        val body = try {
            if (file.exists()) file.readText(Charsets.UTF_8) else null
        } catch (e: Exception) {
            warn("[Paste] restore failed for $relative: ${e.message}")
            null
        }
        if (body != null) return body
        warn("[Paste] missing pasted file for $relative — substituting placeholder")
        return PastedMedia.MISSING_PLACEHOLDER
    }
}
