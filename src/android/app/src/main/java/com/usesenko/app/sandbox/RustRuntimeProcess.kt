package com.usesenko.app.sandbox

import java.io.IOException
import java.io.InputStream
import java.io.InterruptedIOException
import java.io.OutputStream
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.CountDownLatch
import java.util.concurrent.Executors
import java.util.concurrent.FutureTask
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicBoolean
import kotlin.concurrent.thread

/** Host native work runs outside the interpreter worker. The owner supplies trusted
 * session/run identity through this callback; guest environment is never authority. */
fun interface RustRuntimeHandler {
    fun execute(request: RustNativeRequest, job: RustRuntimeJob): Int
}

class RustRuntimeJob internal constructor(
    private val runtime: RustRuntimeTransport,
    val request: RustNativeRequest,
) {
    fun checkActive() {
        while (true) {
            if (Thread.currentThread().isInterrupted) throw InterruptedIOException("Native command interrupted")
            when (runtime.nativeState(request.id)) {
                RustNativeState.FINISHED -> throw InterruptedIOException("Native command ended")
                RustNativeState.RUNNING -> return
                RustNativeState.STOPPED -> Thread.sleep(2)
            }
        }
    }
    /** The guest ended this native command (stopped run, killed command): its work should stop. */
    val isEnded: Boolean get() = runtime.nativeState(request.id) == RustNativeState.FINISHED
    fun file(path: String, write: Boolean = false): java.io.File {
        checkActive()
        return java.io.File(runtime.nativePath(request.id, path, write))
    }
    val stdin: InputStream = object : InputStream() {
        override fun read(): Int = ByteArray(1).let { if (read(it, 0, 1) < 0) -1 else it[0].toInt() and 255 }
        override fun read(bytes: ByteArray, offset: Int, length: Int): Int {
            require(offset >= 0 && length >= 0 && offset <= bytes.size - length)
            if (length == 0) return 0
            while (true) {
                checkActive()
                val reply = runtime.readNativeInput(request.id, minOf(length, 65536))
                when (reply.status) {
                    0 -> {
                        val data = reply.stdout
                        if (data.isEmpty()) return -1
                        data.copyInto(bytes, offset)
                        return data.size
                    }
                    1 -> Thread.sleep(2)
                    else -> throw IOException(reply.error.ifEmpty { "Native input closed" })
                }
            }
        }
    }
    val stdout: OutputStream = output(1)
    val stderr: OutputStream = output(2)
    private fun output(descriptor: Int): OutputStream = object : OutputStream() {
        override fun write(value: Int) = write(byteArrayOf(value.toByte()))
        override fun write(bytes: ByteArray, offset: Int, length: Int) {
            require(offset >= 0 && length >= 0 && offset <= bytes.size - length)
            var position = offset
            while (position < offset + length) {
                checkActive()
                val packet = bytes.copyOfRange(position, minOf(position + 65527, offset + length))
                val reply = runtime.writeNativeOutput(request.id, descriptor, packet)
                when (reply.status) {
                    0 -> {
                        check(reply.value in 1..packet.size.toLong()) { "Invalid native output count" }
                        position += reply.value.toInt()
                    }
                    1 -> Thread.sleep(2)
                    else -> throw IOException(reply.error.ifEmpty { "Native output closed" })
                }
            }
        }
    }
}

/** Process-shaped adapter for existing persistent shell and command readers.
 * Construct on a worker. Both input and output are bounded; callers must consume
 * stdout/stderr while waiting, as with an ordinary OS process. */
