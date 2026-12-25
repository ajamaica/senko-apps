package com.usesenko.app.ui.chat

import android.util.Log
import androidx.lifecycle.viewModelScope
import com.usesenko.app.sandbox.ExecutionCoordinator
import com.usesenko.app.ui.chat.ChatViewModel.Companion.TAG
import com.usesenko.app.ui.chat.engine.lifecycle.DraftResources
import com.usesenko.app.ui.chat.engine.lifecycle.ModelBinding
import com.usesenko.app.webhooks.WebhookOpenedStore
import com.usesenko.app.webhooks.WebhookTaskStore
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

// The chat's stored session row: created when a draft first needs one,
// wiped by Clear chat, and dropped when an empty chat is left.

private const val UNKNOWN_MODEL = "unknown"

/**
 * The stored session id, creating the row the first time a draft needs it.
 * The draft's view model entry, files, skill and MCP overrides and browser
 * tabs follow it to the new id; the model binding is saved last. No guard
 * against two callers at once: both would create a row (spec known bug 11).
 */
internal suspend fun ChatViewModel.ensureSession(): String {
    if (realSessionId.isNotEmpty()) return realSessionId
    val document = documentRef
    val modelId = currentModel?.id
        ?: providerRepository.allVisibleEntries().firstOrNull()?.model?.id
        ?: UNKNOWN_MODEL
    val row = chatRepository.createSession(
        modelId = modelId,
        title = document?.name,
        memoryEnabled = _memoryEnabled.value,
        documentRef = document?.toJson(),
    )
    val newId = row.id
    realSessionId = newId
    // Made with this chat's document (or none): its kind is known.
    noteStoredKind(newId)
    if (document != null) _sessionTitle.value = document.name
    pendingSource?.let { source ->
        chatRepository.dao.updateSource(newId, source)
        _sessionSource.value = source
        pendingSource = null
    }
    initialFolderId?.let { folder -> chatRepository.setFolderForSessions(folder, listOf(newId)) }
    if (isDraft) promoteDraft(sessionId, newId)
    ModelBinding.of(_selectedGroupId.value, _activeEntryId.value)?.let { binding ->
        chatRepository.updateSessionBinding(newId, binding.toJson(), modelId)
    }
    return newId
}

/** Records the pending webhook event against [sessionId] when the turn being sent, with [note], is its draft. */
internal fun ChatViewModel.recordWebhookTurn(note: String?, sessionId: String) {
    val origin = pendingWebhook ?: return
    if (origin.recordIfSent(note, WebhookOpenedStore(context), WebhookTaskStore(context), sessionId)) pendingWebhook = null
}

/** Hands everything kept under the draft id over to [newId]. */
private fun ChatViewModel.promoteDraft(draftId: String, newId: String) {
    ChatViewModelStore.rename(draftId, newId)
    val filesDir = context.filesDir
    try {
        ExecutionCoordinator.sessionDidTerminate(draftId)
    } catch (e: Throwable) {
        Log.w(TAG, "Stopping the draft's shell failed: ${e.message}")
    }
    // Without a draft folder nothing moves, the tab snapshot included (spec E11, known bug 13).
    val folderMoved = DraftResources.moveSessionFolder(filesDir, draftId, newId) { file, e ->
        Log.w(TAG, "Moving draft file ${file.name} failed: ${e.message}")
    }
    if (folderMoved) {
        try {
            DraftResources.moveTabSnapshot(filesDir, draftId, newId)
        } catch (e: Exception) {
            Log.w(TAG, "Moving the draft's browser tabs failed: ${e.message}")
        }
    }
    skillRepository?.renameSessionOverrides(draftId, newId)
    mcpRepository?.renameSessionOverrides(draftId, newId)
    rekeyOwnBrowserPool(newId)
}

/** Points the chat's own tab pool (if it exists) at [newId]. A borrowed pool keeps its key. */
internal fun ChatViewModel.rekeyOwnBrowserPool(newId: String) {
    _browserTabPoolRef?.setSession(newId)
}

/** Releases the chat's own tabs (if the pool exists). A borrowed pool's tabs stay as they are. */
internal fun ChatViewModel.releaseOwnBrowserTabs() {
    _browserTabPoolRef?.releaseAllTabs()
}

/**
 * Clear chat: empties the conversation, its model history and the related
 * view state at once, then deletes its stored messages and compaction
 * markers in the background. The row, title and session files stay.
 */
fun ChatViewModel.clearChat() {
    if (_isStreaming.value) cancelStream()
    resetConversation()
    resetCompaction()
    resetComposer()
    _selectedToolDetailId.value = null
    releaseOwnBrowserTabs()
    val id = activeSessionId
    try {
        DraftResources.tabSnapshot(context.filesDir, id).delete()
    } catch (e: Exception) {
        Log.w(TAG, "Deleting the browser tab snapshot failed: ${e.message}")
    }
    viewModelScope.launch {
        chatRepository.dao.deleteMessages(id)
        chatRepository.dao.deleteCompactMarkers(id)
        Log.i(TAG, "Cleared the stored messages of $id")
    }
}

private fun ChatViewModel.resetConversation() {
    clearAllStreamFlushStates()
    _streamingById.value = emptyMap()
    _messages.value = emptyList()
    historicalMessageIds = emptySet()
    agentHistory.clear()
    toolLoopDetector.reset()
    _error.value = null
    _canResume.value = false
}

private fun ChatViewModel.resetCompaction() {
    compactJob?.cancel()
    _compactSummary.value = null
    _cachedLatestMarker = null
    contextReading = null
}

private fun ChatViewModel.resetComposer() {
    _attachments.value = emptyList()
    pendingCardActionNotes.clear()
    _hasInjectedShareContent.value = false
    _promptQueue.value = emptyList()
}

/**
 * Leaving the screen: a stored chat that never got a message (and is not
 * streaming or holding attachments) is deleted and its view model released.
 */
fun ChatViewModel.cleanupIfEmptyOnExit() {
    val id = realSessionId
    if (id.isEmpty() || _isStreaming.value || _attachments.value.isNotEmpty()) return
    viewModelScope.launch(Dispatchers.IO) {
        try {
            if (chatRepository.messageCount(id) > 0) return@launch
            Log.i(TAG, "Deleting empty chat $id on exit")
            chatRepository.deleteSession(id)
            withContext(Dispatchers.Main) { ChatViewModelStore.release(id) }
        } catch (e: Throwable) {
            Log.w(TAG, "Removing empty chat $id failed: ${e.message}")
        }
    }
}
