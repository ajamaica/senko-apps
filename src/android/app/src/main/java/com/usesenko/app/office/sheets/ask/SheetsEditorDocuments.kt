package com.usesenko.app.office.sheets.ask

import android.content.Context
import android.content.Intent
import com.usesenko.app.office.OfficeEnvironment
import com.usesenko.app.office.sheets.SheetsActivity
import com.usesenko.app.ui.editor.host.DocumentRef
import com.usesenko.app.ui.editor.host.EditorDocumentCatalog
import java.io.File

/**
 * Sheets in the chat list (phase 3 plan, "Chat-list routing"; Task 10): a chat that belongs to a spreadsheet lists
 * `senko_sheets` while the file is closed, and a tap on it opens the spreadsheet with Ask Senko's panel at half.
 * Registered at app start. iOS twin: SheetsEditorDocuments in SheetsAskLaunch.swift.
 */
object SheetsEditorDocuments {
    const val KIND = "sheets"

    fun register(app: Context) {
        val appContext = app.applicationContext
        EditorDocumentCatalog.register(KIND, listOf(SheetsAsk.TOOL)) { context, ref ->
            open(ref, OfficeEnvironment.documentsDir(appContext)) { file ->
                val intent = SheetsActivity.intent(context, file, ask = true)
                if (context !is android.app.Activity) intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                context.startActivity(intent)
            }
        }
    }

    /**
     * Opens the spreadsheet [ref] names with the panel ([launch] gets its file). The file is found by its id in [folder]
     * (the Office Documents folder, [SheetsEditorHost.fileFor]), so a rename inside it keeps working, and a copy made
     * outside Senko never answers for the original. False when no spreadsheet has that id any more: the row then opens as
     * a plain chat.
     */
    fun open(ref: DocumentRef, folder: File, launch: (File) -> Unit): Boolean {
        if (ref.kind != KIND) return false
        val file = SheetsEditorHost.fileFor(ref.id, folder) ?: return false
        launch(file)
        return true
    }
}
