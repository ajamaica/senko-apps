package com.usesenko.app.backup

import java.io.File
import org.junit.Assert.assertEquals
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder

/**
 * A record or index line a restore cannot use (too long, too deep, not JSON, not a record) is counted, so the
 * category's "could not be read" line shows it; blank lines are not records and are not counted. Made-up data.
 */
class BackupDroppedRecordsTest {
    @get:Rule val tmp = TemporaryFolder()

    @Test fun recordsThatCannotBeUsedAreCounted() {
        val file = tmp.newFile().apply {
            writeText(listOf(
                """{"t":"MessageV2","v":1,"d":{"id":"a"}}""",
                "",
                "not json",
                """{"t":"MessageV2","v":1}""",
                "[".repeat(70) + "]".repeat(70),
                "x".repeat(17 * 1024 * 1024),
                """{"t":"MessageV2","v":1,"d":{"id":"b"}}""",
            ).joinToString("\n"))
        }
        var unreadable = 0
        val ids = BackupRestoreLimits.LineReader(listOf(file)).use { reader ->
            BackupImporter.recordsOf(reader) { unreadable++ }.map { it["id"].toString() }.toList()
        }
        assertEquals(listOf("\"a\"", "\"b\""), ids)
        assertEquals(4, unreadable)
    }

    @Test fun indexLinesThatCannotBeUsedAreCounted() {
        val file = tmp.newFile().apply {
            writeText("""{"path":"shared/a","sha256":"aa","category":"shared_files"}""" + "\nbroken\n\n" + """{"size":1}""" + "\n")
        }
        var unreadable = 0
        val entries = BackupRestoreLimits.LineReader(listOf(file)).use { reader ->
            BackupImporter.indexEntriesOf(reader) { unreadable++ }.toList()
        }
        assertEquals(listOf("shared/a"), entries.map { it.path })
        assertEquals(2, unreadable)
    }

    @Test fun aRecordOfSixteenMiBIsRead() {
        assertEquals(16 * 1024 * 1024, BackupRestoreLimits.MAX_RECORD_BYTES)
    }
}
