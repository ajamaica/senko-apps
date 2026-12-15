package com.usesenko.app.data.db

import android.content.ContentValues
import android.database.sqlite.SQLiteDatabase
import androidx.room.migration.Migration
import androidx.sqlite.db.SupportSQLiteDatabase
import androidx.sqlite.db.SupportSQLiteOpenHelper
import androidx.sqlite.db.framework.FrameworkSQLiteOpenHelperFactory
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import java.io.File
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith

/**
 * Messages gained four nullable attribution columns in version 12. Room's migration helper needs an
 * exported schema for the starting version and there is none for 11, so the test builds a version-11
 * `messages` table itself and runs the app's migration objects on it directly.
 */
@RunWith(AndroidJUnit4::class)
class MessageAttributionMigrationTest {
    private val attributionColumns = listOf("model_id", "model_display_name", "provider_type", "provider_instance_id")

    private lateinit var file: File
    private lateinit var raw: SQLiteDatabase
    private lateinit var helper: SupportSQLiteOpenHelper
    private lateinit var support: SupportSQLiteDatabase

    @Before fun openVersion11() {
        val context = InstrumentationRegistry.getInstrumentation().targetContext
        file = File(context.cacheDir, "message-attribution-migration.db")
        SQLiteDatabase.deleteDatabase(file)

        SQLiteDatabase.openOrCreateDatabase(file, null).use { db ->
            db.execSQL(
                "CREATE TABLE messages (" + VERSION_11_COLUMNS.joinToString { (name, type) -> "$name $type" } + ")",
            )
            db.version = 11
        }

        helper = FrameworkSQLiteOpenHelperFactory().create(
            SupportSQLiteOpenHelper.Configuration.builder(context)
                .name(file.absolutePath)
                .callback(object : SupportSQLiteOpenHelper.Callback(11) {
                    override fun onCreate(db: SupportSQLiteDatabase) = Unit
                    override fun onUpgrade(db: SupportSQLiteDatabase, oldVersion: Int, newVersion: Int) = Unit
                })
                .build(),
        )
        support = helper.writableDatabase
        raw = SQLiteDatabase.openDatabase(file.absolutePath, null, SQLiteDatabase.OPEN_READWRITE)
    }

    @After fun closeAndDelete() {
        raw.close()
        helper.close()
        SQLiteDatabase.deleteDatabase(file)
    }

    private fun run(vararg migrations: Migration) = migrations.forEach { it.migrate(support) }

    private fun columns(): Set<String> = raw.rawQuery("PRAGMA table_info(messages)", null).use { cursor ->
        val name = cursor.getColumnIndexOrThrow("name")
        buildSet { while (cursor.moveToNext()) add(cursor.getString(name)) }
    }

    private fun insertV11(id: String, session: String, role: String, createdAt: Long, tokenUsage: String? = null) {
        raw.insertOrThrow("messages", null, ContentValues().apply {
            put("id", id); put("session_id", session); put("role", role); put("parts_json", "[]")
            put("created_at", createdAt); put("sort_order", 0)
            if (tokenUsage != null) put("token_usage", tokenUsage)
        })
    }

    /** Reads one column of one row; null when the value is SQL NULL. */
    private fun value(id: String, column: String): String? =
        raw.rawQuery("SELECT $column FROM messages WHERE id = ?", arrayOf(id)).use { cursor ->
            assertTrue("row $id exists", cursor.moveToFirst())
            if (cursor.isNull(0)) null else cursor.getString(0)
        }

    @Test fun upgradeKeepsRowsAndLeavesAttributionNull() {
        insertV11("m1", "s1", "assistant", 100, tokenUsage = """{"inputTokens":7}""")
        run(AppDatabase.MIGRATION_11_12)

        assertEquals("""{"inputTokens":7}""", value("m1", "token_usage"))
        raw.rawQuery("SELECT model_id FROM messages WHERE id = 'm1'", null).use { cursor ->
            assertTrue(cursor.moveToFirst())
            assertTrue("pre-attribution rows hold SQL NULL", cursor.isNull(0))
        }
    }

    @Test fun upgradeAddsWritableAttributionColumns() {
        run(AppDatabase.MIGRATION_11_12)
        assertTrue(columns().containsAll(attributionColumns))

        val attribution = mapOf(
            "model_id" to "grok-4.5", "model_display_name" to "Grok 4.5", "provider_type" to "xAI", "provider_instance_id" to "inst-1",
        )
        raw.insertOrThrow("messages", null, ContentValues().apply {
            put("id", "m1"); put("session_id", "s1"); put("role", "assistant"); put("parts_json", "[]")
            put("created_at", 1L); put("sort_order", 0)
            attribution.forEach { (column, text) -> put(column, text) }
        })
        assertEquals(attribution, attributionColumns.associateWith { value("m1", it) })
    }

    @Test fun downgradeKeepsTheRowAndItsAttribution() {
        insertV11("m1", "s1", "assistant", 100, tokenUsage = """{"inputTokens":7}""")
        run(AppDatabase.MIGRATION_11_12)
        raw.execSQL("UPDATE messages SET model_id = 'grok-4.5' WHERE id = 'm1'")
        run(AppDatabase.MIGRATION_12_11)

        raw.rawQuery("SELECT COUNT(*) FROM messages", null).use { cursor ->
            cursor.moveToFirst()
            assertEquals(1, cursor.getInt(0))
        }
        assertEquals("grok-4.5", value("m1", "model_id"))
    }

    @Test fun anOldStyleInsertWorksAfterARoundTrip() {
        run(AppDatabase.MIGRATION_11_12, AppDatabase.MIGRATION_12_11)
        insertV11("m2", "s2", "user", 1)

        assertEquals(null, value("m2", "model_id"))
        assertTrue(columns().contains("model_id"))
    }

    @Test fun selectStarReadsByNameDespiteTheExtraColumns() {
        run(AppDatabase.MIGRATION_11_12, AppDatabase.MIGRATION_12_11)
        insertV11("m3", "s3", "user", 5)

        raw.rawQuery("SELECT * FROM messages WHERE id = ?", arrayOf("m3")).use { cursor ->
            assertTrue(cursor.moveToFirst())
            assertEquals("m3", cursor.getString(cursor.getColumnIndexOrThrow("id")))
            assertEquals(5L, cursor.getLong(cursor.getColumnIndexOrThrow("created_at")))
            assertTrue(cursor.isNull(cursor.getColumnIndexOrThrow("model_id")))
        }
    }
}

/** The `messages` table as version 11 stored it: column name to its declared type, in stored order. */
private val VERSION_11_COLUMNS = listOf(
    "id" to "TEXT NOT NULL PRIMARY KEY",
    "session_id" to "TEXT NOT NULL",
    "role" to "TEXT NOT NULL",
    "parts_json" to "TEXT NOT NULL",
    "created_at" to "INTEGER NOT NULL",
    "token_usage" to "TEXT",
    "sort_order" to "INTEGER NOT NULL",
    "reasoning_content" to "TEXT",
    "stream_interrupt_count" to "INTEGER NOT NULL DEFAULT 0",
    "updated_at" to "INTEGER",
    "error_info" to "TEXT",
)
