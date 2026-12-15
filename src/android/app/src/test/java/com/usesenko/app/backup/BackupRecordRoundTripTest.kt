package com.usesenko.app.backup

import com.usesenko.app.backup.BackupImporter.Companion.millis
import java.io.File
import java.nio.file.Files
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale
import java.util.TimeZone
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import kotlinx.serialization.json.put
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** Record dates and the line envelope a package's JSONL members use. */
class BackupRecordRoundTripTest {
    private val sampleMillis = 1_755_000_000_000L

    private fun utc(millis: Long): String = SimpleDateFormat("yyyy-MM-dd'T'HH:mm:ss'Z'", Locale.US)
        .apply { timeZone = TimeZone.getTimeZone("UTC") }.format(Date(millis))

    @Test fun datesAreUtcSecondsWhateverTheLocale() {
        val written = BackupExporter.iso8601(sampleMillis)
        assertEquals(utc(sampleMillis), written)
        assertEquals("2025-08-12T12:00:00Z", written)
        assertTrue(written.endsWith("Z"))
        assertEquals(20, written.length)

        val saved = Locale.getDefault()
        try {
            Locale.setDefault(Locale.forLanguageTag("th-TH-u-ca-buddhist-nu-thai"))
            assertEquals(written, BackupExporter.iso8601(sampleMillis))
        } finally {
            Locale.setDefault(saved)
        }
    }

    @Test fun aRecordLineCarriesTypeVersionAndPayload() {
        val dir = Files.createTempDirectory("record-envelope").toFile()
        try {
            val session = buildJsonObject {
                put("id", "s1"); put("title", "t"); put("category", JsonNull); put("modelId", "m")
                put("createdAt", utc(1)); put("updatedAt", utc(2)); put("lastMessage", JsonNull); put("source", JsonNull)
                put("pinnedAt", JsonNull); put("folderId", JsonNull); put("memoryEnabled", true); put("modelBinding", JsonNull)
                put("editCount", 0); put("thinkingOverride", JsonNull)
            }
            BackupJsonlWriter(dir, "sessions").use { it.write("SessionV2", 1, session) }

            val line = File(dir, "sessions.jsonl").readLines().first { it.isNotBlank() }
            val record = BackupFormat.json.parseToJsonElement(line).jsonObject
            assertEquals("SessionV2", record.getValue("t").jsonPrimitive.content)
            assertEquals("1", record.getValue("v").jsonPrimitive.content)
            assertTrue(record.containsKey("d"))
        } finally {
            dir.deleteRecursively()
        }
    }

    @Test fun importerReadsIsoOrNumericTimestamps() {
        val iso = JsonObject(mapOf("updatedAt" to JsonPrimitive(utc(sampleMillis))))
        val digits = JsonObject(mapOf("updatedAt" to JsonPrimitive(sampleMillis.toString())))
        assertEquals(sampleMillis, iso.millis("updatedAt"))
        assertEquals(sampleMillis, digits.millis("updatedAt"))
        assertNull(JsonObject(emptyMap()).millis("updatedAt"))
    }
}
