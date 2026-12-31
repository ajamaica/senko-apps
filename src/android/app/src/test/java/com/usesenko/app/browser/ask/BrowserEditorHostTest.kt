package com.usesenko.app.browser.ask

import android.content.ContextWrapper
import com.usesenko.app.R
import com.usesenko.app.browser.BrowserActionConfirmer
import com.usesenko.app.browser.BrowserBookmarkStore
import com.usesenko.app.browser.BrowserConfirmationAnswer
import com.usesenko.app.browser.BrowserConfirmationReason
import com.usesenko.app.browser.FakeBrowserConfirmer
import com.usesenko.app.browser.BrowserFillField
import com.usesenko.app.browser.BrowserHistoryStore
import com.usesenko.app.browser.BrowserUseJS
import com.usesenko.app.browser.CheckoutHold
import com.usesenko.app.ui.editor.host.DocumentRef
import com.usesenko.app.ui.editor.host.EditorDocumentCatalog
import com.usesenko.app.ui.editor.host.EditorHostToolResult
import com.usesenko.app.ui.editor.host.EditorMessageOutcome
import com.usesenko.app.ui.browser.BrowserInputResolver
import com.usesenko.app.ui.sessions.DocumentSessionRow
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.async
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.test.UnconfinedTestDispatcher
import kotlinx.coroutines.test.resetMain
import kotlinx.coroutines.test.setMain
import kotlinx.coroutines.yield
import org.json.JSONObject
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder

/** Stands in for the browser panel: records the find and zoom requests and lends a page selection. */
class FakeBrowserHostUi : BrowserHostUi {
    val finds = mutableListOf<String>()
    val zooms = mutableListOf<Int>()
    var selection: String? = null
    override fun showFind(text: String) { finds += text }
    override fun setZoom(percent: Int) { zooms += percent }
    override suspend fun pageSelection(): String? = selection
}

/** One tab without a WebView: its page is what the test sets, and scripts answer from [scripts]. */
class FakeBrowserTab(override val id: Int) : BrowserTabView {
    override var currentUrl = ""
    override var requestedUrl: String? = null
    override var title = ""
    override var isLoading = false
    val loads = mutableListOf<String>()
    var backList = mutableListOf<BrowserTabHistoryItem>()
    var forwardList = mutableListOf<BrowserTabHistoryItem>()
    var reloads = 0
    var stops = 0
    /** Script → its JSON result; null answers like a failed or late script. */
    var scripts: (String) -> String? = { null }
    val evaluated = mutableListOf<String>()

    override fun load(url: String) { loads += url; requestedUrl = url; isLoading = true }
    override fun backItem() = backList.lastOrNull()
    override fun forwardItem() = forwardList.firstOrNull()
    override fun goBack() { backList.removeLastOrNull() }
    override fun goForward() { forwardList.removeFirstOrNull() }
    override fun reload() { reloads++ }
    override fun stopLoading() { stops++; isLoading = false }
    override suspend fun evaluate(script: String, timeoutMs: Long): String? { evaluated += script; return scripts(script) }
}

/** The pool's tabs as the host reads them, like BrowserTabPool: at most [max] tabs; closing the front picks the first. */
class FakeBrowserTabs(vararg ids: Int, selected: Int, private val max: Int = 3) : BrowserTabsView {
    val list = ids.map { FakeBrowserTab(it) }.toMutableList()
    override val identity: Any = this
    override val tabs: List<BrowserTabView> get() = list.toList()
    override var selectedTabId = selected
    override var followsVisibleTab = false
    /** Allows by default (R2); tests set a declining one or watch [FakeBrowserConfirmer.asked]. */
    override var confirmer: BrowserActionConfirmer = FakeBrowserConfirmer()
    override val checkoutHold = CheckoutHold()
    val fakeConfirmer: FakeBrowserConfirmer get() = confirmer as FakeBrowserConfirmer
    var siteModes = mutableListOf<Boolean>()
    val address = MutableStateFlow("")
    override val frontAddress: StateFlow<String> get() = address
    private var nextId = (ids.maxOrNull() ?: -1) + 1

    fun tab(id: Int) = list.first { it.id == id }
    override fun select(id: Int) { if (list.any { it.id == id }) selectedTabId = id }
    override suspend fun newTab(url: String?): Int? {
        if (list.size >= max) return null
        val tab = FakeBrowserTab(nextId++)
        if (url != null) tab.load(url) else tab.currentUrl = "about:blank"
        list += tab
        selectedTabId = tab.id
        return tab.id
    }
    override suspend fun closeTab(id: Int) {
        list.removeAll { it.id == id }
        if (selectedTabId == id) selectedTabId = list.firstOrNull()?.id ?: 0
    }
    override fun setSiteMode(desktop: Boolean) { siteModes += desktop }
    /** The pool's lanes (a test holds one with [BrowserTabLanes.hold]); [busyMs] is the pool's wait. */
    var busyMs = 60_000L
    internal val lanes by lazy { com.usesenko.app.browser.BrowserTabLanes(busyMs) }
    override suspend fun inLane(id: Int, block: suspend () -> Unit): Boolean = lanes.hold(id, block) != null
}

/**
 * The Browser as a `ChatEditorHost` (spec §4.1, §4.3) on the JVM: the context note and the `senko_browser` actions on
 * [FakeBrowserTabs] (no WebView on the JVM: the page scripts' real runs are BrowserEditorHostPageTest's, an instrumented
 * test on real WebViews), stores in a temporary folder, and the closed-browser stub. iOS twin: BrowserEditorHostTests.swift.
 */
@OptIn(ExperimentalCoroutinesApi::class)
class BrowserEditorHostTest {
    @get:Rule val folder = TemporaryFolder()

