package com.usesenko.app.ui.settings

import java.io.File

/**
 * The files a share hands to another app when they hold secrets or private
 * text: a service's JSON (header and environment values), a provider's export
 * (its key and tokens), the copy of a log file and the zip of log files the
 * crash-recovery dialog sends (parts of chats, file names and paths, addresses,
 * error messages). None outlives its use by more than it must. A new share removes the
 * files of every earlier one. The start of the app removes those older than an
 * hour: a younger one may belong to a share made just before the process was
 * restarted, whose target is still about to read it.
 *
 * The folders sit under the cache's `shared/` path, which the app's
 * FileProvider already serves.
 */
internal object SharedSecretFiles {
    enum class Kind(val folder: String) { Service("mcp-export"), Provider("provider-export"), Log("log-export"), CrashReport("crash-export") }

    private const val SHARED = "shared"
    private const val SERVICE_SUFFIX = "-mcp.json"
    private val legacyCrashZip = Regex("senko-logs-.*\\.zip")

    /** At start, a file younger than this is left for the share that may still be reading it. */
    const val START_SWEEP_AGE_MS: Long = 60 * 60 * 1000L

    fun folder(cacheDir: File, kind: Kind): File = File(File(cacheDir, SHARED), kind.folder)

    private fun safe(name: String, fallback: String): String = name.ifBlank { fallback }.replace(Regex("[^A-Za-z0-9._-]"), "_")
    fun serviceFileName(serverId: String): String = safe(serverId, "mcp-server") + SERVICE_SUFFIX
    fun providerFileName(label: String): String = safe(label, "provider") + ".json"

    /**
     * Removes the files of earlier shares that are at least [olderThanMs] old
     * (all of them by default): everything in the two folders, and the JSON
     * files a version before these folders existed wrote straight into
     * `shared/`. Other exports in `shared/` are left alone. Returns how many
     * files went.
     */
    fun sweep(cacheDir: File, olderThanMs: Long = 0, now: Long = System.currentTimeMillis()): Int {
        val own = Kind.entries.flatMap { folder(cacheDir, it).listFiles().orEmpty().toList() }
        // Every JSON file directly in `shared/` is taken for a leftover of those versions and removed. Nothing else may
        // write a `.json` there: a new export that needs the folder gets a subfolder of its own (or another extension).
        val older = File(cacheDir, SHARED).listFiles().orEmpty().filter { it.name.endsWith(".json") }
        // The zips of log files a version before the crash-report folder wrote into the cache's `share/`, where files
        // of other features live too: only names of that zip are taken.
        val olderZips = File(cacheDir, "share").listFiles().orEmpty().filter { legacyCrashZip.matches(it.name) }
        return (own + older + olderZips)
            .filter { it.isFile && now - it.lastModified() >= olderThanMs }
            .count { runCatching { it.delete() }.getOrDefault(false) }
    }

    /** The sweep the start of the app runs: only files at least [START_SWEEP_AGE_MS] old. */
    fun sweepAtStart(cacheDir: File, now: Long = System.currentTimeMillis()): Int = sweep(cacheDir, START_SWEEP_AGE_MS, now)

    /** Sweeps every earlier file, then writes [text] as [fileName]. Null when the file cannot be written. */
    fun stage(cacheDir: File, kind: Kind, fileName: String, text: String): File? {
        sweep(cacheDir)
        return replaceFile(folder(cacheDir, kind), fileName, text)
    }

    /**
     * Sweeps every earlier file, then copies [source] into the folder of [kind] under its own name (made a plain
     * file name). The copy is written beside its target and renamed over it, so no half-written file is ever
     * handed over. Null when it cannot be copied; nothing is left behind then.
     */
    fun stageCopy(cacheDir: File, kind: Kind, source: File): File? {
        sweep(cacheDir)
        val directory = folder(cacheDir, kind)
        var temp: File? = null
        return try {
            directory.mkdirs()
            temp = File.createTempFile("export", ".tmp", directory)
            source.inputStream().use { input -> temp.outputStream().use { input.copyTo(it) } }
            val target = File(directory, safe(source.name, "log"))
            if (temp.renameTo(target)) target else null.also { temp.delete() }
        } catch (_: java.io.IOException) {
            temp?.delete()
            null
        }
    }
}
