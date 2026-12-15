package com.usesenko.app.ui.chat

import android.util.Log
import androidx.lifecycle.viewModelScope
import com.usesenko.app.R
import com.usesenko.app.auth.ClaudeOAuthManager
import com.usesenko.app.auth.OAuthManager
import com.usesenko.app.data.model.FallbackStrategy
import com.usesenko.app.provider.LLMProvider
import com.usesenko.app.provider.ProviderFactory
import com.usesenko.app.provider.anthropic.AnthropicProvider
import com.usesenko.app.service.SessionActivityTracker
import com.usesenko.app.service.SessionConcurrencyManager
import com.usesenko.app.ui.chat.ChatViewModel.Companion.TAG
import com.usesenko.app.ui.chat.engine.actions.StoredTurns
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineStart
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.launch

// Rerun from a tool block, the reply start it shares with retry, and the
// overlay excerpt published when a run ends.

/** Id of the first assistant bubble holding tool block [blockId], or null. */
fun ChatViewModel.assistantMessageIdForToolBlock(blockId: String): String? =
    _messages.value.firstOrNull { message ->
        message.role == "assistant" && message.toolBlocks.any { it.id == blockId }
    }?.id

/**
 * Cuts the assistant turn [assistantMessageId] just before tool call
 * [blockId] and lets the model decide again from there. Returns false when
 * nothing was started.
 */
fun ChatViewModel.rerunFromToolBlock(assistantMessageId: String, blockId: String): Boolean {
    if (_isStreaming.value || blockId.isBlank()) return false
    val all = _messages.value
    val index = all.indexOfFirst { it.id == assistantMessageId }
    if (index < 0) return false
    val message = all[index]
    val blockIndex = message.toolBlocks.indexOfFirst { it.id == blockId }
    if (blockIndex < 0 || message.toolBlocks[blockIndex].kind != "tool_use") return false
    _forceScrollToBottom.tryEmit(Unit)

    // The first real block of a turn that answers a user message: rerunning
    // from it is the same as asking that user message again.
    val earlierHasSubstance = message.toolBlocks.take(blockIndex).any { block ->
        !(block.kind == "text" && block.content.isEmpty())
    }
    val followsAssistant = index > 0 && all[index - 1].role == "assistant"
    if (!earlierHasSubstance && !followsAssistant) {
        val asked = all.subList(0, index).lastOrNull { it.role == "user" && it.content.isNotBlank() } ?: return false
        retryFromMessage(asked.id)
        return true
    }

    val provider = turnProvider() ?: run {
        _error.value = context.getString(R.string.chat_error_no_provider)
        return false
    }
    _canResume.value = false
    _error.value = null
    _isStreaming.value = true

    val dropped = listOf(message.copy(toolBlocks = message.toolBlocks.drop(blockIndex))) +
        all.subList(index + 1, all.size)
    viewModelScope.launch {
        var replyStarted = false
        try {
            val sid = activeSessionId
            val location = StoredTurns.findToolCall(chatRepository.loadMessages(sid), blockId) ?: return@launch
            if (location.partIndex > 0) {
                chatRepository.deleteMessagesAfter(sid, location.row.sortOrder + 1)
                chatRepository.updateMessageParts(
                    location.row.id,
                    StoredTurns.leadingParts(location.row.partsJson, location.partIndex),
                )
            } else {
                chatRepository.deleteMessagesAfter(sid, location.row.sortOrder)
            }
            revokeMemoryWritesInDeletedMessages(dropped)
            trimListForRerun(assistantMessageId, blockIndex)
            rebuildHistoryFromStore(sid)
            startRewoundReply(provider)
            replyStarted = true
        } finally {
            // An exception still leaves the coroutine unhandled (Known bug 13).
            if (!replyStarted) _isStreaming.value = false
        }
    }
    return true
}

/**
 * The list after a rerun cut: the target bubble keeps its first [blockIndex]
 * blocks (the blocks before the rerun target, as found when the call was
 * made) and goes when there are none; every later bubble goes. The stored
 * part index plays no part here: a bubble can merge several stored rows.
 */
