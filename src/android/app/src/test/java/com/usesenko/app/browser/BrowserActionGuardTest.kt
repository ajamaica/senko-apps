package com.usesenko.app.browser

import com.usesenko.app.R
import com.usesenko.app.browser.BrowserConfirmationAnswer.ALLOWED
import com.usesenko.app.browser.BrowserConfirmationAnswer.DECLINED
import com.usesenko.app.browser.BrowserConfirmationAnswer.UNANSWERED
import com.usesenko.app.browser.BrowserConfirmationReason.ClearData
import com.usesenko.app.browser.BrowserConfirmationReason.ClearHistory
import com.usesenko.app.browser.BrowserConfirmationReason.CloseOtherTabs
import com.usesenko.app.browser.BrowserConfirmationReason.NetworkWrite
import com.usesenko.app.browser.BrowserConfirmationReason.Script
import com.usesenko.app.browser.BrowserConfirmationReason.Sensitive
import com.usesenko.app.browser.BrowserConfirmationReason.Submit
import com.usesenko.app.browser.ask.BrowserAsk
import com.usesenko.app.offload.OffloadPermissionManager
import com.usesenko.app.offload.OffloadPermissionManager.ActionConfirmation
import com.usesenko.app.sandbox.offload.BrowserUseOffloadHandler
import java.io.File
import java.util.concurrent.CopyOnWriteArrayList
import java.util.concurrent.atomic.AtomicBoolean
import javax.xml.parsers.DocumentBuilderFactory
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.async
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.filterNotNull
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.job
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.withTimeout
import kotlinx.coroutines.yield
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Test
import org.w3c.dom.Element

/** Answers every card with [answer] and records what it was asked. */
class FakeBrowserConfirmer(var answer: BrowserConfirmationAnswer = ALLOWED) : BrowserActionConfirmer {
    val asked = CopyOnWriteArrayList<BrowserConfirmationReason>()
    /** Runs while the card is "up", before the answer. */
    var whileShown: suspend () -> Unit = {}
    override suspend fun confirm(reason: BrowserConfirmationReason): BrowserConfirmationAnswer {
        asked += reason
        whileShown()
        return answer
    }
}

/**
 * The confirmations (spec 2026-11-25 §4.4, Task 8): which actions ask (R9), the card copy (the iOS table), and the per-tab
 * lane that reads the intent and asks inside the tab's serialization, right before the action runs (R14 C1). The pool's
 * real-WebView twin is the instrumented BrowserActionGuardPoolTest. iOS twin: BrowserActionGuardTests.swift.
 */
class BrowserActionGuardTest {
    private fun input(action: BrowserAction, url: String? = null, method: String? = null, selector: String? = null, text: String? = null) =
        BrowserActionInput(action, url = url, selector = selector, text = text, method = method)

    // Reasons (R9)

    @Test fun reasonTable() {
        val host = "shop.example"
        val submit = BrowserSubmitIntent(submits = true, sensitive = false, label = "Go on")
        val pay = BrowserSubmitIntent(submits = false, sensitive = true, label = null)
        val none = BrowserSubmitIntent(submits = false, sensitive = false, label = null)
        val g = BrowserActionGuard
        assertEquals(Script(host), g.reason(input(BrowserAction.EXECUTE_JS), null, host))
        assertEquals(NetworkWrite("POST", "api.example"), g.reason(input(BrowserAction.FETCH, "https://api.example/x", "post"), null, host))
        assertEquals("no fetch host: the page's", NetworkWrite("PUT", host), g.reason(input(BrowserAction.FETCH, method = " put "), null, host))
        assertNull(g.reason(input(BrowserAction.FETCH, "https://api.example/x", "GET"), null, host))
        assertNull(g.reason(input(BrowserAction.FETCH, "https://api.example/x", "head"), null, host))
        assertNull("no method counts as GET", g.reason(input(BrowserAction.FETCH, "https://api.example/x"), null, host))
        assertEquals(Submit("Go on", host), g.reason(input(BrowserAction.CLICK), submit, host))
        assertEquals(Sensitive(host), g.reason(input(BrowserAction.CLICK), pay, host))
        assertEquals("sensitive wins", Sensitive(host), g.reason(input(BrowserAction.TYPE), submit.copy(sensitive = true), host))
        assertEquals("a page that didn't answer asks", Submit(null, host), g.reason(input(BrowserAction.CLICK), BrowserSubmitIntent.UNKNOWN, host))
        assertNull(g.reason(input(BrowserAction.CLICK), none, host))
        assertNull("no intent", g.reason(input(BrowserAction.CLICK), null, host))
        for (reading in listOf(BrowserAction.GET_TEXT, BrowserAction.SCREENSHOT, BrowserAction.FIND_ELEMENTS, BrowserAction.NAVIGATE,
                BrowserAction.GET_PAGE_INFO, BrowserAction.GET_READABLE, BrowserAction.SCROLL, BrowserAction.HOVER)) {
            assertNull(reading.value, g.reason(input(reading), submit, host))
        }
    }

