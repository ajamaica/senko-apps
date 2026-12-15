package com.usesenko.app.provider.openai

import com.usesenko.app.data.model.LLMStreamChunk
import com.usesenko.app.provider.StreamEventLog
import org.json.JSONObject

/** One stream's framing, decoder delivery and terminal ordering, independent of HTTP. */
internal class OpenAIStreamEvents(
    private val format: Format,
    private val modelId: () -> String,
    private val mapInlineError: (Int, String) -> Throwable,
    private val emit: suspend (LLMStreamChunk) -> Unit,
    private val log: (Level, String) -> Unit,
) {
    enum class Format { CHAT, RESPONSES }
    enum class Level { DEBUG, INFO, WARNING, ERROR, TOOL }
    private data class Completion(val reason: String?)

    private val stats = Statistics()
    private var completion: Completion? = null
    private var sentFinished = false
    private val chat = if (format == Format.CHAT) ChatStreamDecoder(::chatEvent) else null
    private val responses = if (format == Format.RESPONSES) ResponsesStreamDecoder(::responsesEvent) else null

    suspend fun read(readLine: () -> String?) {
        try {
            emit(LLMStreamChunk.Started)
            while (true) {
                val line = readLine() ?: break
                if (!line.startsWith("data:")) continue
                val payload = line.substring(5).removePrefix(" ")
                if (payload == "[DONE]") {
                    finish()
                    break
                }
                val event = try { JSONObject(payload) } catch (error: Exception) {
                    log(Level.WARNING, "[T321] " + StreamEventLog.unreadable(error, payload.length))
                    continue
                }
                log(Level.TOOL, StreamEventLog.event(event, payload.length))
                stats.record(event)
                if (responses != null) {
                    if (responses.accept(event, stats.usableText)) break
                } else {
                    event.optJSONObject("error")?.let { throw mapInlineError(it.optInt("code", 0), event.toString()) }
                    chat!!.accept(event)
                }
            }
            chat?.finishInput()
            responses?.finishInput()
            if (completion != null && !sentFinished) {
                finish()
                log(Level.INFO, "[T321] stream ended without [DONE] — emitted Finished(finishReason=${completion?.reason}) from tail")
            }
            if (completion == null) {
                log(Level.WARNING, "[T321] stream ended WITHOUT finish_reason: ${stats.summary()} model=${modelId()}")
            } else log(Level.INFO, "[T321] stream complete: ${stats.summary()}")
        } catch (error: Exception) {
            val frames = error.stackTrace.take(3).joinToString(" | ") { "${it.className}.${it.methodName}:${it.lineNumber}" }
            log(Level.ERROR, "[T321] stream parse exception: ${StreamEventLog.failure(error)} @ $frames " +
                "(events=${stats.events} contentLen=${stats.content} reasoningLen=${stats.reasoning})")
            throw error
        }
    }

    private suspend fun finish() {
        if (chat != null) chat.finishSentinel() else emit(LLMStreamChunk.Finished(completion?.reason))
        sentFinished = true
    }

    private suspend fun deliver(chunk: LLMStreamChunk, drained: Boolean = false) {
        if (!drained) {
            val suffix = if (format == Format.RESPONSES) " (Responses)" else ""
            val message = when (chunk) {
                is LLMStreamChunk.ToolUseStart -> "→ ToolUseStart$suffix id=${chunk.id} name=${chunk.name}"
                is LLMStreamChunk.ToolCallComplete -> "→ ToolCallComplete$suffix id=${chunk.id} name=${chunk.name} args=${com.usesenko.app.ui.chat.engine.tools.ToolCallLog.shapeOf(chunk.args)}"
                is LLMStreamChunk.ToolInputDelta -> if (format == Format.CHAT) {
                    "→ ToolInputDelta id=${chunk.id} accumulated=${chunk.accumulated.length}chars"
                } else null
                else -> null
            }
            message?.let { log(Level.TOOL, it) }
        }
        emit(chunk)
    }

    private suspend fun usage(value: JSONObject) {
        stats.usage = true
        val responses = format == Format.RESPONSES
        log(Level.INFO, "[T321] ${if (responses) "Responses " else ""}usage block: ${StreamEventLog.counts(value)}")
        emit(LLMStreamChunk.Usage(if (responses) OpenAIUsageDecoder.responses(value) else OpenAIUsageDecoder.chat(value)))
    }

    private suspend fun chatEvent(event: ChatStreamDecoder.Event) {
        when (event) {
            is ChatStreamDecoder.Event.Chunk -> deliver(event.value)
            is ChatStreamDecoder.Event.Usage -> usage(event.value)
            ChatStreamDecoder.Event.FirstReasoning -> log(Level.INFO,
                "Chat Completions: first reasoning_content delta arrived on ${modelId()} — streaming Thinking content")
            is ChatStreamDecoder.Event.FinishReason -> {
                completion = Completion(event.value)
                if (event.first) log(Level.INFO, "[T321] finish_reason=${event.value} contentLen=${stats.content} " +
                    "reasoningLen=${stats.reasoning} toolCallEvents=${stats.tools} accumulators=${event.toolCount}")
            }
        }
    }

    private suspend fun responsesEvent(event: ResponsesStreamDecoder.Event) {
        when (event) {
            is ResponsesStreamDecoder.Event.Chunk -> deliver(event.value, event.drained)
            is ResponsesStreamDecoder.Event.Usage -> usage(event.value)
            is ResponsesStreamDecoder.Event.FirstReasoning -> log(Level.INFO,
                "Responses API: first reasoning delta arrived (type=${event.type}) — streaming Thinking content")
            is ResponsesStreamDecoder.Event.UnknownTool -> log(Level.WARNING,
                "Responses API: function_call_arguments.delta for unknown item_id=${event.itemId} — dropping")
            is ResponsesStreamDecoder.Event.DrainingTool -> log(Level.WARNING,
                "Stream ended mid-tool-call id=${event.id} name=${event.name} argsLen=${event.argumentLength} — flushing as ToolCallComplete (T248)")
            is ResponsesStreamDecoder.Event.Failed -> log(Level.ERROR,
                "Responses API response.failed — code=${StreamEventLog.word(event.code)} message=${com.usesenko.app.util.SecretRedaction.errorAnswer(event.message, 200)}")
            is ResponsesStreamDecoder.Event.Incomplete -> {
                if (event.kept) {
                    completion = Completion("length")
                    log(Level.WARNING, "Responses API response.incomplete — reason=${event.reason}; keeping ${stats.content}ch of partial output (finish_reason=length)")
                } else log(Level.ERROR, "Responses API response.incomplete — reason=${event.reason} (no usable output)")
            }
            is ResponsesStreamDecoder.Event.Completed -> {
                completion = Completion(event.reason)
                if (event.first) log(Level.INFO, "[T321] Responses finish_reason=${event.reason} status=${event.status} " +
                    "service_tier=${event.tier} contentLen=${stats.content} reasoningLen=${stats.reasoning} toolCallAccumulators=${event.pendingTools}")
            }
        }
    }

    /** Counts wire fields without buffering text. Chat-shaped envelopes retain precedence. */
    private inner class Statistics {
        var events = 0
        var content = 0
        var reasoning = 0
        var tools = 0
        var usage = false
        var usableText = false

        fun record(event: JSONObject) {
            events++
            val delta = event.optJSONArray("choices")?.optJSONObject(0)?.optJSONObject("delta")
            if (delta != null) {
                val textSize = delta.optString("content", "").length
                val reasoningSize = delta.optString("reasoning_content", "").length
                val alternateSize = delta.optString("reasoning", "").length
                val calls = delta.optJSONArray("tool_calls")?.length() ?: 0
                if (textSize + reasoningSize + alternateSize + calls > 0 || delta.has("role")) {
                    log(Level.DEBUG, "[T321] SSE delta: contentLen=$textSize rcLen=$reasoningSize rLen=$alternateSize " +
                        "toolCalls=$calls role='${StreamEventLog.word(delta.optString("role", ""))}'")
                }
                content += textSize
                reasoning += reasoningSize + alternateSize
                tools += calls
                return
            }
            val type = event.optString("type", "")
            if (type.isEmpty()) return
            val text = event.optString("delta", "")
            if (type.contains("delta") || type in summaryEvents) {
                log(Level.DEBUG, "[T321] SSE responses type=${StreamEventLog.word(type)} deltaLen=${text.length}")
            }
            if (type == "response.output_text.delta") {
                content += text.length
                usableText = usableText || text.isNotBlank()
            }
            if (type.startsWith("response.reasoning_")) reasoning += text.length
        }

        fun summary() = "events=$events contentLen=$content reasoningLen=$reasoning toolCallEvents=$tools sawUsage=$usage"
    }

    private companion object {
        val summaryEvents = setOf("response.completed", "response.output_item.added", "response.output_item.done")
    }
}
