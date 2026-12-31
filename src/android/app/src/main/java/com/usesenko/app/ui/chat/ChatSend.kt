package com.usesenko.app.ui.chat

import android.util.Log
import androidx.lifecycle.viewModelScope
import com.usesenko.app.R
import com.usesenko.app.agent.PromptTags
import com.usesenko.app.auth.ClaudeOAuthManager
import com.usesenko.app.auth.OAuthManager
import com.usesenko.app.browser.CheckoutHold
import com.usesenko.app.data.model.FallbackStrategy
import com.usesenko.app.data.model.LLMMessage
import com.usesenko.app.provider.LLMProvider
import com.usesenko.app.provider.ProviderFactory
import com.usesenko.app.provider.anthropic.AnthropicProvider
import com.usesenko.app.service.SessionActivityTracker
import com.usesenko.app.service.SessionConcurrencyManager
import com.usesenko.app.ui.chat.ChatViewModel.Companion.TAG
import com.usesenko.app.ui.chat.ChatViewModel.PreSendContextAction
import com.usesenko.app.ui.chat.blocks.RichBlockNotes
import com.usesenko.app.ui.chat.engine.send.UserTurnParts
import com.usesenko.app.webhooks.WebhookPrompt
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.CoroutineStart
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.launch

// Send: from the composer (or a parked turn) to one stored user row, one
// bubble and one history entry, then the agent run on an IO job. The run job
// here is also the one Retry, Resume and the queue restart start.

/** Sends [text] from the composer; card-action notes ride on an idle send. */
fun ChatViewModel.sendMessage(text: String) = sendComposed(text, checkoutTap = null)

/**
 * The person's own message: from a composer, the voice workspace or a card's button. It carries the checkout hold of the
 * browser this chat uses, if one is set, and ends it where it enters the conversation ([storeUserTurn], or
 * [storeQueuedTurn] after waiting in the queue): a message refused, cancelled or withdrawn before that leaves the hold,
 * and so do automations, waits, hand-offs and retries, which don't come through here.
 */
fun ChatViewModel.sendPersonMessage(text: String) =
    sendComposed(text, browserHold?.tap)

/** The checkout hold of the browser this chat uses; null when it has none yet (asking doesn't create it). */
internal val ChatViewModel.browserHold: CheckoutHold? get() = (borrowedBrowserTabPool ?: _browserTabPoolRef)?.checkoutHold

/**
 * What the hands-free voice conversation heard, handed to [send]. Dropped while the chat's browser covers the composer
 * ([browserCovers]): nobody sees it listening there, and a word overheard would end the checkout hold.
 */
internal fun ChatViewModel.sendSpoken(spoken: String, browserCovers: Boolean, send: (String) -> Unit) {
    if (browserCovers || _isStreaming.value || spoken.isBlank()) return
    send(spoken)
}

private fun ChatViewModel.sendComposed(text: String, checkoutTap: CheckoutHold.Tap?) {
    var outgoing = text
    if (!_isStreaming.value && text.isNotBlank() && pendingCardActionNotes.isNotEmpty()) {
        outgoing = RichBlockNotes.prefixed(text, pendingCardActionNotes.toList())
        pendingCardActionNotes.clear()
    }
    sendMessage(outgoing, skipContextCheck = false, checkoutTap = checkoutTap)
}

/**
 * The send funnel. [turn] is a turn captured earlier (the compact-before-send
 * paths); without one the live composer is taken, with [checkoutTap]. Everything
 * up to claiming the run happens before this returns; the store and the model come after.
 */
