package com.usesenko.app.ui.chat.core

import android.net.Uri
import com.usesenko.app.data.db.MessageEntity
import com.usesenko.app.ui.chat.AssistantBlock
import com.usesenko.app.ui.chat.ChatMessage
import com.usesenko.app.ui.chat.ToolBlockStatus
import org.json.JSONArray
import org.json.JSONObject
import java.io.File

/**
 * Turns persisted message rows (parts_json, shared with iOS) into the chat
 * bubbles the list renders. Mirrors iOS `toChatMessage()`.
 *
 * Tool results live in separate user rows; they are indexed first and folded
 * back into the assistant's tool blocks, and the result-only rows disappear.
 * Consecutive assistant rows (one per agent-loop turn) become one bubble.
 *
 * @param mediaRoot directory `mediaRef.relativePath` is resolved against.
 * @param fileUri how a restored file becomes a Uri (Uri.fromFile in the app).
 * @param parseFailedText bubble text for a row whose parts_json cannot be
 *   read, given the exception class name and the raw length.
 * @param warn receives one diagnostic line per unreadable row.
 */
internal class StoredChatDecoder(
    private val mediaRoot: File,
    private val fileUri: (File) -> Uri,
    private val parseFailedText: (errorClass: String, length: Int) -> String,
    private val warn: (String) -> Unit,
) {

    private data class ToolOutcome(val output: String, val success: Boolean)

    /** Decode [rows] (in conversation order) into bubbles. */
    fun decode(rows: List<MessageEntity>): List<ChatMessage> {
        val outcomes = indexToolResults(rows)
        return AssistantRunMerger.merge(rows.mapNotNull { decodeRow(it, outcomes) })
    }

    private fun indexToolResults(rows: List<MessageEntity>): Map<String, ToolOutcome> {
        val outcomes = HashMap<String, ToolOutcome>()
        for (row in rows.filter { it.role == "user" }) {
            // A malformed row contributes no results; it is reported when decoded.
            val parts = runCatching { JSONArray(row.partsJson) }.getOrNull() ?: continue
            runCatching {
                for (i in 0 until parts.length()) {
                    val part = parts.getJSONObject(i)
                    if (part.optString("type") != "toolResult") continue
                    val value = part.getJSONObject("value")
                    val id = value.optString("toolUseId", "")
                    if (id.isEmpty()) continue
                    outcomes[id] = ToolOutcome(value.optString("output", ""), value.optBoolean("success", true))
                }
            }
        }
        return outcomes
    }

    /** What one row accumulates while its parts are read. */
    private class RowParts {
        var text = ""
        val blocks = mutableListOf<AssistantBlock>()
        val imageUris = mutableListOf<Uri>()
        val imageNames = mutableListOf<String>()
        val fileUris = mutableListOf<Uri>()
        val fileNames = mutableListOf<String>()
    }

    private fun decodeRow(row: MessageEntity, outcomes: Map<String, ToolOutcome>): ChatMessage? {
        val acc = RowParts()
        val isAssistant = row.role == "assistant"
        val reasoning = row.reasoningContent
        if (isAssistant && !reasoning.isNullOrEmpty()) {
            acc.blocks += AssistantBlock(
                id = "thinking_restored_${row.id}",
                kind = "thinking",
                content = reasoning,
                toolTitle = "Thinking",
                toolStatus = ToolBlockStatus.SUCCESS,
            )
        }
        try {
            readParts(row, JSONArray(row.partsJson), outcomes, acc)
        } catch (e: Exception) {
            // Never render the raw JSON: a huge or base64-laden row would stall
            // text layout. A short fixed line keeps the row deletable.
            warn(
                "toChatMessages: failed to parse partsJson for id=${row.id} " +
                    "len=${row.partsJson.length} role=${row.role}: ${e.javaClass.simpleName}: ${e.message}",
            )
            acc.text = parseFailedText(e.javaClass.simpleName, row.partsJson.length)
        }
        val nothingToShow = acc.text.isBlank()
        if (row.role == "user" && nothingToShow && acc.imageUris.isEmpty()) return null
        if (isAssistant && nothingToShow && acc.blocks.isEmpty()) return null
        return ChatMessage(
            id = row.id,
            role = row.role,
            content = acc.text,
            imageUris = acc.imageUris,
            // Images first, then files: UserAttachmentList pairs names with
            // tiles by dropping imageUris.size names.
            attachmentNames = acc.imageNames + acc.fileNames,
            attachmentUris = acc.fileUris,
            toolBlocks = acc.blocks,
            sourceDbIds = listOf(row.id),
            error = row.errorInfo?.takeIf { it.isNotBlank() },
        )
    }

    private fun readParts(row: MessageEntity, parts: JSONArray, outcomes: Map<String, ToolOutcome>, acc: RowParts) {
        var textBlocks = 0
        for (i in 0 until parts.length()) {
            val part = parts.getJSONObject(i)
            when (part.optString("type")) {
                "text" -> {
                    val shown = ChatDisplayText.forBubble(part.optString("value", ""))
                    if (shown.isEmpty()) continue
                    acc.text += shown
                    // Assistant text also becomes a block so text and tool
                    // calls keep their original interleaving.
                    if (row.role == "assistant") {
                        acc.blocks += AssistantBlock(id = "text_restored_${row.id}_${textBlocks++}", kind = "text", content = shown)
                    }
                }
                "toolUse" -> toolBlock(part.getJSONObject("value"), outcomes)?.let { acc.blocks += it }
                "mediaRef" -> if (row.role == "user") addMedia(part.optJSONObject("value"), acc)
            }
        }
    }

    private fun toolBlock(value: JSONObject, outcomes: Map<String, ToolOutcome>): AssistantBlock? {
        val id = value.optString("toolUseId", "")
        if (id.startsWith("thinking_")) return null
        val outcome = outcomes[id]
        return AssistantBlock(
            id = id,
            kind = "tool_use",
            toolName = value.optString("name", ""),
            toolTitle = value.optString("description", ""),
            toolArgs = value.optString("input", ""),
            content = outcome?.output?.lines()?.takeLast(TOOL_OUTPUT_TAIL_LINES)?.joinToString("\n") ?: "",
            toolStatus = statusOf(outcome),
            browserURL = value.optString("pageURL", "").ifEmpty { null },
            imageFilePath = value.optString("imageFilePath", "").ifEmpty { null },
            thoughtSignature = value.optString("thoughtSignature", "").ifEmpty { null },
        )
    }

    private fun statusOf(outcome: ToolOutcome?): ToolBlockStatus = when {
        outcome == null || outcome.success -> ToolBlockStatus.SUCCESS
        CancelMarkers.isCancelled(outcome.output) -> ToolBlockStatus.CANCELLED
        else -> ToolBlockStatus.FAILED
    }

    private fun addMedia(value: JSONObject?, acc: RowParts) {
        if (value == null) return
        val relative = value.optString("relativePath", "")
        if (relative.isEmpty()) return
        val file = File(mediaRoot, relative)
        if (!file.exists()) return
        val name = value.optString("originalFileName", "").ifEmpty { file.name }
        // Pasted blocks are text/plain refs, so they land in the file column
        // and render as a file card, like an attached document.
        if (value.optString("mimeType", "").startsWith("image/")) {
            acc.imageUris += fileUri(file)
            acc.imageNames += name
        } else {
            acc.fileUris += fileUri(file)
            acc.fileNames += name
        }
    }

    companion object {
        /** Restored tool output keeps this many trailing lines. */
        const val TOOL_OUTPUT_TAIL_LINES = 80
    }
}

