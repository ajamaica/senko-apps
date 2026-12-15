package com.usesenko.app.ui.settings

import java.io.Closeable
import java.io.EOFException
import java.io.File
import java.io.RandomAccessFile
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.ensureActive

/** A fixed-length file snapshot. Call open, page, and close on IO, never during composition. */
internal class IndexedLogText private constructor(
    private val file: RandomAccessFile,
    private val snapshotLength: Long,
    private val ranges: LongArray,
) : Closeable {
    val lineCount: Int get() = ranges.size / 2
    private var closed = false

    @Synchronized
    fun page(first: Int, count: Int = PAGE_ROWS): List<String> {
        check(!closed) { "Log reader is closed" }
        require(first >= 0 && count in 0..PAGE_ROWS)
        if (file.length() < snapshotLength) throw EOFException("Log changed while reading")
        val end = minOf(lineCount.toLong(), first.toLong() + count).toInt()
        return (first until end).map { row ->
            val start = ranges[row * 2]
            val length = (ranges[row * 2 + 1] - start).toInt()
            check(length in 0..SEGMENT_BYTES + 4)
            val bytes = ByteArray(length)
            file.seek(start)
            file.readFully(bytes)
            String(bytes, Charsets.UTF_8)
        }
    }

    @Synchronized
    override fun close() {
        if (!closed) {
            closed = true
            file.close()
        }
    }

    companion object {
        const val SEGMENT_BYTES = 64 * 1024
        const val PAGE_ROWS = 32

        suspend fun open(
            path: File,
            openFile: (File) -> RandomAccessFile = { RandomAccessFile(it, "r") },
        ): IndexedLogText {
            val owner = currentCoroutineContext()
            val file = openFile(path)
            try {
                owner.ensureActive()
                val snapshotLength = file.length()
                var ranges = LongArray(1024)
                var used = 0
                fun append(start: Long, end: Long) {
                    if (used + 2 > ranges.size) ranges = ranges.copyOf(ranges.size * 2)
                    ranges[used++] = start
                    ranges[used++] = end
                }
                val buffer = ByteArray(SEGMENT_BYTES)
                var position = 0L
                var start = 0L
                var logicalStart = 0L
                var previous = -1
                while (position < snapshotLength) {
                    owner.ensureActive()
                    val read = file.read(buffer, 0, minOf(buffer.size.toLong(), snapshotLength - position).toInt())
                    if (read < 0) throw EOFException("Log changed while indexing")
                    for (index in 0 until read) {
                        val byte = buffer[index].toInt() and 255
                        val cursor = position + index
                        // Terminators take precedence over segmentation, including an exact 64 KiB line.
                        if (byte == 10) {
                            val end = cursor - if (previous == 13) 1 else 0
                            if (end > start || start == logicalStart) append(start, end)
                            start = cursor + 1
                            logicalStart = start
                        } else {
                            val span = cursor - start
                            val continuation = byte and 0xC0 == 0x80
                            // Valid UTF-8 may extend a range by at most three bytes. Malformed
                            // continuation runs must still stop, and CR is special only before LF.
                            if (span >= SEGMENT_BYTES && (!continuation || span >= SEGMENT_BYTES + 4)) {
                                append(start, cursor)
                                start = cursor
                            }
                        }
                        previous = byte
                    }
                    position += read
                }
                owner.ensureActive()
                if (start < snapshotLength) append(start, snapshotLength)
                return IndexedLogText(file, snapshotLength, ranges.copyOf(used))
            } catch (error: Throwable) {
                runCatching { file.close() }
                throw error
            }
        }
    }
}
