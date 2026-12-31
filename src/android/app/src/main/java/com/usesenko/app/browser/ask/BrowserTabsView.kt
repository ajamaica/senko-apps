package com.usesenko.app.browser.ask

import com.usesenko.app.browser.BrowserTabPool
import com.usesenko.app.browser.BrowserAction
import com.usesenko.app.browser.BrowserActionConfirmer
import com.usesenko.app.browser.BrowserActionInput
import com.usesenko.app.browser.BrowserUseManager
import com.usesenko.app.browser.CheckoutHold
import com.usesenko.app.browser.UserAgentProfile
import java.util.Date
import kotlin.coroutines.resume
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.combine
import kotlinx.coroutines.flow.distinctUntilChanged
import kotlinx.coroutines.flow.flatMapLatest
import kotlinx.coroutines.flow.flowOf
import kotlinx.coroutines.suspendCancellableCoroutine
import kotlinx.coroutines.withContext
import kotlinx.coroutines.withTimeoutOrNull
import org.json.JSONTokener

/** A back or forward history entry of a tab. */
data class BrowserTabHistoryItem(val url: String, val title: String)

/** One open tab as [BrowserEditorHost] reads and drives it, read now. Main thread. */
interface BrowserTabView {
    val id: Int
    /** The page's address; empty before the first page finished. */
    val currentUrl: String
    /** The address the tab was last asked to load, if any. */
    val requestedUrl: String?
    val title: String
    val isLoading: Boolean
    fun load(url: String)
    fun backItem(): BrowserTabHistoryItem?
    fun forwardItem(): BrowserTabHistoryItem?
    fun goBack()
    fun goForward()
    fun reload()
    fun stopLoading()
    /** Runs the expression [script]; the string it returns, or null when it failed, returned no string or took over [timeoutMs]. */
    suspend fun evaluate(script: String, timeoutMs: Long): String?
}

/**
 * The browser's tabs as [BrowserEditorHost] reads and drives them: [PoolTabsView] over a [BrowserTabPool] in the app, a
 * fake in the JVM tests (no WebView there). Main thread.
 */
interface BrowserTabsView {
    /** The pool behind it: hosts on the same pool share who [followsVisibleTab] belongs to. */
    val identity: Any
    val tabs: List<BrowserTabView>
    val selectedTabId: Int
    var followsVisibleTab: Boolean
    /** Makes the open tab [id] the front tab. */
    fun select(id: Int)
    /** Opens a tab in front, loading [url] (none: a blank tab); its id, or null when no tab can open. */
    suspend fun newTab(url: String?): Int?
    suspend fun closeTab(id: Int)
    /** Desktop or mobile sites for every tab; they reload. */
    fun setSiteMode(desktop: Boolean)
    /** The front tab's page address as tabs switch and pages finish ("" with no front tab). */
    val frontAddress: Flow<String>
    /** Asks the user before the host clears history or data or closes the other tabs: the pool's ([BrowserTabPool.confirmer]). */
    val confirmer: BrowserActionConfirmer
    /** The pool's checkout hold: while it is set the host runs no action and writes no note. */
    val checkoutHold: CheckoutHold
    /**
     * Runs [block] in tab [id]'s lane, after every Senko action ahead on it (one whose card is up among them). False when
     * the tab stayed busy past the pool's wait (nothing ran).
     */
    suspend fun inLane(id: Int, block: suspend () -> Unit): Boolean
}

/** [BrowserTabsView] over the app's [BrowserTabPool]. */
class PoolTabsView(private val pool: BrowserTabPool) : BrowserTabsView {
    override val identity: Any get() = pool
    override val tabs: List<BrowserTabView> get() = pool.tabs.value.map { PoolTabView(it) }
    override val selectedTabId: Int get() = pool.selectedTabId.value
    override var followsVisibleTab: Boolean
        get() = pool.followsVisibleTab
        set(value) { pool.followsVisibleTab = value }

    override fun select(id: Int) {
        pool.tabs.value.find { it.id == id }?.lastActivityDate = Date()
        pool.selectTab(id)
    }

    override suspend fun newTab(url: String?): Int? {
        val opened = pool.execute(BrowserActionInput(BrowserAction.NEW_TAB, url = url))
        return opened.tabId.takeIf { opened.success }
    }

    override suspend fun closeTab(id: Int) = pool.closeTabFromUI(id)

    override val confirmer: BrowserActionConfirmer get() = pool.confirmer

    override val checkoutHold: CheckoutHold get() = pool.checkoutHold

    override suspend fun inLane(id: Int, block: suspend () -> Unit): Boolean = pool.inLane(id, block)

    override fun setSiteMode(desktop: Boolean) {
        pool.tabs.value.forEach { it.activity.acted() }
        pool.setUserAgentFromUI(if (desktop) UserAgentProfile.DESKTOP_CHROME else UserAgentProfile.MOBILE_CHROME)
    }

    @OptIn(ExperimentalCoroutinesApi::class)
    override val frontAddress: Flow<String>
        get() = combine(pool.selectedTabId, pool.tabs) { id, tabs -> tabs.find { it.id == id }?.manager }
            .distinctUntilChanged { a, b -> a === b }
            .flatMapLatest { manager -> manager?.currentURL ?: flowOf("") }
}

private class PoolTabView(private val tab: BrowserTabPool.Tab) : BrowserTabView {
    private val manager: BrowserUseManager get() = tab.manager
    override val id: Int get() = tab.id
    override val currentUrl: String get() = manager.currentURL.value
    override val requestedUrl: String? get() = manager.lastRequestedURL
    override val title: String get() = manager.pageTitle.value
    override val isLoading: Boolean get() = manager.isLoading.value

    override fun load(url: String) {
        tab.lastActivityDate = Date()
        tab.needsInitialBlankPage = false
        tab.activity.acted()
        manager.loadURL(url)
    }

    private fun item(offset: Int): BrowserTabHistoryItem? {
        val list = manager.webView.copyBackForwardList()
        val index = list.currentIndex + offset
        if (index !in 0 until list.size) return null
        val item = list.getItemAtIndex(index) ?: return null
        return BrowserTabHistoryItem(item.url.orEmpty(), item.title.orEmpty())
    }

    override fun backItem() = item(-1)
    override fun forwardItem() = item(1)
    override fun goBack() { tab.activity.acted(); manager.goBack() }
    override fun goForward() { tab.activity.acted(); manager.goForward() }
    override fun reload() { tab.activity.acted(); manager.reload() }
    override fun stopLoading() = manager.stopLoading()

    override suspend fun evaluate(script: String, timeoutMs: Long): String? = withContext(Dispatchers.Main) {
        val raw = withTimeoutOrNull(timeoutMs) {
            suspendCancellableCoroutine<String?> { waiter ->
                manager.webView.evaluateJavascript(script) { if (waiter.isActive) waiter.resume(it) }
            }
        } ?: return@withContext null
        // evaluateJavascript hands back the value as JSON: a returned string arrives quoted.
        runCatching { JSONTokener(raw).nextValue() as? String }.getOrNull()
    }
}
