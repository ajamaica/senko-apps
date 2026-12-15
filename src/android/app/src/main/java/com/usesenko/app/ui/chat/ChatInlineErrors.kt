package com.usesenko.app.ui.chat

import android.util.Log
import androidx.lifecycle.viewModelScope
import com.usesenko.app.R
import com.usesenko.app.ui.chat.ChatViewModel.Companion.TAG
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch

// Errors shown under the last assistant message. The lasting kind is also
// written to that message's stored row; the transient kind (a retry
// countdown) is shown only.

/** The index of the last assistant message in [list], or -1. */
private fun lastAssistantIndex(list: List<ChatMessage>): Int = list.indexOfLast { it.role == "assistant" }

/**
 * Shows [errorText] on the last assistant message, ends its streaming state
 * and stores it on the session's last assistant row. Without an assistant
 * message it becomes the chat error.
 */
internal fun ChatViewModel.setInlineError(errorText: String) {
    flushAllStreamingDeltas()
    val text = errorText.ifBlank { context.getString(R.string.error_empty_response_generic) }
    val list = _messages.value
    val at = lastAssistantIndex(list)
    if (at < 0) {
        _error.value = text
        return
    }
    _messages.value = list.toMutableList().also {
        it[at] = it[at].copy(error = text, isStreaming = false, isAwaitingModelResponse = false)
    }
    val sid = activeSessionId
    if (sid.isEmpty()) return
    viewModelScope.launch(Dispatchers.IO) {
        try {
            chatRepository.updateLastAssistantError(sid, text)
        } catch (e: Exception) {
            Log.w(TAG, "storing the inline error failed: ${e.message}")
        }
    }
}

/** Shows [errorText] on the last assistant message only; nothing else changes. */
internal fun ChatViewModel.setTransientInlineError(errorText: String) {
    val list = _messages.value
    val at = lastAssistantIndex(list)
    if (at < 0) return
    _messages.value = list.toMutableList().also { it[at] = it[at].copy(error = errorText) }
}

/** Removes the last assistant message's error, from the list and from its stored rows. */
internal fun ChatViewModel.clearInlineError() {
    val list = _messages.value
    val at = lastAssistantIndex(list)
    if (at < 0 || list[at].error == null) return
    val message = list[at]
    _messages.value = list.toMutableList().also { it[at] = message.copy(error = null) }
    val sid = activeSessionId
    if (sid.isEmpty()) return
    val rowIds = message.sourceDbIds
    viewModelScope.launch(Dispatchers.IO) {
        try {
            if (rowIds.isEmpty()) {
                chatRepository.updateLastAssistantError(sid, null)
            } else {
                for (rowId in rowIds) chatRepository.updateMessageErrorInfo(rowId, null)
            }
        } catch (e: Exception) {
            Log.w(TAG, "clearing the stored error failed: ${e.message}")
        }
    }
}
