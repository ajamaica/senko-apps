package com.usesenko.app.office.docs.editor

import com.usesenko.app.office.core.DocumentStore
import com.usesenko.app.office.docs.core.DocsEngine
import com.usesenko.app.office.editor.OfficeEditorModel
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

/**
 * How the Docs editor gets its WordCraft session (iOS: DocsEditorSetup.swift): every Docs document opens in the Docs
 * editor with the WordCraft canvas, following the system's dark mode, and the engine warms up when Office opens.
 */
object DocsEditorSetup {
    /**
     * Opens the model's file in WordCraft and attaches the canvas: the editor's commands run on WordCraft and its `.docx`
     * is what the model's session writes. The file is read off the main thread (D2 review M-6), inside its pinned folder
     * without following a link (DocumentStore.readInPlace); false when it can't be read that way or WordCraft refuses it, so the screen shows its can't-open message. Main thread.
     */
    suspend fun attach(model: OfficeEditorModel): Boolean {
        val target = model.session.target
        val bytes = withContext(Dispatchers.IO) { runCatching { DocumentStore.readInPlace(target) }.getOrNull() } ?: return false
        val canvas = DocsCanvasSession()
        model.attachWordCraft(canvas)
        canvas.open(target.name, bytes)
        canvas.idle()
        return canvas.isOpen
    }

    private val warmScope = CoroutineScope(SupervisorJob() + Dispatchers.Default)

    /** Takes the font feed and WordCraft's first layout off the first open (D2 gate c). */
    fun warmUp() {
        if (warmed) return
        warmed = true
        warmScope.launch { DocsEngine.warmUp() }
    }

    /** Once per process (Office can open many times). Main thread. */
    private var warmed = false
}
