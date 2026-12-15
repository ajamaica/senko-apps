package com.usesenko.app.ui.chat

import android.net.Uri
import android.util.Log
import androidx.lifecycle.viewModelScope
import com.usesenko.app.R
import com.usesenko.app.data.db.MessageEntity
import com.usesenko.app.ui.chat.ChatViewModel.Companion.TAG
import com.usesenko.app.ui.chat.core.ChatDisplayText
import com.usesenko.app.ui.chat.engine.actions.AttachmentFiles
import com.usesenko.app.ui.chat.engine.actions.StoredTurns
import com.usesenko.app.ui.chat.engine.actions.StoredTurns.VisibilityRule
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.launch

// Per-message actions that rewind the conversation: edit and resend, retry,
// and delete from here. Rerun from a tool block lives in ChatToolRerun.kt.

// ── Edit ────────────────────────────────────────────────────────────────

/**
 * Puts user message [messageId] back in the composer: enters edit mode,
 * restores its attachments and returns the text to prefill. Null when the
 * message cannot be edited (a run is streaming, unknown id, not a user turn).
 */
fun ChatViewModel.editMessage(messageId: String): String? {
    if (_isStreaming.value) return null
    val message = _messages.value.firstOrNull { it.id == messageId } ?: return null
    if (message.role != "user") return null
    val text = if (ChatDisplayText.hasAttachedFiles(message.content)) {
        stripAttachedFilesXml(message.content).trim()
    } else {
        message.content
    }
    _attachments.value = attachmentsOf(message)
    _editingMessageId.value = messageId
    return text
}

/** Leaves edit mode; attachments restored by [editMessage] go with it. */
fun ChatViewModel.cancelEdit() {
    if (_editingMessageId.value != null) _attachments.value = emptyList()
    _editingMessageId.value = null
}

/** The composer attachments a sent message carried: images first, then files. */
private fun attachmentsOf(message: ChatMessage): List<InputAttachment> {
    val names = message.attachmentNames
    val images = message.imageUris.mapIndexed { i, uri ->
        restoredAttachment(names.getOrNull(i), uri, InputAttachment.Kind.IMAGE)
    }
    val files = message.attachmentUris.mapIndexed { j, uri ->
        restoredAttachment(names.getOrNull(message.imageUris.size + j), uri, InputAttachment.Kind.DOCUMENT)
    }
    return images + files
}

private fun restoredAttachment(storedName: String?, uri: Uri, kind: InputAttachment.Kind): InputAttachment {
    val isImage = kind == InputAttachment.Kind.IMAGE
    val name = storedName
        ?: uri.lastPathSegment
        ?: if (isImage) "image" else "file"
    val fallbackMime = if (isImage) "image/*" else "application/octet-stream"
    val mime = AttachmentFiles.platformMimeFor(name) ?: fallbackMime
    return InputAttachment(fileName = name, uri = uri, mimeType = mime, kind = kind)
}

/**
 * Cuts the conversation back to just before [messageId], the message being
 * edited, so the send that follows stores the edited text in its place.
 * Runs inside the send coroutine.
 */
internal suspend fun ChatViewModel.truncateBeforeEdit(messageId: String) {
    val all = _messages.value
    val index = all.indexOfFirst { it.id == messageId }
    if (index < 0) return
    val kept = ArrayList(all.subList(0, index))
    val removed = all.subList(index, all.size).toList()
    val userOrdinal = kept.count { it.role == "user" }

    _messages.value = kept
    dropLiveStreamState(kept, onlyWhileLive = true)
    revokeMemoryWritesInDeletedMessages(removed)

    val sid = activeSessionId
    val rows = chatRepository.loadMessages(sid)
    StoredTurns.anchorRow(rows, userOrdinal, VisibilityRule.WITHOUT_ATTACHED_FILES)?.let { anchor ->
        chatRepository.deleteMessagesAfter(sid, anchor.sortOrder)
    }
    rebuildHistoryFromStore(sid)
}

// ── Retry ───────────────────────────────────────────────────────────────

/**
 * Regenerates the reply to user message [messageId]: everything after it is
 * dropped, in the list and the store, and the model is asked again.
 */
