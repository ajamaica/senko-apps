package com.usesenko.app.provider

import com.usesenko.app.data.model.AgentContentPart
import com.usesenko.app.data.model.LLMMessage
import com.usesenko.app.data.model.LLMModel
import com.usesenko.app.provider.gemini.GeminiProvider
import kotlinx.coroutines.runBlocking
import okhttp3.mockwebserver.MockResponse
import okhttp3.mockwebserver.MockWebServer
import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Test

class GeminiHistoryRequestTest {
    private fun request(messages: List<LLMMessage>, model: LLMModel = LLMModel.gemini3Flash,
        images: List<LLMMessage.ImagePart> = emptyList()): JSONObject {
        val server = MockWebServer()
        server.start()
        try {
            server.enqueue(MockResponse().setBody("""{"candidates":[{"content":{"parts":[{"text":"ok"}]},"finishReason":"STOP"}]}"""))
            val provider = GeminiProvider("test", model, server.url("/").toString().trimEnd('/'))
            runBlocking { provider.sendMessage(messages, "system", 1024, imageParts = images) }
            return JSONObject(server.takeRequest().body.readUtf8())
        } finally { server.shutdown() }
    }
    private fun call(signature: String? = null) = AgentContentPart.ToolUse("id", "tool", JSONObject(), signature)
    private fun assistant(vararg parts: AgentContentPart) =
        LLMMessage(LLMMessage.Role.ASSISTANT, "", contentParts = parts.toList())
    private fun user(vararg parts: AgentContentPart) =
        LLMMessage(LLMMessage.Role.USER, "", contentParts = parts.toList())

    @Test fun gemini3UnsignedHistoryBecomesPairedSummaries() {
        val contents = request(listOf(assistant(call()), user(AgentContentPart.ToolResult("id", "tool", "done"))))
            .getJSONArray("contents")
        assertEquals("[Called tool with: {}]", contents.getJSONObject(0).getJSONArray("parts").getJSONObject(0).getString("text"))
        assertEquals("[Result of tool: done]", contents.getJSONObject(1).getJSONArray("parts").getJSONObject(0).getString("text"))
    }

    @Test fun caseInsensitiveModelGatePreservesSignedCallAndOtherRequestFields() {
        val body = request(listOf(assistant(call("sig"))), LLMModel.gemini3Flash.copy(id = "custom/GEMINI-3-FLASH"))
        val block = body.getJSONArray("contents").getJSONObject(0).getJSONArray("parts").getJSONObject(0)
        assertEquals("sig", block.getString("thoughtSignature"))
        assertTrue(block.has("functionCall"))
        assertEquals("system", body.getJSONObject("systemInstruction").getJSONArray("parts").getJSONObject(0).getString("text"))
        assertEquals(1024, body.getJSONObject("generationConfig").getInt("maxOutputTokens"))
    }

    @Test fun olderModelUsesFunctionCallWithoutSignature() {
        val body = request(listOf(assistant(call(), call("sig"))), LLMModel.gemini25Flash)
        val parts = body.getJSONArray("contents").getJSONObject(0).getJSONArray("parts")
        for (i in 0..1) { assertTrue(parts.getJSONObject(i).has("functionCall")); assertFalse(parts.getJSONObject(i).has("thoughtSignature")) }
    }

    @Test fun realJvmBase64CoversToolAndStructuredImagesWithoutDroppingSummaryPixels() {
        val contents = request(listOf(assistant(call()), user(
            AgentContentPart.ToolResult("id", "tool", "done", imageData = byteArrayOf(1, 2), imageMimeType = "image/png"),
            AgentContentPart.ImageData(byteArrayOf(3), "image/webp")))).getJSONArray("contents")
        val parts = contents.getJSONObject(1).getJSONArray("parts")
        assertTrue(parts.getJSONObject(0).has("text"))
        assertEquals("AQI=", parts.getJSONObject(1).getJSONObject("inlineData").getString("data"))
        assertEquals("image/png", parts.getJSONObject(1).getJSONObject("inlineData").getString("mimeType"))
        assertEquals("Aw==", parts.getJSONObject(2).getJSONObject("inlineData").getString("data"))
    }

    @Test fun legacyEmptyUserKeepsImageBeforeSpaceAndStructuredEmptyUsesPlaceholder() {
        val legacy = request(listOf(user()), images = listOf(LLMMessage.ImagePart(byteArrayOf(1), "image/png")))
            .getJSONArray("contents").getJSONObject(0).getJSONArray("parts")
        assertEquals("AQ==", legacy.getJSONObject(0).getJSONObject("inlineData").getString("data"))
        assertEquals(" ", legacy.getJSONObject(1).getString("text"))
        val structured = request(listOf(user(AgentContentPart.Text(""))),
            images = listOf(LLMMessage.ImagePart(byteArrayOf(1), "image/png")))
            .getJSONArray("contents").getJSONObject(0).getJSONArray("parts")
        assertEquals(1, structured.length()); assertEquals("(empty)", structured.getJSONObject(0).getString("text"))
    }
}
