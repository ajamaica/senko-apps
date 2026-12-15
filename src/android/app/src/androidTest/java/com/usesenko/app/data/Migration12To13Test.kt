package com.usesenko.app.data

import androidx.room.testing.MigrationTestHelper
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import com.usesenko.app.data.db.AppDatabase
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith

/** Version 13 adds `sessions.document_ref`; an existing session keeps its title and timestamps and starts unlinked. */
@RunWith(AndroidJUnit4::class)
class Migration12To13Test {
    private val instrumentation = InstrumentationRegistry.getInstrumentation()

    @get:Rule
    val helper = MigrationTestHelper(instrumentation, AppDatabase::class.java)

    @Test
    fun migration12To13AddsColumn() {
        helper.createDatabase("migration-12-13", 12).apply {
            execSQL(
                "INSERT INTO sessions (id, title, model_id, created_at, updated_at, memory_enabled, edit_count) " +
                    "VALUES ('s1','Old','m',1,2,1,0)"
            )
            close()
        }
        val db = helper.runMigrationsAndValidate("migration-12-13", 13, true, AppDatabase.MIGRATION_12_13)
        db.query("SELECT title, updated_at, document_ref FROM sessions WHERE id='s1'").use { c ->
            assertTrue(c.moveToFirst())
            assertEquals("Old", c.getString(0))
            assertEquals(2L, c.getLong(1))
            assertTrue(c.isNull(2))
        }
    }
}
