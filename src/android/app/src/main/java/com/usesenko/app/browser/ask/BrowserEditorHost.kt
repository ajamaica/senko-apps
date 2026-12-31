package com.usesenko.app.browser.ask

import android.content.Context
import androidx.annotation.MainThread
import com.usesenko.app.R
import com.usesenko.app.browser.BrowserActionGuard
import com.usesenko.app.browser.BrowserBookmarkStore
import com.usesenko.app.browser.BrowserConfirmationReason
import com.usesenko.app.browser.BrowserFillResult
import com.usesenko.app.browser.BrowserHistoryStore
import com.usesenko.app.browser.BrowserTabPool
import com.usesenko.app.browser.BrowserUseJS
import com.usesenko.app.browser.CheckoutHold
import com.usesenko.app.data.model.AgentToolDefinition
import com.usesenko.app.i18n.LocaleWrap
import com.usesenko.app.ui.browser.BrowserInputResolver
import com.usesenko.app.ui.browser.clearWebsiteData
import com.usesenko.app.ui.editor.host.ChatEditorHost
import com.usesenko.app.ui.editor.host.DocumentRef
import com.usesenko.app.ui.editor.host.EditorHostToolResult
import com.usesenko.app.ui.editor.host.EditorMessageOutcome
import com.usesenko.app.ui.editor.panel.EditorPanelState
import com.usesenko.app.ui.editor.panel.EditorPanelSuggestion
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.CancelPresentation
import androidx.compose.material.icons.outlined.EditNote
import androidx.compose.material.icons.outlined.FindInPage
import androidx.compose.material.icons.outlined.StarBorder
import androidx.compose.material.icons.outlined.Summarize
import androidx.compose.ui.graphics.vector.ImageVector
import java.lang.ref.WeakReference
import java.util.WeakHashMap
import kotlin.coroutines.resume
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.isActive
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.takeWhile
import kotlinx.coroutines.launch
import kotlinx.coroutines.suspendCancellableCoroutine
import org.json.JSONObject

/** What the browser panel does for the host: the find bar, the zoom and the user's text selection on the page. Main thread. */
interface BrowserHostUi {
    /** Shows the find bar with [text] and highlights the matches. */
    fun showFind(text: String)
    /** Sets the front tab's zoom (50 to 300). */
    fun setZoom(percent: Int)
    /** The text the user selected on the front page, if any. */
    suspend fun pageSelection(): String?
}

/**
 * Ask Senko in the Browser (spec 2026-11-25 §4.1, §4.3): an open browser as a [ChatEditorHost]. It offers
 * `senko_browser`, the prompt section and a per-request note naming the front tab (read when the note is made, so a tab
 * the user switched to between messages is the one meant), and runs each action on the pool's tabs, the bookmark store
 * and the history store. While a host is attached its pool follows the visible tab ([BrowserTabPool.followsVisibleTab]),
 * so `browser_use` drives the tab the user sees; [release] gives that back.
 *
 * [documentRef], [tools] and [promptSection] are immutable (read from any thread); everything else runs on the main
 * thread. clear_history, clear_browsing_data and close_other_tabs ask first ([BrowserTabsView.confirmer]).
 * The owner (the browser panel, Task 10) must call [release] when the panel goes away.
 * iOS twin: SenkoBrowser/Ask/BrowserEditorHost.swift.
 */
