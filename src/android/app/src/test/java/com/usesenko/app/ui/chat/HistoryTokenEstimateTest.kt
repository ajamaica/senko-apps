package com.usesenko.app.ui.chat

import com.usesenko.app.data.model.AgentContentPart
import com.usesenko.app.data.model.LLMMessage
import org.junit.Assert.assertEquals
import org.junit.Test

/** [estimateHistoryTokens], the history half of the compact checks' fallback estimate. */
class HistoryTokenEstimateTest {

    private val noImages: (ByteArray) -> Int = { 0 }

    @Test
    fun `a content-only message such as an injected compact summary is counted`() {
        val summary = LLMMessage(role = LLMMessage.Role.USER, content = "s".repeat(7_000))
        assertEquals(2_000, estimateHistoryTokens(listOf(summary), noImages))
    }

    @Test
    fun `content parts are counted instead of content when present`() {
        val message = LLMMessage(
            role = LLMMessage.Role.USER,
            content = "ignored".repeat(1_000),
            contentParts = listOf(
                AgentContentPart.Text("t".repeat(350)),
                AgentContentPart.ToolResult(id = "1", name = "shell_execute", content = "r".repeat(350), imageData = ByteArray(4)),
                AgentContentPart.ImageData(data = ByteArray(4), mimeType = "image/png"),
            ),
        )
        assertEquals(200 + 2 * 85, estimateHistoryTokens(listOf(message)) { 85 })
    }

    @Test
    fun `reasoning sent back with an assistant message is counted`() {
        val call = listOf(AgentContentPart.ToolUse(id = "1", name = "shell_execute", input = org.json.JSONObject()))
        val bare = LLMMessage(role = LLMMessage.Role.ASSISTANT, content = "", contentParts = call)
        val base = estimateHistoryTokens(listOf(bare), noImages)
        // An opaque blob: about three tokens for four characters.
        val blob = "fugu-r1:" + "Ci4DeqPfJOjJfgqc6JS3".repeat(1_000)
        assertEquals(blob.length * 3 / 4, estimateHistoryTokens(listOf(bare.copy(reasoningContent = blob)), noImages) - base)
        // Readable reasoning is priced like any other text.
        val prose = "weigh the two options ".repeat(100)
        assertEquals((prose.length / 3.5).toInt(), estimateHistoryTokens(listOf(bare.copy(reasoningContent = prose)), noImages) - base)
        // A user message never carries reasoning.
        val user = LLMMessage(role = LLMMessage.Role.USER, content = "hi", reasoningContent = blob)
        assertEquals(estimateHistoryTokens(listOf(user.copy(reasoningContent = null)), noImages), estimateHistoryTokens(listOf(user), noImages))
    }
}