class RustRuntimeProcess(
    private val runtime: RustRuntimeTransport,
    private val handler: RustRuntimeHandler,
    private val mergeError: Boolean = false,
    private val renewableBudget: Boolean = false,
    private val closeFailure: (RustRuntimeTransport, Throwable) -> Unit,
    private val onClosed: (RustRuntimeTransport) -> Unit = {},
) : Process() {
    private val input = RuntimeBytePipe(65536)
    private val output = RuntimeBytePipe(1 shl 20)
    private val error = RuntimeBytePipe(1 shl 20)
    private val cancelled = AtomicBoolean(false)
    private val finished = CountDownLatch(1)
    private val jobs = ConcurrentHashMap<Long, FutureTask<Unit>>()
    private val nativeWorkers = Executors.newFixedThreadPool(32) { runnable ->
        Thread(runnable, "senko-native-command").apply { isDaemon = true }
    }
    @Volatile private var exitStatus = 125
    private val runner = thread(name = "senko-guest-process", isDaemon = true) { runGuest() }

    override fun getOutputStream(): OutputStream = input.sink
    override fun getInputStream(): InputStream = output.source
    override fun getErrorStream(): InputStream = error.source
    override fun isAlive(): Boolean = finished.count != 0L
    override fun waitFor(): Int { finished.await(); return exitStatus }
    override fun waitFor(timeout: Long, unit: TimeUnit): Boolean = finished.await(timeout, unit)
    override fun exitValue(): Int {
        if (isAlive) throw IllegalThreadStateException("Rust guest is still running")
        return exitStatus
    }
    override fun destroy() {
        if (cancelled.compareAndSet(false, true)) {
            runtime.cancel()
            input.source.close()
            output.finish()
            error.finish()
            jobs.values.forEach { it.cancel(true) }
        }
    }
    override fun destroyForcibly(): Process { destroy(); return this }
    fun resize(columns: Int, rows: Int) = runtime.resize(columns, rows)
    fun checkpoint() = runtime.checkpoint()
    fun refreshMounts() = runtime.refreshMounts()

    private fun runGuest() {
        var pending = byteArrayOf()
        var sent = 0
        var eof = false
        var lastJobCheck = 0L
        var lastCheckpoint = System.nanoTime()
        try {
            while (!cancelled.get()) {
                if (sent == pending.size) { pending = input.takeAvailable(65536); sent = 0 }
                if (sent < pending.size) sent += runtime.write(pending.copyOfRange(sent, pending.size))
                if (!eof && sent == pending.size && input.ended()) { runtime.endInput(); eof = true }
                val reply = runtime.step()
                if (reply.stdoutLength > 0) output.sink.write(reply.stdout)
                if (reply.stderrLength > 0) (if (mergeError) output else error).sink.write(reply.stderr)
                if (reply.status >= 2) {
                    if (reply.error.isNotEmpty()) (if (mergeError) output else error).sink.write((reply.error + "\n").toByteArray())
                    exitStatus = when (reply.status) { 2 -> reply.code; 4 -> 130; else -> 125 }
                    break
                }
                if (renewableBudget) runtime.renewBudget()
                while (true) {
                    val request = runtime.nextNativeRequest() ?: break
                    startNative(request)
                }
                val now = System.nanoTime()
                if (now - lastJobCheck >= TimeUnit.MILLISECONDS.toNanos(10)) {
                    for ((id, job) in jobs) {
                        if (job.isDone) jobs.remove(id, job)
                        else if (runtime.nativeState(id) == RustNativeState.FINISHED) job.cancel(true)
                    }
                    lastJobCheck = now
                }
                if (renewableBudget && now - lastCheckpoint >= TimeUnit.SECONDS.toNanos(2)) {
                    runtime.checkpoint()
                    lastCheckpoint = now
                }
                if (reply.status == 1) Thread.sleep(2)
            }
            if (cancelled.get()) exitStatus = 130
        } catch (failure: Exception) {
            exitStatus = if (cancelled.get()) 130 else 125
            if (!cancelled.get()) runCatching {
                (if (mergeError) output else error).sink.write(("Runtime error: ${failure.message}\n").toByteArray())
            }
        } finally {
            runtime.cancel()
            jobs.values.forEach { it.cancel(true) }
            nativeWorkers.shutdownNow()
            input.source.close()
            // Keep a failed checkpoint's session reachable so the owner can retry close.
            try { runtime.close(); onClosed(runtime) } catch (failure: Exception) {
                exitStatus = 125
                runCatching { closeFailure(runtime, failure) }
            }
            output.finish(); error.finish()
            finished.countDown()
        }
    }
    private fun startNative(request: RustNativeRequest) {
        val task = FutureTask<Unit> {
            val job = RustRuntimeJob(runtime, request)
            try {
                job.checkActive()
                val status = handler.execute(request, job)
                require(status in 0..255) { "Invalid native exit status" }
                job.checkActive()
                runtime.completeNative(request.id, status)
            } catch (failure: Exception) {
                if (failure !is InterruptedException && failure !is InterruptedIOException && !Thread.currentThread().isInterrupted) {
                    runCatching { job.stderr.write(("Native command failed: ${failure.message}\n").toByteArray()) }
                }
                runCatching { runtime.abortNative(request.id, if (Thread.currentThread().isInterrupted) 130 else 125) }
            }
        }
        jobs[request.id] = task
        nativeWorkers.execute(task)
    }
}