    private lateinit var tabs: FakeBrowserTabs
    private lateinit var ui: FakeBrowserHostUi
    private lateinit var bookmarks: BrowserBookmarkStore
    private lateinit var history: BrowserHistoryStore
    private lateinit var host: BrowserEditorHost
    private var clears = 0
    private val english = BrowserEditorHost.Messages()

    @Before fun setUp() {
        Dispatchers.setMain(UnconfinedTestDispatcher())
        bookmarks = BrowserBookmarkStore(folder.root.resolve("bookmarks.json"))
        history = BrowserHistoryStore(folder.root.resolve("history.json"))
        tabs = FakeBrowserTabs(1, 2, selected = 2)
        ui = FakeBrowserHostUi()
        host = BrowserEditorHost(tabs, bookmarks, history, ui, english, clearSiteData = { clears++ })
    }

    @After fun tearDown() {
        host.release()
        EditorDocumentCatalog.reset()
        Dispatchers.resetMain()
    }

    private fun call(vararg args: Pair<String, Any>): EditorHostToolResult = runBlocking {
        val json = JSONObject().apply { args.forEach { (k, v) -> put(k, v) } }.toString()
        host.handle(BrowserAsk.TOOL_NAME, json)
    }

    private fun note(): List<String> = runBlocking { host.contextNote() }.split("\n")

    private fun page(id: Int, url: String, title: String) {
        tabs.tab(id).currentUrl = url
        tabs.tab(id).title = title
    }

    // Lifetime

    @Test fun followsVisibleTabWhileAttached() {
        assertTrue(tabs.followsVisibleTab)
        assertEquals(DocumentRef("browser", "home", "Browser"), host.documentRef)
        assertEquals("{\"kind\":\"browser\",\"id\":\"home\",\"name\":\"Browser\"}", BrowserEditorHost.DOCUMENT_REF.toJson())
        assertEquals(listOf(BrowserAsk.TOOL_NAME), host.tools.map { it.name })
        assertEquals(BrowserAsk.PROMPT_SECTION, host.promptSection)
        host.release()
        assertFalse(tabs.followsVisibleTab)
    }

    /** An older host released late doesn't turn following off under the newer host on the same pool. */
    @Test fun releaseKeepsANewerHostsFollowing() {
        val newer = BrowserEditorHost(tabs, bookmarks, history, ui, english)
        host.release()
        assertTrue("the newer host still follows", tabs.followsVisibleTab)
        newer.release()
        assertFalse(tabs.followsVisibleTab)
    }

    /** Made in its own frame, so nothing on the test's stack keeps it. */
    private fun unreleasedHost(): java.lang.ref.WeakReference<BrowserEditorHost> =
        java.lang.ref.WeakReference(BrowserEditorHost(tabs, bookmarks, history, FakeBrowserHostUi(), english))

    /** The panel's collector sits in the pool's long-lived flows but holds the host weakly: a missed release() leaks nothing. */
    @Test fun anUnreleasedHostCanBeCollected() {
        val ref = unreleasedHost()
        repeat(50) {
            if (ref.get() == null) return@repeat
            System.gc()
            Thread.sleep(20)
        }
        assertNull("the host was collected without release()", ref.get())
        // The collector ends at the next page change; nothing throws.
        tabs.address.value = "https://example.com/"
        assertEquals("the attached host still works", "Browsing example.com", host.state.contextLine.value)
    }

    /** Hosts read like iOS's Foundation URL.host (checked with swiftc on macOS 27, 2026-11-25). */
    @Test fun hostsReadLikeFoundation() {
        val wide = FakeBrowserTabs(1, 2, 3, 4, selected = 1)
        wide.tab(1).currentUrl = "https://my_host.example.com/x"
        wide.tab(2).currentUrl = "https://www.example.com/a b"
        wide.tab(3).currentUrl = "https://[::1]:8080/x"
        wide.tab(4).currentUrl = "https://user:pw@www.Example.COM:8443/p"
        val lenient = BrowserEditorHost(wide, bookmarks, history, ui, english)
        assertEquals(
            "Open tabs (4): 1 my_host.example.com, 2 example.com, 3 ::1, 4 Example.COM",
            runBlocking { lenient.contextNote() }.split("\n")[1],
        )
        lenient.release()
    }

    /** The engine holds the host for its run's end: a message that starts or ends after the release is a no-op. */
    @Test fun messageAfterReleaseIsSafe() {
        host.release()
        host.release()
        host.beginMessage()
        host.endMessage(EditorMessageOutcome.COMPLETED)
        host.endMessage(EditorMessageOutcome.STOPPED)
        val result = call("action" to "list_tabs")
        assertEquals(BrowserAsk.Refusal.CLOSED, result.text)
        assertFalse(result.success)
        assertEquals(listOf(BrowserAsk.Note.CLOSED), note())
        assertFalse(tabs.followsVisibleTab)
    }

    // Context note

    @Test fun contextNoteNamesCurrentFrontTab() {
        page(1, "https://example.com/one", "One")
        page(2, "https://www.senko.dev/two", "Two")
        var lines = note()
        assertEquals("Front tab 2: Two — https://www.senko.dev/two", lines[0])
        assertEquals("Open tabs (2): 1 example.com, 2 senko.dev", lines[1])

        // The user switched tabs between messages: the note follows.
        tabs.selectedTabId = 1
        lines = note()
        assertTrue(lines[0], lines[0].startsWith("Front tab 1:"))
        assertEquals("Browsing example.com", host.state.contextLine.value)
    }

    @Test fun contextLineFollowsTheFrontPage() {
        tabs.address.value = "https://www.example.org/x"
        assertEquals("Browsing example.org", host.state.contextLine.value)
        tabs.address.value = "about:blank"
        assertEquals("", host.state.contextLine.value)
        val localized = BrowserEditorHost(tabs, bookmarks, history, ui, BrowserEditorHost.Messages(browsing = { "Navegando $it" }))
        tabs.address.value = "https://example.com/"
        assertEquals("Navegando example.com", localized.state.contextLine.value)
        localized.release()
    }

