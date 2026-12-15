package com.usesenko.app.backup

import java.io.File
import java.nio.file.Files
import java.util.zip.CRC32
import java.util.zip.ZipEntry
import java.util.zip.ZipFile
import java.util.zip.ZipOutputStream
import org.junit.After
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Before
import org.junit.Test

/** Packing a staging folder into a classic ZIP and reading it back safely. Made-up content only. */
class BackupZipTest {
    private lateinit var workDir: File

    @Before fun makeFolder() {
        workDir = Files.createTempDirectory("backup-zip").toFile()
    }

    @After fun removeFolder() {
        workDir.deleteRecursively()
    }

    private val blobBytes = ByteArray(4096) { it.toByte() }

    private fun stagingTree(): File = File(workDir, "staging").apply {
        mkdirs()
        File(this, "manifest.json").writeText("""{"format":"senkobak/1"}""")
        File(this, "data").mkdirs()
        File(this, "data/sessions.jsonl").writeText("""{"t":"session","v":1,"d":{}}""" + "\n")
        File(this, "blobs/ab").mkdirs()
        File(this, "blobs/ab/abcdef").writeBytes(blobBytes)
    }

    private fun archiveFile(name: String = "out.zip") = File(workDir, name)

    /** A ZIP written by hand with STORED entries, for inputs the app's writer would never produce. */
    private fun handMadeZip(vararg entries: Pair<String, ByteArray>): File {
        val file = archiveFile("hand.zip")
        ZipOutputStream(file.outputStream()).use { zip ->
            for ((name, bytes) in entries) {
                val crc = CRC32().apply { update(bytes) }
                zip.putNextEntry(ZipEntry(name).apply {
                    method = ZipEntry.STORED; size = bytes.size.toLong(); compressedSize = bytes.size.toLong(); this.crc = crc.value
                })
                zip.write(bytes)
                zip.closeEntry()
            }
        }
        return file
    }

    @Test fun aMemberOverTheDeflateLimitIsStored() {
        val staging = stagingTree()
        File(staging, "data/huge.jsonl").writeBytes(ByteArray(40 * 1024 * 1024))
        val archive = archiveFile()

        BackupZip.archive(staging, archive)
        ZipFile(archive).use { assertEquals(ZipEntry.STORED, it.getEntry("data/huge.jsonl").method) }
    }

    @Test fun entryNamesAreRelativeWithForwardSlashes() {
        val archive = archiveFile()
        BackupZip.archive(stagingTree(), archive)
        assertEquals(setOf("manifest.json", "data/sessions.jsonl", "blobs/ab/abcdef"), BackupZip.listEntries(archive).toSet())
    }

    @Test fun archiveAndExtractGiveBackTheSameFiles() {
        val archive = archiveFile()
        BackupZip.archive(stagingTree(), archive)
        val out = File(workDir, "extracted")
        BackupZip.extract(archive, out)

        assertEquals("""{"format":"senkobak/1"}""", File(out, "manifest.json").readText())
        assertArrayEquals(blobBytes, File(out, "blobs/ab/abcdef").readBytes())
    }

    @Test fun theEntryCountStaysUnderTheZip64Line() {
        val many = File(workDir, "many").apply { mkdirs() }
        repeat(65_535) { File(many, "f$it").createNewFile() }

        try {
            BackupZip.archive(many, archiveFile())
            fail("65,535 entries must be refused")
        } catch (error: BackupZip.ZipException) {
            assertTrue(error.message.orEmpty().contains("65535"))
        }

        File(many, "f0").delete()
        val archive = archiveFile("ok.zip")
        BackupZip.archive(many, archive)
        ZipFile(archive).use { assertEquals(65_534, it.size()) }
        assertFalse("no ZIP64 end-of-central-directory record", containsZip64Record(archive.readBytes()))
    }

    private fun containsZip64Record(bytes: ByteArray): Boolean {
        val signature = byteArrayOf(0x50, 0x4B, 0x06, 0x06)
        return (0..bytes.size - signature.size).any { start -> signature.indices.all { bytes[start + it] == signature[it] } }
    }

    @Test fun extractRefusesAnEntryThatClimbsOut() {
        val zip = handMadeZip("../../escaped.txt" to "pwned".toByteArray())
        // ../../ out of workDir/a/b/dest lands in workDir/a, inside this test's folder.
        val dest = File(workDir, "a/b/dest").apply { mkdirs() }
        try {
            BackupZip.extract(zip, dest)
            fail("a climbing entry must be refused")
        } catch (_: BackupZip.ZipException) {
        }
        assertFalse(File(workDir, "a/escaped.txt").exists())
    }

    @Test fun packageRootIsTheFolderOrTheOneItWraps() {
        fun packageAt(dir: File) = dir.apply { mkdirs(); File(this, "manifest.json").writeText("{}") }

        val flat = packageAt(File(workDir, "flat"))
        assertEquals(flat, BackupZip.packageRoot(flat))

        val wrapped = File(workDir, "wrapped")
        assertEquals(packageAt(File(wrapped, "senkobak-1234")), BackupZip.packageRoot(wrapped))
    }

    @Test fun readEntryFindsABareNameInsideAWrapperFolder() {
        val text = """{"format":"senkobak/1"}"""
        val zip = handMadeZip("senkobak-abcd/manifest.json" to text.toByteArray())
        assertEquals(text, BackupZip.readEntry(zip, "manifest.json")?.toString(Charsets.UTF_8))
    }
}
