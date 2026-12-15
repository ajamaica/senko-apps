package com.usesenko.app.office.docs.ask

import androidx.annotation.VisibleForTesting
import com.usesenko.app.office.core.OfficeDocumentId
import java.io.File

/**
 * A Word document's stable id (phase 5 plan, stable id; ruling R1): a UUID in the file's `user.senko.doc.id` extended
 * attribute, stamped with its inode in `user.senko.doc.inode`, by the same rules as Sheets ([OfficeDocumentId]): a rename or
 * a move within the documents folder keeps it, a copy gets a new one. Senko's own writes of the file (the editor's
 * autosave, `senko-docs` and Ask Senko's edits) put it back. An Ask Senko chat's `DocumentRef("docs", id)` carries it, so a
 * chat-list row still finds its document. iOS twin: Office/Docs/Ask/DocsDocumentID.swift (`com.usesenko.doc.id`).
 */
object DocsDocumentId {
    val ATTRIBUTE: String get() = OfficeDocumentId.docs.idKey
    val INODE_ATTRIBUTE: String get() = OfficeDocumentId.docs.inodeKey

    /** The id on [file] when it is this file's own (not a copy's), else null. Assigns and stamps nothing. */
    fun stored(file: File): String? = OfficeDocumentId.docs.stored(file)

    /** [file]'s id: created now when it has none or carries a copied one (the copy gets its own), and stamped again. */
    fun id(file: File): String = OfficeDocumentId.docs.id(file)

    /** The document carrying [id] directly in [folder], wherever its name has moved there; null when it is gone. */
    fun fileFor(id: String, folder: File): File? = OfficeDocumentId.docs.fileFor(id, folder)

    /** Writes [bytes] over [file] atomically and puts its id back on it. */
    fun write(bytes: ByteArray, file: File) = OfficeDocumentId.docs.write(bytes, file)

    @VisibleForTesting
    fun stampWrongInodeForTesting(file: File) = OfficeDocumentId.docs.stampWrongInodeForTesting(file)
}
