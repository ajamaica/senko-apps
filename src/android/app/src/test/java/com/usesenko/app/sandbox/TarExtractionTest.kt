package com.usesenko.app.sandbox

import android.content.ContextWrapper
import java.io.ByteArrayInputStream
import java.io.ByteArrayOutputStream
import java.io.File
import java.nio.file.Files
import org.junit.After
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test

/** Exercises the real archive reader of [RootfsManager] with in-memory ustar archives. */
class TarExtractionTest {
    private lateinit var scratch: File
    private lateinit var target: File
    private lateinit var manager: RootfsManager

    @Before
    fun prepare() {
        scratch = Files.createTempDirectory("tar-extraction").toFile()
        target = File(scratch, "target").apply { mkdirs() }
        val files = File(scratch, "files").apply { mkdirs() }
        manager = RootfsManager(object : ContextWrapper(null) {
            override fun getFilesDir(): File = files
            override fun getApplicationContext() = this
        })
    }

    @After
    fun cleanUp() {
        scratch.deleteRecursively()
    }

    /** Builds ustar archives entry by entry; [finish] appends the two zero blocks. */
    private class Archive {
        private val bytes = ByteArrayOutputStream()

        fun file(name: String, text: String, type: Char = '0') = file(name, text.toByteArray(), type)

        fun file(name: String, data: ByteArray, type: Char = '0', prefix: String = "") = apply {
            entry(name, type, data.size.toLong(), prefix = prefix)
            bytes.write(data)
            pad(data.size)
        }

        fun directory(name: String) = apply { entry(name, '5', 0) }
        fun symlink(name: String, target: String) = apply { entry(name, '2', 0, link = target) }
        fun hardLink(name: String, target: String) = apply { entry(name, '1', 0, link = target) }

        fun finish(): ByteArray {
            bytes.write(ByteArray(1024))
            return bytes.toByteArray()
        }

        private fun entry(name: String, type: Char, size: Long, link: String = "", prefix: String = "") {
            val header = ByteArray(512)
            fun put(offset: Int, value: String) = value.toByteArray().copyInto(header, offset)
            put(0, name)
            put(100, if (type == '5') "0000755" else "0000644")
            put(108, "0000000")
            put(116, "0000000")
            put(124, size.toString(8).padStart(11, '0'))
            put(136, "00000000000")
            header[156] = type.code.toByte()
            put(157, link)
            put(257, "ustar\u0000")
            put(263, "00")
            put(345, prefix)
            " ".repeat(8).toByteArray().copyInto(header, 148)
            val sum = header.sumOf { it.toInt() and 0xff }
            put(148, sum.toString(8).padStart(6, '0') + "\u0000 ")
            bytes.write(header)
        }

        private fun pad(size: Int) {
            val rest = size % 512
            if (rest != 0) bytes.write(ByteArray(512 - rest))
        }
    }

    private fun extract(archive: ByteArray) = manager.extractTar(ByteArrayInputStream(archive), target)
    private fun read(path: String) = File(target, path).readText()

    // Header string fields

    @Test
    fun stringFieldsStopAtTheFirstZeroByte() {
        val header = ByteArray(512)
        "hello.txt".toByteArray().copyInto(header, 0)
        assertEquals("hello.txt", manager.extractString(header, 0, 100))
    }

    @Test
    fun fullWidthFieldIsReadWhole() {
        val header = ByteArray(512)
        "a".repeat(100).toByteArray().copyInto(header, 0)
        assertEquals("a".repeat(100), manager.extractString(header, 0, 100))
    }

    @Test
    fun emptyFieldIsEmpty() {
        assertEquals("", manager.extractString(ByteArray(512), 0, 100))
    }

    @Test
    fun fieldsAreReadAtTheirOffset() {
        val header = ByteArray(512)
        "test-data".toByteArray().copyInto(header, 157)
        assertEquals("test-data", manager.extractString(header, 157, 100))
    }

    // Extraction

