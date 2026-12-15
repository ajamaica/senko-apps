package com.usesenko.app.provider

import com.usesenko.app.data.model.AgentToolDefinition
import com.usesenko.app.data.model.LLMError
import com.usesenko.app.data.model.LLMMessage
import com.usesenko.app.data.model.LLMModel
import com.usesenko.app.data.model.LLMResponse
import com.usesenko.app.data.model.LLMStreamChunk
import com.usesenko.app.data.model.ThinkingLevel
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.flow

interface LLMProvider {
    val name: String
    var model: LLMModel
    val defaultMaxOutputTokens: Int get() = 16384
    val streamTextIsMonolithic: Boolean get() = false

    fun effectiveMaxOutputTokens(model: LLMModel): Int = model.maxOutputTokens ?: defaultMaxOutputTokens

    fun clampThinkingLevel(level: ThinkingLevel): ThinkingLevel =
        model.catalogMaxThinkingLevel.let { ceiling -> if (level.rank > ceiling.rank) ceiling else level }

    suspend fun sendMessage(
        messages: List<LLMMessage>, systemPrompt: String?, maxTokens: Int,
        temperature: Double? = null, imageParts: List<LLMMessage.ImagePart> = emptyList(),
        tools: List<AgentToolDefinition> = emptyList(), thinkingLevel: ThinkingLevel = ThinkingLevel.OFF,
    ): LLMResponse = sendMessageClamped(messages, systemPrompt, maxTokens, temperature, imageParts, tools, clampThinkingLevel(thinkingLevel))

    fun streamMessage(
        messages: List<LLMMessage>, systemPrompt: String?, maxTokens: Int,
        temperature: Double? = null, imageParts: List<LLMMessage.ImagePart> = emptyList(),
        tools: List<AgentToolDefinition> = emptyList(), thinkingLevel: ThinkingLevel = ThinkingLevel.OFF,
    ): Flow<LLMStreamChunk> = streamMessageClamped(messages, systemPrompt, maxTokens, temperature, imageParts, tools, clampThinkingLevel(thinkingLevel))

    suspend fun sendMessageClamped(
        messages: List<LLMMessage>, systemPrompt: String?, maxTokens: Int, temperature: Double?,
        imageParts: List<LLMMessage.ImagePart>, tools: List<AgentToolDefinition>, thinkingLevel: ThinkingLevel,
    ): LLMResponse

    fun streamMessageClamped(
        messages: List<LLMMessage>, systemPrompt: String?, maxTokens: Int, temperature: Double?,
        imageParts: List<LLMMessage.ImagePart>, tools: List<AgentToolDefinition>, thinkingLevel: ThinkingLevel,
    ): Flow<LLMStreamChunk>
}

fun Flow<LLMStreamChunk>.failOnSilentEmptyCompletion(providerName: String): Flow<LLMStreamChunk> = flow {
    var useful = false
    collect { chunk ->
        useful = useful || when (chunk) {
            is LLMStreamChunk.Text -> chunk.text.isNotEmpty()
            is LLMStreamChunk.ThinkingDelta -> chunk.text.isNotEmpty()
            is LLMStreamChunk.ReasoningContent -> chunk.content.isNotEmpty()
            is LLMStreamChunk.Finished -> chunk.stopReason != null
            is LLMStreamChunk.ToolUseStart, is LLMStreamChunk.ToolInputDelta,
            is LLMStreamChunk.ToolCallComplete, is LLMStreamChunk.MediaAttachment -> true
            else -> false
        }
        emit(chunk)
    }
    if (!useful) {
        android.util.Log.w("LLMProvider", "$providerName: stream completed with no content and no finish reason — treating as transient upstream failure")
        throw LLMError.TransientError("Server returned an empty response (connection dropped or upstream error)")
    }
}
