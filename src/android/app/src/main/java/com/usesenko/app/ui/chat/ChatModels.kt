package com.usesenko.app.ui.chat

import android.net.Uri
import androidx.compose.ui.graphics.vector.ImageVector
import com.usesenko.app.browser.CheckoutHold
import com.usesenko.app.data.model.ThinkingLevel

/**
 * The live part of a reply while it streams. It travels beside the message list, so `messages`
 * keeps its reference and only the row showing this reply recomposes.
 */
data class StreamingDelta(
    val content: String,
    val toolBlocks: List<AssistantBlock>,
    val isAwaitingModelResponse: Boolean,
)

/** One row of the conversation. Immutable, and read from several threads. */
data class ChatMessage(
    val id: String,
    val role: String,
    val content: String,
    val isStreaming: Boolean = false,
    val isAwaitingModelResponse: Boolean = false,
    val imageUris: List<Uri> = emptyList(),
    val attachmentNames: List<String> = emptyList(),
    val attachmentUris: List<Uri> = emptyList(),
    val toolBlocks: List<AssistantBlock> = emptyList(),
    val thinkingLevel: ThinkingLevel? = null,
    val error: String? = null,
    val isQueued: Boolean = false,
    val queuedPromptId: String? = null,
    val isCompactedHistory: Boolean = false,
    val sourceDbIds: List<String> = emptyList(),
) {
    /** An assistant row written only to keep roles alternating; never shown in the chat. */
    val isInternalBridge: Boolean
        get() = role == "assistant" && isInternalBridgeText(content)

    companion object {
        // Saved rows hold these exact strings, so an edit here would leak old rows into the chat.
        private const val BRIDGE_CURRENT =
            "(Interrupted mid-task by a new user message. Decide based on the new message and overall context whether the prior task should continue — do not forget or abandon it unless the user explicitly says to stop, or the new message makes clear it is no longer needed.)"
        private const val BRIDGE_LEGACY =
            "(Interrupted mid-task to handle your new message. Will return to the prior task after.)"

        fun isInternalBridgeText(text: String): Boolean {
            val trimmed = text.trim()
            return trimmed == BRIDGE_CURRENT || trimmed == BRIDGE_LEGACY
        }
    }
}

/** A prompt sent while the agent loop runs, waiting to be injected or drained. */
data class QueuedPrompt(
    val id: String,
    val text: String,
    val attachments: List<InputAttachment> = emptyList(),
    /** A hidden note that goes to the model with [text] (`TurnSourceNote`). */
    val sourceNote: String? = null,
    /** Set on the person's own message: the checkout hold it ends when it is sent ([ChatViewModel.sendPersonMessage]). */
    val checkoutTap: CheckoutHold.Tap? = null,
)

enum class ToolBlockStatus { STREAMING, PENDING, RUNNING, SUCCESS, FAILED, CANCELLED, TIMEOUT }

/** A row of the composer's "/" menu. */
data class SlashCommand(
    val id: String,
    val icon: ImageVector,
    val title: String,
    val subtitle: String,
    val isSkill: Boolean = false,
    val isMcp: Boolean = false,
)

/** One piece of an assistant turn. [kind] is `text`, `tool_use`, `thinking` or `info`. */
data class AssistantBlock(
    val id: String,
    val kind: String,
    val content: String = "",
    val toolStatus: ToolBlockStatus? = null,
    val toolTitle: String = "",
    val toolName: String = "",
    val toolArgs: String = "",
    val durationMs: Long = 0L,
    val startTimeMs: Long = 0L,
    val browserURL: String? = null,
    val imageFilePath: String? = null,
    val thoughtSignature: String? = null,
) {
    val isText: Boolean
        get() = kind == "text"
}
