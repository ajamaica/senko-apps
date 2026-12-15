package com.usesenko.app.data.repository

import android.database.sqlite.SQLiteBlobTooBigException
import android.util.Log
import androidx.sqlite.db.SimpleSQLiteQuery
import com.usesenko.app.crash.CrashFrequencyDetector
import com.usesenko.app.data.db.*
import com.usesenko.app.data.model.ModelAttributionSnapshot
import java.util.UUID
import kotlinx.coroutines.flow.Flow
import org.json.JSONArray
import org.json.JSONObject

class ChatRepository(internal val dao: ChatDao) {
    var onSessionDeleted: ((String) -> Unit)? = null
    fun observeSessions(): Flow<List<ChatSessionEntity>> = dao.observeSessions()
    suspend fun createSession(modelId: String, title: String? = null, memoryEnabled: Boolean = true, documentRef: String? = null): ChatSessionEntity {
        val now = System.currentTimeMillis()
        val row = ChatSessionEntity(UUID.randomUUID().toString(), title, modelId, now, now, memoryEnabled = if (memoryEnabled) 1 else 0, documentRef = documentRef)
        dao.insertSession(row)
        return row
    }
    suspend fun newestSessionForDocument(kind: String, id: String): ChatSessionEntity? =
        dao.newestForDocument(com.usesenko.app.ui.editor.host.DocumentRef.identityPrefix(kind, id))
    suspend fun getSession(id: String): ChatSessionEntity? = dao.getSession(id)
    suspend fun sessionTokenUsages(sessionId: String): List<String> = dao.tokenUsages(sessionId)
    suspend fun interruptedSessionIds(): Set<String> = dao.lastMessageTailPerSession().filter { tail ->
        val wanted = when (tail.role) { "assistant" -> "toolUse"; "user" -> "toolResult"; else -> null }
        wanted != null && try {
            val parts = JSONArray(tail.partsJson)
            (0 until parts.length()).any { parts.optJSONObject(it)?.optString("type") == wanted } ||
                (tail.role == "user" && parts.length() == 1 && parts.optJSONObject(0)?.optString("type") == "text" &&
                    parts.optJSONObject(0)?.optString("value")?.contains("The user stopped the previous response") == true)
        } catch (_: Exception) { false }
    }.mapTo(linkedSetOf()) { it.sessionId }

    suspend fun updateSessionTitle(id: String, title: String) = dao.updateSessionTitle(id, title, System.currentTimeMillis())
    suspend fun updateSessionTitleAndCategory(id: String, title: String, category: String?) = dao.updateSessionTitleAndCategory(id, title, category, System.currentTimeMillis())
    suspend fun updateSessionModel(sessionId: String, modelId: String) = dao.updateSessionModel(sessionId, modelId)
    suspend fun updateSessionBinding(sessionId: String, binding: String, modelId: String) = dao.updateSessionBinding(sessionId, binding, modelId)
    suspend fun deleteSession(id: String) {
        dao.deleteMessages(id)
        dao.deleteSession(id)
        onSessionDeleted?.invoke(id)
    }
    fun observeFolders(): Flow<List<FolderEntity>> = dao.observeFolders()
    suspend fun listFolders(): List<FolderEntity> = dao.listFolders()
    suspend fun getFolder(id: String): FolderEntity? = dao.getFolder(id)
    suspend fun createFolder(name: String, description: String? = null, origin: String = "manual"): FolderEntity {
        val now = System.currentTimeMillis()
        val folder = FolderEntity(UUID.randomUUID().toString(), name.trim(), description = cleanDescription(description), origin = origin, createdAt = now, updatedAt = now)
        dao.insertFolder(folder)
        return folder
    }
    suspend fun renameFolder(id: String, name: String, description: String? = null) = dao.renameFolder(id, name.trim(), description?.trim(), System.currentTimeMillis())
    suspend fun toggleFolderPin(id: String): Boolean {
        val folder = dao.getFolder(id) ?: return false
        val next = if (folder.pinnedAt == null) System.currentTimeMillis() else null
        dao.setFolderPinned(id, next, System.currentTimeMillis())
        return next != null
    }
    suspend fun dissolveFolder(id: String): List<String> {
        val sessions = dao.sessionIdsInFolder(id)
        dao.clearFolderForSessions(id)
        dao.deleteFolder(id)
        return sessions
    }
    suspend fun sessionIdsInFolder(folderId: String): List<String> = dao.sessionIdsInFolder(folderId)
    suspend fun setFolderForSessions(folderId: String?, sessionIds: List<String>) { sessionIds.forEach { dao.setSessionFolder(it, folderId) } }
    suspend fun setFolderIfUnfiled(folderId: String, sessionId: String): Boolean = dao.setSessionFolderIfUnfiled(sessionId, folderId) > 0
    suspend fun findFolderByName(name: String): FolderEntity? = dao.listFolders().firstOrNull { it.name.equals(name.trim(), ignoreCase = true) }
    suspend fun searchSessions(query: String): List<ChatSessionEntity> = dao.searchSessions("%$query%")
    fun observeMessages(sessionId: String): Flow<List<MessageEntity>> = dao.observeMessages(sessionId)

