package com.usesenko.app.ui.settings

import java.io.EOFException
import java.io.RandomAccessFile
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.job
import kotlinx.coroutines.launch
import kotlinx.coroutines.test.runTest
import org.junit.Assert.*
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder

class IndexedLogTextTest {
    @get:Rule val temporary = TemporaryFolder()
    private val segmentBytes = 64 * 1024

    @Test fun emptyAndLineTerminatorsHaveExactRows() = runTest {
        for ((text, rows) in listOf("" to emptyList(), "\n" to listOf(""), "a\n" to listOf("a"),
            "a\r\n\r\nb" to listOf("a", "", "b"), "a\rb\r" to listOf("a\rb\r"), "a\n\n" to listOf("a", ""))) {
            val file = temporary.newFile().apply { writeText(text) }
            IndexedLogText.open(file).use { reader ->
                assertEquals(rows.size, reader.lineCount)
                assertEquals(rows, reader.page(0))
            }
        }
    }

    @Test fun exactSegmentBoundariesDoNotAddFalseEmptyRows() = runTest {
        for (length in listOf(segmentBytes - 1, segmentBytes, segmentBytes + 1, 2 * segmentBytes)) {
            for (ending in listOf("\n", "\r\n", "")) {
                val text = "x".repeat(length)
                val file = temporary.newFile().apply { writeText(text + ending) }
                IndexedLogText.open(file).use { reader ->
                    val rows = reader.page(0)
                    assertEquals("length=$length ending=${ending.toByteArray().toList()}", text, rows.joinToString(""))
                    assertFalse(rows.any { it.isEmpty() })
                    assertEquals((length + segmentBytes - 1) / segmentBytes, rows.size)
                }
            }
        }
    }

    @Test fun utf8CrossesChunkAndSegmentBoundariesWithoutReplacement() = runTest {
        for (boundary in listOf(8192, segmentBytes)) {
            for (glyph in listOf("🙂", "漢", "é")) {
                for (before in 1 until glyph.toByteArray().size) {
                    val text = "x".repeat(boundary - before) + glyph + "tail"
                    val file = temporary.newFile().apply { writeText(text + "\n") }
                    IndexedLogText.open(file).use { reader ->
                        assertEquals(text, reader.page(0).joinToString(""))
                        assertTrue(reader.page(0).all { it.toByteArray().size <= segmentBytes + 4 })
                    }
                }
            }
        }
    }

    @Test fun onlyCrImmediatelyBeforeLfIsStrippedIncludingAtBoundary() = runTest {
        for (text in listOf("x".repeat(segmentBytes - 1) + "\r🙂tail", "x".repeat(segmentBytes - 1) + "\r\r🙂tail", "x".repeat(segmentBytes) + "\rkeep\r")) {
            for (ending in listOf("", "\n", "\r\n")) {
                val file = temporary.newFile().apply { writeText(text + ending) }
                val expected = if (ending == "\n" && text.endsWith('\r')) text.dropLast(1) else text
                IndexedLogText.open(file).use { reader -> assertEquals(expected, reader.page(0).joinToString("")) }
            }
        }
    }

    @Test fun giantLogicalLineRecoversAllBytesWithBoundedPages() = runTest {
        val file = temporary.newFile()
        val block = "x".repeat(segmentBytes).toByteArray()
        file.outputStream().use { out -> repeat(34 * 16) { out.write(block) }; out.write("🙂end\n".toByteArray()) }
        IndexedLogText.open(file).use { reader ->
            var bytes = 0L
            var last = ""
            for (first in 0 until reader.lineCount step 32) {
                val page = reader.page(first)
                assertTrue(page.size <= 32)
                page.forEach { row ->
                    val encoded = row.toByteArray()
                    assertTrue(encoded.size <= segmentBytes + 4)
                    assertFalse(row.contains('\uFFFD'))
                    bytes += encoded.size
                    last = row
                }
            }
            assertEquals(file.length() - 1, bytes)
            assertTrue(last.endsWith("🙂end"))
            assertEquals(emptyList<String>(), reader.page(reader.lineCount))
            assertThrows(IllegalArgumentException::class.java) { reader.page(-1) }
            assertThrows(IllegalArgumentException::class.java) { reader.page(0, -1) }
            assertThrows(IllegalArgumentException::class.java) { reader.page(0, 33) }
        }
    }

    @Test fun malformedBytesUseReplacementAndContinuationRunsStayBounded() = runTest {
        val invalid = temporary.newFile().apply { writeBytes(byteArrayOf(0xC3.toByte(), 0x28)) }
        IndexedLogText.open(invalid).use { assertEquals(listOf("�("), it.page(0)) }
        val run = temporary.newFile().apply { writeBytes(ByteArray(segmentBytes * 3) { 0x80.toByte() }) }
        IndexedLogText.open(run).use { reader ->
            val rows = reader.page(0)
            assertTrue(rows.size >= 3)
            assertEquals(segmentBytes * 3, rows.sumOf { it.length })
            assertTrue(rows.all { it.length <= segmentBytes + 4 })
        }
    }

    @Test fun snapshotIgnoresAppendsUntilReopenAndOpenDeletedFileFinishes() = runTest {
        val file = temporary.newFile().apply { writeText("first\n") }
        IndexedLogText.open(file).use { reader ->
            file.appendText("second\n")
            assertEquals(listOf("first"), reader.page(0))
        }
        IndexedLogText.open(file).use { reader ->
            assertTrue(file.delete())
            assertEquals(listOf("first", "second"), reader.page(0))
        }
    }

    @Test fun truncationThrowsAndClosedReaderRejectsReads() = runTest {
        val file = temporary.newFile().apply { writeText("first\nsecond\n") }
        val reader = IndexedLogText.open(file)
        RandomAccessFile(file, "rw").use { it.setLength(1) }
        assertThrows(EOFException::class.java) { reader.page(0) }
        reader.close(); reader.close()
        assertThrows(IllegalStateException::class.java) { reader.page(0) }
    }

    @Test fun cancellationAfterDescriptorOpenedClosesIt() = runTest {
        val file = temporary.newFile().apply { writeText("content\n") }
        var opened: RandomAccessFile? = null
        val task = launch {
            val job = currentCoroutineContext().job
            try {
                IndexedLogText.open(file, openFile = {
                    RandomAccessFile(it, "r").also { handle -> opened = handle; job.cancel() }
                })
                fail("Cancelled indexing returned a reader")
            } catch (_: CancellationException) { }
        }
        task.join()
        assertNotNull(opened)
        assertFalse(opened!!.fd.valid())
    }
}
