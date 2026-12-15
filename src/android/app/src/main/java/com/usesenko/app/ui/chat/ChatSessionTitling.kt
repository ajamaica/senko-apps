package com.usesenko.app.ui.chat

import android.util.Log
import androidx.lifecycle.viewModelScope
import com.usesenko.app.auth.OAuthManager
import com.usesenko.app.data.model.LLMMessage
import com.usesenko.app.data.model.ProviderCredential
import com.usesenko.app.data.model.ThinkingLevel
import com.usesenko.app.logging.AppLogger
import com.usesenko.app.provider.LLMProvider
import com.usesenko.app.provider.ProviderFactory
import com.usesenko.app.provider.local.LocalModelProvider
import com.usesenko.app.ui.chat.ChatViewModel.Companion.TAG
import com.usesenko.app.ui.chat.engine.actions.TitleRequest
import com.usesenko.app.ui.settings.autoGroupingEnabled
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.NonCancellable
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.withContext

// Names a new chat from its first exchange, optionally files it into an
// existing group, and falls back to the first user message.

private const val TITLE_TOKENS = 100
private const val TITLE_LOG_CATEGORY = "TitleGen"
private const val TITLE_TOKENS_REASONING = 2048

/**
 * Asks a small model for a title while the chat is still untitled. Called
 * from the agent loop; at most [ChatViewModel.TITLE_MAX_ATTEMPTS] requests
 * per chat, the last one falling back to the first user message.
 */
internal fun ChatViewModel.generateSessionTitleIfNeeded() {
    if (titleGenerationInFlight || titleGenerationAttempts >= TITLE_MAX_ATTEMPTS) return
    val current = _sessionTitle.value
    if (current.isNotEmpty() && current != TitleRequest.UNTITLED) return

    // Not guarded: a setup error here reaches the agent loop (T25).
    val provider = titleProvider()
    if (provider == null || provider is LocalModelProvider) {
        viewModelScope.launch(Dispatchers.IO) { applyFallbackTitle() }
        return
    }

    titleGenerationInFlight = true
    titleGenerationAttempts += 1
    val transcript = TitleRequest.transcript(_messages.value)
    if (transcript == null) {
        titleGenerationInFlight = false
        return
    }
    val attempt = titleGenerationAttempts
    val isLastAttempt = attempt >= TITLE_MAX_ATTEMPTS
    val limits = TitleRequest.GroupLimits(GROUP_CONTEXT_MAX, GROUP_NAME_MAX, GROUP_DESC_MAX)

    viewModelScope.launch(Dispatchers.IO) {
        try {
            val titled = try {
                requestAndApplyTitle(provider, transcript, limits, attempt)
            } catch (e: CancellationException) {
                // Thrown while this job is still active (a dropped connection, say):
                // an ordinary failure (T16). Only a cancelled job goes to the outer catch.
                if (!isActive) throw e
                Log.w(TAG, "Title request cancelled by the provider (attempt $attempt): ${e.message}")
                false
            } catch (e: Exception) {
                Log.w(TAG, "Title generation failed (attempt $attempt): ${e.message}")
                false
            }
            if (!titled && isLastAttempt) applyFallbackTitle()
        } catch (e: CancellationException) {
            if (isActive) {
                Log.w(TAG, "Title fallback cancelled by a step (attempt $attempt): ${e.message}")
            } else {
                // The title job itself was cancelled (T24): fall back at once.
                titleGenerationInFlight = false
                withContext(NonCancellable) { applyFallbackTitle() }
                throw e
            }
        } finally {
            titleGenerationInFlight = false
        }
    }
}

/**
 * Offers the groups, asks [provider] for a title and stores a usable one.
 * Returns false when the reply had no usable title. Throws on any failure.
 */
