package com.usesenko.app.backup

import java.io.File
import java.io.FilterInputStream
import java.io.InputStream
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder

/** A restore that stops partway through a shard (an error, a full disk) closes the file it was reading. */
class BackupLineReaderCloseTest {
    @get:Rule val tmp = TemporaryFolder()

    @Test fun anAbandonedReaderClosesTheFileItHasOpen() {
        val file = tmp.newFile().apply { writeText("a\nb\nc\n") }
        val opened = mutableListOf<Boolean>()
        val open = { f: File ->
            val index = opened.size
            opened += false
            object : FilterInputStream(f.inputStream()) { override fun close() { opened[index] = true; super.close() } } as InputStream
        }
        val first = BackupRestoreLimits.LineReader(listOf(file, file), open = open).use { reader -> reader.lines.first() }
        assertEquals("a", first)
        assertEquals(listOf(true), opened)
    }

    @Test fun aReaderReadsEveryFileInTurn() {
        val one = tmp.newFile().apply { writeText("a\nb") }
        val two = tmp.newFile().apply { writeText("c\n") }
        val lines = BackupRestoreLimits.LineReader(listOf(one, two)).use { it.lines.toList() }
        assertEquals(listOf("a", "b", "c"), lines)
    }

    @Test fun theImporterReadsRecordsAndTheIndexThroughClosingReaders() {
        val source = File("src/main/java/com/usesenko/app/backup/orchestration/BackupImporter.kt").readText()
        assertTrue("BackupRestoreLimits.lines(" !in source)
    }
}
