package com.usesenko.app.provider.openai

import com.usesenko.app.data.model.LLMStreamChunk
import com.usesenko.app.provider.safeOptString
import org.json.JSONObject

/** One Chat turn's state. Transport framing, error mapping and usage conversion stay outside. */
internal class ChatStreamDecoder(private val emit: suspend (Event) -> Unit) {
    sealed interface Event {
        data class Chunk(val value: LLMStreamChunk) : Event
        data object FirstReasoning : Event
        data class FinishReason(val value: String, val first: Boolean, val toolCount: Int) : Event
        data class Usage(val value: JSONObject) : Event
    }

    private class Call {
        var id = ""
        var name = ""
        val arguments = StringBuilder()
        var started = false
    }

    private val calls = LinkedHashMap<Int, Call>()
    private val prefix = ThinkPrefixStreamParser()
    private val reasoning = StringBuilder()
    private var sawReasoningField = false
    private var announcedReasoning = false
    private var finishReason: String? = null

    suspend fun accept(event: JSONObject) {
        val choices = event.optJSONArray("choices")
        if (choices != null && choices.length() > 0) {
            // Keep strict element access: malformed choices fail after any
            // earlier events have already been delivered to the consumer.
            val choice = choices.getJSONObject(0)
            val delta = choice.optJSONObject("delta")
            if (delta != null) {
                sawReasoningField = sawReasoningField || delta.has("reasoning_content") || delta.has("reasoning")
                val rawReasoning = delta.safeOptString("reasoning_content", "")
                    .ifEmpty { delta.safeOptString("reasoning", "") }
                if (rawReasoning.isNotEmpty()) {
                    reasoning.append(rawReasoning)
                    if (!announcedReasoning) {
                        announcedReasoning = true
                        emit(Event.FirstReasoning)
                    }
                    chunk(LLMStreamChunk.ThinkingDelta(rawReasoning))
                }
                val text = delta.safeOptString("content", "")
                if (text.isNotEmpty()) emitPrefix(prefix.feed(text))
                val fragments = delta.optJSONArray("tool_calls")
                if (fragments != null) {
                    for (index in 0 until fragments.length()) acceptCall(fragments.getJSONObject(index))
                }
            }
            val reason = choice.safeOptString("finish_reason", "")
            if (reason.isNotEmpty()) {
                val first = finishReason == null
                finishReason = reason
                emit(Event.FinishReason(reason, first, calls.size))
            }
        }
        event.optJSONObject("usage")?.let { emit(Event.Usage(it)) }
    }

    private suspend fun acceptCall(fragment: JSONObject) {
        val call = calls.getOrPut(fragment.optInt("index", 0)) { Call() }
        fragment.safeOptString("id", "").takeIf(String::isNotEmpty)?.let { call.id = it }
        fragment.optJSONObject("function")?.let { function ->
            function.safeOptString("name", "").takeIf(String::isNotEmpty)?.let { call.name = it }
            function.safeOptString("arguments", "").takeIf(String::isNotEmpty)?.let { call.arguments.append(it) }
        }
        if (!call.started && call.id.isNotEmpty() && call.name.isNotEmpty()) {
            call.started = true
            chunk(LLMStreamChunk.ToolUseStart(call.id, call.name))
        }
        if (call.id.isNotEmpty() && call.arguments.isNotEmpty()) {
            chunk(LLMStreamChunk.ToolInputDelta(call.id, call.arguments.toString()))
        }
    }

    /**
     * The sentinel emits Finished before the reader's tool-drain step. A normal
     * EOF with a finish reason invokes this after finishInput instead.
     */
    suspend fun finishSentinel() {
        emitPrefix(prefix.finishTurn())
        if (sawReasoningField || reasoning.isNotEmpty()) {
            chunk(LLMStreamChunk.ReasoningContent(reasoning.toString()))
        }
        chunk(LLMStreamChunk.Finished(finishReason))
    }

    /** Called once after normal reader completion, including a sentinel break. */
    suspend fun finishInput() {
        emitPrefix(prefix.finishTurn())
        for (call in calls.values) {
            if (call.id.isNotEmpty() && call.name.isNotEmpty()) {
                val arguments = try { JSONObject(call.arguments.toString()) } catch (_: Exception) { JSONObject() }
                chunk(LLMStreamChunk.ToolCallComplete(call.id, call.name, arguments))
            }
        }
    }

    private suspend fun emitPrefix(output: ThinkPrefixStreamParser.Output) {
        if (output.thinking.isNotEmpty()) {
            reasoning.append(output.thinking)
            chunk(LLMStreamChunk.ThinkingDelta(output.thinking))
        }
        if (output.visible.isNotEmpty()) chunk(LLMStreamChunk.Text(output.visible))
    }

    private suspend fun chunk(value: LLMStreamChunk) = emit(Event.Chunk(value))
}