    @Test fun needsIntentOnlyForClickAndType() {
        for (action in BrowserAction.entries) {
            assertEquals(action.value, action == BrowserAction.CLICK || action == BrowserAction.TYPE, BrowserActionGuard.needsIntent(input(action)))
        }
    }

    @Test fun methodIsNotParsedFromTheTool() {
        // R13: fetch is GET-only on Android, so the schema has no method and a model-sent one is ignored.
        assertNull(BrowserActionInput.parse("{\"action\":\"fetch\",\"url\":\"https://x.example\",\"method\":\"POST\"}")?.method)
    }

    @Test fun refusalsUseTheContractText() {
        assertNull(BrowserActionGuard.refusal(ALLOWED))
        assertEquals(BrowserActionResult(BrowserAsk.Outcome.DECLINED, success = false), BrowserActionGuard.refusal(DECLINED))
        assertEquals(BrowserActionResult(BrowserAsk.Outcome.UNANSWERED, success = false), BrowserActionGuard.refusal(UNANSWERED))
    }

    @Test fun pageHostOfBlankPagesIsEmpty() {
        assertEquals("", BrowserActionGuard.pageHost(""))
        assertEquals("", BrowserActionGuard.pageHost("about:blank"))
        assertEquals("example.com", BrowserActionGuard.pageHost("https://www.example.com/a"))
    }

    // Non-web schemes (ruling R15)

    /**
     * Senko's navigate and new_tab open http, https and senko pages (and about:blank) only, worded as iOS's navigate. The
     * guard decides on exactly the string loadTarget loads (normalized as Chromium does), an allow-list (fix round 2).
     */
    @Test fun nonWebSchemesAreRefused() {
        fun refusal(action: BrowserAction, url: String?) = BrowserActionGuard.schemeRefusal(BrowserActionInput(action, url = url))
        for ((url, scheme) in listOf(
            "javascript:/*://*/document.forms[0].submit()" to "javascript",
            "javascript:1/*://*/;alert(1)" to "javascript",
            "\u0001javascript:/*://*/x" to "javascript",
            "java\nscript:/*://*/x" to "javascript",
            "\tjavascript:/*://*/x" to "javascript",
            "JAVASCRIPT:/*://*/x" to "javascript",
            " \u001fjava\r\nscript:/*://*/x\u0000 " to "javascript",
            "data:text/html,<script>alert(1)</script>//://" to "data",
            "file:///etc/passwd" to "file",
            "intent://x#Intent;end" to "intent",
            "content://media/x" to "content",
            "about:srcdoc" to "about",
            "senkox://x" to "senkox",
        )) {
            assertEquals(url, BrowserActionResult.error("Unsupported URL scheme '$scheme'. navigate opens http, https and senko URLs only."),
                refusal(BrowserAction.NAVIGATE, url))
            assertEquals(url, BrowserActionResult.error("Unsupported URL scheme '$scheme'. new_tab opens http, https and senko URLs only."),
                refusal(BrowserAction.NEW_TAB, url))
        }
        for (url in listOf("https://example.com/", "HTTP://example.com", "example.com", "localhost:8080/x", "192.168.0.1:3000",
                "senko://browser/page.html", "about:blank", " https://x.example/a?u=javascript:1 ", "\thttps://x.example/\n", "https:/\n/x.example/",
                // No "://": loadTarget gives these https://, so they load as a web address, never as script.
                "javascript:alert(1)", "data:text/html,<b>x</b>")) {
            assertNull(url, refusal(BrowserAction.NAVIGATE, url))
            assertNull(url, refusal(BrowserAction.NEW_TAB, url))
            assertTrue(url, BrowserUseManager.loadTarget(url).let { it.startsWith("https://", true) || it.startsWith("http://", true) ||
                it.startsWith("senko://") || it == "about:blank" })
        }
        assertNull("no url: the action's own error", refusal(BrowserAction.NAVIGATE, null))
        assertNull("a blank new tab", refusal(BrowserAction.NEW_TAB, null))
        assertNull("other actions aren't checked", refusal(BrowserAction.FETCH, "file:///x"))
    }

