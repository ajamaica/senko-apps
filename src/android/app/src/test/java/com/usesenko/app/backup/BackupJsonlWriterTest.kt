package com.usesenko.app.backup

import java.io.File
import java.nio.file.Files
import java.util.Locale
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.put
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test

/** One record per line, sharded by size, with stable ASCII shard names. */
class BackupJsonlWriterTest {
    private lateinit var dir: File

    @Before fun makeFolder() {
        dir = Files.createTempDirectory("jsonl-writer").toFile()
    }

    @After fun removeFolder() {
        dir.deleteRecursively()
    }

    private fun payload(id: String) = buildJsonObject { put("id", id) }

    private fun lines(name: String) = File(dir, name).readLines(Charsets.UTF_8).filter { it.isNotBlank() }

    @Test fun eachRecordIsOneEnvelopeLine() {
        BackupJsonlWriter(dir, "messages").use { writer ->
            writer.write("message", 1, payload("m1"))
            writer.write("message", 2, payload("m2"))
        }
        val written = lines("messages.jsonl")
        assertEquals(2, written.size)
        written.forEach { assertTrue(BackupFormat.json.parseToJsonElement(it) is JsonObject) }
        assertTrue(written[0].contains("\"t\":\"message\""))
        assertTrue(written[0].contains("\"v\":1"))
        assertTrue(written[1].contains("\"v\":2"))
    }

    @Test fun recordsRollOverIntoNumberedShards() {
        val writer = BackupJsonlWriter(dir, "messages", maxShardBytes = 120)
        writer.use { repeat(10) { index -> it.write("message", payload = payload("message-id-$index")) } }

        val names = dir.list()!!.toList()
        assertTrue(names.containsAll(listOf("messages.jsonl", "messages-0002.jsonl")))
        assertEquals(names.sorted(), writer.shardPaths.sorted())
        assertEquals(10, names.sumOf { lines(it).size })
        assertEquals(10, writer.writtenRecords)
    }

    @Test fun shardNamesUseAsciiDigitsWhateverTheLocale() {
        val saved = Locale.getDefault()
        try {
            Locale.setDefault(Locale.forLanguageTag("ar-EG"))
            val writer = BackupJsonlWriter(dir, "messages", maxShardBytes = 1)
            writer.use { repeat(3) { index -> it.write("message", payload = payload("m$index")) } }
            assertEquals(listOf("messages.jsonl", "messages-0002.jsonl", "messages-0003.jsonl"), writer.shardPaths)
        } finally {
            Locale.setDefault(saved)
        }
    }

    @Test fun anUnusedWriterCreatesNoFile() {
        val writer = BackupJsonlWriter(dir, "voice_corrections")
        writer.close()
        assertTrue(writer.isEmpty)
        assertTrue(dir.list().isNullOrEmpty())
    }

    @Test fun totalBytesMatchesWhatIsOnDisk() {
        val writer = BackupJsonlWriter(dir, "sessions")
        writer.use { repeat(5) { index -> it.write("session", payload = payload("s$index")) } }
        assertEquals(writer.totalBytes, writer.shardPaths.sumOf { File(dir, it).length() })
    }

    @Test fun textIsWrittenAsUtf8() {
        val title = "跨平台备份 — 会话"
        BackupJsonlWriter(dir, "sessions").use { it.write("session", payload = buildJsonObject { put("title", title) }) }
        assertTrue(File(dir, "sessions.jsonl").readText(Charsets.UTF_8).contains(title))
    }
}
