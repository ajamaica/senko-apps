package com.usesenko.app.backup

import java.io.File
import java.nio.file.Files
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test

/** The content-addressed blob store behind a backup's staging folder. Made-up bytes only. */
class BackupBlobStoreTest {
    private lateinit var workDir: File
    private lateinit var staging: File

    @Before fun makeFolders() {
        workDir = Files.createTempDirectory("blob-store").toFile()
        staging = File(workDir, "staging").apply { mkdirs() }
    }

    @After fun removeFolders() {
        workDir.deleteRecursively()
    }

    private fun source(name: String, bytes: ByteArray): File =
        File(workDir, "src/$name").apply { parentFile?.mkdirs(); writeBytes(bytes) }

    @Test fun identicalContentIsStoredOnce() {
        val store = BackupBlobStore(staging, maxFileBytes = null)
        val content = "shared attachment".toByteArray()
        val first = store.addFile(source("a.txt", content), "chats/s1/attachments/a.txt")
        val second = store.addFile(source("b.txt", content), "chats/s2/attachments/b.txt")

        assertTrue(first is BackupBlobStore.Outcome.Stored)
        assertTrue(second is BackupBlobStore.Outcome.Duplicate)
        assertEquals((first as BackupBlobStore.Outcome.Stored).sha256, (second as BackupBlobStore.Outcome.Duplicate).sha256)
        assertEquals(1, store.blobIndex.size)
        assertEquals(content.size.toLong(), store.totalBytesStored)
    }

    @Test fun blobsAreFannedOutByTheirFirstTwoHexCharacters() {
        val store = BackupBlobStore(staging, maxFileBytes = null)
        val stored = store.addFile(source("x.bin", byteArrayOf(1, 2, 3)), "shared_files/x.bin") as BackupBlobStore.Outcome.Stored

        assertTrue(File(staging, "blobs/${stored.sha256.take(2)}/${stored.sha256}").isFile)
    }

    @Test fun onlyFilesStrictlyOverTheCapAreSkipped() {
        val store = BackupBlobStore(staging, maxFileBytes = 100)
        val atCap = store.addFile(source("at.bin", ByteArray(100)), "chats/s1/at.bin")
        val overCap = store.addFile(source("over.bin", ByteArray(101)), "chats/s1/over.bin")

        assertTrue(atCap is BackupBlobStore.Outcome.Stored)
        assertTrue(overCap is BackupBlobStore.Outcome.SkippedTooLarge)
        assertEquals(1, store.skippedFiles)
        assertEquals(101L, store.skippedBytes)
        assertEquals(listOf("chats/s1/over.bin"), store.skippedPaths.map { it.path })
    }

    @Test fun anUncappedStoreSkipsNothingAndReportsNoLimit() {
        val store = BackupBlobStore(staging, maxFileBytes = null)
        store.addFile(source("big.bin", ByteArray(5_000_000)), "shared_files/big.bin")

        assertEquals(0, store.skippedFiles)
        assertNull(store.maxFileBytesForManifest)
    }

    @Test fun rehydrateKeepsOnlyHashesWhoseBlobIsPresent() {
        val first = BackupBlobStore(staging, maxFileBytes = null)
        val present = first.addFile(source("p.bin", byteArrayOf(9, 9, 9)), "chats/s1/p.bin") as BackupBlobStore.Outcome.Stored
        val missingHash = "0".repeat(64)
        val index = File(staging, "files.index.jsonl")
        index.writeText(listOf(
            BackupFileIndexEntry.file("chats/s1/p.bin", 3, present.sha256, BackupCategory.CHATS),
            BackupFileIndexEntry.file("chats/s1/lost.bin", 42, missingHash, BackupCategory.CHATS),
        ).joinToString("\n", postfix = "\n") { BackupFormat.json.encodeToString(BackupFileIndexEntry.serializer(), it) })

        val resumed = BackupBlobStore(staging, maxFileBytes = null)
        resumed.rehydrateFromFileIndex(index)
        assertEquals(listOf(present.sha256), resumed.blobIndex.map { it.sha256 })

        val again = resumed.addFile(source("lost.bin", ByteArray(42)), "chats/s1/lost.bin")
        assertTrue("a hash whose blob was missing must be stored again", again is BackupBlobStore.Outcome.Stored)
    }

    @Test fun rehydrateIgnoresTombstonesDirectoriesAndBrokenLines() {
        // A hash whose blob is in staging, so only the tombstone and directory rules can drop these lines.
        val present = BackupBlobStore(staging, maxFileBytes = null)
            .addFile(source("kept.bin", byteArrayOf(4, 5, 6)), "chats/s1/kept.bin") as BackupBlobStore.Outcome.Stored
        val chats = BackupCategory.CHATS.key
        val index = File(staging, "files.index.jsonl")
        index.writeText(listOf(
            BackupFileIndexEntry("chats/s1/big.zip", 999, present.sha256, chats, skipped = "size"),
            BackupFileIndexEntry("chats/s1/empty", 0, present.sha256, chats, isDirectory = true),
        ).map { BackupFormat.json.encodeToString(BackupFileIndexEntry.serializer(), it) }
            .plus("{ not json at all").joinToString("\n", postfix = "\n"))

        val store = BackupBlobStore(staging, maxFileBytes = null)
        store.rehydrateFromFileIndex(index)
        assertTrue(store.blobIndex.isEmpty())
    }

    @Test fun hashMatchesTheKnownSha256OfAbc() {
        assertEquals(
            "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad",
            BackupBlobStore.sha256OfFile(source("abc.txt", "abc".toByteArray())),
        )
    }
}
