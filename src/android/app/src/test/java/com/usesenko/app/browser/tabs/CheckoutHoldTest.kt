package com.usesenko.app.browser

import android.content.Context
import android.content.res.Resources
import android.util.DisplayMetrics
import android.webkit.ValueCallback
import android.webkit.WebView
import com.usesenko.app.testing.MemoryPreferences
import com.usesenko.app.ui.chat.ChatVmHarness
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.async
import kotlinx.coroutines.cancelAndJoin
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.test.resetMain
import kotlinx.coroutines.test.setMain
import kotlinx.coroutines.withTimeoutOrNull
import kotlinx.coroutines.yield
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import java.util.Date
import java.util.concurrent.ConcurrentHashMap

/** Between "Pay in browser" and the person's next message Senko doesn't act on, or see, the pool's pages. */
@OptIn(ExperimentalCoroutinesApi::class)
class CheckoutHoldTest {
    @Before fun setUp() = Dispatchers.setMain(Dispatchers.Unconfined)
    @After fun tearDown() = Dispatchers.resetMain()

    /** A page whose scripts [onScript] answers (null: no answer). Allocated without a constructor, so set it first. */
    private class ScriptedPage(context: Context) : WebView(context) {
        lateinit var onScript: (String) -> String?
        override fun evaluateJavascript(script: String, resultCallback: ValueCallback<String>?) {
            onScript(script)?.let { resultCallback?.onReceiveValue(it) }
        }
        override fun getResources() = object : Resources(null, null, null) {
            override fun getDisplayMetrics() = DisplayMetrics()
        }
    }

    private val BrowserTabPool.tab get() = tabs.value.single()
    private val BrowserTabPool.page get() = tab.manager.webView as ScriptedPage

    private val held = BrowserActionResult(
        "Not run: the person is paying on the shop's page. Ask whether they paid; you can use the browser again after they answer.",
        success = false,
    )

    private fun shopManager(): BrowserUseManager {
        val manager = ChatVmHarness.allocate(BrowserUseManager::class.java)
        ChatVmHarness.set(manager, "webView", ChatVmHarness.allocate(ScriptedPage::class.java).apply { onScript = { "\"page text\"" } })
        ChatVmHarness.set(manager, "currentURL", MutableStateFlow("https://shop.example.com/cart"))
        ChatVmHarness.set(manager, "pageTitle", MutableStateFlow("Cart"))
        ChatVmHarness.set(manager, "title", MutableStateFlow("Cart"))
        ChatVmHarness.set(manager, "dialogs", InterceptedDialogQueue())
        ChatVmHarness.set(manager, "loading", MutableStateFlow(false))
        ChatVmHarness.set(manager, "replies", ConcurrentHashMap<String, CompletableDeferred<String>>())
        ChatVmHarness.set(manager, "agentScript", AgentScriptMark())
        return manager
    }

    /** A pool whose one tab, in use by Senko, is on the shop. */
    private fun shopPool(): BrowserTabPool {
        val manager = shopManager()
        val tab = BrowserTabPool.Tab(0, manager, inUse = true)
        val state = MutableStateFlow(listOf(tab))
        val pool = ChatVmHarness.allocate(BrowserTabPool::class.java)
        ChatVmHarness.set(pool, "tabState", state)
        ChatVmHarness.set(pool, "tabs", state)
        val selection = MutableStateFlow(0)
        ChatVmHarness.set(pool, "selection", selection)
        ChatVmHarness.set(pool, "selectedTabId", selection)
        ChatVmHarness.set(pool, "checkoutHold", CheckoutHold())
        ChatVmHarness.set(pool, "lanes", BrowserTabLanes(60_000))
        ChatVmHarness.set(pool, "confirmer", FakeBrowserConfirmer())
        ChatVmHarness.set(pool, "preferences", MemoryPreferences())
        ChatVmHarness.set(pool, "profile", MutableStateFlow(UserAgentProfile.MOBILE_CHROME))
        for (size in listOf("localWidth", "localHeight", "globalWidth", "globalHeight")) ChatVmHarness.set(pool, size, MutableStateFlow(0))
        ChatVmHarness.set(pool, "savedURLs", linkedMapOf<Int, String>())
        ChatVmHarness.set(pool, "nextId", 1)
        pool.newManager = ::shopManager
        // As createTab wires them.
        manager.isAgentDriving = { isAgentDriven(tab.activity) }
        manager.isHeld = { pool.checkoutHold.isSet }
        return pool
    }

