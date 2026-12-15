package com.usesenko.app.logging

import android.content.Context
import android.util.Log
import com.usesenko.app.diagnostics.EnvironmentBanner
import java.io.ByteArrayOutputStream
import java.io.File
import java.io.OutputStream
import java.io.PrintStream
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale

/** Optional, process-wide diagnostic capture. File access and capture ownership are serialized separately. */
object AppLogger {
    private val lifecycle = Any()
    private val disk = Any()
    @Volatile private var context: Context? = null
    @Volatile private var directory: File? = null
    @Volatile private var enabled = false
    private var capturedOut: PrintStream? = null
    private var capturedErr: PrintStream? = null
    private var previousOut: PrintStream? = null
    private var previousErr: PrintStream? = null
    private var tail: LogcatTailer? = null
    @Volatile private var captureEpoch = 0L

    fun primeContext(context: Context) { this.context = context.applicationContext }

    fun isEnabled(context: Context): Boolean =
        context.getSharedPreferences("logging_prefs", Context.MODE_PRIVATE).getBoolean("logging_enabled", false)

    fun init(context: Context) = synchronized(lifecycle) {
        primeContext(context)
        synchronized(disk) {
            directory = File(context.filesDir, "logs").also { it.mkdirs() }
            prune()
        }
        enabled = isEnabled(context)
        updateCapture()
    }

    fun setEnabled(context: Context, value: Boolean) = synchronized(lifecycle) {
        context.getSharedPreferences("logging_prefs", Context.MODE_PRIVATE)
            .edit().putBoolean("logging_enabled", value).apply()
        enabled = value
        updateCapture()
    }

    private fun updateCapture() {
        if (enabled && directory != null && capturedOut == null) {
            val epoch = synchronized(disk) { ++captureEpoch }
            previousOut = System.out
            previousErr = System.err
            capturedOut = PrintStream(LineCapture(previousOut!!, "STDOUT", epoch), true, "UTF-8")
            capturedErr = PrintStream(LineCapture(previousErr!!, "STDERR", epoch), true, "UTF-8")
            System.setOut(capturedOut)
            System.setErr(capturedErr)
            tail = LogcatTailer { if (!isOwnLogcatLine(it)) append(logcatLine(it), epoch, quiet = true) }.also { it.start() }
            info("AppLogger", "Logging session started — capturing stdout/stderr + logcat tail")
            context?.let(EnvironmentBanner::log)
        } else if (!enabled && capturedOut != null) {
            synchronized(disk) { ++captureEpoch }
            // Restore only streams we still own; another library may have installed its own capture.
            if (System.out === capturedOut) System.setOut(previousOut)
            if (System.err === capturedErr) System.setErr(previousErr)
            capturedOut = null
            capturedErr = null
            previousOut = null
            previousErr = null
            tail?.stop()
            tail = null
        }
    }

    fun info(category: String, message: String) { val shown = LogPathRoots.shown(message); Log.i("Senko.$category", shown); record("INFO", category, shown) }
    fun warning(category: String, message: String) { val shown = LogPathRoots.shown(message); Log.w("Senko.$category", shown); record("WARN", category, shown) }
    fun error(category: String, message: String) { val shown = LogPathRoots.shown(message); Log.e("Senko.$category", shown); record("ERROR", category, shown) }
    fun debug(category: String, message: String) {
        // Per-frame categories cost more to log than they are worth.
        if (category in mutedDebugCategories) return
        val shown = LogPathRoots.shown(message)
        Log.d("Senko.$category", shown); record("DEBUG", category, shown)
    }
    private val mutedDebugCategories = setOf("ChatScrollFollow")

    /** Lines this logger already wrote itself. `logcat -v time` prints "date time L/Tag(pid): message". */
    private fun isOwnLogcatLine(line: String): Boolean {
        val slash = line.indexOf('/')
        val paren = if (slash >= 0) line.indexOf('(', slash) else -1
        if (paren <= slash) return false
        val tag = line.substring(slash + 1, paren).trim()
        return tag.startsWith("Senko.") || tag == "AppLogger"
    }

    /** A line of the system log as it enters the file: host paths labelled, whoever wrote the line. */
    internal fun logcatLine(line: String): String = "[LOGCAT] ${LogPathRoots.shown(line)}\n"
    private fun stamp(): String = SimpleDateFormat("HH:mm:ss.SSS", Locale.US).format(Date())
    private fun record(level: String, category: String, message: String) {
        if (enabled) append("[${stamp()}] [$level] [$category] $message\n")
    }

    // Guarded by `disk`. One open file per day, so a line costs a write instead of an open and close.
    private var writer: java.io.Writer? = null
    private var writerFile: File? = null
    private fun closeWriter() {
        runCatching { writer?.close() }
        writer = null
        writerFile = null
    }

