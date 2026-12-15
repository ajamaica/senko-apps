package com.usesenko.app.backup

import java.io.ByteArrayInputStream
import java.io.ByteArrayOutputStream
import java.io.File
import java.nio.file.Files
import java.util.zip.ZipEntry
import java.util.zip.ZipOutputStream
import org.junit.Assert.*
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder

class BackupZipBoundaryTest {
    @get:Rule val tmp = TemporaryFolder()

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

    private fun rejects(action: () -> Unit): BackupZip.ZipException {
        try { action() } catch (error: BackupZip.ZipException) { return error }
        throw AssertionError("Expected a backup ZIP rejection")
    }

    @Test fun `empty archive still needs its 22 byte end record`() {
        val source = tmp.newFolder()
        val exact = tmp.newFile()
        BackupZipWriter(maxBytes = 22).archive(source, exact)
        assertEquals(22L, exact.length())
        val short = tmp.newFile()
        rejects { BackupZipWriter(maxBytes = 21).archive(source, short) }
        assertTrue(short.length() <= 21)
    }

    @Test fun `complete archive overhead is bounded even when payload fits`() {
        val source = tmp.newFolder()
        File(source, "a").writeText("x")
        val original = tmp.newFile()
        BackupZip.archive(source, original)
        val size = original.length()
        assertTrue(size > 1)
        val exact = tmp.newFile()
        BackupZipWriter(maxBytes = size).archive(source, exact)
        assertArrayEquals(original.readBytes(), exact.readBytes())
        val short = tmp.newFile()
        rejects { BackupZipWriter(maxBytes = size - 1).archive(source, short) }
        assertTrue(short.length() < size)
    }

    @Test fun `preflight rejection preserves an existing destination`() {
        val source = tmp.newFolder()
        repeat(3) { File(source, "$it").writeBytes(ByteArray(2)) }
        val destination = tmp.newFile().apply { writeText("keep") }
        rejects { BackupZipWriter(maxEntries = 2).archive(source, destination) }
        assertEquals("keep", destination.readText())
        rejects { BackupZipWriter(maxBytes = 5).archive(source, destination) }
        assertEquals("keep", destination.readText())
    }

    @Test fun `stream budget counts mixed writes and refuses all writes after overflow`() {
        val sink = ByteArrayOutputStream()
        val output = BackupZipOutput(sink, 5)
        output.write(1)
        output.write(byteArrayOf(9, 2, 3, 4, 5, 9), 1, 4)
        assertArrayEquals(byteArrayOf(1, 2, 3, 4, 5), sink.toByteArray())
        rejects { output.write(6) }
        rejects { output.write(byteArrayOf(7)) }
        output.close()
        assertEquals(5, sink.size())
    }

    @Test fun `oversized write is rejected before any of its bytes reach the sink`() {
        val sink = ByteArrayOutputStream()
        val output = BackupZipOutput(sink, 4)
        output.write(byteArrayOf(1, 2))
        rejects { output.write(byteArrayOf(3, 4, 5)) }
        assertArrayEquals(byteArrayOf(1, 2), sink.toByteArray())
    }

    @Test fun `copy limit prevents a growing member from escaping its size cap`() {
        val sink = ByteArrayOutputStream()
        rejects {
            copyBackupBytes(ByteArrayInputStream(ByteArray(8) { it.toByte() }), ByteArray(3), 7) { bytes, count ->
                sink.write(bytes, 0, count)
            }
        }
        assertEquals(6, sink.size())
        val exact = ByteArrayOutputStream()
        copyBackupBytes(ByteArrayInputStream(ByteArray(7)), ByteArray(3), 7) { bytes, count ->
            exact.write(bytes, 0, count)
        }
        assertEquals(7, exact.size())
    }

    @Test fun `prefix and copy readers make progress after zero length reads`() {
        fun source() = object : ByteArrayInputStream(byteArrayOf(1, 2, 3)) {
            var first = true
            override fun read(bytes: ByteArray, offset: Int, length: Int): Int =
                if (first) { first = false; 0 } else super.read(bytes, offset, length)
        }
        val prefix = ByteArray(5)
        assertEquals(3, source().readBackupPrefix(prefix, 5))
        assertArrayEquals(byteArrayOf(1, 2, 3, 0, 0), prefix)
        val sink = ByteArrayOutputStream()
        copyBackupBytes(source(), ByteArray(2)) { bytes, count -> sink.write(bytes, 0, count) }
        assertArrayEquals(byteArrayOf(1, 2, 3), sink.toByteArray())
    }