    private fun BrowserTabPool.run(action: BrowserAction) = runBlocking { execute(BrowserActionInput(action)) }

    @Test fun payingHoldsThePoolUntilTheHoldEnds() {
        val pool = shopPool()
        val before = pool.run(BrowserAction.LIST_TABS)
        assertTrue(before.text, before.text.contains("Cart"))

        pool.showCheckout("https://shop.example.com/pay")
        assertTrue(pool.checkoutHold.isSet)
        for (action in BrowserAction.entries) assertEquals(action.value, held, pool.run(action))
        assertFalse("the busy overlay stays away", pool.isAgentBusy)

        pool.checkoutHold.tap?.end()
        assertEquals(before, pool.run(BrowserAction.LIST_TABS))
    }

    /** What a shop asks while the person pays, and the page's address, never reach Senko; nor does what it asked just before. */
    @Test fun dialogsOfTheTimeThePersonPaysAreNotReported() {
        val pool = shopPool()
        fun ask(text: String) = pool.tab.manager.recordDialog("confirm", text, null, "https://shop.example.com/pay?token=abc", "false")
        pool.tab.activity.acted()
        ask("Before the tap")
        pool.showCheckout("https://shop.example.com/pay")
        ask("Pay 51.50 with card ending 4242?")
        pool.tab.activity.personTouched()
        pool.checkoutHold.tap?.end()
        ask("After the answer, still in the person's hands")
        assertEquals("page text\n  tab_id: 0", pool.run(BrowserAction.GET_TEXT).text)
    }

    @Test fun aDialogSenkosActionRaisedIsReported() {
        val pool = shopPool()
        pool.page.onScript = {
            pool.tab.manager.recordDialog("confirm", "Empty the cart?", null, "https://shop.example.com/cart", "false")
            "\"page text\""
        }
        assertTrue(pool.run(BrowserAction.GET_TEXT).text.contains("Empty the cart?"))
    }

    @Test fun theIdleSweepKeepsTheTabThePersonIsPayingOn() {
        val pool = shopPool()
        fun idle() { pool.tab.lastActivityDate = Date(0) }
        pool.showCheckout("https://shop.example.com/pay")
        idle()
        pool.evictIdleTabs()
        assertEquals(1, pool.tabs.value.size)

        pool.checkoutHold.tap?.end()
        idle()
        pool.tab.personTouched()
        pool.evictIdleTabs()
        assertEquals("the person is using it", 1, pool.tabs.value.size)
        idle()
        pool.evictIdleTabs()
        assertEquals("idle, with no hold", 0, pool.tabs.value.size)
    }

    /** The shop's page waits behind the bank's popup, and must be there when the popup closes. */
    @Test fun theIdleSweepClosesNoTabWhileThePersonPays() {
        val pool = shopPool()
        val shop = pool.tab
        val popup = BrowserTabPool.Tab(1, shopManager())
        @Suppress("UNCHECKED_CAST")
        val state = pool.tabs as MutableStateFlow<List<BrowserTabPool.Tab>>
        pool.showCheckout("https://shop.example.com/pay")
        state.value = pool.tabs.value + popup
        pool.selectTab(popup.id)
        pool.tabs.value.first { it.id == shop.id }.lastActivityDate = Date(0)
        pool.evictIdleTabs()
        assertEquals(listOf(shop.id, popup.id), pool.tabs.value.map { it.id })

        pool.checkoutHold.tap?.end()
        pool.evictIdleTabs()
        assertEquals(listOf(popup.id), pool.tabs.value.map { it.id })
    }

    /** The same address, or one that differs after the `#`, would load in the same document, with Senko's script still in it. */
    @Test fun aTabWithSenkosScriptIsReplacedByAFreshOne() = runBlocking {
        for (url in listOf("https://shop.example.com/cart", "https://shop.example.com/cart#/pay")) {
            val pool = shopPool()
            pool.scriptPermission = { true }
            pool.page.onScript = { null }
            val marked = pool.tab
            val script = async { pool.execute(BrowserActionInput(BrowserAction.EXECUTE_JS, script = "setInterval(pay, 1000)")) }
            yield()
            pool.showCheckout(url)
            assertFalse("the marked tab is gone", pool.tabs.value.any { it.id == marked.id || it.manager === marked.manager })
            assertEquals(url, pool.tab.manager.lastRequestedURL)
            assertEquals(pool.tab.id, pool.selectedTabId.value)
            assertFalse("the page's links are the person's", pool.tab.manager.isAgentDriving())
            assertEquals("no wait for the old page's answer", CheckoutHold.LEFT_OUT, withTimeoutOrNull(5_000) { script.await() }?.text)
            script.cancelAndJoin()
        }
    }