    @Test fun contextNoteSelectionIsCapped() {
        page(2, "https://example.com/", "")
        ui.selection = "  " + "a".repeat(600) + "\n"
        val lines = note()
        assertEquals("an empty title falls back to the host", "Front tab 2: example.com — https://example.com/", lines[0])
        assertEquals("Selected on the page: \"${"a".repeat(500)}\"", lines.last())
        assertEquals("front, tabs, selection", 3, lines.size)
        ui.selection = " \n "
        assertEquals("whitespace only: no selection line", 2, note().size)
    }

    @Test fun blankTabsShowAboutBlankAndNoFrontWithoutSelection() {
        var lines = note()
        assertEquals("Front tab 2: about:blank — about:blank", lines[0])
        assertEquals("Open tabs (2): 1 about:blank, 2 about:blank", lines[1])
        tabs.selectedTabId = 7
        lines = note()
        assertEquals("no front line when no tab is selected", listOf("Open tabs (2): 1 about:blank, 2 about:blank"), lines)
    }

    @Test fun loadingFrontUsesTheAddressItIsLoading() {
        tabs.tab(2).load("https://example.com/next")
        assertEquals("Front tab 2: example.com — https://example.com/next (loading)", note()[0])
    }

    @Test fun tabsListStopsAtTheCap() {
        val many = FakeBrowserTabs(*IntArray(12) { it }, selected = 0, max = 20)
        val wide = BrowserEditorHost(many, bookmarks, history, ui, english)
        val line = runBlocking { wide.contextNote() }.split("\n")[1]
        assertEquals("Open tabs (12): " + (0 until 10).joinToString(", ") { "$it about:blank" } + ", …", line)
        wide.release()
    }

    @Test fun noteFormLineComesFromThePageScript() {
        page(2, "https://example.com/", "Example")
        tabs.tab(2).scripts = { if (it == BrowserUseJS.hasForm()) "{\"form\":true}" else null }
        assertEquals(listOf("Front tab 2: Example — https://example.com/", "Open tabs (2): 1 about:blank, 2 example.com", BrowserAsk.Note.FORM), note())
        tabs.tab(2).scripts = { "{\"form\":false}" }
        assertFalse(note().contains(BrowserAsk.Note.FORM))
        tabs.tab(2).scripts = { null }
        assertFalse("a failed or late check: no form line", note().contains(BrowserAsk.Note.FORM))
        assertTrue(tabs.tab(2).evaluated.isNotEmpty())
    }

    // Tabs

    @Test fun closeTabDefaultsToFront() {
        page(1, "https://example.com/", "Example")
        val result = call("action" to "close_tab")
        assertTrue(result.text, result.success)
        assertEquals(listOf(1), tabs.list.map { it.id })
        assertEquals("Closed tab 2. Front tab is now 1: Example.", result.text)

        assertEquals("Closed tab 1. No tabs are open.", call("action" to "close_tab", "id" to 1).text)
        val missing = call("action" to "close_tab", "id" to 9)
        assertEquals(BrowserAsk.Refusal.NO_SUCH_TAB, missing.text)
        assertFalse(missing.success)
    }

    /** Review Focus #3: the user switched tabs since the last message; "close this" closes the new front tab. */
    @Test fun closeTabFollowsSwitchedFront() {
        page(2, "https://example.com/two", "Two")
        assertTrue(note()[0].startsWith("Front tab 2:"))
        tabs.selectedTabId = 1
        val result = call("action" to "close_tab")
        assertEquals(listOf(2), tabs.list.map { it.id })
        assertEquals("Closed tab 1. Front tab is now 2: Two.", result.text)
    }

    @Test fun poolFailuresUseContractRefusals() {
        runBlocking { tabs.newTab(null) }
        tabs.selectedTabId = 2
        val full = call("action" to "new_tab", "url" to "example.com")
        assertEquals(BrowserAsk.Refusal.TOO_MANY_TABS, full.text)
        assertFalse(full.success)
        bookmarks.add("https://example.com/", "Example")
        val inNew = call("action" to "open_favorite", "url" to "https://example.com/", "new_tab" to true)
        assertEquals(BrowserAsk.Refusal.TOO_MANY_TABS, inNew.text)
        assertEquals("Nothing matched https://nope.example/.", call("action" to "open_favorite", "url" to "https://nope.example/", "new_tab" to true).text)
        assertEquals("Tab 2 has no earlier page.", call("action" to "back").text)
        assertEquals("Tab 2 has no later page.", call("action" to "forward").text)
    }

    @Test fun closeOtherTabsKeepsFront() {
        page(2, "https://example.com/", "Example")
        val result = call("action" to "close_other_tabs")
        assertTrue(result.text, result.success)
        assertEquals(listOf(2), tabs.list.map { it.id })
        assertEquals(2, tabs.selectedTabId)
        assertEquals("Closed 1 other tabs. Front tab is 2: Example.", result.text)
        assertEquals(listOf<BrowserConfirmationReason>(BrowserConfirmationReason.CloseOtherTabs(1)), tabs.fakeConfirmer.asked.toList())
    }

    @Test fun closeOtherTabsDeclinedClosesNothing() {
        tabs.confirmer = FakeBrowserConfirmer(BrowserConfirmationAnswer.DECLINED)
        val result = call("action" to "close_other_tabs")
        assertEquals(EditorHostToolResult(BrowserAsk.Outcome.DECLINED, false), result)
        assertEquals(listOf(1, 2), tabs.list.map { it.id })
        tabs.confirmer = FakeBrowserConfirmer(BrowserConfirmationAnswer.UNANSWERED)
        assertEquals(EditorHostToolResult(BrowserAsk.Outcome.UNANSWERED, false), call("action" to "close_other_tabs"))
        assertEquals(listOf(1, 2), tabs.list.map { it.id })
    }

