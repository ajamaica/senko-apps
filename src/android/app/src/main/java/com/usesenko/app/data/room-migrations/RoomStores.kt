package com.usesenko.app.data.db

import android.content.Context
import androidx.room.Database
import androidx.room.Room
import androidx.room.RoomDatabase
import androidx.room.migration.Migration
import androidx.sqlite.db.SupportSQLiteDatabase

private fun migration(from: Int, to: Int, vararg commands: String): Migration = object : Migration(from, to) {
    override fun migrate(db: SupportSQLiteDatabase) { commands.forEach(db::execSQL) }
}
private fun columns(table: String, vararg declarations: String): Array<String> =
    declarations.map { "ALTER TABLE $table ADD COLUMN $it" }.toTypedArray()
private const val SHORTCUT_COLUMNS = "id,html_path,path_scope,scope_context,title,icon_ref,icon_cache_path,created_at,source_session_id"
private fun shortcutTable(name: String): String = """
    CREATE TABLE IF NOT EXISTS $name (
        id TEXT NOT NULL PRIMARY KEY, html_path TEXT NOT NULL, path_scope TEXT NOT NULL,
        scope_context TEXT, title TEXT NOT NULL, icon_ref TEXT NOT NULL,
        icon_cache_path TEXT, created_at INTEGER NOT NULL, source_session_id TEXT
    )
""".trimIndent()

@Database(
    entities = [ChatSessionEntity::class, MessageEntity::class, CompactMarkerEntity::class, WebAppShortcutEntity::class, FolderEntity::class],
    version = 13,
    exportSchema = true,
)
abstract class AppDatabase : RoomDatabase() {
    abstract fun chatDao(): ChatDao
    abstract fun webAppShortcutDao(): WebAppShortcutDao

    companion object {
        val MIGRATION_1_2 = migration(1, 2, *columns("sessions", "last_message TEXT", "model_binding TEXT"))
        val MIGRATION_2_3 = migration(2, 3, *columns("messages", "reasoning_content TEXT"))
        val MIGRATION_3_4 = migration(3, 4,
            *columns("sessions", "source TEXT", "memory_enabled INTEGER NOT NULL DEFAULT 1", "pinned_at INTEGER", "edit_count INTEGER NOT NULL DEFAULT 0"),
            *columns("messages", "stream_interrupt_count INTEGER NOT NULL DEFAULT 0", "updated_at INTEGER"),
            """CREATE TABLE IF NOT EXISTS compact_markers (
                id TEXT NOT NULL PRIMARY KEY, session_id TEXT NOT NULL, summary TEXT NOT NULL,
                first_kept_sort_order INTEGER NOT NULL, compacted_count INTEGER NOT NULL,
                created_at INTEGER NOT NULL, ui_boundary_sort_order INTEGER, boundary_message_id TEXT,
                FOREIGN KEY (session_id) REFERENCES sessions(id) ON DELETE CASCADE
            )""".trimIndent(),
            "CREATE INDEX IF NOT EXISTS index_compact_markers_session_id ON compact_markers(session_id)",
        )
        val MIGRATION_4_5 = migration(4, 5,
            *columns("compact_markers", "first_kept_message_id TEXT", "last_compacted_message_id TEXT"),
            "CREATE INDEX IF NOT EXISTS index_compact_markers_first_kept_message_id ON compact_markers(first_kept_message_id)",
        )
        val MIGRATION_5_6 = migration(5, 6, *columns("sessions", "thinking_override TEXT"))
        val MIGRATION_6_7 = migration(6, 7, shortcutTable("pwa_shortcuts"))
        val MIGRATION_7_8 = migration(7, 8, *columns("compact_markers", "version INTEGER NOT NULL DEFAULT 1"))
        val MIGRATION_8_9 = migration(8, 9,
            shortcutTable("webapp_shortcuts"),
            "INSERT INTO webapp_shortcuts ($SHORTCUT_COLUMNS) SELECT $SHORTCUT_COLUMNS FROM pwa_shortcuts",
            "DROP TABLE IF EXISTS pwa_shortcuts",
        )
        val MIGRATION_9_10 = migration(9, 10, *columns("messages", "error_info TEXT"))
        val MIGRATION_10_11 = migration(10, 11,
            """CREATE TABLE IF NOT EXISTS folders (
                id TEXT NOT NULL PRIMARY KEY, name TEXT NOT NULL, icon TEXT, color TEXT,
                origin TEXT NOT NULL DEFAULT 'manual', sort_index INTEGER NOT NULL DEFAULT 0,
                pinned_at INTEGER, description TEXT, created_at INTEGER NOT NULL, updated_at INTEGER NOT NULL
            )""".trimIndent(),
            *columns("sessions", "folder_id TEXT"),
            "CREATE INDEX IF NOT EXISTS index_sessions_folder_id ON sessions(folder_id)",
        )
        val MIGRATION_11_12 = migration(11, 12,
            *columns("messages", "model_id TEXT", "model_display_name TEXT", "provider_type TEXT", "provider_instance_id TEXT"),
        )
        // Retain the existing registered no-op; the startup guard does not advertise a supported downgrade.
        val MIGRATION_12_11 = migration(12, 11)
        val MIGRATION_12_13 = migration(12, 13, *columns("sessions", "document_ref TEXT"))
        // Same no-op downgrade policy as MIGRATION_12_11: the column stays, older builds ignore it.
        val MIGRATION_13_12 = migration(13, 12)
        @Volatile private var cached: AppDatabase? = null
        fun getInstance(context: Context): AppDatabase = cached ?: synchronized(this) {
            cached ?: Room.databaseBuilder(context.applicationContext, AppDatabase::class.java, "senko.db")
                .addMigrations(MIGRATION_1_2, MIGRATION_2_3, MIGRATION_3_4, MIGRATION_4_5,
                    MIGRATION_5_6, MIGRATION_6_7, MIGRATION_7_8, MIGRATION_8_9, MIGRATION_9_10,
                    MIGRATION_10_11, MIGRATION_11_12, MIGRATION_12_11, MIGRATION_12_13, MIGRATION_13_12)
                .build().also { cached = it }
        }
    }
}

