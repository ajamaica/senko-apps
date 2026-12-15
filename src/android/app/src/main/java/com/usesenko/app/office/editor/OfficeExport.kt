package com.usesenko.app.office.editor

import android.content.Context
import com.usesenko.app.office.core.DocumentStore
import java.io.File
import java.util.UUID

/**
 * Share and export files (design spec §6 top bar: `.docx`, PDF; ⋯: Markdown). WordCraft makes the PDF and the
 * Markdown (`WD_SAVE_AS pdf`, `WD_MARKDOWN`); this only places the bytes. Each export gets its own folder under
 * [root], because a share target may stage files by name. iOS mirror: OfficeExport.swift.
 */
object OfficeExport {
    /** The shared export folder, under the FileProvider's `share/` root. */
    fun root(context: Context): File = File(context.cacheDir, "share/office-export")

    /** Where Insert › Camera stages its captures (FileProvider's `share/` root); each file is deleted once read. */
    fun cameraRoot(context: Context): File = File(context.cacheDir, "share/office-camera")

    /** [data] as `title.ext` in its own folder. */
    fun file(data: ByteArray, title: String, ext: String, root: File): File =
        inFolder(root) { File(it, "${DocumentStore.sanitized(title)}.$ext").apply { writeBytes(data) } }

    /** A copy of [file] in its own export folder, safe to hand to the share sheet. */
    fun copy(file: File, root: File): File = inFolder(root) { file.copyTo(File(it, file.name)) }

    /** Runs [write] in a fresh `root/<UUID>/` folder, which is removed again when [write] throws. */
    private fun inFolder(root: File, write: (File) -> File): File {
        val folder = File(root, UUID.randomUUID().toString())
        if (!folder.mkdirs()) throw java.io.IOException("Could not create ${folder.path}")
        try {
            return write(folder)
        } catch (e: Exception) {
            folder.deleteRecursively()
            throw e
        }
    }
}
