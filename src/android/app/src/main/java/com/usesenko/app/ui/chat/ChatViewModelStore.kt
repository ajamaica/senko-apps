package com.usesenko.app.ui.chat

import android.util.Log
import androidx.compose.runtime.Composable
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.remember
import androidx.lifecycle.ViewModelProvider
import androidx.lifecycle.ViewModelStore
import androidx.lifecycle.ViewModelStoreOwner
import com.usesenko.app.ui.chat.core.SessionKeyTable
import com.usesenko.app.ui.chat.core.TransferClaim
import com.usesenko.app.webhooks.WebhookOrigin

/**
 * Process-wide home of the ChatViewModels, one ViewModelStore per session
 * (iOS `ViewModelCache`). A reply keeps streaming after the user leaves the
 * chat, and the sessions list shows its spinner, because the store — not the
 * navigation back-stack entry — owns the ViewModel.
 *
 * When a draft is saved on its first send, the store moves to the persisted
 * id and the draft id becomes an alias, so a screen still holding the draft
 * route keeps talking to the running ViewModel.
 *
 * Every read and write of the table, the foreground id and the stash holds
 * this object's monitor: config tools and deep links arrive off the main
 * thread. ViewModels are cleared outside it, because teardown can take long.
 */
object ChatViewModelStore {

    private const val TAG = "ChatViewModelStore"

    private class SessionOwner(override val viewModelStore: ViewModelStore) : ViewModelStoreOwner

    private val table = SessionKeyTable { ViewModelStore() }

    /**
     * Bumped on every alias change. Aliases live in a plain map that Compose
     * cannot observe; reading this counter from composition is what makes a
     * highlight that resolves through an alias recompute once a draft is
     * promoted mid-stream. Written under the monitor, after the table changed,
     * and possibly off the main thread.
     */
    private val aliasGeneration = mutableIntStateOf(0)

    /** The persisted id [sessionId] now stands for; unchanged if it has no alias. */
    @Synchronized
    fun resolvePersistedId(sessionId: String): String = table.canonical(sessionId)

    /** [resolvePersistedId] that recomposes its caller when aliases change. */
    @Composable
    fun rememberPersistedId(sessionId: String): String {
        val generation = aliasGeneration.intValue
        return remember(sessionId, generation) { resolvePersistedId(sessionId) }
    }

    /** Owner whose store holds [sessionId]'s ViewModel (created on first use). */
    @Synchronized
    fun ownerFor(sessionId: String): ViewModelStoreOwner {
        if (!table.contains(sessionId)) {
            Log.d(TAG, "allocate store for ${table.canonical(sessionId)} (total=${table.size + 1})")
        }
        return SessionOwner(table.obtain(sessionId))
    }

    private object ExistingOnly : ViewModelProvider.Factory

    /** The ViewModel [sessionId]'s store holds, or null: it never creates one. Any thread. */
    @Synchronized
    fun loaded(sessionId: String): ChatViewModel? {
        if (!table.contains(sessionId)) return null
        // A store with no ViewModel yet asks the factory, which can't make one.
        return runCatching { ViewModelProvider(table.obtain(sessionId), ExistingOnly)[ChatViewModel::class.java] }.getOrNull()
    }

    /**
     * The newest session of [ref]'s document, or null when it has none yet (an
     * editor then uses a draft id; the row is created on the first send with
     * its document_ref). Editors pass the id to [ownerFor], so the chat screen
     * and the editor share one ViewModel.
     */
    suspend fun documentSessionId(context: android.content.Context, ref: com.usesenko.app.ui.editor.host.DocumentRef): String? {
        val repo = (context.applicationContext as? com.usesenko.app.SenkoApp)?.chatRepositoryOrNull ?: return null
        return repo.newestSessionForDocument(ref.kind, ref.id)?.id
    }

    /**
     * Drop [sessionId]'s ViewModel (cancelling its scope via onCleared) and
     * every draft alias pointing at it. Called when a session is deleted.
     */
    fun release(sessionId: String) {
        val evicted = synchronized(this) {
            val key = table.canonical(sessionId)
            val store = table.evict(sessionId)
            aliasGeneration.intValue += 1
            store?.let { Triple(it, key, table.size) }
        } ?: return
        val (store, key, remaining) = evicted
        store.clear()
        Log.d(TAG, "release store for $key (remaining=$remaining)")
    }

