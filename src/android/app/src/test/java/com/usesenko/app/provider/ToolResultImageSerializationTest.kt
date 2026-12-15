package com.usesenko.app.provider

import com.usesenko.app.data.model.AgentContentPart
import com.usesenko.app.data.model.LLMMessage
import com.usesenko.app.data.model.LLMModel
import com.usesenko.app.provider.openai.OpenAIProvider
import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertTrue
import org.junit.Test

class ToolResultImageSerializationTest {

    private val pngHead = byteArrayOf(
        0x89.toByte(), 'P'.code.toByte(), 'N'.code.toByte(), 'G'.code.toByte(), 0x0D, 0x0A, 0x1A, 0x0A,
        0x00, 0x00, 0x00, 0x0D, 'I'.code.toByte(), 'H'.code.toByte(), 'D'.code.toByte(), 'R'.code.toByte(),
    )

    private fun model(id: String, vararg inputs: String) =
        LLMModel(id = id, displayName = id, provider = "Test", inputModalities = inputs.toList())

    private val vision = model("vision-model", "text", "image")
    private val visionSuffix = model("vision-model-suffix", "text", "image_input")
    private val textOnly = model("text-model", "text")

    private val imageHistory = listOf(
        LLMMessage(LLMMessage.Role.USER, "look at the chart"),
        LLMMessage(
            LLMMessage.Role.USER, "",
            contentParts = listOf(
                AgentContentPart.ToolResult(
                    id = "call_abc123", name = "read_image",
                    content = "[/var/senko/chart.png | 1635x1064 | 273116 bytes]",
                    imageData = pngHead, imageMimeType = "image/jpeg",
                ),
            ),
        ),
    )

    private val plainHistory = listOf(
        LLMMessage(LLMMessage.Role.USER, "run it"),
        LLMMessage(LLMMessage.Role.USER, "", contentParts = listOf(AgentContentPart.ToolResult("call_plain", "shell_execute", "ok"))),
    )

    private fun provider(model: LLMModel, responses: Boolean = false) =
        OpenAIProvider(apiKey = "test-key", model = model, basePath = "https://example.invalid/v1", useResponsesAPI = responses)

    private fun chat(model: LLMModel, history: List<LLMMessage> = imageHistory): JSONObject =
        provider(model).buildRequestBody(history, null, 1024, false, null, emptyList())

    private fun types(node: Any?): Set<String> = when (node) {
        is JSONObject -> node.keys().asSequence().flatMap { key ->
            val value = node.get(key)
            val own = if (key == "type" && value is String && value.isNotEmpty()) setOf(value) else emptySet()
            own + types(value)
        }.toSet()
        is JSONArray -> (0 until node.length()).flatMap { types(node.get(it)) }.toSet()
        else -> emptySet()
    }

    private fun JSONObject.messages(): List<JSONObject> = getJSONArray("messages").let { array -> List(array.length()) { array.getJSONObject(it) } }

    @Test
    fun `chat completions sends the tool image as a follow-up image block`() {
        val body = chat(vision)
        assertTrue("image_url" in types(body))
        assertTrue(body.toString().contains("data:image/jpeg;base64,"))

        val messages = body.messages()
        val toolIndex = messages.indexOfFirst { it.optString("role") == "tool" }
        assertTrue("a tool message is present", toolIndex >= 0)
        val tool = messages[toolIndex]
        assertEquals("call_abc123", tool.optString("tool_call_id"))
        assertTrue(tool.optString("content").contains("1635x1064"))

        val imageIndex = messages.indexOfFirst { "image_url" in types(it) }
        assertNotNull(messages.getOrNull(imageIndex))
        assertTrue("image after the tool message ($imageIndex vs $toolIndex)", imageIndex > toolIndex)
    }

    @Test
    fun `the image_input spelling also counts as vision`() {
        assertTrue("image_url" in types(chat(visionSuffix)))
    }

    @Test
    fun `text-only models get the tool text but no image`() {
        val body = chat(textOnly)
        assertFalse("image_url" in types(body))
        assertTrue(body.toString().contains("1635x1064"))
    }

    @Test
    fun `responses api carries the image and the function output`() {
        val body = provider(vision, responses = true).buildResponsesAPIBody(imageHistory, null, 1024, false)
        val found = types(body)
        assertTrue("input_image" in found)
        assertTrue("function_call_output" in found)
    }

    @Test
    fun `a tool result without an image adds no image block`() {
        assertFalse("image_url" in types(chat(vision, plainHistory)))
    }
}
