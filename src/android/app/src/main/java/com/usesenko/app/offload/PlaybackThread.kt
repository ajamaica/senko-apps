package com.usesenko.app.offload

import android.os.Handler
import android.os.HandlerThread
import android.os.Looper
import java.util.concurrent.CompletableFuture
import java.util.concurrent.ExecutionException
import java.util.concurrent.Future
import java.util.concurrent.FutureTask

/** MediaPlayer and its callbacks share a single Looper for the process lifetime. */
internal object PlaybackThread {
    private val startup by lazy {
        val ready = CompletableFuture<Handler>()
        object : HandlerThread("SenkoMediaPlayback") {
            override fun onLooperPrepared() {
                ready.complete(Handler(requireNotNull(Looper.myLooper())))
            }
        }.apply {
            isDaemon = true
            uncaughtExceptionHandler = Thread.UncaughtExceptionHandler { _, failure ->
                ready.completeExceptionally(failure)
            }
            start()
        }
        ready
    }

    fun <T> call(operation: () -> T): T {
        var interrupted = false
        fun <R> await(task: Future<R>): R {
            while (true) {
                try { return task.get() }
                catch (_: InterruptedException) { interrupted = true }
                catch (error: ExecutionException) { throw (error.cause ?: error) }
            }
        }
        try {
            // Older HandlerThread.getLooper() consumes interrupts while waiting for startup.
            val queue = await(startup)
            if (Looper.myLooper() === queue.looper) return operation()
            val task = FutureTask(operation)
            check(queue.post(task)) { "Playback thread is unavailable" }
            return await(task)
        } finally {
            if (interrupted) Thread.currentThread().interrupt()
        }
    }
}
