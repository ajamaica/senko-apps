package com.usesenko.app.data.db

import androidx.room.*
import androidx.sqlite.db.SupportSQLiteQuery
import kotlinx.coroutines.flow.Flow

@Dao
interface ChatDao {

    @Query("SELECT * FROM sessions ORDER BY updated_at DESC")
    fun observeSessions(): Flow<List<ChatSessionEntity>>

    @Query("SELECT id,title FROM sessions WHERE title IS NOT NULL AND TRIM(title) <> '' ORDER BY updated_at DESC LIMIT :limit")
    fun observeRecentTitles(limit: Int): Flow<List<SessionTitle>>

    @Query("SELECT * FROM sessions ORDER BY updated_at DESC")
    suspend fun listSessions(): List<ChatSessionEntity>

    @Query("SELECT * FROM sessions WHERE id=:id")
    suspend fun getSession(id: String): ChatSessionEntity?

    @Insert(onConflict = OnConflictStrategy.REPLACE)
    suspend fun insertSession(session: ChatSessionEntity): Unit

    /** Updates metadata without REPLACE deleting messages and compact markers through foreign keys. */
    @Update
    suspend fun updateSession(session: ChatSessionEntity): Unit

    @Query("UPDATE sessions SET title=:title,updated_at=:updatedAt WHERE id=:id")
    suspend fun updateSessionTitle(id: String, title: String, updatedAt: Long): Unit

    @Query("UPDATE sessions SET title=:title,category=COALESCE(:category,category),updated_at=:updatedAt WHERE id=:id")
    suspend fun updateSessionTitleAndCategory(id: String, title: String, category: String?, updatedAt: Long): Unit

    @Query("UPDATE sessions SET updated_at=:updatedAt WHERE id=:id")
    suspend fun touchSession(id: String, updatedAt: Long): Unit

    @Query("UPDATE sessions SET last_message=:preview,updated_at=:updatedAt WHERE id=:id")
    suspend fun updateLastMessage(id: String, preview: String?, updatedAt: Long): Unit

    @Query("UPDATE sessions SET model_id=:modelId,updated_at=:updatedAt WHERE id=:id")
    suspend fun updateSessionModel(id: String, modelId: String, updatedAt: Long = System.currentTimeMillis()): Unit

    @Query("UPDATE sessions SET model_binding=:binding,model_id=:modelId,updated_at=:updatedAt WHERE id=:id")
    suspend fun updateSessionBinding(id: String, binding: String, modelId: String, updatedAt: Long = System.currentTimeMillis()): Unit

    @Query("DELETE FROM sessions WHERE id=:id")
    suspend fun deleteSession(id: String): Unit

    @Query("SELECT * FROM sessions WHERE title LIKE :pattern OR EXISTS (SELECT 1 FROM messages WHERE messages.session_id=sessions.id AND parts_json LIKE :pattern) ORDER BY updated_at DESC")
    suspend fun searchSessions(pattern: String): List<ChatSessionEntity>

    @Query("SELECT * FROM folders ORDER BY updated_at DESC")
    fun observeFolders(): Flow<List<FolderEntity>>

    @Query("SELECT * FROM folders ORDER BY updated_at DESC")
    suspend fun listFolders(): List<FolderEntity>

    @Query("SELECT * FROM folders WHERE id=:id")
    suspend fun getFolder(id: String): FolderEntity?

    @Insert(onConflict = OnConflictStrategy.REPLACE)
    suspend fun insertFolder(folder: FolderEntity): Unit

    @Query("UPDATE folders SET name=:name,description=COALESCE(:description,description),updated_at=:updatedAt WHERE id=:id")
    suspend fun renameFolder(id: String, name: String, description: String?, updatedAt: Long): Unit

    @Query("UPDATE folders SET pinned_at=:pinnedAt,updated_at=:updatedAt WHERE id=:id")
    suspend fun setFolderPinned(id: String, pinnedAt: Long?, updatedAt: Long): Unit