internal fun ChatViewModel.sendMessage(
    text: String,
    skipContextCheck: Boolean,
    turn: ChatTurnSnapshot<InputAttachment>? = null,
    checkoutTap: CheckoutHold.Tap? = null,
) {
    sendParkedForContext = false
    if (_isStreaming.value) {
        if (turn == null) {
            enqueuePrompt(text, checkoutTap)
            return
        }
        sendParkedForContext = true
        viewModelScope.launch {
            _isStreaming.first { !it }
            sendMessage(text, skipContextCheck, turn)
        }
        return
    }

    val trimmed = text.trim()
    val attachments = turn?.composer?.attachments ?: _attachments.value
    if (trimmed.isEmpty() && attachments.isEmpty()) return
    if (_isCompacting.value) {
        appendSystemInfo(context.getString(R.string.chat_compact_wait_before_send), iconKind = "compact")
        return
    }
    if (!skipContextCheck) {
        when (checkContextBeforeSend()) {
            PreSendContextAction.ASK_USER -> {
                parkForContext(text, checkoutTap)
                _showCompactBeforeSendPrompt.value = true
                return
            }
            PreSendContextAction.COMPACT_THEN_SEND -> {
                parkForContext(text, checkoutTap)
                compactAndSendPending()
                return
            }
            PreSendContextAction.PROCEED -> Unit
        }
    }

    _canResume.value = false
    if (_hasInjectedShareContent.value) _hasInjectedShareContent.value = false
    val provider = turnProvider() ?: run {
        _error.value = context.getString(R.string.chat_error_no_provider)
        return
    }
    val taken = consumeChatTurn(text, turnComposerPort(), turn, checkoutTap)
    _error.value = null
    _isStreaming.value = true
    if (_streamingById.value.isNotEmpty()) {
        Log.w(TAG, "send: ${_streamingById.value.size} stream delta(s) left over from an earlier run; writing them now")
        flushAllStreamingDeltas()
    }

    viewModelScope.launch {
        var runStarted = false
        try {
            val sid = storeUserTurn(trimmed, taken, freshSend = turn == null)
            val ready = refreshedOAuthProvider(provider)
            startRunJob(this, ready, systemPromptFor(ready), { sid }, resumeRun = false, runLoop = true, reportStreamError = true)
            runStarted = true
        } finally {
            // A failure before the job is left to the scope's handler (known bug 1).
            if (!runStarted) _isStreaming.value = false
        }
    }
}

/** Parks the composer's turn for the context decision and empties the composer. */
private fun ChatViewModel.parkForContext(text: String, checkoutTap: CheckoutHold.Tap?) {
    pendingSendTurn = parkChatTurn(text, turnComposerPort(), checkoutTap)
    sendParkedForContext = true
    _inputText.value = ""
}

/**
 * Stores the user turn of a send and shows it: the row, then its bubble, then
 * its history entry. The checkout hold it answers ends here. Returns the
 * session id the run uses.
 */
private suspend fun ChatViewModel.storeUserTurn(
    trimmed: String,
    turn: ChatTurnSnapshot<InputAttachment>,
    freshSend: Boolean,
): String {
    val sid = ensureSession()
    turn.composer.editingId?.let { truncateBeforeEdit(it) }
    val prepared = prepareUserAttachments(turn.composer.attachments, sid)
    val safe = PromptTags.neutralizeUserText(trimmed)
    val pasted = buildPastedParts(safe, sid, turn.composer.pastedTexts)
    if (pasted != null && freshSend) {
        _pastedTexts.update { buffer -> buffer.filterNot { it.id in pasted.consumedIds } }
    }
    val note = WebhookPrompt.noteFor(turn.sourceNote, trimmed, turn.composer.attachments.map { it.fileName })

    val body = pasted?.let { paste ->
        val noteParts = if (note.isNullOrEmpty()) emptyList() else listOf("{\"type\":\"text\",\"value\":" + escapeJson(note) + "}")
        noteParts + paste.partsJson
    }
    val row = chatRepository.appendMessage(
        sid,
        "user",
        buildUserPartsJson(
            TurnSourceNote.persisted(note, safe),
            prepared.mediaRefPartsJson,
            prepared.attachedFilesXml,
            bodyPartsJson = body,
        ),
    )
    // The turn's own note, not the derived one: only the draft made from the event records it.
    recordWebhookTurn(turn.sourceNote, sid)

    val shown = if (pasted == null) trimmed else {
        UserTurnParts.withoutPasteMarkers(trimmed, pasted.consumedIds, PastedText::placeholderFor)
    }
    _messages.update {
        it + ChatMessage(
            id = row.id,
            role = "user",
            content = shown,
            imageUris = prepared.imageUris,
            attachmentNames = prepared.attachmentNames + pasted?.uiNames.orEmpty(),
            attachmentUris = prepared.nonImageUris + pasted?.uiUris.orEmpty(),
        )
    }

    val modelBody = TurnSourceNote.model(note, pasted?.modelText ?: safe)
    agentHistory += LLMMessage(
        role = LLMMessage.Role.USER,
        content = modelBody,
        imageParts = prepared.imageParts,
        contentParts = UserTurnParts.build(
            listOf(modelBody),
            prepared.imageParts,
            prepared.imageUploadPaths,
            prepared.attachedFilesXml,
            ::visionPlaceholderFor,
        ),
        dbMessageId = row.id,
    )
    turn.checkoutTap?.end()
    return sid
}

// ── The run job ─────────────────────────────────────────────────────────

