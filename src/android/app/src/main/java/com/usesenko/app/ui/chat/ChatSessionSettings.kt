package com.usesenko.app.ui.chat

import android.util.Log
import com.usesenko.app.R
import com.usesenko.app.data.AutoCompactPrefs
import com.usesenko.app.data.EnhancedCachePrefs
import com.usesenko.app.data.FastModePrefs
import com.usesenko.app.data.repository.MemoryRepository
import com.usesenko.app.ui.chat.ChatViewModel.Companion.TAG
import com.usesenko.app.ui.chat.engine.lifecycle.TokenTotals
import kotlinx.coroutines.flow.update
import org.json.JSONObject

// Per-chat settings: memory writes recorded in this chat, the cache, Fast
// Mode and auto-compact toggles, and what the Token Usage sheet shows.

private const val PREVIEW_MAX = 100

/** Removes a memory this chat wrote; on success it leaves the chat's list too. */
fun ChatViewModel.revokeMemoryRecord(record: MemoryToolRecord): MemoryRepository.EntryMutationResult {
    val repository = memoryRepository
        ?: return MemoryRepository.EntryMutationResult.IOError(context.getString(R.string.chat_memory_not_available))
    val written = record.writtenContent ?: return MemoryRepository.EntryMutationResult.NotFound
    val result = repository.revokeEntry(written)
    if (result is MemoryRepository.EntryMutationResult.Success) {
        _memoryToolRecords.update { records -> records - record }
    }
    return result
}

/** Rewrites a memory this chat wrote; on success the record shows the new body. */
fun ChatViewModel.replaceMemoryRecord(record: MemoryToolRecord, newContent: String): MemoryRepository.EntryMutationResult {
    val repository = memoryRepository
        ?: return MemoryRepository.EntryMutationResult.IOError(context.getString(R.string.chat_memory_not_available))
    val written = record.writtenContent ?: return MemoryRepository.EntryMutationResult.NotFound
    val result = repository.replaceEntryBody(written, newContent)
    if (result is MemoryRepository.EntryMutationResult.Success) {
        val preview = newContent.lines().firstOrNull { it.isNotBlank() }?.take(PREVIEW_MAX) ?: ""
        _memoryToolRecords.update { records ->
            records.map { if (it === record) it.copy(writtenContent = newContent, preview = preview) else it }
        }
    }
    return result
}

/**
 * Revokes the memories written by tool calls in [deletedMessages] (a rewind
 * removed them), newest first; each matches the latest record of that write.
 */
internal fun ChatViewModel.revokeMemoryWritesInDeletedMessages(deletedMessages: List<ChatMessage>) {
    if (memoryRepository == null) return
    val written = deletedMessages.flatMap { message ->
        message.toolBlocks
            .filter { it.kind == "tool_use" && it.toolName == "memory_write" }
            .mapNotNull { block -> memoryWriteContent(block.toolArgs) }
    }
    for (content in written.asReversed()) {
        val record = _memoryToolRecords.value.lastOrNull { it.isWrite && it.writtenContent == content } ?: continue
        val result = revokeMemoryRecord(record)
        Log.i(TAG, "Rewind revoked a memory write: $result")
    }
}

/** The non-blank `content` argument of a memory_write call, or null. */
private fun memoryWriteContent(toolArgs: String): String? = try {
    JSONObject(toolArgs).optString("content").takeIf { it.isNotBlank() }
} catch (_: Exception) {
    null
}

fun ChatViewModel.isEnhancedCacheConfirmed(): Boolean = EnhancedCachePrefs.isConfirmed(context)

fun ChatViewModel.confirmAndEnableEnhancedCache() {
    EnhancedCachePrefs.setConfirmed(context)
    _enhancedCacheEnabled.value = true
}

fun ChatViewModel.setEnhancedCacheEnabled(enabled: Boolean) {
    _enhancedCacheEnabled.value = enabled
}

fun ChatViewModel.setFastModeEnabled(enabled: Boolean) {
    FastModePrefs.setEnabled(context, enabled)
    _fastModeEnabled.value = enabled
}

fun ChatViewModel.setAutoCompactEnabled(enabled: Boolean) {
    AutoCompactPrefs.setEnabled(context, enabled)
    _autoCompactEnabled.value = enabled
}

/**
 * The context window the chat works with: the active entry's model (read
 * live from the config), else the current model, capped by the selected
 * group's limit when it sets one.
 */
internal fun ChatViewModel.effectiveContextWindowTokens(): Int? {
    val config = providerRepository.config.value
    val model = _activeEntryId.value?.let { id -> config.entryById(id)?.model }
        ?: currentModel
        ?: return null
    val window = model.contextWindowTokens
    val limit = _selectedGroupId.value?.let { id -> config.modelGroups.firstOrNull { it.id == id } }?.contextLimitTokens
    return if (limit != null && limit > 0) minOf(window, limit) else window
}

fun ChatViewModel.thinkingInfo(): ChatViewModel.ThinkingInfo? {
    val model = currentModel ?: return null
    val supported = model.supportsReasoning == true
    val level = _thinkingLevel.value
    val enabled = supported && level.isEnabled
    return ChatViewModel.ThinkingInfo(supported = supported, enabled = enabled, level = if (enabled) level.displayName else "—")
}

/** Stored token totals for this chat, and its loop count from the bubbles on screen. */
suspend fun ChatViewModel.loadSessionTokenStats(): ChatViewModel.SessionTokenStats {
    val id = realSessionId.ifEmpty { sessionId }
    if (id.isEmpty()) return ChatViewModel.SessionTokenStats(0, 0, 0, 0, 0, 0)
    val sums = TokenTotals.sum(chatRepository.sessionTokenUsages(id))
    return ChatViewModel.SessionTokenStats(
        input = sums.input,
        output = sums.output,
        cacheRead = sums.cacheRead,
        cacheWrite = sums.cacheWrite,
        context = sums.context,
        loopCount = TokenTotals.loopCount(_messages.value),
    )
}