    @Test fun closeOtherTabsAloneDoesNotAsk() {
        tabs.list.removeAll { it.id == 1 }
        tabs.confirmer = FakeBrowserConfirmer(BrowserConfirmationAnswer.DECLINED)
        assertTrue(call("action" to "close_other_tabs").success)
        assertTrue(tabs.fakeConfirmer.asked.isEmpty())
    }

    /** M1: the tabs changed under the card, so it asks once more for what is open now, then closes exactly that. */
    @Test fun closeOtherTabsAsksAgainWhenTabsChange() {
        var asks = 0
        tabs.fakeConfirmer.whileShown = { if (asks++ == 0) tabs.newTab("https://new.example/"); tabs.select(2) }
        val result = call("action" to "close_other_tabs")
        assertTrue(result.text, result.success)
        assertEquals(
            listOf<BrowserConfirmationReason>(BrowserConfirmationReason.CloseOtherTabs(1), BrowserConfirmationReason.CloseOtherTabs(2)),
            tabs.fakeConfirmer.asked.toList(),
        )
        assertEquals(listOf(2), tabs.list.map { it.id })
        assertTrue(result.text, result.text.startsWith("Closed 2 other tabs."))
    }

    /** M1: a second change while the second card was up is declined; nothing closes. */
    @Test fun closeOtherTabsDeclinesAfterSecondChange() {
        // The user opens a tab under the first card and closes one under the second.
        tabs.fakeConfirmer.whileShown = { if (tabs.list.size < 3) tabs.newTab(null) else tabs.closeTab(1); tabs.select(2) }
        assertEquals(EditorHostToolResult(BrowserAsk.Outcome.DECLINED, false), call("action" to "close_other_tabs"))
        assertEquals(2, tabs.fakeConfirmer.asked.size)
        assertEquals("Senko closed nothing", listOf(2, 3), tabs.list.map { it.id })
    }

    @Test fun switchAndListTabs() {
        page(1, "https://example.com/", "Example")
        assertEquals("Switched to tab 1: Example.", call("action" to "switch_tab", "id" to "1").text)
        assertEquals(1, tabs.selectedTabId)
        assertEquals("switch_tab needs id.", call("action" to "switch_tab").text)
        assertEquals(BrowserAsk.Refusal.NO_SUCH_TAB, call("action" to "switch_tab", "id" to 9).text)
        tabs.tab(2).load("https://senko.dev/")
        val list = call("action" to "list_tabs")
        assertEquals(
            "2 open tabs. Front tab 1.\nTab 1: Example — https://example.com/\nTab 2: senko.dev — https://senko.dev/ (loading)",
            list.text,
        )
    }

    @Test fun newTabOpensBlankOrTheAddress() {
        tabs.list.removeAll { it.id == 1 }
        assertEquals("Opened tab 3: about:blank.", call("action" to "new_tab").text)
        assertEquals(3, tabs.selectedTabId)
        assertEquals("Opened tab 4: example.com.", call("action" to "new_tab", "url" to "example.com").text)
        assertEquals(listOf("https://example.com"), tabs.tab(4).loads)
    }

    // Navigation

    @Test fun openResolvesQueryLikeAddressBar() {
        val search = call("action" to "open", "url_or_query" to "senko browser")
        assertTrue(search.text, search.success)
        val expected = BrowserInputResolver.searchURL("senko browser")
        assertEquals(listOf(expected), tabs.tab(2).loads)
        assertEquals("Opened $expected in tab 2: google.com.", search.text)

        call("action" to "open", "url_or_query" to "example.com")
        assertEquals("https://example.com", tabs.tab(2).loads.last())
        assertTrue("only the front tab navigates", tabs.tab(1).loads.isEmpty())

        assertEquals("open needs url_or_query.", call("action" to "open").text)
        tabs.list.clear()
        assertEquals("no tab open: open makes one", "Opened https://example.com in tab 3: example.com.", call("action" to "open", "url_or_query" to "example.com").text)
    }

    @Test fun backForwardReloadStop() {
        val tab = tabs.tab(2)
        tab.backList += BrowserTabHistoryItem("https://example.com/a", "A")
        tab.forwardList += BrowserTabHistoryItem("https://www.example.com/b", "")
        assertEquals("Went back to https://example.com/a in tab 2: A.", call("action" to "back").text)
        assertEquals("Went forward to https://www.example.com/b in tab 2: example.com.", call("action" to "forward").text)
        page(2, "https://example.com/", "Example")
        assertEquals("Reloaded tab 2: Example.", call("action" to "reload").text)
        assertEquals(1, tab.reloads)
        assertEquals("Stopped loading tab 2.", call("action" to "stop").text)
        assertEquals(1, tab.stops)
        tabs.list.clear()
        assertEquals(BrowserAsk.Refusal.NO_SUCH_TAB, call("action" to "reload").text)
    }

    // Favorites and history

    @Test fun favoritesRoundTrip() {
        page(2, "https://example.com/a", "Example A")
        assertEquals("Added Example A (https://example.com/a) to favorites.", call("action" to "add_favorite").text)
        assertEquals(listOf("https://example.com/a"), bookmarks.bookmarks.value.map { it.url })

        val list = call("action" to "list_favorites")
        assertEquals("1 favorites.\nExample A — https://example.com/a", list.text)

        assertEquals("add_favorite takes an address, not search words", BrowserAsk.Refusal.BAD_URL, call("action" to "add_favorite", "url" to "my favourite recipes").text)
        assertEquals("Added Org (https://example.org) to favorites.", call("action" to "add_favorite", "url" to "example.org", "title" to "Org").text)
        assertEquals("Removed https://example.org from favorites.", call("action" to "remove_favorite", "url" to "https://example.org/").text)

        assertEquals("Nothing matched https://nope.example/.", call("action" to "remove_favorite", "url" to "https://nope.example/").text)
        assertEquals("Removed https://example.com/a from favorites.", call("action" to "remove_favorite", "url" to "https://example.com/a").text)
        assertTrue(bookmarks.bookmarks.value.isEmpty())
        assertEquals("an empty list leaves no trailing newline", "0 favorites.", call("action" to "list_favorites").text)
        page(2, "about:blank", "")
        assertEquals("add_favorite needs url.", call("action" to "add_favorite").text)
    }