    @Test fun `entry reads honor zero and prefix limits without losing wrapper matching`() {
        val file = archive("wrapper/manifest.json" to "abcdef".toByteArray(), "manifest.json" to "second".toByteArray())
        assertArrayEquals(byteArrayOf(), BackupZip.readEntry(file, "manifest.json", 0))
        assertEquals("ab", BackupZip.readEntry(file, "manifest.json", 2)?.decodeToString())
        assertEquals("abcdef", BackupZip.readEntry(file, "manifest.json", 100)?.decodeToString())
        assertNull(BackupZip.readEntry(file, "absent", 0))
    }

    @Test fun `central directory damage does not prevent forward recovery`() {
        val file = archive("one" to "first".toByteArray(), "dir/two" to "second".toByteArray())
        val bytes = file.readBytes()
        val central = (0 until bytes.size - 3).first {
            bytes[it] == 0x50.toByte() && bytes[it + 1] == 0x4b.toByte() &&
                bytes[it + 2] == 0x01.toByte() && bytes[it + 3] == 0x02.toByte()
        }
        file.writeBytes(bytes.copyOf(central))
        assertEquals(listOf("one", "dir/two"), BackupZip.listEntries(file))
        val destination = tmp.newFolder()
        BackupZip.extract(file, destination)
        assertEquals("first", File(destination, "one").readText())
        assertEquals("second", BackupZip.readEntry(file, "two")?.decodeToString())
    }

    @Test fun `directories and normalized separators retain extraction and progress order`() {
        val file = archive("dir/" to byteArrayOf(), "dir\\one" to byteArrayOf(1), "a//two" to byteArrayOf(2),
            "./three" to byteArrayOf(3))
        val destination = tmp.newFolder()
        val progress = mutableListOf<String>()
        BackupZip.extract(file, destination, progress::add)
        assertEquals(listOf("dir\\one", "a//two", "./three"), progress)
        assertArrayEquals(byteArrayOf(1), File(destination, "dir/one").readBytes())
        assertArrayEquals(byteArrayOf(2), File(destination, "a/two").readBytes())
        assertArrayEquals(byteArrayOf(3), File(destination, "three").readBytes())
    }

    @Test fun `absolute and parent paths are rejected across both separators`() {
        for (name in listOf("/absolute", "\\absolute", "../escape", "a/../escape", "a\\..\\escape", "../")) {
            val file = archive(name to byteArrayOf())
            val destination = tmp.newFolder()
            val progress = mutableListOf<String>()
            rejects { BackupZip.extract(file, destination, progress::add) }
            assertTrue(progress.isEmpty())
            assertTrue(destination.listFiles().orEmpty().isEmpty())
        }
    }

    @Test fun `existing symlinks cannot redirect extraction outside the root`() {
        val outside = tmp.newFolder()
        val destination = tmp.newFolder()
        Files.createSymbolicLink(File(destination, "link").toPath(), outside.toPath())
        val file = archive("link/escape" to "no".toByteArray())
        rejects { BackupZip.extract(file, destination) }
        assertFalse(File(outside, "escape").exists())
    }

    @Test fun `probe reset and valid length isolate reused buffers`() {
        val buffer = ByteArray(100_000) { 42 }
        val random = ByteArray(64 * 1024).also { java.util.Random(19).nextBytes(it) }
        BackupCompressionProbe().use { probe ->
            random.copyInto(buffer)
            assertTrue(probe.shouldStore(buffer, random.size))
            buffer.fill(0, 0, 1000)
            assertFalse(probe.shouldStore(buffer, 1000))
            assertTrue(probe.shouldStore(buffer, 0))
            random.copyInto(buffer)
            assertTrue(probe.shouldStore(buffer, random.size))
            buffer.fill(0, 0, 1000)
            assertFalse(probe.shouldStore(buffer, 1000))
        }
    }

    @Test fun `known compressed signatures override compressible payloads`() {
        val signatures = listOf("ffd8ff", "89504e47", "47494638", "52494646", "504b0304", "25504446",
            "494433", "fffb", "4f676753", "664c6143", "1a45dfa3", "425a68", "1f8b", "fd377a585a",
            "377abcaf271c", "52617221")
        for (signature in signatures) {
            val bytes = ByteArray(4096)
            signature.chunked(2).map { it.toInt(16).toByte() }.toByteArray().copyInto(bytes)
            assertTrue(signature, BackupZip.shouldStoreBytes(bytes))
        }
    }
}
