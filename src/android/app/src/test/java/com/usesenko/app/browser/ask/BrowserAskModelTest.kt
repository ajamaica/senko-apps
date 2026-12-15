package com.usesenko.app.browser.ask

import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.CancelPresentation
import androidx.compose.material.icons.outlined.EditNote
import androidx.compose.material.icons.outlined.FindInPage
import androidx.compose.material.icons.outlined.StarBorder
import androidx.compose.material.icons.outlined.Summarize
import com.usesenko.app.browser.BrowserBookmarkStore
import com.usesenko.app.browser.BrowserHistoryStore
import com.usesenko.app.browser.BrowserTabPool
import com.usesenko.app.browser.BrowserUseJS
import com.usesenko.app.data.model.LLMMessage
import com.usesenko.app.ui.chat.ChatMessage
import com.usesenko.app.ui.chat.ChatViewModel
import com.usesenko.app.ui.chat.ChatVmHarness
import com.usesenko.app.ui.chat.EditorAttachMode
import com.usesenko.app.ui.chat.editorAttachMode
import com.usesenko.app.ui.chat.editorHost
import com.usesenko.app.ui.chat.isEmbedded
import java.util.UUID
import androidx.lifecycle.ViewModel
import androidx.lifecycle.ViewModelProvider
import com.usesenko.app.ui.chat.ChatViewModelStore
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.launch
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.delay
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.withTimeout
import kotlinx.coroutines.test.UnconfinedTestDispatcher
import kotlinx.coroutines.test.resetMain
import kotlinx.coroutines.test.setMain
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertSame
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder

/**
 * Ask Senko in the Browser (spec 2026-11-25 §4.2, §4.5, §4.6): the panel's model on a harness chat. The Home browser
 * lends its pool to the Browser chat while the panel is open and takes it back on close; a chat-opened browser only
 * lends its tools to that chat, whose run outlives the panel (Review Focus #1); a Browser chat that runs with the
 * browser closed uses its own hidden pool (Review Focus #2); the empty-state suggestions follow the page.
 * iOS twin: BrowserAskModelTests.swift.
 */
@OptIn(ExperimentalCoroutinesApi::class)
class BrowserAskModelTest {
    @get:Rule val folder = TemporaryFolder()

    private lateinit var scope: CoroutineScope
    private lateinit var tabs: FakeBrowserTabs
    private lateinit var bookmarks: BrowserBookmarkStore
    private lateinit var history: BrowserHistoryStore
    private lateinit var own: BrowserTabPool
    private lateinit var pool: BrowserTabPool
    private lateinit var vm: ChatViewModel
    private val models = mutableListOf<BrowserAskModel>()
    private val english = BrowserEditorHost.Messages()
    private var loads = 0

    @Before fun setUp() {
        Dispatchers.setMain(UnconfinedTestDispatcher())
        scope = CoroutineScope(SupervisorJob() + Dispatchers.Main)
        bookmarks = BrowserBookmarkStore(folder.root.resolve("bookmarks.json"))
        history = BrowserHistoryStore(folder.root.resolve("history.json"))
        tabs = FakeBrowserTabs(1, selected = 1)
        own = pool()
        pool = pool()
        vm = vm(own)
    }

    @After fun tearDown() {
        models.forEach { it.close() }
        scope.cancel()
        Dispatchers.resetMain()
    }

    private fun pool(): BrowserTabPool {
        val p = ChatVmHarness.allocate(BrowserTabPool::class.java)
        val state = MutableStateFlow(emptyList<BrowserTabPool.Tab>())
        ChatVmHarness.set(p, "tabState", state)
        ChatVmHarness.set(p, "tabs", state)
        ChatVmHarness.set(p, "selection", MutableStateFlow(0))
        return p
    }

    /** A chat whose own pool already exists, with the composer and turn state a send and a detach read. */
    private fun vm(own: BrowserTabPool): ChatViewModel {
        val vm = ChatVmHarness.allocate(ChatViewModel::class.java)
        val sid = "ask-${UUID.randomUUID()}"
        ChatVmHarness.set(vm, "ownBrowserTabPool\$delegate", lazyOf(own))
        ChatVmHarness.set(vm, "_browserTabPoolRef", own)
        ChatVmHarness.set(vm, "agentHistory", mutableListOf<LLMMessage>())
        ChatVmHarness.set(vm, "_isStreaming", MutableStateFlow(false))
        ChatVmHarness.set(vm, "sessionId", sid)
        ChatVmHarness.set(vm, "realSessionId", "")
        ChatVmHarness.set(vm, "_inputText", MutableStateFlow(""))
        ChatVmHarness.set(vm, "_pendingCaret", MutableStateFlow<Int?>(null))
        ChatVmHarness.set(vm, "_messages", MutableStateFlow(emptyList<ChatMessage>()))
        ChatVmHarness.set(vm, "streamFlushStates", HashMap<String, ChatViewModel.StreamFlushState>())
        ChatVmHarness.set(vm, "_streamingById", MutableStateFlow(emptyMap<String, Any>()))
        return vm
    }

