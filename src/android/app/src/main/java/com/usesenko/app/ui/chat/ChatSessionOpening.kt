package com.usesenko.app.ui.chat

import android.util.Log
import androidx.lifecycle.viewModelScope
import com.usesenko.app.R
import com.usesenko.app.crash.CrashFrequencyDetector
import com.usesenko.app.data.db.ChatSessionEntity
import com.usesenko.app.data.db.CompactMarkerEntity
import com.usesenko.app.data.db.MessageEntity
import com.usesenko.app.data.model.LLMMessage
import com.usesenko.app.data.model.ThinkingLevel
import com.usesenko.app.logging.AppLogger
import com.usesenko.app.service.SessionActivityTracker
import com.usesenko.app.ui.chat.ChatViewModel.Companion.TAG
import com.usesenko.app.ui.chat.engine.lifecycle.CompactDivider
import com.usesenko.app.ui.chat.engine.lifecycle.InterruptedTail
import com.usesenko.app.ui.editor.host.DocumentRef
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

// Opening a chat: its stored row, its model, its messages and compaction
// divider, and whether its last turn was cut off.

private const val UNTITLED = "New Chat"

/**
 * Opens the chat. Skipped entirely while safe mode is on (the safe-mode
 * listener calls it again). Otherwise one Main coroutine applies the stored
 * row, picks the model, then loads the messages; `sessionLoaded` opens when
 * it ends, however it ends. Store errors are not caught (spec L17).
 */
internal fun ChatViewModel.loadSession() {
    if (CrashFrequencyDetector.isSafeMode()) return
    viewModelScope.launch {
        try {
            _availableGroups.value = providerRepository.config.value.modelGroups
            if (isDraft) {
                openDraft()
                return@launch
            }
            val row = chatRepository.getSession(sessionId) ?: return@launch
            applyStoredRow(row)
            chooseStoredModel(row)
            loadStoredMessages()
            detectInterruptedTail()
        } finally {
            sessionLoaded.value = true
        }
    }
}

/**
 * Reopens the chat from the store (after a compaction is reverted). The
 * model history is appended to again, so it then holds every turn twice
 * (spec L16, kept on purpose).
 */
internal fun ChatViewModel.reloadSessionFromDb() {
    if (realSessionId.isEmpty() && sessionId.isEmpty()) return
    loadSession()
}

/** A draft has no row: it shows as untitled and only picks a model. */
private fun ChatViewModel.openDraft() {
    _sessionTitle.value = UNTITLED
    _sessionCategory.value = null
    val groupId = initialGroupId ?: providerRepository.defaultPrimaryGroupId
    if (groupId != null && resolveProviderFromGroup(groupId)) {
        _selectedGroupId.value = groupId
        applyGroupThinkingDefault(groupId)
    } else {
        applyNewChatDefaultModel()
    }
}

private fun ChatViewModel.applyStoredRow(row: ChatSessionEntity) {
    _sessionTitle.value = row.title ?: UNTITLED
    _sessionCategory.value = row.category
    _sessionSource.value = row.source
    _memoryEnabled.value = row.memoryEnabled != 0
    _thinkingLevel.value = ThinkingLevel.entries.firstOrNull { it.name == row.thinkingOverride } ?: ThinkingLevel.OFF
    // A tools-only host (a chat-opened browser) lends tools, not its document.
    documentRef = row.documentRef?.let(DocumentRef::fromJson) ?: editorHost?.takeIf { isEmbedded }?.documentRef
    // The row's kind is known now (no row: stays unknown, and the link gate stays closed).
    noteStoredKind(row.id)
}

/** Binding, then the stored model id, then the default group; the first that resolves wins. */
private fun ChatViewModel.chooseStoredModel(row: ChatSessionEntity) {
    if (restoreFromBinding(row.modelBinding)) return
    if (adoptStoredModelId(row.modelId)) return
    val defaultGroup = providerRepository.defaultPrimaryGroupId ?: return
    if (resolveProviderFromGroup(defaultGroup)) _selectedGroupId.value = defaultGroup
}