    /** A script on one tab can have opened the shop's page in another, and still reach it there. */
    @Test fun aScriptOnAnyTabOpensTheCardInAFreshOne() {
        for (marked in listOf(true, false)) {
            val pool = shopPool()
            val first = pool.tab
            val popup = BrowserTabPool.Tab(1, shopManager())
            @Suppress("UNCHECKED_CAST")
            val state = pool.tabs as MutableStateFlow<List<BrowserTabPool.Tab>>
            state.value = pool.tabs.value + popup
            ChatVmHarness.set(pool, "nextId", 2)
            pool.selectTab(popup.id)
            if (marked) first.manager.agentScript.scriptRan()
            pool.showCheckout("https://shop.example.com/pay")
            val front = pool.tabs.value.single { it.id == pool.selectedTabId.value }
            if (marked) {
                assertEquals("the marked tab is gone", listOf(popup.id, 2), pool.tabs.value.map { it.id })
                assertEquals(2, front.id)
                assertEquals("https://shop.example.com/pay", front.manager.lastRequestedURL)
            } else {
                assertEquals(listOf(first.id, popup.id), pool.tabs.value.map { it.id })
                assertEquals("kept as it is", popup.id, front.id)
                assertEquals(null, front.manager.lastRequestedURL)
            }
        }
    }

    /** Senko's script would go on acting on the page under the person, so that page is left for the card's. */
    @Test fun aTabWithSenkosScriptLoadsTheCardsPage() = runBlocking {
        val url = "https://shop.example.com/pay"
        val untouched = shopPool()
        untouched.showCheckout(url)
        assertEquals("kept, with what is filled in", null, untouched.tab.manager.lastRequestedURL)

        for (running in listOf(true, false)) {
            val pool = shopPool()
            pool.scriptPermission = { true }
            pool.page.onScript = { null }
            val script = async { pool.execute(BrowserActionInput(BrowserAction.EXECUTE_JS, script = "setInterval(pay, 1000)")) }
            yield()
            if (!running) script.cancelAndJoin()
            pool.showCheckout(url)
            assertEquals("running: $running", url, pool.tab.manager.lastRequestedURL)
            script.cancelAndJoin()
        }
    }

    @Test fun aScriptsMarkGoesWithItsPage() {
        val mark = AgentScriptMark()
        mark.pageStarted()
        mark.scriptRan()
        mark.pageCommitted()
        assertTrue("its own page, reported late", mark.isSet)
        mark.pageStarted()
        assertTrue("still on the page", mark.isSet)
        mark.pageCommitted()
        assertFalse(mark.isSet)
    }

    @Test fun aLongScrollStopsAtTheTap() {
        val pool = shopPool()
        var scrolls = 0
        pool.page.onScript = { script ->
            if (!script.contains("querySelectorAll(\".item\")") && ++scrolls == 2) pool.showCheckout("https://shop.example.com/pay")
            "\"[]\""
        }
        val result = runBlocking { pool.execute(BrowserActionInput(BrowserAction.SCROLL_AND_COLLECT, itemSelector = ".item", scrollCount = 6)) }
        assertEquals(CheckoutHold.LEFT_OUT, result.text)
        assertEquals(2, scrolls)
    }

    /** Refused or still waiting for the tab at the tap, an action leaves no mark: the page's links stay the person's. */
    @Test fun aRefusedActionDoesNotMarkTheTabAsDrivenBySenko() = runBlocking {
        val pool = shopPool()
        val lanes = BrowserTabLanes(60_000)
        ChatVmHarness.set(pool, "lanes", lanes)
        ChatVmHarness.set(pool, "confirmer", FakeBrowserConfirmer())
        val gate = CompletableDeferred<Unit>()
        val ahead = async { lanes.hold(0) { gate.await() } }
        yield()
        val action = async { pool.execute(BrowserActionInput(BrowserAction.SCREENSHOT)) }
        var filled = false
        val fill = async { pool.inLane(0) { filled = true } }
        yield()
        pool.showCheckout("https://shop.example.com/pay")
        gate.complete(Unit)
        ahead.await()
        assertEquals(held, action.await())
        fill.await()
        assertFalse("the fill never ran", filled)
        for (next in BrowserAction.entries) pool.execute(BrowserActionInput(next))
        assertFalse(pool.tabs.value.single().activity.driven)
        assertFalse(pool.isAgentBusy)
    }

