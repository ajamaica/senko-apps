package com.usesenko.app.provider

import com.usesenko.app.data.model.AgentContentPart
import com.usesenko.app.data.model.LLMMessage
import com.usesenko.app.data.model.LLMModel
import com.usesenko.app.data.model.ThinkingLevel
import com.usesenko.app.provider.openai.OpenAIProvider
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Test

class ChatHistoryRequestTest {
    @Test fun `actual request builder retains model thinking and Mistral reasoning gates`() {
        val policies = listOf(
            Triple(null, ThinkingLevel.OFF, false), Triple(null, ThinkingLevel.MEDIUM, true),
            Triple(false, ThinkingLevel.OFF, false), Triple(false, ThinkingLevel.MEDIUM, false),
            Triple(true, ThinkingLevel.OFF, true), Triple(true, ThinkingLevel.MEDIUM, true),
        )
        val history = listOf(
            LLMMessage(LLMMessage.Role.ASSISTANT, "plain", reasoningContent = "captured"),
            LLMMessage(LLMMessage.Role.ASSISTANT, "", contentParts = listOf(AgentContentPart.Text(""))),
            LLMMessage(LLMMessage.Role.USER, "user"),
        )
        for ((support, level, expected) in policies) {
            for (mistral in listOf(false, true)) {
                val provider = OpenAIProvider(apiKey = "test",
                    model = LLMModel.gpt4oMini.copy(supportsReasoning = support),
                    basePath = if (mistral) "https://api.mistral.ai/v1" else "https://example.invalid/v1")
                val messages = provider.buildRequestBody(history, null, 1024, false, null,
                    emptyList(), thinkingLevel = level).getJSONArray("messages")
                val include = expected && !mistral
                for (index in 0..1) assertEquals(include, messages.getJSONObject(index).has("reasoning_content"))
                if (include) {
                    assertEquals("captured", messages.getJSONObject(0).getString("reasoning_content"))
                    assertEquals("", messages.getJSONObject(1).getString("reasoning_content"))
                }
                assertFalse(messages.getJSONObject(2).has("reasoning_content"))
            }
        }
    }

    @Test fun `actual request builder keeps initial ID cap and final duplicate repair`() {
        val history = (0..1).flatMap { index ->
            listOf(
                LLMMessage(LLMMessage.Role.ASSISTANT, "", contentParts = listOf(
                    AgentContentPart.ToolUse("call|item-$index", "lookup", JSONObject()))),
                LLMMessage(LLMMessage.Role.USER, "", contentParts = listOf(
                    AgentContentPart.ToolResult("call|item-$index", "lookup", "answer-$index"))),
            )
        }
        val messages = OpenAIProvider(apiKey = "test", model = LLMModel.gpt4oMini,
            basePath = "https://example.invalid/v1")
            .buildRequestBody(history, "", 1024, false, null, emptyList()).getJSONArray("messages")
        assertEquals("system", messages.getJSONObject(0).getString("role"))
        for ((index, id) in listOf("call", "call-2").withIndex()) {
            assertEquals(id, messages.getJSONObject(1 + index * 2).getJSONArray("tool_calls")
                .getJSONObject(0).getString("id"))
            assertEquals(id, messages.getJSONObject(2 + index * 2).getString("tool_call_id"))
            assertEquals("answer-$index", messages.getJSONObject(2 + index * 2).getString("content"))
        }
    }
}
