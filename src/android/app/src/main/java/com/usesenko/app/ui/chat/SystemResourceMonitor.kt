package com.usesenko.app.ui.chat

import android.app.ActivityManager
import android.content.Context
import android.os.Debug
import android.system.Os
import android.system.OsConstants
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.platform.LocalContext
import com.usesenko.app.ui.chat.text.CpuWindow
import com.usesenko.app.ui.chat.text.ProcessStatLine
import com.usesenko.app.ui.chat.text.ResourceReading
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.delay
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.withContext
import java.io.File
import java.io.IOException

private const val SAMPLE_INTERVAL_MS = 2_000L
private const val FALLBACK_TICKS_PER_SECOND = 100L

/**
 * Live CPU and memory of this process, for running shell tools. Guest commands
 * run on threads inside the app's PID, so its own use covers them. Everything
 * but the slow reads stays on the main thread.
 */
class SystemResourceMonitor internal constructor(private val context: Context) {
    private class RawSample(val cpuTicks: Long?, val takenAtNanos: Long, val memoryUsedBytes: Long?, val memoryTotalBytes: Long?)
    private class Baseline(val ticks: Long, val nanos: Long)

    private var reading by mutableStateOf(ResourceReading())
    private var baseline: Baseline? = null
    private val window = CpuWindow()
    private val ticksPerSecond by lazy { clockTicksPerSecond() }

    fun formattedCpu(): String = reading.cpuLabel()

    fun formattedMem(compact: Boolean = false): String = reading.memoryLabel(compact)

    internal suspend fun sampleUntilCancelled() {
        while (true) {
            val sample = withContext(Dispatchers.IO) { readSample() }
            // A read that outlives its effect must not land after that effect's reset.
            currentCoroutineContext().ensureActive()
            publish(sample)
            delay(SAMPLE_INTERVAL_MS)
        }
    }

    /** Forgets CPU history, so a restart does not average across the idle gap. */
    internal fun reset() {
        baseline = null
        window.clear()
        reading = reading.copy(cpuPercent = 0.0)
    }

    private fun publish(sample: RawSample) {
        sample.cpuTicks?.let { ticks ->
            baseline?.let { window.add(ticks - it.ticks, sample.takenAtNanos - it.nanos) }
            baseline = Baseline(ticks, sample.takenAtNanos)
        }
        reading = ResourceReading(
            cpuPercent = window.percent(ticksPerSecond),
            memoryUsedBytes = sample.memoryUsedBytes ?: reading.memoryUsedBytes,
            memoryTotalBytes = sample.memoryTotalBytes ?: reading.memoryTotalBytes,
        )
    }

    private fun readSample(): RawSample =
        RawSample(readCpuTicks(), System.nanoTime(), readProportionalMemoryBytes(), readDeviceMemoryBytes())

    private fun readDeviceMemoryBytes(): Long? = try {
        val manager = context.getSystemService(Context.ACTIVITY_SERVICE) as? ActivityManager
        manager?.let { ActivityManager.MemoryInfo().apply(it::getMemoryInfo).totalMem }?.takeIf { it > 0 }
    } catch (_: RuntimeException) {
        null
    }
}

private fun clockTicksPerSecond(): Long {
    val reported = try {
        Os.sysconf(OsConstants._SC_CLK_TCK)
    } catch (_: Exception) {
        0L
    }
    return reported.takeIf { it > 0 } ?: FALLBACK_TICKS_PER_SECOND
}

private fun readCpuTicks(): Long? = try {
    ProcessStatLine.cpuTicks(File("/proc/self/stat").readText())
} catch (_: IOException) {
    null
} catch (_: SecurityException) {
    null
}

private fun readProportionalMemoryBytes(): Long? = try {
    val info = Debug.MemoryInfo()
    Debug.getMemoryInfo(info)
    info.totalPss.takeIf { it > 0 }?.let { it * 1024L }
} catch (_: RuntimeException) {
    null
}

/**
 * Samples at once when [active] turns true, then every 2 s, recomposing whatever
 * reads the result. Turning inactive stops sampling and resets the monitor.
 */
@Composable
fun rememberSystemResourceMonitor(active: Boolean): SystemResourceMonitor {
    val appContext = LocalContext.current.applicationContext
    val monitor = remember(appContext) { SystemResourceMonitor(appContext) }
    LaunchedEffect(monitor, active) {
        if (active) monitor.sampleUntilCancelled() else monitor.reset()
    }
    return monitor
}
