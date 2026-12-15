package com.usesenko.app.provider.openai

import com.usesenko.app.data.model.LLMError
import com.usesenko.app.data.model.LLMStreamChunk
import org.json.JSONObject

/** Per-turn Responses state. Delivery suspends at each event, before processing the next one. */
internal class ResponsesStreamDecoder(private val emit: suspend (Event) -> Unit) {
    sealed interface Event {
        data class Chunk(val value: LLMStreamChunk, val drained: Boolean = false) : Event
        data class FirstReasoning(val type: String) : Event
        data class UnknownTool(val itemId: String) : Event
        data class DrainingTool(val id: String, val name: String, val argumentLength: Int) : Event
        data class Failed(val code: String, val message: String) : Event
        data class Incomplete(val reason: String, val kept: Boolean) : Event
        data class Completed(val reason: String?, val status: String?, val tier: String,
                             val first: Boolean, val pendingTools: Int) : Event
        data class Usage(val value: JSONObject) : Event
    }

    private class Call(val id: String, val name: String, val arguments: StringBuilder = StringBuilder())
    private val pending = linkedMapOf<String, Call>()
    private var announcedReasoning = false
    private var announcedFinish = false

    /** True means the transport should stop reading (an incomplete but usable reply). */
    suspend fun accept(event: JSONObject, hasUsableOutput: Boolean): Boolean {
        val type = event.optString("type", "")
        when (type) {
            "response.reasoning_text.delta", "response.reasoning_summary_text.delta" -> {
                val text = event.optString("delta", "")
                if (text.isNotEmpty()) {
                    if (!announcedReasoning) {
                        emit(Event.FirstReasoning(type))
                        announcedReasoning = true
                    }
                    chunk(LLMStreamChunk.ThinkingDelta(text))
                }
            }
            "response.output_text.delta" -> event.optString("delta", "").takeIf { it.isNotEmpty() }
                ?.let { chunk(LLMStreamChunk.Text(it)) }
            "response.output_item.added" -> functionItem(event)?.let { item ->
                val itemId = item.optString("id", "")
                val callId = item.optString("call_id", "")
                val name = item.optString("name", "")
                if (itemId.isNotEmpty() && callId.isNotEmpty() && name.isNotEmpty()) {
                    // Re-adding an item restarts its arguments but keeps its drain position.
                    val call = Call(combine(callId, itemId), name)
                    pending[itemId] = call
                    chunk(LLMStreamChunk.ToolUseStart(call.id, name))
                }
            }
            "response.function_call_arguments.delta" -> {
                val itemId = event.optString("item_id", "")
                val call = pending[itemId]
                val text = event.optString("delta", "")
                if (call == null) emit(Event.UnknownTool(itemId))
                else if (text.isNotEmpty()) {
                    call.arguments.append(text)
                    chunk(LLMStreamChunk.ToolInputDelta(call.id, call.arguments.toString()))
                }
            }
            "response.output_item.done" -> functionItem(event)?.let { item ->
                pending.remove(item.optString("id", ""))?.let { call ->
                    complete(call, item.optString("arguments", call.arguments.toString()))
                }
            }
            "response.failed" -> {
                val error = event.optJSONObject("response")?.optJSONObject("error")
                val code = error?.optString("code")?.takeIf { it.isNotEmpty() }
                    ?.let { com.usesenko.app.provider.StreamEventLog.word(it) }?.takeIf { it.isNotEmpty() } ?: "unknown"
                // The provider's text, masked and cut like the answer of a failed request.
                val message = error?.optString("message")?.takeIf { it.isNotEmpty() }
                    ?.let { com.usesenko.app.util.SecretRedaction.errorAnswer(it, com.usesenko.app.provider.FailureText.SHOWN) }
                    ?: "response.failed with no error detail"
                emit(Event.Failed(code, message))
                if (code == "server_error" || code == "rate_limit_exceeded") {
                    throw LLMError.TransientError("[$code] $message")
                }
                throw LLMError.ProviderError("[$code] $message")
            }
            "response.incomplete" -> {
                val reason = event.optJSONObject("response")?.optJSONObject("incomplete_details")
                    ?.optString("reason")?.takeIf { it.isNotEmpty() } ?: "unknown"
                emit(Event.Incomplete(reason, hasUsableOutput))
                if (hasUsableOutput) {
                    announcedFinish = true
                    return true
                }
                throw LLMError.ProviderError("Response ended incomplete (reason: $reason)" +
                    if (reason == "max_output_tokens") BUDGET_GUIDANCE else "")
            }
            "response.completed" -> {
                val response = event.optJSONObject("response")
                val status = response?.optString("status", "")
                val output = response?.optJSONArray("output")
                val hasCalls = pending.isNotEmpty() || (output != null && (0 until output.length()).any {
                    output.optJSONObject(it)?.optString("type") == "function_call"
                })
                val reason = if (hasCalls) "tool_use" else if (status == "completed") "stop" else status
                val first = !announcedFinish
                announcedFinish = true
                emit(Event.Completed(reason, status,
                    response?.optString("service_tier", "")?.takeIf { it.isNotEmpty() } ?: "n/a",
                    first, pending.size))
                response?.optJSONObject("usage")?.let { emit(Event.Usage(it)) }
            }
        }
        return false
    }

    suspend fun finishInput() {
        for (call in pending.values) {
            emit(Event.DrainingTool(call.id, call.name, call.arguments.length))
            complete(call, call.arguments.toString(), drained = true)
        }
        pending.clear()
    }

    private fun functionItem(event: JSONObject): JSONObject? = event.optJSONObject("item")
        ?.takeIf { it.optString("type", "") == "function_call" }

    private suspend fun complete(call: Call, arguments: String, drained: Boolean = false) {
        val value = try { JSONObject(arguments) } catch (_: Exception) { JSONObject() }
        emit(Event.Chunk(LLMStreamChunk.ToolCallComplete(call.id, call.name, value), drained))
    }

    private suspend fun chunk(value: LLMStreamChunk) = emit(Event.Chunk(value))
    private fun combine(call: String, item: String) = if (item.isEmpty()) call else "$call|$item"

    private companion object {
        const val BUDGET_GUIDANCE = " — the model used its entire output budget before producing a reply" +
            " (often the thinking phase on a reasoning model). Try turning off or" +
            " lowering Deep Thinking, shortening the request, or raising the model's" +
            " Max Output Tokens."
    }
}
