package com.usesenko.app.provider.openai

import com.usesenko.app.data.model.AgentContentPart
import com.usesenko.app.data.model.LLMMessage
import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class ChatHistoryEncoderTest {
    private fun encoder(vision: Boolean = true, reasoning: Boolean = false,
                        imageURL: (ByteArray, String) -> String = { bytes, mime ->
                            "data:$mime;base64,${java.util.Base64.getEncoder().encodeToString(bytes)}"
                        }) = ChatHistoryEncoder(vision, reasoning, { "cap:$it" }, imageURL)
    private fun user(vararg parts: AgentContentPart) =
        LLMMessage(LLMMessage.Role.USER, "ignored", contentParts = parts.toList())
    private fun assistant(vararg parts: AgentContentPart) =
        LLMMessage(LLMMessage.Role.ASSISTANT, "ignored", contentParts = parts.toList())
    private fun use(id: String) = AgentContentPart.ToolUse(id, "lookup", JSONObject().put("x", 1))
    private fun result(id: String, bytes: ByteArray? = null) =
        AgentContentPart.ToolResult(id, "lookup", "result-$id", imageData = bytes)
    private fun equal(expected: String, actual: JSONArray) =
        assertTrue("Expected $expected, got $actual", JSONArray(expected).similar(actual))

    @Test fun `plain messages preserve scalar text and empty system prompt`() {
        val messages = listOf(LLMMessage(LLMMessage.Role.USER, ""),
            LLMMessage(LLMMessage.Role.ASSISTANT, "e\u0301\u0000😀"))
        val actual = encoder().encode(messages, "", emptyList())
        assertEquals(3, actual.length())
        assertEquals("", actual.getJSONObject(0).getString("content"))
        assertEquals("system", actual.getJSONObject(0).getString("role"))
        assertEquals("", actual.getJSONObject(1).getString("content"))
        assertEquals(messages[1].content, actual.getJSONObject(2).getString("content"))
        assertFalse(actual.getJSONObject(2).has("reasoning_content"))
        assertEquals(0, encoder().encode(emptyList(), null, emptyList()).length())
    }

    @Test fun `structured assistant keeps text calls and explicit empty text`() {
        val actual = encoder().encode(listOf(
            assistant(AgentContentPart.Text("a"), use("one"), AgentContentPart.Text("b"), result("ignored")),
            assistant(AgentContentPart.Text("")),
            assistant(result("ignored")),
        ), null, emptyList())
        equal("""[
            {"role":"assistant","content":"ab","tool_calls":[
                {"id":"cap:one","type":"function","function":{"name":"lookup","arguments":"{\"x\":1}"}}]},
            {"role":"assistant","content":""},
            {"role":"assistant"}
        ]""", actual)
    }

    @Test fun `reasoning fields share plain and structured behavior`() {
        for (reasoning in listOf(null, "", "captured")) {
            val sources = listOf(LLMMessage(LLMMessage.Role.ASSISTANT, "", reasoningContent = reasoning),
                assistant(use("x")).copy(reasoningContent = reasoning), user(AgentContentPart.Text("user")))
            for (enabled in listOf(false, true)) {
                val actual = encoder(reasoning = enabled).encode(sources, null, emptyList())
                for (i in 0..1) {
                    assertEquals(enabled, actual.getJSONObject(i).has("reasoning_content"))
                    if (enabled) assertEquals(reasoning ?: "", actual.getJSONObject(i).getString("reasoning_content"))
                }
                assertFalse(actual.getJSONObject(2).has("reasoning_content"))
            }
        }
    }

    @Test fun `user results precede text and retain result order`() {
        equal("""[
            {"role":"tool","tool_call_id":"cap:b","content":"result-b"},
            {"role":"tool","tool_call_id":"cap:a","content":"result-a"},
            {"role":"user","content":"firstlast"}
        ]""", encoder().encode(listOf(user(AgentContentPart.Text("first"), result("b"),
            use("ignored"), result("a"), AgentContentPart.Text("last"))), null, emptyList()))
        assertEquals(0, encoder().encode(listOf(user(use("ignored"))), null, emptyList()).length())
    }

    @Test fun `result images emit first then captions remain next to structured images`() {
        val encoded = mutableListOf<String>()
        val actual = encoder(imageURL = { bytes, mime ->
            "$mime:${bytes.single()}".also(encoded::add)
        }).encode(listOf(user(
            AgentContentPart.Text("caption"), AgentContentPart.ImageData(byteArrayOf(1), "custom"),
            result("r", byteArrayOf(2)), AgentContentPart.Text(""),
            AgentContentPart.ImageData(byteArrayOf(3), "image/png"),
        )), null, emptyList())
        assertEquals(listOf("image/jpeg:2", "custom:1", "image/png:3"), encoded)
        equal("""[
            {"role":"tool","tool_call_id":"cap:r","content":"result-r"},
            {"role":"user","content":[{"type":"text","text":"[Image returned by lookup]"},
                {"type":"image_url","image_url":{"url":"image/jpeg:2"}}]},
            {"role":"user","content":[{"type":"text","text":"caption"},
                {"type":"image_url","image_url":{"url":"custom:1"}},
                {"type":"image_url","image_url":{"url":"image/png:3"}}]}
        ]""", actual)
    }

    @Test fun `nonvision placeholders never encode pixels and result pixels are omitted`() {
        val actual = encoder(vision = false, imageURL = { _, _ -> error("Unexpected pixels") })
            .encode(listOf(user(result("x", byteArrayOf(1)),
                AgentContentPart.ImageData(byteArrayOf(), "image/png", noVisionPlaceholder = ""),
                AgentContentPart.ImageData(byteArrayOf(2), "image/png"))), null, emptyList())
        equal("""[
            {"role":"tool","tool_call_id":"cap:x","content":"result-x"},
            {"role":"user","content":[{"type":"text","text":""},
                {"type":"text","text":"[Image attached but this model does not support vision input]"}]}
        ]""", actual)
    }

    @Test fun `empty result images are omitted but empty structured images remain`() {
        var images = 0
        val actual = encoder(imageURL = { _, _ -> images++; "empty" }).encode(listOf(
            user(result("x", byteArrayOf()), AgentContentPart.ImageData(byteArrayOf(), "")),
        ), null, emptyList())
        assertEquals(1, images)
        assertEquals(2, actual.length())
    }

    @Test fun `legacy images go only to last user with image audio text ordering`() {
        val source = listOf(LLMMessage(LLMMessage.Role.USER, "earlier"),
            LLMMessage(LLMMessage.Role.USER, "", audioParts = listOf(LLMMessage.AudioPart("wav", "opaque"))),
            LLMMessage(LLMMessage.Role.ASSISTANT, "answer"))
        equal("""[
            {"role":"user","content":"earlier"},
            {"role":"user","content":[{"type":"image_url","image_url":{"url":"data:image/png;base64,AQ=="}},
                {"type":"input_audio","input_audio":{"data":"opaque","format":"wav"}},{"type":"text","text":""}]},
            {"role":"assistant","content":"answer"}
        ]""", encoder().encode(source, null, listOf(LLMMessage.ImagePart(byteArrayOf(1), "image/png"))))
    }

    @Test fun `structured last user does not backfill legacy images onto earlier turns`() {
        val actual = encoder(imageURL = { _, _ -> error("Ignored attachments") }).encode(
            listOf(LLMMessage(LLMMessage.Role.USER, "earlier"),
                user(AgentContentPart.Text("structured")).copy(
                    audioParts = listOf(LLMMessage.AudioPart("wav", "ignored")),
                    imageParts = listOf(LLMMessage.ImagePart(byteArrayOf(1), "ignored")))),
            null, listOf(LLMMessage.ImagePart(byteArrayOf(2), "ignored")))
        equal("""[{"role":"user","content":"earlier"},{"role":"user","content":"structured"}]""", actual)
    }

    @Test fun `audio strings remain opaque and empty audio captions are omitted`() {
        for (role in LLMMessage.Role.entries) {
            val payload = "invalid\u0000e\u0301\n"
            val actual = encoder().encode(listOf(LLMMessage(role, "",
                audioParts = listOf(LLMMessage.AudioPart("", payload)))), null, emptyList())
            val content = actual.getJSONObject(0).getJSONArray("content")
            assertEquals(role.value, actual.getJSONObject(0).getString("role"))
            assertEquals(1, content.length())
            assertEquals(payload, content.getJSONObject(0).getJSONObject("input_audio").getString("data"))
        }
    }

    @Test fun `assistant ignores structured images and legacy per-message images`() {
        val e = encoder(imageURL = { _, _ -> error("Unexpected image encoding") })
        equal("""[{"role":"assistant"},{"role":"assistant","content":"plain"}]""", e.encode(listOf(
            assistant(AgentContentPart.ImageData(byteArrayOf(1), "ignored")),
            LLMMessage(LLMMessage.Role.ASSISTANT, "plain",
                imageParts = listOf(LLMMessage.ImagePart(byteArrayOf(2), "ignored")))),
            null, listOf(LLMMessage.ImagePart(byteArrayOf(3), "ignored"))))
    }

    @Test fun `reusing encoder preserves input and does not retain prior output`() {
        val tool = use("x")
        val before = tool.input.toString()
        val e = encoder()
        val sources = listOf(assistant(tool), user(result("x")))
        val first = e.encode(sources, null, emptyList())
        first.getJSONObject(0).put("content", "mutated output")
        val second = e.encode(sources, null, emptyList())
        assertFalse(second.getJSONObject(0).has("content"))
        assertEquals(before, tool.input.toString())
        assertEquals("x", tool.id)
    }
}
