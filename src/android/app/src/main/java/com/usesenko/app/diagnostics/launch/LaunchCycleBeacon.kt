package com.usesenko.app.diagnostics

import android.content.Context
import com.usesenko.app.logging.AppLogger
import java.io.File
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale

/** Records process boundaries even when optional diagnostic capture is disabled. */
object LaunchCycleBeacon {
    @Volatile var lastCycleWasCrash = false
        private set
    @Volatile var lastRestartCount = 0
        private set
    const val RESTART_COUNT_FORCE_HOME_THRESHOLD = 3

    fun shouldForceHomeOnLaunch(): Boolean = lastCycleWasCrash && lastRestartCount > RESTART_COUNT_FORCE_HOME_THRESHOLD

    @Synchronized fun recordLaunch(context: Context) {
        val folder = File(context.filesDir, "logs")
        val marker = File(folder, "launch-beacon.log")
        val now = System.currentTimeMillis()
        val lines = runCatching {
            val recent = java.util.ArrayDeque<String>()
            marker.useLines { input -> input.forEach { line ->
                if (line.isNotBlank()) {
                    recent.addLast(line)
                    if (recent.size > 420) recent.removeFirst()
                }
            } }
            recent.toList()
        }.getOrDefault(emptyList()).filter { it.isNotBlank() }
        val launch = lines.indexOfLast { it.contains(" launch ") }
        val exit = lines.indexOfLast { it.contains(" clean_exit ") }
        val launchedAt = lines.getOrNull(launch)?.let(::timestamp)
        val reports = if (launchedAt == null) emptyList() else folder.listFiles().orEmpty().filter {
            it.isFile && (it.name.startsWith("crash-") || it.name.startsWith("native-crash-") || it.name.startsWith("stall-")) &&
                it.lastModified() in launchedAt..now
        }
        lastCycleWasCrash = lines.isNotEmpty() && launch >= 0 && exit < launch && launchedAt != null && reports.isNotEmpty()
        lastRestartCount = if (lastCycleWasCrash) lines.drop(exit + 1).count { it.contains(" launch ") } else 0
        val detail = reports.joinToString(", ") { it.name }
        val verdict = when {
            lines.isEmpty() -> "first_launch"
            launch < 0 -> "no_prior_launch"
            exit > launch -> "clean_exit"
            launchedAt == null -> "ambiguous_no_timestamp"
            lastCycleWasCrash -> "crash_or_stall ($detail)"
            else -> "silent_kill (uptime_was=${now - launchedAt}ms)"
        }
        AppLogger.info("LaunchBeacon", "launch verdict for previous cycle: $verdict")
        if (lastCycleWasCrash) {
            AppLogger.warning("LaunchBeacon", "[Perf][LongCtx] step=launchBeacon.crashOrStall reason=crash_or_stall detail=$detail restartCount=$lastRestartCount lastSessionId=unknown")
        }
        append(folder, "launch")
    }

    @Synchronized fun recordCleanExit(context: Context) { append(File(context.filesDir, "logs"), "clean_exit") }

    private fun format() = SimpleDateFormat("yyyy-MM-dd'T'HH:mm:ss.SSS", Locale.US)
    private fun timestamp(line: String): Long? = runCatching { format().parse(line.substringAfter('[').substringBefore(']'))?.time }.getOrNull()

    private fun append(folder: File, event: String) {
        runCatching {
            folder.mkdirs()
            val file = File(folder, "launch-beacon.log")
            check(file.canonicalFile.parentFile == folder.canonicalFile)
            file.appendText("[${format().format(Date())}] $event pid=${android.os.Process.myPid()}\n")
        }.onFailure { AppLogger.warning("LaunchBeacon", "Unable to record $event: ${it.message}") }
    }
}
