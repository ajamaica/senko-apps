package com.usesenko.app.backup

import com.usesenko.app.logging.AppLogger
import java.io.File

object BackupZip {
    open class ZipException(message: String) : Exception(message)
    fun archive(staging: File, destination: File) = BackupZipWriter().archive(staging, destination)
    fun extract(zipFile: File, destination: File, onProgress: ((String) -> Unit)? = null) = BackupZipReader.extract(zipFile, destination, onProgress)
    fun readEntry(zipFile: File, name: String, maxBytes: Int = 32 * 1024 * 1024): ByteArray? = BackupZipReader.read(zipFile, name, maxBytes)
    fun listEntries(zipFile: File): List<String> = BackupZipReader.names(zipFile)
    internal fun shouldStoreBytes(head: ByteArray): Boolean = BackupCompressionProbe().use { it.shouldStore(head, head.size) }
    fun packageRoot(extracted: File): File {
        if (File(extracted, "manifest.json").isFile) return extracted
        val wrapped = extracted.listFiles()?.firstOrNull { it.isDirectory && File(it, "manifest.json").isFile } ?: return extracted
        AppLogger.info("Backup", "[Backup] package root is wrapped in '${wrapped.name}'")
        return wrapped
    }
}