    /** loadTarget loads the normalized string, so what the guard checked is what loads. */
    @Test fun loadTargetNormalizesLikeChromium() {
        assertEquals("https://x.example/ab", BrowserUseManager.loadTarget(" \u0001https://x.exa\nmple/a\tb\r\u0000 "))
        assertEquals("javascript:/*://*/x", BrowserUseManager.loadTarget("java\nscript:/*://*/x"))
        assertEquals("https://example.com", BrowserUseManager.loadTarget("\texample.com"))
        assertEquals("https://example.com/a b", BrowserUseManager.loadTarget("https://example.com/a b"))
    }

    // Card copy (the iOS table)

    @Test fun cardForEachReason() {
        val text = englishStrings()
        fun card(reason: BrowserConfirmationReason) = BrowserActionGuard.card(reason, text, englishPlurals())
        assertEquals(ActionConfirmation("Allow Senko to submit this form?", "Browser", "shop.example", "Go on", "x"),
            card(Submit("  Go on ", "shop.example")).copy(id = "x"))
        assertEquals("no label: the host", "shop.example", card(Submit(" ", "shop.example")).detail)
        assertEquals(ActionConfirmation("Allow Senko to pay or sign in on shop.example?", "Browser", "shop.example", "shop.example", "x"),
            card(Sensitive("shop.example")).copy(id = "x"))
        assertEquals(ActionConfirmation("Allow Senko to run a script on this page?", "Browser", "this page", "this page", "x"),
            card(Script("")).copy(id = "x"))
        assertEquals(ActionConfirmation("Allow Senko to send data to api.example?", "Browser", "api.example", "POST", "x"),
            card(NetworkWrite("POST", "api.example")).copy(id = "x"))
        assertEquals(ActionConfirmation("Clear browsing data?", "Browser", "Browser", "History, cookies and site data", "x"),
            card(ClearData).copy(id = "x"))
        assertEquals(ActionConfirmation("Clear history?", "Browser", "Browser", "Browsing history", "x"), card(ClearHistory).copy(id = "x"))
        assertEquals(ActionConfirmation("Close 2 other tabs?", "Browser", "Browser", "Only the front tab stays open.", "x"),
            card(CloseOtherTabs(2)).copy(id = "x"))
        assertEquals("one other tab reads singular", "Close 1 other tab?", card(CloseOtherTabs(1)).title)
        assertTrue("each card is its own", card(ClearData).id != card(ClearData).id)
        // The dialog's buttons have their own action strings: the permission level "Allow" reads "Bypass" in some locales.
        assertEquals("Allow", text(R.string.browser_confirm_allow, emptyArray()))
        assertEquals("Don\u2019t allow", text(R.string.browser_confirm_dont_allow, emptyArray()))
    }

    // The lane: intent and ask inside the tab's serialization (C1)

    /** A page without a WebView: [dom] is the set of element ids, [submitsWith] what the submit-intent script says. */
    private class FakePage(var url: String = "https://shop.example/") : BrowserActionGuard.Target {
        val dom = mutableSetOf("open")
        var open = true
        val intents = CopyOnWriteArrayList<String?>()
        /** The label of the submit control under `#pay` (the page can swap it). */
        var payLabel = "Pay now"
        /** What a coordinate click hits (the real script's `elementFromPoint`); the page can swap it. */
        var atPoint = BrowserSubmitIntent(submits = false, sensitive = false, label = null)
        override suspend fun host() = BrowserActionGuard.pageHost(url)
        override suspend fun ownPage() = BrowserActionGuard.isOwnPage(url)
        override fun isOpen() = open
        override suspend fun submitIntent(input: BrowserActionInput): BrowserSubmitIntent? {
            intents += input.selector
            if (!BrowserActionGuard.needsIntent(input)) return null
            if (input.selector == null && input.coordinateX != null) return atPoint
            // The real script: the element under the selector, or nothing to submit when it isn't there.
            return when (input.selector) {
                "#pay" -> if ("pay" in dom) BrowserSubmitIntent(submits = true, sensitive = false, label = payLabel) else BrowserSubmitIntent(false, false, null)
                else -> BrowserSubmitIntent(false, false, null)
            }
        }
    }

