package com.usesenko.app.provider.local

import android.content.Context
import android.util.Log
import com.usesenko.app.R
import com.usesenko.app.data.model.AgentContentPart
import com.usesenko.app.data.model.AgentToolDefinition
import com.usesenko.app.data.model.LLMError
import com.usesenko.app.data.model.LLMMessage
import com.usesenko.app.data.model.LLMModel
import com.usesenko.app.data.model.LLMResponse
import com.usesenko.app.data.model.LLMStreamChunk
import com.usesenko.app.data.model.ThinkingLevel
import com.usesenko.app.provider.LLMProvider
import java.util.UUID
import java.util.concurrent.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.channels.awaitClose
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.callbackFlow
import kotlinx.coroutines.flow.flowOn
import kotlinx.coroutines.sync.withLock
import org.json.JSONObject

/**
 * Runs a downloaded LiteRT-LM model on device. Small models get the compact
 * prompt and five tools instead of the full Senko prompt. Tool calls end the
 * reply; the normal agent loop executes and persists them and sends their real
 * output on the next request. There is no server, so failures are reported as
 * provider errors and never enter the network retry loop.
 */
class LocalModelProvider(
    override var model: LLMModel,
    context: Context,
) : LLMProvider {
    private val context = context.applicationContext

    override val name: String = LocalModelCatalog.PROVIDER_NAME

    override val defaultMaxOutputTokens: Int get() = 2048

    override suspend fun sendMessageClamped(
        messages: List<LLMMessage>,
        systemPrompt: String?,
        maxTokens: Int,
        temperature: Double?,
        imageParts: List<LLMMessage.ImagePart>,
        tools: List<AgentToolDefinition>,
        thinkingLevel: ThinkingLevel,
    ): LLMResponse {
        val text = StringBuilder()
        var stopReason: String? = null
        streamMessageClamped(messages, systemPrompt, maxTokens, temperature, imageParts, tools, thinkingLevel)
            .collect { chunk ->
                when (chunk) {
                    is LLMStreamChunk.Text -> text.append(chunk.text)
                    is LLMStreamChunk.Finished -> stopReason = chunk.stopReason
                    else -> {}
                }
            }
        return LLMResponse(text.toString(), stopReason ?: "end_turn", null)
    }

    override fun streamMessageClamped(
        messages: List<LLMMessage>,
        systemPrompt: String?,
        maxTokens: Int,
        temperature: Double?,
        imageParts: List<LLMMessage.ImagePart>,
        tools: List<AgentToolDefinition>,
        thinkingLevel: ThinkingLevel,
    ): Flow<LLMStreamChunk> = callbackFlow {
        val spec = LocalModelCatalog.spec(model.id)
            ?: throw LLMError.ProviderError(context.getString(R.string.local_models_error_unknown))
        if (!LocalModelFiles.isInstalled(context, spec)) {
            throw LLMError.ProviderError(context.getString(R.string.local_models_error_not_downloaded, spec.displayName))
        }
        if (!LocalModelCatalog.fitsDevice(context, spec)) {
            throw LLMError.ProviderError(
                context.getString(R.string.local_models_error_memory, spec.displayName, spec.minimumMemoryGB),
            )
        }
        val compactTools = if (spec.supportsTools) LocalModelPrompt.compactTools(tools) else emptyList()
        // Without thinking, Qwen3 describes the tool it would use and stops
        // instead of calling it, so a tool-bearing turn thinks even with
        // thinking off; that reasoning then stays hidden.
        val thinks = spec.supportsReasoning && (thinkingLevel != ThinkingLevel.OFF || compactTools.isNotEmpty())
        val showThinking = thinkingLevel != ThinkingLevel.OFF
        val history = turns(messages)
        if (history.isEmpty()) throw LLMError.ProviderError(context.getString(R.string.local_models_error_empty))

        LocalModelRuntime.lock.withLock {
            send(LLMStreamChunk.Started)
            val reply = StringBuilder()
            var calledTool = false
            var failure: Throwable? = null
            for (attempt in 0..1) {
                val bridge = try {
                    LocalModelRuntime.engine(context, spec)
                } catch (e: Throwable) {
                    if (e is VirtualMachineError && e !is OutOfMemoryError) throw e
                    throw LLMError.ProviderError(context.getString(R.string.local_models_error_load, spec.displayName) +
                        "\n\n" + (e.message ?: e.javaClass.simpleName))
                }
                failure = null
                val done = kotlinx.coroutines.CompletableDeferred<Unit>()
                LocalModelRuntime.isGenerating = true
                try {
                    bridge.generate(
                        LocalModelPrompt.systemInstruction(systemPrompt, tools, compactTools),
                        history,
                        compactTools.map { it.toOpenAIJson().getJSONObject("function").toString() },
                        thinks,
                        THINKING_BUDGET,
                        maxTokens.coerceIn(256, spec.maxOutputTokens),
                        temperature ?: DEFAULT_TEMPERATURE,
                        object : LiteRtLmBridge.Listener {
                            override fun onText(text: String) {
                                reply.append(text)
                                trySend(LLMStreamChunk.Text(text))
                            }

                            override fun onThought(text: String) {
                                if (showThinking) trySend(LLMStreamChunk.ThinkingDelta(text))
                            }

                            override fun onToolCall(name: String, argumentsJson: String) {
                                calledTool = true
                                val args = runCatching { JSONObject(argumentsJson) }.getOrElse { JSONObject() }
                                if (name == "shell_execute" && args.has("command")) {
                                    args.put("command", LocalModelPrompt.addingCardFlag(args.optString("command")))
                                }
                                val id = "call_" + UUID.randomUUID().toString().replace("-", "").take(24)
                                trySend(LLMStreamChunk.ToolUseStart(id, name))
                                trySend(LLMStreamChunk.ToolCallComplete(id, name, args))
                            }

                            override fun onDone() {
                                done.complete(Unit)
                            }

                            override fun onError(error: Throwable) {
                                failure = error
                                done.complete(Unit)
                            }
                        },
                    )
                    try {
                        done.await()
                    } catch (e: kotlinx.coroutines.CancellationException) {
                        bridge.cancel()
                        kotlinx.coroutines.withContext(kotlinx.coroutines.NonCancellable) { done.await() }
                        throw e
                    }
                } finally {
                    runCatching { bridge.finish() }
                    LocalModelRuntime.isGenerating = false
                }
                // Some GPU drivers load a model but fail while decoding. Before
                // anything reached the chat, retry once on the CPU and keep
                // this model off the GPU from now on.
                val gpuFailed = failure != null && failure !is CancellationException && bridge.usesGpu()
                if (!gpuFailed || reply.isNotEmpty() || calledTool) break
                Log.w(TAG, "GPU generation failed for ${spec.id}; retrying on CPU", failure)
                LocalModelRuntime.disableGpu(context, spec)
            }

            failure?.let { error ->
                if (error is CancellationException) throw kotlinx.coroutines.CancellationException(error.message)
                throw LLMError.ProviderError(context.getString(R.string.local_models_error_generation) +
                    "\n\n" + (error.message ?: error.javaClass.simpleName))
            }
            if (!calledTool) {
                for (card in LocalModelPrompt.missingCards(messages, reply.toString())) {
                    val separator = if (reply.isEmpty()) "" else "\n\n"
                    reply.append(separator).append(card)
                    send(LLMStreamChunk.Text(separator + card))
                }
                if (reply.isBlank()) throw LLMError.ProviderError(context.getString(R.string.local_models_error_empty))
            }
            send(LLMStreamChunk.Finished(if (calledTool) "tool_use" else "end_turn"))
        }
        close()
        awaitClose {}
    }.flowOn(Dispatchers.IO)

    companion object {
        private const val TAG = "LocalModelProvider"

        /** Thinking past this leaves no room for the answer in a small context. */
        private const val THINKING_BUDGET = 1024
        private const val DEFAULT_TEMPERATURE = 0.6

        /**
         * Senko history as LiteRT-LM turns. Tool results ride on user messages
         * here; they become tool turns. Images are not supported, so only text
         * survives.
         */
        internal fun turns(messages: List<LLMMessage>): List<LiteRtLmBridge.Turn> {
            val result = mutableListOf<LiteRtLmBridge.Turn>()
            for (message in messages) {
                val parts = message.contentParts
                val text = if (parts.isEmpty()) {
                    message.content
                } else {
                    parts.filterIsInstance<AgentContentPart.Text>().joinToString("") { it.text }
                }
                when (message.role) {
                    LLMMessage.Role.ASSISTANT -> {
                        val calls = parts.filterIsInstance<AgentContentPart.ToolUse>()
                            .map { it.name to it.input.toString() }
                        if (text.isNotBlank() || calls.isNotEmpty()) result += LiteRtLmBridge.Turn.model(text, calls)
                    }
                    LLMMessage.Role.USER -> {
                        val results = parts.filterIsInstance<AgentContentPart.ToolResult>()
                            .map { it.name to it.content }
                        if (results.isNotEmpty()) result += LiteRtLmBridge.Turn.tool(results)
                        if (text.isNotBlank()) result += LiteRtLmBridge.Turn.user(text)
                    }
                }
            }
            // The last turn is the one sent; a reply must answer a user or tool turn.
            if (result.lastOrNull()?.isModel() == true) result += LiteRtLmBridge.Turn.user("Continue.")
            return result
        }
    }
}
