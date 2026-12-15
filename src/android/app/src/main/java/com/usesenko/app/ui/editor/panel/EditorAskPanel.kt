package com.usesenko.app.ui.editor.panel

import androidx.annotation.MainThread
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import com.usesenko.app.ui.editor.host.ChatEditorHost
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Job
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.withTimeoutOrNull

/**
 * What [EditorAskPanel] needs from an editor's host (SlidesEditorHost, SheetsEditorHost): whether it holds the document
 * for a running message, whether it was let go for good, and the two steps of letting go.
 */
interface EditorAskHost : ChatEditorHost {
    /** The host holds the document for the running message (the user's edits wait). */
    val holding: Boolean

    /** [abandon] let this host go: it never holds a document again. */
    val detached: Boolean

    /** The chip for the next message: the editor's selection now, or none. Never while the chat answers. */
    fun setChip(withSelection: Boolean)

    /** The editor closes: the message settles out of turn and the document is let go, for good. */
    suspend fun abandon()

    /** Waits until everything the host queued so far has run. */
    suspend fun settled()
}

/**
 * Ask Senko's panel on an editor's open document (phase 3 plan Tasks 8 and 10; Slides' SlidesAskPanel and Sheets'
 * SheetsAskPanel build on it): the document's host and the [EditorChatSession] the shared panel shows, and every way the
 * panel goes.
 *
 * The host is held here, strongly, for as long as the panel can use it: the chat keeps only a weak reference to its host.
 * One host and one session per open document: closing the panel and opening it again keeps both ([reopen]), so the chat's
 * earlier messages and the latest Undo come back.
 *
 * Every way out stops a running message (closing the session detaches the chat, so the message ends STOPPED and the host
 * lets go of the document). [stopForClose], [drop] and [backgrounded] then wait, at most [stopBoundMs], for the host to
 * let go; past that the host is made to let go ([EditorAskHost.abandon]) and its queue is waited for
 * ([EditorAskHost.settled]). Main thread.
 */
@MainThread
open class EditorAskPanel<H : EditorAskHost>(
    /** Where letting go runs (and, for the editors, the host's own queue): the main thread. */
    val scope: CoroutineScope,
    private val stopBoundMs: Long = 10_000,
) {
    /** The open document's host, while the panel has one. */
    var host by mutableStateOf<H?>(null)
        private set
    /** The panel's hold on the document's chat; made with [host]. */
    var session by mutableStateOf<EditorChatSession?>(null)
        private set
    /** The editor shows the panel. */
    var isOpen by mutableStateOf(false)
        private set
    /**
     * Minimized (the panel's Minimize, or Back): the panel is off screen with its chat attached, so a running message goes
     * on and the app's Ask button shows Senko working; the Ask button brings it back. Every other way the panel goes or
     * comes clears it ([hide] for a side pane is not minimized).
     */
    var isMinimized by mutableStateOf(false)
        private set

    /** Counts opens: a background stop that finds the panel reopened since leaves the new message alone. */
    private var opens = 0

    /** The chat is answering a message now. */
    val processing: Boolean get() = session?.vm?.value?.isStreaming?.value == true

    /** Senko holds the document or a message is running: the panel (and its Stop) must stay on screen. */
    val busy: Boolean get() = host?.holding == true || processing

    /** Something the subclass started for an open that hasn't shown yet (Sheets' id read) stops: the panel went. */
    protected open fun cancelPending() {}

    /** Shows the panel on [made], a new host: its session is made with it. The chip follows [withSelection]. */
    protected fun adopt(made: H, withSelection: Boolean) {
        host = made
        session = EditorChatSession(made.documentRef, made)
        made.setChip(withSelection)
        opens++
        isOpen = true
        isMinimized = false
    }

    /**
     * Shows the panel again on the host it has, when that host is still in use ([EditorAskHost.detached] not set). The chip
     * follows [withSelection] unless a message is running, whose note keeps the chip it was sent with. False when there is
     * no such host (the caller makes one).
     */
    protected fun reopen(withSelection: Boolean, belongs: (H) -> Boolean): Boolean {
        val current = host ?: return false
        if (current.detached || !belongs(current)) return false
        if (!processing) current.setChip(withSelection)
        opens++
        isOpen = true
        isMinimized = false
        return true
    }

    /** The panel's ✕ or Back: the chat closes (a running message stops); the host and history stay. */
    fun close() {
        cancelPending()
        session?.close()
        isOpen = false
        isMinimized = false
    }

    /** The panel closed itself (its ✕, or the app going to the background closed the session), or has nothing to show. */
    fun closed() {
        isOpen = false
        isMinimized = false
    }

    /** A side pane needs the room (Slides' Aa, Sheets' PivotTable fields): the panel goes, its chat stays attached. */
    fun hide() {
        isOpen = false
        isMinimized = false
    }

    /**
     * The panel's Minimize (or Back): the panel goes and its chat stays attached, so a running message goes on (and the
     * host keeps holding the document); the Ask button shows the work and brings the panel back. No-op when closed.
     */
    fun minimize() {
        if (!isOpen) return
        isOpen = false
        isMinimized = true
    }

    /**
     * Lets go of the panel: another document opened, or the editor went away. The chat closes, and once the host has let
     * go of the document (or the bound passed) it is abandoned, so it never holds one again. Returns the letting go, or
     * null with no host.
     */
    fun drop(): Job? {
        cancelPending()
        val gone = host ?: return null
        session?.close()
        host = null
        session = null
        isOpen = false
        isMinimized = false
        return scope.launch { letGo(gone) }
    }

    /**
     * The editor's Done: the chat closes, the host lets go of the document (bounded), then it is abandoned and its queue
     * settles, before the editor saves and closes. The host and session stay until the editor has gone ([forget], [drop]).
     */
    suspend fun stopForClose() {
        cancelPending()
        val current = host ?: return
        session?.close()
        isOpen = false
        isMinimized = false
        letGo(current)
    }

    /** The document closed: the panel's host and session go with it. */
    fun forget() {
        host = null
        session = null
        isOpen = false
        isMinimized = false
    }

    /**
     * The app went to the background (spec §4.2: Stop): the chat closes and the message stops. The host stays, so the
     * reopened panel shows the latest Undo, unless it still holds the document past the bound with the panel not reopened
     * since: then it is abandoned and dropped.
     */
    fun backgrounded() {
        val current = host ?: return
        session?.close()
        isOpen = false
        isMinimized = false
        val seen = opens
        scope.launch {
            waitForRelease(current)
            // Reopened within the bound: the hold may be the new message's, which its own end releases.
            if (current.holding && opens == seen) {
                current.abandon()
                withTimeoutOrNull(stopBoundMs) { current.settled() }
                if (host === current) forget()
            }
        }
    }

    private suspend fun waitForRelease(current: H) {
        withTimeoutOrNull(stopBoundMs) {
            while (current.holding) delay(30)
            current.settled()
        }
    }

    private suspend fun letGo(current: H) {
        waitForRelease(current)
        current.abandon()
        withTimeoutOrNull(stopBoundMs) { current.settled() }
    }
}
