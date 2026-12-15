package com.usesenko.app.config

import com.usesenko.app.data.repository.ChatRepository
import com.usesenko.app.data.repository.ProviderRepository
import com.usesenko.app.ui.chat.ChatViewModelStore
import kotlinx.coroutines.runBlocking
import org.json.JSONObject
import java.util.Locale

internal fun registerSessionBuiltins(r: ConfigRegistry, repo: ProviderRepository, chat: ChatRepository) {
    fun active(): String = ChatViewModelStore.activeSessionId ?: invalidBuiltin("No active session — open a chat first")
    r.bindBuiltin("session.primaryModel", {
        val session = ChatViewModelStore.activeSessionId?.let { runBlocking { chat.dao.getSession(it) } }
        val binding = runCatching { JSONObject(session?.modelBinding.orEmpty()) }.getOrNull()
        val value = when (binding?.optString("type")) {
            "entry" -> binding.optString("entryId").takeIf { it.isNotEmpty() }?.let { "entry:$it" }.orEmpty()
            "group" -> binding.optString("groupId").takeIf { it.isNotEmpty() }?.let { "group:$it" }.orEmpty()
            else -> ""
        }
        ConfigValue.Str(value)
    }, { value ->
        val sessionId = active()
        val input = value.stringValue()
        val binding: String
        val modelId: String
        when {
            input.isEmpty() -> { binding = ""; modelId = "" }
            input.startsWith("entry:") -> {
                val id = input.removePrefix("entry:")
                if (id.isEmpty()) invalidBuiltin("entry uuid is empty")
                val entry = repo.config.value.modelEntries.firstOrNull { it.id == id } ?: invalidBuiltin("Unknown model entry uuid: $id")
                binding = "{\"type\":\"entry\",\"entryId\":${JSONObject.quote(id)}}"
                modelId = entry.model.id
            }
            input.startsWith("group:") -> {
                val id = input.removePrefix("group:")
                if (id.isEmpty()) invalidBuiltin("group id is empty")
                val group = repo.group(id) ?: invalidBuiltin("Unknown group id: $id")
                val member = group.memberEntryIds.firstOrNull() ?: invalidBuiltin("Group $id has no member entries")
                val entry = repo.config.value.modelEntries.firstOrNull { it.id == member }
                    ?: invalidBuiltin("Group $id references missing entry $member")
                binding = "{\"type\":\"group\",\"groupId\":${JSONObject.quote(id)}}"
                modelId = entry.model.id
            }
            else -> invalidBuiltin("Expected `entry:<uuid>` or `group:<id>`, got '$input'")
        }
        runBlocking { chat.dao.updateSessionBinding(sessionId, binding, modelId, System.currentTimeMillis()) }
    })
    r.bindBuiltin("session.thinkingLevel", {
        val id = ChatViewModelStore.activeSessionId
        if (id == null) ConfigValue.Null else {
            val stored = runBlocking { chat.dao.getSession(id) }?.thinkingOverride
            ConfigValue.Str(com.usesenko.app.data.model.ThinkingLevel.entries.firstOrNull { it.name == stored }?.name?.lowercase(Locale.ROOT) ?: "off")
        }
    }, { value -> runBlocking { chat.dao.updateThinkingOverride(active(), value.stringValue().uppercase(Locale.ROOT), System.currentTimeMillis()) } })
}