    suspend fun loadMessages(sessionId: String): List<MessageEntity> {
        if (CrashFrequencyDetector.isSafeMode()) {
            Log.w("ChatRepository", "loadMessages: safe-mode active, skipping (sessionId=$sessionId)")
            return emptyList()
        }
        val count = dao.messageCountForSession(sessionId)
        val loaded = mutableListOf<MessageEntity>()
        for (offset in 0 until count step 200) {
            try { loaded += dao.loadMessagesPage(sessionId, offset, 200) }
            catch (error: RuntimeException) {
                if (!isOversizedRow(error)) throw error
                for (position in offset until offset + 200) {
                    try { loaded += dao.loadMessagesPage(sessionId, position, 1) }
                    catch (error: RuntimeException) { if (!isOversizedRow(error)) throw error }
                }
            }
        }
        return loaded
    }
    suspend fun deleteMessagesAfter(sessionId: String, keepCount: Int) = dao.deleteMessagesAfter(sessionId, keepCount)
    suspend fun updateMessageParts(id: String, partsJson: String) = dao.updateMessageParts(id, partsJson)
    suspend fun updateMessageErrorInfo(messageId: String, errorInfo: String?) = dao.updateMessageErrorInfo(messageId, errorInfo)
    suspend fun updateLastAssistantError(sessionId: String, errorInfo: String?) = dao.updateLastAssistantError(sessionId, errorInfo)
    suspend fun appendMessage(sessionId: String, role: String, partsJson: String, tokenUsage: String? = null, reasoningContent: String? = null, modelSnapshot: ModelAttributionSnapshot? = null): MessageEntity {
        val order = dao.nextSortOrder(sessionId)
        val row = MessageEntity(
            id = UUID.randomUUID().toString(), sessionId = sessionId, role = role,
            partsJson = if (partsJson.length > MAX_MESSAGE_PARTS_JSON_LENGTH) buildTruncatedPartsJson(partsJson) else partsJson,
            createdAt = System.currentTimeMillis(), tokenUsage = tokenUsage, sortOrder = order,
            reasoningContent = reasoningContent, modelId = modelSnapshot?.modelId,
            modelDisplayName = modelSnapshot?.displayName, providerType = modelSnapshot?.providerTypeRaw,
            providerInstanceId = modelSnapshot?.providerInstanceId,
        )
        dao.insertMessage(row)
        // A row without a preview (a tool result) keeps the previous preview but still counts as activity.
        val preview = extractTextPreview(partsJson)
        if (preview == null) dao.touchSession(sessionId, row.createdAt)
        else dao.updateLastMessage(sessionId, preview, row.createdAt)
        return row
    }
    /** Refreshes the list preview without adding a row. Leaves the session untouched when there is nothing to show. */
    suspend fun updateSessionPreview(sessionId: String, partsJson: String) {
        val preview = extractTextPreview(partsJson) ?: return
        dao.updateLastMessage(sessionId, preview, System.currentTimeMillis())
    }

