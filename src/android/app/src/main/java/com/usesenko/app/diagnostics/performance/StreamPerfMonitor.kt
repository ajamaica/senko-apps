package com.usesenko.app.diagnostics

import android.os.Debug
import com.usesenko.app.logging.AppLogger

/** A single active stream's aggregate counters; switching streams closes the prior report. */
object StreamPerfMonitor {
    private data class Turn(val sid: String, val started: Long, val gc: Long, val freed: Long) {
        var ticks = 0L
        var nanos = 0L
        var max = 0L
        var hits = 0L
        var frozen = 0
        var live = 0
    }
    private var active: Turn? = null
    private fun stat(name: String): Long = runCatching { Debug.getRuntimeStat(name)?.toLongOrNull() ?: 0L }.getOrDefault(0L)

    @Synchronized fun turnStart(sid: String) {
        turnEnd()
        active = Turn(sid, System.nanoTime(), stat("art.gc.gc-count"), stat("art.gc.bytes-freed"))
    }
    @Synchronized fun tick(flattenNanos: Long, frozenReused: Boolean, frozenRows: Int, liveRows: Int) {
        val turn = active ?: return
        turn.ticks++
        turn.nanos += flattenNanos
        turn.max = maxOf(turn.max, flattenNanos)
        if (frozenReused) turn.hits++
        turn.frozen = frozenRows
        turn.live = liveRows
    }
    @Synchronized fun turnEnd() {
        val turn = active ?: return
        active = null
        val average = if (turn.ticks == 0L) 0L else turn.nanos / turn.ticks / 1000
        val gc = stat("art.gc.gc-count") - turn.gc
        val freed = (stat("art.gc.bytes-freed") - turn.freed) / 1_000_000.0
        AppLogger.info("StreamPerf", "turn sid=${turn.sid} ticks=${turn.ticks} flattenAvgUs=$average flattenMaxMs=${turn.max / 1000000} frozenHits=${turn.hits}/${turn.ticks} rowsLast=${turn.frozen + turn.live}(frozen=${turn.frozen},live=${turn.live}) gcCount=+$gc gcFreedMB=+${String.format(java.util.Locale.US, "%.1f", freed)} turnS=${(System.nanoTime() - turn.started) / 1000000000}")
    }
}