    /** `quiet` is for logcat lines: a warning about them would come straight back through logcat. */
    private fun append(text: String, expectedEpoch: Long? = null, quiet: Boolean = false) = synchronized(disk) {
        if (enabled && (expectedEpoch == null || captureEpoch == expectedEpoch)) {
            try {
                val folder = checkNotNull(directory) { "AppLogger not initialized" }
                val file = File(folder, "senko-${SimpleDateFormat("yyyy-MM-dd", Locale.US).format(Date())}.log")
                if (file != writerFile || !file.exists()) {
                    closeWriter()
                    folder.mkdirs()
                    check(file.canonicalFile.parentFile == folder.canonicalFile) { "Log file escapes log directory" }
                    writer = java.io.FileOutputStream(file, true).writer(Charsets.UTF_8)
                    writerFile = file
                }
                writer?.run { write(text); flush() }
            } catch (failure: Exception) {
                closeWriter()
                if (!quiet) Log.w("AppLogger", "Failed to write log: ${failure.message}")
            }
        }
    }

    private fun folder(): File? = directory ?: context?.let { File(it.filesDir, "logs") }
    private fun contained(file: File, parent: File): Boolean = runCatching {
        file.canonicalFile.toPath().startsWith(parent.canonicalFile.toPath()) && file.canonicalFile != parent.canonicalFile
    }.getOrDefault(false)

    fun listLogFiles(): List<File> = synchronized(disk) {
        val parent = folder() ?: return@synchronized emptyList()
        parent.listFiles().orEmpty().filter { it.isFile && it.extension == "log" && contained(it, parent) }
            .sortedByDescending { it.name }
    }

    data class LogFileMeta(val name: String, val sizeBytes: Long, val lastModified: Long)

    fun listLogFileMetas(prefix: String, limit: Int): List<LogFileMeta> = synchronized(disk) {
        if (folder()?.isDirectory != true) return@synchronized emptyList()
        listLogFiles().filter { it.name.startsWith(prefix) }.take(limit)
            .map { LogFileMeta(it.name, it.length(), it.lastModified()) }
    }

    fun readLog(filename: String): String? = synchronized(disk) {
        val parent = folder() ?: return@synchronized null
        val file = File(parent, filename)
        if (!contained(file, parent) || !file.isFile) return@synchronized null
        runCatching { file.readText() }.getOrNull()
    }

    fun clearLogs() = synchronized(disk) {
        closeWriter()
        directory?.listFiles()?.forEach { if (it.isFile) it.delete() }
        Unit
    }

    fun totalSize(): Long = synchronized(disk) {
        val parent = folder() ?: return@synchronized 0L
        parent.listFiles().orEmpty().filter { it.isFile && contained(it, parent) }.sumOf { it.length() }
    }

    private fun prune() {
        val cutoff = System.currentTimeMillis() - 15L * 24 * 60 * 60 * 1000
        directory?.listFiles()?.forEach { if (it.isFile && it.lastModified() < cutoff) it.delete() }
    }

    private class LineCapture(private val original: PrintStream, private val channel: String, private val epoch: Long) : OutputStream() {
        private val pending = ByteArrayOutputStream()
        @Synchronized override fun write(value: Int) {
            original.write(value)
            collect(value)
        }
        private fun collect(value: Int) {
            if (value == 10) {
                emit()
            } else {
                pending.write(value)
                if (pending.size() >= 65536) emit(complete = false)
            }
        }
        @Synchronized override fun write(bytes: ByteArray, offset: Int, length: Int) {
            original.write(bytes, offset, length)
            for (index in offset until offset + length) collect(bytes[index].toInt() and 255)
        }
        override fun flush() { original.flush() }
        private fun emit(complete: Boolean = true) {
            if (pending.size() == 0) return
            val bytes = pending.toByteArray()
            var end = bytes.size
            if (!complete) {
                // Keep an incomplete UTF-8 code point together across bounded chunks.
                // Some Android decoders consume partial input into decoder-owned state.
                var lead = bytes.lastIndex
                while (lead >= 0 && bytes[lead].toInt() and 0xC0 == 0x80) lead--
                if (lead >= 0) {
                    val first = bytes[lead].toInt() and 255
                    val width = when {
                        first and 0xE0 == 0xC0 -> 2
                        first and 0xF0 == 0xE0 -> 3
                        first and 0xF8 == 0xF0 -> 4
                        else -> 1
                    }
                    if (bytes.size - lead < width) end = lead
                }
            }
            val text = String(bytes, 0, end, Charsets.UTF_8)
            pending.reset()
            pending.write(bytes, end, bytes.size - end)
            // What a library or the native core printed: host paths labelled like any other line.
            append("[${stamp()}] [$channel] ${LogPathRoots.shown(text)}\n", epoch)
        }
    }
}
