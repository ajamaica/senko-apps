package com.usesenko.app.ui.chat

import com.usesenko.app.data.BPETokenizer
import com.usesenko.app.data.ContextOffload
import com.usesenko.app.data.ContextPolicy
import com.usesenko.app.data.model.AgentContentPart
import com.usesenko.app.logging.AppLogger
import com.usesenko.app.ui.chat.ChatViewModel.Companion.TAG
import com.usesenko.app.ui.chat.engine.context.OffloadSelection
import com.usesenko.app.ui.chat.engine.context.RequestView
import org.json.JSONObject

/**
 * Moves the largest tool output of the older history to files when the
 * context passes the offload line, until it is down to the target; each part
 * that moves becomes a stub naming its file, which the model can read back.
 * [force] moves every candidate, whatever the window and count.
 *
 * The count is [lastContextTokens] (the provider's) when known, else the
 * estimate. Runs on the caller's thread and writes files there.
 */
internal fun ChatViewModel.offloadContextIfNeeded(contextWindow: Int, lastContextTokens: Int, force: Boolean = false) {
    val policy = ContextPolicy.forContextWindow(contextWindow)
    if (!force && policy.offloadThreshold <= 0) return
    val count = if (lastContextTokens > 0) lastContextTokens else estimateContextTokens()
    if (!force && count < policy.offloadThreshold) return
    val target = if (force) 0 else policy.offloadTarget

    val history = agentHistory.toList()
    val eligible = RequestView.offloadable(
        history, _cachedLatestMarker, _compactSummary.value, { effectiveContextWindowTokens() }, BPETokenizer::countImageTokens,
    )
    val candidates = OffloadSelection.candidates(history, eligible)
    AppLogger.info(TAG, "[Offload] count=$count target=$target force=$force window=$contextWindow candidates=${candidates.size}")

    var running = count
    var moved = 0
    for (candidate in candidates) {
        if (running <= target) break
        val message = agentHistory[candidate.msgIdx]
        val parts = message.contentParts.toMutableList()
        parts[candidate.partIdx] = offloaded(parts[candidate.partIdx], candidate)
        agentHistory[candidate.msgIdx] = message.copy(contentParts = parts)
        running -= candidate.tokens
        moved++
        AppLogger.info(TAG, "[Offload] ${candidate.toolName} ${candidate.toolId}: ~${candidate.tokens} tokens, ${candidate.bytes} bytes → file")
    }
    AppLogger.info(TAG, "[Offload] moved $moved of ${candidates.size}; count now ~$running")
}

/** [part] with its large content written to a file and replaced by the stub. */
private fun ChatViewModel.offloaded(part: AgentContentPart, candidate: ChatViewModel.OffloadCandidate): AgentContentPart {
    val sid = activeSessionId
    fun stub(path: String) = ContextOffload.stub(candidate.tokens, candidate.bytes, path)
    return when (part) {
        is AgentContentPart.ToolResult -> {
            val textPath = if (OffloadSelection.resultTextIsLarge(part)) {
                ContextOffload.offloadContent(context, sid, part.content, part.id, part.name)
            } else {
                null
            }
            val image = part.imageData
            val imagePath = if (image != null && OffloadSelection.resultImageIsLarge(part)) {
                ContextOffload.offloadImage(context, sid, image, part.id, part.imageMimeType ?: "image/png")
            } else {
                null
            }
            // The image's path when the text was not written or its write gave no path.
            val path = textPath?.takeIf { it.isNotEmpty() } ?: imagePath ?: textPath.orEmpty()
            part.copy(content = stub(path), imageData = null, imageMimeType = null)
        }
        is AgentContentPart.ToolUse -> {
            val content = OffloadSelection.writtenContent(part) ?: return part
            val path = ContextOffload.offloadContent(context, sid, content, part.id, part.name)
            part.copy(input = JSONObject(part.input.toString()).put("content", stub(path)))
        }
        is AgentContentPart.ImageData -> {
            val path = ContextOffload.offloadImage(context, sid, part.data, candidate.toolId, part.mimeType)
            AgentContentPart.Text(stub(path))
        }
        is AgentContentPart.Text -> part
    }
}
