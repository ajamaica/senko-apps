package com.usesenko.app.diagnostics

import android.content.Context
import android.os.Handler
import android.os.Looper
import android.util.Log
import java.io.File
import java.io.FileWriter
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale
import java.util.concurrent.atomic.AtomicLong
import kotlin.concurrent.thread
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow

/** A process-wide heartbeat, with persistent recovery state for the next launch. */
object HangDetector {
    private const val TAG = "HangDetector"
    private val stateLock = Any()
    private var context: Context? = null
    private val heartbeat = AtomicLong()
    private val breaker = MutableStateFlow(false)
    val renderBreakerActive: StateFlow<Boolean> = breaker.asStateFlow()

    fun start(context: Context): Unit = synchronized(stateLock) {
        if (this.context != null) return@synchronized
        val app = context.applicationContext
        this.context = app
        if (currentHangCount(app) >= 2) {
            breaker.value = true
            Log.w(TAG, "render breaker seeded ACTIVE from persisted hang count")
        }
        heartbeat.set(System.currentTimeMillis())
        val handler = Handler(Looper.getMainLooper())
        handler.postDelayed(object : Runnable {
            override fun run() {
                heartbeat.set(System.currentTimeMillis())
                handler.postDelayed(this, 1000)
            }
        }, 1000)
        thread(name = "HangDetector-watch") { watch(app) }
        Log.i(TAG, "[T-HANG-DIAG] HangDetector started: threshold=3000ms interval=1000ms limit=3")
    }

    fun currentHangCount(context: Context): Int = preferences(context).getInt("hang_count", 0)
    fun shouldForceHomeOnLaunch(context: Context): Boolean = currentHangCount(context) >= 3

    fun markHealthyTick(): Unit = synchronized(stateLock) {
        val app = context ?: return@synchronized
        val prefs = preferences(app)
        if (prefs.getInt("hang_count", 0) == 0) return@synchronized
        if (System.currentTimeMillis() - prefs.getLong("last_hang_at_ms", 0) < 10_000) return@synchronized
        prefs.edit().putInt("hang_count", 0).putLong("last_hang_at_ms", 0).apply()
        breaker.value = false
        Log.i(TAG, "hang count reset after quiet period")
    }

    private fun preferences(context: Context) = context.getSharedPreferences("hang_detector_prefs", Context.MODE_PRIVATE)

    private fun watch(app: Context) {
        var stalled = false
        var lastDuration = 0L
        var sampledAt = 0L
        var escalation = 0
        while (true) {
            try { Thread.sleep(500) } catch (_: InterruptedException) { return }
            val now = System.currentTimeMillis()
            val duration = now - heartbeat.get()
            if (duration < 3000) {
                if (stalled) report(app, now, lastDuration, "post-recovery", escalation)
                stalled = false
                continue
            }
            lastDuration = duration
            if (!stalled) {
                stalled = true
                escalation = 0
                sampledAt = now
                synchronized(stateLock) {
                    val prefs = preferences(app)
                    val count = (prefs.getInt("hang_count", 0).toLong() + 1).coerceAtMost(Int.MAX_VALUE.toLong()).toInt()
                    prefs.edit().putInt("hang_count", count).putLong("last_hang_at_ms", now).apply()
                    if (count >= 2 && !breaker.value) {
                        breaker.value = true
                        Log.w(TAG, "render breaker TRIPPED at hang count=$count — streaming markdown degrades to plain text")
                    }
                    report(app, now, duration, "mid-hang", escalation)
                    Log.w(TAG, "hang detected duration=${duration}ms count=$count breakerActive=${count >= 3}")
                }
            } else if (now - sampledAt >= 3000) {
                sampledAt = now
                escalation++
                report(app, now, duration, "mid-hang", escalation)
            }
        }
    }

    private fun report(app: Context, now: Long, duration: Long, sample: String, escalation: Int) {
        try {
            val date = Date(now)
            val folder = File(app.filesDir, "logs")
            folder.mkdirs()
            val file = File(folder, "stall-${SimpleDateFormat("yyyy-MM-dd", Locale.US).format(date)}.log")
            val main = Looper.getMainLooper().thread
            val text = buildString {
                append("===== HANG @ ").append(SimpleDateFormat("HH:mm:ss.SSS", Locale.US).format(date))
                append(" (duration ~${duration}ms) sample=$sample escalation=$escalation =====\n")
                append("thread: ").append(main.name).append('\n')
                main.stackTrace.take(25).forEach { append("  at ").append(it).append('\n') }
                append('\n')
            }
            FileWriter(file, true).use { it.write(text) }
        } catch (failure: Exception) {
            Log.w(TAG, "[T-HANG-DIAG] FAILED to write stall log: ${failure.javaClass.simpleName}: ${failure.message}")
        }
    }
}
