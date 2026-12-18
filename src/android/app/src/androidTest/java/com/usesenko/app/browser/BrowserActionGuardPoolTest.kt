package com.usesenko.app.browser

import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import com.usesenko.app.browser.ask.BrowserAsk
import com.usesenko.app.offload.OffloadPermissionManager
import java.util.UUID
import kotlin.coroutines.resume
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.async
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.filterNotNull
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.suspendCancellableCoroutine
import kotlinx.coroutines.withContext
import kotlinx.coroutines.withTimeout
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith

/**
 * The confirmations on the real pool and WebView (Task 8): BrowserTabPool.execute reads the submit intent and asks inside
 * the tab's lane, and an action the user didn't allow never reaches the page. The JVM twin (lane, reasons, copy) is
 * BrowserActionGuardTest. iOS twin: the pool cases of BrowserActionGuardTests.swift.
 */
@RunWith(AndroidJUnit4::class)
class BrowserActionGuardPoolTest {
    private val context = InstrumentationRegistry.getInstrumentation().targetContext
    private lateinit var pool: BrowserTabPool
    private val confirmer = FakeConfirmer()

    /** Answers with [answer], recording each reason; [whileShown] runs while the "card" is up. */
    class FakeConfirmer : BrowserActionConfirmer {
        var answer = BrowserConfirmationAnswer.DECLINED
        val asked = java.util.concurrent.CopyOnWriteArrayList<BrowserConfirmationReason>()
        var whileShown: suspend () -> Unit = {}
        override suspend fun confirm(reason: BrowserConfirmationReason): BrowserConfirmationAnswer {
            asked += reason
            whileShown()
            return answer
        }
    }

    private val form = """
        <form id="f" onsubmit="window.__submitted = true; return false">
          <input name="name"><input name="email"><button id="go">Go on</button>
        </form>
        <button id="open" onclick="document.body.innerHTML = '<form onsubmit=&quot;window.__submitted = true; return false&quot;><input name=card autocomplete=cc-number><input name=cvc autocomplete=cc-csc><button id=pay>Pay now</button></form>'">Checkout</button>
    """.trimIndent()

    @Before fun setUp() = runBlocking {
        InstrumentationRegistry.getInstrumentation().runOnMainSync {
            pool = BrowserTabPool(context).apply { setSession(UUID.randomUUID().toString()); ensureTabForUI() }
        }
        pool.confirmer = confirmer
        // The Browser's own chat, where a script asks on its card; any other chat follows the "Website scripts" permission.
        pool.followsVisibleTab = true
        load(0, "https://shop.example/", form)
    }

    @After fun tearDown() {
        runBlocking { pool.tabs.value.forEach { pool.closeTabFromUI(it.id) } }
    }

    private fun manager(id: Int) = pool.tabs.value.first { it.id == id }.manager

    private suspend fun js(id: Int, script: String): String = withContext(Dispatchers.Main) {
        suspendCancellableCoroutine { done -> manager(id).webView.evaluateJavascript(script) { if (done.isActive) done.resume(it ?: "null") } }
    }

    private suspend fun load(id: Int, base: String, html: String) {
        val token = "p" + UUID.randomUUID().toString().replace("-", "")
        withContext(Dispatchers.Main) {
            manager(id).webView.layout(0, 0, 1080, 2340)
            manager(id).webView.loadDataWithBaseURL(base, "$html<p id=$token>ready</p>", "text/html", "utf-8", null)
        }
        repeat(100) {
            if (js(id, "document.getElementById('$token') !== null") == "true") return
            delay(50)
        }
        throw AssertionError("the page loaded")
    }

    private suspend fun submitted(id: Int = 0) = js(id, "window.__submitted === true") == "true"

    private suspend fun click(selector: String, tab: Int = 0) = pool.execute(BrowserActionInput(BrowserAction.CLICK, selector = selector, tabId = tab))

