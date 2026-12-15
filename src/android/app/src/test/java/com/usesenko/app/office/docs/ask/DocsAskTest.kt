package com.usesenko.app.office.docs.ask

import com.usesenko.app.office.core.DocsCoreException
import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Test
import java.io.File

/**
 * Ask Senko in Docs' tool, prompt section, context-note lines and refusals equal src/shared/docs/agent-prompts.json,
 * which iOS's DocsAskTests compares too (parity by a shared fixture, never by hand-copying); and the tool call's
 * arguments. iOS twin: DocsAskTests.swift.
 */
class DocsAskTest {
    private fun shared(path: String): File =
        listOf(File("../../shared/$path"), File("../../../shared/$path")).first { it.isFile }

    private val fixture = JSONObject(shared("docs/agent-prompts.json").readText())

    @Test fun theToolIsTheFixtures() {
        val tool = fixture.getJSONObject("askTool")
        assertEquals("senko_docs_edit", DocsAsk.TOOL_NAME)
        assertEquals(tool.getString("name"), DocsAsk.TOOL.name)
        assertEquals(tool.getString("description"), DocsAsk.TOOL.description)
        val params = tool.getJSONArray("parameters")
        val names = List(params.length()) { params.getJSONObject(it).getString("name") }
        assertEquals("the parameters, in order", names, DocsAsk.TOOL.parameters.keys.toList())
        assertEquals(names, DocsAsk.TOOL.propertyOrdering)
        for (i in 0 until params.length()) {
            val p = params.getJSONObject(i)
            val mine = DocsAsk.TOOL.parameters.getValue(p.getString("name"))
            assertEquals(p.getString("type"), mine.type)
            assertEquals(p.getString("description"), mine.description)
            assertEquals(p.optJSONArray("enum")?.let { a -> List(a.length()) { a.getString(it) } }, mine.enumValues)
        }
        val required = tool.getJSONArray("required")
        assertEquals(List(required.length()) { required.getString(it) }, DocsAsk.TOOL.required)
    }

    @Test fun thePromptSectionIsTheFixtures() {
        assertEquals(fixture.getString("promptSection"), DocsAsk.PROMPT_TEMPLATE)
        val section = DocsAsk.promptSection("Q3 {name} Report")
        assertTrue(section, section.startsWith("You are inside the user's document 'Q3 {name} Report'. Change it only with senko_docs_edit;"))
        assertTrue(section.contains("Read the blocks again before you edit; never retry the same ops."))
        assertTrue(section.endsWith("Don't save the document's contents to memory unless the user asks."))
    }

    @Test fun theNoteAndRefusalsAreTheFixtures() {
        val note = fixture.getJSONObject("contextNote")
        assertEquals(note.getString("document"), DocsAsk.Note.DOCUMENT)
        assertEquals(note.getString("closed"), DocsAsk.Note.CLOSED)
        assertEquals(note.getString("words"), DocsAsk.Note.WORDS)
        assertEquals(note.getString("cursor"), DocsAsk.Note.CURSOR)
        assertEquals(note.getString("selection"), DocsAsk.Note.SELECTION)
        val refusals = fixture.getJSONObject("refusals")
        val mine = mapOf(
            "unknownTool" to DocsAsk.Refusal.UNKNOWN_TOOL, "unknownAction" to DocsAsk.Refusal.UNKNOWN_ACTION,
            "badOps" to DocsAsk.Refusal.BAD_OPS, "badMarkdown" to DocsAsk.Refusal.BAD_MARKDOWN,
            "badBlocks" to DocsAsk.Refusal.BAD_BLOCKS, "staleIds" to DocsAsk.Refusal.STALE_IDS, "closed" to DocsAsk.Refusal.CLOSED,
            "busy" to DocsAsk.Refusal.BUSY, "permission" to DocsAsk.Refusal.PERMISSION, "changedOutside" to DocsAsk.Refusal.CHANGED_OUTSIDE,
        )
        assertEquals("every refusal is covered", refusals.keys().asSequence().toSet(), mine.keys)
        for ((key, text) in mine) assertEquals(key, refusals.getString(key), text)
    }

    private fun refusal(args: JSONObject): DocsCoreException = try {
        DocsAsk.request(args)
        fail("expected a refusal for $args")
        throw AssertionError()
    } catch (e: DocsCoreException) {
        e
    }

    @Test fun theArgumentsParse() {
        assertEquals(DocsAsk.Request.Outline, DocsAsk.request(JSONObject().put("action", "outline")))
        val read = DocsAsk.request(JSONObject().put("action", "read")) as DocsAsk.Request.Read
        assertEquals("markdown", read.format)
        assertNull(read.blocks)
        val blocks = DocsAsk.request(JSONObject().put("action", "read").put("format", "blocks").put("blocks", " a, b ,").put("from", " c "))
            as DocsAsk.Request.Read
        assertEquals("the tool's blocks is the engine's json", "json", blocks.format)
        assertEquals(listOf("a", "b"), blocks.blocks)
        assertEquals("c", blocks.from)
        assertEquals(listOf("a", "b"), (DocsAsk.request(JSONObject().put("action", "read").put("blocks", "[\"a\",\"b\"]")) as DocsAsk.Request.Read).blocks)
        assertEquals(listOf("x"), (DocsAsk.request(JSONObject().put("action", "read").put("blocks", JSONArray().put("x"))) as DocsAsk.Request.Read).blocks)
        val op = JSONObject().put("op", "delete").put("id", "1-a")
        for (ops in listOf<Any>(JSONArray().put(op).toString(), JSONArray().put(op), JSONObject().put("ops", JSONArray().put(op)).toString())) {
            val edit = DocsAsk.request(JSONObject().put("action", "edit").put("ops", ops)) as DocsAsk.Request.Edit
            assertEquals(JSONArray().put(op).toString(), edit.ops.toString(Charsets.UTF_8))
        }
        assertEquals(DocsAsk.Request.Append("More"), DocsAsk.request(JSONObject().put("action", "append").put("markdown", "More")))
    }

    @Test fun badArgumentsAreRefused() {
        assertEquals(DocsAsk.Refusal.UNKNOWN_ACTION, refusal(JSONObject().put("action", "save")).message)
        assertEquals("invalid_ops", refusal(JSONObject().put("action", "edit")).code)
        assertEquals(DocsAsk.Refusal.BAD_OPS, refusal(JSONObject().put("action", "edit").put("ops", "[]")).message)
        val tooMany = JSONArray().apply { repeat(201) { put(JSONObject().put("op", "delete").put("id", "1-a")) } }
        assertEquals("invalid_ops", refusal(JSONObject().put("action", "edit").put("ops", tooMany)).code)
        assertEquals("invalid_ops", refusal(JSONObject().put("action", "edit").put("ops", "[1]")).code)
        assertEquals(DocsAsk.Refusal.BAD_MARKDOWN, refusal(JSONObject().put("action", "append").put("markdown", "  ")).message)
        assertEquals(DocsAsk.Refusal.BAD_BLOCKS, refusal(JSONObject().put("action", "read").put("blocks", " , ")).message)
    }

    @Test fun theChipCountsWordsAndCutsTheText() {
        val long = "word ".repeat(100)
        val chip = DocsSelectionChip.make(long, listOf("1-a", "2-b"))
        assertEquals("Selection · 100 words", chip.label)
        assertEquals(DocsAsk.Note.SELECTION_CAP, chip.text.length)
        assertEquals(listOf("1-a", "2-b"), chip.blockIds)
        assertEquals(2, DocsSelectionChip.words("Hello, world!"))
    }
}
