package com.usesenko.app.office.sheets.ask

import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File

/**
 * Ask Senko's prompt texts and the `senko-sheets` chat-prompt line equal src/shared/sheets/agent-prompts.json, which iOS
 * tests against too (R4 final ruling: parity by a shared fixture, never by hand-copying).
 */
class AgentPromptsTest {
    private fun shared(path: String): File =
        listOf(File("../../shared/$path"), File("../../../shared/$path")).first { it.isFile }

    private val fixture = JSONObject(shared("sheets/agent-prompts.json").readText())

    @Test fun theSystemPromptIsTheFixtures() {
        assertEquals(fixture.getString("askSystemPrompt"), SheetsAsk.SYSTEM_PROMPT)
    }

    /** Ask can't run `--help`, so its prompt carries the command list: the same lines, so the two can't drift. */
    @Test fun theSystemPromptListsTheHelpsEditCommands() {
        val help = com.usesenko.app.office.sheets.agent.SheetsAgentCommand.HELP
        val listed = help.substringAfter("0-based index.\n").substringBefore("Type numbers and dates")
        assertTrue(listed.startsWith("  cell.set "))
        assertTrue(SheetsAsk.SYSTEM_PROMPT.contains(listed))
    }

    @Test fun theToolIsTheFixtures() {
        val tool = fixture.getJSONObject("askTool")
        assertEquals(tool.getString("name"), SheetsAsk.TOOL.name)
        assertEquals(tool.getString("description"), SheetsAsk.TOOL.description)
        val params = tool.getJSONArray("parameters")
        assertEquals("the parameters, in order", List(params.length()) { params.getJSONObject(it).getString("name") }, SheetsAsk.TOOL.parameters.keys.toList())
        for (i in 0 until params.length()) {
            val p = params.getJSONObject(i)
            val mine = SheetsAsk.TOOL.parameters.getValue(p.getString("name"))
            assertEquals(p.getString("type"), mine.type)
            assertEquals(p.getString("description"), mine.description)
            val enum = p.optJSONArray("enum")?.let { a -> List(a.length()) { a.getString(it) } }
            assertEquals(enum, mine.enumValues)
        }
        val required = tool.getJSONArray("required")
        assertEquals(List(required.length()) { required.getString(it) }, SheetsAsk.TOOL.required)
    }

    @Test fun theFirstMessageIsTheFixtures() {
        val m = fixture.getJSONObject("askFirstMessage")
        assertEquals(m.getString("file"), SheetsAsk.FILE)
        assertEquals(m.getString("sheet"), SheetsAsk.SHEET)
        assertEquals(m.getString("selection"), SheetsAsk.SELECTION)
        assertEquals(m.getString("activeCell"), SheetsAsk.ACTIVE_CELL)
        assertEquals(m.getString("selectionRead"), SheetsAsk.SELECTION_READ)
        assertEquals(m.getString("usedRangeRead"), SheetsAsk.USED_RANGE_READ)
        assertEquals(m.getString("empty"), SheetsAsk.EMPTY)
        assertEquals(m.getString("readFailed"), SheetsAsk.READ_FAILED)
        assertEquals(m.getString("request"), SheetsAsk.REQUEST)
    }

    @Test fun theChatPromptLineIsTheFixtures() {
        val text = fixture.getJSONObject("chatPromptLine").getString("text")
        val src = File(shared("sheets/agent-prompts.json").parentFile.parentFile.parentFile,
            "android/app/src/main/java/com/usesenko/app/ui/chat/engine/context/SystemPromptText.kt").readText()
        assertTrue("the senko-sheets line is the fixture's", src.lines().contains("- $text"))
    }
}