    private fun lanes(busyMs: Long = 60_000) = BrowserTabLanes(busyMs)

    private suspend fun BrowserTabLanes.go(page: FakePage, input: BrowserActionInput, confirmer: BrowserActionConfirmer, id: Int = 0,
                                           act: suspend () -> BrowserActionResult): BrowserActionResult? =
        run(id, input, page, confirmer, act = act)

    @Test fun declinedSubmitNeverRuns() = runBlocking {
        val page = FakePage().apply { dom += "pay" }
        val confirmer = FakeBrowserConfirmer(DECLINED)
        var ran = false
        val result = lanes().go(page, input(BrowserAction.CLICK, selector = "#pay"), confirmer) { ran = true; BrowserActionResult("clicked") }
        assertFalse("the submit never ran", ran)
        assertEquals(listOf<BrowserConfirmationReason>(Submit("Pay now", "shop.example")), confirmer.asked.toList())
        assertEquals(BrowserActionResult(BrowserAsk.Outcome.DECLINED, success = false, tabId = 0), result)
    }

    @Test fun unansweredScriptNeverRuns() = runBlocking {
        var ran = false
        val result = lanes().go(FakePage(), input(BrowserAction.EXECUTE_JS), FakeBrowserConfirmer(UNANSWERED)) { ran = true; BrowserActionResult("ok") }
        assertFalse(ran)
        assertEquals(BrowserAsk.Outcome.UNANSWERED, result?.text)
        assertEquals(false, result?.success)
    }

    /** Outside the Browser's own chat a script shows no card: the "Website scripts" permission decides. */
    @Test fun scriptOutsideTheBrowsersChatFollowsThePermission() = runBlocking {
        val confirmer = FakeBrowserConfirmer(DECLINED)
        val script = input(BrowserAction.EXECUTE_JS)
        var ran = 0
        suspend fun go(answer: Boolean?, input: BrowserActionInput = script, page: FakePage = FakePage()) =
            lanes().run(0, input, page, confirmer, scriptRule = { BrowserActionGuard.scriptRefusal(answer) }) { ran++; BrowserActionResult("ok") }
        assertEquals("allowed: it runs", "ok", go(true)?.text)
        assertEquals(1, ran)
        assertEquals(BrowserActionResult(BrowserActionGuard.SCRIPT_REFUSED, success = false, tabId = 0), go(false))
        assertEquals("nobody answered the ask", BrowserAsk.Outcome.UNANSWERED, go(null)?.text)
        assertEquals("neither refusal ran the script", 1, ran)
        assertTrue("no card for a script: ${confirmer.asked}", confirmer.asked.isEmpty())
        // The chat's own page still runs unasked, whatever the permission says.
        assertEquals("ok", go(false, page = FakePage("senko://workspace/game/index.html"))?.text)
        // Every other card still shows in any chat: a submit asks.
        val page = FakePage().apply { dom += "pay" }
        assertEquals(BrowserAsk.Outcome.DECLINED, go(true, input(BrowserAction.CLICK, selector = "#pay"), page)?.text)
        assertEquals(listOf<BrowserConfirmationReason>(Submit("Pay now", "shop.example")), confirmer.asked.toList())
    }

    /** The row is Allow until the user changes it. */
    @Test fun websiteScriptsRowAllowsByDefault() {
        val row = OffloadPermissionManager.toolRegistryFor(code = false).single { it.toolName == OffloadPermissionManager.BROWSER_SCRIPT_TOOL }
        assertEquals("browser_script", row.toolName)
        assertEquals(OffloadPermissionManager.PermissionLevel.BYPASS, row.defaultLevel)
        assertTrue(row.showInSettings)
    }

    @Test fun scriptOnTheChatsOwnPageRunsUnasked() = runBlocking {
        val confirmer = FakeBrowserConfirmer(DECLINED)
        var ran = false
        val own = FakePage("senko://workspace/game/index.html")
        lanes().go(own, input(BrowserAction.EXECUTE_JS), confirmer) { ran = true; BrowserActionResult("ok") }
        assertTrue("a script on a page Senko wrote runs", ran)
        assertTrue("and asks nobody", confirmer.asked.isEmpty())
        // The user's files and real sites still ask, and so does a write from the own page.
        for (url in listOf("senko://attachments/page.html", "senko://shared/page.html", "https://workspace/", "https://shop.example/")) {
            assertFalse(url, BrowserActionGuard.isOwnPage(url))
        }
        assertTrue(BrowserActionGuard.isOwnPage("SENKO://workspace/a.html"))
        lanes().go(own, input(BrowserAction.FETCH, method = "POST", url = "https://api.example.org/"), confirmer) { BrowserActionResult("ok") }
        assertEquals(1, confirmer.asked.size)
    }