    @Query("DELETE FROM folders WHERE id=:id")
    suspend fun deleteFolder(id: String): Unit

    @Query("SELECT id FROM sessions WHERE folder_id=:folderId")
    suspend fun sessionIdsInFolder(folderId: String): List<String>

    /** Binds a session to a document. Deliberately leaves updated_at alone so list order doesn't change. */
    @Query("UPDATE sessions SET document_ref=:json WHERE id=:id")
    suspend fun setDocumentRef(id: String, json: String?): Unit

    /**
     * The newest session bound to a document. [prefix] is `DocumentRef.identityPrefix(kind, id)`:
     * stored refs are always `DocumentRef.toJson()`, so a plain prefix compare finds them
     * without JSON1 (not in every Android SQLite) or LIKE wildcards.
     */
    @Query("SELECT * FROM sessions WHERE substr(document_ref, 1, length(:prefix)) = :prefix ORDER BY updated_at DESC LIMIT 1")
    suspend fun newestForDocument(prefix: String): ChatSessionEntity?

    @Query("UPDATE sessions SET folder_id=:folderId WHERE id=:sessionId")
    suspend fun setSessionFolder(sessionId: String, folderId: String?): Unit

    @Query("UPDATE sessions SET folder_id=:folderId WHERE id=:sessionId AND folder_id IS NULL")
    suspend fun setSessionFolderIfUnfiled(sessionId: String, folderId: String): Int

    @Query("UPDATE sessions SET folder_id=NULL WHERE folder_id=:folderId")
    suspend fun clearFolderForSessions(folderId: String): Unit

    @Query("SELECT * FROM messages WHERE session_id=:sessionId ORDER BY sort_order ASC")
    suspend fun loadMessages(sessionId: String): List<MessageEntity>

    @Query("SELECT * FROM messages WHERE session_id=:sessionId ORDER BY sort_order ASC")
    fun observeMessages(sessionId: String): Flow<List<MessageEntity>>

    @Insert(onConflict = OnConflictStrategy.REPLACE)
    suspend fun insertMessage(message: MessageEntity): Unit

    @Query("SELECT * FROM messages WHERE role='user' AND created_at>:since ORDER BY created_at ASC LIMIT :limit")
    suspend fun loadUserMessagesSince(since: Long, limit: Int): List<MessageEntity>

    @Query("SELECT COALESCE(MAX(sort_order), -1) + 1 FROM messages WHERE session_id=:sessionId")
    suspend fun nextSortOrder(sessionId: String): Int

    @Query("DELETE FROM messages WHERE session_id=:sessionId")
    suspend fun deleteMessages(sessionId: String): Unit

    @Query("DELETE FROM messages WHERE session_id=:sessionId AND sort_order>=:keepCount")
    suspend fun deleteMessagesAfter(sessionId: String, keepCount: Int): Unit

    @Query("SELECT token_usage FROM messages WHERE session_id=:sessionId AND token_usage IS NOT NULL ORDER BY sort_order ASC")
    suspend fun tokenUsages(sessionId: String): List<String>

    @Query("SELECT COALESCE(m.model_id,s.model_id) AS modelId,m.model_display_name AS modelDisplayName,m.provider_type AS providerType,(m.model_id IS NOT NULL) AS hasSnapshot,m.token_usage AS tokenUsage,m.created_at AS createdAt,m.session_id AS sessionId FROM messages m LEFT JOIN sessions s ON s.id=m.session_id WHERE m.token_usage IS NOT NULL")
    suspend fun allUsageRecords(): List<UsageRecord>

    @Query("SELECT parts_json FROM messages WHERE session_id=:sessionId ORDER BY sort_order DESC LIMIT 1")
    suspend fun lastMessageParts(sessionId: String): String?

    @Query("SELECT session_id,role,parts_json FROM messages m WHERE sort_order=(SELECT MAX(sort_order) FROM messages WHERE session_id=m.session_id)")
    suspend fun lastMessageTailPerSession(): List<SessionTailRow>

