package com.usesenko.app.diagnostics

import com.usesenko.app.logging.AppLogger
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.atomic.AtomicLong

object PerfLongCtx {
    private val lock = Any()
    private val clicks = ConcurrentHashMap<String, Long>()
    private val steps = ConcurrentHashMap<String, Long>()
    private val sequence = AtomicLong()
    private class Rows(val first: Long) {
        var count = 0
        val types = ConcurrentHashMap<String, Int>()
    }
    private val rows = ConcurrentHashMap<String, Rows>()

    fun click(sessionId: String) = synchronized(lock) {
        val now = System.nanoTime()
        clicks[sessionId] = now
        steps[sessionId] = now
        step(sessionId, "click", "seq=${sequence.incrementAndGet()}")
    }
    fun step(sessionId: String, name: String, extra: String = "") = synchronized(lock) {
        val now = System.nanoTime()
        val click = clicks[sessionId]
        val previous = steps.put(sessionId, now) ?: click ?: now
        val sinceClick = click?.let { (now - it) / 1000000 } ?: -1L
        val message = "[Perf][LongCtx] step=$name session=$sessionId elapsedMs=${(now - previous) / 1000000} sinceClickMs=$sinceClick ${MemorySnapshot.capture().toLogString()}"
        AppLogger.info("Perf", message + if (extra.isEmpty()) "" else " $extra")
    }
    fun end(sessionId: String, name: String = "end", extra: String = "") = synchronized(lock) {
        step(sessionId, name, extra)
        steps.remove(sessionId)
        Unit
    }
    fun maybeReportRowComposed(sessionId: String, itemClassName: String) = synchronized(lock) {
        val now = System.nanoTime()
        val progress = rows.getOrPut(sessionId) { Rows(now) }
        progress.count++
        progress.types[itemClassName] = (progress.types[itemClassName] ?: 0) + 1
        if (progress.count == 10 || progress.count == 50 || progress.count == 200) {
            val types = progress.types.entries.sortedByDescending { it.value }.joinToString(",") { "${it.key}=${it.value}" }
            step(sessionId, "rowsCompose.milestone", "rows=${progress.count} sinceFirstRowMs=${(now - progress.first) / 1000000} byType=$types")
        }
    }
}
