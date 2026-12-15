package com.usesenko.app.office.sheets.ask

import androidx.annotation.VisibleForTesting
import com.usesenko.app.office.core.OfficeDocumentId
import com.usesenko.app.office.sheets.SheetFiles
import java.io.File

/**
 * A spreadsheet's stable id (phase 3 plan, stable ids): a UUID in the file's `user.senko.sheet.id` extended attribute,
 * stamped with its inode in `user.senko.sheet.inode`. The rules (a rename or a move keeps it, a copy gets a new one, a lone
 * file whose inode changed keeps it, Senko's saves put it back, storage without attributes uses [nameId]) are
 * [OfficeDocumentId]'s, shared with Docs (phase 5, ruling R1); this keeps Sheets' keys and API. iOS twin:
 * Office/Sheets/Agent/SheetsDocumentID.swift (`com.usesenko.sheet.id` / `.inode`).
 */
object SheetsDocumentId {
    const val ATTRIBUTE = "user.senko.sheet.id"
    const val INODE_ATTRIBUTE = "user.senko.sheet.inode"

    private val ids = OfficeDocumentId(ATTRIBUTE, INODE_ATTRIBUTE, SheetFiles::isSheet)

    /** How the attributes and the inode are read and written ([OfficeDocumentId.FileAttributes]). */
    interface FileAttributes : OfficeDocumentId.FileAttributes

    /** The device's: getxattr / setxattr / removexattr and lstat's inode. */
    object OsAttributes : FileAttributes, OfficeDocumentId.FileAttributes by OfficeDocumentId.OsAttributes

    /** Every kind's attributes ([OfficeDocumentId.attributes]): tests swap in NIO. */
    @VisibleForTesting
    var attributes: OfficeDocumentId.FileAttributes
        get() = OfficeDocumentId.attributes
        set(value) {
            OfficeDocumentId.attributes = value
        }

    /** The id on [file] when it is this file's own (not a copy's), else null. Assigns and stamps nothing. */
    fun stored(file: File): String? = ids.stored(file)

    /** Writes [id] on [file], stamped with its inode; false when the file system refuses. */
    fun store(id: String, file: File): Boolean = ids.store(id, file)

    /** [file]'s id: assigned now when it has none or carries a copied one, and stamped with the file's inode now. */
    fun id(file: File): String = ids.id(file)

    /** The spreadsheet carrying [id] directly in [folder], wherever its name has moved there. Assigns nothing. */
    fun fileFor(id: String, folder: File): File? = ids.fileFor(id, folder)

    /** The workbook now lives at [to] (an `.xls` saved as `.xlsx`): its id moves there, and [from] lets it go. */
    fun transfer(from: File, to: File) = ids.transfer(from, to)

    /** Runs [write] (an atomic replace of [file], which drops its attributes) and puts [file]'s id back on it. */
    fun <T> keeping(file: File, write: () -> T): T = ids.keeping(file, write)

    /** The id of a file whose storage holds no attributes: from its name, as DeckModel.nameID. */
    fun nameId(file: File): String = ids.nameId(file)

    @VisibleForTesting
    fun stampWrongInodeForTesting(file: File) = ids.stampWrongInodeForTesting(file)
}
