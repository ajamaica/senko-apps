package com.usesenko.app.sandbox

import org.junit.Assert.*
import org.junit.Test
import java.io.IOException
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicReference
import kotlin.concurrent.thread

class RustRuntimeProcessTest {
    private class Backend(val mode: String = "echo", val failClose: Boolean = false, val failCheckpoint: Boolean = false) : RustRuntimeTransport {
        private val input = ArrayDeque<Byte>()
        private val output = ArrayDeque<Byte>()
        private var eof = false
        private var cancelled = false
        private var announced = false
        private var completed: Int? = null
        @Volatile var closes = 0
        @Volatile var renewals = 0
        val checkpointed = CountDownLatch(1)
        private fun reply(status: Int = 0, code: Int = 0, value: Long = 0, out: ByteArray = byteArrayOf(), err: ByteArray = byteArrayOf(), message: String = "") =
            RustRuntimeReply(status, code, 1, value, out.size, err.size, out + err + message.toByteArray())
        @Synchronized override fun step(): RustRuntimeReply {
            if (cancelled) return reply(4)
            if (mode == "failure") return reply(3, out = "prior output\n".toByteArray(), err = "prior error\n".toByteArray(), message = "backend failed")
            if (mode == "flood") return reply(out = ByteArray(65536) { 42 })
            if (mode == "echo") repeat(minOf(32, input.size)) { output.addLast(input.removeFirst()) }
            if (output.isNotEmpty()) return reply(out = ByteArray(minOf(32, output.size)) { output.removeFirst() })
            if (completed != null) return reply(2, completed!!)
            if (mode == "echo" && eof && input.isEmpty()) return reply(2)
            return reply(1)
        }
        @Synchronized override fun write(bytes: ByteArray): Int {
            val count = minOf(bytes.size, 64 - input.size)
            repeat(count) { input.addLast(bytes[it]) }; return count
        }
        @Synchronized override fun endInput() { eof = true }
        override fun resize(columns: Int, rows: Int) {}
        override fun renewBudget() { renewals++ }
        override fun checkpoint() {
            checkpointed.countDown()
            if (failCheckpoint) throw IOException("store full")
        }
        override fun refreshMounts() {}
        @Synchronized override fun cancel() { cancelled = true }
        @Synchronized override fun nextNativeRequest(): RustNativeRequest? {
            if (mode != "native" || announced || cancelled) return null
            announced = true
            return RustNativeRequest(1, 2, "trusted", listOf("forged"), listOf("SENKO_CHAT_SESSION_ID=forged"), "/")
        }
        @Synchronized override fun readNativeInput(job: Long, maximum: Int): RustRuntimeReply {
            if (cancelled || completed != null) return reply(4)
            if (input.isEmpty()) return reply(if (eof) 0 else 1)
            return reply(out = ByteArray(minOf(input.size, maximum, 32)) { input.removeFirst() })
        }
        @Synchronized override fun writeNativeOutput(job: Long, descriptor: Int, bytes: ByteArray): RustRuntimeReply {
            if (cancelled || completed != null) return reply(4)
            if (output.size >= 64) return reply(1)
            val count = minOf(bytes.size, 7, 64 - output.size)
            repeat(count) { output.addLast(bytes[it]) }
            return reply(value = count.toLong())
        }
        override fun nativePath(job: Long, path: String, write: Boolean): String = throw IOException("No files in test backend")
        @Synchronized override fun abortNative(job: Long, exitCode: Int): Boolean { completed = exitCode; return !cancelled }
        @Synchronized override fun completeNative(job: Long, exitCode: Int): Boolean { completed = exitCode; return !cancelled }
        @Synchronized override fun nativeState(job: Long): RustNativeState = if (cancelled || completed != null) RustNativeState.FINISHED else RustNativeState.RUNNING
        override fun close() { closes++; if (failClose) throw IOException("checkpoint full") }
    }
    private fun process(backend: Backend, handler: RustRuntimeHandler = RustRuntimeHandler { _, _ -> 0 }) =
        RustRuntimeProcess(backend, handler, closeFailure = { _, failure -> throw AssertionError(failure) })

    @Test(timeout = 10000) fun idle_shell_checkpoints_and_stops_on_save_failure() {
        val backend = Backend(failCheckpoint = true)
        val shell = RustRuntimeProcess(backend, RustRuntimeHandler { _, _ -> 0 }, renewableBudget = true, closeFailure = { _, _ -> })
        try {
            assertTrue(backend.checkpointed.await(5, TimeUnit.SECONDS))
            assertTrue(shell.waitFor(2, TimeUnit.SECONDS))
            assertEquals(125, shell.exitValue())
            assertTrue(shell.errorStream.bufferedReader().readText().contains("store full"))
        } finally { shell.destroyForcibly() }
    }