    @Test
    fun regularFile() {
        extract(Archive().file("test.txt", "Hello, World!\n").finish())
        assertEquals("Hello, World!\n", read("test.txt"))
    }

    @Test
    fun directoryEntry() {
        extract(Archive().directory("mydir/").finish())
        assertTrue(File(target, "mydir").isDirectory)
    }

    @Test
    fun nestedDirectoriesAndFile() {
        extract(Archive().directory("a/").directory("a/b/").directory("a/b/c/").file("a/b/c/deep.txt", "deep content").finish())
        assertTrue(File(target, "a/b/c").isDirectory)
        assertEquals("deep content", read("a/b/c/deep.txt"))
    }

    @Test
    fun missingParentsAreCreated() {
        extract(Archive().file("some/nested/file.txt", "data").finish())
        assertEquals("data", read("some/nested/file.txt"))
    }

    @Test
    fun emptyFile() {
        extract(Archive().file("empty.txt", "").finish())
        assertTrue(File(target, "empty.txt").exists())
        assertEquals(0L, File(target, "empty.txt").length())
    }

    @Test
    fun fileSpanningSeveralBlocks() {
        extract(Archive().file("large.txt", "x".repeat(2000)).finish())
        assertEquals("x".repeat(2000), read("large.txt"))
    }

    @Test
    fun paddingBetweenEntriesIsSkipped() {
        extract(Archive().file("a.txt", "aaa").file("b.txt", "bbb").file("c.txt", "ccc").finish())
        assertEquals(listOf("aaa", "bbb", "ccc"), listOf("a.txt", "b.txt", "c.txt").map(::read))
    }

    @Test
    fun fileFillingExactlyOneBlock() {
        extract(Archive().file("exact.txt", "y".repeat(512)).finish())
        assertEquals("y".repeat(512), read("exact.txt"))
    }

    @Test
    fun binaryContentIsKeptByteForByte() {
        val data = ByteArray(256) { it.toByte() }
        extract(Archive().file("binary.bin", data).finish())
        assertArrayEquals(data, File(target, "binary.bin").readBytes())
    }

    @Test
    fun symlinkEntryDoesNotBreakExtraction() {
        extract(Archive().file("real.txt", "real content").symlink("link.txt", "real.txt").finish())
        assertEquals("real content", read("real.txt"))
    }

    @Test
    fun hardLinkBecomesACopy() {
        extract(Archive().file("original.txt", "original").hardLink("copy.txt", "original.txt").finish())
        assertEquals("original", read("original.txt"))
        assertEquals("original", read("copy.txt"))
    }

    @Test
    fun bytesAfterTheEndMarkerAreIgnored() {
        val archive = Archive().file("before.txt", "before").finish() + ByteArray(1024) { 0xFF.toByte() }
        extract(archive)
        assertEquals("before", read("before.txt"))
        assertEquals(listOf("before.txt"), target.list()!!.toList())
    }

    @Test
    fun prefixFieldIsJoinedToTheName() {
        extract(Archive().file("shortname.txt", "prefix content".toByteArray(), prefix = "long/prefix/path").finish())
        assertEquals("prefix content", read("long/prefix/path/shortname.txt"))
    }

    @Test
    fun oldStyleRegularFileFlag() {
        extract(Archive().file("legacy.txt", "legacy", type = '\u0000').finish())
        assertTrue(File(target, "legacy.txt").isFile)
        assertEquals("legacy", read("legacy.txt"))
    }

    // Stream reading

    @Test
    fun readFullyFillsTheBuffer() {
        val data = "hello world".toByteArray()
        val buffer = ByteArray(11)
        assertEquals(11, manager.readFully(ByteArrayInputStream(data), buffer))
        assertArrayEquals(data, buffer)
    }

    @Test
    fun readFullyReportsShortStreams() {
        assertEquals(2, manager.readFully(ByteArrayInputStream("hi".toByteArray()), ByteArray(100)))
        assertEquals(0, manager.readFully(ByteArrayInputStream(ByteArray(0)), ByteArray(100)))
    }
}
