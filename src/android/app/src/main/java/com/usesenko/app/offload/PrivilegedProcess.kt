package com.usesenko.app.offload

import java.io.InputStream
import rikka.shizuku.ShizukuRemoteProcess
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicReference

/** Drain both pipes independently; incomplete reads must never look like complete output. */
internal object PrivilegedProcess {
    private class Reader(val label: String, open: () -> InputStream) {
        private val text = StringBuilder()
        val failure = AtomicReference<String?>(null)
        @Volatile private var input: InputStream? = null
        val thread = Thread({
            try {
                open().also { input = it }.use { stream ->
                    stream.bufferedReader(Charsets.UTF_8).use { reader ->
                        while (true) {
                            val line = reader.readLine() ?: break
                            synchronized(text) { text.append(line).append('\n') }
                        }
                    }
                }
            } catch (error: Throwable) {
                failure.compareAndSet(null, error.message ?: error.javaClass.simpleName)
            }
        }, "senko-privileged-$label").apply { isDaemon = true; start() }

        fun text(): String = synchronized(text) { text.toString().trimEnd('\n') }

        fun closePending(): Boolean {
            if (!thread.isAlive) return false
            failure.compareAndSet(null, "output stream did not close after process completion")
            thread.interrupt()
            runCatching { input?.close() }
            return true
        }
    }

    fun collect(process: Process, timeoutMs: Long): ShizukuManager.ProcessResult {
        val readers = listOf(Reader("stdout") { process.inputStream }, Reader("stderr") { process.errorStream })
        var timedOut = false
        var waitFailure: Throwable? = null
        var interrupted = false
        try {
            try {
                if (Thread.interrupted()) throw InterruptedException("caller interrupted")
                // The SDK has a Binder-aware timed wait. Process.waitFor(timeout, unit)
                // polls exitValue locally and cannot handle its remote exception shape.
                timedOut = !(if (process is ShizukuRemoteProcess) {
                    process.waitForTimeout(timeoutMs, TimeUnit.MILLISECONDS)
                } else process.waitFor(timeoutMs, TimeUnit.MILLISECONDS))
                if (Thread.interrupted()) throw InterruptedException("caller interrupted")
                if (timedOut) runCatching { process.destroy() }
            } catch (error: Throwable) {
                waitFailure = error
                interrupted = error is InterruptedException
                runCatching { process.destroy() }
            }
            for (reader in readers) {
                try { reader.thread.join(2000) }
                catch (error: InterruptedException) {
                    interrupted = true
                    if (waitFailure == null) waitFailure = error
                }
            }
            val pending = readers.filter { it.closePending() }
            for (reader in pending) {
                try { reader.thread.join(200) }
                catch (error: InterruptedException) { interrupted = true }
            }
            var code = when {
                waitFailure != null -> 1
                timedOut -> 124
                else -> runCatching { process.exitValue() }.getOrDefault(-1)
            }
            val stdout = if (waitFailure == null) readers[0].text() else ""
            var stderr = if (waitFailure == null) readers[1].text() else "waitFor failed: ${waitFailure.message}"
            val errors = readers.mapNotNull { reader -> reader.failure.get()?.let { "${reader.label} read failed: $it" } }
            if (errors.isNotEmpty()) {
                if (code == 0) code = 1
                stderr = (listOf(stderr).filter { it.isNotEmpty() } + errors).joinToString("\n")
            }
            return ShizukuManager.ProcessResult(code, stdout, stderr)
        } finally {
            if (interrupted) Thread.currentThread().interrupt()
        }
    }
}
