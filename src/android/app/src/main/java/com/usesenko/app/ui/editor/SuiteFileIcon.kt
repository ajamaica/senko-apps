package com.usesenko.app.ui.editor

import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.outlined.InsertDriveFile
import androidx.compose.material.icons.outlined.Archive
import androidx.compose.material.icons.outlined.AudioFile
import androidx.compose.material.icons.outlined.Code
import androidx.compose.material.icons.outlined.Description
import androidx.compose.material.icons.outlined.Folder
import androidx.compose.material.icons.outlined.Image
import androidx.compose.material.icons.outlined.PictureAsPdf
import androidx.compose.material.icons.outlined.Storage
import androidx.compose.material.icons.outlined.Terminal
import androidx.compose.material.icons.outlined.VideoFile
import androidx.compose.ui.graphics.vector.ImageVector
import java.util.Locale

/**
 * The file-type icon for a file or folder name: the file browser's rows and Code's tree share it. [kind] names the kind
 * ("folder", "image", "code", …); [icon] draws it. iOS twin: Views/EditorKit/SuiteFileIcon.swift.
 */
object SuiteFileIcon {
    val imageTypes = setOf("png", "jpg", "jpeg", "gif", "webp", "bmp", "ico")
    private val imageIcons = imageTypes + "svg"
    val audioTypes = setOf("mp3", "wav", "m4a", "aac", "ogg", "flac")
    val videoTypes = setOf("mp4", "mov", "mkv", "webm", "avi")
    private val archiveIcons = setOf("zip", "tar", "gz", "bz2", "xz", "7z", "rar")
    val codeTypes = setOf("js", "ts", "py", "rb", "go", "rs", "c", "cpp", "h", "java", "kt", "swift", "lua", "php", "pl", "m")
    val shellTypes = setOf("sh", "bash", "zsh", "fish")
    val textIcons = setOf("txt", "md", "yaml", "yml", "xml", "log", "ini", "conf", "cfg", "json", "csv")

    fun kind(name: String, directory: Boolean): String {
        val extension = name.substringAfterLast('.', "").lowercase(Locale.ROOT)
        return when {
            directory -> "folder"
            extension in imageIcons -> "image"
            extension in audioTypes -> "audio"
            extension in videoTypes -> "video"
            extension == "pdf" -> "pdf"
            extension in setOf("apk", "deb", "rpm") -> "package"
            extension in setOf("db", "sqlite", "sqlite3") -> "database"
            extension in setOf("so", "dylib", "a") -> "library"
            extension in archiveIcons -> "archive"
            extension in codeTypes -> "code"
            extension in shellTypes -> "terminal"
            extension in textIcons -> "text"
            else -> "file"
        }
    }

    fun icon(kind: String): ImageVector = when (kind) {
        "folder" -> Icons.Outlined.Folder
        "image" -> Icons.Outlined.Image
        "audio" -> Icons.Outlined.AudioFile
        "video" -> Icons.Outlined.VideoFile
        "pdf" -> Icons.Outlined.PictureAsPdf
        "archive" -> Icons.Outlined.Archive
        "code" -> Icons.Outlined.Code
        "terminal" -> Icons.Outlined.Terminal
        "database" -> Icons.Outlined.Storage
        "text" -> Icons.Outlined.Description
        else -> Icons.AutoMirrored.Outlined.InsertDriveFile
    }

    fun icon(name: String, directory: Boolean): ImageVector = icon(kind(name, directory))
}
