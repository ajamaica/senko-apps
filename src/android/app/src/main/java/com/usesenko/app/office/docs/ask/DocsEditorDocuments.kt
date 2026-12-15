package com.usesenko.app.office.docs.ask

import android.content.Context
import android.content.Intent
import com.usesenko.app.office.OfficeEnvironment
import com.usesenko.app.office.OfficeOpenDocuments
import com.usesenko.app.office.editor.OfficeEditorActivity
import com.usesenko.app.ui.editor.host.DocumentRef
import com.usesenko.app.ui.editor.host.EditorDocumentCatalog
import java.io.File

/**
 * Docs in the chat list (phase 5 plan, "Chat-list routing"; Task 6): a chat that belongs to a Word document lists
 * `senko_docs_edit` while the file is closed, and a tap on it opens the document with Ask Senko's panel at half.
 * Registered at app start, next to Sheets. iOS twin: DocsEditorDocuments in DocsAskLaunch.swift.
 */
object DocsEditorDocuments {
    const val KIND = "docs"

    fun register(app: Context) {
        val appContext = app.applicationContext
        EditorDocumentCatalog.register(KIND, listOf(DocsAsk.TOOL)) { context, ref ->
            open(ref, OfficeEnvironment.documentsDir(appContext)) { file ->
                val intent = OfficeEditorActivity.intent(context, file, ask = true)
                if (context !is android.app.Activity) intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                context.startActivity(intent)
            }
        }
    }

    /**
     * Opens the document [ref] names with the panel ([launch] gets its file). The file is found by its id in [folder] (the
     * Office Documents folder, [DocsDocumentId.fileFor]), so a rename inside it keeps working, and a copy never answers for
     * the original. False when no document has that id any more: the row then opens as a plain chat. A document already
     * open in an editor ([alreadyOpen]) starts no second one: two editors would each hold and save the same file. The row
     * counts as handled (true); the open editor stays where it is.
     */
    fun open(
        ref: DocumentRef,
        folder: File,
        alreadyOpen: (File) -> Boolean = { OfficeOpenDocuments.model(it) != null },
        launch: (File) -> Unit,
    ): Boolean {
        if (ref.kind != KIND) return false
        val file = DocsEditorHost.fileFor(ref.id, folder) ?: return false
        if (!alreadyOpen(file)) launch(file)
        return true
    }
}