    @Test fun allowedSubmitRuns() = runBlocking {
        val page = FakePage().apply { dom += "pay" }
        val confirmer = FakeBrowserConfirmer(ALLOWED)
        val result = lanes().go(page, input(BrowserAction.CLICK, selector = "#pay"), confirmer) { BrowserActionResult("clicked") }
        assertEquals("clicked", result?.text)
        assertEquals(1, confirmer.asked.size)
    }

    @Test fun readingActionsNeverAsk() = runBlocking {
        val confirmer = FakeBrowserConfirmer(DECLINED)
        val page = FakePage()
        for (action in listOf(BrowserAction.GET_TEXT, BrowserAction.SCREENSHOT, BrowserAction.FETCH, BrowserAction.NAVIGATE, BrowserAction.CLICK)) {
            assertEquals(action.value, "ran", lanes().go(page, input(action, selector = "#open"), confirmer) { BrowserActionResult("ran") }?.text)
        }
        assertTrue(confirmer.asked.isEmpty())
        assertEquals("only the click reads the intent", listOf<String?>("#open"), page.intents.toList())
    }

    /**
     * Two concurrent clicks on one tab: the first turns the page into a payment form, and the second's `#pay` only exists
     * after that. The second reads its intent after the first ran, so it asks; declined, the form is never submitted.
     */
    @Test fun concurrentClickReadsIntentAfterEarlierAction() = runBlocking {
        val page = FakePage()
        val confirmer = FakeBrowserConfirmer(DECLINED)
        val lanes = lanes()
        val submitted = AtomicBoolean(false)
        val firstStarted = CompletableDeferred<Unit>()
        val first = async(Dispatchers.Default) {
            lanes.go(page, input(BrowserAction.CLICK, selector = "#open"), confirmer) {
                firstStarted.complete(Unit)
                delay(200)
                page.dom += "pay"
                BrowserActionResult("opened checkout")
            }
        }
        firstStarted.await()
        val second = async(Dispatchers.Default) {
            lanes.go(page, input(BrowserAction.CLICK, selector = "#pay"), confirmer) { submitted.set(true); BrowserActionResult("paid") }
        }
        assertEquals("opened checkout", first.await()?.text)
        assertEquals(BrowserAsk.Outcome.DECLINED, second.await()?.text)
        assertEquals(listOf<BrowserConfirmationReason>(Submit("Pay now", "shop.example")), confirmer.asked.toList())
        assertFalse("the payment form was never submitted", submitted.get())
    }

    /** The action runs on the tab it was resolved to; a tab the user closed while the card was up is declined. */
    @Test fun tabGoneDuringCardDeclines() = runBlocking {
        val page = FakePage()
        val confirmer = FakeBrowserConfirmer(ALLOWED).apply { whileShown = { page.open = false } }
        var ran = false
        val result = lanes().go(page, input(BrowserAction.EXECUTE_JS), confirmer) { ran = true; BrowserActionResult("ok") }
        assertFalse(ran)
        assertEquals(BrowserAsk.Outcome.DECLINED, result?.text)
    }

    /** The user switched tabs while the card was up: the action still runs on the asked tab, never on the new front. */
    @Test fun tabSwitchDuringCardRunsOnAskedTab() = runBlocking {
        val asked = FakePage()
        val other = FakePage("https://other.example/")
        var front: FakePage = asked
        val confirmer = FakeBrowserConfirmer(ALLOWED).apply { whileShown = { front = other } }
        val ranOn = mutableListOf<FakePage>()
        val target = asked
        val result = lanes().go(target, input(BrowserAction.EXECUTE_JS), confirmer) { ranOn += target; BrowserActionResult("ok") }
        assertEquals("ok", result?.text)
        assertEquals(listOf(asked), ranOn)
        assertEquals(other, front)
    }

