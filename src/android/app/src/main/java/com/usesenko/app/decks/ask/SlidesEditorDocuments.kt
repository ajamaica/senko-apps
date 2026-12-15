package com.usesenko.app.decks.ask

import android.content.Context
import android.content.Intent
import com.usesenko.app.decks.DeckActivity
import com.usesenko.app.decks.DeckModel
import com.usesenko.app.office.OfficeEnvironment
import com.usesenko.app.ui.editor.host.DocumentRef
import com.usesenko.app.ui.editor.host.EditorDocumentCatalog
import java.io.File
import java.nio.file.Files

/**
 * Slides in the chat list (phase 3 plan, "Chat-list routing"): a chat that belongs to a presentation lists Slides' tools
 * while the deck is closed, and a tap on it opens the deck with Ask Senko's panel at half. Registered at app start. iOS
 * twin: SlidesEditorDocuments.swift.
 */
object SlidesEditorDocuments {
    const val KIND = "slides"

    fun register(app: Context) {
        val appContext = app.applicationContext
        EditorDocumentCatalog.register(KIND, listOf(SlidesAsk.TOOL, SlidesAsk.IMAGE_TOOL)) { context, ref ->
            open(ref, OfficeEnvironment.documentsDir(appContext)) { id ->
                val intent = DeckActivity.intent(context, id, ask = true)
                if (context !is android.app.Activity) intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                context.startActivity(intent)
            }
        }
    }

    /**
     * Opens the presentation [ref] names with the panel ([launch] gets its project id). The deck is found by its project
     * id in [folder] (the Office Documents folder), so a rename or move inside it keeps working. False when no presentation
     * has that id any more: the row then opens as a plain chat.
     */
    fun open(ref: DocumentRef, folder: File, launch: (String) -> Unit): Boolean {
        if (ref.kind != KIND || find(folder, ref.id) == null) return false
        launch(ref.id)
        return true
    }

    /** The presentation file in [folder] whose project id ([DeckModel.idOf]) is [id], or null. */
    fun find(folder: File, id: String): File? = folder.listFiles().orEmpty().firstOrNull { file ->
        !file.name.startsWith(".") && file.extension.lowercase() == DeckModel.EXTENSION && file.isFile &&
            !Files.isSymbolicLink(file.toPath()) && DeckModel.idOf(file) == id
    }
}
