package com.usesenko.app.provider

import com.usesenko.app.data.model.LLMMessage
import com.usesenko.app.data.model.LLMModel
import com.usesenko.app.provider.openai.OpenAIProvider
import kotlinx.coroutines.runBlocking
import okhttp3.mockwebserver.MockResponse
import okhttp3.mockwebserver.MockWebServer
import org.json.JSONArray
import org.json.JSONObject
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import java.util.concurrent.TimeUnit

class ResponsesTopLevelImageTest {

    private lateinit var server: MockWebServer

    @Before fun start() {
        server = MockWebServer().apply { start() }
        val events = listOf(
            JSONObject().put("type", "response.output_text.delta").put("delta", "ok"),
            JSONObject().put("type", "response.completed").put("response", JSONObject().put("status", "completed")),
        )
        server.enqueue(MockResponse().setHeader("Content-Type", "text/event-stream")
            .setBody(events.joinToString("") { "data: $it\n\n" }))
    }

    @After fun stop() = server.shutdown()

    private val vision = LLMModel(id = "gpt-5.6-luna", displayName = "gpt-5.6-luna", provider = "OpenAI", inputModalities = listOf("text", "image"))
    private val textOnly = LLMModel(id = "text-only-model", displayName = "text-only-model", provider = "OpenAI", inputModalities = listOf("text"))
    private val bytes = ByteArray(8) { (it + 1).toByte() }

    private fun image(mime: String = "image/png", placeholder: String? = null) =
        LLMMessage.ImagePart(bytes, mime, noVisionPlaceholder = placeholder)

    private fun send(model: LLMModel, images: List<LLMMessage.ImagePart>, text: String = "describe this image"): JSONObject {
        val provider = OpenAIProvider(apiKey = "test-key", model = model,
            basePath = server.url("/").toString().trimEnd('/'), useResponsesAPI = true)
        runBlocking { provider.sendMessage(listOf(LLMMessage(LLMMessage.Role.USER, text)), null, 256, imageParts = images) }
        return JSONObject(server.takeRequest(5, TimeUnit.SECONDS)!!.body.readUtf8())
    }

    private fun JSONObject.lastInput(): JSONObject {
        val input = optJSONArray("input") ?: throw AssertionError("body has no input array")
        return input.getJSONObject(input.length() - 1)
    }

    private fun JSONObject.lastContentBlocks(): List<JSONObject> {
        val content = lastInput().opt("content") as? JSONArray ?: throw AssertionError("last input content is not an array")
        return List(content.length()) { content.getJSONObject(it) }
    }

    private fun List<JSONObject>.ofType(type: String) = filter { it.optString("type") == type }

    @Test
    fun `a vision model gets one inline image as a data url`() {
        val images = send(vision, listOf(image())).lastContentBlocks().ofType("input_image")
        assertEquals(1, images.size)
        val url = images.single().get("image_url")
        assertTrue("image_url should be a plain string", url is String)
        url as String
        assertTrue(url, url.startsWith("data:image/") && url.contains(";base64,"))
    }

    @Test
    fun `the user text rides beside the image`() {
        val texts = send(vision, listOf(image()), "transcribe the table").lastContentBlocks().ofType("input_text")
        assertEquals(1, texts.size)
        assertEquals("transcribe the table", texts.single().getString("text"))
    }

    @Test
    fun `every attached image becomes its own block`() {
        val blocks = send(vision, listOf(image("image/png"), image("image/jpeg"))).lastContentBlocks()
        assertEquals(2, blocks.ofType("input_image").size)
    }

    @Test
    fun `a text-only model gets the placeholder instead of the image`() {
        val placeholder = "[Image attached: /tmp/x.png — call read_image]"
        val blocks = send(textOnly, listOf(image(placeholder = placeholder))).lastContentBlocks()
        assertEquals(0, blocks.ofType("input_image").size)
        assertTrue(blocks.ofType("input_text").any { it.optString("text").contains("call read_image") })
    }

    @Test
    fun `without images the content stays a plain string`() {
        assertEquals("plain question", send(vision, emptyList(), "plain question").lastInput().get("content"))
    }
}
