package com.usesenko.app.provider

import com.usesenko.app.data.model.AgentContentPart
import com.usesenko.app.data.model.LLMMessage
import com.usesenko.app.provider.anthropic.AnthropicHistoryEncoder
import com.usesenko.app.provider.gemini.GeminiHistoryEncoder
import com.usesenko.app.provider.local.LocalModelProvider
import com.usesenko.app.provider.openai.ChatHistoryEncoder
import com.usesenko.app.provider.openai.ResponsesHistoryEncoder
import com.usesenko.app.ui.editor.host.EditorContextNote
import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import java.util.Base64

/**
 * The editor's per-request note must reach the model exactly once, after the
 * tool results, on every provider's wire format.
 */
class EditorNoteEncodingTest {
    private val marker = EditorContextNote.OPEN
    private val toolOutput = "TOOL-OUTPUT-42"

    /** user, assistant tool call, user tool result, with the note applied. */
    private fun toolRoundHistory(note: String? = "slide 2 selected"): List<LLMMessage> {
        val base = listOf(
            LLMMessage(LLMMessage.Role.USER, "make it blue", contentParts = listOf(AgentContentPart.Text("make it blue"))),
            LLMMessage(LLMMessage.Role.ASSISTANT, "", contentParts = listOf(
                AgentContentPart.ToolUse("call_1", "senko_test", JSONObject().put("x", 1), "sig"))),
            LLMMessage(LLMMessage.Role.USER, "", contentParts = listOf(
                AgentContentPart.ToolResult("call_1", "senko_test", toolOutput))),
        )
        return if (note == null) base else EditorContextNote.apply(note, base)
    }

    /** A first turn: the note rides on the user's own message. */
    private fun plainHistory(withParts: Boolean): List<LLMMessage> {
        val msg = if (withParts) {
            LLMMessage(LLMMessage.Role.USER, "hi", contentParts = listOf(AgentContentPart.Text("hi")))
        } else LLMMessage(LLMMessage.Role.USER, "hi")
        return EditorContextNote.apply("slide 2 selected", listOf(msg))
    }

    private fun count(haystack: String, needle: String): Int =
        haystack.windowed(needle.length).count { it == needle }

    private fun assertOnceAfterTools(encoded: String) {
        assertEquals("marker count in $encoded", 1, count(encoded, marker))
        assertTrue("note after tool output in $encoded", encoded.indexOf(marker) > encoded.indexOf(toolOutput))
    }

    private fun chat(history: List<LLMMessage>) =
        ChatHistoryEncoder(true, false, { it }, { _, mime -> "data:$mime;base64,x" }).encode(history, "sys", emptyList())

    private fun responses(history: List<LLMMessage>) =
        ResponsesHistoryEncoder(true) { _, _, _ -> JSONObject().put("type", "input_image") }.encode(history, emptyList())

    private fun anthropic(history: List<LLMMessage>) =
        AnthropicHistoryEncoder({ it }, { it.joinToString(",") }, { JSONObject().put("type", "ephemeral") }, { _, _ -> })
            .encode(history, emptyList(), false)

    private fun gemini(history: List<LLMMessage>) =
        GeminiHistoryEncoder({ it }, Base64.getEncoder()::encodeToString).encode(history, emptyList(), true)

    private fun roles(arr: JSONArray, key: String = "role") =
        (0 until arr.length()).map { arr.getJSONObject(it).optString(key) }

    @Test fun chatCompletionsSendsNoteAsUserItemAfterToolItem() {
        val out = chat(toolRoundHistory())
        assertOnceAfterTools(out.toString())
        assertEquals(listOf("system", "user", "assistant", "tool", "user"), roles(out))
    }

    @Test fun responsesSendsNoteAfterFunctionCallOutput() {
        val out = responses(toolRoundHistory())
        assertOnceAfterTools(out.toString())
        val last = out.getJSONObject(out.length() - 1)
        assertEquals("user", last.optString("role"))
    }