/**
 * Starts the agent run as an IO child job of the calling coroutine and
 * records it in [ChatViewModel.streamJob]. [sessionId] is read at each use.
 * [runLoop] false runs only the queue drain (the queue restart).
 * [reportStreamError] marks a failed run in the activity tracker.
 */
internal fun ChatViewModel.startRunJob(
    caller: CoroutineScope,
    provider: LLMProvider,
    systemPrompt: String?,
    sessionId: () -> String,
    resumeRun: Boolean,
    runLoop: Boolean,
    reportStreamError: Boolean,
) {
    // Started lazily, so streamJob names this job before it can end.
    val job = caller.launch(Dispatchers.IO, start = CoroutineStart.LAZY) {
        runJobBody(provider, systemPrompt, sessionId, resumeRun, runLoop, reportStreamError)
    }
    streamJob = job
    job.start()
}

private suspend fun ChatViewModel.runJobBody(
    provider: LLMProvider,
    systemPrompt: String?,
    sid: () -> String,
    resumeRun: Boolean,
    runLoop: Boolean,
    reportStreamError: Boolean,
) {
    val self = currentCoroutineContext()[Job]
    try {
        SessionConcurrencyManager.acquireSlot(sid())
        markRunActive { cancelStream() }
        val strategy = _selectedGroupId.value
            ?.let { id -> providerRepository.config.value.modelGroups.firstOrNull { it.id == id } }
            ?.fallbackStrategy
            ?: FallbackStrategy.default
        val fallbacks = buildFallbackProviders(provider)
        try {
            if (runLoop) runAgentLoop(provider, systemPrompt, fallbacks, strategy, resumeRun = resumeRun)
            drainQueuedPrompts(provider, systemPrompt, fallbacks, strategy)
        } catch (e: CancellationException) {
            Log.d(TAG, "run stopped: ${e.message}")
        } catch (e: Exception) {
            Log.e(TAG, "run failed", e)
            setInlineError(e.message ?: context.getString(R.string.logs_config_revert_unknown_error))
            if (reportStreamError && !runTrackingSkipped) SessionActivityTracker.markStreamError(sid())
        } finally {
            publishOverlayReplyExcerpt(sid())
            markRunInactive()
            SessionConcurrencyManager.releaseSlot(sid())
        }
    } catch (e: CancellationException) {
        Log.d(TAG, "run stopped while waiting for its session slot")
    }
    if (streamJob === self) _isStreaming.value = false
}

// ── Provider and prompt ─────────────────────────────────────────────────

/**
 * For an Anthropic OAuth provider: the provider with a fresh access token
 * when the stored one changed (also saved and made current). Anything else,
 * or any failure, gives [provider] back.
 */
internal suspend fun ChatViewModel.refreshedOAuthProvider(provider: LLMProvider): LLMProvider {
    if ((provider as? AnthropicProvider)?.isOAuth != true) return provider
    try {
        val entry = _activeEntryId.value
            ?.let { id -> providerRepository.config.value.modelEntries.firstOrNull { it.id == id } }
            ?: return provider
        val instance = providerRepository.instance(entry.providerInstanceId) ?: return provider
        val token = OAuthManager.forInstance(context, instance)?.validAccessToken() ?: return provider
        if (token == providerRepository.loadApiKey(instance.id)) return provider
        providerRepository.saveApiKey(instance.id, token)
        val rebuilt = ProviderFactory.create(instance, token, currentModel ?: provider.model, context)
        currentProvider = rebuilt
        return rebuilt
    } catch (e: Exception) {
        Log.w(TAG, "OAuth token refresh failed: ${e.message}")
        return provider
    }
}

/**
 * The built system prompt, with the identity line an Anthropic OAuth provider needs. Whether the chat is a Code
 * conversation is asked of the store first (a store error counts as Code), so its prompt carries no saved context.
 */
internal suspend fun ChatViewModel.systemPromptFor(provider: LLMProvider): String? {
    val built = buildSystemPrompt(codeConversation = isCodeConversation())
    if ((provider as? AnthropicProvider)?.isOAuth != true) return built
    return UserTurnParts.withIdentity(ClaudeOAuthManager.ANTHROPIC_OAUTH_IDENTIFIER_PROMPT, built)
}

/** Clears the stored error of the session's last assistant row, off Main. */
internal fun ChatViewModel.clearStoredLastAssistantError() {
    val sid = activeSessionId
    if (sid.isEmpty()) return
    viewModelScope.launch(Dispatchers.IO) {
        try {
            chatRepository.updateLastAssistantError(sid, null)
        } catch (e: Exception) {
            Log.w(TAG, "clearing the stored error failed: ${e.message}")
        }
    }
}
