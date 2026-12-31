package com.usesenko.app.ui.chat

import android.util.Log
import androidx.lifecycle.viewModelScope
import com.usesenko.app.R
import com.usesenko.app.agent.PromptTags
import com.usesenko.app.browser.CheckoutHold
import com.usesenko.app.data.model.AgentContentPart
import com.usesenko.app.data.model.FallbackStrategy
import com.usesenko.app.data.model.LLMMessage
import com.usesenko.app.provider.LLMProvider
import com.usesenko.app.ui.chat.ChatViewModel.Companion.TAG
import com.usesenko.app.ui.chat.engine.send.UserTurnParts
import com.usesenko.app.webhooks.WebhookPrompt
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.getAndUpdate
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import kotlin.random.Random

// Prompts typed while a run streams. Each waits as a queued bubble and is
// sent after the next tool result (a new turn behind a bridge entry) or when
// the run ends (the whole queue as one turn). Until then it can be withdrawn.

/** Queues [text] and the composer's attachments while a run streams, with the checkout hold it ends when it is sent. */
fun ChatViewModel.enqueuePrompt(text: String, checkoutTap: CheckoutHold.Tap? = null) {
    if (!_isStreaming.value) return
    val trimmed = text.trim()
    val attachments = _attachments.value
    if (trimmed.isEmpty() && attachments.isEmpty()) return
    val id = "queued_${System.currentTimeMillis()}_${Random.nextInt(0, 1_000_000)}"
    // The note belongs to the text in the composer, so it queues with it.
    val note = pendingTurnSourceNote
    pendingTurnSourceNote = null
    recordWebhookTurn(note, activeSessionId)
    _promptQueue.update { it + QueuedPrompt(id, trimmed, attachments, note, checkoutTap) }
    val (images, others) = attachments.partition { it.isImage }
    _messages.update {
        it + ChatMessage(
            id = "queued_msg_$id",
            role = "user",
            content = trimmed,
            imageUris = images.map { a -> a.uri },
            attachmentNames = attachments.map { a -> a.fileName },
            attachmentUris = others.map { a -> a.uri },
            isQueued = true,
            queuedPromptId = id,
        )
    }
    clearAttachments()
}

/** Takes a queued prompt back: its bubble [messageId] and the prompt go. */
fun ChatViewModel.withdrawQueuedMessage(messageId: String) {
    val message = _messages.value.firstOrNull { it.id == messageId } ?: return
    val promptId = message.queuedPromptId
    if (!message.isQueued || promptId == null) return
    _promptQueue.update { queue -> queue.filterNot { it.id == promptId } }
    _messages.update { list -> list.filterNot { it.id == messageId } }
}

/** A batch of queued prompts as one turn: the joined text, the prepared files and the model-facing parts. */
private class QueuedTurn(
    val joined: String,
    /** [joined] without the hidden notes, for the bubble. */
    val shown: String,
    val prepared: ChatViewModel.PreparedAttachments,
    val parts: List<AgentContentPart>,
    /** The checkout holds the person's messages in it end. */
    val checkoutTaps: List<CheckoutHold.Tap>,
)

/** Prepares [batch]'s attachments and parts in session [sid]. */
private fun ChatViewModel.queuedTurn(batch: List<QueuedPrompt>, sid: String): QueuedTurn {
    val prepared = prepareUserAttachments(batch.flatMap { it.attachments }, sid)
    val safe = batch.map { PromptTags.neutralizeUserText(it.text) }
    val texts = batch.zip(safe) { prompt, text ->
        val note = WebhookPrompt.noteFor(prompt.sourceNote, prompt.text, prompt.attachments.map { it.fileName })
        TurnSourceNote.model(note, text)
    }
    val parts = UserTurnParts.build(
        texts,
        prepared.imageParts,
        prepared.imageUploadPaths,
        prepared.attachedFilesXml,
        ::visionPlaceholderFor,
    )
    return QueuedTurn(UserTurnParts.joinQueued(texts), UserTurnParts.joinQueued(safe), prepared, parts, batch.mapNotNull { it.checkoutTap })
}

/**
 * Stores [turn]'s user row and adds its history entry (with the row id when
 * [linkRow]). A paste in the joined text replaces the leading text parts.
 * The checkout holds it answers end here.
 * Returns the stored row's id.
 */
private suspend fun ChatViewModel.storeQueuedTurn(turn: QueuedTurn, sid: String, linkRow: Boolean): String {
    val pasted = buildPastedParts(turn.joined, sid)
    if (pasted != null) _pastedTexts.update { buffer -> buffer.filterNot { it.id in pasted.consumedIds } }
    val row = chatRepository.appendMessage(
        sid,
        "user",
        buildUserPartsJson(turn.joined, turn.prepared.mediaRefPartsJson, turn.prepared.attachedFilesXml, bodyPartsJson = pasted?.partsJson),
    )
    agentHistory += LLMMessage(
        role = LLMMessage.Role.USER,
        content = pasted?.modelText ?: turn.joined,
        imageParts = turn.prepared.imageParts,
        contentParts = pasted?.let { UserTurnParts.withPastedBody(turn.parts, it.modelText) } ?: turn.parts,
        dbMessageId = if (linkRow) row.id else null,
    )
    turn.checkoutTaps.forEach { it.end() }
    return row.id
}

