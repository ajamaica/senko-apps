package com.usesenko.app.ui.chat

import androidx.lifecycle.viewModelScope
import com.usesenko.app.R
import com.usesenko.app.data.db.CompactMarkerEntity
import com.usesenko.app.data.model.LLMMessage
import com.usesenko.app.data.model.ThinkingLevel
import com.usesenko.app.logging.AppLogger
import com.usesenko.app.provider.LLMProvider
import com.usesenko.app.ui.chat.ChatViewModel.Companion.TAG
import com.usesenko.app.ui.chat.core.CompactionBudget
import com.usesenko.app.ui.chat.engine.context.CompactRange
import com.usesenko.app.ui.chat.engine.context.SummaryWriter
import java.util.UUID
import kotlin.coroutines.coroutineContext
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineStart
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.NonCancellable
import kotlinx.coroutines.TimeoutCancellationException
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.job
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import kotlinx.coroutines.withTimeout

// Compaction: the older history is summarised by the model and a marker
// stored, after which requests carry the summary instead of what it covers
// (see ChatRequestHistory.kt). The history itself keeps every turn, so a
// compaction can be reverted. Entry points are called on Main; the work runs
// on IO in viewModelScope and posts its notices to Main.

/** Window assumed for the summary's output budget when the chat's model has none. */
private const val UNKNOWN_SUMMARY_WINDOW = 128_000

/** The session the markers belong to. */
private val ChatViewModel.markerSessionId: String
    get() = realSessionId.ifEmpty { sessionId }

private fun ChatViewModel.compactNotice(text: String, payload: String? = null) =
    appendSystemInfo(text, iconKind = "compact", payload = payload)

/**
 * Folds the history up to the last stored entry (or up to
 * [anchorIdxOverride]) into a summary. [allowDuringProcessing] is the agent
 * loop compacting between its own rounds: a run may be streaming, and the
 * summary is asked for as a mid-run one. [onFinished] is called once: with
 * false at once when the compaction is refused, else when it ends, with
 * whether a marker was written.
 */
internal fun ChatViewModel.compactAll(
    anchorIdxOverride: Int? = null,
    allowDuringProcessing: Boolean = false,
    onFinished: ((Boolean) -> Unit)? = null,
) {
    fun refuse(reason: Int) {
        compactNotice(context.getString(reason))
        onFinished?.invoke(false)
    }
    if (_isStreaming.value && !allowDuringProcessing) return refuse(R.string.chat_compact_blocked_streaming)
    if (_isCompacting.value) return refuse(R.string.chat_compact_already_running)
    if (currentProvider == null) return refuse(R.string.chat_compact_no_provider)
    val history = agentHistory.toList()
    if (history.isEmpty()) return refuse(R.string.chat_compact_session_empty)
    val anchor = CompactRange.anchor(history, anchorIdxOverride)
    if (anchor < 0) return refuse(R.string.chat_compact_no_persisted_messages)
    val start = CompactRange.start(history, _cachedLatestMarker)
    if (start > anchor) return refuse(R.string.chat_compact_already_compacted)

    val range = history.subList(start, anchor + 1).toList()
    _isCompacting.value = true
    // Shown before compactAll returns. A failure here is not caught (known bug 14).
    val timeoutMs = ChatViewModel.compactTimeoutMsFor(formatTranscriptForSummary(range).length)
    compactCallsIssued.set(0)
    _compactProgress.value = ChatViewModel.CompactProgress(
        startedAtMs = System.currentTimeMillis(), depth = 0, callsIssued = 0,
        callBudget = ChatViewModel.MAX_COMPACT_LLM_CALLS, timeoutSeconds = (timeoutMs / 1000).toInt(),
    )
    AppLogger.info(TAG, "[Compact] folding entries $start..$anchor of ${history.size} (midRun=$allowDuringProcessing)")
    // ATOMIC: the body always runs, so its finally releases the lock and calls onFinished even when cancelled before it starts.
    compactJob = viewModelScope.launch(Dispatchers.IO, start = CoroutineStart.ATOMIC) {
        runCompaction(history, anchor, range, timeoutMs, allowDuringProcessing, onFinished)
    }
}

