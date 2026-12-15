package com.usesenko.app.crash

import android.content.Context
import com.usesenko.app.data.MountedFoldersStore
import com.usesenko.app.logging.LogPathRoots
import org.acra.ReportField
import org.acra.config.CoreConfiguration
import org.acra.data.CrashReportData
import org.acra.sender.ReportSender
import org.acra.sender.ReportSenderFactory
import java.io.File
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale

/** ACRA delivery into the app's local crash-report directory. */
class CrashFileSender : ReportSender {
    companion object {
        // The report naming clock retains the timezone at sender initialization.
        private val reportClock = SimpleDateFormat("yyyy-MM-dd_HH-mm-ss", Locale.US)
    }

    override fun send(context: Context, errorContent: CrashReportData) {
        val directory = File(context.filesDir, "logs")
        directory.mkdirs()
        val timestamp = synchronized(reportClock) { reportClock.format(Date()) }
        File(directory, "crash-$timestamp.log").writeText(reportText(timestamp, context.filesDir) { errorContent.getString(it).orEmpty() })
    }
}

/**
 * The text of a crash report file, from the crash reporter's fields. The stack trace and the logcat are labelled
 * line by line like every other line of the log folder ([LogPathRoots.shown]); a frame names a class and a line,
 * which the labels leave as they are.
 */
internal fun CrashFileSender.Companion.reportText(timestamp: String, filesDir: File?, field: (ReportField) -> String): String {
    // The crash reporter runs in its own process, where start-up stops before the connected folders are known:
    // their saved host paths are read from the folder store's file here, so their names are labelled as well.
    val saved = filesDir?.let { MountedFoldersStore.savedHostPaths(File(it, MountedFoldersStore.STORE_PATH)) }.orEmpty()
    val label = LogPathRoots.labeller(saved)
    fun labelled(text: String): String = text.lineSequence().joinToString("\n") { label(it) }
    val lines = listOf(
        "=== Senko Java/Kotlin Crash ===",
        "Time: $timestamp",
        "Version: ${field(ReportField.APP_VERSION_NAME)} (${field(ReportField.APP_VERSION_CODE)})",
        "Android: ${field(ReportField.ANDROID_VERSION)} (SDK ${field(ReportField.BUILD)})",
        "Device: ${field(ReportField.PHONE_MODEL)} (${field(ReportField.BRAND)})",
        "",
        "--- Stack Trace ---",
        labelled(field(ReportField.STACK_TRACE)),
    )
    val report = StringBuilder(lines.joinToString("\n")).append('\n')
    val logcat = field(ReportField.LOGCAT)
    if (logcat.isNotBlank()) {
        report.append("\n--- Logcat (last 200 lines) ---\n")
            .append(labelled(logcat)).append('\n')
    }
    return report.toString()
}


class CrashFileSenderFactory : ReportSenderFactory {
    override fun create(context: Context, config: CoreConfiguration): ReportSender = CrashFileSender()

    override fun enabled(config: CoreConfiguration): Boolean = true
}