    /**
     * The chat on screen right now, set by ChatScreen on enter and cleared on
     * dispose; `senko-config session.*` targets it. Null when no chat is in
     * the foreground. Read through aliases.
     */
    private var foregroundSessionId: String? = null

    val activeSessionId: String?
        @Synchronized get() = foregroundSessionId?.let(table::canonical)

    @Synchronized
    fun setActiveSession(sessionId: String?) {
        foregroundSessionId = sessionId
    }

    /**
     * A screen leaving: clear the active chat only if it is still [sessionId].
     * Two chats overlap during a navigation transition, and the old screen's
     * dispose can run after the new screen has taken over.
     */
    @Synchronized
    fun clearActiveSession(sessionId: String) {
        if (foregroundSessionId == sessionId) foregroundSessionId = null
    }

    /** Promote draft [fromSessionId] to persisted [toSessionId], keeping an alias. */
    @Synchronized
    fun rename(fromSessionId: String, toSessionId: String) {
        if (!table.promote(fromSessionId, toSessionId)) return
        aliasGeneration.intValue += 1
        Log.d(TAG, "rename $fromSessionId -> $toSessionId")
    }

    /**
     * Composer content handed from one chat to another by "Move to…" (iOS
     * `ViewModelCache.pendingTransfer`). Only [targetId] may take it, and only
     * within [TransferClaim.TTL_MS] of [stashedAtMs].
     */
    data class PendingTransfer(
        val inputText: String,
        val attachments: List<InputAttachment>,
        val targetId: String,
        val stashedAtMs: Long = System.currentTimeMillis(),
        /** Send [inputText] on arrival (when a model is ready and the app is unlocked) instead of filling the composer. */
        val sendOnArrival: Boolean = false,
        /** `ChatSessionEntity.source` to stamp on the chat this transfer starts. */
        val source: String? = null,
        /** Another app wrote [inputText] (a `senko://action/prompt` link or an NFC tag), not this app. */
        val fromOutside: Boolean = false,
        /** A note sent with the text but not shown, already in its system-reminder tag (`TurnSourceNote`). */
        val sourceNote: String? = null,
        /** The webhook event, and its task, to record against the chat this transfer starts. */
        val webhookEventId: String? = null,
        val webhookTaskId: String? = null,
    ) {
        companion object {
            /** A "Move to…" draft: whatever rides unseen with its text goes along. */
            fun moved(text: String, attachments: List<InputAttachment>, targetId: String, note: String?, webhook: WebhookOrigin?) =
                PendingTransfer(
                    inputText = text,
                    attachments = attachments,
                    targetId = targetId,
                    sourceNote = note,
                    webhookEventId = webhook?.eventId,
                    webhookTaskId = webhook?.taskId,
                )
        }
    }

    /** Single slot, read by name in UI tests. */
    @Volatile
    private var pendingTransfer: PendingTransfer? = null

    /** A newer stash replaces an unclaimed one. */
    @Synchronized
    fun stashPendingTransfer(transfer: PendingTransfer) {
        pendingTransfer = transfer
        Log.d(TAG, "stashPendingTransfer: target=${transfer.targetId}")
    }

    /**
     * Take the stash if it is fresh and addressed to [sessionId]. A stale
     * stash is discarded by whichever session reads it; one meant for another
     * session is left in place.
     */
    @Synchronized
    fun consumePendingTransfer(sessionId: String): PendingTransfer? {
        val stash = pendingTransfer ?: return null
        val verdict = TransferClaim.verdict(
            nowMs = System.currentTimeMillis(),
            stashedAtMs = stash.stashedAtMs,
            targetId = stash.targetId,
            readerId = sessionId,
            canonical = table::canonical,
        )
        if (verdict != TransferClaim.Verdict.NOT_MINE) pendingTransfer = null
        Log.d(TAG, "consumePendingTransfer: $verdict session=$sessionId target=${stash.targetId}")
        return stash.takeIf { verdict == TransferClaim.Verdict.CLAIM }
    }
}
