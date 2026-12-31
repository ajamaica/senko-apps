package com.usesenko.app.ui.browser

import android.content.Context
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.remember
import androidx.compose.ui.platform.LocalContext
import androidx.lifecycle.ViewModelProvider
import com.usesenko.app.SenkoApp
import com.usesenko.app.browser.BrowserTabPool
import com.usesenko.app.browser.BrowserUseJS
import com.usesenko.app.browser.ask.BrowserAskModel
import com.usesenko.app.browser.ask.BrowserHostUi
import com.usesenko.app.ui.chat.ChatViewModel
import com.usesenko.app.ui.chat.ChatViewModelStore
import com.usesenko.app.ui.chat.LocalCardBrowserOpener
import com.usesenko.app.ui.editor.panel.EditorChatPanel
import com.usesenko.app.ui.editor.panel.EditorChatSession
import kotlin.coroutines.resume
import kotlinx.coroutines.suspendCancellableCoroutine
import kotlinx.coroutines.withTimeoutOrNull
import org.json.JSONObject
import org.json.JSONTokener

/** The panel's ids: `browser.ask.panel`, `browser.ask.field`, `browser.ask.suggestion.summarize`, … */
internal const val BROWSER_ASK_ID_PREFIX = "browser.ask"

/**
 * Ask Senko's panel in the browser (spec 2026-11-25 §4.5): the shared chat panel on [ask]'s session, its ids under
 * `browser.ask`. The browser places it ([com.usesenko.app.ui.editor.panel.EditorChatPanelPlacement]) and keeps the page
 * clear of it; [onCollapsedTop] gets where the phone sheet's collapsed top rests (window px). Its Minimize hides it and
 * leaves the run going; the app going to the background closes [ask]. iOS twin: BrowserSheetView's askPanel.
 */
@Composable
internal fun BrowserAskPanelView(ask: BrowserAskModel, verticalHinge: IntRange?, onCollapsedTop: (Float) -> Unit) {
    val app = LocalContext.current.applicationContext as? SenkoApp ?: return
    val session = ask.session
    val host = ask.host
    val chats = app.chatRepositoryOrNull
    val providers = app.providerRepositoryOrNull
    if (!ask.isShowing || session == null || host == null || chats == null || providers == null) return
    // A checkout card's page opens in this browser, not in a second one over it, and the panel makes way for it.
    val openCheckout: (String) -> Unit = remember(ask) { { url -> ask.pool.showCheckout(url); ask.close() } }
    CompositionLocalProvider(LocalCardBrowserOpener provides openCheckout) {
        EditorChatPanel(
            session = session, state = host.state, idPrefix = BROWSER_ASK_ID_PREFIX, chatRepository = chats, providerRepository = providers,
            memoryRepository = runCatching { app.memoryRepository }.getOrNull(), skillRepository = app.skillRepositoryOrNull,
            mcpRepository = runCatching { app.mcpRepository }.getOrNull(),
            onClose = { ask.close() }, verticalHinge = verticalHinge, onCollapsedTop = onCollapsedTop,
            // Minimize, not close: hiding the panel leaves Senko working, and the address bar's Ask brings it back.
            onMinimize = { ask.minimize() }, earlierInChat = true,
        )
    }
}

/** Whether this app can show the panel at all: its chat store is up (not safe mode or a failed start). */
internal fun browserAskAvailable(context: Context): Boolean {
    val app = context.applicationContext as? SenkoApp ?: return false
    return app.chatRepositoryOrNull != null && app.providerRepositoryOrNull != null
}

/**
 * The Home browser's Browser chat: the document's newest chat, else the session's draft, from the chat screen's store and
 * key, so the panel and the chat list show one ViewModel (as EditorChatPanel loads an editor's chat).
 */
internal fun browserChatLoader(context: Context): suspend (EditorChatSession) -> ChatViewModel = { session ->
    val app = context.applicationContext as SenkoApp
    val id = session.resolveSessionId(app)
    ViewModelProvider(
        ChatViewModelStore.ownerFor(id),
        ChatViewModel.factory(
            id, app.chatRepository, app.providerRepository, app, runCatching { app.memoryRepository }.getOrNull(),
            app.skillRepositoryOrNull, runCatching { app.mcpRepository }.getOrNull(),
        ),
    )[ChatViewModel::class.java]
}

/**
 * What the browser sheet does for Ask Senko's host (ruling R1): the find bar with Senko's text ([onFind]), the zoom and
 * the page selection, on the pool's front tab. Main thread.
 */
internal class BrowserSheetHostUi(
    private val pool: BrowserTabPool,
    private val onFind: (String) -> Unit,
    private val onZoom: (Int) -> Unit,
) : BrowserHostUi {
    override fun showFind(text: String) = onFind(text)

    override fun setZoom(percent: Int) {
        pool.activeManager?.webView?.settings?.textZoom = percent
        onZoom(percent)
    }

    override suspend fun pageSelection(): String? {
        val view = pool.activeManager?.webView ?: return null
        val raw = withTimeoutOrNull(2_000) {
            suspendCancellableCoroutine<String?> { waiter ->
                view.evaluateJavascript(BrowserUseJS.pageSelection()) { if (waiter.isActive) waiter.resume(it) }
            }
        } ?: return null
        val json = runCatching { JSONTokener(raw).nextValue() as? String }.getOrNull() ?: return null
        return runCatching { JSONObject(json).optString("text") }.getOrNull()
    }
}