private suspend fun ChatViewModel.runCompaction(
    history: List<LLMMessage>,
    anchor: Int,
    range: List<LLMMessage>,
    timeoutMs: Long,
    midRun: Boolean,
    onFinished: ((Boolean) -> Unit)?,
) {
    var folded = false
    val timeoutSeconds = (timeoutMs / 1000).toInt()
    val previousSummary = _compactSummary.value
    try {
        val writer = SummaryWriter(
            midRun = midRun,
            calls = compactCallsIssued,
            beforeCall = { depth, number -> _compactProgress.update { it?.copy(depth = depth, callsIssued = number) } },
        ) { message, depth -> askForSummary(message, depth, midRun) }
        val summary = withTimeout(timeoutMs) { writer.write(range, previousSummary) }.trim()
        if (summary.isEmpty()) {
            withContext(Dispatchers.Main) { compactNotice(context.getString(R.string.chat_compact_no_output)) }
            return
        }
        // The anchor is checked against the store once the summary is in.
        val stored = CompactRange.storedAnchor(history, anchor, storedMessageIds())
        if (stored < 0) {
            withContext(Dispatchers.Main) { compactNotice(context.getString(R.string.chat_compact_failed_no_anchor)) }
            return
        }
        val anchorId = history[stored].dbMessageId.orEmpty()
        val marker = CompactMarkerEntity(
            id = UUID.randomUUID().toString(),
            sessionId = markerSessionId,
            summary = summary,
            firstKeptSortOrder = Int.MAX_VALUE,
            compactedCount = range.size,
            createdAt = System.currentTimeMillis(),
            uiBoundarySortOrder = null,
            boundaryMessageId = null,
            firstKeptMessageId = null,
            lastCompactedMessageId = anchorId,
            version = 2,
        )
        try {
            chatRepository.dao.insertCompactMarker(marker)
        } catch (e: Exception) {
            AppLogger.warning(TAG, "[Compact] storing marker ${marker.id} failed, applying it for this session only: ${e.message}")
        }
        _compactSummary.value = summary
        _cachedLatestMarker = marker
        _lastTurnContextTokens.value = 0
        withContext(Dispatchers.Main) {
            val greyed = CompactRange.grey(_messages.value, anchorId)
            _messages.value = greyed.messages
            compactNotice(
                context.resources.getQuantityString(R.plurals.chat_compact_messages_compacted, greyed.count, greyed.count),
                payload = summary,
            )
        }
        folded = true
        AppLogger.info(TAG, "[Compact] marker ${marker.id}: ${range.size} entries up to $anchorId, summary ${summary.length} chars, ${compactCallsIssued.get()} calls")
    } catch (e: TimeoutCancellationException) {
        val calls = compactCallsIssued.get()
        AppLogger.warning(TAG, "[Compact] timed out after $calls calls (budget ${timeoutSeconds}s)")
        withContext(Dispatchers.Main) {
            compactNotice(context.resources.getQuantityString(R.plurals.chat_compact_timed_out, calls, timeoutSeconds, calls))
        }
    } catch (e: CancellationException) {
        // Cancelled by the user or by the run waiting for it; a cancellation the provider throws on its own is not shown.
        if (coroutineContext.job.isCancelled) {
            AppLogger.info(TAG, "[Compact] cancelled")
            try {
                withContext(NonCancellable + Dispatchers.Main) { compactNotice(context.getString(R.string.chat_compact_cancelled)) }
            } catch (failure: Exception) {
                AppLogger.warning(TAG, "[Compact] could not show the cancelled notice: ${failure.message}")
            }
        } else {
            AppLogger.warning(TAG, "[Compact] summary call was cancelled: ${e.message}")
        }
        throw e
    } catch (e: Exception) {
        AppLogger.warning(TAG, "[Compact] failed: ${e::class.java.simpleName}: ${e.message}")
        withContext(Dispatchers.Main) {
            compactNotice(context.getString(R.string.chat_compact_failed, e.message ?: e::class.java.simpleName))
        }
    } finally {
        _isCompacting.value = false
        _compactProgress.value = null
        onFinished?.invoke(folded)
        if (folded && _promptQueue.value.isNotEmpty()) resumeQueueAfterCancel()
    }
}

/** The ids of the session's stored rows; null when they cannot be read. */
private suspend fun ChatViewModel.storedMessageIds(): Set<String>? = try {
    chatRepository.dao.loadMessages(markerSessionId).mapTo(HashSet()) { it.id }
} catch (e: Exception) {
    AppLogger.warning(TAG, "[Compact] reading stored ids failed, trusting the anchor: ${e.message}")
    null
}