/** History-only assistant entry between a tool result and an injected prompt; never stored. */
private fun bridgeEntry(): LLMMessage {
    val bridge = LLMMessage(
        role = LLMMessage.Role.ASSISTANT,
        content = "(Interrupted mid-task by a new user message. Decide based on the new message and overall context whether the prior task should continue — do not forget or abandon it unless the user explicitly says to stop, or the new message makes clear it is no longer needed.)",
    )
    return bridge.copy(contentParts = listOf(AgentContentPart.Text(bridge.content)))
}

/**
 * Called by the agent loop after a tool round: sends the whole queue as a
 * new turn. The finished reply is sealed, the prompts' bubbles become one
 * stored user bubble, and a new reply bubble starts. Null when there was
 * nothing to send.
 */
internal suspend fun ChatViewModel.injectQueuedPromptsAsNewTurn(
    finishedAssistantId: String,
    finishedAccumulatedText: String,
    finishedAllToolBlocks: List<AssistantBlock>,
): ChatViewModel.InjectedTurn? {
    val batch = _promptQueue.getAndUpdate { emptyList() }
    if (batch.isEmpty()) return null
    val batchIds = batch.mapTo(HashSet()) { it.id }
    val listWithoutPlaceholders = _messages.value.filterNot { it.isQueued && it.queuedPromptId in batchIds }

    val sid = ensureSession()
    val turn = queuedTurn(batch, sid)
    if (turn.parts.isEmpty()) {
        Log.w(TAG, "queued prompts produced nothing to send; dropped ${batch.size}")
        return null
    }
    agentHistory += bridgeEntry()
    val rowId = storeQueuedTurn(turn, sid, linkRow = true)

    return withContext(Dispatchers.Main) {
        _messages.value = listWithoutPlaceholders
        updateAssistantMessage(
            finishedAssistantId, finishedAccumulatedText, false, finishedAllToolBlocks,
            isAwaitingModelResponse = false,
        )
        val replyId = "assistant_${System.currentTimeMillis()}"
        _messages.update {
            it + ChatMessage(
                id = rowId,
                role = "user",
                content = turn.shown,
                imageUris = turn.prepared.imageUris,
                attachmentNames = turn.prepared.attachmentNames,
                attachmentUris = turn.prepared.nonImageUris,
            ) + ChatMessage(
                id = replyId,
                role = "assistant",
                content = "",
                isStreaming = true,
                isAwaitingModelResponse = true,
                thinkingLevel = _thinkingLevel.value,
            )
        }
        ChatViewModel.InjectedTurn(replyId)
    }
}

/**
 * After a run's normal end: sends the queue as one turn per pass until it
 * is empty. Prompts queued during a pass go in the next one.
 */
internal suspend fun ChatViewModel.drainQueuedPrompts(
    provider: LLMProvider,
    systemPrompt: String?,
    fallbackProviders: List<ChatViewModel.FallbackCandidate>,
    fallbackStrategy: FallbackStrategy,
) {
    while (_promptQueue.value.isNotEmpty()) {
        currentCoroutineContext().ensureActive()
        val batch = _promptQueue.getAndUpdate { emptyList() }
        val batchIds = batch.mapTo(HashSet()) { it.id }
        _messages.update { list ->
            list.map { if (it.queuedPromptId in batchIds) it.copy(isQueued = false, queuedPromptId = null) else it }
        }
        val sid = ensureSession()
        storeQueuedTurn(queuedTurn(batch, sid), sid, linkRow = false)
        try {
            runAgentLoop(provider, systemPrompt, fallbackProviders, fallbackStrategy)
        } catch (e: CancellationException) {
            throw e
        } catch (e: Exception) {
            Log.e(TAG, "queued turn failed", e)
            setInlineError(e.message ?: context.getString(R.string.logs_config_revert_unknown_error))
            return
        }
    }
}

/**
 * [resumeQueueAfterCancel] when something is queued and nothing runs, compacts or waits on the compact question. Code
 * calls it when its chat attaches again after a trip to the background (the detach stopped the run as a Stop, which
 * leaves the queue): a hand-off answered `queued` and the person's own queued prompts send. iOS twin: resumeQueueIfIdle.
 */
fun ChatViewModel.resumeQueueIfIdle() {
    if (_promptQueue.value.isEmpty() || _isStreaming.value || _isCompacting.value || _showCompactBeforeSendPrompt.value) return
    resumeQueueAfterCancel()
}

/**
 * Sends what is still queued once a stop or compaction has settled: after a
 * short wait, and only when nothing else runs then.
 */
internal fun ChatViewModel.resumeQueueAfterCancel() {
    viewModelScope.launch {
        delay(200)
        if (_promptQueue.value.isEmpty() || _isStreaming.value || _isCompacting.value) return@launch
        val provider = turnProvider()
        if (provider == null) {
            Log.w(TAG, "queue restart: no provider; dropping ${_promptQueue.value.size} queued prompt(s)")
            _promptQueue.value = emptyList()
            _messages.update { list -> list.filterNot { it.isQueued } }
            return@launch
        }
        val ready = refreshedOAuthProvider(provider)
        val prompt = systemPromptFor(ready)
        _isStreaming.value = true
        _canResume.value = false
        _error.value = null
        startRunJob(this, ready, prompt, { activeSessionId }, resumeRun = false, runLoop = false, reportStreamError = false)
    }
}
