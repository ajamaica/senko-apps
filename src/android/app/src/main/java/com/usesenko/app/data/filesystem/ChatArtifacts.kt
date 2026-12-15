package com.usesenko.app.data.storage

import java.io.File

/** One top-level item a chat made or was given: a file or folder directly inside its workspace or attachments folder. */
data class ChatArtifact(
    val sessionId: String,
    val chatTitle: String,
    val folder: String,
    val name: String,
    val isDirectory: Boolean,
    val fileCount: Int,
    val size: Long,
) {
    val id: String get() = "$sessionId/$relativePath"
    /** Relative to the chat folder: `workspace/report.pdf`. */
    val relativePath: String get() = "$folder/$name"
}

/**
 * Lists a chat's files for the delete dialog and moves the ones the user keeps to
 * `senko-global/shared/Kept from chats/<chat title>/`, where Files and every chat can reach them.
 */
object ChatArtifacts {
    /** `offloads` and `browser` are the agent's own working data and always go with the chat. */
    val FOLDERS = listOf("workspace", "attachments")
    const val KEPT_FOLDER = "Kept from chats"

    fun sessionDir(filesDir: File, sessionId: String) = File(filesDir, "senko-sessions/$sessionId")
    fun sharedDir(filesDir: File) = File(filesDir, "senko-global/shared")

    fun list(filesDir: File, sessionId: String, title: String): List<ChatArtifact> = FOLDERS.flatMap { folder ->
        val dir = File(sessionDir(filesDir, sessionId), folder)
        (dir.listFiles() ?: emptyArray()).filterNot { it.name.startsWith(".") }.mapNotNull { child ->
            if (child.isDirectory) {
                val files = child.walkTopDown().onEnter { it == child || !it.name.startsWith(".") }
                    .filter { it.isFile && !it.name.startsWith(".") }.toList()
                if (files.isEmpty()) null
                else ChatArtifact(sessionId, title, folder, child.name, true, files.size, files.sumOf { it.length() })
            } else if (child.isFile) ChatArtifact(sessionId, title, folder, child.name, false, 1, child.length())
            else null
        }.sortedWith(compareBy(String.CASE_INSENSITIVE_ORDER) { it.name })
    }

    /** Moves `items` (all from one chat); returns each move, source to destination. Failed items stay and go with the chat. */
    fun keep(filesDir: File, items: List<ChatArtifact>): List<Pair<File, File>> {
        val first = items.firstOrNull() ?: return emptyList()
        val target = unique(File(File(sharedDir(filesDir), KEPT_FOLDER), folderTitle(first.chatTitle)))
        if (!target.mkdirs() && !target.isDirectory) return emptyList()
        val moves = items.mapNotNull { item ->
            val source = File(sessionDir(filesDir, item.sessionId), item.relativePath)
            val destination = unique(File(target, item.name))
            val moved = source.renameTo(destination) || runCatching {
                source.copyRecursively(destination, overwrite = false)
            }.getOrElse { destination.deleteRecursively(); false }
            if (moved) source to destination else null
        }
        if (moves.isEmpty()) target.delete()
        return moves
    }

    /** A folder name from a chat title: no path separators, no leading dot, at most 80 characters. */
    fun folderTitle(title: String): String {
        val cleaned = title.map { if (it == '/' || it == '\\' || it == ':' || it.isISOControl()) ' ' else it }.joinToString("")
            .trim().trim('.').take(80).trim()
        return cleaned.ifEmpty { "Chat" }
    }

    /** `file`, or `name 2.ext`, `name 3.ext`… when something is already there. */
    fun unique(file: File): File {
        if (!file.exists()) return file
        val ext = if (file.isDirectory) "" else file.extension
        val stem = if (ext.isEmpty()) file.name else file.nameWithoutExtension
        return generateSequence(2) { it + 1 }
            .map { File(file.parentFile, if (ext.isEmpty()) "$stem $it" else "$stem $it.$ext") }
            .first { !it.exists() }
    }
}