@Database(
    entities = [ProviderInstanceEntity::class, ProviderModelEntryEntity::class, ProviderModelGroupEntity::class, ProviderAgentLoopIdEntity::class, ProviderConfigMetaEntity::class, ProviderThinkingRuleEntity::class],
    version = 4,
    exportSchema = false,
)
abstract class ProviderDatabase : RoomDatabase() {
    abstract fun providerConfigDao(): ProviderConfigDao

    companion object {
        val MIGRATION_1_2 = migration(1, 2, *columns("provider_instances", "azure_mode INTEGER NOT NULL DEFAULT 0"))
        val MIGRATION_2_3 = migration(2, 3, *columns("provider_instances", "image_endpoint_mode TEXT", "image_endpoint_resolved TEXT"))
        val MIGRATION_3_4 = migration(3, 4,
            """CREATE TABLE IF NOT EXISTS provider_thinking_rules (
                id TEXT NOT NULL PRIMARY KEY, provider_instance_id TEXT NOT NULL, label TEXT NOT NULL,
                scope_kind TEXT NOT NULL, scope_pattern TEXT, wire_format_json TEXT, reasoning_echo_json TEXT,
                sort_order INTEGER NOT NULL DEFAULT 0
            )""".trimIndent(),
            "CREATE INDEX IF NOT EXISTS index_provider_thinking_rules_provider_instance_id ON provider_thinking_rules(provider_instance_id)",
        )
        @Volatile private var cached: ProviderDatabase? = null
        fun getInstance(context: Context): ProviderDatabase = cached ?: synchronized(this) {
            cached ?: Room.databaseBuilder(context.applicationContext, ProviderDatabase::class.java, "provider.db")
                .addMigrations(MIGRATION_1_2, MIGRATION_2_3, MIGRATION_3_4)
                .build().also { cached = it }
        }
    }
}
