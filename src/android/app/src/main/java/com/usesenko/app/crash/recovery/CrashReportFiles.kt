package com.usesenko.app.crash

import android.content.Context
import com.usesenko.app.data.MountedFoldersStore
import com.usesenko.app.logging.LogPathRoots
import com.usesenko.app.ui.settings.SharedSecretFiles
import com.usesenko.app.util.SecretRedaction
import java.io.File
import java.io.IOException
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale
import java.util.zip.ZipEntry
import java.util.zip.ZipOutputStream

internal object CrashReportFiles {
    private fun folder(context: Context) = File(context.filesDir, "logs")

    // A log-shaped directory or a link into other app data is not a crash report.
    fun eligible(context: Context, file: File): Boolean = runCatching {
        file.isFile && file.canonicalFile == File(folder(context).canonicalFile, file.name)
    }.getOrDefault(false)

    private fun entries(context: Context, accept: (String) -> Boolean): List<File> =
        folder(context).listFiles().orEmpty().filter { accept(it.name) && eligible(context, it) }
            .sortedByDescending { it.lastModified() }

    fun crashes(context: Context): List<File> = entries(context) {
        (it.startsWith("crash-") || it.startsWith("native-crash-")) && it.endsWith(".log")
    }

    fun applicationLogs(context: Context): List<File> = entries(context) { it.startsWith("senko-") && it.endsWith(".log") }

    fun label(file: File, dated: Boolean): String = buildString {
        append(file.name).append("  ·  ").append(size(file.length()))
        if (dated) append("  ·  ").append(SimpleDateFormat("MM-dd HH:mm", Locale.US).format(Date(file.lastModified())))
    }

    private fun size(bytes: Long): String = when {
        bytes < 1024 -> "${bytes}B"
        bytes < 1024 * 1024 -> "${bytes / 1024}KB"
        else -> "%.1fMB".format(bytes.toDouble() / (1024 * 1024))
    }

    fun archive(context: Context, files: List<File>): File {
        // Connected folders the folder store saved, so their paths are labelled even before start-up knows them.
        val label = LogPathRoots.labeller(MountedFoldersStore.savedHostPaths(File(context.filesDir, MountedFoldersStore.STORE_PATH)))
        return archiveInto(context.cacheDir, files, { reportLine(it, label) }) { eligible(context, it) }
    }

    /**
     * A log line as a report carries it: host paths labelled and credentials and the hidden parts of addresses
     * masked, as the log redaction does for a provider's answer. A line written before a log call learnt to
     * redact, or by another library into the system log, gets the same treatment. At most 64 KiB of a line is
     * kept. Chat text is not recognisable here: log lines are written not to carry it.
     */
    fun reportLine(line: String, label: (String) -> String = LogPathRoots::shown): String =
        if (line.isEmpty()) line else SecretRedaction.errorAnswer(label(line), Int.MAX_VALUE)

    /**
     * Zips [files] into the swept folder of shared files under [cacheDir] ([SharedSecretFiles]): the zips of
     * earlier reports, and every other file an earlier share staged, are removed first, and the start of the app
     * removes this one when it is an hour old.
     */
    fun archiveInto(cacheDir: File, files: List<File>, redact: (String) -> String = { reportLine(it) }, eligible: (File) -> Boolean): File {
        if (files.isEmpty() || files.any { !eligible(it) }) throw IOException("Selected log file is no longer available.")
        SharedSecretFiles.sweep(cacheDir)
        val directory = SharedSecretFiles.folder(cacheDir, SharedSecretFiles.Kind.CrashReport).apply { mkdirs() }
        val stamp = SimpleDateFormat("yyyyMMdd-HHmmss", Locale.US).format(Date())
        val output = File(directory, "senko-logs-$stamp.zip")
        try {
            ZipOutputStream(output.outputStream()).use { zip ->
                for (file in files) {
                    if (!eligible(file)) throw IOException("Selected log file is no longer available.")
                    zip.putNextEntry(ZipEntry(file.name))
                    val sink = zip.writer(Charsets.UTF_8)
                    file.bufferedReader(Charsets.UTF_8).use { input -> redactLines(input, sink, redact) }
                    sink.flush()
                    zip.closeEntry()
                }
            }
        } catch (failure: Exception) {
            output.delete()
            throw failure
        }
        return output
    }

    /** The most of one log line a report keeps: the redaction reads no further. */
    const val REPORT_LINE_CHARS = 64 * 1024

    /**
     * Copies [input] to [output] a line at a time through [redact], keeping every line end as it was. Past
     * [REPORT_LINE_CHARS] a line is no longer held: the rest of it is skipped up to its end.
     */
    private fun redactLines(input: java.io.Reader, output: java.io.Writer, redact: (String) -> String) {
        val line = StringBuilder()
        var any = false
        while (true) {
            val char = input.read()
            if (char < 0) break
            if (char == '\n'.code) {
                output.write(redact(line.toString())); output.write("\n"); line.setLength(0); any = false
            } else {
                any = true
                if (line.length < REPORT_LINE_CHARS) line.append(char.toChar())
            }
        }
        if (any) output.write(redact(line.toString()))
    }
}