    @Test fun anthropicSendsNoteAfterToolResultBlocks() {
        val out = anthropic(toolRoundHistory())
        assertOnceAfterTools(out.toString())
        // Adjacent user turns merge: one user turn holding tool_result, then the note text.
        assertEquals(listOf("user", "assistant", "user"), roles(out))
        val blocks = out.getJSONObject(2).getJSONArray("content")
        assertEquals("tool_result", blocks.getJSONObject(0).getString("type"))
        assertEquals("text", blocks.getJSONObject(blocks.length() - 1).getString("type"))
    }

    @Test fun geminiFoldsNoteIntoTheFunctionResponseTurn() {
        val out = gemini(toolRoundHistory())
        assertOnceAfterTools(out.toString())
        assertEquals(listOf("user", "model", "user"), roles(out))
        val parts = out.getJSONObject(2).getJSONArray("parts")
        assertTrue(parts.getJSONObject(0).has("functionResponse"))
        assertTrue(parts.getJSONObject(parts.length() - 1).getString("text").contains(marker))
    }

    @Test fun geminiWithoutNoteIsUnchanged() {
        val history = toolRoundHistory(note = null)
        assertEquals(3, gemini(history).length())
        // Two plain user turns in a row still stay separate when neither is a note.
        val plain = listOf(LLMMessage(LLMMessage.Role.USER, "a"), LLMMessage(LLMMessage.Role.USER, "b"))
        assertEquals(2, gemini(plain).length())
    }

    @Test fun localModelSendsNoteAfterToolTurn() {
        val turns = LocalModelProvider.turns(toolRoundHistory())
        val text = turns.joinToString("|") { t -> t.text + t.pairs.joinToString { it.second } }
        assertOnceAfterTools(text)
    }

    @Test fun plainTurnNoteAppearsOnceOnEveryEncoder() {
        for (withParts in listOf(false, true)) {
            val history = plainHistory(withParts)
            val encodings = listOf(
                chat(history).toString(),
                responses(history).toString(),
                anthropic(history).toString(),
                gemini(history).toString(),
                LocalModelProvider.turns(history).joinToString { it.text },
            )
            for (e in encodings) assertEquals("withParts=$withParts $e", 1, count(e, marker))
        }
    }

    // Anthropic cache point: the per-request note changes every request, so a
    // cache point on it is never read back. It goes on the block before it.

    private fun cacheMarks(out: JSONArray): List<String> {
        val marks = ArrayList<String>()
        for (i in 0 until out.length()) {
            val content = out.getJSONObject(i).opt("content") as? JSONArray ?: continue
            for (j in 0 until content.length()) {
                val block = content.getJSONObject(j)
                if (block.has("cache_control")) marks += "$i:$j:${block.optString("type")}"
            }
        }
        return marks
    }

    /** [out] with the trailing note block of the last turn removed. */
    private fun withoutNote(out: JSONArray): String {
        val copy = JSONArray(out.toString())
        val blocks = copy.getJSONObject(copy.length() - 1).getJSONArray("content")
        blocks.remove(blocks.length() - 1)
        return copy.toString()
    }

    @Test fun anthropicCachePointSkipsTheNoteAfterToolResults() {
        val withNote = anthropic(toolRoundHistory())
        val without = anthropic(toolRoundHistory(note = null))
        assertEquals(listOf("2:0:tool_result"), cacheMarks(withNote).filter { it.startsWith("2:") })
        assertEquals(cacheMarks(without), cacheMarks(withNote))
        assertEquals(without.toString(), withoutNote(withNote))
    }

    @Test fun anthropicCachePointSkipsTheNoteOnAPlainTurn() {
        fun turn(role: LLMMessage.Role, text: String) = LLMMessage(role, text, contentParts = listOf(AgentContentPart.Text(text)))
        val plain = listOf(turn(LLMMessage.Role.USER, "a"), turn(LLMMessage.Role.ASSISTANT, "b"), turn(LLMMessage.Role.USER, "c"))
        val withNote = anthropic(EditorContextNote.apply("slide 2 selected", plain))
        val without = anthropic(plain)
        assertEquals(cacheMarks(without), cacheMarks(withNote))
        assertTrue(cacheMarks(without).contains("2:0:text"))
        assertEquals(without.toString(), withoutNote(withNote))
    }
}
