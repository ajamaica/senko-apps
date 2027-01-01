package com.usesenko.app.office.sheets

import com.usesenko.app.office.core.DocumentStore
import java.io.File
import java.util.UUID

/**
 * Share › Export as PDF and Print (R5): the workbook as GridCraft prints it (`SS_SAVE_AS pdf`, every sheet; the engine
 * takes no sheet or range options yet), written beside the other Office exports. iOS mirror: SheetsExport.swift.
 */
object SheetsExport {
    const val PDF_MIME = "application/pdf"

    /** Whether [bytes] start as a PDF file does (`%PDF-`). */
    fun isPdf(bytes: ByteArray): Boolean =
        bytes.size >= 5 && bytes[0] == '%'.code.toByte() && bytes[1] == 'P'.code.toByte() && bytes[2] == 'D'.code.toByte() &&
            bytes[3] == 'F'.code.toByte() && bytes[4] == '-'.code.toByte()

    /** The PDF's file name: the spreadsheet's title as Documents names it ("Budget.pdf"). */
    fun pdfName(file: File): String = DocumentStore.sanitized(file.nameWithoutExtension.ifBlank { SheetFiles.NEW_TITLE }, "pdf") + ".pdf"

    /**
     * Writes [bytes] as [name] in a folder of its own under [root] (OfficeExport.root, under the FileProvider's `share/`
     * root, swept by OfficeExportCleanup after an hour), so two exports of one title never clash. Blocking.
     */
    fun write(root: File, name: String, bytes: ByteArray): File {
        val folder = File(root, UUID.randomUUID().toString())
        if (!folder.isDirectory && !folder.mkdirs()) throw java.io.IOException("Could not create ${folder.path}")
        return File(folder, name).also { it.writeBytes(bytes) }
    }
}
