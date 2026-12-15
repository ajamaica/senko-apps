package com.usesenko.app.videos.ask

import android.content.Context
import android.content.Intent
import com.usesenko.app.ui.editor.host.DocumentRef
import com.usesenko.app.ui.editor.host.EditorDocumentCatalog
import com.usesenko.app.videos.VideosActivity
import java.io.File
import java.nio.file.Files
import java.util.UUID

/**
 * Videos in the chat list (phase 4 plan, "Chat-list routing"): a chat that belongs to a video project lists `senko_videos`
 * while the project is closed, and a tap on it opens the project with Ask Senko's panel at half. Registered at app start.
 * iOS twin: VideosEditorDocuments in VideosAskLaunch.swift.
 */
object VideosEditorDocuments {
    const val KIND = "videos"

    fun register(app: Context) {
        val appContext = app.applicationContext
        EditorDocumentCatalog.register(KIND, listOf(VideosAsk.TOOL)) { context, ref ->
            open(ref, library(appContext)) { id ->
                val intent = VideosActivity.intent(context, id, ask = true)
                if (context !is android.app.Activity) intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                context.startActivity(intent)
            }
        }
    }

    /** The Videos library: one folder per project, named by its id (VideosModel's and senko-videos' library). */
    fun library(context: Context): File = File(context.filesDir, "Videos") // l10n-ok: a folder name

    /**
     * Opens the project [ref] names with the panel ([launch] gets its id). The project is found by its id (its folder's name
     * in [library]), so a rename keeps working. False when no project has that id any more, or the ref isn't a video
     * project's: the row then opens as a plain chat.
     */
    fun open(ref: DocumentRef, library: File, launch: (UUID) -> Unit): Boolean {
        if (ref.kind != KIND) return false
        val id = runCatching { UUID.fromString(ref.id) }.getOrNull() ?: return false
        if (find(library, id) == null) return false
        launch(id)
        return true
    }

    /** The project folder in [library] whose id is [id] (it holds `project.fcproj`), or null. */
    fun find(library: File, id: UUID): File? =
        File(library, id.toString()).takeIf { folder ->
            folder.isDirectory && !Files.isSymbolicLink(folder.toPath()) && File(folder, "project.fcproj").isFile
        }
}
