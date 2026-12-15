package com.usesenko.app.provider.anthropic

import com.usesenko.app.data.model.LLMStreamChunk
import com.usesenko.app.data.model.LLMUsage
import com.usesenko.app.provider.safeOptString
import org.json.JSONObject

/** One response's event state; framing, usage policy and transport stay with the provider. */
internal class AnthropicStreamDecoder(
    private val usage: (JSONObject) -> LLMUsage,
    private val log: (String) -> Unit,
    private val emit: suspend (LLMStreamChunk) -> Unit,
) {
    private class Tool(val id: String, val name: String) {
        val input = StringBuilder()
    }

    // Preserve the provider's single active tool, including events that omit or
    // reuse the block index.
    private var tool: Tool? = null

    /**
     * One `data:` payload of the stream. A payload that is not JSON is skipped. The log gets the kind and the size
     * of each, never its text.
     */
    suspend fun acceptPayload(raw: String) {
        val event = try { JSONObject(raw) } catch (error: Exception) {
            log(com.usesenko.app.provider.StreamEventLog.unreadable(error, raw.length))
            return
        }
        log(com.usesenko.app.provider.StreamEventLog.event(event, raw.length))
        accept(event)
    }

    suspend fun accept(event: JSONObject) {
        when (event.safeOptString("type")) {
            "message_start" -> {
                emit(LLMStreamChunk.Started)
                emitUsage(event.optJSONObject("message")?.optJSONObject("usage"))
            }
            "message_delta" -> {
                emitUsage(event.optJSONObject("usage"))
                emit(LLMStreamChunk.Finished(
                    event.optJSONObject("delta")?.safeOptString("stop_reason")?.ifEmpty { null },
                ))
            }
            "content_block_start" -> event.optJSONObject("content_block")?.let { block ->
                if (block.safeOptString("type") == "tool_use") {
                    val next = Tool(block.safeOptString("id"), block.safeOptString("name"))
                    tool = next
                    log("→ ToolUseStart id=${next.id} name=${next.name}")
                    emit(LLMStreamChunk.ToolUseStart(next.id, next.name))
                }
            }
            "content_block_delta" -> event.optJSONObject("delta")?.let { delta ->
                when (delta.safeOptString("type")) {
                    "text_delta" -> delta.safeOptString("text").takeIf(String::isNotEmpty)?.let {
                        emit(LLMStreamChunk.Text(it))
                    }
                    "thinking_delta" -> delta.safeOptString("thinking").takeIf(String::isNotEmpty)?.let {
                        emit(LLMStreamChunk.ThinkingDelta(it))
                    }
                    "input_json_delta" -> appendInput(delta.safeOptString("partial_json"))
                }
            }
            "content_block_stop" -> completeTool()
        }
    }

    private suspend fun emitUsage(json: JSONObject?) {
        if (json != null) emit(LLMStreamChunk.Usage(usage(json)))
    }

    private suspend fun appendInput(fragment: String) {
        val current = tool ?: return
        if (fragment.isEmpty()) return
        current.input.append(fragment)
        log("→ ToolInputDelta id=${current.id} accumulated=${current.input.length}chars")
        emit(LLMStreamChunk.ToolInputDelta(current.id, current.input.toString()))
    }

    private suspend fun completeTool() {
        val current = tool ?: return
        val arguments = try { JSONObject(current.input.toString()) } catch (_: Exception) { JSONObject() }
        log("→ ToolCallComplete id=${current.id} name=${current.name} args=${com.usesenko.app.ui.chat.engine.tools.ToolCallLog.shapeOf(arguments)}")
        emit(LLMStreamChunk.ToolCallComplete(current.id, current.name, arguments))
        tool = null
    }
}
