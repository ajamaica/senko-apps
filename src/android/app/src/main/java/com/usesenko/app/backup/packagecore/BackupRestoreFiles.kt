package com.usesenko.app.backup

import com.usesenko.app.logging.AppLogger
import java.io.File
import java.util.UUID

object BackupRestoreFiles {
    data class Result(var written: Int = 0, var bytes: Long = 0, var missingBlobs: Int = 0, var sizeSkippedInPackage: Int = 0, var notDownloadedInPackage: Int = 0, var rejectedPaths: Int = 0)
    /**
     * Writes the files of [category] from [fileIndex]. Each copy first checks that it leaves the reserve free under
     * [containmentRoot] ([free]), so one blob referenced from many paths (as deduplication does) is written as often
     * as listed until the space runs out, and then the restore stops, throwing.
     */
    fun restore(
        packageRoot: File, fileIndex: Iterable<BackupFileIndexEntry>, category: BackupCategory, containmentRoot: File,
        free: (File) -> Long = BackupRestoreLimits::extractionBudget, destinationFor: (String) -> File?,
    ): Result {
        val result = Result()
        val prefix = containmentRoot.canonicalPath + File.separator
        for (entry in fileIndex) {
            if (entry.category != category.key) continue
            if (entry.skipped != null) {
                if (entry.skipped == "not_downloaded") result.notDownloadedInPackage++ else result.sizeSkippedInPackage++
                continue
            }
            val destination = destinationFor(entry.path) ?: continue
            if (!destination.canonicalPath.startsWith(prefix)) {
                result.rejectedPaths++
                AppLogger.error("Restore", "[Restore] REJECTED path escaping its category root: ${entry.path}")
                continue
            }
            if (entry.isDirectory == true) { destination.mkdirs(); continue }
            val hash = entry.sha256 ?: continue
            val blob = File(packageRoot, "blobs/${hash.take(2)}/$hash")
            if (!blob.isFile || !blob.canonicalPath.startsWith(File(packageRoot, "blobs").canonicalPath + File.separator)) {
                result.missingBlobs++
                AppLogger.info("Restore", "[Restore] index references a blob not in the package: ${entry.path} sha=${hash.take(12)}")
                continue
            }
            BackupRestoreLimits.ensureSpace(containmentRoot, blob.length(), free)
            val temporary = File(destination.parentFile, ".restore-${UUID.randomUUID()}.tmp")
            try {
                destination.parentFile?.mkdirs()
                blob.inputStream().use { input -> temporary.outputStream().use { output -> input.copyTo(output) } }
                if (destination.isDirectory && destination.list()?.isEmpty() == true) destination.delete()
                if (!temporary.renameTo(destination)) throw java.io.IOException("cannot replace ${destination.name}")
                result.written++; result.bytes += entry.size
            } catch (error: Exception) {
                AppLogger.error("Restore", "[Restore] failed to write ${entry.path}: ${error.message}")
            } finally { temporary.delete() }
        }
        return result
    }
}
