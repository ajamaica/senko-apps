package com.usesenko.app.diagnostics

import com.usesenko.app.logging.AppLogger

object LargeAllocProbe {
    const val NOTABLE_BYTES = 524288

    inline fun <T> around(label: String, sizeBytes: Long, detail: String = "", block: () -> T): T {
        if (sizeBytes < NOTABLE_BYTES) return block()
        val before = MemorySnapshot.capture()
        val started = System.nanoTime()
        var failure: Throwable? = null
        try { return block() }
        catch (thrown: Throwable) { failure = thrown; throw thrown }
        finally { report(label, sizeBytes, detail, before, started, failure) }
    }

    fun report(label: String, sizeBytes: Long, detail: String, before: MemorySnapshot, startNs: Long, failure: Throwable?) {
        val after = MemorySnapshot.capture()
        val pressure = after.javaHeapUsedFraction >= MemorySnapshot.HEAP_PRESSURE_FRACTION
        val message = buildString {
            append("[MemProbe] $label sizeBytes=$sizeBytes (${sizeBytes / 1024}KB) tookMs=${(System.nanoTime() - startNs) / 1000000}")
            append(" deltaJavaMB=${after.javaHeapMB - before.javaHeapMB} deltaRssMB=${after.rssMB - before.rssMB}")
            append(" before[${before.toLogString()}] after[${after.toLogString()}]")
            if (detail.isNotEmpty()) append(" $detail")
            if (pressure && failure == null) append(" HEAP_PRESSURE")
            if (failure != null) append(" FAILED=$failure")
        }
        when {
            failure != null -> { AppLogger.error("MemProbe", message); AppLogger.error("MemProbe", "[MemProbe] $label stack:\n${stackOf(failure)}") }
            pressure -> AppLogger.warning("MemProbe", message)
            else -> AppLogger.info("MemProbe", message)
        }
    }
    fun stackOf(t: Throwable): String = java.io.StringWriter().also { writer -> t.printStackTrace(java.io.PrintWriter(writer)) }.toString()
}