    @Test fun openFavoriteUsesTheStoredTitle() {
        bookmarks.add("https://example.com/a", "Example A")
        assertEquals("Opened favorite https://example.com/a in tab 2: Example A.", call("action" to "open_favorite", "url" to "example.com/a").text)
        assertEquals(listOf("https://example.com/a"), tabs.tab(2).loads)
        assertEquals("open_favorite needs url.", call("action" to "open_favorite").text)
    }

    @Test fun favoritesListStopsAtTheCap() {
        repeat(25) { bookmarks.add("https://example.com/$it", "Page $it") }
        val lines = call("action" to "list_favorites").text.split("\n")
        assertEquals("25 favorites.", lines[0])
        assertEquals(21, lines.size)
        assertEquals("newest first", "Page 24 — https://example.com/24", lines[1])
    }

    @Test fun searchHistory() {
        history.record("https://example.com/recipes", "Pasta recipes")
        history.record("https://news.example.org/", "Morning news")
        assertEquals(listOf("Pasta recipes"), history.search("pasta", null).map { it.title })
        assertEquals(listOf("Morning news"), history.search("NEWS example", 1).map { it.title })

        assertEquals("1 history matches.\nPasta recipes — https://example.com/recipes", call("action" to "search_history", "query" to "pasta").text)
        assertEquals("search_history needs query.", call("action" to "search_history").text)

        assertEquals("Opened https://news.example.org/ from history in tab 2: Morning news.", call("action" to "open_history", "url" to "news.example.org").text)
        assertEquals("Nothing matched https://nope.example/.", call("action" to "open_history", "url" to "https://nope.example/").text)
        assertEquals("open_history needs url.", call("action" to "open_history").text)
    }

    @Test fun historyEntriesFlowFollowsRecordAndClear() {
        history.record("https://example.com/", "Example")
        assertEquals(listOf("https://example.com/"), history.entriesFlow.value.map { it.url })
        assertEquals("Cleared the browsing history.", call("action" to "clear_history").text)
        assertTrue(history.entriesFlow.value.isEmpty())
        assertEquals(listOf<BrowserConfirmationReason>(BrowserConfirmationReason.ClearHistory), tabs.fakeConfirmer.asked.toList())
    }

    @Test fun clearHistoryDeclinedKeepsHistory() {
        history.record("https://example.com/", "Example")
        tabs.confirmer = FakeBrowserConfirmer(BrowserConfirmationAnswer.DECLINED)
        assertEquals(EditorHostToolResult(BrowserAsk.Outcome.DECLINED, false), call("action" to "clear_history"))
        assertEquals(listOf("https://example.com/"), history.entriesFlow.value.map { it.url })
    }

    /** Minor 5: an Allow that lands after the run stopped clears and closes nothing. */
    @Test fun allowAfterStopDoesNothing() {
        history.record("https://example.com/", "Example")
        tabs.fakeConfirmer.whileShown = { kotlin.coroutines.coroutineContext[kotlinx.coroutines.Job]?.cancel() }
        for (action in listOf("clear_history", "clear_browsing_data", "close_other_tabs")) {
            val result = runBlocking {
                val call = async { host.handle(BrowserAsk.TOOL_NAME, "{\"action\":\"$action\"}") }
                runCatching { call.await() }
            }
            result.getOrNull()?.let { assertEquals(action, EditorHostToolResult(BrowserAsk.Outcome.UNANSWERED, false), it) }
        }
        assertEquals(listOf("https://example.com/"), history.entriesFlow.value.map { it.url })
        assertEquals(0, clears)
        assertEquals(listOf(1, 2), tabs.list.map { it.id })
    }

    @Test fun clearBrowsingDataDeclinedKeepsEverything() {
        history.record("https://example.com/", "Example")
        tabs.confirmer = FakeBrowserConfirmer(BrowserConfirmationAnswer.UNANSWERED)
        assertEquals(EditorHostToolResult(BrowserAsk.Outcome.UNANSWERED, false), call("action" to "clear_browsing_data"))
        tabs.confirmer = FakeBrowserConfirmer(BrowserConfirmationAnswer.DECLINED)
        assertEquals(EditorHostToolResult(BrowserAsk.Outcome.DECLINED, false), call("action" to "clear_browsing_data"))
        assertEquals(0, clears)
        assertEquals(listOf("https://example.com/"), history.entriesFlow.value.map { it.url })
    }

    /** I2: Senko opens web pages only; a javascript:, file: or other address is refused, the stored ones too. */
    @Test fun nonWebAddressesAreRefused() {
        for (address in listOf("javascript://x%0Aalert(1)", "JavaScript://x%0Aalert(1)", "file:///etc/passwd", "about:blank", "intent://x#Intent;end", "content://media/x")) {
            assertEquals(address, EditorHostToolResult(BrowserAsk.Refusal.BAD_URL, false), call("action" to "open", "url_or_query" to address))
            assertEquals(address, EditorHostToolResult(BrowserAsk.Refusal.BAD_URL, false), call("action" to "new_tab", "url" to address))
        }
        bookmarks.add("javascript:alert(1)", "Bad")
        assertEquals(EditorHostToolResult(BrowserAsk.Refusal.BAD_URL, false), call("action" to "open_favorite", "url" to "javascript:alert(1)"))
        // A text without "://" is search words, so it opens a search, never runs: the resolver is unchanged.
        assertTrue(call("action" to "open", "url_or_query" to "javascript:alert(1)").text.contains("google.com/search?q=javascript"))
        tabs.tab(2).loads.clear()
        history.record("file:///sdcard/x.html", "Local")
        assertEquals(EditorHostToolResult(BrowserAsk.Refusal.BAD_URL, false), call("action" to "open_history", "url" to "file:///sdcard/x.html"))
        assertTrue("nothing loaded", tabs.list.all { it.loads.isEmpty() })
        assertEquals("no tab opened", listOf(1, 2), tabs.list.map { it.id })
        assertTrue("http and https still open", call("action" to "open", "url_or_query" to "HTTP://example.com/").success)
    }

