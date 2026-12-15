package com.usesenko.app.data

import android.content.Context
import com.usesenko.app.logging.AppLogger
import java.io.File

object ContextOffload {
    const val LINUX_OFFLOADS_DIR = "/var/senko/offloads"
    const val OFFLOADED_PREFIX = "[CONTEXT OFFLOADED]"

    fun toolsDir(context: Context, sessionId: String): File = File(context.filesDir, "senko-sessions/$sessionId/offloads/tools")
    fun offloadContent(context: Context, sessionId: String, content: String, toolId: String, toolName: String, ext: String = "txt"): String {
        val name = toolName.replace('/', '_').ifEmpty { "tool" }
        return write(context, sessionId, "${name}_${toolId.takeLast(12)}.$ext", content.toByteArray(Charsets.UTF_8), "offloadContent")
    }
    fun offloadImage(context: Context, sessionId: String, bytes: ByteArray, toolId: String, mimeType: String): String {
        val extension = when (mimeType) {
            "image/png" -> "png"
            "image/jpeg" -> "jpg"
            "image/gif" -> "gif"
            "image/webp" -> "webp"
            else -> "bin"
        }
        return write(context, sessionId, "image_${toolId.takeLast(12)}.$extension", bytes, "offloadImage")
    }
    private fun write(context: Context, sessionId: String, name: String, bytes: ByteArray, operation: String): String = try {
        val directory = toolsDir(context, sessionId)
        directory.mkdirs()
        File(directory, name).writeBytes(bytes)
        "$LINUX_OFFLOADS_DIR/tools/$name"
    } catch (error: Exception) {
        AppLogger.warning("ContextOffload", "$operation failed: ${error.message}")
        ""
    }
    fun stub(approxTokens: Int, byteCount: Int, linuxPath: String): String =
        "$OFFLOADED_PREFIX Content (~$approxTokens tokens, $byteCount bytes) saved to: $linuxPath\nUse file_read tool to retrieve if needed."
}