/**
 * Shows the visible entry serving [modelId]. It counts as resolved only when
 * its provider has a credential; without one the name and entry stay shown
 * with no provider (spec L13). The default group is adopted when the entry
 * belongs to it, without its name (spec L12). Both kept on purpose.
 */
private fun ChatViewModel.adoptStoredModelId(modelId: String): Boolean {
    val entry = providerRepository.allVisibleEntries().firstOrNull { it.model.id == modelId } ?: return false
    currentModel = entry.model
    _modelName.value = entry.model.displayName
    _activeEntryId.value = entry.id
    val instance = providerRepository.instance(entry.providerInstanceId) ?: return false
    if (!providerRepository.hasAnyCredential(instance)) return false
    _providerName.value = providerLabel(instance, entry)
    currentProvider = buildProvider(instance, entry.model)
    val defaultGroup = providerRepository.defaultPrimaryGroupId?.let(providerRepository::group)
    if (defaultGroup != null && entry.id in defaultGroup.memberEntryIds) _selectedGroupId.value = defaultGroup.id
    return true
}

/** Stored rows as bubbles and model history (appended), with the divider restored. */
private suspend fun ChatViewModel.loadStoredMessages() {
    val id = sessionId
    val loaded = withContext(Dispatchers.IO) {
        val rows = chatRepository.loadMessages(id)
        LoadedRows(rows, rows.toChatMessages(), rows.map { it.toLLMMessage() })
    }
    agentHistory.addAll(loaded.history)
    val marker = readLatestMarker(id)
    _compactSummary.value = marker?.summary
    _cachedLatestMarker = marker
    contextReading = null
    _visibleMessageCap.value = ChatViewModel.INITIAL_VISIBLE_MESSAGE_CAP
    historicalMessageIds = loaded.bubbles.map { it.id }.toSet()
    _messages.value = if (marker == null) loaded.bubbles else withRestoredDivider(loaded, marker)
}

private class LoadedRows(val rows: List<MessageEntity>, val bubbles: List<ChatMessage>, val history: List<LLMMessage>)

private suspend fun ChatViewModel.readLatestMarker(id: String): CompactMarkerEntity? = try {
    chatRepository.dao.latestCompactMarker(id)
} catch (e: CancellationException) {
    throw e
} catch (e: Exception) {
    Log.w(TAG, "Reading the compaction marker failed: ${e.message}")
    null
}

/** Places the divider; a healed marker is saved (best effort) and used from now on. */
private suspend fun ChatViewModel.withRestoredDivider(loaded: LoadedRows, marker: CompactMarkerEntity): List<ChatMessage> {
    val placement = CompactDivider.place(
        bubbles = loaded.bubbles,
        marker = marker,
        rows = loaded.rows,
        historyRowIds = loaded.history.mapNotNull { it.dbMessageId }.toSet(),
        countLabel = { n -> context.resources.getQuantityString(R.plurals.chat_compact_messages_compacted, n, n) },
    )
    val healed = placement.healedMarker ?: return placement.messages
    try {
        chatRepository.dao.updateCompactMarker(healed)
    } catch (e: CancellationException) {
        throw e
    } catch (e: Exception) {
        Log.w(TAG, "Saving the healed compaction marker failed: ${e.message}")
    }
    _cachedLatestMarker = healed
    _compactSummary.value = healed.summary
    return placement.messages
}

/**
 * Offers Resume when the stored history ends mid-turn. Skipped while this
 * view model streams or the session runs elsewhere. Never clears the flag.
 */
private fun ChatViewModel.detectInterruptedTail() {
    if (_isStreaming.value || SessionActivityTracker.isActive(activeSessionId)) return
    val last = agentHistory.lastOrNull() ?: return
    val shape = InterruptedTail.shapeOf(last) ?: return
    markRedetectingInterruptedTail()
    _canResume.value = true
    AppLogger.info(TAG, "Opened chat ends mid-turn (${shape.label}); Resume offered")
}