class BrowserEditorHost(
    tabs: BrowserTabsView,
    private val bookmarks: BrowserBookmarkStore,
    private val history: BrowserHistoryStore,
    ui: BrowserHostUi,
    /** The panel's texts: [Messages.from] in the app (no default, so the English line can't ship by mistake). */
    private val messages: Messages,
    /** Deletes cookies and site data, returning once that finished. */
    private val clearSiteData: suspend () -> Unit = ::clearAllWebsiteData,
) : ChatEditorHost {
    /** The app's host: the pool's tabs, and the panel's texts in the app's language ([Messages.from] of [context]). */
    constructor(
        pool: BrowserTabPool,
        bookmarks: BrowserBookmarkStore,
        history: BrowserHistoryStore,
        ui: BrowserHostUi,
        context: Context,
    ) : this(PoolTabsView(pool), bookmarks, history, ui, Messages.from(context))

    /** The panel's texts; the app passes them from the resources ([from]), the tests pass English. */
    class Messages(
        /** "Browsing example.com": the panel's context line. */
        val browsing: (String) -> String = { "Browsing $it" }, // l10n-ok: the app passes its string resource
        /** The empty-state suggestions' labels, and Find's prompt to finish ([suggestions]). */
        val summarize: () -> String = { "Summarize this page" }, // l10n-ok: the app passes its string resource
        val fillForm: () -> String = { "Fill this form" }, // l10n-ok: the app passes its string resource
        val addFavorite: () -> String = { "Add to favorites" }, // l10n-ok: the app passes its string resource
        val find: () -> String = { "Find on this page" }, // l10n-ok: the app passes its string resource
        val findPrompt: () -> String = { "Find on this page: " }, // l10n-ok: the app passes its string resource
        val closeOtherTabs: () -> String = { "Close the other tabs" }, // l10n-ok: the app passes its string resource
    ) {
        companion object {
            /** Reads the resources through the application context, so the host never holds an Activity. */
            fun from(context: Context): Messages {
                val app = context.applicationContext
                fun text(id: Int): () -> String = { LocaleWrap.localized(app).getString(id) }
                return Messages(
                    browsing = { LocaleWrap.localized(app).getString(R.string.browser_ask_browsing, it) },
                    summarize = text(R.string.browser_ask_suggest_summarize),
                    fillForm = text(R.string.browser_ask_suggest_fill_form),
                    addFavorite = text(R.string.browser_ask_suggest_add_favorite),
                    find = text(R.string.browser_ask_suggest_find),
                    findPrompt = text(R.string.browser_ask_suggest_find_prompt),
                    closeOtherTabs = text(R.string.browser_ask_suggest_close_other_tabs),
                )
            }
        }
    }

    companion object {
        val DOCUMENT_REF = DocumentRef("browser", "home", "Browser")

        /**
         * The host each pool follows the visible tab for, so an older host's release can't turn it off under a newer one.
         * Weak both ways: a host reaches its pool, so a strong value would keep the key alive.
         */
        private val followers = WeakHashMap<Any, WeakReference<BrowserEditorHost>>()

        private const val SCRIPT_DEADLINE_MS = BrowserAsk.Limits.SCRIPT_DEADLINE_SECONDS * 1000L

        /**
         * Keeps the panel's line on the front page. The collector sits in the pool's app-lifetime flows, so it holds the
         * host only weakly: a host its owner dropped without [release] can still be collected, and the collector ends at
         * the next page change after that.
         */
        private fun observeFrontAddress(scope: CoroutineScope, addresses: Flow<String>, host: WeakReference<BrowserEditorHost>) {
            scope.launch {
                addresses.takeWhile { host.get() != null }.collect { host.get()?.setContextLine(it) }
            }
        }

        /**
         * The panel's empty-state rows for a page (spec §4.5), only the ones that fit: Summarize, Fill this form (a form on
         * the page), Add to favorites (not one yet), Find (it fills the composer: it needs the search term), Close the other
         * tabs (two or more). With no page, only Close the other tabs can fit. Prompts are the labels, in the app's language.
         */
        fun suggestions(messages: Messages, hasPage: Boolean, hasForm: Boolean, isFavorite: Boolean, tabCount: Int): List<EditorPanelSuggestion> {
            fun make(id: String, label: String, icon: ImageVector, sends: Boolean = true, prompt: String = label) =
                EditorPanelSuggestion(id, label, icon, prompt, sends)
            val list = mutableListOf<EditorPanelSuggestion>()
            if (hasPage) list += make("summarize", messages.summarize(), Icons.Outlined.Summarize)
            if (hasPage && hasForm) list += make("fillForm", messages.fillForm(), Icons.Outlined.EditNote)
            if (hasPage && !isFavorite) list += make("addFavorite", messages.addFavorite(), Icons.Outlined.StarBorder)
            if (hasPage) list += make("find", messages.find(), Icons.Outlined.FindInPage, sends = false, prompt = messages.findPrompt())
            if (tabCount >= 2) list += make("closeOtherTabs", messages.closeOtherTabs(), Icons.Outlined.CancelPresentation)
            return list
        }

        private suspend fun clearAllWebsiteData() = suspendCancellableCoroutine { done ->
            clearWebsiteData { if (done.isActive) done.resume(Unit) }
        }
    }

    /** What the Ask Senko panel shows: "Browsing example.com". */
    val state = EditorPanelState()

    private var tabs: BrowserTabsView? = tabs
    private var ui: BrowserHostUi? = ui
    /** [release] ran: the host answers as a closed browser and never touches the pool again. */
    var released = false
        private set
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate)

    init {
        tabs.followsVisibleTab = true
        synchronized(followers) { followers[tabs.identity] = WeakReference(this) }
        observeFrontAddress(scope, tabs.frontAddress, WeakReference(this))
    }

    /**
     * The panel is going away: the pool stops following the visible tab (unless a newer host took it), and every later
     * call, note and message start or end is a safe no-op or the closed answer. Safe to call more than once.
     */
    @MainThread
    fun release() {
        if (released) return
        released = true
        scope.cancel()
        tabs?.let { view ->
            val follower = synchronized(followers) {
                (followers[view.identity]?.get() === this).also { if (it) followers.remove(view.identity) }
            }
            if (follower) view.followsVisibleTab = false
        }
        tabs = null
        ui = null
    }

    /** The live tabs, or null once released. */
    private val live: BrowserTabsView? get() = if (released) null else tabs

    // ChatEditorHost

    override val documentRef: DocumentRef = DOCUMENT_REF
    override val tools: List<AgentToolDefinition> = listOf(BrowserAsk.TOOL)
    override val promptSection: String = BrowserAsk.PROMPT_SECTION

    /** Front, tabs, form, then selection, one per line; read now, never stored. */
    override suspend fun contextNote(): String {
        val tabs = live ?: return BrowserAsk.Note.CLOSED
        // Left out while the person pays on a page here.
        return tabs.checkoutHold.guard("") { browserNote(tabs) }
    }

    private suspend fun browserNote(tabs: BrowserTabsView): String {
        refreshContextLine()
        val lines = mutableListOf<String>()
        val front = front(tabs)
        if (front != null) {
            lines += BrowserAsk.fill(BrowserAsk.Note.FRONT, mapOf(
                "id" to front.id.toString(), "title" to title(front), "url" to address(front),
                "loading" to if (front.isLoading) BrowserAsk.Note.LOADING else "",
            ))
        }
        val all = tabs.tabs
        val entries = all.take(BrowserAsk.Limits.TABS_CAP).map { "${it.id} ${host(address(it))}" }
        val more = if (all.size > BrowserAsk.Limits.TABS_CAP) BrowserAsk.Note.MORE_TABS else ""
        lines += BrowserAsk.fill(BrowserAsk.Note.TABS, mapOf(
            "count" to all.size.toString(), "list" to entries.joinToString(", ") + more,
        ))
        if (front != null && hasForm(front)) lines += BrowserAsk.Note.FORM
        val selection = ui?.pageSelection()?.trim()
        if (!selection.isNullOrEmpty() && !released) {
            val quoted = BrowserAsk.prefixUtf16(selection, BrowserAsk.Limits.SELECTION_CAP)
            lines += BrowserAsk.fill(BrowserAsk.Note.SELECTION, mapOf("text" to quoted))
        }
        return lines.joinToString("\n")
    }

    /** Nothing to hold or squash per message yet; safe at any time, also after [release] (the engine keeps the host for its run's end). */
    override fun beginMessage() {}
    override fun endMessage(outcome: EditorMessageOutcome) {}

    override suspend fun handle(name: String, argumentsJson: String): EditorHostToolResult {
        if (name != BrowserAsk.TOOL_NAME) return refuse(BrowserAsk.Refusal.UNKNOWN_ACTION)
        val tabs = live ?: return refuse(BrowserAsk.Refusal.CLOSED)
        val args = runCatching { JSONObject(argumentsJson) }.getOrElse { JSONObject() }
        val held = refuse(CheckoutHold.NOT_RUN)
        return tabs.checkoutHold.guard(held, leftOut = { if (it == held) held else EditorHostToolResult(CheckoutHold.LEFT_OUT, it.success) }) {
            perform(tabs, args)
        }
    }

    private suspend fun perform(tabs: BrowserTabsView, args: JSONObject): EditorHostToolResult {
        return when (val action = string(args.opt("action")) ?: "") {
            "list_tabs" -> listTabs(tabs)
            "switch_tab" -> switchTab(tabs, args)
            "new_tab" -> newTab(tabs, args)
            "close_tab" -> closeTab(tabs, args)
            "close_other_tabs" -> closeOtherTabs(tabs)
            "open" -> open(tabs, args)
            "back", "forward" -> step(tabs, back = action == "back")
            "reload" -> {
                val front = front(tabs) ?: return refuse(BrowserAsk.Refusal.NO_SUCH_TAB)
                front.reload()
                done(BrowserAsk.Outcome.RELOAD, mapOf("id" to front.id.toString(), "title" to title(front)))
            }
            "stop" -> {
                val front = front(tabs) ?: return refuse(BrowserAsk.Refusal.NO_SUCH_TAB)
                front.stopLoading()
                done(BrowserAsk.Outcome.STOP, mapOf("id" to front.id.toString()))
            }
            "list_favorites" -> listFavorites()
            "add_favorite" -> addFavorite(tabs, args)
            "remove_favorite" -> removeFavorite(args)
            "open_favorite" -> openFavorite(tabs, args)
            "search_history" -> searchHistory(args)
            "open_history" -> openHistory(tabs, args)
            "clear_history" -> {
                ask(tabs, BrowserConfirmationReason.ClearHistory)?.let { return it }
                history.clear()
                done(BrowserAsk.Outcome.CLEAR_HISTORY, emptyMap())
            }
            "find" -> find(tabs, args)
            "zoom" -> zoom(tabs, args)
            "set_site_mode" -> setSiteMode(tabs, args)
            "fill_form" -> fillForm(tabs, args)
            "clear_browsing_data" -> {
                ask(tabs, BrowserConfirmationReason.ClearData)?.let { return it }
                history.clear()
                clearSiteData()
                done(BrowserAsk.Outcome.CLEAR_BROWSING_DATA, emptyMap())
            }
            else -> refuse(BrowserAsk.Refusal.UNKNOWN_ACTION)
        }
    }

    // Tabs

    private fun listTabs(tabs: BrowserTabsView): EditorHostToolResult {
        val all = tabs.tabs
        val list = all.map { tab ->
            BrowserAsk.fill(BrowserAsk.Outcome.TAB_LINE, mapOf(
                "id" to tab.id.toString(), "title" to title(tab), "url" to address(tab),
                "loading" to if (tab.isLoading) BrowserAsk.Note.LOADING else "",
            ))
        }
        return done(BrowserAsk.Outcome.LIST_TABS, mapOf(
            "count" to all.size.toString(), "frontId" to tabs.selectedTabId.toString(), "list" to list.joinToString("\n"),
        ))
    }

    private fun switchTab(tabs: BrowserTabsView, args: JSONObject): EditorHostToolResult {
        val id = int(args.opt("id")) ?: return missing("switch_tab", "id")
        val tab = tabs.tabs.find { it.id == id } ?: return refuse(BrowserAsk.Refusal.NO_SUCH_TAB)
        tabs.select(id)
        return done(BrowserAsk.Outcome.SWITCH_TAB, mapOf("id" to id.toString(), "title" to title(tab)))
    }

    private suspend fun newTab(tabs: BrowserTabsView, args: JSONObject): EditorHostToolResult {
        val target = string(args.opt("url"))?.let { text ->
            BrowserInputResolver.resolve(text)?.takeIf(::isWeb) ?: return refuse(BrowserAsk.Refusal.BAD_URL)
        }
        val id = tabs.newTab(target) ?: return refuse(BrowserAsk.Refusal.TOO_MANY_TABS)
        val tab = tabs.tabs.find { it.id == id } ?: return refuse(BrowserAsk.Refusal.TOO_MANY_TABS)
        val shown = target?.let(::host) ?: title(tab)
        return done(BrowserAsk.Outcome.NEW_TAB, mapOf("id" to id.toString(), "title" to shown))
    }

    private suspend fun closeTab(tabs: BrowserTabsView, args: JSONObject): EditorHostToolResult {
        val id = int(args.opt("id")) ?: tabs.selectedTabId
        if (tabs.tabs.none { it.id == id }) return refuse(BrowserAsk.Refusal.NO_SUCH_TAB)
        tabs.closeTab(id)
        val front = front(tabs) ?: return done(BrowserAsk.Outcome.CLOSE_TAB_LAST, mapOf("id" to id.toString()))
        return done(BrowserAsk.Outcome.CLOSE_TAB, mapOf(
            "id" to id.toString(), "frontId" to front.id.toString(), "frontTitle" to title(front),
        ))
    }

    /**
     * Asks first when there is another tab to close. If the front tab or the other tabs changed while the card was up, it
     * asks once more for what is open now (M1); a second change is declined, so it never closes tabs nobody saw counted.
     */
    private suspend fun closeOtherTabs(tabs: BrowserTabsView): EditorHostToolResult {
        fun snapshot(): Pair<Int, List<Int>>? {
            val view = live ?: return null
            val front = front(view) ?: return null
            return front.id to view.tabs.map { it.id }.filter { it != front.id }
        }
        var seen = snapshot() ?: return refuse(BrowserAsk.Refusal.NO_SUCH_TAB)
        var asks = 0
        while (seen.second.isNotEmpty()) {
            if (asks == 2) return refuse(BrowserAsk.Outcome.DECLINED)
            asks++
            ask(tabs, BrowserConfirmationReason.CloseOtherTabs(seen.second.size))?.let { return it }
            val now = snapshot() ?: return refuse(BrowserAsk.Refusal.NO_SUCH_TAB)
            if (now == seen) break
            seen = now
        }
        val (frontId, others) = seen
        for ((closed, id) in others.withIndex()) {
            // Each close suspends: a panel closed meanwhile stops the rest.
            if (released) return refuse(BrowserAsk.Refusal.CLOSED)
            if (tabs.checkoutHold.isSet) return refuse(if (closed == 0) CheckoutHold.NOT_RUN else CheckoutHold.LEFT_OUT)
            tabs.closeTab(id)
        }
        tabs.select(frontId)
        val front = front(tabs) ?: return refuse(BrowserAsk.Refusal.NO_SUCH_TAB)
        return done(BrowserAsk.Outcome.CLOSE_OTHER_TABS, mapOf(
            "count" to others.size.toString(), "frontId" to front.id.toString(), "frontTitle" to title(front),
        ))
    }

    /**
     * Null when the user allowed [reason]; else the declined or unanswered result. After an Allow it still refuses when
     * the run stopped meanwhile (unanswered, like the pool's check) or the host was released (closed).
     */
    private suspend fun ask(tabs: BrowserTabsView, reason: BrowserConfirmationReason): EditorHostToolResult? {
        val answer = tabs.confirmer.confirm(reason)
        if (tabs.checkoutHold.isSet) return refuse(CheckoutHold.NOT_RUN)
        BrowserActionGuard.refusal(answer)?.let { return refuse(it.text) }
        if (!currentCoroutineContext().isActive) return refuse(BrowserAsk.Outcome.UNANSWERED)
        return if (released) refuse(BrowserAsk.Refusal.CLOSED) else null
    }

    // Navigation

    private suspend fun open(tabs: BrowserTabsView, args: JSONObject): EditorHostToolResult {
        val text = string(args.opt("url_or_query")) ?: return missing("open", "url_or_query")
        val url = BrowserInputResolver.resolve(text)?.takeIf(::isWeb) ?: return refuse(BrowserAsk.Refusal.BAD_URL)
        val id = load(url, tabs, newTab = false) ?: return refuse(BrowserAsk.Refusal.TOO_MANY_TABS)
        return done(BrowserAsk.Outcome.OPEN, mapOf("url" to url, "id" to id.toString(), "title" to host(url)))
    }

    /**
     * Senko opens web pages only (I2): a `javascript:`, `file:`, `intent:` or other non-http(s) address the resolver let
     * through (any text with "://" counts as an address there) would run as script or leave the web, so it is refused as
     * `badUrl`. The address bar's resolver is unchanged.
     */
    private fun isWeb(url: String): Boolean {
        val scheme = url.substringBefore(':', "").lowercase()
        return (scheme == "http" || scheme == "https") && url.regionMatches(scheme.length, "://", 0, 3)
    }

    /** Loads [url] in the front tab (a new one when asked, or when no tab is open): the tab's id, or null when none could open. */
    private suspend fun load(url: String, tabs: BrowserTabsView, newTab: Boolean): Int? {
        val front = front(tabs)
        if (!newTab && front != null) {
            tabs.select(front.id)
            front.load(url)
            return front.id
        }
        return tabs.newTab(url)
    }

    private fun step(tabs: BrowserTabsView, back: Boolean): EditorHostToolResult {
        val front = front(tabs) ?: return refuse(BrowserAsk.Refusal.NO_SUCH_TAB)
        val id = front.id.toString()
        val item = (if (back) front.backItem() else front.forwardItem())
            ?: return refuse(BrowserAsk.fill(if (back) BrowserAsk.Refusal.NO_EARLIER_PAGE else BrowserAsk.Refusal.NO_LATER_PAGE, mapOf("id" to id)))
        if (back) front.goBack() else front.goForward()
        val shown = item.title.ifEmpty { host(item.url) }
        return done(if (back) BrowserAsk.Outcome.BACK else BrowserAsk.Outcome.FORWARD, mapOf("url" to item.url, "id" to id, "title" to shown))
    }

    // Favorites and history

    private fun listFavorites(): EditorHostToolResult {
        val all = bookmarks.bookmarks.value
        val list = all.take(BrowserAsk.Limits.LIST_CAP).map { listLine(it.title, it.url) }
        return done(BrowserAsk.Outcome.LIST_FAVORITES, mapOf("count" to all.size.toString(), "list" to list.joinToString("\n")))
    }

    private fun addFavorite(tabs: BrowserTabsView, args: JSONObject): EditorHostToolResult {
        val front = front(tabs)
        val given = string(args.opt("url"))
        val url = when {
            given != null -> {
                // An address, never search words (refusals `_badUrlRule`).
                val isAddress = given.contains("://") || BrowserInputResolver.looksLikeHost(given)
                val resolved = BrowserInputResolver.resolve(given)
                if (!isAddress || resolved == null) return refuse(BrowserAsk.Refusal.BAD_URL)
                if (given.contains("://")) given else resolved
            }
            front != null && front.currentUrl.isNotEmpty() && front.currentUrl != "about:blank" -> front.currentUrl
            else -> return missing("add_favorite", "url")
        }
        val name = string(args.opt("title"))
            ?: front?.takeIf { it.currentUrl == url }?.title?.ifEmpty { null }
            ?: host(url)
        bookmarks.add(url, name)
        return done(BrowserAsk.Outcome.ADD_FAVORITE, mapOf("title" to name, "url" to url))
    }

    private fun removeFavorite(args: JSONObject): EditorHostToolResult {
        val given = string(args.opt("url")) ?: return missing("remove_favorite", "url")
        val match = match(given, bookmarks.bookmarks.value.map { it.url })
            ?: return refuse(BrowserAsk.fill(BrowserAsk.Refusal.NOT_FOUND, mapOf("what" to given)))
        bookmarks.remove(match)
        return done(BrowserAsk.Outcome.REMOVE_FAVORITE, mapOf("url" to match))
    }

    private suspend fun openFavorite(tabs: BrowserTabsView, args: JSONObject): EditorHostToolResult {
        val given = string(args.opt("url")) ?: return missing("open_favorite", "url")
        val all = bookmarks.bookmarks.value
        val match = match(given, all.map { it.url })
        val favorite = match?.let { m -> all.firstOrNull { it.url == m } }
        if (match == null || favorite == null) return refuse(BrowserAsk.fill(BrowserAsk.Refusal.NOT_FOUND, mapOf("what" to given)))
        if (!isWeb(match)) return refuse(BrowserAsk.Refusal.BAD_URL)
        val id = load(match, tabs, newTab = bool(args.opt("new_tab"))) ?: return refuse(BrowserAsk.Refusal.TOO_MANY_TABS)
        return done(BrowserAsk.Outcome.OPEN_FAVORITE, mapOf("url" to match, "id" to id.toString(), "title" to label(favorite.title, match)))
    }

    private fun searchHistory(args: JSONObject): EditorHostToolResult {
        val query = string(args.opt("query")) ?: return missing("search_history", "query")
        val matches = history.search(query, int(args.opt("days")))
        val list = matches.take(BrowserAsk.Limits.LIST_CAP).map { listLine(it.title, it.url) }
        return done(BrowserAsk.Outcome.SEARCH_HISTORY, mapOf("count" to matches.size.toString(), "list" to list.joinToString("\n")))
    }

    private suspend fun openHistory(tabs: BrowserTabsView, args: JSONObject): EditorHostToolResult {
        val given = string(args.opt("url")) ?: return missing("open_history", "url")
        val entries = history.getEntries()
        val match = match(given, entries.map { it.url })
        val entry = match?.let { m -> entries.firstOrNull { it.url == m } }
        if (match == null || entry == null) return refuse(BrowserAsk.fill(BrowserAsk.Refusal.NOT_FOUND, mapOf("what" to given)))
        if (!isWeb(match)) return refuse(BrowserAsk.Refusal.BAD_URL)
        val id = load(match, tabs, newTab = bool(args.opt("new_tab"))) ?: return refuse(BrowserAsk.Refusal.TOO_MANY_TABS)
        return done(BrowserAsk.Outcome.OPEN_HISTORY, mapOf("url" to match, "id" to id.toString(), "title" to label(entry.title, match)))
    }

    /**
     * The stored address [given] names: the same text, or the same once resolved like the address bar, or with or without
     * a trailing slash.
     */
    private fun match(given: String, urls: List<String>): String? {
        val text = given.trim()
        urls.firstOrNull { it == text }?.let { return it }
        fun key(s: String) = s.removeSuffix("/")
        val wanted = setOfNotNull(key(text), BrowserInputResolver.resolve(text)?.let(::key))
        return urls.firstOrNull { key(it) in wanted }
    }

    // Page

    private suspend fun find(tabs: BrowserTabsView, args: JSONObject): EditorHostToolResult {
        val text = string(args.opt("text")) ?: return missing("find", "text")
        val front = front(tabs) ?: return refuse(BrowserAsk.Refusal.NO_SUCH_TAB)
        ui?.showFind(text)
        val count = front.evaluate(BrowserUseJS.findCount(text), SCRIPT_DEADLINE_MS)
            ?.let { runCatching { JSONObject(it).optInt("count", 0) }.getOrNull() } ?: 0
        return done(BrowserAsk.Outcome.FIND, mapOf("count" to count.toString(), "text" to text))
    }

    private fun zoom(tabs: BrowserTabsView, args: JSONObject): EditorHostToolResult {
        val percent = int(args.opt("percent"))?.takeIf { it in BrowserAsk.ZOOM_RANGE } ?: return refuse(BrowserAsk.Refusal.ZOOM_RANGE)
        val front = front(tabs) ?: return refuse(BrowserAsk.Refusal.NO_SUCH_TAB)
        ui?.setZoom(percent)
        return done(BrowserAsk.Outcome.ZOOM, mapOf("percent" to percent.toString(), "id" to front.id.toString()))
    }

    private fun setSiteMode(tabs: BrowserTabsView, args: JSONObject): EditorHostToolResult {
        val mode = string(args.opt("mode"))?.takeIf { it == "desktop" || it == "mobile" } ?: return missing("set_site_mode", "mode")
        // The pool has one user agent for every tab: all of them switch and reload.
        tabs.setSiteMode(desktop = mode == "desktop")
        return done(BrowserAsk.Outcome.SET_SITE_MODE, mapOf("mode" to mode))
    }

    /**
     * Fills the front page's fields (results `_fillFormRule`); never submits. A page that doesn't answer in time leaves
     * every field not found. Runs in the tab's lane, like every `browser_use` action: a fill can't change the fields of a
     * form whose submit waits on a card. A tab still busy after the lane's wait counts as a page that didn't answer. A
     * panel closed during the wait answers closed and fills nothing.
     */
    private suspend fun fillForm(tabs: BrowserTabsView, args: JSONObject): EditorHostToolResult {
        val fields = BrowserAsk.fillFields(args.opt("fields")) ?: return refuse(BrowserAsk.Refusal.BAD_FIELDS)
        val id = front(tabs)?.id ?: return refuse(BrowserAsk.Refusal.NO_SUCH_TAB)
        var value: String? = null
        var ran = false
        tabs.inLane(id) {
            if (released || tabs.checkoutHold.isSet) return@inLane
            ran = true
            // The tab the fill was asked for, as it is now (it may have closed while waiting).
            value = tabs.tabs.find { it.id == id }?.evaluate(BrowserUseJS.fillFormScript(fields), SCRIPT_DEADLINE_MS)
        }
        if (!ran && tabs.checkoutHold.isSet) return refuse(CheckoutHold.NOT_RUN)
        if (value == null && released) return refuse(BrowserAsk.Refusal.CLOSED)
        val results = BrowserFillResult.parse(value)
            ?: fields.map { BrowserFillResult(it.field, BrowserFillResult.NOT_FOUND) }
        return EditorHostToolResult(BrowserAsk.fillFormText(results), results.any { it.result == BrowserFillResult.FILLED })
    }

    private suspend fun hasForm(tab: BrowserTabView): Boolean {
        val value = tab.evaluate(BrowserUseJS.hasForm(), SCRIPT_DEADLINE_MS) ?: return false
        return runCatching { JSONObject(value).optBoolean("form", false) }.getOrDefault(false)
    }

    // Suggestions

    /** Bumped by each refresh: an older one that finishes later doesn't overwrite it. */
    private var suggestionsGeneration = 0

    /**
     * The panel's empty-state rows for the front page now. The browser calls it as the front tab, its page or loading
     * state, the tab count or the favorites change (iOS twin: refreshSuggestions with observeSuggestions).
     */
    @MainThread
    suspend fun refreshSuggestions() {
        val mine = ++suggestionsGeneration
        val tabs = live
        if (tabs == null) {
            if (state.suggestions.value.isNotEmpty()) state.suggestions.value = emptyList()
            return
        }
        val front = front(tabs)
        val url = front?.let(::address).orEmpty()
        val hasPage = url.isNotEmpty() && url != "about:blank"
        val form = hasPage && front != null && hasForm(front)
        val now = live ?: return
        if (mine != suggestionsGeneration) return
        val list = suggestions(messages, hasPage, form, hasPage && bookmarks.contains(url), now.tabs.size)
        if (state.suggestions.value != list) state.suggestions.value = list
    }

    // Front tab and panel line

    /** The selected tab, read now. */
    private fun front(tabs: BrowserTabsView): BrowserTabView? = tabs.selectedTabId.let { id -> tabs.tabs.find { it.id == id } }

    /** The tab's address: its page, the one it is loading, or about:blank. */
    private fun address(tab: BrowserTabView): String = tab.currentUrl.ifEmpty { tab.requestedUrl ?: "about:blank" }

    /** The page's title, or its host when the title is empty (a page still loading). */
    private fun title(tab: BrowserTabView): String = label(tab.title, address(tab))

    private fun listLine(title: String, url: String): String =
        BrowserAsk.fill(BrowserAsk.Outcome.LIST_LINE, mapOf("title" to label(title, url), "url" to url))

    private fun label(title: String, url: String): String = title.trim().ifEmpty { host(url) }

    /** The address's host without a leading www., or the whole address when it has none (iOS: BrowserInputResolver.displayHost). */
    private fun host(url: String): String = (BrowserInputResolver.host(url) ?: url).removePrefix("www.")

    private fun refreshContextLine() {
        val tabs = live ?: return
        setContextLine(front(tabs)?.let(::address).orEmpty())
    }

    private fun setContextLine(url: String) {
        val site = if (url.isEmpty() || url == "about:blank") "" else host(url)
        val line = if (site.isEmpty()) "" else messages.browsing(site)
        if (state.contextLine.value != line) state.contextLine.value = line
    }

    // Arguments and results

    private fun string(value: Any?): String? {
        val text = when (value) {
            is String -> value
            is Boolean -> if (value) "1" else "0"
            is Number -> value.toString()
            else -> null
        }
        return text?.trim()?.ifEmpty { null }
    }

    /** An integer the model sent as a number or as text ("2", 2, 2.0). */
    private fun int(value: Any?): Int? {
        fun whole(d: Double): Int? = if (d == Math.rint(d) && kotlin.math.abs(d) < 1e9) d.toInt() else null
        return when (value) {
            is Boolean -> null
            is Number -> whole(value.toDouble())
            else -> string(value)?.let { it.toIntOrNull() ?: it.toDoubleOrNull()?.let(::whole) }
        }
    }

    private fun bool(value: Any?): Boolean {
        if (value is Boolean) return value
        return string(value)?.lowercase() in setOf("true", "yes", "1")
    }

    private fun done(template: String, values: Map<String, String>): EditorHostToolResult =
        EditorHostToolResult(BrowserAsk.fill(template, values).trim(), true)

    private fun refuse(text: String): EditorHostToolResult = EditorHostToolResult(text, false)

    private fun missing(action: String, param: String): EditorHostToolResult =
        refuse(BrowserAsk.fill(BrowserAsk.Refusal.MISSING_PARAM, mapOf("action" to action, "param" to param)))
}
