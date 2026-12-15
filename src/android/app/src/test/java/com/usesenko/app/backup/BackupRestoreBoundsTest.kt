package com.usesenko.app.backup

import java.io.File
import java.util.zip.ZipEntry
import java.util.zip.ZipOutputStream
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder

/** A crafted package must not be able to exhaust memory or disk while it is restored. */
class BackupRestoreBoundsTest {
    @get:Rule val tmp = TemporaryFolder()

    private val sixteenMiB = 16 * 1024 * 1024

    /** A valid manifest padded with trailing spaces to exactly [size] bytes. */
    private fun manifestOf(size: Int): ByteArray {
        val head = "{\"format\":\"${BackupFormat.CURRENT}\",\"backup_id\":\"made-up\"}".toByteArray()
        return ByteArray(size) { index -> if (index < head.size) head[index] else ' '.code.toByte() }
    }

    @Test fun `a manifest over sixteen MiB is refused as unreadable`() {
        val root = tmp.newFolder()
        File(root, "manifest.json").writeBytes(manifestOf(sixteenMiB + 1))
        val reader = BackupPackageReader(root)
        for (read in listOf<(BackupPackageReader) -> Any>({ it.manifestBytes() }, { it.readManifest() })) {
            try {
                read(reader); fail("expected a refusal")
            } catch (error: BackupException) {
                assertEquals("The backup's manifest could not be read.", error.message)
            }
        }
    }

    @Test fun `a manifest of exactly sixteen MiB still loads`() {
        val root = tmp.newFolder()
        File(root, "manifest.json").writeBytes(manifestOf(sixteenMiB))
        assertEquals("made-up", BackupPackageReader(root).readManifest().backupId)
    }

    @Test fun `the manifest cap leaves room for the most members a writer makes`() {
        // Each member needs one integrity line; an encrypted blob's is about 150 bytes.
        val line = "\"blobs/ab/${"a".repeat(64)}.enc\":\"${"b".repeat(64)}\","
        assertTrue(BackupZipWriter.MAX_ENTRIES.toLong() * line.length < BackupRestoreLimits.MAX_MANIFEST_BYTES)
        assertTrue(BackupRestoreLimits.MAX_ENTRIES >= BackupZipWriter.MAX_ENTRIES)
    }

    private fun archive(vararg entries: Pair<String, ByteArray>): File {
        val file = tmp.newFile()
        ZipOutputStream(file.outputStream()).use { output ->
            entries.forEach { (name, bytes) ->
                output.putNextEntry(ZipEntry(name))
                output.write(bytes)
                output.closeEntry()
            }
        }
        return file
    }

    @Test fun `extraction refuses a package with more entries than its limit`() {
        val file = archive("a" to byteArrayOf(1), "b" to byteArrayOf(2), "c" to byteArrayOf(3))
        val destination = tmp.newFolder()
        try {
            BackupZipReader.extract(file, destination, null, maxEntries = 2, maxBytes = 1024)
            fail("expected a refusal")
        } catch (_: BackupZip.ZipException) { }
        assertFalse(File(destination, "c").exists())
    }

    @Test fun `extraction stops a highly compressed member at the byte budget`() {
        // Ten MiB of zeros deflates to about ten KiB: the ratio of a ZIP bomb.
        val file = archive("bomb" to ByteArray(10 * 1024 * 1024))
        assertTrue(file.length() < 64 * 1024)
        val destination = tmp.newFolder()
        try {
            BackupZipReader.extract(file, destination, null, maxEntries = 10, maxBytes = 1024 * 1024)
            fail("expected a refusal")
        } catch (_: BackupZip.ZipException) { }
        assertTrue(File(destination, "bomb").length() <= 1024 * 1024)
    }

    @Test fun `the byte budget counts every member, not each one alone`() {
        val file = archive("a" to ByteArray(600), "b" to ByteArray(600))
        try {
            BackupZipReader.extract(file, tmp.newFolder(), null, maxEntries = 10, maxBytes = 1000)
            fail("expected a refusal")
        } catch (_: BackupZip.ZipException) { }
        val fits = tmp.newFolder()
        BackupZipReader.extract(file, fits, null, maxEntries = 2, maxBytes = 1200)
        assertEquals(600L, File(fits, "b").length())
    }

    @Test fun `the default byte budget keeps free space on the device`() {
        val folder = tmp.newFolder()
        assertTrue(BackupRestoreLimits.extractionBudget(folder) <= folder.usableSpace - BackupRestoreLimits.FREE_SPACE_RESERVE_BYTES)
        assertEquals(0L, BackupRestoreLimits.extractionBudget(folder, usable = 10))
    }

    @Test fun `a bounded read returns the bytes or null when the file is larger than its limit`() {
        val file = tmp.newFile().apply { writeBytes(ByteArray(10) { it.toByte() }) }
        assertArrayEquals(ByteArray(10) { it.toByte() }, BackupRestoreLimits.readBounded(file, 10))
        assertNull(BackupRestoreLimits.readBounded(file, 9))
        assertNull(BackupRestoreLimits.readBounded(File(tmp.root, "absent"), 9))
    }

    @Test fun `record lines longer than their limit are skipped and the rest are read`() {
        val file = tmp.newFile().apply { writeText("first\n" + "x".repeat(100) + "\nlast\r\nend") }
        assertEquals(listOf("first", null, "last", "end"), BackupRestoreLimits.lines(file, maxLineBytes = 10).toList())
        assertEquals(listOf("first", "x".repeat(100), "last", "end"), BackupRestoreLimits.lines(file, maxLineBytes = 100).toList())
    }

    @Test fun `a record line with no end is not read whole into memory`() {
        val file = tmp.newFile().apply { writeBytes(ByteArray(3 * 1024 * 1024) { 'x'.code.toByte() }) }
        assertEquals(listOf<String?>(null), BackupRestoreLimits.lines(file, maxLineBytes = 1024).toList())
    }
}