    // Page

    @Test fun findAndZoomGoToUi() {
        assertEquals("Found 0 matches for \"hello\" on the page.", call("action" to "find", "text" to "hello").text)
        assertEquals(listOf("hello"), ui.finds)
        tabs.tab(2).scripts = { if (it == BrowserUseJS.findCount("hello")) "{\"count\":3}" else null }
        assertEquals("Found 3 matches for \"hello\" on the page.", call("action" to "find", "text" to "hello").text)
        assertEquals("find needs text.", call("action" to "find").text)

        assertEquals("Set zoom to 150% on tab 2.", call("action" to "zoom", "percent" to 150).text)
        assertEquals(listOf(150), ui.zooms)
    }

    @Test fun zoomOutOfRangeRefuses() {
        for (args in listOf(arrayOf<Pair<String, Any>>("action" to "zoom", "percent" to 20), arrayOf("action" to "zoom"))) {
            val result = call(*args)
            assertEquals(BrowserAsk.Refusal.ZOOM_RANGE, result.text)
            assertFalse(result.success)
        }
        assertEquals(emptyList<Int>(), ui.zooms)
    }

    /** results `_fillFormRule`: the host runs the fill script on the front tab and words its per-field results. */
    @Test fun fillFormResultLines() {
        val fields = listOf(
            BrowserFillField("Email", "ada@example.com"), BrowserFillField("Password", "x"),
            BrowserFillField("Card number", "4242"), BrowserFillField("Phone", "555"),
        )
        val script = BrowserUseJS.fillFormScript(fields)
        tabs.tab(2).scripts = {
            if (it == script) {
                "{\"results\":[{\"field\":\"Email\",\"result\":\"filled\",\"value\":\"ada@example.com\"}," +
                    "{\"field\":\"Password\",\"result\":\"passwordField\"},{\"field\":\"Card number\",\"result\":\"paymentField\"}," +
                    "{\"field\":\"Phone\",\"result\":\"notFound\"}]}"
            } else null
        }
        val json = "[{\"field\":\"Email\",\"value\":\"ada@example.com\"},{\"field\":\"Password\",\"value\":\"x\"}," +
            "{\"field\":\"Card number\",\"value\":\"4242\"},{\"field\":\"Phone\",\"value\":\"555\"}]"
        val result = call("action" to "fill_form", "fields" to json)
        assertTrue(result.success)
        assertEquals(
            "Filled 1 fields: Email. Not submitted.\n" +
                "Not filled: Password is a password field, which I can't fill. Ask the user to type it. " +
                "Card number is a payment card field, which I can't fill. Ask the user to enter them. No field matched Phone.",
            result.text,
        )
        assertEquals(listOf(script), tabs.tab(2).evaluated)

        tabs.tab(2).scripts = { "{\"results\":[{\"field\":\"A\",\"result\":\"filled\",\"value\":\"1\"},{\"field\":\"B\",\"result\":\"filled\",\"value\":\"2\"}]}" }
        val two = call("action" to "fill_form", "fields" to org.json.JSONArray("[{\"field\":\"A\",\"value\":\"1\"},{\"field\":\"B\",\"value\":2}]"))
        assertEquals("Filled 2 fields: A, B. Not submitted.", two.text)
        assertEquals(BrowserUseJS.fillFormScript(listOf(BrowserFillField("A", "1"), BrowserFillField("B", "2"))), tabs.tab(2).evaluated.last())
    }

    /** No answer from the page (a failed or late script): every field counts as not found, and nothing is filled. */
    @Test fun fillFormWithoutAnswerFindsNothing() {
        tabs.tab(2).scripts = { null }
        val result = call("action" to "fill_form", "fields" to "[{\"field\":\"Phone\",\"value\":\"555\"}]")
        assertFalse(result.success)
        assertEquals("Filled 0 fields: . Not submitted.\nNot filled: No field matched Phone.", result.text)
    }

    private fun fillArgs(value: String): String =
        JSONObject().put("action", "fill_form").put("fields", "[{\"field\":\"email\",\"value\":\"$value\"}]").toString()

    /**
     * Final review I2: fill_form runs in the tab's lane, so it waits behind a Senko action holding the tab (one whose card
     * is up) instead of changing that form's fields under the card.
     */
    @Test fun fillFormWaitsBehindAHeldLane() = runBlocking<Unit> {
        val fields = listOf(BrowserFillField("email", "ada@example.com"))
        val script = BrowserUseJS.fillFormScript(fields)
        tabs.tab(2).scripts = { if (it == script) "{\"results\":[{\"field\":\"email\",\"result\":\"filled\",\"value\":\"ada@example.com\"}]}" else null }
        val holding = CompletableDeferred<Unit>()
        val release = CompletableDeferred<Unit>()
        val holder = async { tabs.lanes.hold(2) { holding.complete(Unit); release.await() } }
        holding.await()
        val fill = async { host.handle(BrowserAsk.TOOL_NAME, fillArgs("ada@example.com")) }
        kotlinx.coroutines.delay(300)
        assertFalse("the fill waits while the tab is held", fill.isCompleted)
        assertFalse("the fill script hasn't run", script in tabs.tab(2).evaluated)
        release.complete(Unit)
        holder.await()
        val result = fill.await()
        assertEquals("Filled 1 fields: email. Not submitted.", result.text)
        assertEquals(listOf(script), tabs.tab(2).evaluated.filter { it == script })
    }