    @Test fun declinedSubmitNeverRuns() = runBlocking {
        val result = click("#go")
        assertEquals(BrowserAsk.Outcome.DECLINED, result.text)
        assertFalse(result.success)
        assertEquals(listOf<BrowserConfirmationReason>(BrowserConfirmationReason.Submit("Go on", "shop.example")), confirmer.asked.toList())
        assertFalse("the form was never submitted", submitted())
    }

    @Test fun allowedSubmitRuns() = runBlocking {
        confirmer.answer = BrowserConfirmationAnswer.ALLOWED
        assertTrue(click("#go").success)
        assertTrue(submitted())
    }

    @Test fun unansweredScriptNeverRuns() = runBlocking {
        confirmer.answer = BrowserConfirmationAnswer.UNANSWERED
        val result = pool.execute(BrowserActionInput(BrowserAction.EXECUTE_JS, script = "window.__ran = true; return 1", tabId = 0))
        assertEquals(BrowserAsk.Outcome.UNANSWERED, result.text)
        assertEquals(listOf<BrowserConfirmationReason>(BrowserConfirmationReason.Script("shop.example")), confirmer.asked.toList())
        assertEquals("false", js(0, "window.__ran === true"))
    }

    @Test fun scriptOutsideTheBrowsersChatFollowsThePermission() = runBlocking {
        pool.followsVisibleTab = false
        confirmer.answer = BrowserConfirmationAnswer.DECLINED
        val script = BrowserActionInput(BrowserAction.EXECUTE_JS, script = "window.__ran = (window.__ran || 0) + 1; return 1", tabId = 0)
        pool.scriptPermission = { true }
        assertTrue(pool.execute(script).success)
        assertEquals("true", js(0, "window.__ran === 1"))
        pool.scriptPermission = { false }
        val refused = pool.execute(script)
        assertFalse(refused.success)
        assertEquals(BrowserActionGuard.SCRIPT_REFUSED, refused.text)
        assertEquals("the refused script never ran", "true", js(0, "window.__ran === 1"))
        assertTrue("no card outside the Browser's chat", confirmer.asked.isEmpty())
    }

    @Test fun readingActionsNeverAsk() = runBlocking {
        for (action in listOf(BrowserAction.GET_TEXT, BrowserAction.GET_PAGE_INFO, BrowserAction.FIND_ELEMENTS)) {
            pool.execute(BrowserActionInput(action, selector = "form", tabId = 0))
        }
        assertTrue(click("#open").success)
        assertTrue(confirmer.asked.isEmpty())
    }

    /** Two concurrent clicks on one tab: `#pay` exists only after the first; the second reads its intent then, and asks. */
    @Test fun concurrentClickReadsIntentAfterEarlierAction() = runBlocking {
        val first = async(Dispatchers.Default) { click("#open") }
        val second = async(Dispatchers.Default) { delay(5); click("#pay") }
        assertTrue(first.await().success)
        assertEquals(BrowserAsk.Outcome.DECLINED, second.await().text)
        assertEquals(1, confirmer.asked.size)
        assertTrue(confirmer.asked.single().let { it is BrowserConfirmationReason.Sensitive || it is BrowserConfirmationReason.Submit })
        assertFalse("the payment form was never submitted", submitted())
    }

    /** The user switched tabs while the card was up: the action runs on the tab it asked about. */
    @Test fun tabSwitchDuringCardRunsOnAskedTab() = runBlocking {
        val other = requireNotNull(pool.newTabFromUI()).id
        load(other, "https://shop.example/", form)
        pool.selectTab(0)
        confirmer.answer = BrowserConfirmationAnswer.ALLOWED
        confirmer.whileShown = { withContext(Dispatchers.Main) { pool.selectTab(other) } }
        assertTrue(click("#go", tab = 0).success)
        assertTrue(submitted(0))
        assertFalse("the other tab is untouched", submitted(other))
    }

    @Test fun hostChangeDuringCardDeclines() = runBlocking {
        confirmer.answer = BrowserConfirmationAnswer.ALLOWED
        confirmer.whileShown = { load(0, "https://elsewhere.example/", form) }
        assertEquals(BrowserAsk.Outcome.DECLINED, click("#go").text)
        assertFalse(submitted())
    }