/** A bounded byte stream with independent producer EOF and consumer close. */
internal class RuntimeBytePipe(capacity: Int) {
    init { require(capacity > 0) }
    private val monitor = Object()
    private val bytes = ByteArray(capacity)
    private var head = 0
    private var size = 0
    private var producerClosed = false
    private var consumerClosed = false
    val source: InputStream = object : InputStream() {
        override fun read(): Int = ByteArray(1).let { if (read(it, 0, 1) < 0) -1 else it[0].toInt() and 255 }
        override fun read(destination: ByteArray, offset: Int, length: Int): Int = synchronized(monitor) {
            require(offset >= 0 && length >= 0 && offset <= destination.size - length)
            if (length == 0) return@synchronized 0
            while (size == 0 && !producerClosed && !consumerClosed) monitor.wait()
            if (consumerClosed) throw IOException("Stream reader closed")
            if (size == 0) return@synchronized -1
            consume(destination, offset, minOf(length, size))
        }
        override fun available(): Int = synchronized(monitor) { size }
        override fun close() = synchronized(monitor) { consumerClosed = true; monitor.notifyAll() }
    }
    val sink: OutputStream = object : OutputStream() {
        override fun write(value: Int) = write(byteArrayOf(value.toByte()))
        override fun write(source: ByteArray, offset: Int, length: Int) = synchronized(monitor) {
            require(offset >= 0 && length >= 0 && offset <= source.size - length)
            var position = offset
            while (position < offset + length) {
                while (size == bytes.size && !producerClosed && !consumerClosed) monitor.wait()
                if (producerClosed || consumerClosed) throw IOException("Stream writer closed")
                val tail = (head + size) % bytes.size
                val count = minOf(offset + length - position, bytes.size - size, bytes.size - tail)
                source.copyInto(bytes, tail, position, position + count)
                size += count; position += count
                monitor.notifyAll()
            }
        }
        override fun close() = finish()
    }
    fun finish() = synchronized(monitor) { producerClosed = true; monitor.notifyAll() }
    fun ended(): Boolean = synchronized(monitor) { producerClosed && size == 0 }
    fun takeAvailable(maximum: Int): ByteArray = synchronized(monitor) {
        if (consumerClosed) throw IOException("Stream reader closed")
        ByteArray(minOf(maximum, size)).also { consume(it, 0, it.size) }
    }
    private fun consume(destination: ByteArray, offset: Int, count: Int): Int {
        val first = minOf(count, bytes.size - head)
        bytes.copyInto(destination, offset, head, head + first)
        if (first < count) bytes.copyInto(destination, offset + first, 0, count - first)
        head = (head + count) % bytes.size; size -= count
        monitor.notifyAll(); return count
    }
}
