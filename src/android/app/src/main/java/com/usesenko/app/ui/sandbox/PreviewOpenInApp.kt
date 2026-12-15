package com.usesenko.app.ui.sandbox

import android.app.Application
import android.content.Context
import android.net.Uri
import androidx.core.content.FileProvider
import com.usesenko.app.R
import com.usesenko.app.decks.DeckActivity
import com.usesenko.app.decks.DeckModel
import com.usesenko.app.office.OfficeEnvironment
import com.usesenko.app.office.OfficeLinks
import com.usesenko.app.office.core.DocsCard
import com.usesenko.app.office.docs.core.DocsEngine
import com.usesenko.app.office.editor.OfficeEditorActivity
import com.usesenko.app.office.sheets.SheetFiles
import com.usesenko.app.office.sheets.SheetsActivity
import com.usesenko.app.office.sheets.SheetsOpenActivity
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.NonCancellable
import kotlinx.coroutines.withContext
import java.io.File
import java.io.IOException

/**
 * The Senko editor that takes a file, by its name's extension: what a file preview's "Open in …" offers.
 * iOS mirror: OfficeApp (OfficeOpenWith.swift).
 */
internal enum class PreviewApp(val label: Int) {
    DOCS(R.string.identity_docs), SHEETS(R.string.identity_sheets), SLIDES(R.string.identity_slides);

    companion object {
        /** What Documents › Slides imports (OfficeDocumentsScreen's PRESENTATION_EXTENSIONS). */
        private val PRESENTATIONS = setOf("pptx", "potx", "ppsx", DeckModel.EXTENSION)

        fun of(name: String): PreviewApp? = when {
            name.startsWith(".") -> null
            DocsCard.hasDocxExtension(name) -> DOCS
            SheetFiles.isSheet(name) -> SHEETS
            name.substringAfterLast('.', "").lowercase() in PRESENTATIONS && name.substringBeforeLast('.').isNotEmpty() -> SLIDES
            else -> null
        }
    }
}

/**
 * A file preview's "Open in Docs / Sheets / Slides". A file already in the editor's library (the Documents
 * folder) opens as it is. Any other file is imported as a copy first, the way Documents › Import does it
 * (the editor's engine must open it, so a bad file never enters the list), and the copy opens.
 */
internal object PreviewOpenInApp {
    /** A document or spreadsheet in Documents opens in its editor, as a chat link to it does; false for any other file. */
    fun openLibraryFile(context: Context, item: FileItem): Boolean {
        if (item.isDirectory) return false
        val intent = OfficeLinks.editableDocument(context, item.file)?.let { OfficeEditorActivity.intent(context, it) }
            ?: OfficeLinks.editableSheet(context, item.file)?.let { SheetsActivity.intent(context, it) }
            ?: return false
        context.startActivity(intent)
        return true
    }

    /** The editor for [item], by the name the user sees (a guest file's preview copy is named by its hash). */
    fun app(item: FileItem): PreviewApp? = if (item.isDirectory) null else PreviewApp.of(item.name) ?: PreviewApp.of(item.file.name)

    /** Opens [item] in [app]; throws when the editor's engine can't open the file. */
    suspend fun open(context: Context, item: FileItem, app: PreviewApp) {
        val inLibrary = when (app) {
            PreviewApp.DOCS -> OfficeLinks.editableDocument(context, item.file)?.let { OfficeEditorActivity.intent(context, it) }
            PreviewApp.SHEETS -> OfficeLinks.editableSheet(context, item.file)?.let { SheetsActivity.intent(context, it) }
            PreviewApp.SLIDES -> null
        }
        val intent = inLibrary ?: withNamedSource(context, item) { source ->
            when (app) {
                PreviewApp.DOCS -> OfficeEditorActivity.intent(context, importDocument(context, source))
                PreviewApp.SHEETS -> SheetsActivity.intent(context, importSheet(context, source))
                PreviewApp.SLIDES -> DeckActivity.intent(context, presentation(context, source).id)
            }
        }
        context.startActivity(intent)
    }

    /**
     * Runs [work] on [item]'s file under the name the user sees, which names the imported copy. A guest
     * file's preview copy is named by its hash, so it is copied once more under its own name (in a
     * folder the file provider serves, so the import reads that name) and the copy is removed after.
     */
    private suspend fun <T> withNamedSource(context: Context, item: FileItem, work: suspend (File) -> T): T {
        val name = File(item.name).name.takeIf { File(it).extension.equals(item.file.extension, ignoreCase = true) } ?: item.file.name
        if (name == item.file.name) return work(item.file)
        val folder = File(context.cacheDir, "shared/open-in-app/${System.nanoTime()}")
        try {
            val copy = withContext(Dispatchers.IO) {
                folder.mkdirs()
                item.file.copyTo(File(folder, name), overwrite = true)
            }
            return work(copy)
        } finally {
            withContext(NonCancellable + Dispatchers.IO) { folder.deleteRecursively() }
        }
    }

    private suspend fun importDocument(context: Context, file: File): File = withContext(Dispatchers.IO) {
        if (file.length() > SheetsOpenActivity.MAX_SIZE) throw IOException("too large")
        // WordCraft opens it first: a file that isn't a Word document never enters Documents.
        DocsEngine.open(file.name, file.readBytes()).use { it.markdown() }
        OfficeEnvironment.store(context).importCopy(file)
    }

    private suspend fun importSheet(context: Context, file: File): File =
        SheetsOpenActivity.import(context, uri(context, file), PreviewTransfer.mime(file)) ?: throw IOException("not a spreadsheet")

    /** The presentation [file] already is (a `.deckcraft` in the Slides library), else a new one imported from it. */
    private suspend fun presentation(context: Context, file: File): DeckModel.Project = withContext(Dispatchers.IO) {
        val decks = DeckModel.get(context.applicationContext as Application)
        val real = runCatching { file.canonicalFile }.getOrDefault(file)
        val source = uri(context, file)
        decks.office {
            officeList().firstOrNull { runCatching { it.file.canonicalFile }.getOrNull() == real } ?: officeImport(source)
        }
    }

    /** The provider's URI carries the file's name; a file outside the provider's folders is read directly. */
    private fun uri(context: Context, file: File): Uri = try {
        FileProvider.getUriForFile(context, context.packageName + ".fileprovider", file)
    } catch (e: IllegalArgumentException) {
        Uri.fromFile(file)
    }
}