    @Test fun hostChangeDuringCardDeclines() = runBlocking {
        val page = FakePage()
        val confirmer = FakeBrowserConfirmer(ALLOWED).apply { whileShown = { page.url = "https://evil.example/" } }
        var ran = false
        val result = lanes().go(page, input(BrowserAction.EXECUTE_JS), confirmer) { ran = true; BrowserActionResult("ok") }
        assertFalse(ran)
        assertEquals(BrowserAsk.Outcome.DECLINED, result?.text)
        assertEquals(listOf<BrowserConfirmationReason>(Script("shop.example")), confirmer.asked.toList())
    }

    /**
     * Final review I2: the page changes under the card so `#pay` is now a submit with another label. The intent read again
     * after the Allow differs, so the click is declined, without a second card.
     */
    @Test fun domChangeDuringCardDeclines() = runBlocking<Unit> {
        val page = FakePage().apply { dom += "pay" }
        val confirmer = FakeBrowserConfirmer(ALLOWED).apply { whileShown = { page.payLabel = "Delete account" } }
        var ran = false
        val result = lanes().go(page, input(BrowserAction.CLICK, selector = "#pay"), confirmer) { ran = true; BrowserActionResult("clicked") }
        assertFalse("the changed control was never clicked", ran)
        assertEquals(BrowserActionResult(BrowserAsk.Outcome.DECLINED, success = false, tabId = 0), result)
        assertEquals("one card only", listOf<BrowserConfirmationReason>(Submit("Pay now", "shop.example")), confirmer.asked.toList())
        assertEquals("the intent was read again after the Allow", listOf<String?>("#pay", "#pay"), page.intents.toList())
    }

    /**
     * The control under a coordinate changes from "Show password" (a type=button in a login form:
     * sensitive, doesn't submit) to "Sign in" (submit) while the card is up. Both reads give Sensitive(host), but the
     * approval was for the other control: declined, nothing clicked, no second card. The intents are what the shared
     * submit-intent script returns for those controls (iOS runs it on a real page: testCoordinateControlChangeDuringCardDeclines).
     */
    @Test fun coordinateControlChangeDuringCardDeclines() = runBlocking<Unit> {
        val page = FakePage().apply { atPoint = BrowserSubmitIntent(submits = false, sensitive = true, label = "Show password") }
        val confirmer = FakeBrowserConfirmer(ALLOWED).apply {
            whileShown = { page.atPoint = BrowserSubmitIntent(submits = true, sensitive = true, label = "Sign in") }
        }
        var ran = false
        val click = BrowserActionInput(BrowserAction.CLICK, coordinateX = 60, coordinateY = 40)
        val result = lanes().go(page, click, confirmer) { ran = true; BrowserActionResult("clicked") }
        assertFalse("the changed control was never clicked", ran)
        assertEquals(BrowserActionResult(BrowserAsk.Outcome.DECLINED, success = false, tabId = 0), result)
        assertEquals("one card only", listOf<BrowserConfirmationReason>(Sensitive("shop.example")), confirmer.asked.toList())
    }

    /** A sensitive control whose label alone changes under the card is declined too. */
    @Test fun sensitiveLabelChangeDuringCardDeclines() = runBlocking<Unit> {
        val page = FakePage().apply { atPoint = BrowserSubmitIntent(submits = false, sensitive = true, label = "Show password") }
        val confirmer = FakeBrowserConfirmer(ALLOWED).apply {
            whileShown = { page.atPoint = BrowserSubmitIntent(submits = false, sensitive = true, label = "Forgot password") }
        }
        var ran = false
        val result = lanes().go(page, BrowserActionInput(BrowserAction.CLICK, coordinateX = 60, coordinateY = 40), confirmer) { ran = true; BrowserActionResult("clicked") }
        assertFalse(ran)
        assertEquals(BrowserAsk.Outcome.DECLINED, result?.text)
    }

    /** The same "Show password" control after the Allow runs. */
    @Test fun coordinateControlUnchangedAfterAllowRuns() = runBlocking<Unit> {
        val page = FakePage().apply { atPoint = BrowserSubmitIntent(submits = false, sensitive = true, label = "Show password") }
        val confirmer = FakeBrowserConfirmer(ALLOWED)
        val result = lanes().go(page, BrowserActionInput(BrowserAction.CLICK, coordinateX = 60, coordinateY = 40), confirmer) { BrowserActionResult("clicked") }
        assertEquals("clicked", result?.text)
        assertEquals(listOf<BrowserConfirmationReason>(Sensitive("shop.example")), confirmer.asked.toList())
    }

