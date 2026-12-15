package com.usesenko.app.ui.chat

import com.usesenko.app.data.model.AgentContentPart
import com.usesenko.app.data.model.LLMUsage
import com.usesenko.app.data.model.ModelAttributionSnapshot
import com.usesenko.app.ui.chat.engine.lifecycle.TurnRowJson
import org.json.JSONObject

// Saving the agent loop's turns as they happen: one assistant row per model
// turn and one user row per batch of tool results, so a turn cut off by a
// process death reopens as far as it got. Called from the loop (IO); no
// dispatching here, and store errors reach the caller.

/** Where this chat's rows go: the stored id, or the draft id before the first save. */
private val ChatViewModel.rowSessionId: String
    get() = realSessionId.ifEmpty { sessionId }

/**
 * The parts of the current model turn: the blocks from [turnStartBlockIndex]
 * on, as text (non-empty) and named tool calls with their parsed input.
 */
internal fun ChatViewModel.buildTurnParts(
    allToolBlocks: List<AssistantBlock>,
    turnStartBlockIndex: Int,
    toolCallInputs: Map<String, String>,
): List<AgentContentPart> {
    if (turnStartBlockIndex >= allToolBlocks.size) return emptyList()
    return allToolBlocks.drop(turnStartBlockIndex.coerceAtLeast(0)).mapNotNull { block ->
        when {
            block.kind == "text" && block.content.isNotEmpty() -> AgentContentPart.Text(block.content)
            block.kind == "tool_use" && block.toolName.isNotBlank() -> AgentContentPart.ToolUse(
                id = block.id,
                name = block.toolName,
                input = parsedToolInput(toolCallInputs[block.id]),
                thoughtSignature = block.thoughtSignature,
            )
            else -> null
        }
    }
}

/** A tool call's input as an object: empty when it is missing or cannot be read. */
private fun parsedToolInput(raw: String?): JSONObject {
    if (raw == null) return JSONObject()
    return try {
        JSONObject(raw)
    } catch (_: Exception) {
        JSONObject()
    }
}

/** The assistant row JSON for [parts] (also the live list preview). */
internal fun ChatViewModel.buildAssistantPartsJson(
    parts: List<AgentContentPart>,
    toolBlockMeta: Map<String, AssistantBlock>,
): String = TurnRowJson.assistantTurn(parts, toolBlockMeta)

/** A stopped turn's JSON: its text parts only. */
internal fun ChatViewModel.buildAssistantPartsJson(parts: List<AgentContentPart>): String =
    TurnRowJson.textOnly(parts)

/**
 * Saves one model turn as an assistant row with its usage, reasoning and
 * the model that served it. Returns the row id, or null for an empty turn.
 */
internal suspend fun ChatViewModel.persistAssistantTurn(
    parts: List<AgentContentPart>,
    usage: LLMUsage?,
    reasoningContent: String? = null,
    toolBlockMeta: Map<String, AssistantBlock> = emptyMap(),
): String? {
    if (parts.isEmpty()) return null
    val row = chatRepository.appendMessage(
        sessionId = rowSessionId,
        role = "assistant",
        partsJson = buildAssistantPartsJson(parts, toolBlockMeta),
        tokenUsage = usage?.let(TurnRowJson::usage),
        reasoningContent = reasoningContent,
        modelSnapshot = servingModelSnapshot(),
    )
    return row.id
}

/** Saves the tool results in [parts] as one user row. Null when there are none. */
internal suspend fun ChatViewModel.persistToolResultMessage(parts: List<AgentContentPart>): String? {
    val json = TurnRowJson.toolResults(parts) ?: return null
    return chatRepository.appendMessage(rowSessionId, "user", json).id
}

/** The current model and the entry serving it, for the row's attribution columns. */
private fun ChatViewModel.servingModelSnapshot(): ModelAttributionSnapshot? {
    val model = currentModel ?: return null
    val entry = _activeEntryId.value?.let(::configEntry)
    val instance = entry?.let { providerRepository.instance(it.providerInstanceId) }
    return ModelAttributionSnapshot(
        modelId = model.id,
        displayName = model.displayName,
        providerTypeRaw = instance?.providerType?.name ?: "",
        providerInstanceId = entry?.providerInstanceId,
    )
}
