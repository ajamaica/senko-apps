package com.usesenko.app.browser

import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import java.util.UUID
import kotlin.coroutines.resume
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.delay
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.suspendCancellableCoroutine
import kotlinx.coroutines.withContext
import org.json.JSONArray
import org.json.JSONObject
import org.json.JSONTokener
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith

/**
 * The fill_form and submit-intent page scripts on src/shared/browser/fixtures/forms.html in a real WebView, case by case
 * from fill-form-cases.json and submit-intent-cases.json (copied to assets/browser-fixtures/ by copyBrowserTestAssets).
 * iOS twin: SenkoTests/Browser/BrowserFormScriptTests.swift.
 */
@RunWith(AndroidJUnit4::class)
class BrowserFormScriptTest {
    private val context = InstrumentationRegistry.getInstrumentation().targetContext
    private lateinit var pool: BrowserTabPool
    private val manager: BrowserUseManager get() = pool.activeManager!!

    private fun fixture(name: String): String =
        InstrumentationRegistry.getInstrumentation().context.assets.open("browser-fixtures/$name").bufferedReader().use { it.readText() }

    @Before fun setUp() = runBlocking {
        InstrumentationRegistry.getInstrumentation().runOnMainSync {
            pool = BrowserTabPool(context).apply { setSession(UUID.randomUUID().toString()); ensureTabForUI() }
        }
        withContext(Dispatchers.Main) {
            manager.webView.layout(0, 0, 1080, 2340)
            manager.webView.loadDataWithBaseURL("https://forms.example/", fixture("forms.html"), "text/html", "utf-8", null)
        }
        var ready = false
        repeat(100) {
            if (!ready) {
                ready = js("document.getElementById('h-go') !== null") == "true"
                if (!ready) delay(50)
            }
        }
        if (!ready) throw AssertionError("forms.html loaded")
        // Counts submits and the events the fill fires, so "never submits" and "input + change" are checked.
        js("""
            window.__t = { submits: 0, input: 0, change: 0 };
            document.addEventListener('submit', function (e) { window.__t.submits++; e.preventDefault(); }, true);
            document.addEventListener('input', function () { window.__t.input++; }, true);
            document.addEventListener('change', function () { window.__t.change++; }, true);
            true
        """.trimIndent())
        Unit
    }

    @After fun tearDown() {
        runBlocking { pool.tabs.value.forEach { pool.closeTabFromUI(it.id) } }
    }

    /** Evaluates [script]; the raw JSON WebView hands back. */
    private suspend fun js(script: String): String = withContext(Dispatchers.Main) {
        suspendCancellableCoroutine { done -> manager.webView.evaluateJavascript(script) { if (done.isActive) done.resume(it ?: "null") } }
    }

    /** Evaluates [script], which returns a JSON string, and decodes that string. */
    private suspend fun jsString(script: String): String = JSONTokener(js(script)).nextValue() as String

    private fun counts(raw: String): JSONObject = JSONObject(raw)

    @Test fun fillFormCases() = runBlocking {
        val cases = JSONArray(fixture("fill-form-cases.json"))
        var filled = 0
        for (i in 0 until cases.length()) {
            val case = cases.getJSONObject(i)
            val name = case.getString("case")
            val given = case.getJSONArray("fields")
            val fields = List(given.length()) { BrowserFillField(given.getJSONObject(it).getString("field"), given.getJSONObject(it).getString("value")) }
            val results = BrowserFillResult.parse(jsString(BrowserUseJS.fillFormScript(fields)))
            val wanted = case.getJSONArray("expected")
            val expected = List(wanted.length()) {
                val e = wanted.getJSONObject(it)
                BrowserFillResult(e.getString("field"), e.getString("result"), if (e.has("value")) e.getString("value") else null)
            }
            assertEquals(name, expected, results)
            filled += expected.count { it.result == "filled" }
        }
        val t = counts(jsString("JSON.stringify(window.__t)"))
        assertEquals("fill_form never submits", 0, t.getInt("submits"))
        assertEquals("one input event per filled field", filled, t.getInt("input"))
        assertEquals("one change event per filled field", filled, t.getInt("change"))
        assertEquals("refused fields keep their value", "",
            jsString("['#c-pass', '#d-card', '#d-name'].map(function (s) { return document.querySelector(s).value; }).join('')"))
        assertEquals("no navigation", "", jsString("location.hash"))
    }