    @Query("UPDATE sessions SET memory_enabled=:enabled,updated_at=:updatedAt WHERE id=:id")
    suspend fun updateMemoryEnabled(id: String, enabled: Int, updatedAt: Long = System.currentTimeMillis()): Unit

    @Query("UPDATE sessions SET thinking_override=:value,updated_at=:updatedAt WHERE id=:id")
    suspend fun updateThinkingOverride(id: String, value: String?, updatedAt: Long = System.currentTimeMillis()): Unit

    @Query("UPDATE sessions SET pinned_at=:pinnedAt,updated_at=:updatedAt WHERE id=:id")
    suspend fun updatePinnedAt(id: String, pinnedAt: Long?, updatedAt: Long = System.currentTimeMillis()): Unit

    @Query("UPDATE sessions SET source=:source WHERE id=:id")
    suspend fun updateSource(id: String, source: String?): Unit

    @Query("UPDATE messages SET parts_json=:partsJson,updated_at=:updatedAt WHERE id=:id")
    suspend fun updateMessageParts(id: String, partsJson: String, updatedAt: Long = System.currentTimeMillis()): Unit

    @Query("UPDATE messages SET error_info=:errorInfo WHERE id=:messageId")
    suspend fun updateMessageErrorInfo(messageId: String, errorInfo: String?): Unit

    @Query("UPDATE messages SET error_info=:errorInfo WHERE id=(SELECT id FROM messages WHERE session_id=:sessionId AND role='assistant' ORDER BY sort_order DESC LIMIT 1)")
    suspend fun updateLastAssistantError(sessionId: String, errorInfo: String?): Unit

    @Insert(onConflict = OnConflictStrategy.ABORT)
    suspend fun insertCompactMarker(marker: CompactMarkerEntity): Unit

    @Update
    suspend fun updateCompactMarker(marker: CompactMarkerEntity): Unit

    @Query("SELECT * FROM compact_markers WHERE session_id=:sessionId ORDER BY created_at DESC LIMIT 1")
    suspend fun latestCompactMarker(sessionId: String): CompactMarkerEntity?

    @Query("SELECT * FROM compact_markers WHERE session_id=:sessionId ORDER BY created_at ASC")
    suspend fun listCompactMarkers(sessionId: String): List<CompactMarkerEntity>

    @Query("DELETE FROM compact_markers WHERE session_id=:sessionId")
    suspend fun deleteCompactMarkers(sessionId: String): Unit

    @Query("DELETE FROM compact_markers WHERE id=:id")
    suspend fun deleteCompactMarker(id: String): Int

    @RawQuery
    suspend fun runSessionsMetaQuery(query: SupportSQLiteQuery): List<SessionMetaRow>

    @RawQuery
    suspend fun runMessageSearchQuery(query: SupportSQLiteQuery): List<MessageSearchRow>

    @Query("SELECT * FROM messages WHERE session_id=:sessionId ORDER BY sort_order ASC,created_at ASC LIMIT :limit OFFSET :offset")
    suspend fun loadMessagesPage(sessionId: String, offset: Int, limit: Int): List<MessageEntity>

    @Query("SELECT * FROM messages WHERE session_id=:sessionId AND (:startMs IS NULL OR created_at>=:startMs) AND (:endMs IS NULL OR created_at<=:endMs) ORDER BY sort_order ASC,created_at ASC LIMIT :limit OFFSET :offset")
    suspend fun loadMessagesPageInRange(sessionId: String, offset: Int, limit: Int, startMs: Long?, endMs: Long?): List<MessageEntity>

    @Query("SELECT COUNT(*) FROM messages WHERE session_id=:sessionId")
    suspend fun messageCountForSession(sessionId: String): Int

    @Query("SELECT COUNT(*) FROM messages WHERE session_id=:sessionId AND (:startMs IS NULL OR created_at>=:startMs) AND (:endMs IS NULL OR created_at<=:endMs)")
    suspend fun messageCountForSessionInRange(sessionId: String, startMs: Long?, endMs: Long?): Int

}