    private fun model(
        target: BrowserAskModel.Target, on: BrowserTabPool = pool, view: FakeBrowserTabs = tabs,
        lifecycle: androidx.lifecycle.Lifecycle? = null,
    ): BrowserAskModel =
        BrowserAskModel(on, target, scope,
            makeHost = { BrowserEditorHost(view, bookmarks, history, FakeBrowserHostUi(), english) },
            loadVM = { loads++; vm },
            processLifecycle = lifecycle,
        ).also { models += it }

    // Targets

    @Test fun testHomeOpenBorrowsAndCloseReturns() {
        val model = model(BrowserAskModel.Target.Home)
        runBlocking { model.open() }
        assertTrue(model.isOpen)
        assertNotNull(model.host)
        assertTrue("the Home browser's chat is the Browser document's", vm.isEmbedded)
        assertEquals(BrowserEditorHost.DOCUMENT_REF, vm.documentRef)
        assertSame("the Browser chat drives the Home tabs while the panel is open", pool, vm.browserTabPool)
        assertTrue(tabs.followsVisibleTab)

        model.close()
        assertFalse(model.isOpen)
        assertNull("the host is released and dropped", model.host)
        assertNull(model.session)
        assertFalse("the release gave the visible-tab routing back", tabs.followsVisibleTab)
        assertSame("the pool went back to the Home browser", own, vm.browserTabPool)
        assertNull(vm.editorHost)
    }

    /** Minimize hides the panel and leaves the chat attached and the pool lent; Ask brings it back; a close ends it all. */
    @Test fun testHomeMinimizeKeepsTheChatAttached() {
        val model = model(BrowserAskModel.Target.Home)
        runBlocking { model.open() }
        model.minimize()
        assertTrue(model.isOpen)
        assertTrue(model.isMinimized)
        assertFalse("the panel is hidden", model.isShowing)
        assertNotNull(model.host)
        assertSame("the pool stays lent", pool, vm.browserTabPool)
        assertTrue(tabs.followsVisibleTab)

        runBlocking { model.open() }
        assertTrue("Ask brings the panel back", model.isShowing)
        assertFalse(model.isMinimized)

        model.minimize()
        model.close()
        assertFalse(model.isOpen)
        assertFalse("a close clears minimized", model.isMinimized)
        assertSame("the pool went back to the Home browser", own, vm.browserTabPool)
    }

    /** Greptile #1309: the app going to the background closes a minimized panel too (the panel's own binding left with it). */
    @Test fun testBackgroundClosesAMinimizedPanel() {
        val owner = object : androidx.lifecycle.LifecycleOwner {
            val registry = androidx.lifecycle.LifecycleRegistry.createUnsafe(this)
            override val lifecycle: androidx.lifecycle.Lifecycle get() = registry
        }
        owner.registry.currentState = androidx.lifecycle.Lifecycle.State.RESUMED
        val model = model(BrowserAskModel.Target.Home, lifecycle = owner.registry)
        runBlocking { model.open() }
        model.minimize()
        assertTrue(model.isOpen)

        owner.registry.currentState = androidx.lifecycle.Lifecycle.State.CREATED
        runBlocking { withTimeout(5_000) { while (model.isOpen) delay(10) } }
        assertFalse("backgrounding closed the minimized panel", model.isOpen)
        assertFalse(model.isMinimized)
        assertNull(model.session)
        assertSame("the pool went back to the Home browser", own, vm.browserTabPool)
        assertEquals(0, owner.registry.observerCount)
    }

    @Test fun testMinimizeWhenClosedDoesNothing() {
        val model = model(BrowserAskModel.Target.Home)
        model.minimize()
        assertFalse(model.isMinimized)
        assertFalse(model.isShowing)
    }

    /** C8 + Review Focus #1: tools-only on the chat that owns the pool; closing mid-run leaves the run going, no draft. */
    @Test fun testChatTargetIsToolsOnly() {
        val model = model(BrowserAskModel.Target.Chat(vm), on = own)
        runBlocking { model.open() }
        assertTrue(model.isOpen)
        assertFalse(vm.isEmbedded)
        assertEquals(EditorAttachMode.TOOLS_ONLY, vm.editorAttachMode)
        assertNull("the chat stays a normal chat", vm.documentRef)
        assertSame("a chat's browser is its own pool: nothing borrowed", own, vm.browserTabPool)
        assertEquals("the owning chat is used as is: no document session is resolved or drafted", 0, loads)

        vm._isStreaming.value = true
        model.close()
        assertTrue("closing the panel doesn't stop the chat's run", vm._isStreaming.value)
        assertNull(vm.editorHost)
        assertNull(model.host)
    }

