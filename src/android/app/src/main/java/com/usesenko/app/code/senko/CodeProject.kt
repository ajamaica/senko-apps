package com.usesenko.app.code.senko

import com.usesenko.app.code.core.CodeProjectId
import com.usesenko.app.code.core.CodeProjectLocation
import com.usesenko.app.code.core.CodeRecent
import com.usesenko.app.ui.editor.host.DocumentRef
import java.io.File

/**
 * An open Code project as its Senko chat sees it: the folder's id, its name, where it is on this device and where the
 * runtime sees it. iOS twin: Code/Senko/CodeProject.swift.
 */
data class CodeProject(
    val id: CodeProjectId,
    val title: String,
    /** The project's folder on this device. */
    val hostRoot: File,
    /** The folder inside the runtime, for a library project; null for a folder the person opened elsewhere. */
    val guestRoot: String?,
) {
    constructor(recent: CodeRecent, hostRoot: File) : this(recent.id, recent.title, hostRoot, when (val location = recent.location) {
        is CodeProjectLocation.Library -> GUEST_LIBRARY + location.name
        is CodeProjectLocation.Folder -> null
    })

    /**
     * The project's chat: kind "code", the folder's id (a lowercase UUID, as [CodeProjectId] keeps it) and the name,
     * which is display only and taken fresh on every open.
     */
    val documentRef: DocumentRef get() = DocumentRef(CodeEditorHost.KIND, id.raw, title)

    companion object {
        /** Code's library as the runtime sees it (`filesDir/senko-global/shared/Code`). */
        const val GUEST_LIBRARY = "/var/senko/shared/Code/"
    }
}
