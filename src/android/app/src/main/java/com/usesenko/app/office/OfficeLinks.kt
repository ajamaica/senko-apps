package com.usesenko.app.office

import android.content.Context
import com.usesenko.app.office.core.DocsCard
import java.io.File

/**
 * Which files a chat link or a `document` card opens in the Senko Docs editor: a `.docx`
 * directly in the Documents folder, compared as resolved files (SPEC.md "Agent tool and Draft
 * with Senko" B.1, G); and which open on the Sheets screen: an `.xlsx`, `.xlsm` or `.csv` there.
 * Anything else keeps the chat's usual preview. iOS mirror: OfficeLinks.swift.
 *
 * A Documents folder that is a link (the guest can replace `/var/senko/shared/Documents`) opens nothing: its
 * target's files are not documents. The editors then read the file inside the pinned folder
 * ([com.usesenko.app.office.core.DocumentStore.readInPlace]), so a link swapped in after this check fails the open.
 */
object OfficeLinks {
    /** [documentsDir] resolved, unless it is a link itself (spelled from its parent's resolved path); else null. */
    private fun realFolder(documentsDir: File): File? = try {
        val above = documentsDir.absoluteFile.parentFile?.canonicalFile
        val spelled = if (above == null) documentsDir.absoluteFile else File(above, documentsDir.name)
        if (java.nio.file.Files.isSymbolicLink(spelled.toPath())) null else documentsDir.canonicalFile
    } catch (e: Exception) {
        null
    }

    fun editableDocument(context: Context, file: File): File? = editableDocument(OfficeEnvironment.documentsDir(context), file)

    /** The document's resolved file, or null when [file] isn't a `.docx` directly in [documentsDir]. */
    fun editableDocument(documentsDir: File, file: File): File? {
        val real = try {
            file.canonicalFile
        } catch (e: Exception) {
            return null
        }
        val folder = realFolder(documentsDir) ?: return null
        if (real.parentFile != folder || !real.isFile) return null
        if (!DocsCard.hasDocxExtension(real.name) || DocsCard.stem(real.name).isEmpty()) return null
        return real
    }

    fun editableSheet(context: Context, file: File): File? = editableSheet(OfficeEnvironment.documentsDir(context), file)

    /** The spreadsheet's resolved file, or null when [file] isn't an `.xlsx`, `.xlsm` or `.csv` directly in [documentsDir]. */
    fun editableSheet(documentsDir: File, file: File): File? {
        val real = try {
            file.canonicalFile
        } catch (e: Exception) {
            return null
        }
        val folder = realFolder(documentsDir) ?: return null
        if (real.parentFile != folder || !real.isFile) return null
        if (!com.usesenko.app.office.sheets.SheetFiles.isSheet(real.name) || real.name.startsWith(".")) return null
        return real
    }

    fun cardDocument(context: Context, path: String): File? = cardDocument(OfficeEnvironment.documentsDir(context), path)

    /** A card's `path` (`/var/senko/shared/Documents/F`) as the document's file, when it is one. */
    fun cardDocument(documentsDir: File, path: String): File? {
        val name = DocsCard.fileName(path) ?: return null
        return editableDocument(documentsDir, File(documentsDir, name))
    }
}
