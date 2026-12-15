package com.usesenko.app.office

import com.usesenko.app.office.editor.OfficeEditorModel
import com.usesenko.app.office.sheets.agent.SheetsAgentEditor
import java.io.File
import java.lang.ref.WeakReference

/**
 * The documents open in a Senko editor (SPEC.md "Agent tool and Draft with Senko" F.1, F.6):
 * `senko-docs` reads and edits these through their editor and never writes their file.
 *
 * A document is open from when the editor shows it until it really closes: Done, Close
 * Without Saving, Delete, or the editor going away (its model released). Going to the
 * background, sharing, or a picker or dialog covering the editor keeps it open. Lookups
 * compare resolved files (B.1), using the session's current file, so a rename is followed.
 * Main thread only. iOS mirror: OfficeOpenDocuments.swift.
 */
object OfficeOpenDocuments {
    private val models = mutableListOf<WeakReference<OfficeEditorModel>>()

    private fun live(): List<OfficeEditorModel> {
        models.removeAll { it.get() == null }
        return models.mapNotNull { it.get() }
    }

    fun register(model: OfficeEditorModel) {
        if (model.deleted) return
        unregister(model)
        models += WeakReference(model)
    }

    fun unregister(model: OfficeEditorModel) {
        models.removeAll { it.get() == null || it.get() === model }
    }

    /** The editor showing [file], compared as resolved files. */
    fun model(file: File): OfficeEditorModel? {
        val wanted = resolved(file) ?: return null
        return live().lastOrNull { !it.deleted && resolved(it.session.target) == wanted }
    }

    /** The editor shown most recently. */
    val current: OfficeEditorModel? get() = live().lastOrNull { !it.deleted }

    /** Spreadsheets open on a Sheets screen, by resolved path, with how many screens show each. */
    private val sheets = HashMap<String, Int>()

    /**
     * A Sheets screen shows [file]. Returns false when another screen already shows it: two engines
     * saving one file would overwrite each other, so the later screen opens it read-only.
     */
    fun registerSheet(file: File): Boolean {
        val key = resolved(file)?.path ?: file.path
        val count = sheets[key] ?: 0
        sheets[key] = count + 1
        return count == 0
    }

    fun unregisterSheet(file: File) {
        val key = resolved(file)?.path ?: file.path
        val count = sheets[key] ?: return
        if (count <= 1) sheets.remove(key) else sheets[key] = count - 1
    }

    /** Whether a Sheets screen shows [file]. */
    fun isSheetOpen(file: File): Boolean = sheets.containsKey(resolved(file)?.path ?: file.path)

    /** The Sheets screens that edit their file (never a read-only second window): `senko-sheets` edits through them. */
    private val sheetEditors = mutableListOf<WeakReference<SheetsAgentEditor>>()

    fun registerSheetEditor(editor: SheetsAgentEditor) {
        unregisterSheetEditor(editor)
        sheetEditors += WeakReference(editor)
    }

    fun unregisterSheetEditor(editor: SheetsAgentEditor) {
        sheetEditors.removeAll { it.get() == null || it.get() === editor }
    }

    /** The editor that edits [file], compared as resolved files (R4 "Live editor coordination"). */
    fun sheetEditor(file: File): SheetsAgentEditor? {
        val wanted = resolved(file) ?: return null
        sheetEditors.removeAll { it.get() == null }
        return sheetEditors.mapNotNull { it.get() }.lastOrNull { resolved(it.file) == wanted }
    }

    private fun resolved(file: File): File? = try {
        file.canonicalFile
    } catch (e: Exception) {
        null
    }
}
