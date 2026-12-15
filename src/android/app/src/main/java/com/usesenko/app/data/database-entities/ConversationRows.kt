package com.usesenko.app.data.db

import androidx.room.ColumnInfo
import androidx.room.Entity
import androidx.room.ForeignKey
import androidx.room.Index
import androidx.room.PrimaryKey

@Entity(tableName = "sessions", indices = [Index(value = ["folder_id"], name = "index_sessions_folder_id")])
data class ChatSessionEntity(
    @PrimaryKey val id: String,
    val title: String? = null,
    @ColumnInfo(name = "model_id") val modelId: String,
    @ColumnInfo(name = "created_at") val createdAt: Long,
    @ColumnInfo(name = "updated_at") val updatedAt: Long,
    val category: String? = null,
    @ColumnInfo(name = "last_message") val lastMessage: String? = null,
    @ColumnInfo(name = "model_binding") val modelBinding: String? = null,
    @ColumnInfo(name = "source") val source: String? = null,
    @ColumnInfo(name = "memory_enabled") val memoryEnabled: Int = 1,
    @ColumnInfo(name = "pinned_at") val pinnedAt: Long? = null,
    @ColumnInfo(name = "edit_count") val editCount: Int = 0,
    @ColumnInfo(name = "thinking_override") val thinkingOverride: String? = null,
    @ColumnInfo(name = "folder_id") val folderId: String? = null,
    @ColumnInfo(name = "document_ref") val documentRef: String? = null,
)

@Entity(tableName = "compact_markers", indices = [Index(value = ["session_id"]), Index(value = ["first_kept_message_id"])], foreignKeys = [ForeignKey(entity = ChatSessionEntity::class, parentColumns = ["id"], childColumns = ["session_id"], onDelete = ForeignKey.CASCADE)])
data class CompactMarkerEntity(
    @PrimaryKey val id: String,
    @ColumnInfo(name = "session_id") val sessionId: String,
    val summary: String,
    @ColumnInfo(name = "first_kept_sort_order") val firstKeptSortOrder: Int,
    @ColumnInfo(name = "compacted_count") val compactedCount: Int,
    @ColumnInfo(name = "created_at") val createdAt: Long,
    @ColumnInfo(name = "ui_boundary_sort_order") val uiBoundarySortOrder: Int? = null,
    @ColumnInfo(name = "boundary_message_id") val boundaryMessageId: String? = null,
    @ColumnInfo(name = "first_kept_message_id") val firstKeptMessageId: String? = null,
    @ColumnInfo(name = "last_compacted_message_id") val lastCompactedMessageId: String? = null,
    val version: Int = 1,
)

@Entity(tableName = "folders")
data class FolderEntity(
    @PrimaryKey val id: String,
    val name: String,
    val icon: String? = null,
    val color: String? = null,
    val origin: String = "manual",
    @ColumnInfo(name = "sort_index") val sortIndex: Int = 0,
    @ColumnInfo(name = "pinned_at") val pinnedAt: Long? = null,
    val description: String? = null,
    @ColumnInfo(name = "created_at") val createdAt: Long,
    @ColumnInfo(name = "updated_at") val updatedAt: Long,
) {
    val isPinned: Boolean get() = pinnedAt != null
    companion object {
        const val ORIGIN_MANUAL = "manual"
        const val ORIGIN_AI = "ai"
        const val DESC_MAX_CHARS = 100
    }
}

@Entity(tableName = "messages", indices = [Index(value = ["session_id", "sort_order"])], foreignKeys = [ForeignKey(entity = ChatSessionEntity::class, parentColumns = ["id"], childColumns = ["session_id"], onDelete = ForeignKey.CASCADE)])
data class MessageEntity(
    @PrimaryKey val id: String,
    @ColumnInfo(name = "session_id") val sessionId: String,
    val role: String,
    @ColumnInfo(name = "parts_json") val partsJson: String,
    @ColumnInfo(name = "created_at") val createdAt: Long,
    @ColumnInfo(name = "token_usage") val tokenUsage: String? = null,
    @ColumnInfo(name = "sort_order") val sortOrder: Int,
    @ColumnInfo(name = "reasoning_content") val reasoningContent: String? = null,
    @ColumnInfo(name = "stream_interrupt_count") val streamInterruptCount: Int = 0,
    @ColumnInfo(name = "updated_at") val updatedAt: Long? = null,
    @ColumnInfo(name = "error_info") val errorInfo: String? = null,
    @ColumnInfo(name = "model_id") val modelId: String? = null,
    @ColumnInfo(name = "model_display_name") val modelDisplayName: String? = null,
    @ColumnInfo(name = "provider_type") val providerType: String? = null,
    @ColumnInfo(name = "provider_instance_id") val providerInstanceId: String? = null,
)

data class UsageRecord(
    val modelId: String?,
    val modelDisplayName: String?,
    val providerType: String?,
    val hasSnapshot: Boolean,
    val tokenUsage: String,
    val createdAt: Long,
    val sessionId: String,
)