/** Cancellation sentinels written into synthetic tool results. */
internal object CancelMarkers {

    /** Current marker; byte-identical to iOS so synced sessions read the same. */
    const val CURRENT =
        "<system-reminder>The user cancelled this operation. The returned result may be incomplete.</system-reminder>"

    /** Marker written by builds before T13; still recognised, never written. */
    const val LEGACY = "[cancelled by user]"

    fun isCancelled(output: String): Boolean = output.startsWith(CURRENT) || output.startsWith(LEGACY)
}

/**
 * Folds runs of assistant bubbles into one, because the agent loop persists
 * one row per turn while the chat shows one reply.
 */
internal object AssistantRunMerger {

    fun merge(messages: List<ChatMessage>): List<ChatMessage> {
        val out = ArrayList<ChatMessage>(messages.size)
        for (next in messages) {
            val last = out.lastOrNull()
            if (next.role == "assistant" && last?.role == "assistant") {
                out[out.lastIndex] = join(last, next)
            } else {
                out += next
            }
        }
        return out
    }

    /**
     * [earlier] absorbs [later]: the later id, both texts, both id lists, the
     * later error when present. A block id seen twice keeps its LAST copy (the
     * freshest status) in the last copy's position — duplicate ids would crash
     * the LazyColumn.
     */
    private fun join(earlier: ChatMessage, later: ChatMessage): ChatMessage {
        val all = earlier.toolBlocks + later.toolBlocks
        val lastIndexOf = HashMap<String, Int>()
        all.forEachIndexed { i, b -> lastIndexOf[b.id] = i }
        val blocks = all.filterIndexed { i, b -> lastIndexOf[b.id] == i }
        val text = when {
            earlier.content.isBlank() -> later.content
            later.content.isBlank() -> earlier.content
            else -> earlier.content + "\n\n" + later.content
        }
        return earlier.copy(
            id = later.id,
            content = text,
            toolBlocks = blocks,
            sourceDbIds = earlier.sourceDbIds + later.sourceDbIds,
            error = later.error ?: earlier.error,
        )
    }
}