fun ChatViewModel.retryFromMessage(messageId: String) {
    if (_isStreaming.value) return
    _canResume.value = false
    val all = _messages.value
    val index = all.indexOfFirst { it.id == messageId }
    if (index < 0) return
    _forceScrollToBottom.tryEmit(Unit)
    val target = all[index]
    if (target.role != "user" || target.content.isBlank()) return
    val provider = turnProvider() ?: run {
        _error.value = context.getString(R.string.chat_error_no_provider)
        return
    }

    _error.value = null
    val kept = all.subList(0, index + 1).toMutableList()
    val removed = all.subList(index + 1, all.size).toList()
    val userOrdinal = kept.count { it.role == "user" } - 1
    if (target.isQueued) {
        target.queuedPromptId?.let { queued -> _promptQueue.update { queue -> queue.filterNot { it.id == queued } } }
        kept[index] = target.copy(isQueued = false, queuedPromptId = null)
    }
    _messages.value = kept
    dropLiveStreamState(kept)
    revokeMemoryWritesInDeletedMessages(removed)
    // Claimed now, so a second tap is refused while the store work runs.
    _isStreaming.value = true

    viewModelScope.launch {
        var replyStarted = false
        try {
            val sid = activeSessionId
            val rows = chatRepository.loadMessages(sid)
            StoredTurns.anchorRow(rows, userOrdinal, VisibilityRule.ANY_TEXT)?.let { anchor ->
                chatRepository.deleteMessagesAfter(sid, anchor.sortOrder + 1)
            }
            rebuildHistoryFromStore(sid)
            startRewoundReply(provider)
            replyStarted = true
        } finally {
            // An exception still leaves the coroutine unhandled (Known bug 13).
            if (!replyStarted) _isStreaming.value = false
        }
    }
}

// ── Delete from here ────────────────────────────────────────────────────

/** Removes [messageId] and every later message, with no new reply. */
fun ChatViewModel.deleteFromMessage(messageId: String) {
    if (_isStreaming.value) return
    _canResume.value = false
    val all = _messages.value
    val index = all.indexOfFirst { it.id == messageId }
    if (index < 0) return
    val target = all[index]
    val kept = all.subList(0, index).toList()
    val removed = all.subList(index, all.size).toList()
    val userOrdinal = all.subList(0, index + 1).count { it.role == "user" } - 1

    val droppedQueueIds = removed.mapNotNullTo(HashSet()) { it.queuedPromptId }
    if (droppedQueueIds.isNotEmpty()) {
        _promptQueue.update { queue -> queue.filterNot { it.id in droppedQueueIds } }
    }
    _messages.value = kept
    dropLiveStreamState(kept)
    revokeMemoryWritesInDeletedMessages(removed)

    viewModelScope.launch {
        val sid = activeSessionId
        val rows = chatRepository.loadMessages(sid)
        val cutAt = if (userOrdinal < 0) {
            0
        } else {
            StoredTurns.anchorRow(rows, userOrdinal, VisibilityRule.ANY_TEXT)?.let { anchor ->
                if (target.role == "user") anchor.sortOrder else anchor.sortOrder + 1
            }
        }
        if (cutAt != null) chatRepository.deleteMessagesAfter(sid, cutAt)
        val remaining = rebuildHistoryFromStore(sid)
        try {
            chatRepository.updateSessionPreview(sid, remaining.lastOrNull()?.partsJson ?: "[]")
        } catch (e: CancellationException) {
            throw e
        } catch (e: Exception) {
            Log.w(TAG, "deleteFromMessage: list preview not refreshed: ${e.message}")
        }
    }
}

// ── Shared by the rewinding actions ─────────────────────────────────────

/**
 * Drops live stream deltas and flush throttles of every message not in
 * [kept]. With [onlyWhileLive] (edit), nothing is touched when no delta is live.
 */
internal fun ChatViewModel.dropLiveStreamState(kept: List<ChatMessage>, onlyWhileLive: Boolean = false) {
    val live = _streamingById.value
    if (onlyWhileLive && live.isEmpty()) return
    val keptIds = kept.mapTo(HashSet()) { it.id }
    if (live.keys.any { it !in keptIds }) _streamingById.value = live.filterKeys { it in keptIds }
    retainStreamFlushStates(keptIds)
}

/**
 * Replaces the model history with the session's stored rows and resets the
 * loop detector. Returns the rows it read.
 */
internal suspend fun ChatViewModel.rebuildHistoryFromStore(sid: String): List<MessageEntity> {
    val rows = chatRepository.loadMessages(sid).sortedBy { it.sortOrder }
    agentHistory.clear()
    rows.forEach { agentHistory.add(it.toLLMMessage()) }
    toolLoopDetector.reset()
    return rows
}
