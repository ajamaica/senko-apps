package com.usesenko.app.browser.ask

import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import com.usesenko.app.browser.BrowserBookmarkStore
import com.usesenko.app.browser.BrowserHistoryStore
import com.usesenko.app.browser.BrowserTabPool
import java.io.File
import java.util.UUID
import kotlin.coroutines.resume
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.delay
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.suspendCancellableCoroutine
import kotlinx.coroutines.withContext
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith

/**
 * The host on a real [BrowserTabPool] with real WebViews (the JVM BrowserEditorHostTest fakes the tabs): find's count and
 * the note's form line run the page scripts on local pages, and the pool's tab limit gives `tooManyTabs`.
 * iOS twin: testFindCountsMatches / testNoteFormLineSkipsLoneSearch / testPoolFailuresUseContractRefusals.
 */
@RunWith(AndroidJUnit4::class)
class BrowserEditorHostPageTest {
    private val context = InstrumentationRegistry.getInstrumentation().targetContext
    private lateinit var folder: File
    private lateinit var pool: BrowserTabPool
    private lateinit var host: BrowserEditorHost

    private val ui = object : BrowserHostUi {
        override fun showFind(text: String) {}
        override fun setZoom(percent: Int) {}
        override suspend fun pageSelection(): String? = null
    }

    @Before fun setUp() {
        folder = File(context.cacheDir, "browser-ask-${UUID.randomUUID()}").apply { mkdirs() }
        InstrumentationRegistry.getInstrumentation().runOnMainSync {
            pool = BrowserTabPool(context).apply { setSession(UUID.randomUUID().toString()); ensureTabForUI() }
            host = BrowserEditorHost(pool, BrowserBookmarkStore(File(folder, "bookmarks.json")), BrowserHistoryStore(File(folder, "history.json")), ui, context)
        }
    }

    @After fun tearDown() {
        InstrumentationRegistry.getInstrumentation().runOnMainSync { host.release() }
        runBlocking { pool.tabs.value.forEach { pool.closeTabFromUI(it.id) } }
        folder.deleteRecursively()
    }

    private suspend fun js(script: String): String = withContext(Dispatchers.Main) {
        suspendCancellableCoroutine { done ->
            pool.activeManager!!.webView.evaluateJavascript(script) { if (done.isActive) done.resume(it) }
        }
    }

    /** Loads [html] into the front tab and waits until that page, not the one before, is up. */
    private suspend fun loadPage(html: String) {
        val token = "p" + UUID.randomUUID().toString().replace("-", "")
        withContext(Dispatchers.Main) {
            pool.activeManager!!.webView.loadDataWithBaseURL("https://example.com/", "$html<p id=$token>ready</p>", "text/html", "utf-8", null)
        }
        repeat(100) {
            if (js("document.getElementById('$token') !== null") == "true") return
            delay(50)
        }
        throw AssertionError("the local page loaded")
    }

    private suspend fun call(json: String) = withContext(Dispatchers.Main) { host.handle(BrowserAsk.TOOL_NAME, json) }
    private suspend fun noteHasForm(): Boolean =
        withContext(Dispatchers.Main) { host.contextNote() }.split("\n").contains(BrowserAsk.Note.FORM)

    @Test fun followsTheVisibleTabWhileAttached() {
        assertTrue(pool.followsVisibleTab)
        InstrumentationRegistry.getInstrumentation().runOnMainSync { host.release() }
        assertFalse(pool.followsVisibleTab)
    }

    @Test fun findCountsMatches() = runBlocking {
        loadPage("<p>Hello hello HELLO there</p>")
        assertEquals("Found 3 matches for \"hello\" on the page.", call("{\"action\":\"find\",\"text\":\"hello\"}").text)
        assertFalse(noteHasForm())
    }

    /** contextNote `_formRule`: a lone search form isn't a form; two fields, a password or a payment field is. */
    @Test fun noteFormLineSkipsLoneSearch() = runBlocking {
        loadPage("<form role=search><input name=q><button>Go</button></form>")
        assertFalse("role=search", noteHasForm())
        loadPage("<form><input type=search name=q></form>")
        assertFalse("one search field", noteHasForm())
        loadPage("<input name=loose><input name=other>")
        assertFalse("fields outside a form don't count", noteHasForm())
        loadPage("<form><input name=name><input type=email name=mail></form>")
        assertTrue("two fields", noteHasForm())
        loadPage("<form><input type=password name=pw></form>")
        assertTrue("a password field", noteHasForm())
        loadPage("<form><input name=card autocomplete='billing cc-number'></form>")
        assertTrue("a payment field", noteHasForm())
    }

    @Test fun poolLimitGivesTooManyTabs() = runBlocking {
        repeat(BrowserTabPool.MAX_TABS - pool.tabs.value.size) {
            assertTrue(call("{\"action\":\"new_tab\"}").success)
        }
        val full = call("{\"action\":\"new_tab\",\"url\":\"example.com\"}")
        assertEquals(BrowserAsk.Refusal.TOO_MANY_TABS, full.text)
        assertFalse(full.success)
        val front = pool.selectedTabId.value
        assertTrue(withContext(Dispatchers.Main) { host.contextNote() }.startsWith("Front tab $front: about:blank — about:blank"))
    }
}