private fun ChatViewModel.trimListForRerun(assistantMessageId: String, blockIndex: Int) {
    val current = _messages.value
    val at = current.indexOfFirst { it.id == assistantMessageId }
    if (at < 0) return
    val kept = current.subList(0, at).toMutableList()
    if (blockIndex > 0) {
        val target = current[at]
        val blocks = target.toolBlocks.take(blockIndex)
        kept += target.copy(
            toolBlocks = blocks,
            content = blocks.filter { it.kind == "text" }.joinToString("") { it.content },
            isStreaming = false,
        )
    }
    _messages.value = kept
    dropLiveStreamState(kept)
}

// ── Reply start shared by retry and rerun ───────────────────────────────

/**
 * Starts the agent loop after a rewind, with the history already rebuilt.
 * Sets [ChatViewModel.streamJob]; the job clears `_isStreaming` when it ends.
 */
internal suspend fun ChatViewModel.startRewoundReply(initial: LLMProvider) {
    val provider = withFreshOAuthToken(initial)
    val built = buildSystemPrompt(codeConversation = isCodeConversation())
    val systemPrompt = if ((provider as? AnthropicProvider)?.isOAuth == true) {
        val identity = ClaudeOAuthManager.ANTHROPIC_OAUTH_IDENTIFIER_PROMPT
        if (built?.startsWith(identity) == true) built else identity + "\n\n" + built.orEmpty()
    } else {
        built
    }
    // Lazy start: streamJob must name this job before the job can finish.
    val job = viewModelScope.launch(Dispatchers.IO, start = CoroutineStart.LAZY) {
        runRewoundReply(provider, systemPrompt)
    }
    streamJob = job
    job.start()
}

private suspend fun ChatViewModel.runRewoundReply(provider: LLMProvider, systemPrompt: String?) {
    val self = currentCoroutineContext()[Job]
    try {
        SessionConcurrencyManager.acquireSlot(activeSessionId)
        try {
            markRunActive { cancelStream() }
            val strategy = _selectedGroupId.value
                ?.let { groupId -> providerRepository.config.value.modelGroups.firstOrNull { it.id == groupId } }
                ?.fallbackStrategy
                ?: FallbackStrategy.default
            runAgentLoop(
                provider = provider,
                systemPrompt = systemPrompt,
                fallbackProviders = buildFallbackProviders(provider),
                fallbackStrategy = strategy,
            )
        } catch (_: CancellationException) {
            // Stopped by the user: nothing to report.
        } catch (e: Exception) {
            Log.e(TAG, "Rewound reply failed", e)
            setInlineError(e.message ?: context.getString(R.string.logs_config_revert_unknown_error))
            if (!runTrackingSkipped) SessionActivityTracker.markStreamError(activeSessionId)
        } finally {
            publishOverlayReplyExcerpt(activeSessionId)
            markRunInactive()
            SessionConcurrencyManager.releaseSlot(activeSessionId)
        }
    } catch (_: CancellationException) {
        // Cancelled while waiting for a concurrency slot.
    }
    if (streamJob === self) _isStreaming.value = false
}

/**
 * For an OAuth Anthropic provider, refreshes the active entry's token and,
 * when it changed, stores it and rebuilds the provider. Failures keep [provider].
 */
private suspend fun ChatViewModel.withFreshOAuthToken(provider: LLMProvider): LLMProvider {
    if ((provider as? AnthropicProvider)?.isOAuth != true) return provider
    return try {
        val entryId = _activeEntryId.value ?: return provider
        val entry = providerRepository.config.value.modelEntries.firstOrNull { it.id == entryId } ?: return provider
        val instance = providerRepository.instance(entry.providerInstanceId) ?: return provider
        val token = OAuthManager.forInstance(context, instance)?.validAccessToken() ?: return provider
        if (token == providerRepository.loadApiKey(instance.id)) return provider
        providerRepository.saveApiKey(instance.id, token)
        ProviderFactory.create(instance, token, currentModel ?: provider.model, context).also { currentProvider = it }
    } catch (e: CancellationException) {
        throw e
    } catch (e: Exception) {
        Log.w(TAG, "OAuth refresh before the rewound reply failed: ${e.message}")
        provider
    }
}

// ── Overlay ─────────────────────────────────────────────────────────────

/** Hands the newest assistant reply text to the floating activity overlay. */
internal fun ChatViewModel.publishOverlayReplyExcerpt(sessionId: String) {
    if (trackingSuppressed) return
    val reply = _messages.value.lastOrNull { it.role == "assistant" && it.content.isNotBlank() }?.content
    SessionActivityTracker.publishLastReply(sessionId, reply)
}
