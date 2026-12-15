package com.usesenko.app.provider.openai

import com.usesenko.app.data.model.AgentContentPart
import com.usesenko.app.data.model.LLMMessage
import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class ResponsesHistoryEncoderTest {
    private fun encoder(vision: Boolean = true, seen: MutableList<String> = mutableListOf()) =
        ResponsesHistoryEncoder(vision) { bytes, mime, placeholder ->
            if (vision) {
                seen.add("$mime:${bytes.joinToString()}")
                JSONObject().put("type", "input_image")
                    .put("image_url", "data:$mime;base64,${java.util.Base64.getEncoder().encodeToString(bytes)}")
            } else JSONObject().put("type", "input_text").put("text",
                placeholder ?: "[Image attached but this model does not support vision input]")
        }
    private fun user(vararg parts: AgentContentPart) =
        LLMMessage(LLMMessage.Role.USER, "ignored", contentParts = parts.toList())
    private fun assistant(vararg parts: AgentContentPart) =
        LLMMessage(LLMMessage.Role.ASSISTANT, "ignored", contentParts = parts.toList())
    private fun use(id: String) = AgentContentPart.ToolUse(id, "lookup", JSONObject().put("x", 1))
    private fun result(id: String, bytes: ByteArray? = null) =
        AgentContentPart.ToolResult(id, "lookup", "result", imageData = bytes)
    private fun equal(expected: String, actual: JSONArray) =
        assertTrue("Expected $expected, got $actual", JSONArray(expected).similar(actual))

    @Test fun `plain messages retain scalar empty and Unicode content`() {
        val text = "e\u0301\u0000😀"
        val output = encoder().encode(listOf(LLMMessage(LLMMessage.Role.USER, ""),
            LLMMessage(LLMMessage.Role.ASSISTANT, text)), emptyList())
        assertEquals("", output.getJSONObject(0).getString("content"))
        assertEquals(text, output.getJSONObject(1).getString("content"))
        assertEquals(0, encoder().encode(emptyList(), emptyList()).length())
    }

    @Test fun `assistant text precedes function calls regardless of part order`() {
        equal("""[
            {"role":"assistant","content":"ab"},
            {"type":"function_call","id":"item","call_id":"call","name":"lookup","arguments":"{\"x\":1}"},
            {"type":"function_call","id":"fc_syn_other","call_id":"other","name":"lookup","arguments":"{\"x\":1}"}
        ]""", encoder().encode(listOf(assistant(use("call|item"), AgentContentPart.Text("a"),
            result("ignored"), use("other"), AgentContentPart.Text("b"))), emptyList()))
        assertEquals(0, encoder().encode(listOf(assistant(AgentContentPart.Text(""))), emptyList()).length())
    }

    @Test fun `function IDs preserve empty and nonstandard item halves`() {
        val sources = listOf("", "call|", "|item", "call|not_fc", "call|item|tail")
        val expected = listOf("" to "fc_syn_", "call" to "", "" to "item",
            "call" to "not_fc", "call" to "item|tail")
        val actual = encoder().encode(listOf(assistant(*sources.map(::use).toTypedArray())), emptyList())
        expected.forEachIndexed { index, (call, item) ->
            assertEquals(call, actual.getJSONObject(index).getString("call_id"))
            assertEquals(item, actual.getJSONObject(index).getString("id"))
        }
    }

    @Test fun `function halves retain UTF16 caps and synthetic suffix policy`() {
        val raw = "x".repeat(65)
        val unicode = "a".repeat(63) + "😀"
        val actual = encoder().encode(listOf(assistant(use(raw), use("$raw|${"y".repeat(65)}"),
            use(unicode))), emptyList())
        assertEquals("x".repeat(64), actual.getJSONObject(0).getString("call_id"))
        assertEquals("fc_syn_" + "x".repeat(24), actual.getJSONObject(0).getString("id"))
        assertEquals("y".repeat(64), actual.getJSONObject(1).getString("id"))
        assertEquals(unicode.substring(0, 64), actual.getJSONObject(2).getString("call_id"))
    }

    @Test fun `result IDs use only bounded call half and preserve output`() {
        val actual = encoder().encode(listOf(user(result("x".repeat(65) + "|item"),
            result("|"), AgentContentPart.Text(""))), emptyList())
        assertEquals("x".repeat(64), actual.getJSONObject(0).getString("call_id"))
        assertEquals("result", actual.getJSONObject(0).getString("output"))
        assertFalse(actual.getJSONObject(0).has("id"))
        assertEquals("", actual.getJSONObject(1).getString("call_id"))
        assertEquals("", actual.getJSONObject(2).getString("content"))
    }

    @Test fun `result images precede structured captions and top-level images`() {
        val seen = mutableListOf<String>()
        val actual = encoder(seen = seen).encode(listOf(user(
            AgentContentPart.Text("caption"), AgentContentPart.ImageData(byteArrayOf(1), "custom"),
            result("r", byteArrayOf(2)), AgentContentPart.Text(""))),
            listOf(LLMMessage.ImagePart(byteArrayOf(3), "image/png")))
        assertEquals(listOf("image/jpeg:2", "custom:1", "image/png:3"), seen)
        equal("""[
            {"type":"function_call_output","call_id":"r","output":"result"},
            {"role":"user","content":[{"type":"input_text","text":"[Image returned by lookup]"},
                {"type":"input_image","image_url":"data:image/jpeg;base64,Ag=="}]},
            {"role":"user","content":[{"type":"input_text","text":"caption"},
                {"type":"input_image","image_url":"data:custom;base64,AQ=="},
                {"type":"input_image","image_url":"data:image/png;base64,Aw=="}]}
        ]""", actual)
    }

    @Test fun `top-level images join structured text and support result-only turns`() {
        val image = listOf(LLMMessage.ImagePart(byteArrayOf(1), "image/png"))
        equal("""[{"role":"user","content":[{"type":"input_text","text":"ab"},
            {"type":"input_image","image_url":"data:image/png;base64,AQ=="}]}]""",
            encoder().encode(listOf(user(AgentContentPart.Text("a"), AgentContentPart.Text("b"))), image))
        val onlyResult = encoder().encode(listOf(user(result("r"))), image)
        assertEquals(2, onlyResult.length())
        val blocks = onlyResult.getJSONObject(1).getJSONArray("content")
        assertEquals(1, blocks.length())
        assertEquals("input_image", blocks.getJSONObject(0).getString("type"))
    }

    @Test fun `plain audio text and images keep Responses order and opaque audio`() {
        val audio = "invalid\u0000e\u0301"
        val actual = encoder().encode(listOf(LLMMessage(LLMMessage.Role.USER, "text",
            audioParts = listOf(LLMMessage.AudioPart("custom", audio)))),
            listOf(LLMMessage.ImagePart(byteArrayOf(1), "image/png")))
        val content = actual.getJSONObject(0).getJSONArray("content")
        assertEquals(listOf("input_audio", "input_text", "input_image"),
            (0 until content.length()).map { content.getJSONObject(it).getString("type") })
        assertEquals(audio, content.getJSONObject(0).getJSONObject("input_audio").getString("data"))
        for (role in LLMMessage.Role.entries) {
            val emptyText = encoder().encode(listOf(LLMMessage(role, "",
                audioParts = listOf(LLMMessage.AudioPart("", "")))), emptyList())
            assertEquals(1, emptyText.getJSONObject(0).getJSONArray("content").length())
        }
    }

    @Test fun `no-vision placeholders preserve empty hints and omit result pixels`() {
        val seen = mutableListOf<String>()
        val actual = encoder(vision = false, seen = seen).encode(listOf(user(result("r", byteArrayOf(1)),
            AgentContentPart.ImageData(byteArrayOf(), "", noVisionPlaceholder = ""))),
            listOf(LLMMessage.ImagePart(byteArrayOf(2), "image/png")))
        equal("""[
            {"type":"function_call_output","call_id":"r","output":"result"},
            {"role":"user","content":[{"type":"input_text","text":""},
                {"type":"input_text","text":"[Image attached but this model does not support vision input]"}]}
        ]""", actual)
        assertTrue(seen.isEmpty())
    }

    @Test fun `empty result pixels are omitted while empty content images remain`() {
        val seen = mutableListOf<String>()
        val actual = encoder(seen = seen).encode(listOf(user(result("r", byteArrayOf()),
            AgentContentPart.ImageData(byteArrayOf(), ""))), emptyList())
        assertEquals(2, actual.length())
        assertEquals(listOf(":"), seen)
    }

    @Test fun `structured audio and per-message legacy images stay ignored`() {
        val source = user(AgentContentPart.Text("text")).copy(
            audioParts = listOf(LLMMessage.AudioPart("wav", "ignored")),
            imageParts = listOf(LLMMessage.ImagePart(byteArrayOf(1), "ignored")))
        equal("""[{"role":"user","content":"text"}]""", encoder().encode(listOf(source), emptyList()))
        assertEquals(0, encoder().encode(listOf(assistant(
            AgentContentPart.ImageData(byteArrayOf(1), "ignored"))), emptyList()).length())
    }

    @Test fun `only last user receives top-level images even with trailing assistant`() {
        val actual = encoder().encode(listOf(LLMMessage(LLMMessage.Role.USER, "first"),
            user(AgentContentPart.Text("last")), LLMMessage(LLMMessage.Role.ASSISTANT, "answer")),
            listOf(LLMMessage.ImagePart(byteArrayOf(1), "image/png")))
        assertEquals("first", actual.getJSONObject(0).getString("content"))
        assertEquals(2, actual.getJSONObject(1).getJSONArray("content").length())
        assertEquals("answer", actual.getJSONObject(2).getString("content"))
    }

    @Test fun `encoding does not mutate inputs or retain returned JSON`() {
        val call = use("x")
        val before = call.input.toString()
        val e = encoder()
        val sources = listOf(assistant(call), user(result("x")))
        e.encode(sources, emptyList()).getJSONObject(0).put("name", "changed")
        assertEquals("lookup", e.encode(sources, emptyList()).getJSONObject(0).getString("name"))
        assertEquals(before, call.input.toString())
        assertEquals("x", call.id)
    }
}
