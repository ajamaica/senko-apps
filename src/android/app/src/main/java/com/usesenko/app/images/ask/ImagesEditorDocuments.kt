package com.usesenko.app.images.ask

import android.content.Context
import android.content.Intent
import com.usesenko.app.images.ImagesModel
import com.usesenko.app.images.ui.ImagesActivity
import com.usesenko.app.ui.editor.host.DocumentRef
import com.usesenko.app.ui.editor.host.EditorDocumentCatalog
import java.io.File
import java.nio.file.Files
import java.util.UUID

/**
 * Photos in the chat list (phase 4 plan, "Chat-list routing"): a chat that belongs to an image lists `senko_images` and
 * `senko_picture` while the image is closed, and a tap on it opens the image with Ask Senko's panel at half. Registered at
 * app start. iOS twin: ImagesEditorDocuments in ImagesAskLaunch.swift.
 */
object ImagesEditorDocuments {
    const val KIND = "photos"

    fun register(app: Context) {
        val appContext = app.applicationContext
        EditorDocumentCatalog.register(KIND, listOf(ImagesAsk.TOOL, ImagesAsk.PICTURE_TOOL)) { context, ref ->
            open(ref, ImagesModel.defaultRoot(appContext)) { id ->
                val intent = ImagesActivity.intent(context, id, ask = true)
                if (context !is android.app.Activity) intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                context.startActivity(intent)
            }
        }
    }

    /**
     * Opens the image [ref] names with the panel ([launch] gets its project id). The image is found by its project id (the
     * `.pcraft` file name in [folder], the Images store), so a rename keeps working. False when no image has that id any
     * more, or the ref isn't an image's: the row then opens as a plain chat.
     */
    fun open(ref: DocumentRef, folder: File, launch: (UUID) -> Unit): Boolean {
        if (ref.kind != KIND) return false
        val id = runCatching { UUID.fromString(ref.id) }.getOrNull() ?: return false
        if (find(folder, id) == null) return false
        launch(id)
        return true
    }

    /** The image file in [folder] whose project id is [id], or null. */
    fun find(folder: File, id: UUID): File? =
        File(folder, "$id.pcraft").takeIf { it.isFile && !Files.isSymbolicLink(it.toPath()) }
}