    /** Each filled field gets a brief outline that goes away again. */
    @Test fun fillOutlinesThenRestores() = runBlocking {
        jsString(BrowserUseJS.fillFormScript(listOf(BrowserFillField("Title", "Hi"))))
        assertEquals("solid", jsString("document.getElementById('g-title').style.outlineStyle"))
        delay(2_000)
        assertEquals("", jsString("document.getElementById('g-title').style.outlineStyle"))
    }

    /**
     * get_backbone leaves out card and password values and says one is there; fill_form refuses the same fields. The
     * placeholder tells the fields apart: an id would itself be read by the rule. iOS twin: BrowserPageScriptTests.
     */
    @Test fun backboneHidesCardAndPasswordValues() = runBlocking {
        val raw = checkTypedFields(listOf(
            Triple("<input type='text' name='q'", "coffee", "text val=coffee"),
            Triple("<input type='password'", "hunter2", "password val=(hidden)"),
            Triple("<input type='text' autocomplete='current-password'", "hunter2", "text val=(hidden)"),
            Triple("<input type='tel' autocomplete='cc-number'", "4242424242424242", "tel val=(hidden)"),
            Triple("<input type='text' name='cardnumber'", "4242 4242", "text val=(hidden)"),
            Triple("<input type='text' id='cvc'", "123", "text val=(hidden)"),
            Triple("<input type='text' name='exp-month'", "12", "text val=(hidden)"),
            Triple("<input type='text' autocomplete='one-time-code'", "482913", "text val=(hidden)"),
            Triple("<input type='text' name='user[password]'", "hunter2", "text val=(hidden)"),
            Triple("<input type='email' name='email'", "a@b.co", "email val=a@b.co"),
            Triple("<input type='submit' name='pay-by-card'", "Pay by card", "submit val=Pay by card"),
            Triple("<input type='password'", "", "password"),
            Triple("<input type='text' name='expMM'", "12", "text val=(hidden)"),
            Triple("<input type='text' name='expiry'", "12/31", "text val=(hidden)"),
            Triple("<input type='text' name='exp_years'", "7", "text val=7"),
            Triple("<input type='text' name='txtCcNum'", "4242", "text val=(hidden)"),
            Triple("<input type='text' name='billingCCNumber'", "4242", "text val=(hidden)"),
        ))
        for (secret in listOf("hunter2", "4242", "482913")) assertFalse(secret, raw.contains(secret))
    }

    /** Without a card number field, only names that say "card" or "cc" make an expiry date the card's. */
    @Test fun backboneKeepsOtherExpiryDatesReadable() = runBlocking {
        checkTypedFields(listOf(
            Triple("<input type='text' name='cc-exp'", "12/31", "text val=(hidden)"),
            Triple("<input type='text' name='ccexp'", "1231", "text val=(hidden)"),
            Triple("<input type='text' name='cc_month'", "12", "text val=(hidden)"),
            Triple("<input type='text' name='inputCcExp'", "12/31", "text val=(hidden)"),
            Triple("<input type='text' name='verification_value'", "123", "text val=(hidden)"),
            Triple("<input type='text' name='expiry'", "12/31", "text val=12/31"),
            Triple("<input type='text' name='passport_expiry'", "2031-05-01", "text val=2031-05-01"),
            Triple("<input type='text' name='acc_number'", "99881", "text val=99881"),
            Triple("<input type='text' name='accNumber'", "99882", "text val=99882"),
            Triple("<input type='text' name='success_num'", "3", "text val=3"),
            Triple("<input type='radio' name='card_type'", "visa", "radio val=visa"),
        ))
        Unit
    }

    /** Puts [cases] (field, typed value, what the snapshot says) on the page, checks the snapshot and fill_form, returns the snapshot. */
    private suspend fun checkTypedFields(cases: List<Triple<String, String, String>>): String {
        val html = cases.withIndex().joinToString("") { (i, c) ->
            "${c.first} placeholder='f$i' style='display:block;width:200px;height:24px;margin:4px'>"
        }
        js("document.body.innerHTML = ${JSONObject.quote(html)}; true")
        cases.forEachIndexed { i, c -> js("document.querySelector('[placeholder=f$i]').value = '${c.second}'; true") }
        val raw = jsString(BrowserUseJS.getBackbone(5))
        val inputs = mutableSetOf<String>()
        fun collect(nodes: JSONArray) {
            for (n in 0 until nodes.length()) {
                val node = nodes.getJSONObject(n)
                if (node.has("input")) inputs += node.getString("input")
                node.optJSONArray("children")?.let { collect(it) }
            }
        }
        collect(JSONObject(raw).getJSONArray("backbone"))
        assertEquals(cases.mapIndexed { i, c -> "${c.third} ph=f$i" }.toSet(), inputs)

        val typed = cases.withIndex().filter { (_, c) -> c.second.isNotEmpty() && listOf("'submit'", "'radio'").none { it in c.first } }
        val results = BrowserFillResult.parse(jsString(BrowserUseJS.fillFormScript(typed.map { BrowserFillField("[placeholder=f${it.index}]", "x") })))!!
        assertEquals(typed.map { it.value.third.endsWith("(hidden)") }, results.map { it.result != "filled" })
        return raw
    }

