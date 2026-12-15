package com.usesenko.app.ui.editor.panel

import com.usesenko.app.data.model.AgentContentPart
import com.usesenko.app.data.model.LLMMessage
import com.usesenko.app.data.model.LLMStreamChunk
import com.usesenko.app.ui.editor.host.DocumentRef
import com.usesenko.app.ui.editor.host.EditorContextNote
import com.usesenko.app.ui.editor.host.EditorMessageOutcome
import kotlinx.coroutines.test.runTest
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/** The debug playground's scripted model and editor (iOS twin: EditorChatPlaygroundTests). */
class EditorChatPlaygroundTest {
    private fun user(text: String, note: String = "The user is on line 5 of 8.") =
        EditorContextNote.apply(note, listOf(LLMMessage(LLMMessage.Role.USER, text))).last()

    private fun text(chunks: List<LLMStreamChunk>) = chunks.filterIsInstance<LLMStreamChunk.Text>().joinToString("") { it.text }

    @Test fun questionGetsTextAboutTheChipLine() {
        val chunks = PlaygroundScriptedProvider.plan(listOf(user("What does this line say?\n\nAbout: Line 3")))
        assertTrue(text(chunks).startsWith("Line 3 sets out"))
        assertEquals(LLMStreamChunk.Finished("end_turn"), chunks.last())
    }

    @Test fun questionWithoutChipUsesTheNoteLine() {
        val chunks = PlaygroundScriptedProvider.plan(listOf(user("What is this?")))
        assertTrue(text(chunks).startsWith("Line 5 sets out"))
    }

    @Test fun editRequestCallsTheToolWithTheRewrite() {
        val chunks = PlaygroundScriptedProvider.plan(listOf(user("Rewrite it shorter\n\nAbout: Line 3")))
        val call = chunks.filterIsInstance<LLMStreamChunk.ToolCallComplete>().single()
        assertEquals(PlaygroundEditorHost.TOOL_NAME, call.name)
        assertEquals(3, call.args.getInt("index"))
        assertEquals(PlaygroundDocument.rewrites[2], call.args.getString("text"))
        assertEquals(LLMStreamChunk.Finished("tool_use"), chunks.last())
    }

    @Test fun toolResultGetsTheClosingLine() {
        val args = JSONObject().put("action", "set_line").put("index", 4).put("text", "x")
        val history = listOf(
            user("Fix line 4"),
            LLMMessage(LLMMessage.Role.ASSISTANT, "", contentParts = listOf(AgentContentPart.ToolUse("t1", PlaygroundEditorHost.TOOL_NAME, args))),
            LLMMessage(LLMMessage.Role.USER, "", contentParts = listOf(AgentContentPart.ToolResult("t1", PlaygroundEditorHost.TOOL_NAME, "ok"))),
        )
        val chunks = PlaygroundScriptedProvider.plan(EditorContextNote.apply("The user is on line 4 of 8.", history))
        assertEquals("Done. Line 4 is shorter now; Undo puts it back.", text(chunks))
    }

    @Test fun setLineEditsOffersUndoAndUndoes() = runTest {
        val host = PlaygroundEditorHost(DocumentRef("playground", "t", "Launch plan"), editDelayMs = 0)
        host.beginMessage()
        val result = host.handle(PlaygroundEditorHost.TOOL_NAME, """{"action":"set_line","index":"2","text":"Short"}""")
        assertTrue(result.success)
        assertEquals("Short", host.lines.value[1])
        assertTrue(host.state.senkoEditing.value)
        assertEquals(EditorPanelUndo.Available, host.state.undo.value)
        host.endMessage(EditorMessageOutcome.COMPLETED)
        assertFalse(host.state.senkoEditing.value)
        host.state.onUndo()
        assertEquals(PlaygroundDocument.lines[1], host.lines.value[1])
        assertEquals(EditorPanelUndo.None, host.state.undo.value)
    }

    @Test fun badArgumentsFail() = runTest {
        val host = PlaygroundEditorHost(DocumentRef("playground", "t", "Launch plan"), editDelayMs = 0)
        assertFalse(host.handle(PlaygroundEditorHost.TOOL_NAME, """{"action":"set_line","index":9,"text":"x"}""").success)
        assertEquals(PlaygroundDocument.lines, host.lines.value)
    }

    @Test fun pinMakesTheChipAndContextLine() {
        val host = PlaygroundEditorHost(DocumentRef("playground", "t", "Launch plan"))
        host.pin(6)
        assertEquals(EditorPanelChip("Line 6"), host.state.chip.value)
        assertEquals("Line 6 of 8", host.state.contextLine.value)
        host.state.onRemoveChip()
        assertEquals(null, host.state.chip.value)
    }
}
