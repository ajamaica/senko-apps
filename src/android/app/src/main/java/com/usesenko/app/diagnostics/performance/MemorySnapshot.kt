package com.usesenko.app.diagnostics

import android.os.Debug
import java.io.File

/** Values are whole binary megabytes; unavailable proc fields remain -1. */
data class MemorySnapshot(val javaHeapMB: Long, val javaHeapMaxMB: Long, val rssMB: Long, val rssPeakMB: Long, val vmSizeMB: Long, val nativeHeapRawMB: Long) {
    val javaHeapUsedFraction: Double get() = if (javaHeapMaxMB > 0) javaHeapMB.toDouble() / javaHeapMaxMB else 0.0
    fun toLogString() = "javaHeapMB=$javaHeapMB/$javaHeapMaxMB (${(javaHeapUsedFraction * 100).toInt()}%) rssMB=$rssMB peakRssMB=$rssPeakMB vmSizeMB=$vmSizeMB nativeRawMB=$nativeHeapRawMB"

    companion object {
        const val HEAP_PRESSURE_FRACTION = 0.80
        fun capture(): MemorySnapshot {
            val runtime = Runtime.getRuntime()
            val proc = mutableMapOf("VmRSS" to -1L, "VmHWM" to -1L, "VmSize" to -1L)
            runCatching {
                File("/proc/self/status").forEachLine { line ->
                    val key = line.substringBefore(':')
                    if (key in proc) proc[key] = line.substringAfter(':').filter { it.isDigit() }.toLongOrNull()?.div(1024) ?: -1L
                }
            }
            return MemorySnapshot((runtime.totalMemory() - runtime.freeMemory()) / 1048576,
                runtime.maxMemory() / 1048576, proc.getValue("VmRSS"), proc.getValue("VmHWM"),
                proc.getValue("VmSize"), Debug.getNativeHeapAllocatedSize() / 1048576)
        }
    }
}