    @Test fun submitIntentCases() = runBlocking {
        val cases = JSONObject(fixture("submit-intent-cases.json")).getJSONArray("cases")
        for (i in 0 until cases.length()) {
            val case = cases.getJSONObject(i)
            val name = case.getString("case")
            val selector = case.getString("selector")
            val input = when (case.getString("action")) {
                "click" -> BrowserActionInput(BrowserAction.CLICK, selector = selector)
                "type_enter" -> BrowserActionInput(BrowserAction.TYPE, selector = selector, text = "hello\n")
                else -> throw AssertionError("unknown action in $name")
            }
            val e = case.getJSONObject("expected")
            val expected = BrowserSubmitIntent(e.getBoolean("submits"), e.getBoolean("sensitive"), if (e.isNull("label")) null else e.getString("label"))
            assertEquals(name, expected, manager.submitIntent(input))
        }
        assertEquals("submit intent never submits", 0, counts(jsString("JSON.stringify(window.__t)")).getInt("submits"))
    }

    /** Only a click, or a type that ends with Enter, has an intent; a click by point reads the element there. */
    @Test fun submitIntentOnlyForClickAndEnter() = runBlocking {
        assertNull(manager.submitIntent(BrowserActionInput(BrowserAction.TYPE, selector = "#b-email", text = "hello")))
        assertNull(manager.submitIntent(BrowserActionInput(BrowserAction.GET_TEXT, selector = "#b-send")))
        js("document.getElementById('c-signin').scrollIntoView(); true")
        val point = JSONObject(jsString("""
            (function () { var r = document.getElementById('c-signin').getBoundingClientRect();
            return JSON.stringify({ x: Math.round(r.left + r.width / 2), y: Math.round(r.top + r.height / 2) }); })()
        """.trimIndent()))
        val byPoint = manager.submitIntent(BrowserActionInput(BrowserAction.CLICK, coordinateX = point.getInt("x"), coordinateY = point.getInt("y")))
        assertEquals(BrowserSubmitIntent(submits = true, sensitive = true, label = "Sign in"), byPoint)
        assertEquals(BrowserSubmitIntent(false, false, null), manager.submitIntent(BrowserActionInput(BrowserAction.CLICK, selector = "#nothing-here")))
        assertFalse(BrowserSubmitIntent.pressesEnter("hello"))
    }

    /** browser_use type with text ending in "\n" (ruling R11): Enter's keys fire with keyCode 13 and an input in a form submits; a textarea doesn't. */
    @Test fun typeEnterSubmitsInputButNotTextarea() = runBlocking {
        js("window.__keys = []; document.addEventListener('keydown', function (e) { window.__keys.push(e.key + ':' + e.code + ':' + e.keyCode); }, true); true")
        val blocked = jsString(BrowserUseJS.type("#b-email", "hello\n"))
        assertEquals("validation stopped it", false, JSONObject(blocked).getBoolean("submitted"))
        assertEquals("0", jsString("String(window.__t.submits)"))
        val typed = jsString(BrowserUseJS.type("#b-email", "ada@example.com\n"))
        assertEquals(true, JSONObject(typed).getBoolean("submitted"))
        assertEquals("1|ada@example.com|true", jsString("window.__t.submits + '|' + document.getElementById('b-email').value + '|' + (window.__keys.indexOf('Enter:Enter:13') !== -1)"))
        val area = jsString(BrowserUseJS.type("#b-message", "hi\r\n"))
        assertEquals(false, JSONObject(area).getBoolean("submitted"))
        assertEquals("a textarea gets no submit", "1|hi", jsString("window.__t.submits + '|' + document.getElementById('b-message').value"))
        assertFalse(jsString(BrowserUseJS.type("#g-title", "no enter")).contains("pressedEnter"))
        js("document.getElementById('h-q').addEventListener('keydown', function (e) { if (e.key === 'Enter') e.preventDefault(); }); true")
        jsString(BrowserUseJS.type("#h-q", "jobs\n"))
        assertEquals("a page that cancels Enter's keydown keeps the form", "1", jsString("String(window.__t.submits)"))
    }
}