    private fun loginForm(button: String) =
        "<form onsubmit=\"window.__submitted = true; return false\"><input name=user><input type=password name=pw>$button</form>"
    private val showPassword = "<button id=c type=button onclick=\"window.__shown = true\" " +
        "style=\"position:fixed;left:0;top:0;width:300px;height:120px\">Show password</button>"
    private val signIn = "<button id=c type=submit style=\"position:fixed;left:0;top:0;width:300px;height:120px\">Sign in</button>"

    /**
     * The control under the point changes from "Show password" to "Sign in" while the card is up. Both
     * read Sensitive(host); the approval was for the other control, so the click is declined and nothing is submitted.
     */
    @Test fun coordinateControlChangeDuringCardDeclines() = runBlocking {
        load(0, "https://shop.example/", loginForm(showPassword))
        confirmer.answer = BrowserConfirmationAnswer.ALLOWED
        confirmer.whileShown = { load(0, "https://shop.example/", loginForm(signIn)) }
        val result = pool.execute(BrowserActionInput(BrowserAction.CLICK, coordinateX = 60, coordinateY = 40, tabId = 0))
        assertEquals(BrowserAsk.Outcome.DECLINED, result.text)
        assertEquals(listOf<BrowserConfirmationReason>(BrowserConfirmationReason.Sensitive("shop.example")), confirmer.asked.toList())
        assertFalse(submitted())
    }

    @Test fun coordinateControlUnchangedAfterAllowRuns() = runBlocking {
        load(0, "https://shop.example/", loginForm(showPassword))
        confirmer.answer = BrowserConfirmationAnswer.ALLOWED
        assertTrue(pool.execute(BrowserActionInput(BrowserAction.CLICK, coordinateX = 60, coordinateY = 40, tabId = 0)).success)
        assertEquals("true", js(0, "window.__shown === true"))
        assertFalse(submitted())
    }

    /** R15: a javascript: navigate never reaches WebView.loadUrl, from the chat path or the shell's front tab. */
    @Test fun javascriptNavigateIsRefused() = runBlocking {
        confirmer.answer = BrowserConfirmationAnswer.ALLOWED
        for (url in listOf(
            "javascript:/*://*/document.forms[0].submit()", "javascript:1/*://*/;window.__ran=true", "\u0001javascript:/*://*/window.__ran=true",
            "java\nscript:/*://*/window.__ran=true", "\tJAVASCRIPT:/*://*/window.__ran=true",
            "data:text/html,<script>window.__ran=true</script>//://", "file:///etc/hosts",
        )) {
            for (single in listOf(false, true)) {
                val result = pool.execute(BrowserActionInput(BrowserAction.NAVIGATE, url = url, tabId = 0), singleTab = single)
                assertFalse(url, result.success)
                assertTrue(result.text, result.text.contains("navigate opens http, https and senko URLs only."))
            }
            assertFalse(url, pool.execute(BrowserActionInput(BrowserAction.NEW_TAB, url = url)).success)
        }
        assertFalse(submitted())
        assertEquals("false", js(0, "window.__ran === true"))
        assertEquals("no tab opened", 1, pool.tabs.value.size)
        assertTrue(confirmer.asked.isEmpty())
    }

    /** No browser on screen: the default confirmer's card shows on the dialog host; a stopped run takes it down. */
    @Test fun poolStopWhileWaitingClearsCard() = runBlocking {
        pool.confirmer = BrowserActionGuard.offloadConfirmer(context)
        val run = async(Dispatchers.Default) { click("#go") }
        val card = withTimeout(10_000) { OffloadPermissionManager.pendingConfirmation.filterNotNull().first() }
        assertEquals("shop.example", card.subject)
        run.cancel()
        runCatching { run.await() }
        assertNull("the card went away", OffloadPermissionManager.pendingConfirmation.value)
        assertFalse(submitted())
    }
}
