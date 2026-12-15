package com.usesenko.app.backup

import java.io.File
import java.nio.file.Files
import java.security.MessageDigest
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test

/** Writing a package's shared files back from its blobs. Made-up files only. */
class BackupRestoreFilesTest {
    private lateinit var workDir: File
    private lateinit var packageRoot: File
    private lateinit var dest: File

    @Before fun makeFolders() {
        workDir = Files.createTempDirectory("restore-files").toFile()
        packageRoot = File(workDir, "package").apply { mkdirs() }
        // Deep enough that a two-level climb out of dest still lands inside this test's folder (in workDir/a).
        dest = File(workDir, "a/b/dest").apply { mkdirs() }
    }

    @After fun removeFolders() {
        workDir.deleteRecursively()
    }

    /** Puts [content] where a package keeps it and returns its hash. */
    private fun blob(content: String): String {
        val bytes = content.toByteArray()
        val hash = MessageDigest.getInstance("SHA-256").digest(bytes).joinToString("") { "%02x".format(it) }
        File(packageRoot, "blobs/${hash.take(2)}/$hash").apply { parentFile?.mkdirs(); writeBytes(bytes) }
        return hash
    }

    private fun restore(vararg entries: BackupFileIndexEntry): BackupRestoreFiles.Result = BackupRestoreFiles.restore(
        packageRoot, entries.toList(), BackupCategory.SHARED_FILES, dest, free = { Long.MAX_VALUE / 4 },
    ) { path -> if (path.startsWith("shared/")) File(dest, path.removePrefix("shared/")) else null }

    private fun shared(path: String, size: Long, hash: String) = BackupFileIndexEntry.file(path, size, hash, BackupCategory.SHARED_FILES)

    @Test fun aListedFileIsWrittenFromItsBlob() {
        val result = restore(shared("shared/notes/a.md", 5, blob("hello")))
        assertEquals(1, result.written)
        assertEquals(5L, result.bytes)
        assertEquals("hello", File(dest, "notes/a.md").readText())
    }

    @Test fun pathsThatClimbOutOfTheRootAreRejected() {
        for ((path, name) in listOf("shared/../../escaped.txt" to "escaped.txt", "shared/a/b/../../../../evil.txt" to "evil.txt")) {
            val result = restore(shared(path, 5, blob("pwned")))
            assertEquals(path, 0, result.written)
            assertEquals(path, 1, result.rejectedPaths)
            assertFalse(path, File(workDir, "a/$name").exists())
        }
    }

    @Test fun aMissingBlobIsCounted() {
        val result = restore(shared("shared/gone.bin", 42, "deadbeef" + "0".repeat(56)))
        assertEquals(0, result.written)
        assertEquals(1, result.missingBlobs)
    }

    @Test fun tombstonesAreCountedByKind() {
        val result = restore(
            BackupFileIndexEntry.sizeSkipped("shared/big.zip", 999, BackupCategory.SHARED_FILES),
            BackupFileIndexEntry("shared/cloud.pdf", 100, null, BackupCategory.SHARED_FILES.key, skipped = "not_downloaded"),
        )
        assertEquals(0, result.written)
        assertEquals(1, result.sizeSkippedInPackage)
        assertEquals(1, result.notDownloadedInPackage)
    }

    @Test fun aDirectoryEntryCreatesTheFolder() {
        val result = restore(BackupFileIndexEntry.directory("shared/empty", BackupCategory.SHARED_FILES))
        assertEquals(0, result.written)
        assertTrue(File(dest, "empty").isDirectory)
    }

    @Test fun anExistingFileIsReplacedWithoutLeavingTemporaries() {
        val target = File(dest, "notes/a.md").apply { parentFile?.mkdirs(); writeText("old content") }
        val result = restore(shared("shared/notes/a.md", 11, blob("new content")))

        assertEquals(1, result.written)
        assertEquals("new content", target.readText())
        assertTrue(target.parentFile!!.listFiles()!!.none { it.name.startsWith(".restore-") })
    }

    @Test fun entriesOfAnotherCategoryAreLeftAlone() {
        val result = restore(BackupFileIndexEntry.file("chats/sid/a.png", 9, blob("chat file"), BackupCategory.CHATS))
        assertEquals(0, result.written)
        assertEquals(0, result.rejectedPaths)
    }

    @Test fun pathsTheMapperRefusesAreSkippedQuietly() {
        val result = restore(shared("unexpected/prefix.txt", 1, blob("x")))
        assertEquals(0, result.written)
        assertEquals(0, result.rejectedPaths)
    }
}
