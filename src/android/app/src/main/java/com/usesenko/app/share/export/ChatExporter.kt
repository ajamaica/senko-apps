package com.usesenko.app.share

import android.content.Context
import android.net.Uri
import androidx.core.content.FileProvider
import com.usesenko.app.data.db.ChatSessionEntity
import com.usesenko.app.data.repository.ChatRepository
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.withContext
import org.json.JSONArray
import org.json.JSONObject
import java.io.File
import java.util.UUID
import java.util.zip.ZipEntry
import java.util.zip.ZipOutputStream
import kotlin.coroutines.coroutineContext

/** Paged conversation exports with temporary working files and shareable ZIPs. */
object ChatExporter {
    data class Summary(
        val format: String, val messageCount: Int, val firstCreatedAt: Long?, val lastCreatedAt: Long?,
        val imageAttachments: Int, val videoAttachments: Int, val estimatedBytes: Long,
    )

    suspend fun exportToZip(context: Context, session: ChatSessionEntity, repository: ChatRepository, format: String): Pair<Uri, Summary> = withContext(Dispatchers.IO) {
        val staging = File(context.cacheDir, "export-staging/${UUID.randomUUID()}")
        check(staging.exists() || staging.mkdirs()) { "export-staging mkdir failed: ${staging.path}" }
        try {
            val summary = messages(staging, session, repository, if (format == "json") "json" else "text")
            metadata(staging, session, summary)
            val shared = File(context.cacheDir, "shared").apply { mkdirs() }
            val name = session.title.orEmpty().replace(Regex("[^A-Za-z0-9_-]+"), "_").take(64).ifEmpty { "conversation" }
            val archive = File(shared, "$name-${session.id.take(8)}.zip")
            ZipOutputStream(archive.outputStream()).use { zip -> appendDirectory(zip, staging, "", listOf("session.json", if (summary.format == "json") "messages.json" else "messages.txt")) }
            val uri = FileProvider.getUriForFile(context, context.packageName + ".fileprovider", archive)
            uri to summary
        } finally { staging.deleteRecursively() }
    }

    suspend fun exportSelectionToZip(context: Context, sessionIds: List<String>, repository: ChatRepository): Uri = withContext(Dispatchers.IO) {
        require(sessionIds.isNotEmpty()) { "Select at least one conversation" }
        val staging = File(context.cacheDir, "export-staging/${UUID.randomUUID()}")
        check(staging.mkdirs()) { "Could not create export directory" }
        val shared = File(context.cacheDir, "shared").apply { mkdirs() }
        val archive = File(shared, "conversations-${UUID.randomUUID()}.zip")
        try {
            ZipOutputStream(archive.outputStream()).use { zip ->
                sessionIds.distinct().forEachIndexed { index, id ->
                    coroutineContext.ensureActive()
                    val session = repository.getSession(id) ?: error("A selected conversation was deleted. Select the conversations again.")
                    val folder = File(staging, "conversation-${index + 1}").apply { mkdirs() }
                    val summary = messages(folder, session, repository, "json")
                    messages(folder, session, repository, "text")
                    metadata(folder, session, summary)
                    appendDirectory(zip, folder, "${folder.name}/", listOf("session.json", "messages.json", "messages.txt"))
                }
            }
            FileProvider.getUriForFile(context, context.packageName + ".fileprovider", archive)
        } catch (error: Throwable) {
            archive.delete()
            throw error
        } finally { staging.deleteRecursively() }
    }

    private suspend fun messages(folder: File, session: ChatSessionEntity, repository: ChatRepository, format: String): Summary {
        val total = repository.messageCount(session.id)
        var done = 0
        var first: Long? = null
        var last: Long? = null
        var images = 0
        var videos = 0
        var estimate = 0L
        File(folder, if (format == "json") "messages.json" else "messages.txt").bufferedWriter().use { writer ->
            writer.write(if (format == "json") "[" else "${session.title ?: "Conversation"}\n\n")
            var offset = 0
            while (offset < total) {
                coroutineContext.ensureActive()
                val page = repository.loadMessagePageRaw(session.id, offset, 50)
                if (page.isEmpty()) break
                for (message in page) {
                    coroutineContext.ensureActive()
                    val parts = try { JSONArray(message.partsJson) } catch (_: Exception) { null }
                    if (parts != null) for (index in 0 until parts.length()) {
                        when (parts.optJSONObject(index)?.optString("type")) { "image" -> images++; "video" -> videos++ }
                    }
                    val text = if (format == "json") {
                        if (done > 0) writer.write(",")
                        JSONObject().put("id", message.id).put("role", message.role).put("content", message.partsJson)
                            .put("created_at", message.createdAt).toString()
                    } else {
                        val content = if (parts == null) message.partsJson else (0 until parts.length()).mapNotNull { index ->
                            parts.optJSONObject(index)?.takeIf { it.optString("type") == "text" }?.optString("value", "")
                                ?.let(::withoutAttachmentInventory)?.takeIf { it.isNotEmpty() }
                        }.joinToString("\n")
                        "${if (message.role == "user") "You" else "Assistant"}: $content\n\n"
                    }
                    writer.write(text)
                    estimate += text.length
                    if (first == null) first = message.createdAt
                    last = message.createdAt
                    done++
                }
                offset += page.size
                if (page.size < 50) break
            }
            if (format == "json") writer.write("]")
        }
        return Summary(format, done, first, last, images, videos, estimate)
    }

    private fun metadata(folder: File, session: ChatSessionEntity, summary: Summary) {
        val objectValue = JSONObject().put("id", session.id).put("title", session.title.orEmpty()).put("model_id", session.modelId)
            .put("created_at", session.createdAt).put("message_count", summary.messageCount)
            .put("first_created_at", summary.firstCreatedAt).put("last_created_at", summary.lastCreatedAt)
            .put("image_attachments", summary.imageAttachments).put("video_attachments", summary.videoAttachments).put("format", summary.format)
        File(folder, "session.json").writeText(objectValue.toString(2))
    }

    private suspend fun appendDirectory(zip: ZipOutputStream, directory: File, prefix: String, names: List<String>) {
        for (name in names) {
            val file = File(directory, name)
            coroutineContext.ensureActive()
            zip.putNextEntry(ZipEntry(prefix + file.relativeTo(directory).invariantSeparatorsPath))
            file.inputStream().use { it.copyTo(zip) }
            zip.closeEntry()
        }
    }

    /** The attached-files inventory is written for the model, so a readable export leaves it out. */
    private fun withoutAttachmentInventory(text: String): String {
        val start = text.indexOf("<user-attached-files>")
        if (start < 0) return text
        val closing = "</user-attached-files>"
        val end = text.indexOf(closing, start)
        return (text.substring(0, start) + if (end >= 0) text.substring(end + closing.length) else "").trim()
    }
}
