package com.usesenko.app.sandbox

import java.io.IOException
import java.io.InputStreamReader
import java.nio.charset.StandardCharsets
import java.util.concurrent.TimeUnit

/**
 * Runs one process to completion with a hard timeout.
 *
 * Output is read on its own thread, so a read that never reaches EOF (a hung command, or a
 * background child that keeps stdout open) can't hold the caller past [run]'s timeout.
 * Stdin is closed at once, so a command that reads it sees EOF instead of waiting.
 */
internal object OneShotProcess {
    private const val OUTPUT_CAP = 1_000_000
    /** How long to wait for the output reader after the process exits or is killed. */
    private const val READER_GRACE_MS = 1_000L

    data class Result(val output: String, val exitCode: Int, val timedOut: Boolean)

    /**
     * Blocking. Interrupting the calling thread kills the process and rethrows.
     *
     * @param killTree kills the process and everything it started.
     * @param onChunk called on the reader thread with each chunk of output.
     */
    fun run(
        builder: ProcessBuilder,
        timeoutMs: Long,
        killTree: (Process) -> Unit,
        onStart: (Process) -> Unit = {},
        onChunk: ((CharArray, Int) -> Unit)? = null,
    ): Result {
        return run(builder.start(), timeoutMs, killTree, onStart, onChunk)
    }

    /** Same bounded reader and timeout policy for an in-process Rust guest. */
    fun run(
        process: Process,
        timeoutMs: Long,
        killTree: (Process) -> Unit,
        onStart: (Process) -> Unit = {},
        onChunk: ((CharArray, Int) -> Unit)? = null,
    ): Result {
        onStart(process)
        val output = StringBuffer()
        val reader = Thread({
            try {
                InputStreamReader(process.inputStream, StandardCharsets.UTF_8).use { r ->
                    val buf = CharArray(4096)
                    while (true) {
                        val n = r.read(buf)
                        if (n < 0) break
                        if (output.length < OUTPUT_CAP) output.append(buf, 0, minOf(n, OUTPUT_CAP - output.length))
                        onChunk?.invoke(buf, n)
                    }
                }
            } catch (_: IOException) {
                // Stream closed after a kill.
            }
        }, "OneShotProcess-reader").apply { isDaemon = true; start() }
        try { process.outputStream.close() } catch (_: IOException) {}

        var timedOut = false
        try {
            if (!process.waitFor(timeoutMs, TimeUnit.MILLISECONDS)) {
                timedOut = true
                killTree(process)
                process.waitFor(READER_GRACE_MS, TimeUnit.MILLISECONDS)
            }
            reader.join(READER_GRACE_MS)
            if (reader.isAlive) {
                // Something the command started still holds stdout open: kill it and stop reading.
                killTree(process)
                try { process.inputStream.close() } catch (_: IOException) {}
                reader.join(READER_GRACE_MS)
            }
        } catch (e: InterruptedException) {
            killTree(process)
            throw e
        }
        val exit = if (timedOut) 124 else runCatching { process.exitValue() }.getOrDefault(-1)
        return Result(output.toString(), exit, timedOut)
    }
}
