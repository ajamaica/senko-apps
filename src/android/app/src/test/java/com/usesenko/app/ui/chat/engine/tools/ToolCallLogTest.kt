package com.usesenko.app.ui.chat.engine.tools

import com.usesenko.app.logging.LogSources
import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/** Log lines about a tool call name its arguments and give their sizes, never their values. Made-up values only. */
class ToolCallLogTest {
    private val args = JSONObject()
        .put("path", "/made/up/secret-notes.txt")
        .put("content", "made-up chat text\nwith a second line")
        .put("count", 12)
        .put("ratio", 1.5)
        .put("force", true)
        .put("lines", JSONArray(listOf("made-up-a", "made-up-b", "made-up-c")))
        .put("options", JSONObject().put("made_up_inner", "made-up-inner-value"))
        .put("nothing", JSONObject.NULL)
    private val snapshot = """{"path":"/made/up/secret-notes.txt","content":"made-up chat te"""
    private val values = listOf("secret-notes", "made-up chat", "made-up-a", "made-up-inner-value", "made_up_inner", "/made/up")

    private fun assertNoValues(line: String) {
        for (value in values) assertFalse("'$line' must not contain '$value'", line.contains(value))
    }

    @Test fun theShapeOfTheArgumentsIsTheirNamesTypesAndLengths() {
        assertEquals(
            "[content:string(36),count:number(2),force:boolean(4),lines:array(3),nothing:null(0),options:object(1),path:string(25),ratio:number(3)]",
            ToolCallLog.shapeOf(args),
        )
        assertEquals("[]", ToolCallLog.shapeOf(JSONObject()))
    }

    @Test fun aRepairLineNamesTheToolAndTheShapeAndCarriesNoValue() {
        val line = ToolCallLog.repaired("write_file", "call-1", listOf("closed a string"), args, snapshot)
        // The position is the parser's own count; it is a number, whatever parser the platform has.
        val head = "repaired write_file (call-1): closed a string args=${ToolCallLog.shapeOf(args)} latest=${snapshot.length} chars, JSONException at character "
        assertTrue(line, line.startsWith(head) && line.removePrefix(head).matches(Regex("\\d+")))
        assertNoValues(line)
        assertTrue(ToolCallLog.repaired("write_file", "call-1", emptyList(), args, null).endsWith("latest=(none)"))
        // A snapshot that parses says so; one that does not gives the class and the position of the failure, never its text.
        assertTrue(ToolCallLog.repaired("t", "c", emptyList(), args, "{\"a\":1}").endsWith("latest=7 chars, parses"))
        val broken = ToolCallLog.repaired("t", "c", emptyList(), args, "{\"path\":\"/made/up/secret-notes.txt\" \"x\"}")
        assertTrue(broken, Regex("latest=\\d+ chars, JSONException at character \\d+$").containsMatchIn(broken))
        assertNoValues(broken)
    }

    @Test fun aRefusalGivesOnlyTheSizesOfTheSnapshotsItHolds() {
        val lines = ToolCallLog.refused("write_file", "call-2", "missing path", args, listOf("{\"pa", snapshot))
        val head = "preflight refused write_file (call-2): missing path args=${ToolCallLog.shapeOf(args)} snapshots=2 sizes=[4 B,${snapshot.toByteArray().size} B] last=JSONException at character "
        assertEquals(1, lines.size)
        assertTrue(lines.single(), lines.single().startsWith(head) && lines.single().removePrefix(head).matches(Regex("\\d+")))
        lines.forEach(::assertNoValues)
        assertEquals(
            "preflight refused t (c): r args=[] snapshots=0 sizes=[] last=(none)",
            ToolCallLog.refused("t", "c", "r", JSONObject(), emptyList()).single(),
        )
    }

    @Test fun aCompletedToolCallOfTheStreamIsLoggedByItsShape() {
        val lines = LogSources.logLines("provider/anthropic/AnthropicStreamDecoder.kt")
        assertTrue(lines.none { "arguments.toString().take(" in it })
        assertTrue(lines.any { "ToolCallLog.shapeOf(arguments)" in it })
    }
}
