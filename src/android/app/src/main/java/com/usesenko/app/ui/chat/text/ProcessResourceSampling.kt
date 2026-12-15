package com.usesenko.app.ui.chat.text

import java.util.Locale

/** Pulls this process's CPU time out of one `/proc/self/stat` line. */
internal object ProcessStatLine {
    private const val USER_TICKS_FIELD = 11
    private const val KERNEL_TICKS_FIELD = 12
    private val whitespace = Regex("\\s+")

    /** User plus kernel ticks, without reaped children. Null when the line can't be trusted. */
    fun cpuTicks(line: String): Long? {
        // The process name is free text that may hold spaces and ")", so only its last ")" counts.
        val nameEnd = line.lastIndexOf(')')
        if (nameEnd < 0) return null
        val fields = line.substring(nameEnd + 1).trim().split(whitespace)
        val user = fields.getOrNull(USER_TICKS_FIELD)?.toLongOrNull() ?: return null
        val kernel = fields.getOrNull(KERNEL_TICKS_FIELD)?.toLongOrNull() ?: return null
        if (user < 0 || kernel < 0) return null
        return (user + kernel).takeIf { it >= 0 }
    }
}

/** Rolling CPU use over the newest deltas: summed ticks over summed wall time. */
internal class CpuWindow(private val capacity: Int = 5) {
    private class Delta(val ticks: Long, val nanos: Long)

    private val deltas = ArrayDeque<Delta>()

    fun add(ticks: Long, nanos: Long) {
        if (ticks < 0 || nanos <= 0) return
        if (deltas.size == capacity) deltas.removeFirst()
        deltas.addLast(Delta(ticks, nanos))
    }

    fun clear() = deltas.clear()

    /** Top-style percentage: 100 is one full core. Zero until there is a delta. */
    fun percent(ticksPerSecond: Long): Double {
        val wallSeconds = deltas.sumOf { it.nanos } / 1e9
        if (wallSeconds <= 0.0 || ticksPerSecond <= 0) return 0.0
        val busySeconds = deltas.sumOf { it.ticks }.toDouble() / ticksPerSecond
        return busySeconds / wallSeconds * 100.0
    }
}

/** One published set of numbers for the tool ribbon and terminal card. */
internal data class ResourceReading(
    val cpuPercent: Double = 0.0,
    val memoryUsedBytes: Long = 0,
    val memoryTotalBytes: Long = 0,
) {
    fun cpuLabel(locale: Locale = Locale.getDefault(Locale.Category.FORMAT)): String =
        String.format(locale, "CPU %.0f%%", cpuPercent.coerceAtLeast(0.0))

    fun memoryLabel(compact: Boolean, locale: Locale = Locale.getDefault(Locale.Category.FORMAT)): String {
        val used = memoryUsedBytes / BYTES_PER_GIB
        return if (compact) {
            String.format(locale, "MEM %.1fG", used)
        } else {
            String.format(locale, "MEM %.1f/%.1f GB", used, memoryTotalBytes / BYTES_PER_GIB)
        }
    }

    private companion object {
        const val BYTES_PER_GIB = 1024.0 * 1024.0 * 1024.0
    }
}
