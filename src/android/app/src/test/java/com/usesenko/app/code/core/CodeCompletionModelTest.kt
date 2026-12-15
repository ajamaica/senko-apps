package com.usesenko.app.code.core

import com.usesenko.app.decks.office.SlidesSharedCases
import kotlinx.serialization.json.JsonElement
import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Test

/**
 * Phase 5 Android-B: the completion model against src/shared/code/completion-cases.json (filter and order, what an accept
 * applies, the selection after it, which typing keeps a list, the prefix before the caret) and the engine's item shape
 * read tolerantly. iOS twin: CodeCompletionTests.testModelMatchesSharedCases.
 */
class CodeCompletionModelTest {
    private val cases = SlidesSharedCases.read("shared/code/completion-cases.json")

    private fun element(value: Any): JsonElement = codeJson.parseToJsonElement(if (value is String) JSONObject.quote(value) else value.toString())

    private fun pos(obj: JSONObject) = CodePos(obj.getInt("line"), obj.getInt("col"))

    private fun edits(array: JSONArray) = List(array.length()) { i ->
        val e = array.getJSONObject(i)
        CodeTextEdit(pos(e.getJSONObject("start")), pos(e.getJSONObject("end")), e.getString("text"))
    }

    @Test fun modelMatchesSharedCases() {
        val filter = cases.getJSONArray("filter")
        assert(filter.length() > 0)
        for (i in 0 until filter.length()) {
            val entry = filter.getJSONObject(i)
            val name = entry.getString("name")
            val rows = entry.getJSONArray("items")
            val items = List(rows.length()) { CodeCompletionItem.of(element(rows.getJSONObject(it)))!! }
            val model = CodeCompletionModel().update(items, 1, "")
            val expect = entry.getJSONArray("expect").let { a -> List(a.length()) { a.getString(it) } }
            assertEquals(name, expect, model.filtered(entry.getString("prefix")).map { it.label })
        }
        val editCases = cases.getJSONArray("edits")
        assert(editCases.length() > 0)
        for (i in 0 until editCases.length()) {
            val entry = editCases.getJSONObject(i)
            val name = entry.getString("name")
            val item = CodeCompletionItem.of(element(entry.getJSONObject("item")))
            assertNotNull(name, item)
            val found = CodeCompletionModel.edits(item!!, pos(entry.getJSONObject("caret")), entry.getLong("revision"),
                entry.getLong("listRevision"), entry.getString("line"))
            if (entry.isNull("expect")) assertNull(name, found) else assertEquals(name, edits(entry.getJSONArray("expect")), found)
            if (!entry.isNull("selection") && found != null) {
                val sel = entry.getJSONObject("selection")
                assertEquals(name, CodeSel(pos(sel.getJSONObject("anchor")), pos(sel.getJSONObject("head"))),
                    CodeCompletionModel.selection(item, found))
            }
        }
        val typing = cases.getJSONArray("typing")
        for (i in 0 until typing.length()) {
            val entry = typing.getJSONObject(i)
            assertEquals("typed ${entry.getString("typed")}", entry.getBoolean("keeps"), CodeCompletionModel.keeps(entry.getString("typed")))
        }
        val prefix = cases.getJSONArray("prefix")
        for (i in 0 until prefix.length()) {
            val entry = prefix.getJSONObject(i)
            val line = entry.getString("line")
            val (start, text) = CodeCompletionModel.prefix(line, entry.getInt("col"))
            assertEquals(line, entry.getInt("start"), start)
            assertEquals(line, entry.getString("prefix"), text)
        }
    }

    @Test fun itemsReadTolerantlyAndBadOnesAreDropped() {
        val list = CodeCompletionList.of(codeJson.parseToJsonElement(
            """{"incomplete":true,"items":[{"label":"a"},{"kind":3},{"label":"b","select":[1],"insert":"bb","snippet":true},""" +
                """{"label":"c","range":{"start":{"line":0}}},{"label":"d","additional":[{"range":{"start":{"line":0,"character":0},"end":{"line":0,"character":0}},"newText":"x"}],"resolve":"h1"}]}"""))!!
        assertEquals(true, list.incomplete)
        assertEquals(listOf("a", "b", "d"), list.items.map { it.label })
        assertEquals("a", list.items[0].insert)
        assertFalse(list.items[0].snippet)
        assertNull("select is only a pair", list.items[1].select)
        assertEquals("h1", list.items[2].resolve)
        assertEquals(1, list.items[2].additional.size)
        // Nothing a server sent is printed by toString (logs and exception texts never carry it).
        assertFalse(list.items.toString().contains("bb"))
    }

    @Test fun signatureShowsTheActiveParameterOrNone() {
        val help = CodeSignatureHelp.of(codeJson.parseToJsonElement(
            """{"signatures":[{"label":"f(a, b)","parameters":[{"label":"a","start":2,"end":3},{"label":"b","start":5,"end":6}],"activeParameter":1}],"activeParameter":0}"""))!!
        assertEquals("b", help.shown!!.second!!.label)
        val outside = CodeSignatureHelp(listOf(CodeSignatureHelp.Signature("f(a)", parameters = listOf(CodeSignatureHelp.Parameter("a")))),
            activeSignature = 9, activeParameter = 4)
        assertEquals("f(a)", outside.shown!!.first.label)
        assertNull("an index outside the list bolds nothing", outside.shown!!.second)
        assertNull(CodeSignatureHelp(emptyList()).shown)
    }
}