    /** Review Focus #2: sent from the panel, then closed; a later run of that chat uses its own hidden pool. */
    @Test fun testBrowserChatSentWithBrowserClosedUsesOwnPool() {
        val model = model(BrowserAskModel.Target.Home)
        runBlocking { model.open() }
        // The panel's send made the session row.
        ChatVmHarness.set(vm, "realSessionId", vm.sessionId)
        model.close()

        assertSame(own, vm.browserTabPool)
        assertNull(vm.borrowedBrowserTabPool)
        assertFalse("the Browser chat with the browser closed is a stored chat, not attached", vm.isEmbedded)
        assertEquals("it still belongs to the Browser document", BrowserEditorHost.DOCUMENT_REF, vm.documentRef)
    }

    /** Two Home browsers (windows) share the Browser chat: A closing after B opened leaves B's borrow and host. */
    @Test fun testOlderPanelCloseKeepsNewerBorrow() {
        val other = pool()
        val otherTabs = FakeBrowserTabs(1, selected = 1)
        val a = model(BrowserAskModel.Target.Home)
        val b = model(BrowserAskModel.Target.Home, on = other, view = otherTabs)
        runBlocking { a.open(); b.open() }
        assertSame(other, vm.browserTabPool)
        a.close()
        assertSame("B's pool stays borrowed", other, vm.browserTabPool)
        assertSame("B's host stays attached", b.host, vm.editorHost)
        b.close()
        assertSame(own, vm.browserTabPool)
    }

    /** The address bar's "Ask Senko" row: the query lands in the composer, unsent. */
    @Test fun testOpenWithDraftFillsComposer() {
        val model = model(BrowserAskModel.Target.Home)
        runBlocking { model.open(draft = "weather in Paris") }
        assertEquals("the composer's own join (a space to type on)", "weather in Paris ", vm.inputText.value)
        assertTrue(vm._messages.value.isEmpty())
    }

    /** ✕ or the app going to the background closes the session: the model lets go of everything too. */
    @Test fun testSessionCloseFinishesTheModel() {
        val model = model(BrowserAskModel.Target.Home)
        runBlocking { model.open() }
        requireNotNull(model.session).close()
        assertFalse(model.isOpen)
        assertNull(model.host)
        assertSame(own, vm.browserTabPool)
        assertFalse(tabs.followsVisibleTab)
    }

    /** Fix round 1 (R17): a load that throws leaves Ask usable, uncaught nowhere: the next open works. */
    @Test fun testFailedLoadLeavesAskUsable() {
        var fail = true
        val model = BrowserAskModel(pool, BrowserAskModel.Target.Home, scope,
            makeHost = { BrowserEditorHost(tabs, bookmarks, history, FakeBrowserHostUi(), english) },
            loadVM = { if (fail) error("no chat store") else vm },
        ).also { models += it }
        runBlocking { model.open() }
        assertFalse(model.isOpen)
        assertNull(model.session)
        assertNull("the host was released", model.host)
        assertFalse(tabs.followsVisibleTab)
        fail = false
        runBlocking { model.open() }
        assertTrue("Ask isn't stuck", model.isOpen)
        assertSame(pool, vm.browserTabPool)
    }

    /** Fix round 1 (R17): an open cancelled during the load (the browser went) lets everything go. */
    @Test fun testCancelledLoadLetsGo() {
        val gate = CompletableDeferred<ChatViewModel>()
        val model = BrowserAskModel(pool, BrowserAskModel.Target.Home, scope,
            makeHost = { BrowserEditorHost(tabs, bookmarks, history, FakeBrowserHostUi(), english) },
            loadVM = { gate.await() },
        ).also { models += it }
        val job = scope.launch { model.open() }
        assertNotNull(model.session)
        job.cancel()
        assertNull(model.session)
        assertNull(model.host)
        assertFalse(tabs.followsVisibleTab)
        assertFalse(model.isOpen)
    }

