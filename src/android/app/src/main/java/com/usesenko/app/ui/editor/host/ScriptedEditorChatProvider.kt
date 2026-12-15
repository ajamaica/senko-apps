package com.usesenko.app.ui.editor.host

import com.usesenko.app.data.model.AgentToolDefinition
import com.usesenko.app.data.model.LLMMessage
import com.usesenko.app.data.model.LLMModel
import com.usesenko.app.data.model.LLMResponse
import com.usesenko.app.data.model.LLMStreamChunk
import com.usesenko.app.data.model.ThinkingLevel
import com.usesenko.app.provider.LLMProvider
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.awaitCancellation
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.flow
import org.json.JSONArray
import org.json.JSONObject

/**
 * The tests' chat model for an editor's Ask Senko panel (phase 3 and 4 plans, "Scripted tests"): the panel's chat runs on
 * [turns]' scripted answers, one per model request. Each tool call is streamed as the chat expects it (start, input,
 * complete) and the turn ends with `tool_use` after a call, else `end_turn`. Set on the panel's chat ViewModel only
 * (`providerOverride`), never in the provider config: DeckModel.askRunnerOverride, Sheets' `sheetsAskFake`, Photos'
 * `imagesAskFake` and Videos' `videosAskFake` extras, and the tests. [app] names the model ("Slides (scripted)",
 * `slides-scripted`). iOS twin: ScriptedEditorChatProvider in Views/EditorKit/ScriptedEditorChatProvider.swift.
 */
class ScriptedEditorChatProvider(private val turns: ScriptedEditorTurns, app: String = "Editor") : LLMProvider {
    override val name = "$app (scripted)"
    override var model = LLMModel("${app.lowercase()}-scripted", "$app (scripted)", app, contextWindow = 200_000, maxOutputTokens = 4096)

    override suspend fun sendMessageClamped(
        messages: List<LLMMessage>, systemPrompt: String?, maxTokens: Int, temperature: Double?,
        imageParts: List<LLMMessage.ImagePart>, tools: List<AgentToolDefinition>, thinkingLevel: ThinkingLevel,
    ) = LLMResponse(name, "end_turn", null)

    override fun streamMessageClamped(
        messages: List<LLMMessage>, systemPrompt: String?, maxTokens: Int, temperature: Double?,
        imageParts: List<LLMMessage.ImagePart>, tools: List<AgentToolDefinition>, thinkingLevel: ThinkingLevel,
    ): Flow<LLMStreamChunk> = flow {
        var called = false
        turns.turn(messages, tools).collect { chunk ->
            if (chunk is LLMStreamChunk.ToolCallComplete) {
                called = true
                emit(LLMStreamChunk.ToolUseStart(chunk.id, chunk.name))
                emit(LLMStreamChunk.ToolInputDelta(chunk.id, chunk.args.toString()))
            }
            emit(chunk)
        }
        emit(LLMStreamChunk.Finished(if (called) "tool_use" else "end_turn"))
    }
}

/**
 * Scripted model turns for [ScriptedEditorChatProvider], one [Turn] per model request, counted across messages: its text
 * (a word every [delayMs]), optionally one tool call ([Turn.name], else [defaultName]: `senko_slides`, `senko_sheets`,
 * `senko_images`, `senko_videos`), a turn that first waits for its [Turn.gate], one that waits until the message stops, or
 * a failure. [requests] records each turn's messages, [tools] its tool names. iOS twin: ScriptedEditorTurns.
 */
class ScriptedEditorTurns(private val turns: List<Turn>, private val delayMs: Long = 0, private val defaultName: String) {
    data class Turn(
        val text: String = "",
        val tool: JSONObject? = null,
        /** The tool's name; null: the script's default. */
        val name: String? = null,
        val waitForever: Boolean = false,
        val failure: String? = null,
        /** The turn starts once this opens: a test acts while Senko works, with no timing. */
        val gate: CompletableDeferred<Unit>? = null,
        /** The call's tool-use id; null: `call-<turn index>`. */
        val id: String? = null,
        /** A pause before the turn's call (a test acts meanwhile). */
        val delayBeforeMs: Long = 0,
    )

    val requests = mutableListOf<List<LLMMessage>>()
    val tools = mutableListOf<List<String>>()

    fun turn(messages: List<LLMMessage>, tools: List<AgentToolDefinition>): Flow<LLMStreamChunk> {
        val index = requests.size
        requests += messages.toList()
        this.tools += tools.map { it.name }
        val turn = turns.getOrNull(index) ?: Turn("Done.")
        return flow {
            turn.gate?.await()
            turn.failure?.let { throw IllegalStateException(it) }
            for (word in turn.text.split(Regex("(?<= )"))) {
                if (word.isEmpty()) continue
                if (delayMs > 0) delay(delayMs)
                emit(LLMStreamChunk.Text(word))
            }
            if (turn.tool != null && turn.delayBeforeMs > 0) delay(turn.delayBeforeMs)
            turn.tool?.let { emit(LLMStreamChunk.ToolCallComplete(turn.id ?: "call-$index", turn.name ?: defaultName, it)) }
            if (turn.waitForever) awaitCancellation()
        }
    }

    companion object {
        /**
         * `[{"text":…, "tool":{…}, "name":…, "wait":true}, …]`; a call with no name is [defaultName]'s, and `wait` is a
         * turn that waits until the message stops.
         */
        fun parse(script: String, delayMs: Long = 0, defaultName: String): ScriptedEditorTurns {
            val array = JSONArray(script)
            return ScriptedEditorTurns(List(array.length()) { i ->
                val o = array.getJSONObject(i)
                Turn(o.optString("text"), o.optJSONObject("tool"), o.optString("name").ifEmpty { null }, waitForever = o.optBoolean("wait"))
            }, delayMs, defaultName)
        }
    }
}
