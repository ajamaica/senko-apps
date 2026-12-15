package com.usesenko.app.browser.ask

import android.content.Context
import androidx.annotation.MainThread
import com.usesenko.app.ui.editor.host.EditorDocumentCatalog
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow

/**
 * The Browser in the chat list (spec 2026-11-25 §4.1): the Home browser's chat lists `senko_browser` while the browser is
 * closed (a call answers "The Browser is closed. Ask the user to open it."), and a tap on it opens the Home browser with
 * the Ask Senko panel up. Registered at app start (ApplicationStartup), with [openHomeWithAsk].
 * iOS twin: SenkoBrowser/Ask/BrowserEditorDocuments.swift.
 */
object BrowserEditorDocuments {
    val KIND = BrowserEditorHost.DOCUMENT_REF.kind

    /** How long a chat-list request waits for the Home browser, so one that never showed doesn't pop the panel later. */
    const val ASK_REQUEST_LIFETIME_MS = 5_000L

    /** When the chat list asked for the panel (ms), until the Home browser takes it. */
    private val pendingAsk = MutableStateFlow<Long?>(null)

    /** The pending request's time, for the Home screen to watch. */
    val askRequests: StateFlow<Long?> = pendingAsk.asStateFlow()

    /** Home screens on screen now: with none, the row opens its chat instead. */
    private var homes = 0

    /** [openHome] shows the Home browser with the panel open; false when it can't. */
    fun register(openHome: (Context) -> Boolean = ::openHomeWithAsk) {
        EditorDocumentCatalog.register(KIND, listOf(BrowserAsk.TOOL), stubText = BrowserAsk.Refusal.CLOSED) { context, ref ->
            ref == BrowserEditorHost.DOCUMENT_REF && openHome(context)
        }
    }

    /** The app's `openHome`: asks the Home screen for its browser with the panel up. False while no Home screen shows. */
    @MainThread
    @Suppress("UNUSED_PARAMETER")
    fun openHomeWithAsk(context: Context): Boolean {
        if (homes <= 0) return false
        noteAskRequest(System.currentTimeMillis())
        return true
    }

    /** A Home screen appeared ([homeShown]) or went ([homeGone]). */
    @MainThread fun homeShown() { homes++ }
    @MainThread fun homeGone() { homes = (homes - 1).coerceAtLeast(0) }

    fun noteAskRequest(atMs: Long) {
        pendingAsk.value = atMs
    }

    /** The Home browser takes the panel request: true once, and only within [ASK_REQUEST_LIFETIME_MS]. */
    fun takeAskRequest(nowMs: Long = System.currentTimeMillis()): Boolean {
        val asked = pendingAsk.value ?: return false
        pendingAsk.value = null
        return nowMs - asked <= ASK_REQUEST_LIFETIME_MS
    }
}
