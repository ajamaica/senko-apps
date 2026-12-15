package com.usesenko.app.data.storage

import android.content.Context
import com.usesenko.app.data.model.MediaRef
import java.io.File
import java.io.InputStream
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale
import java.util.UUID

class MediaStore(context: Context) {
    val mediaBaseDir: File = File(context.filesDir, "media")

    private fun destination(mimeType: String, sessionId: String, originalFileName: String?): MediaRef {
        val namedExtension = originalFileName?.substringAfterLast('.', "")?.takeIf { it.length in 1..10 && it.all(Char::isLetterOrDigit) }?.lowercase()
        val extension = namedExtension ?: when {
            "jpeg" in mimeType || "jpg" in mimeType -> "jpg"
            "png" in mimeType -> "png"
            "gif" in mimeType -> "gif"
            "webp" in mimeType -> "webp"
            "pdf" in mimeType -> "pdf"
            else -> "bin"
        }
        val id = UUID.randomUUID().toString()
        val day = SimpleDateFormat("yyyy/MM/dd", Locale.US).format(Date())
        return MediaRef(id, "$day/$sessionId/$id.$extension", mimeType, originalFileName)
    }
    fun saveMedia(data: ByteArray, mimeType: String, sessionId: String, originalFileName: String? = null): MediaRef {
        val reference = destination(mimeType, sessionId, originalFileName)
        val file = File(mediaBaseDir, reference.relativePath)
        file.parentFile?.mkdirs()
        file.writeBytes(data)
        return reference
    }
    fun saveMediaStreamed(source: InputStream, mimeType: String, sessionId: String, originalFileName: String? = null): MediaRef? {
        val reference = destination(mimeType, sessionId, originalFileName)
        val file = File(mediaBaseDir, reference.relativePath)
        return try {
            file.parentFile?.mkdirs()
            file.outputStream().use { source.copyTo(it) }
            reference
        } catch (_: Exception) { file.delete(); null }
    }
    fun deleteSessionMedia(sessionId: String) {
        mediaBaseDir.listFiles()?.filter { it.isDirectory }?.forEach { year ->
            year.listFiles()?.filter { it.isDirectory }?.forEach { month ->
                month.listFiles()?.filter { it.isDirectory }?.forEach { day ->
                    day.listFiles()?.filter { it.isDirectory && it.name == sessionId }?.forEach { it.deleteRecursively() }
                }
            }
        }
    }
}