    suspend fun querySessionsMeta(sessionIds: List<String>?, keywords: List<String>?, limit: Int, startMs: Long?, endMs: Long?): List<SessionMeta> {
        val conditions = mutableListOf<String>()
        val args = mutableListOf<Any?>()
        idsFilter(conditions, args, "s.id", sessionIds)
        keywords.orEmpty().forEach { word ->
            conditions += "(s.title LIKE ? OR EXISTS (SELECT 1 FROM messages m WHERE m.session_id=s.id AND m.parts_json LIKE ?))"
            args += "%$word%"; args += "%$word%"
        }
        timeFilter(conditions, args, "s.updated_at", startMs, endMs)
        args += limit
        val sql = "SELECT s.id,s.title,(SELECT parts_json FROM messages m WHERE m.session_id=s.id AND m.role='user' ORDER BY m.sort_order ASC LIMIT 1) AS first_user_msg,s.source,s.created_at,s.updated_at,(SELECT COUNT(*) FROM messages m WHERE m.session_id=s.id) AS msg_count FROM sessions s" + where(conditions) + " ORDER BY s.updated_at DESC LIMIT ?"
        return dao.runSessionsMetaQuery(SimpleSQLiteQuery(sql, args.toTypedArray())).map { row ->
            SessionMeta(row.id, row.title, row.firstUserMsg?.let(::messageText)?.takeIf { it.isNotBlank() }?.take(60), row.source, row.createdAt, row.updatedAt, row.msgCount)
        }
    }

    suspend fun searchMessages(sessionIds: List<String>?, keywords: List<String>, limit: Int, startMs: Long?, endMs: Long?): List<MessageSearchMatch> {
        if (keywords.isEmpty()) return emptyList()
        val conditions = mutableListOf<String>()
        val args = mutableListOf<Any?>()
        keywords.forEach { conditions += "parts_json LIKE ?"; args += "%$it%" }
        idsFilter(conditions, args, "session_id", sessionIds)
        timeFilter(conditions, args, "created_at", startMs, endMs)
        args += limit * 3
        val sql = "SELECT session_id,id,role,created_at,parts_json FROM messages" + where(conditions) + " ORDER BY created_at DESC LIMIT ?"
        val matches = mutableListOf<MessageSearchMatch>()
        for (row in dao.runMessageSearchQuery(SimpleSQLiteQuery(sql, args.toTypedArray()))) {
            val text = messageText(row.partsJson)
            if (text.isBlank()) continue
            val index = keywords.map { text.indexOf(it, ignoreCase = true) }.filter { it >= 0 }.minOrNull() ?: 0
            val start = (index - SNIPPET_MAX / 2).coerceAtLeast(0)
            val end = (start + SNIPPET_MAX).coerceAtMost(text.length)
            val snippet = (if (start > 0) "…" else "") + text.substring(start, end) + (if (end < text.length) "…" else "")
            matches += MessageSearchMatch(row.sessionId, row.id, row.role, row.createdAt, snippet)
            if (matches.size >= limit) break
        }
        return matches
    }

