package com.usesenko.app.browser.ask

import com.usesenko.app.ui.chat.EDITOR_BUILT_IN_TOOL_NAMES
import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File

/**
 * Ask Senko in the Browser, the shared contract: the tool, prompt section, note lines, refusals, results and limits word
 * for word src/shared/browser/agent-prompts.json, which iOS's BrowserAskTests compares too. iOS twin: BrowserAskTests.swift.
 */
class BrowserAskTest {
    private fun shared(path: String): File =
        listOf(File("../../shared/$path"), File("../../../shared/$path")).first { it.isFile }

    private val fixture = JSONObject(shared("browser/agent-prompts.json").readText())

    private fun keys(obj: JSONObject): Set<String> = obj.keys().asSequence().filterNot { it.startsWith("_") }.toSet()
    private fun strings(array: JSONArray): List<String> = List(array.length()) { array.getString(it) }

    @Test fun promptSectionStopsBeforePayment() {
        assertTrue(BrowserAsk.PROMPT_SECTION.contains("stop before a payment method is chosen"))
        assertTrue(BrowserAsk.PROMPT_SECTION.contains("leave the browser alone until the user answers"))
        // Paying is not something the tool offers to confirm: the person pays.
        assertTrue(BrowserAsk.PROMPT_SECTION.contains("- Submitting a form, signing in, running scripts,"))
        assertFalse(BrowserAsk.PROMPT_SECTION.contains("paying"))
    }

    @Test fun stringsMatchSharedJson() {
        assertEquals(setOf("askTool", "promptSection", "contextNote", "refusals", "results", "limits"), keys(fixture))

        val spec = fixture.getJSONObject("askTool")
        val tool = BrowserAsk.TOOL
        assertEquals(spec.getString("name"), BrowserAsk.TOOL_NAME)
        assertEquals(spec.getString("name"), tool.name)
        assertEquals(spec.getString("description"), tool.description)
        val params = spec.getJSONArray("parameters")
        val names = List(params.length()) { params.getJSONObject(it).getString("name") }
        assertEquals("the parameters, in order", names, tool.propertyOrdering)
        assertEquals(names, tool.parameters.keys.toList())
        for (i in 0 until params.length()) {
            val p = params.getJSONObject(i)
            val name = p.getString("name")
            val mine = tool.parameters.getValue(name)
            assertEquals(name, p.getString("type"), mine.type)
            assertEquals(name, p.getString("description"), mine.description)
            assertEquals(name, p.optJSONArray("enum")?.let(::strings), mine.enumValues)
        }
        assertEquals("the action enum", strings(params.getJSONObject(0).getJSONArray("enum")), BrowserAsk.ACTIONS)
        assertEquals(strings(spec.getJSONArray("required")), tool.required)
        assertEquals(fixture.getString("promptSection"), BrowserAsk.PROMPT_SECTION)

        val note = mapOf(
            "front" to BrowserAsk.Note.FRONT, "tabs" to BrowserAsk.Note.TABS, "loading" to BrowserAsk.Note.LOADING,
            "form" to BrowserAsk.Note.FORM, "selection" to BrowserAsk.Note.SELECTION, "closed" to BrowserAsk.Note.CLOSED,
            "moreTabs" to BrowserAsk.Note.MORE_TABS,
        )
        val noteJson = fixture.getJSONObject("contextNote")
        assertEquals(keys(noteJson), note.keys)
        for ((key, mine) in note) assertEquals(key, noteJson.getString(key), mine)

        val refusals = mapOf(
            "unknownAction" to BrowserAsk.Refusal.UNKNOWN_ACTION, "noSuchTab" to BrowserAsk.Refusal.NO_SUCH_TAB,
            "tooManyTabs" to BrowserAsk.Refusal.TOO_MANY_TABS, "noEarlierPage" to BrowserAsk.Refusal.NO_EARLIER_PAGE,
            "noLaterPage" to BrowserAsk.Refusal.NO_LATER_PAGE,
            "badUrl" to BrowserAsk.Refusal.BAD_URL, "badFields" to BrowserAsk.Refusal.BAD_FIELDS,
            "passwordField" to BrowserAsk.Refusal.PASSWORD_FIELD, "paymentField" to BrowserAsk.Refusal.PAYMENT_FIELD,
            "notFound" to BrowserAsk.Refusal.NOT_FOUND, "fieldNotFound" to BrowserAsk.Refusal.FIELD_NOT_FOUND,
            "missingParam" to BrowserAsk.Refusal.MISSING_PARAM, "zoomRange" to BrowserAsk.Refusal.ZOOM_RANGE,
            "closed" to BrowserAsk.Refusal.CLOSED,
        )
        val refusalsJson = fixture.getJSONObject("refusals")
        assertEquals(keys(refusalsJson), refusals.keys)
        for ((key, mine) in refusals) assertEquals(key, refusalsJson.getString(key), mine)

        val results = fixture.getJSONObject("results")
        assertEquals(keys(results), BrowserAsk.Outcome.ALL.keys)
        for ((key, mine) in BrowserAsk.Outcome.ALL) assertEquals(key, results.getString(key), mine)

        val limits = mapOf(
            "tabsCap" to BrowserAsk.Limits.TABS_CAP, "selectionCap" to BrowserAsk.Limits.SELECTION_CAP,
            "listCap" to BrowserAsk.Limits.LIST_CAP, "zoomMin" to BrowserAsk.Limits.ZOOM_MIN,
            "zoomMax" to BrowserAsk.Limits.ZOOM_MAX, "scriptDeadlineSeconds" to BrowserAsk.Limits.SCRIPT_DEADLINE_SECONDS,
        )
        val limitsJson = fixture.getJSONObject("limits")
        assertEquals(keys(limitsJson), limits.keys)
        for ((key, mine) in limits) assertEquals(key, limitsJson.getDouble(key), mine.toDouble(), 0.0)
    }

    @Test fun actionsMatchTheDescriptions() {
        val listed = BrowserAsk.ACTIONS.dropLast(1).joinToString(", ") + " or " + BrowserAsk.ACTIONS.last()
        assertTrue(BrowserAsk.TOOL.description.endsWith("action is $listed."))
        assertEquals("Unknown action. Use $listed.", BrowserAsk.Refusal.UNKNOWN_ACTION)
    }

    /** contextNote `_selectionRule`: UTF-16 units, never half a character. */
    @Test fun selectionPrefixCountsUtf16Units() {
        assertEquals("ab", BrowserAsk.prefixUtf16("abc", 2))
        val split = "a".repeat(499) + "😀b"
        assertEquals("the emoji's lead surrogate goes", "a".repeat(499), BrowserAsk.prefixUtf16(split, 500))
        assertEquals("a".repeat(499) + "😀", BrowserAsk.prefixUtf16(split, 501))
        assertEquals("é漢", BrowserAsk.prefixUtf16("é漢", 500))
    }

    @Test fun toolIsNotABuiltIn() {
        assertFalse(BrowserAsk.TOOL_NAME in EDITOR_BUILT_IN_TOOL_NAMES)
    }
}
