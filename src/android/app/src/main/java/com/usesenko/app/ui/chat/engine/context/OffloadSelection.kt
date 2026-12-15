package com.usesenko.app.ui.chat.engine.context

import com.usesenko.app.data.BPETokenizer
import com.usesenko.app.data.ContextOffload
import com.usesenko.app.data.model.AgentContentPart
import com.usesenko.app.data.model.LLMMessage
import com.usesenko.app.ui.chat.ChatViewModel.OffloadCandidate

/**
 * Which large parts of the older history move to disk when the context gets
 * full: tool results, `file_write` / `file_edit` inputs and images, largest
 * first, until the count is down to the target. The newest entries stay.
 */
internal object OffloadSelection {

    /** Entries at the end of the history that are never offloaded. */
    const val PROTECTED_TAIL = 4

    /** Text longer than this is worth a file. */
    const val MIN_TEXT_CHARS = 500

    /** Images larger than this are worth a file. */
    const val MIN_IMAGE_BYTES = 1_024

    private val WRITING_TOOLS = setOf("file_write", "file_edit")

    /** The id a bare image part is offloaded under. */
    fun imageId(messageIndex: Int, partIndex: Int): String = "img${messageIndex}_$partIndex"

    /** The `content` argument of a writing call (a non-string value in its string form), when it is long enough to offload. */
    fun writtenContent(call: AgentContentPart.ToolUse): String? {
        if (call.name !in WRITING_TOOLS) return null
        return call.input.optString("content", "").takeIf { it.length > MIN_TEXT_CHARS }
    }

    fun resultTextIsLarge(result: AgentContentPart.ToolResult): Boolean = result.content.length > MIN_TEXT_CHARS

    fun resultImageIsLarge(result: AgentContentPart.ToolResult): Boolean = (result.imageData?.size ?: 0) > MIN_IMAGE_BYTES

    /**
     * The candidates in the entries before the protected tail, largest token
     * size first (ties keep history order). [eligible] says whether the
     * request carries a part at all.
     */
    fun candidates(history: List<LLMMessage>, eligible: (Int, AgentContentPart) -> Boolean): List<OffloadCandidate> {
        val end = history.size - minOf(PROTECTED_TAIL, history.size)
        val found = ArrayList<OffloadCandidate>()
        for (messageIndex in 0 until end) {
            history[messageIndex].contentParts.forEachIndexed { partIndex, part ->
                if (eligible(messageIndex, part)) candidate(messageIndex, partIndex, part)?.let(found::add)
            }
        }
        return found.sortedByDescending { it.tokens }
    }

    private fun candidate(messageIndex: Int, partIndex: Int, part: AgentContentPart): OffloadCandidate? = when (part) {
        is AgentContentPart.ToolResult -> {
            if (part.content.startsWith(ContextOffload.OFFLOADED_PREFIX) || !(resultTextIsLarge(part) || resultImageIsLarge(part))) {
                null
            } else {
                val image = part.imageData
                OffloadCandidate(
                    msgIdx = messageIndex, partIdx = partIndex,
                    tokens = toolTokens(part.name, part.content) + (image?.let(BPETokenizer::countImageTokens) ?: 0),
                    bytes = part.content.toByteArray(Charsets.UTF_8).size + (image?.size ?: 0),
                    toolId = part.id, toolName = part.name,
                )
            }
        }
        is AgentContentPart.ToolUse -> writtenContent(part)?.let { content ->
            OffloadCandidate(
                msgIdx = messageIndex, partIdx = partIndex,
                // Sized by the whole input it is sent with, path and other arguments included.
                tokens = toolTokens(part.name, part.input.toString()),
                bytes = content.toByteArray(Charsets.UTF_8).size,
                toolId = part.id, toolName = part.name,
            )
        }
        is AgentContentPart.ImageData -> if (part.data.size <= MIN_IMAGE_BYTES) {
            null
        } else {
            OffloadCandidate(
                msgIdx = messageIndex, partIdx = partIndex,
                tokens = BPETokenizer.countImageTokens(part.data),
                bytes = part.data.size,
                toolId = imageId(messageIndex, partIndex), toolName = "image",
            )
        }
        is AgentContentPart.Text -> null
    }

    /** A tool part's size: its name, its text and a few tokens of framing. */
    private fun toolTokens(name: String, text: String): Int =
        BPETokenizer.countTokens(name) + BPETokenizer.countTokens(text) + 4
}
