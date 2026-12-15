package com.usesenko.app.backup

import java.io.File
import java.nio.file.Files
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test

/** Walking a folder into the blob store and the file index. Made-up files only. */
class BackupFileTreeExporterTest {
    private lateinit var workDir: File
    private lateinit var staging: File
    private lateinit var source: File

    @Before fun makeFolders() {
        workDir = Files.createTempDirectory("tree-export").toFile()
        staging = File(workDir, "staging").apply { mkdirs() }
        source = File(workDir, "source").apply { mkdirs() }
    }

    @After fun removeFolders() {
        workDir.deleteRecursively()
    }

    private class Setup(val exporter: BackupFileTreeExporter, val blobs: BackupBlobStore, val writer: BackupFileIndexWriter, val indexFile: File) {
        fun entries(): List<BackupFileIndexEntry> {
            writer.close()
            return indexFile.readLines().filter { it.isNotBlank() }
                .map { BackupFormat.json.decodeFromString(BackupFileIndexEntry.serializer(), it) }
        }
    }

    private fun setup(cap: Long? = null, snapshotAt: Long = Long.MAX_VALUE): Setup {
        val blobs = BackupBlobStore(staging, cap)
        val indexFile = File(staging, "files.index.jsonl")
        val writer = BackupFileIndexWriter(indexFile)
        return Setup(BackupFileTreeExporter(blobs, writer, snapshotAt), blobs, writer, indexFile)
    }

    private fun put(relative: String, bytes: ByteArray): File =
        File(source, relative).apply { parentFile?.mkdirs(); writeBytes(bytes) }

    @Test fun nestedFilesAreStoredUnderThePrefix() {
        put("attachments/a.png", byteArrayOf(1, 2, 3))
        put("workspace/deep/notes.md", "hello".toByteArray())
        val run = setup()

        val result = run.exporter.export(source, "chats/sid1", BackupCategory.CHATS, sessionId = "sid1")
        val entries = run.entries()

        assertEquals(2, result.filesIncluded)
        assertEquals(8L, result.bytesIncluded)
        assertEquals(2, run.blobs.blobIndex.size)
        assertTrue(entries.map { it.path }.containsAll(listOf("chats/sid1/attachments/a.png", "chats/sid1/workspace/deep/notes.md")))
        assertTrue(entries.all { it.category == "chats" })
    }

    @Test fun anEmptyFolderIsRecordedAsADirectory() {
        File(source, "offloads/empty-dir").mkdirs()
        val run = setup()

        run.exporter.export(source, "chats/sid1", BackupCategory.CHATS)
        assertEquals(listOf("chats/sid1/offloads/empty-dir"), run.entries().filter { it.isDirectory == true }.map { it.path })
    }

    @Test fun aFileOverTheCapLeavesASizeTombstone() {
        put("small.txt", ByteArray(10))
        put("huge.bin", ByteArray(500))
        val run = setup(cap = 100)

        val result = run.exporter.export(source, "shared", BackupCategory.SHARED_FILES)
        assertEquals(1, result.filesIncluded)
        assertEquals(1, result.filesSkipped)
        assertEquals(1, run.blobs.skippedFiles)

        val tombstone = run.entries().filter { it.skipped != null }.single()
        assertEquals("shared/huge.bin", tombstone.path)
        assertEquals("size", tombstone.skipped)
        assertEquals(500L, tombstone.size)
        assertNull(tombstone.sha256)
    }

    @Test fun filesChangedAfterTheSnapshotAreLeftOutWithoutATombstone() {
        val cutOff = 1_000_000L
        put("old.txt", "a".toByteArray()).setLastModified(cutOff - 10_000)
        put("exactly-at.txt", "b".toByteArray()).setLastModified(cutOff)
        put("new.txt", "c".toByteArray()).setLastModified(cutOff + 10_000)
        val run = setup(snapshotAt = cutOff)

        val result = run.exporter.export(source, "shared", BackupCategory.SHARED_FILES)
        val entries = run.entries()
        val paths = entries.map { it.path }

        assertTrue(paths.contains("shared/old.txt"))
        assertTrue(paths.contains("shared/exactly-at.txt"))
        assertTrue(!paths.contains("shared/new.txt"))
        assertEquals(1, result.filesAfterSnapshot)
        assertTrue(entries.none { it.skipped != null })
    }

    @Test fun backupPackagesAndTheBackupsFolderAreNeverIncluded() {
        put("notes.md", "n".toByteArray())
        put("backup-20260816-1200-abc.senkobak", "p".toByteArray())
        put("Backups/backup-older.minisbak", "q".toByteArray())
        put("Backups/stray.txt", "r".toByteArray())
        val run = setup()

        val result = run.exporter.export(source, "shared", BackupCategory.SHARED_FILES)
        assertEquals(listOf("shared/notes.md"), run.entries().map { it.path })
        assertEquals(1, result.filesIncluded)
    }

    @Test fun identicalFilesShareOneBlob() {
        val content = "the same attachment".toByteArray()
        put("s1/a.bin", content)
        put("s2/b.bin", content)
        val run = setup()

        val result = run.exporter.export(source, "chats", BackupCategory.CHATS)
        val hashes = run.entries().mapNotNull { it.sha256 }

        assertEquals(2, result.filesIncluded)
        assertEquals(1, run.blobs.blobIndex.size)
        assertEquals(2, hashes.size)
        assertEquals(1, hashes.toSet().size)
    }

    @Test fun aMissingRootExportsNothing() {
        val run = setup()
        try {
            val result = run.exporter.export(File(workDir, "does-not-exist"), "skills", BackupCategory.SKILLS)
            assertEquals(0, result.filesIncluded)
            assertEquals(0, result.filesSkipped)
        } finally {
            run.writer.close()
        }
    }
}