    /** A tab still busy after the lane's wait: like a page that didn't answer, every field is not found and nothing runs. */
    @Test fun fillFormOnABusyTabFindsNothing() = runBlocking<Unit> {
        val busy = FakeBrowserTabs(1, 2, selected = 2).apply { busyMs = 100 }
        val other = BrowserEditorHost(busy, bookmarks, history, ui, english)
        try {
            busy.tab(2).scripts = { "{\"results\":[{\"field\":\"email\",\"result\":\"filled\",\"value\":\"x\"}]}" }
            val release = CompletableDeferred<Unit>()
            val holding = CompletableDeferred<Unit>()
            val holder = async { busy.lanes.hold(2) { holding.complete(Unit); release.await() } }
            holding.await()
            val result = other.handle(BrowserAsk.TOOL_NAME, fillArgs("x"))
            assertEquals("Filled 0 fields: . Not submitted.\nNot filled: No field matched email.", result.text)
            assertTrue("no fill script ran", busy.tab(2).evaluated.none { it.contains("fillOne") })
            release.complete(Unit)
            holder.await()
        } finally {
            other.release()
        }
    }

    // A closed panel changes nothing

    /** A fill_form waiting behind a held lane, then the panel closes, then the lane opens: the closed answer, nothing filled. */
    @Test fun fillFormReleasedWhileWaitingFillsNothing() = runBlocking<Unit> {
        val fields = listOf(BrowserFillField("email", "ada@example.com"))
        val script = BrowserUseJS.fillFormScript(fields)
        tabs.tab(2).scripts = { if (it == script) "{\"results\":[{\"field\":\"email\",\"result\":\"filled\",\"value\":\"ada@example.com\"}]}" else null }
        val holding = CompletableDeferred<Unit>()
        val release = CompletableDeferred<Unit>()
        val holder = async { tabs.lanes.hold(2) { holding.complete(Unit); release.await() } }
        holding.await()
        val fill = async { host.handle(BrowserAsk.TOOL_NAME, fillArgs("ada@example.com")) }
        kotlinx.coroutines.delay(200)
        host.release()
        release.complete(Unit)
        holder.await()
        assertEquals(EditorHostToolResult(BrowserAsk.Refusal.CLOSED, false), fill.await())
        assertFalse("the fill script never ran", script in tabs.tab(2).evaluated)
    }

    /** clear_history, clear_browsing_data and close_other_tabs with the card up, then the panel closes, then Allow: closed, nothing changes. */
    @Test fun allowAfterReleaseChangesNothing() {
        history.record("https://example.com/", "Example")
        for (action in listOf("clear_history", "clear_browsing_data", "close_other_tabs")) {
            val shown = FakeBrowserConfirmer(BrowserConfirmationAnswer.ALLOWED)
            val attached = BrowserEditorHost(tabs, bookmarks, history, ui, english, clearSiteData = { clears++ })
            shown.whileShown = { attached.release() }
            tabs.confirmer = shown
            val result = runBlocking { attached.handle(BrowserAsk.TOOL_NAME, "{\"action\":\"$action\"}") }
            assertEquals(action, EditorHostToolResult(BrowserAsk.Refusal.CLOSED, false), result)
            assertEquals(action, 1, shown.asked.size)
        }
        assertEquals(listOf("https://example.com/"), history.entriesFlow.value.map { it.url })
        assertEquals(0, clears)
        assertEquals(listOf(1, 2), tabs.list.map { it.id })
    }

    @Test fun fillFormBadFields() {
        for (fields in listOf<Any>("[]", "not json", "{\"field\":\"a\"}", org.json.JSONArray(), org.json.JSONArray("[{\"value\":\"x\"}]"), 3)) {
            val result = call("action" to "fill_form", "fields" to fields)
            assertEquals(fields.toString(), BrowserAsk.Refusal.BAD_FIELDS, result.text)
            assertFalse(result.success)
        }
        assertEquals(BrowserAsk.Refusal.BAD_FIELDS, call("action" to "fill_form").text)
        assertTrue("no script ran", tabs.tab(2).evaluated.none { it != BrowserUseJS.hasForm() })
    }

    @Test fun fillFormWithoutTabsRefuses() {
        runBlocking { tabs.closeTab(1); tabs.closeTab(2) }
        assertEquals(BrowserAsk.Refusal.NO_SUCH_TAB, call("action" to "fill_form", "fields" to "[{\"field\":\"a\",\"value\":\"b\"}]").text)
    }

    @Test fun unknownActionRefuses() {
        for (args in listOf(arrayOf<Pair<String, Any>>("action" to "dance"), arrayOf())) {
            val result = call(*args)
            assertEquals(BrowserAsk.Refusal.UNKNOWN_ACTION, result.text)
            assertFalse(result.success)
        }
        val other = runBlocking { host.handle("senko_docs_edit", "{\"action\":\"list_tabs\"}") }
        assertEquals(BrowserAsk.Refusal.UNKNOWN_ACTION, other.text)
        val broken = runBlocking { host.handle(BrowserAsk.TOOL_NAME, "not json") }
        assertEquals(BrowserAsk.Refusal.UNKNOWN_ACTION, broken.text)
    }

    @Test fun siteModeSwitchesAllTabs() {
        assertEquals("Switched all tabs to desktop sites and reloaded them.", call("action" to "set_site_mode", "mode" to "desktop").text)
        assertEquals("Switched all tabs to mobile sites and reloaded them.", call("action" to "set_site_mode", "mode" to "mobile").text)
        assertEquals(listOf(true, false), tabs.siteModes)
        assertEquals("set_site_mode needs mode.", call("action" to "set_site_mode", "mode" to "tv").text)
        assertEquals("set_site_mode needs mode.", call("action" to "set_site_mode").text)
        assertEquals(2, tabs.siteModes.size)
    }

