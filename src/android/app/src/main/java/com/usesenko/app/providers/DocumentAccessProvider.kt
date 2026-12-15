package com.usesenko.app.providers

import android.database.Cursor
import android.database.MatrixCursor
import android.os.CancellationSignal
import android.os.ParcelFileDescriptor
import android.provider.DocumentsContract
import android.provider.DocumentsProvider
import android.webkit.MimeTypeMap
import com.usesenko.app.R
import com.usesenko.app.security.AppLock
import java.io.File
import java.io.FileNotFoundException

class SenkoDocumentsProvider : DocumentsProvider() {
    companion object {
        internal fun resolveDocumentFile(root: File, documentId: String): File {
            val base = root.canonicalFile
            if (documentId == "root") return base
            val parts = documentId.split('/')
            if (parts.firstOrNull() !in setOf("shared", "memory", "skills") || parts.any { it.isEmpty() || it.startsWith('.') || it == "logs" }) {
                throw FileNotFoundException("Invalid path: $documentId")
            }
            val target = File(base, documentId)
            if (target.canonicalFile != target.absoluteFile) throw FileNotFoundException("Invalid path: $documentId")
            return target
        }

        internal fun isDescendant(root: File, parentId: String, childId: String): Boolean = try {
            val parent = resolveDocumentFile(root, parentId)
            val child = resolveDocumentFile(root, childId)
            child.path.startsWith(parent.path + File.separator)
        } catch (_: Exception) { false }

        internal fun uniqueFile(parent: File, name: String): File {
            val dot = name.lastIndexOf('.')
            val stem = if (dot <= 0) name else name.substring(0, dot)
            val extension = if (dot <= 0) "" else name.substring(dot)
            var candidate = File(parent, name)
            var suffix = 0
            while (candidate.exists()) candidate = File(parent, "$stem (${++suffix})$extension")
            return candidate
        }

        internal fun safeDisplayName(name: String): String {
            val normalized = name.replace('/', '_').replace("..", "_").trim()
            if (normalized.isEmpty() || normalized.startsWith('.') || normalized == "logs") throw FileNotFoundException("Invalid name: $name")
            return normalized
        }
    }

    override fun onCreate(): Boolean = true

    override fun queryRoots(projection: Array<String>?): Cursor {
        val columns = projection ?: arrayOf("root_id", "flags", "icon", "title", "document_id", "mime_types")
        return MatrixCursor(columns).apply {
            if (!AppLock.isLockDue(requireNotNull(context))) {
                val values = mapOf("root_id" to "senko-root", "flags" to 18, "icon" to R.mipmap.ic_launcher,
                    "title" to "Senko", "document_id" to "root", "mime_types" to "*/*")
                addRow(columns.map { values[it] })
            }
            setNotificationUri(requireNotNull(context).contentResolver,
                DocumentsContract.buildRootsUri("${requireNotNull(context).packageName}.documents"))
        }
    }

    override fun queryDocument(documentId: String, projection: Array<String>?): Cursor {
        unlocked()
        val file = resolve(documentId)
        if (!file.exists()) throw FileNotFoundException("Missing document: $documentId")
        return documents(projection).apply { append(documentId, file) }
    }

    override fun queryChildDocuments(parentDocumentId: String, projection: Array<String>?, sortOrder: String?): Cursor {
        unlocked()
        val parent = resolve(parentDocumentId)
        return documents(projection).apply {
            for (file in parent.listFiles().orEmpty()) {
                val id = if (parentDocumentId == "root") file.name else "$parentDocumentId/${file.name}"
                val valid = try { resolve(id) } catch (_: FileNotFoundException) { continue }
                append(id, valid)
            }
        }
    }

    override fun isChildDocument(parentDocumentId: String, documentId: String): Boolean {
        return try {
            unlocked()
            val parent = resolve(parentDocumentId)
            val child = resolve(documentId)
            child.path.startsWith(parent.path + File.separator)
        } catch (_: Exception) { false }
    }

    override fun openDocument(documentId: String, mode: String, signal: CancellationSignal?): ParcelFileDescriptor {
        unlocked()
        signal?.throwIfCanceled()
        val file = resolve(documentId)
        val access = ParcelFileDescriptor.parseMode(mode)
        if (access and ParcelFileDescriptor.MODE_WRITE_ONLY != 0 && documentId.substringBefore('/') in setOf("memory", "skills")) {
            writable(documentId, allowSharedRoot = true)
        }
        return ParcelFileDescriptor.open(file, access)
    }

    override fun createDocument(parentDocumentId: String, mimeType: String, displayName: String): String {
        unlocked()
        val folder = resolve(parentDocumentId)
        writable(parentDocumentId, allowSharedRoot = true)
        if (!folder.isDirectory) throw FileNotFoundException("Not a folder: $parentDocumentId")
        val candidate = uniqueFile(folder, safeDisplayName(displayName))
        val created = if (mimeType == DocumentsContract.Document.MIME_TYPE_DIR) candidate.mkdir() else candidate.createNewFile()
        if (!created) throw FileNotFoundException("Failed to create ${candidate.name}")
        return "$parentDocumentId/${candidate.name}"
    }

    override fun renameDocument(documentId: String, displayName: String): String {
        unlocked()
        val file = resolve(documentId)
        writable(documentId, allowSharedRoot = false)
        val name = safeDisplayName(displayName)
        val destination = File(file.parentFile, name)
        if (destination.exists()) throw FileNotFoundException("Name already in use: $name")
        if (!file.renameTo(destination)) throw FileNotFoundException("Failed to rename $documentId")
        return documentId.substringBeforeLast('/') + "/" + name
    }

    override fun deleteDocument(documentId: String) {
        unlocked()
        val file = resolve(documentId)
        writable(documentId, allowSharedRoot = false)
        if (!file.exists()) return
        try {
            DocumentDeletion.remove(globalDirectory(), documentId)
        } catch (failure: Exception) {
            throw FileNotFoundException("Failed to delete $documentId").apply { initCause(failure) }
        }
    }

    private fun unlocked() {
        if (AppLock.isLockDue(requireNotNull(context))) throw FileNotFoundException("Senko is locked")
    }

    private fun globalDirectory(): File = File(requireNotNull(context).filesDir, "senko-global").apply { mkdirs() }.canonicalFile

    private fun resolve(id: String): File = resolveDocumentFile(globalDirectory(), id)

    private fun writable(id: String, allowSharedRoot: Boolean) {
        if (!(id.startsWith("shared/") || allowSharedRoot && id == "shared")) {
            throw UnsupportedOperationException("${id.substringBefore('/')} is read-only")
        }
    }

    private fun documents(projection: Array<String>?): MatrixCursor = MatrixCursor(projection ?: arrayOf(
        "document_id", "mime_type", "_display_name", "last_modified", "flags", "_size"))

    private fun MatrixCursor.append(id: String, file: File) {
        val directory = file.isDirectory
        val flags = when {
            id == "root" -> 0
            id == "shared" -> 8
            id == "memory" || id == "skills" -> 32
            id.startsWith("shared/") -> if (directory) 76 else 70
            else -> 0
        }
        val mime = if (directory) DocumentsContract.Document.MIME_TYPE_DIR else
            MimeTypeMap.getSingleton().getMimeTypeFromExtension(file.extension.lowercase()) ?: "application/octet-stream"
        val values = mapOf("document_id" to id, "mime_type" to mime,
            "_display_name" to if (id == "root") "Senko" else file.name,
            "last_modified" to file.lastModified(), "flags" to flags, "_size" to if (directory) 0L else file.length())
        addRow(columnNames.map { values[it] })
    }
}
