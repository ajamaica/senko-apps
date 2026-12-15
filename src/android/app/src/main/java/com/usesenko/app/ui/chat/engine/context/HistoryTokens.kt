package com.usesenko.app.ui.chat.engine.context

import com.usesenko.app.data.model.AgentContentPart
import com.usesenko.app.data.model.LLMMessage
import com.usesenko.app.ui.chat.core.ContextMeasure

/**
 * The character estimate of a model history: about 3.5 characters a token
 * for the text, plus what each image costs and the reasoning that assistant
 * messages carry back to the provider.
 */
internal object HistoryTokens {

    private const val CHARS_PER_TOKEN = 3.5

    fun estimate(history: List<LLMMessage>, imageTokens: (ByteArray) -> Int): Int {
        var characters = 0L
        var images = 0
        var reasoning = 0
        for (message in history) {
            characters += textLength(message)
            images += message.contentParts.sumOf { part ->
                when (part) {
                    is AgentContentPart.ImageData -> imageTokens(part.data)
                    is AgentContentPart.ToolResult -> part.imageData?.let(imageTokens) ?: 0
                    else -> 0
                }
            }
            if (message.role == LLMMessage.Role.ASSISTANT) {
                message.reasoningContent?.let { reasoning += ContextMeasure.textTokens(it) }
            }
        }
        return (characters / CHARS_PER_TOKEN).toInt() + images + reasoning
    }

    /** What the provider encoders send as text: the parts when there are any, else [LLMMessage.content]. */
    private fun textLength(message: LLMMessage): Int {
        if (message.contentParts.isEmpty()) return message.content.length
        return message.contentParts.sumOf { part ->
            when (part) {
                is AgentContentPart.Text -> part.text.length
                is AgentContentPart.ToolUse -> part.input.toString().length
                is AgentContentPart.ToolResult -> part.content.length
                is AgentContentPart.ImageData -> 0
            }
        }
    }
}
