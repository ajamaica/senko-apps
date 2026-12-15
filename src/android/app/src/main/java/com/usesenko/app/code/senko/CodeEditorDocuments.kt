package com.usesenko.app.code.senko

import android.content.Context
import android.content.Intent
import com.usesenko.app.code.core.CodeFeature
import com.usesenko.app.code.core.CodeProjectId
import com.usesenko.app.code.core.CodeStore
import com.usesenko.app.code.ui.CodeActivity
import com.usesenko.app.ui.editor.host.DocumentRef
import com.usesenko.app.ui.editor.host.EditorDocumentCatalog
import java.util.UUID

/**
 * Code in the chat list: a project's chat lists Code's stub tools while the project is closed, and a tap on its row
 * opens the project on the Senko tab. Registered at app start only while [CodeFeature] is on. iOS twin:
 * Code/Senko/CodeEditorDocuments.swift.
 */
object CodeEditorDocuments {
    const val KIND = CodeEditorHost.KIND

    /**
     * The row's launch: a CodeActivity already showing a project (manifest `singleTop`) gets the intent
     * (CodeActivity.onNewIntent) and comes forward on Senko, or, for another project, closes and opens that one; none
     * open, a new one starts. Never a second workspace on one project.
     */
    const val LAUNCH_FLAGS = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP or Intent.FLAG_ACTIVITY_SINGLE_TOP

    fun register(app: Context) {
        if (!CodeFeature.isEnabled) return
        val appContext = app.applicationContext
        EditorDocumentCatalog.register(KIND, CodeAgentTools.STUB_DEFINITIONS, ownsShell = true) { context, ref ->
            open(ref, CodeStore.application(appContext)) { id -> context.startActivity(intent(context, id)) }
        }
    }

    /** The row's intent for [project]: CodeActivity on the Senko tab. */
    fun intent(context: Context, project: CodeProjectId): Intent =
        CodeActivity.intent(context, project, tab = CodeActivity.TAB_SENKO).addFlags(LAUNCH_FLAGS)

    /**
     * Shows the project [ref] names ([launch] gets its id). The project is found by its id in Code's recents, so a rename
     * keeps working. False when there is no such project, its folder is gone, or the ref isn't a Code project's: the row
     * then opens as a plain chat.
     */
    fun open(ref: DocumentRef, store: CodeStore, launch: (CodeProjectId) -> Unit): Boolean {
        if (ref.kind != KIND) return false
        val uuid = runCatching { UUID.fromString(ref.id) }.getOrNull() ?: return false
        val id = CodeProjectId(uuid.toString())
        val recent = store.recent(id) ?: return false
        if (runCatching { store.resolve(recent) }.isFailure) return false
        launch(id)
        return true
    }
}