    suspend fun loadMessagePage(sessionId: String, offset: Int, limit: Int, maxChars: Int = MESSAGE_TEXT_MAX, startMs: Long? = null, endMs: Long? = null): List<MessagePageItem> {
        val rows = if (startMs == null && endMs == null) dao.loadMessagesPage(sessionId, offset, limit)
            else dao.loadMessagesPageInRange(sessionId, offset, limit, startMs, endMs)
        return rows.mapNotNull { row ->
            val text = messageText(row.partsJson)
            if (text.isBlank()) null else MessagePageItem(row.id, row.role, row.createdAt, text.take(maxChars), text.length > maxChars)
        }
    }
    suspend fun messageCount(sessionId: String): Int = dao.messageCountForSession(sessionId)
    suspend fun messageCountInRange(sessionId: String, startMs: Long?, endMs: Long?): Int = if (startMs == null && endMs == null) dao.messageCountForSession(sessionId) else dao.messageCountForSessionInRange(sessionId, startMs, endMs)
    suspend fun loadMessagePageRaw(sessionId: String, offset: Int, limit: Int): List<MessageEntity> = dao.loadMessagesPage(sessionId, offset, limit)

    companion object {
        internal const val SNIPPET_MAX = 600
        internal const val MESSAGE_TEXT_MAX = 600
        internal const val MESSAGE_TEXT_MAX_FULL = 50_000
        internal const val MAX_MESSAGE_PARTS_JSON_LENGTH = 500_000
        private fun isOversizedRow(error: RuntimeException): Boolean = error is SQLiteBlobTooBigException ||
            (error is IllegalStateException && error.message?.contains("CursorWindow") == true)
        private val reminders = Regex("<system-reminder>.*?</system-reminder>", RegexOption.DOT_MATCHES_ALL)
        internal fun stripSystemReminders(raw: String): String = reminders.replace(raw, "").trim()
        internal fun buildTruncatedPartsJson(original: String): String = JSONArray().put(JSONObject().put("type", "text").put("value", original.take(MAX_MESSAGE_PARTS_JSON_LENGTH) + "\n\n[Content truncated at 500 KB — original length ${original.length} chars]")).toString()
        internal fun extractTextPreview(partsJson: String): String? {
            return try {
                val parts = JSONArray(partsJson)
                val objects = mutableListOf<JSONObject>()
                for (index in 0 until parts.length()) {
                    val part = parts.getJSONObject(index)
                    objects += part
                    if (part.optString("type") == "text") {
                        val value = part.optString("value", "")
                        // Text that is nothing but marks gives no preview, so the row keeps the one it had.
                        if (value.isNotBlank()) cleanPreview(value).take(100).ifEmpty { null }?.let { return it }
                    }
                }
                if (objects.any { it.optString("type") == "mediaRef" }) "[Image]"
                else objects.lastOrNull { it.optString("type") == "toolUse" }?.let { toolPreview(it.optJSONObject("value")) }
            } catch (_: Exception) { cleanPreview(partsJson).take(100).ifEmpty { null } }
        }

        /** A link's address, which may hold one level of brackets of its own: `(https://example.com/cat(1).png)`. */
        private const val ADDRESS = "\\((?:[^()]|\\([^()]*\\))*\\)"
        private fun cleanPreview(raw: String): String = stripSystemReminders(raw)
            .replace(Regex("!\\[\\s*\\]$ADDRESS"), "[Image]")
            .replace(Regex("!?\\[([^]]*)\\]$ADDRESS"), "$1")
            .replace(Regex("(?m)^\\s*(?:#{1,6}\\s+|>+\\s*)"), "")
            .replace(Regex("(?m)^\\s*(?:[-*+]|\\d+\\.)\\s+"), "")
            .replace(Regex("[*_`~]"), "")
            .replace(Regex("\\s+"), " ").trim()
        private fun toolInput(value: JSONObject?): JSONObject? = when (val input = value?.opt("input")) {
            is JSONObject -> input
            is String -> try { JSONObject(input) } catch (_: Exception) { null }
            else -> null
        }
        private fun toolPreview(value: JSONObject?): String {
            val name = value?.optString("name", "tool")?.ifBlank { "tool" } ?: "tool"
            val input = toolInput(value)
            val title = input?.optString("tool_title")?.trim()?.takeIf { it.isNotEmpty() }
            val description = value?.optString("description")?.trim()?.takeIf { it.isNotEmpty() }
            val argument = when (name) {
                "shell_execute" -> input?.optString("command")?.trim()?.takeIf { it.isNotEmpty() }?.let { "$ $it" }
                "file_read", "file_write", "file_edit" -> input?.optString("path")?.trim()?.takeIf { it.isNotEmpty() }?.let {
                    val action = when (name) { "file_read" -> "Reading"; "file_write" -> "Writing"; else -> "Editing" }
                    "$action $it"
                }
                "browser_use" -> {
                    val action = input?.optString("action")?.trim()?.takeIf { it.isNotEmpty() } ?: "browse"
                    input?.optString("url")?.trim()?.takeIf { it.isNotEmpty() }?.let { "$action $it" } ?: "browser_use $action"
                }
                "memory_write" -> input?.optString("content")?.trim()?.takeIf { it.isNotEmpty() }?.let { "memory_write: $it" }
                "memory_get" -> {
                    val keywords = input?.optJSONArray("keywords")
                    val joined = if (keywords != null) (0 until keywords.length()).joinToString(", ") { keywords.optString(it) }
                        else input?.optString("keywords").orEmpty()
                    joined.trim().takeIf { it.isNotEmpty() }?.let { "memory_get: $it" }
                }
                else -> null
            }
            return (title ?: description ?: argument)?.let(::cleanPreview)?.takeIf { it.isNotEmpty() }?.take(100) ?: "🔧 $name"
        }
        private fun messageText(partsJson: String): String = try {
            val parts = JSONArray(partsJson)
            val objects = (0 until parts.length()).mapNotNull { parts.optJSONObject(it) }
            val text = objects.filter { it.optString("type") == "text" }
                .map { it.optString("value", "") }.filter { it.isNotBlank() }
            when {
                text.isNotEmpty() -> text.joinToString("\n", transform = ::stripSystemReminders)
                objects.any { it.optString("type") == "mediaRef" } -> "[Image]"
                objects.any { it.optString("type") == "toolUse" } -> objects.filter { it.optString("type") == "toolUse" }.joinToString(", ") {
                    val value = it.optJSONObject("value")
                    toolInput(value)?.optString("tool_title")?.takeIf { it.isNotBlank() }
                        ?: value?.optString("name", "tool") ?: "tool"
                }
                objects.any { it.optString("type") == "toolResult" } -> objects.filter { it.optString("type") == "toolResult" }.joinToString("\n") {
                    "[Tool result: ${it.optJSONObject("value")?.optString("output", "")?.take(200) ?: ""}]"
                }
                else -> ""
            }
        } catch (_: Exception) { stripSystemReminders(partsJson) }
        private fun cleanDescription(description: String?): String? = description?.trim()?.ifEmpty { null }
        private fun idsFilter(conditions: MutableList<String>, args: MutableList<Any?>, column: String, ids: List<String>?) {
            if (!ids.isNullOrEmpty()) { conditions += "$column IN (${ids.joinToString(",") { "?" }})"; args.addAll(ids) }
        }
        private fun timeFilter(conditions: MutableList<String>, args: MutableList<Any?>, column: String, start: Long?, end: Long?) {
            if (start != null) { conditions += "$column>=?"; args += start }
            if (end != null) { conditions += "$column<=?"; args += end }
        }
        private fun where(conditions: List<String>): String = if (conditions.isEmpty()) "" else " WHERE " + conditions.joinToString(" AND ")
    }
}

data class SessionMeta(val id: String, val title: String?, val preview: String?, val source: String?, val startedAt: Long, val lastActive: Long, val messageCount: Int)
data class MessageSearchMatch(val sessionId: String, val messageId: String, val role: String, val createdAt: Long, val snippet: String)
data class MessagePageItem(val messageId: String, val role: String, val createdAt: Long, val text: String, val truncated: Boolean = false)