    @Test fun clearBrowsingDataWaitsForTheClear() = runBlocking {
        val gate = CompletableDeferred<Unit>()
        val waiting = BrowserEditorHost(tabs, bookmarks, history, ui, english, clearSiteData = { gate.await() })
        history.record("https://example.com/", "Example")
        val call = async { waiting.handle(BrowserAsk.TOOL_NAME, "{\"action\":\"clear_browsing_data\"}") }
        yield()
        assertFalse("no result before the site data is cleared", call.isCompleted)
        gate.complete(Unit)
        assertEquals("Cleared history, cookies and site data.", call.await().text)
        assertTrue(history.entriesFlow.value.isEmpty())
        assertEquals(listOf<BrowserConfirmationReason>(BrowserConfirmationReason.ClearData), tabs.fakeConfirmer.asked.toList())
        assertEquals("tabs stay open", 2, tabs.list.size)
        waiting.release()
    }

    // Checkout hold

    /** Paying on the front page: every action, and the note, says nothing of the browser until the person writes again. */
    @Test fun nothingRunsOrIsNotedDuringTheCheckoutHold() {
        page(1, "https://example.com/one", "One")
        page(2, "https://shop.example.com/pay", "Pay")
        ui.selection = "4242 4242"
        history.record("https://shop.example.com/pay", "Pay")
        tabs.checkoutHold.set()

        val held = EditorHostToolResult(CheckoutHold.NOT_RUN, false)
        assertEquals(held, call("action" to "list_tabs"))
        assertEquals(held, call("action" to "find", "text" to "card"))
        assertEquals(held, call("action" to "fill_form", "fields" to "[{\"field\":\"Name\",\"value\":\"A\"}]"))
        assertEquals(held, call("action" to "switch_tab", "id" to 1))
        assertEquals(held, call("action" to "reload"))
        assertEquals(held, call("action" to "close_other_tabs"))
        assertEquals(held, call("action" to "add_favorite"))
        assertEquals(held, call("action" to "search_history", "query" to "pay"))
        assertEquals("", runBlocking { host.contextNote() })
        assertEquals("the page was never asked anything", emptyList<String>(), tabs.tab(2).evaluated)
        assertEquals(0, tabs.tab(2).reloads)
        assertEquals(2, tabs.selectedTabId)
        assertEquals("no card over the page", emptyList<BrowserConfirmationReason>(), tabs.fakeConfirmer.asked.toList())

        tabs.checkoutHold.tap?.end()
        assertEquals("Front tab 2: Pay — https://shop.example.com/pay", note()[0])
        assertTrue(call("action" to "reload").success)
        assertEquals(1, tabs.tab(2).reloads)
    }

    /** A fill waiting for the tab when the person taps "Pay in browser" doesn't fill the page they pay on. */
    @Test fun aFillWaitingAtTheTapFillsNothing() = runBlocking {
        val gate = CompletableDeferred<Unit>()
        val ahead = async { tabs.lanes.hold(2) { gate.await() } }
        yield()
        val fill = async { host.handle(BrowserAsk.TOOL_NAME, "{\"action\":\"fill_form\",\"fields\":[{\"field\":\"Name\",\"value\":\"A\"}]}") }
        yield()
        assertFalse(fill.isCompleted)
        tabs.checkoutHold.set()
        gate.complete(Unit)
        ahead.await()
        assertEquals(EditorHostToolResult(CheckoutHold.NOT_RUN, false), fill.await())
        assertEquals(emptyList<String>(), tabs.tab(2).evaluated)
    }

    /** A fill that was running at the tap was done: its result is withheld, not called "Not run". */
    @Test fun aFillRunningAtTheTapSaysItsResultIsLeftOut() {
        tabs.tab(2).scripts = { tabs.checkoutHold.set(); null }
        assertEquals(EditorHostToolResult(CheckoutHold.LEFT_OUT, false),
            call("action" to "fill_form", "fields" to "[{\"field\":\"Name\",\"value\":\"A\"}]"))
        assertEquals(1, tabs.tab(2).evaluated.size)
    }

    /** The other tabs stay when the person taps "Pay in browser" while the close card waits. */
    @Test fun closingOtherTabsStopsAtTheTap() {
        tabs.confirmer = BrowserActionConfirmer { tabs.checkoutHold.set(); BrowserConfirmationAnswer.ALLOWED }
        assertEquals(EditorHostToolResult(CheckoutHold.NOT_RUN, false), call("action" to "close_other_tabs"))
        assertEquals(listOf(1, 2), tabs.list.map { it.id })
    }

    // Chat list

    @Test fun stubWhenClosed() {
        EditorDocumentCatalog.reset()
        var opened = 0
        BrowserEditorDocuments.register { _ -> opened++; true }
        assertEquals(listOf(BrowserAsk.TOOL_NAME), EditorDocumentCatalog.stubTools("browser").map { it.name })
        assertEquals(BrowserAsk.Refusal.CLOSED, EditorDocumentCatalog.stubText(BrowserAsk.TOOL_NAME))
        assertNull(EditorDocumentCatalog.stubText("senko_docs_edit"))
        val context = ContextWrapper(null)
        assertTrue(EditorDocumentCatalog.open(context, BrowserEditorHost.DOCUMENT_REF))
        assertFalse(EditorDocumentCatalog.open(context, DocumentRef("browser", "other", "Browser")))
        assertEquals(1, opened)
        assertEquals(R.drawable.home_browser, DocumentSessionRow.icon("browser"))
        assertEquals(R.string.document_app_browser, DocumentSessionRow.appNameRes("browser"))
    }
}
