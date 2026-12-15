package com.usesenko.app.backup

import android.content.Context
import com.usesenko.app.logging.AppLogger
import java.io.File
import java.util.UUID
import kotlinx.serialization.Serializable
import kotlinx.serialization.builtins.ListSerializer
import kotlinx.serialization.json.Json

class BackupHistory private constructor(private val context: Context) {
    enum class Status { RUNNING, SUCCEEDED, COMPLETED_WITH_ISSUES, FAILED }
    @Serializable data class LogEntry(val at: Long, val message: String, val isProblem: Boolean = false)
    @Serializable data class DestinationOutcome(val name: String, val succeeded: Boolean, val detail: String? = null, val kind: String? = null, val path: String? = null)
    @Serializable data class SkippedEntry(val path: String, val size: Long, val reason: String? = null) {
        val fileName: String get() = path.substringAfterLast('/')
    }
    @Serializable data class Record(
        val id: String = UUID.randomUUID().toString(), val backupId: String, val startedAt: Long,
        val finishedAt: Long? = null, val status: Status, val categories: List<String> = emptyList(),
        val encrypted: Boolean = false, val totalBytes: Long = 0, val skippedFiles: Int = 0,
        val skippedEntries: List<SkippedEntry> = emptyList(), val packageName: String? = null,
        val destinations: List<DestinationOutcome> = emptyList(), val log: List<LogEntry> = emptyList(),
        val errorMessage: String? = null,
    ) {
        val durationMillis: Long? get() = finishedAt?.minus(startedAt)
        val hasProblems: Boolean get() = skippedFiles > 0 || destinations.any { !it.succeeded }
    }
    private val json = Json { ignoreUnknownKeys = true; encodeDefaults = true }
    private val serializer = ListSerializer(Record.serializer())
    private val file = File(context.filesDir, "backup-history/records.json")
    private var items: List<Record> = emptyList()
    init {
        file.parentFile?.mkdirs()
        if (file.isFile) {
            try {
                val now = System.currentTimeMillis()
                val loaded = json.decodeFromString(serializer, file.readText())
                items = loaded.filter { it.startedAt >= now - RETENTION_MS }.map {
                    if (it.status == Status.RUNNING) it.copy(finishedAt = now, status = Status.FAILED, errorMessage = INTERRUPTED_MARKER) else it
                }.sortedByDescending { it.startedAt }
                if (items != loaded) persist()
            } catch (_: Exception) { items = emptyList() }
        }
    }
    @Synchronized fun records(): List<Record> = items.toList()
    @Synchronized fun upsert(record: Record) { items = (items.filterNot { it.id == record.id } + record).sortedByDescending { it.startedAt }; persist() }
    @Synchronized fun remove(id: String) { items = items.filterNot { it.id == id }; persist() }
    @Synchronized fun clear() { items = emptyList(); persist() }
    private fun persist() {
        try {
            file.parentFile?.mkdirs()
            val temporary = File(file.parentFile, "records.json.tmp")
            temporary.writeText(json.encodeToString(serializer, items))
            java.nio.file.Files.move(temporary.toPath(), file.toPath(), java.nio.file.StandardCopyOption.REPLACE_EXISTING, java.nio.file.StandardCopyOption.ATOMIC_MOVE)
        } catch (error: Exception) { AppLogger.error("Backup", "[Backup] history write failed: ${error.message?.replace("records.json.tmp", "records.json")}") }
    }
    companion object {
        const val RETENTION_MS: Long = 30L * 24 * 60 * 60 * 1000
        const val INTERRUPTED_MARKER = "interrupted"
        @Volatile private var instance: BackupHistory? = null
        @Synchronized fun get(context: Context): BackupHistory = instance ?: BackupHistory(context.applicationContext).also { instance = it }
    }
}
