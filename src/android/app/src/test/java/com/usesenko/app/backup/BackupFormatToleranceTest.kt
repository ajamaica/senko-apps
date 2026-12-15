package com.usesenko.app.backup

import java.io.File
import java.nio.file.Files
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Test

/** A package written by an older or newer build still reads: unknown fields are ignored, missing ones default. */
class BackupFormatToleranceTest {
    private fun manifest(text: String): BackupManifest = BackupFormat.json.decodeFromString(BackupManifest.serializer(), text)

    @Test fun unknownFieldsAnywhereAreIgnored() {
        val decoded = manifest(
            """
            {"format":"senkobak/1","backup_id":"abc","device_name":"Pixel 6",
             "future_field":{"items":[1,2,3]},
             "categories":{"chats":{"entries":5,"bytes":99,"encrypted":true,"unknown_stat":"ignored"}}}
            """.trimIndent(),
        )
        assertEquals("abc", decoded.backupId)
        assertEquals("Pixel 6", decoded.deviceName)
        assertEquals(5, decoded.categories.getValue("chats").entries)
        assertEquals(99L, decoded.categories.getValue("chats").bytes)
    }

    @Test fun aMinimalManifestTakesEveryDefault() {
        val decoded = manifest("""{"format":"senkobak/1"}""")
        assertEquals(BackupFormat.CURRENT, decoded.format)
        assertEquals("Unknown device", decoded.deviceName)
        assertTrue(decoded.categories.isEmpty())
        assertNull(decoded.encryption)
        assertNull(decoded.snapshotAt)
        assertNull(decoded.limits.maxFileBytes)
        assertEquals(0, decoded.limits.skippedFiles)
    }

    @Test fun aKdfWithoutAlgorithmAndSaltIsRejected() {
        try {
            manifest(
                """{"format":"senkobak/1","encryption":{"scheme":"senkobak-enc/1","kdf":{"iterations":600000},"verifier":"x"}}""",
            )
            fail("a KDF without alg and salt must not decode")
        } catch (_: Exception) {
        }
    }

    @Test fun fieldsTravelInSnakeCaseAndRoundTrip() {
        val created = "2026-08-16T10:00:00Z"
        val snapshot = "2026-08-16T09:59:00Z"
        val original = BackupManifest(
            createdAt = created,
            snapshotAt = snapshot,
            deviceName = "Pixel 6",
            backupId = "id-1",
            limits = BackupManifest.Limits(maxFileBytes = 1024, skippedFiles = 2, skippedBytes = 4096),
            categories = mapOf("providers" to BackupManifest.CategoryStat(entries = 3, bytes = 12, encrypted = true, includesCredentials = true)),
        )
        val encoded = BackupFormat.json.encodeToString(BackupManifest.serializer(), original)

        val top = JSONObject(encoded)
        mapOf("created_at" to created, "snapshot_at" to snapshot, "device_name" to "Pixel 6", "backup_id" to "id-1")
            .forEach { (key, value) -> assertEquals(key, value, top.optString(key)) }
        for (key in listOf("max_file_bytes", "skipped_files", "includes_credentials")) {
            assertTrue("expected $key", encoded.contains("\"$key\""))
        }
        for (key in listOf("createdAt", "deviceName", "backupId")) {
            assertFalse("unexpected $key", encoded.contains("\"$key\""))
        }
        assertEquals(original, manifest(encoded))
    }

    @Test fun theRestoreReaderSkipsABrokenIndexLineAndKeepsTheRest() {
        val dir = Files.createTempDirectory("index-lines").toFile()
        try {
            val index = File(dir, "files.index.jsonl").apply {
                writeText(listOf(
                    """{"path":"a.txt","size":1,"sha256":"aa","category":"chats"}""",
                    "{ this is not json ",
                    """{"path":"b.txt","size":2,"sha256":"bb","category":"chats","brand_new":true}""",
                ).joinToString("\n", postfix = "\n"))
            }
            var unreadable = 0
            val paths = BackupRestoreLimits.LineReader(listOf(index)).use { reader ->
                BackupImporter.indexEntriesOf(reader) { unreadable++ }.map { it.path }.toList()
            }
            assertEquals(listOf("a.txt", "b.txt"), paths)
            assertEquals(1, unreadable)
        } finally {
            dir.deleteRecursively()
        }
    }

    @Test fun aSizeTombstoneCarriesNoHash() {
        val tombstone = BackupFileIndexEntry.sizeSkipped("<sid>/offloads/big.zip", 2_147_483_648L, BackupCategory.CHATS)
        assertEquals("size", tombstone.skipped)
        assertNull(tombstone.sha256)
        assertEquals(2_147_483_648L, tombstone.size)
        assertFalse(BackupFormat.json.encodeToString(BackupFileIndexEntry.serializer(), tombstone).contains("sha256"))
    }

    @Test fun voiceCorrectionsAreReadableButNeverBackedUp() {
        val voice = BackupCategory.fromKey("voice_corrections")
        assertEquals(BackupCategory.VOICE_CORRECTIONS, voice)
        assertFalse(voice in BackupCategory.backupable)
        assertNull(BackupCategory.fromKey("something_from_the_future"))
    }
}
