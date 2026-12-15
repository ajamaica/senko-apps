package com.usesenko.app.data.db

import java.io.File
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertTrue
import org.junit.Assume.assumeTrue
import org.junit.Test

/**
 * The startup guard's database version must equal the one Room builds. That number lives only in an
 * annotation, so the exported schema files are the source of truth. The folder is read relative to the
 * app module, which is Gradle's working directory for unit tests.
 */
class DatabaseVersionGuardTest {
    private val schemaFolder = File("schemas/com.usesenko.app.data.db.AppDatabase")

    private fun exportedVersions(): List<Int> =
        schemaFolder.listFiles { file -> file.extension == "json" }.orEmpty()
            .mapNotNull { it.nameWithoutExtension.toIntOrNull() }.sorted()

    @Test fun schemasAreExported() {
        assertFalse("no exported schema in ${schemaFolder.absolutePath}", exportedVersions().isEmpty())
    }

    @Test fun theGuardMatchesTheNewestExportedSchema() {
        val versions = exportedVersions()
        assumeTrue(versions.isNotEmpty())
        assertEquals(versions.last(), DatabaseVersionGuard.CODE_DB_VERSION)
    }

    @Test fun messageAttributionColumnsAreNullable() {
        val versions = exportedVersions()
        assumeTrue(versions.isNotEmpty())
        val schema = JSONObject(File(schemaFolder, "${versions.last()}.json").readText())
        val entities = schema.getJSONObject("database").getJSONArray("entities")
        val messages = (0 until entities.length()).map { entities.getJSONObject(it) }.firstOrNull { it.optString("tableName") == "messages" }
        assertNotNull("messages entity", messages)

        val fields = messages!!.getJSONArray("fields")
        val byColumn = (0 until fields.length()).map { fields.getJSONObject(it) }.associateBy { it.getString("columnName") }
        for (column in listOf("model_id", "model_display_name", "provider_type", "provider_instance_id")) {
            val field = byColumn[column]
            assertNotNull(column, field)
            assertTrue("$column must be nullable", !field!!.getBoolean("notNull"))
        }
    }
}