private suspend fun ChatViewModel.requestAndApplyTitle(
    provider: LLMProvider,
    transcript: String,
    limits: TitleRequest.GroupLimits,
    attempt: Int,
): Boolean {
    val groups = if (autoGroupingEnabled(context)) {
        TitleRequest.offeredGroups(chatRepository.listFolders(), limits)
    } else {
        emptyList()
    }
    val reply = provider.sendMessage(
        messages = listOf(LLMMessage(role = LLMMessage.Role.USER, content = TitleRequest.prompt(transcript, groups))),
        systemPrompt = TITLE_GEN_SYSTEM_PROMPT,
        maxTokens = if (provider.model.supportsReasoning == true) TITLE_TOKENS_REASONING else TITLE_TOKENS,
        temperature = null,
        thinkingLevel = ThinkingLevel.OFF,
    )
    val result = TitleRequest.parseReply(reply.text)
    if (result == null) {
        // Never the reply text itself: it can hold the user's conversation.
        AppLogger.warning(
            TITLE_LOG_CATEGORY,
            "No usable title in the reply: attempt=$attempt/$TITLE_MAX_ATTEMPTS " +
                "stopReason=${reply.stopReason} textLen=${reply.text.length}",
        )
        return false
    }
    applyGeneratedTitle(activeSessionId, result)
    return true
}

/** Stores [result]'s title and category, shows them, then files the chat into the named group. */
private suspend fun ChatViewModel.applyGeneratedTitle(sid: String, result: ChatViewModel.TitleGenResult) {
    chatRepository.updateSessionTitleAndCategory(sid, result.title, result.category)
    withContext(Dispatchers.Main) {
        _sessionTitle.value = result.title
        _sessionCategory.value = result.category
    }
    val answer = result.folder?.trim().orEmpty()
    if (answer.isEmpty()) return
    val folder = chatRepository.findFolderByName(answer)
        ?: chatRepository.listFolders()
            .filter { ChatViewModel.promptSafe(it.name, GROUP_NAME_MAX).equals(answer, ignoreCase = true) }
            .singleOrNull()
        ?: return
    chatRepository.setFolderIfUnfiled(folder.id, sid)
}

/**
 * Titles the chat after its first user message as it is now, unless the
 * store already has a real title. Errors are logged, never thrown.
 */
private suspend fun ChatViewModel.applyFallbackTitle() {
    try {
        val sid = activeSessionId
        val stored = chatRepository.getSession(sid)?.title?.trim().orEmpty()
        if (stored.isNotEmpty() && stored != TitleRequest.UNTITLED) return
        val firstUserText = _messages.value.firstOrNull { it.role == "user" }?.content ?: return
        val title = TitleRequest.fallbackTitle(firstUserText)
        if (title.isEmpty()) return
        chatRepository.updateSessionTitle(sid, title)
        withContext(Dispatchers.Main) { _sessionTitle.value = title }
    } catch (e: CancellationException) {
        throw e
    } catch (e: Exception) {
        Log.w(TAG, "Fallback title failed: ${e.message}")
    }
}

/** The title sub-model when one is configured and usable, else the chat's provider. */
private fun ChatViewModel.titleProvider(): LLMProvider? = titleSubModelProvider() ?: currentProvider

/** Missing pieces give null; exceptions from the lookups or the factory propagate (T25). */
private fun ChatViewModel.titleSubModelProvider(): LLMProvider? {
    val entry = providerRepository.resolveTitleSubEntry() ?: return null
    val instance = providerRepository.instance(entry.providerInstanceId) ?: return null
    var key = providerRepository.usableApiKey(instance) ?: return null
    if (instance.credentialType == ProviderCredential.oauth) {
        try {
            val fresh = runBlocking { OAuthManager.forInstance(context, instance)?.validAccessToken() }
            if (fresh != null && fresh != key) {
                providerRepository.saveApiKey(instance.id, fresh)
                key = fresh
            }
        } catch (e: Exception) {
            Log.w(TAG, "Title sub-model token refresh failed, using the stored key: ${e.message}")
        }
    }
    return ProviderFactory.create(instance, key, entry.model, context)
}
