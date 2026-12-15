package com.usesenko.app.logging

import android.os.Process
import android.util.Log
import kotlin.concurrent.thread

/** Each reader owns its process; a stopped reader cannot publish into a new run. */
internal class LogcatTailer(private val sink: (String) -> Unit) {
    private val lock = Any()
    private var active: java.lang.Process? = null

    fun start() = synchronized(lock) {
        if (active != null) return@synchronized
        val process = try {
            ProcessBuilder("logcat", "-v", "time", "-T", "1", "--pid=${Process.myPid()}",
                "View:S", "ViewRootImpl:S", "BLASTBufferQueue_Java:S", "*:V")
                .redirectErrorStream(true).start()
        } catch (failure: Exception) {
            Log.w("LogcatTailer", "Failed to spawn logcat: ${failure.message}")
            return@synchronized
        }
        active = process
        thread(name = "LogcatTailer", isDaemon = true) {
            try {
                process.inputStream.bufferedReader().use { reader ->
                    while (true) {
                        val line = reader.readLine() ?: break
                        synchronized(lock) {
                            if (active !== process) return@thread
                            runCatching { sink(line) }
                        }
                    }
                }
            } catch (failure: Exception) {
                synchronized(lock) {
                    if (active === process) Log.w("LogcatTailer", "Logcat read failed: ${failure.message}")
                }
            }
        }
        Unit
    }

    fun stop() {
        val process = synchronized(lock) { active.also { active = null } } ?: return
        // Destroy before closing: closing a BufferedReader can wait for its blocking read.
        runCatching { process.destroy() }
    }
}