    /** Fix round 1 (R17): closed while the Browser chat loaded: the draft it made for nobody leaves the store. */
    @Test fun testCloseDuringLoadReleasesTheDraft() {
        val sid = vm.sessionId
        val factory = object : ViewModelProvider.Factory {
            @Suppress("UNCHECKED_CAST")
            override fun <T : ViewModel> create(modelClass: Class<T>): T = vm as T
        }
        val gate = CompletableDeferred<Unit>()
        val model = BrowserAskModel(pool, BrowserAskModel.Target.Home, scope,
            makeHost = { BrowserEditorHost(tabs, bookmarks, history, FakeBrowserHostUi(), english) },
            loadVM = { session ->
                // As resolveSessionId with no stored chat: the session's draft id, and the store's VM under it.
                ChatVmHarness.set(session, "draftId", sid)
                val loaded = ViewModelProvider(ChatViewModelStore.ownerFor(sid), factory)[ChatViewModel::class.java]
                gate.await()
                loaded
            },
        ).also { models += it }
        scope.launch { model.open() }
        model.close()
        gate.complete(Unit)
        assertNull(model.session)
        assertNull("never attached", vm.editorHost)
        val fresh = vm(own)
        val again = ViewModelProvider(ChatViewModelStore.ownerFor(sid), object : ViewModelProvider.Factory {
            @Suppress("UNCHECKED_CAST")
            override fun <T : ViewModel> create(modelClass: Class<T>): T = fresh as T
        })[ChatViewModel::class.java]
        assertSame("the unsent draft was released from the store", fresh, again)
        ChatViewModelStore.release(sid)
    }

    /** A chat-list request the Home browser never took expires, so a later ordinary open has no panel. */
    @Test fun testAskRequestExpires() {
        val start = 1_000_000L
        BrowserEditorDocuments.noteAskRequest(atMs = start)
        assertTrue(BrowserEditorDocuments.takeAskRequest(nowMs = start + 1_000))
        assertFalse("taken once", BrowserEditorDocuments.takeAskRequest(nowMs = start + 1_000))
        BrowserEditorDocuments.noteAskRequest(atMs = start)
        assertFalse("expired", BrowserEditorDocuments.takeAskRequest(nowMs = start + 30_000))
        assertEquals(5_000L, BrowserEditorDocuments.ASK_REQUEST_LIFETIME_MS)
    }

    // Suggestions

    /** No form and one tab: Summarize, Add to favorites, Find. A form and two tabs: all five. A favorite hides its row. */
    @Test fun testSuggestionsFollowPage() {
        val model = model(BrowserAskModel.Target.Home)
        runBlocking { model.open() }
        val host = requireNotNull(model.host)
        tabs.tab(1).currentUrl = "https://example.com/plain"
        tabs.tab(1).scripts = { if (it == BrowserUseJS.hasForm()) "{\"form\":false}" else null }
        runBlocking { host.refreshSuggestions() }
        assertEquals(listOf("summarize", "addFavorite", "find"), host.state.suggestions.value.map { it.id })
        assertEquals(listOf(Icons.Outlined.Summarize, Icons.Outlined.StarBorder, Icons.Outlined.FindInPage),
            host.state.suggestions.value.map { it.icon })

        tabs.tab(1).currentUrl = "https://example.com/form"
        tabs.tab(1).scripts = { if (it == BrowserUseJS.hasForm()) "{\"form\":true}" else null }
        runBlocking { tabs.newTab("https://example.com/other") }
        tabs.select(1)
        runBlocking { host.refreshSuggestions() }
        val list = host.state.suggestions.value
        assertEquals(listOf("summarize", "fillForm", "addFavorite", "find", "closeOtherTabs"), list.map { it.id })
        assertEquals(Icons.Outlined.EditNote, list.first { it.id == "fillForm" }.icon)
        assertEquals(Icons.Outlined.CancelPresentation, list.first { it.id == "closeOtherTabs" }.icon)
        assertTrue(list.none { it.prompt.isBlank() || it.label.isBlank() })
        assertEquals("Find needs a search term: it fills the composer instead of sending",
            listOf("find"), list.filter { !it.sends }.map { it.id })
        assertEquals("Find on this page: ", list.first { it.id == "find" }.prompt)

        bookmarks.add("https://example.com/form", "Form")
        runBlocking { host.refreshSuggestions() }
        assertFalse("already a favorite", host.state.suggestions.value.any { it.id == "addFavorite" })
    }

    @Test fun testSuggestionsWithoutAPageOnlyCloseOtherTabs() {
        assertEquals(emptyList<String>(), BrowserEditorHost.suggestions(english, hasPage = false, hasForm = true, isFavorite = false, tabCount = 1).map { it.id })
        assertEquals(listOf("closeOtherTabs"), BrowserEditorHost.suggestions(english, hasPage = false, hasForm = false, isFavorite = false, tabCount = 2).map { it.id })
    }
}
