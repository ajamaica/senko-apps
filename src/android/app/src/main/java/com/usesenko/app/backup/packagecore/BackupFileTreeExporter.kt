package com.usesenko.app.backup

import com.usesenko.app.logging.AppLogger
import java.io.File
import java.nio.file.Files

/**
 * The trees it exports are folders the guest can write, where it can leave a symbolic link to any
 * app file or folder. Links, to files or folders, are never followed: they are left out of the
 * backup and only counted ([linksSkipped]), so the caller can log one line for the whole backup.
 */
class BackupFileTreeExporter(private val blobStore: BackupBlobStore, private val fileIndex: BackupFileIndexWriter, private val snapshotAtMillis: Long = Long.MAX_VALUE) {
    data class Result(var filesIncluded: Int = 0, var filesSkipped: Int = 0, var bytesIncluded: Long = 0, var directories: Int = 0, var filesAfterSnapshot: Int = 0, var linksSkipped: Int = 0)
    /** Links left out by every [export] so far. */
    var linksSkipped = 0
        private set
    fun export(
        root: File, logicalPrefix: String, category: BackupCategory, sessionId: String? = null,
        skipTopLevel: Set<String> = emptySet(), skipHiddenTopLevel: Boolean = false,
    ): Result {
        val result = Result()
        if (!root.isDirectory) return result
        fun visit(file: File, relative: String, ancestors: Set<String>) {
            val top = relative.substringBefore('/')
            if (top == BACKUPS_DIR_NAME || top in skipTopLevel || (skipHiddenTopLevel && top.startsWith('.'))) return
            val logical = "$logicalPrefix/$relative"
            if (Files.isSymbolicLink(file.toPath())) { result.linksSkipped++; linksSkipped++; return }
            if (file.isDirectory) {
                val canonical = file.canonicalPath
                if (canonical in ancestors) return
                val children = file.listFiles() ?: return
                if (children.isEmpty()) { fileIndex.write(BackupFileIndexEntry.directory(logical, category)); result.directories++ }
                for (child in children) visit(child, "$relative/${child.name}", ancestors + canonical)
                return
            }
            if (!file.isFile || BackupFormat.isPackageName(file.name)) return
            if (file.lastModified() > snapshotAtMillis) { result.filesAfterSnapshot++; return }
            try {
                when (val outcome = blobStore.addFile(file.canonicalFile, logical, sessionId)) {
                    is BackupBlobStore.Outcome.Stored -> { fileIndex.write(BackupFileIndexEntry.file(logical, outcome.size, outcome.sha256, category)); result.filesIncluded++; result.bytesIncluded += outcome.size }
                    is BackupBlobStore.Outcome.Duplicate -> { fileIndex.write(BackupFileIndexEntry.file(logical, outcome.size, outcome.sha256, category)); result.filesIncluded++ }
                    is BackupBlobStore.Outcome.SkippedTooLarge -> { fileIndex.write(BackupFileIndexEntry.sizeSkipped(logical, outcome.size, category)); result.filesSkipped++ }
                }
            } catch (error: Exception) {
                fileIndex.write(BackupFileIndexEntry.unreadable(logical, file.length(), category)); result.filesSkipped++
                AppLogger.error("Backup", "[Backup] unreadable file $logical: ${error.message}")
            }
        }
        root.listFiles()?.forEach { visit(it, it.name, setOf(root.canonicalPath)) }
        return result
    }
    companion object { const val BACKUPS_DIR_NAME = "Backups" }
}

class BackupFileIndexWriter(file: File) : AutoCloseable {
    private val output = file.apply { parentFile?.mkdirs() }.outputStream()
    var written = 0
        private set
    fun write(entry: BackupFileIndexEntry) {
        output.write((BackupFormat.json.encodeToString(BackupFileIndexEntry.serializer(), entry) + "\n").toByteArray(Charsets.UTF_8))
        written++
    }
    override fun close() = output.close()
}
