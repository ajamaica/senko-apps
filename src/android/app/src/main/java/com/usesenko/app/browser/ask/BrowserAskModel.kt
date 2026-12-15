package com.usesenko.app.browser.ask

import androidx.annotation.MainThread
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.lifecycle.Lifecycle
import com.usesenko.app.browser.BrowserTabPool
import com.usesenko.app.ui.chat.ChatViewModel
import com.usesenko.app.ui.chat.EditorAttachMode
import com.usesenko.app.ui.editor.panel.EditorChatSession
import com.usesenko.app.logging.AppLogger
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Job
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.launch

/**
 * Ask Senko's panel in the Browser (spec 2026-11-25 §4.2, §4.5, §4.6): owns the [BrowserEditorHost] and the panel's
 * [EditorChatSession] while the panel is open. iOS twin: SenkoBrowser/Ask/BrowserAskModel.swift.
 *
 * - [Target.Home]: the Home browser. The panel holds the Browser chat ([BrowserEditorHost.DOCUMENT_REF]) embedded, and
 *   that chat borrows the Home pool once it is attached and before the panel shows it (C7: the borrow isn't observable,
 *   so the chat's views read the borrowed pool from their first frame). Closing gives the pool back (and the tabs its run
 *   held, C2) and stops a running turn, like every editor's panel.
 * - [Target.Chat]: a browser opened from a chat. The host attaches tools-only to that chat (C8): the session never
 *   resolves a document chat or makes a Browser draft, the chat stays a normal chat, its pool is already the visible one,
 *   and closing the panel leaves its run going (Review Focus #1).
 *
 * Every path that drops the host releases it first ([close], the session closing on ✕ or the app going to the
 * background). Main thread.
 */
@MainThread
class BrowserAskModel(
    /** The pool the browser shows: lent to the Browser chat for [Target.Home]. */
    val pool: BrowserTabPool,
    val target: Target,
    /** Main-thread scope that outlives the panel (the browser's): it watches the session's closes. */
    private val scope: CoroutineScope,
    /** A new host on the browser's tabs ([BrowserEditorHost] over [pool] in the app). */
    private val makeHost: () -> BrowserEditorHost,
    /** The Browser chat for [Target.Home] (the chat screen's store and key); unused for [Target.Chat]. */
    private val loadVM: suspend (EditorChatSession) -> ChatViewModel,
    /**
     * The app's process lifecycle (`ProcessLifecycleOwner`): the app going to the background closes the session while the
     * panel is open, shown or minimized (iOS: EditorChatSession's own didEnterBackground). The panel binds it only while it
     * shows, so a minimized run would go on in the background without this. null in tests that don't need it.
     */
    private val processLifecycle: Lifecycle? = null,
) {
    private companion object {
        const val TAG = "BrowserAsk"
    }

    /** Whose chat the panel talks to. */
    sealed interface Target {
        /** The Home browser's Browser chat. */
        data object Home : Target

        /** The chat that opened this browser (tools only). */
        data class Chat(val vm: ChatViewModel) : Target
    }

    /** Set while the panel shows (from [open] until a close). */
    var host by mutableStateOf<BrowserEditorHost?>(null)
        private set
    var session by mutableStateOf<EditorChatSession?>(null)
        private set
    /** The chat is attached (and, for Home, the pool lent): the browser shows the panel. */
    var isOpen by mutableStateOf(false)
        private set
    /**
     * Minimized (the panel's Minimize, or Back): the panel is hidden, the session stays attached and a run goes on. The
     * Ask button brings it back ([open]); a close still ends it.
     */
    var isMinimized by mutableStateOf(false)
        private set

    /** The panel shows: open and not minimized. */
    val isShowing: Boolean get() = isOpen && !isMinimized

    /** The Browser chat borrowing the Home pool, until the close gives it back. */
    private var borrower: ChatViewModel? = null
    /** Text for the composer once the chat is attached (the address bar's "Ask Senko" row). */
    private var pendingDraft: String? = null
    private var watch: Job? = null
    private var unbindBackground: (() -> Unit)? = null

    /** Shows the panel and attaches its chat. [draft] goes in the composer once attached. While open, only the draft changes. */
    suspend fun open(draft: String? = null) {
        if (!draft.isNullOrEmpty()) pendingDraft = draft
        isMinimized = false
        session?.let { current ->
            val vm = current.vm.value
            if (vm != null && current.isOpen.value) applyDraft(vm)
            return
        }
        val made = makeHost()
        val opened = when (target) {
            Target.Home -> EditorChatSession(BrowserEditorHost.DOCUMENT_REF, made)
            // Tools-only on the chat that owns the pool, never a Browser document draft (C8).
            is Target.Chat -> EditorChatSession(BrowserEditorHost.DOCUMENT_REF, made, EditorAttachMode.TOOLS_ONLY)
        }
        host = made
        session = opened
        unbindBackground = processLifecycle?.let { opened.closeOnAppBackground(it) }
        // ✕, or the app going to the background: the panel goes and the host is released.
        val seen = opened.closes.value
        watch = scope.launch {
            opened.closes.first { it > seen }
            if (session === opened) finishClose()
        }
        val vm = try {
            when (target) {
                Target.Home -> loadVM(opened)
                is Target.Chat -> target.vm
            }
        } catch (e: Throwable) {
            // A failed or cancelled load leaves nothing behind: Ask works again on the next tap.
            if (session === opened) finishClose()
            if (e is CancellationException) throw e
            AppLogger.error(TAG, "Ask Senko's chat didn't load: ${e.message}")
            return
        }
        if (session !== opened) {
            // Closed (or reopened) while the chat loaded: the draft it made for nobody leaves the store.
            if (target == Target.Home) opened.releaseUnsentDraft(vm)
            return
        }
        opened.open(vm)
        if (!opened.isOpen.value) {
            finishClose()
            if (target == Target.Home) opened.releaseUnsentDraft(vm)
            return
        }
        if (target == Target.Home) {
            vm.borrowBrowserPool(pool)
            borrower = vm
        }
        applyDraft(vm)
        isOpen = true
        scope.launch { made.refreshSuggestions() }
    }

    /** Hides the panel and leaves its chat attached, so Senko keeps working (and the Home pool stays lent). No-op when closed. */
    fun minimize() {
        if (isOpen) isMinimized = true
    }

    /**
     * Takes the panel away: the session detaches (a Home run stops; a chat's run goes on), the Home pool goes back, and
     * the host is released. Idempotent.
     */
    fun close() {
        val current = session ?: return
        current.close()
        // The session's close may already have finished it (its closes count grew).
        if (session === current) finishClose()
    }

    private fun applyDraft(vm: ChatViewModel) {
        val draft = pendingDraft ?: return
        pendingDraft = null
        vm.appendToInputText(draft)
    }

    private fun finishClose() {
        watch?.cancel()
        watch = null
        unbindBackground?.invoke()
        unbindBackground = null
        borrower?.returnBrowserPool(pool)
        borrower = null
        host?.release()
        host = null
        session = null
        pendingDraft = null
        isOpen = false
        isMinimized = false
    }
}