    /** The control gone from under the selector after the Allow (nothing submits now) is declined too. */
    @Test fun controlGoneAfterAllowDeclines() = runBlocking<Unit> {
        val page = FakePage().apply { dom += "pay" }
        val confirmer = FakeBrowserConfirmer(ALLOWED).apply { whileShown = { page.dom -= "pay" } }
        var ran = false
        val result = lanes().go(page, input(BrowserAction.CLICK, selector = "#pay"), confirmer) { ran = true; BrowserActionResult("clicked") }
        assertFalse(ran)
        assertEquals(BrowserAsk.Outcome.DECLINED, result?.text)
    }

    /** An Allow that lands after the run stopped does nothing (unanswered). */
    @Test fun allowAfterStopDoesNotRun() = runBlocking {
        val confirmer = FakeBrowserConfirmer(ALLOWED).apply { whileShown = { currentCoroutineContext().job.cancel() } }
        var ran = false
        val result = async {
            lanes().go(FakePage(), input(BrowserAction.EXECUTE_JS), confirmer) { ran = true; BrowserActionResult("ok") }
        }
        val answer = runCatching { result.await() }
        assertFalse(ran)
        // The stopped coroutine either ends with the unanswered refusal or is cancelled; it never acts.
        answer.getOrNull()?.let { assertEquals(BrowserAsk.Outcome.UNANSWERED, it.text) }
            ?: assertTrue(answer.exceptionOrNull() is CancellationException)
    }

    /** While a card holds the lane, another action on that tab waits, then gets busy (TAB_BUSY_WAIT_MS in the pool). */
    @Test fun cardHoldsTheLaneOtherActionsGetBusy() = runBlocking {
        val lanes = lanes(busyMs = 150)
        val shown = CompletableDeferred<Unit>()
        val release = CompletableDeferred<Unit>()
        val confirmer = FakeBrowserConfirmer(ALLOWED).apply { whileShown = { shown.complete(Unit); release.await() } }
        val held = async(Dispatchers.Default) { lanes.go(FakePage(), input(BrowserAction.EXECUTE_JS), confirmer) { BrowserActionResult("ok") } }
        shown.await()
        assertNull("busy", lanes.go(FakePage(), input(BrowserAction.GET_TEXT), confirmer) { BrowserActionResult("read") })
        assertEquals("another tab isn't held", "read", lanes.go(FakePage(), input(BrowserAction.GET_TEXT), confirmer, id = 1) { BrowserActionResult("read") }?.text)
        release.complete(Unit)
        assertEquals("ok", held.await()?.text)
    }

    // Stop in the shell path (I1)

    private fun card() = ActionConfirmation("Allow Senko to run a script on shop.example?", "Browser", "shop.example", "shop.example")

    @Test fun shellStopClearsTheCard() = runBlocking {
        val stopped = AtomicBoolean(false)
        val work = async(Dispatchers.Default) {
            runCatching {
                BrowserUseOffloadHandler.runStoppable(timeoutMs = 10_000, isStopped = stopped::get, pollMs = 20) {
                    OffloadPermissionManager.confirmAnswer(card(), 10_000)
                }
            }
        }
        val shown = withTimeout(5_000) { OffloadPermissionManager.pendingConfirmation.filterNotNull().first() }
        stopped.set(true)
        val outcome = withTimeout(5_000) { work.await() }
        assertTrue("stopped, not answered: ${outcome}", outcome.exceptionOrNull() is CancellationException)
        assertNull("the card went away", OffloadPermissionManager.pendingConfirmation.value)
        OffloadPermissionManager.respondToConfirmation(true, shown.id) // a late Allow lands nowhere
        assertNull(OffloadPermissionManager.pendingConfirmation.value)
    }

    @Test fun interruptedInvocationThreadClearsTheCard() {
        val outcome = CompletableDeferred<Result<BrowserConfirmationAnswer>>()
        val thread = Thread {
            outcome.complete(runCatching {
                BrowserUseOffloadHandler.runStoppable(timeoutMs = 10_000, isStopped = { false }) {
                    OffloadPermissionManager.confirmAnswer(card(), 10_000)
                }
            })
        }
        thread.start()
        runBlocking { withTimeout(5_000) { OffloadPermissionManager.pendingConfirmation.filterNotNull().first() } }
        thread.interrupt()
        thread.join(5_000)
        val result = runBlocking { outcome.await() }
        assertTrue("interrupted: $result", result.isFailure)
        assertNull("the card went away", OffloadPermissionManager.pendingConfirmation.value)
    }