    /** An action that ran isn't called "Not run", or Senko would do it again; one that never started is. */
    @Test fun anActionThatRanSaysItsResultIsLeftOut() {
        val leftOut = "Result left out: the person is paying on the shop's page. Ask whether they paid; you can use the browser again after they answer."
        val pool = shopPool()
        pool.page.onScript = { pool.showCheckout("https://shop.example.com/pay"); "\"page text\"" }
        assertEquals(BrowserActionResult(leftOut, success = true), pool.run(BrowserAction.GET_TEXT))
        assertEquals(held, pool.run(BrowserAction.GET_TEXT))

        for (answer in BrowserConfirmationAnswer.entries) {
            val asking = shopPool()
            ChatVmHarness.set(asking, "followsVisibleTab", true)
            asking.confirmer = BrowserActionConfirmer { asking.showCheckout("https://shop.example.com/pay"); answer }
            assertEquals(answer.name, held, runBlocking { asking.execute(BrowserActionInput(BrowserAction.EXECUTE_JS, script = "1")) })
        }
    }

    /** The result of an action under way at the tap may show the page, also when the person has written again since. */
    @Test fun anActionUnderWayAtTheTapAnswersTheHold() = runBlocking {
        for (answered in listOf(false, true)) {
            val hold = CheckoutHold()
            val gate = CompletableDeferred<Unit>()
            val action = async { hold.guard("held", leftOut = { "left out" }) { gate.await(); "page text" } }
            yield()
            hold.set()
            if (answered) hold.tap?.end()
            gate.complete(Unit)
            assertEquals("left out", action.await())
        }
    }

    /** An action still waiting for the tab at the tap reads nothing, asks nothing and doesn't run. */
    @Test fun anActionWaitingForTheTabAtTheTapNeverRuns() = runBlocking {
        val hold = CheckoutHold()
        val lanes = BrowserTabLanes(60_000)
        val gate = CompletableDeferred<Unit>()
        val ahead = async { lanes.hold(0) { gate.await() } }
        yield()
        val touched = mutableListOf<String>()
        val page = object : BrowserActionGuard.Target {
            override suspend fun host(): String { touched += "host"; return "shop.example.com" }
            override suspend fun submitIntent(input: BrowserActionInput): BrowserSubmitIntent? { touched += "intent"; return null }
            override fun isOpen() = true
        }
        val confirmer = FakeBrowserConfirmer()
        val waiting = async {
            lanes.run(0, BrowserActionInput(BrowserAction.EXECUTE_JS), page, confirmer, stop = { held.takeIf { hold.isSet } }) {
                touched += "ran"
                BrowserActionResult("ok")
            }
        }
        yield()
        hold.set()
        gate.complete(Unit)
        ahead.await()
        assertEquals(held, waiting.await())
        assertEquals(emptyList<String>(), touched)
        assertEquals(emptyList<BrowserConfirmationReason>(), confirmer.asked.toList())
    }

    /** The tap while the confirmation card is up: an Allow after it doesn't run the action. */
    @Test fun anAllowAfterTheTapRunsNothing() = runBlocking {
        val hold = CheckoutHold()
        var ran = false
        val page = object : BrowserActionGuard.Target {
            override suspend fun host() = "shop.example.com"
            override suspend fun submitIntent(input: BrowserActionInput): BrowserSubmitIntent? = null
            override fun isOpen() = true
        }
        val result = BrowserTabLanes(60_000).run(
            0, BrowserActionInput(BrowserAction.EXECUTE_JS), page, { hold.set(); BrowserConfirmationAnswer.ALLOWED },
            stop = { held.takeIf { hold.isSet } },
        ) { ran = true; BrowserActionResult("ok") }
        assertEquals(held, result)
        assertFalse(ran)
    }

    /** A message written before the last tap, or answering an earlier one, doesn't end the hold of a later one. */
    @Test fun onlyTheLatestTapEndsTheHold() {
        val hold = CheckoutHold()
        assertEquals(null, hold.tap)
        hold.set()
        val first = hold.tap
        hold.set()
        first?.end()
        assertTrue(hold.isSet)
        hold.tap?.end()
        assertFalse(hold.isSet)
        assertEquals(null, hold.tap)
    }
}