/**
 * One summary request on the chat's model, read when the call starts. A
 * failure that is that model's own trouble (rate limit, outage, bad key) is
 * tried on the group's next models in turn.
 */
private suspend fun ChatViewModel.askForSummary(message: String, depth: Int, midRun: Boolean): String {
    val provider = currentProvider ?: throw IllegalStateException("No LLM provider available for compaction")
    val window = effectiveContextWindowTokens() ?: UNKNOWN_SUMMARY_WINDOW
    val cap = currentModel?.let(provider::effectiveMaxOutputTokens)
    try {
        return provider.summarise(message, window, cap, depth, midRun)
    } catch (e: Exception) {
        if (!CompactionBudget.movesToNextModel(e)) throw e
        var last: Exception = e
        var failedModel = provider.model.id
        for (candidate in buildFallbackProviders(provider)) {
            val next = candidate.provider
            AppLogger.info(TAG, "[Compact] summary failed on $failedModel (${last::class.java.simpleName}: ${last.message}); trying ${next.model.id}")
            try {
                return next.summarise(message, next.model.contextWindowTokens, next.effectiveMaxOutputTokens(next.model), depth, midRun)
            } catch (failure: Exception) {
                if (!CompactionBudget.movesToNextModel(failure)) throw failure
                last = failure
                failedModel = next.model.id
            }
        }
        throw last
    }
}

private suspend fun LLMProvider.summarise(message: String, window: Int, cap: Int?, depth: Int, midRun: Boolean): String = sendMessage(
    messages = listOf(LLMMessage(role = LLMMessage.Role.USER, content = message)),
    systemPrompt = compactSummarySystemPrompt(midRun),
    maxTokens = CompactionBudget.summaryMaxOutputTokens(window, message.length, cap, depth),
    temperature = null,
    imageParts = emptyList(),
    tools = emptyList(),
    thinkingLevel = ThinkingLevel.OFF,
).text

/** Folds the history up to the last entry with [dbMessageId] (compared as given, empty too); the whole history when no entry has it. */
fun ChatViewModel.compactBefore(dbMessageId: String, includesBoundary: Boolean = false) {
    val index = agentHistory.indexOfLast { it.dbMessageId == dbMessageId }
    AppLogger.info(TAG, "[Compact] before $dbMessageId (includesBoundary=$includesBoundary) at index $index")
    if (index < 0) {
        AppLogger.warning(TAG, "[Compact] message $dbMessageId not in the history; compacting all of it")
        compactAll()
    } else {
        compactAll(anchorIdxOverride = index)
    }
}

fun ChatViewModel.runCompactNow() = compactAll()

/** Stops a running compaction; it shows that it was cancelled. */
fun ChatViewModel.cancelCompact() {
    val job = compactJob ?: return
    if (job.isActive) job.cancel(CancellationException("compact cancelled by user"))
}

/** Drops the latest marker: the compacted messages are sent in full again, or under the marker before it. */
fun ChatViewModel.revertCompact() {
    if (_isStreaming.value) return compactNotice(context.getString(R.string.chat_compact_revert_blocked_streaming))
    if (_isCompacting.value) return compactNotice(context.getString(R.string.chat_compact_revert_blocked_compacting))
    val marker = _cachedLatestMarker ?: return compactNotice(context.getString(R.string.chat_compact_revert_nothing))
    val sid = markerSessionId
    if (sid.isEmpty()) return
    viewModelScope.launch(Dispatchers.IO) {
        val deleted = try {
            chatRepository.dao.deleteCompactMarker(marker.id)
        } catch (e: Exception) {
            AppLogger.warning(TAG, "[Compact] deleting marker ${marker.id} failed: ${e.message}")
            0
        }
        if (deleted == 0) {
            withContext(Dispatchers.Main) { compactNotice(context.getString(R.string.chat_compact_revert_failed_marker)) }
            return@launch
        }
        val previous = chatRepository.dao.latestCompactMarker(sid)
        _cachedLatestMarker = previous
        _compactSummary.value = previous?.summary
        _lastTurnContextTokens.value = 0
        AppLogger.info(TAG, "[Compact] reverted ${marker.id}; now ${previous?.id ?: "no marker"}")
        withContext(Dispatchers.Main) { _messages.value = _messages.value.filterNot(CompactRange::isCompactRow) }
        withContext(Dispatchers.Main) { reloadSessionFromDb() }
    }
}