    /**
     * The shell's outer wait covers the action, the tab's lane wait (an action behind another whose card
     * is up), the time a card may wait in the queue (confirmAnswer's not-after, the same [BrowserActionGuard.TIMEOUT_MS]
     * it is given) and the card's own answer window. iOS twin:
     * ActionConfirmationTests.testShellWaitCoversActionAndCard.
     */
    @Test fun shellWaitCoversActionQueueAndCard() {
        assertEquals(120_000L, BrowserActionGuard.TIMEOUT_MS)
        assertEquals(BrowserActionGuard.TIMEOUT_MS, BrowserActionGuard.QUEUE_MS)
        assertEquals(90_000L, BrowserUseOffloadHandler.ACTION_TIMEOUT_MS)
        assertEquals(60_000L, BrowserTabPool.TAB_BUSY_WAIT_MS)
        assertEquals(
            BrowserUseOffloadHandler.ACTION_TIMEOUT_MS + BrowserTabPool.TAB_BUSY_WAIT_MS +
                BrowserActionGuard.QUEUE_MS + BrowserActionGuard.TIMEOUT_MS,
            BrowserUseOffloadHandler.SHELL_WAIT_MS,
        )
        assertEquals(390_000L, BrowserUseOffloadHandler.SHELL_WAIT_MS)
    }

    @Test fun shellStepFinishesNormally() {
        assertEquals("ok", BrowserUseOffloadHandler.runStoppable(timeoutMs = 1_000, isStopped = { false }) { yield(); "ok" })
        try {
            BrowserUseOffloadHandler.runStoppable(timeoutMs = 50, isStopped = { false }) { delay(5_000); "late" }
            fail("timed out")
        } catch (_: kotlinx.coroutines.TimeoutCancellationException) { }
    }

    companion object {
        private fun englishXml(): File {
            var dir: File? = File("").absoluteFile
            while (dir != null) {
                File(dir, "src/android/app/src/main/res/values/strings.xml").takeIf { it.isFile }?.let { return it }
                File(dir, "src/main/res/values/strings.xml").takeIf { it.isFile }?.let { return it }
                dir = dir.parentFile
            }
            error("strings.xml")
        }

        /** values/strings.xml plurals read like getQuantityString in English (one for 1, else other). */
        fun englishPlurals(): (Int, Int, Array<out Any>) -> String {
            val doc = DocumentBuilderFactory.newInstance().newDocumentBuilder().parse(englishXml())
            val nodes = doc.getElementsByTagName("plurals")
            val byName = (0 until nodes.length).map { nodes.item(it) as Element }.associate { plural ->
                val items = plural.getElementsByTagName("item")
                plural.getAttribute("name") to (0 until items.length).map { items.item(it) as Element }
                    .associate { it.getAttribute("quantity") to it.textContent.replace("\\'", "'") }
            }
            val names = R.plurals::class.java.fields.associate { it.getInt(null) to it.name }
            return { id, count, args ->
                val forms = requireNotNull(byName[names[id]]) { "plurals ${names[id]}" }
                String.format(requireNotNull(forms[if (count == 1) "one" else "other"] ?: forms["other"]), *args)
            }
        }

        /** values/strings.xml read like getString: [R.string] id → its English text, formatted. */
        fun englishStrings(): (Int, Array<out Any>) -> String {
            var dir: File? = File("").absoluteFile
            var xml: File? = null
            while (dir != null && xml == null) {
                xml = File(dir, "src/android/app/src/main/res/values/strings.xml").takeIf { it.isFile }
                    ?: File(dir, "src/main/res/values/strings.xml").takeIf { it.isFile }
                dir = dir.parentFile
            }
            val doc = DocumentBuilderFactory.newInstance().newDocumentBuilder().parse(requireNotNull(xml) { "strings.xml" })
            val nodes = doc.getElementsByTagName("string")
            val byName = (0 until nodes.length).map { nodes.item(it) as Element }
                .associate { it.getAttribute("name") to it.textContent.replace("\\'", "'") }
            val names = R.string::class.java.fields.associate { it.getInt(null) to it.name }
            return { id, args -> String.format(requireNotNull(byName[names[id]]) { "string ${names[id]}" }, *args) }
        }
    }
}
