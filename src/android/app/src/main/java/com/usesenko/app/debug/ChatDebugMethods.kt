package com.usesenko.app.debug

import android.content.Context
import com.usesenko.app.SenkoApp
import com.usesenko.app.data.db.ChatSessionEntity
import com.usesenko.app.data.db.MessageEntity
import com.usesenko.app.service.SessionActivityTracker
import org.json.JSONArray
import org.json.JSONObject

/** Read-only projections of the chat repository for the debug protocol. */
internal object ChatDebugMethods {
    private fun app(context: Context) = context.applicationContext as SenkoApp
    private fun nullable(value: Any?): Any = value ?: JSONObject.NULL
    private fun sessionId(params: JSONObject): String = params.optString("sessionId", "").also {
        if (it.isEmpty()) throw RPCException(-32602, "Missing 'sessionId' param")
    }
    private suspend fun session(context: Context, params: JSONObject): ChatSessionEntity =
        app(context).chatRepository.dao.getSession(sessionId(params)) ?: throw RPCException(-32602, "Session not found")

    private fun metadata(context: Context, session: ChatSessionEntity): JSONObject {
        val model = app(context).providerRepository.config.value.modelEntries
            .firstOrNull { it.model.id == session.modelId }?.model
        return JSONObject().put("id", session.id).put("title", nullable(session.title))
            .put("modelId", session.modelId).put("modelName", model?.displayName ?: session.modelId)
            .put("source", nullable(session.source)).put("isRunning", SessionActivityTracker.isActive(session.id))
            .put("memoryEnabled", session.memoryEnabled == 1).put("category", nullable(session.category))
            .put("createdAt", session.createdAt).put("updatedAt", session.updatedAt)
    }

    suspend fun sessionsList(context: Context, params: JSONObject): JSONObject {
        val dao = app(context).chatRepository.dao
        val limit = params.optInt("limit", 50).coerceIn(1, 500)
        val includeEmpty = params.optBoolean("includeEmpty", false)
        val sessions = JSONArray()
        for (session in dao.listSessions()) {
            if (!includeEmpty && dao.lastMessageParts(session.id) == null) continue
            sessions.put(metadata(context, session).put("lastMessagePreview", nullable(session.lastMessage))
                .put("pinnedAt", nullable(session.pinnedAt)))
            if (sessions.length() == limit) break
        }
        return JSONObject().put("count", sessions.length()).put("sessions", sessions)
    }

    suspend fun sessionsGet(context: Context, params: JSONObject): JSONObject {
        val session = session(context, params)
        return metadata(context, session).put("messageCount", app(context).chatRepository.dao.messageCountForSession(session.id))
    }

    private fun message(message: MessageEntity, tools: Boolean, reasoning: Boolean): JSONObject {
        val result = JSONObject().put("id", message.id).put("role", message.role).put("createdAt", message.createdAt)
        val parts = runCatching { JSONArray(message.partsJson) }.getOrNull()
        if (parts == null) result.put("content", message.partsJson) else {
            result.put("parts", parts)
            val content = (0 until parts.length()).mapNotNull { index ->
                parts.optJSONObject(index)?.takeIf { it.optString("type") == "text" }?.optString("value", "")
            }.joinToString("")
            if (content.isNotEmpty()) result.put("content", content)
            if (tools) {
                val calls = JSONArray()
                for (index in 0 until parts.length()) {
                    val part = parts.optJSONObject(index) ?: continue
                    if (part.optString("type") in setOf("tool_call", "tool_use", "tool_result")) calls.put(part)
                }
                if (calls.length() > 0) result.put("toolCalls", calls)
            }
        }
        message.tokenUsage?.let { raw -> result.put("tokenUsage", runCatching { JSONObject(raw) }.getOrElse { raw }) }
        if (reasoning) result.put("reasoningContent", nullable(message.reasoningContent))
        return result
    }

    suspend fun messagesList(context: Context, params: JSONObject): JSONObject {
        val session = session(context, params)
        val roles = params.optJSONArray("roles")?.let { array ->
            (0 until array.length()).map { array.optString(it) }.toSet()
        }
        val matched = app(context).chatRepository.dao.loadMessages(session.id).filter {
            roles == null || roles.isEmpty() || it.role in roles
        }
        val selected = matched.drop(params.optInt("offset", 0).coerceAtLeast(0))
            .take(params.optInt("limit", 200).coerceIn(1, 1000))
        val messages = JSONArray()
        selected.forEach { messages.put(message(it, params.optBoolean("includeTools", true), params.optBoolean("includeReasoning", false))) }
        return JSONObject().put("sessionId", session.id).put("totalCount", matched.size)
            .put("count", selected.size).put("messages", messages)
    }

    suspend fun sessionsUsage(context: Context, params: JSONObject): JSONObject {
        val session = session(context, params)
        val fields = listOf("inputTokens", "outputTokens", "cacheReadTokens", "cacheCreationTokens", "reasoningTokens")
        val sum = LongArray(fields.size)
        val turns = JSONArray()
        app(context).chatRepository.dao.loadMessages(session.id).filter { it.role == "assistant" }.forEach { message ->
            val usage = message.tokenUsage?.let { runCatching { JSONObject(it) }.getOrNull() } ?: return@forEach
            val turn = JSONObject().put("messageId", message.id).put("createdAt", message.createdAt)
            fields.forEachIndexed { index, field ->
                val value = usage.optLong(field, 0)
                sum[index] += value
                turn.put(field, value)
            }
            turns.put(turn)
        }
        val totals = JSONObject().put("turnCount", turns.length())
        fields.forEachIndexed { index, field -> totals.put(field, sum[index]) }
        return JSONObject().put("sessionId", session.id).put("totals", totals).apply {
            if (params.optBoolean("perTurn", false)) put("turns", turns)
        }
    }

    fun modelsList(context: Context, params: JSONObject): JSONObject {
        val config = app(context).providerRepository.config.value
        val groups = JSONArray()
        config.modelGroups.forEach { group ->
            groups.put(JSONObject().put("id", group.id).put("name", group.name)
                .put("memberEntryIds", JSONArray(group.memberEntryIds)).put("strategy", group.strategy.name)
                .put("isDefault", group.id == config.defaultPrimaryGroupId))
        }
        val entries = JSONArray()
        config.modelEntries.forEach { entry ->
            if (entry.isHidden && !params.optBoolean("includeHidden", false)) return@forEach
            val provider = config.instances.firstOrNull { it.id == entry.providerInstanceId } ?: return@forEach
            if (!provider.isEnabled && !params.optBoolean("includeDisabled", false)) return@forEach
            val model = entry.model
            val modalities = model.inputModalities.orEmpty()
            entries.put(JSONObject().put("id", entry.id).put("modelId", model.id).put("modelName", model.displayName)
                .put("providerInstanceId", provider.id).put("providerInstanceName", provider.label)
                .put("providerType", provider.providerType.name).put("hidden", entry.isHidden)
                .put("contextWindow", nullable(model.contextWindow)).put("maxOutputTokens", nullable(model.maxOutputTokens))
                .put("supportsReasoning", nullable(model.supportsReasoning)).put("supportsImages", "image" in modalities)
                .put("supportsAudio", "audio" in modalities).put("supportsPDF", "pdf" in modalities)
                .put("supportsVideo", "video" in modalities))
        }
        return JSONObject().put("defaultGroupId", nullable(config.defaultPrimaryGroupId))
            .put("groupCount", groups.length()).put("entryCount", entries.length()).put("groups", groups).put("entries", entries)
    }
}