    @Test(timeout = 15000) fun streams_preserve_binary_data_and_partial_writes_until_eof() {
        val backend = Backend()
        val process = process(backend)
        val payload = ByteArray(100_000) { (it * 17).toByte() }
        val writerFailure = AtomicReference<Throwable?>()
        val writer = thread {
            try { process.outputStream.write(payload); process.outputStream.close() } catch (failure: Throwable) { writerFailure.set(failure) }
        }
        assertArrayEquals(payload, process.inputStream.readBytes())
        writer.join(2000)
        assertFalse(writer.isAlive); assertNull(writerFailure.get())
        assertEquals(0, process.waitFor())
        assertFalse(process.isAlive); assertEquals(1, backend.closes); assertEquals(0, backend.renewals)
    }
    @Test(timeout = 15000) fun native_input_output_and_backpressure_run_outside_guest_loop() {
        val backend = Backend("native")
        val process = process(backend, RustRuntimeHandler { request, job ->
            assertEquals("trusted", request.handler)
            job.stdin.copyTo(job.stdout, 97)
            7
        })
        val payload = ByteArray(8192) { (it * 23).toByte() }
        val writer = thread { process.outputStream.write(payload); process.outputStream.close() }
        assertArrayEquals(payload, process.inputStream.readBytes())
        writer.join(2000)
        assertEquals(7, process.waitFor())
        assertEquals(1, backend.closes)
    }
    @Test(timeout = 5000) fun renewal_is_opt_in_and_only_follows_successful_drained_slices() {
        val finite = Backend("failure")
        val failed = RustRuntimeProcess(finite, RustRuntimeHandler { _, _ -> 0 }, renewableBudget = true, closeFailure = { _, _ -> })
        assertEquals(125, failed.waitFor()); assertEquals(0, finite.renewals)
        val backend = Backend()
        val shell = RustRuntimeProcess(backend, RustRuntimeHandler { _, _ -> 0 }, renewableBudget = true, closeFailure = { _, _ -> })
        shell.outputStream.write("ready".toByteArray())
        assertEquals("ready", String(ByteArray(5).also { bytes ->
            var used = 0
            while (used < bytes.size) used += shell.inputStream.read(bytes, used, bytes.size - used)
        }))
        shell.outputStream.close()
        assertEquals(0, shell.waitFor()); assertTrue(backend.renewals > 0)
    }
    @Test(timeout = 5000) fun destroying_a_process_unblocks_a_full_output_pipe() {
        val backend = Backend("flood")
        val process = process(backend)
        val deadline = System.nanoTime() + TimeUnit.SECONDS.toNanos(2)
        while (process.inputStream.available() < 1 shl 20 && System.nanoTime() < deadline) Thread.sleep(1)
        assertEquals(1 shl 20, process.inputStream.available())
        process.destroy()
        assertTrue(process.waitFor(2, TimeUnit.SECONDS)); assertEquals(130, process.exitValue())
        assertEquals(1, backend.closes)
    }
    @Test(timeout = 5000) fun cancellation_interrupts_a_native_handler_waiting_for_input() {
        val started = CountDownLatch(1); val stopped = CountDownLatch(1)
        val backend = Backend("native")
        val process = process(backend, RustRuntimeHandler { _, job ->
            started.countDown()
            try { job.stdin.read(); 0 } finally { stopped.countDown() }
        })
        assertTrue(started.await(2, TimeUnit.SECONDS))
        process.destroy()
        assertTrue(process.waitFor(2, TimeUnit.SECONDS)); assertTrue(stopped.await(2, TimeUnit.SECONDS))
        assertEquals(130, process.exitValue())
    }
    @Test(timeout = 5000) fun backend_failure_preserves_both_streams_and_reports_failure() {
        val process = process(Backend("failure"))
        assertEquals("prior output\n", process.inputStream.readBytes().toString(Charsets.UTF_8))
        assertEquals("prior error\nbackend failed\n", process.errorStream.readBytes().toString(Charsets.UTF_8))
        assertEquals(125, process.waitFor())
    }
    @Test(timeout = 5000) fun failed_checkpoint_is_retained_by_owner_and_not_reported_as_success() {
        val backend = Backend(failClose = true)
        val retained = AtomicReference<RustRuntimeTransport?>()
        val process = RustRuntimeProcess(backend, RustRuntimeHandler { _, _ -> 0 }, closeFailure = { session, failure ->
            assertEquals("checkpoint full", failure.message); retained.set(session)
        })
        process.outputStream.close()
        assertEquals(125, process.waitFor())
        assertSame(backend, retained.get())
    }
}
