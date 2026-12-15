package com.usesenko.app.office.ui

import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import com.usesenko.app.office.core.DocSummary
import com.usesenko.app.office.core.DocumentStore
import com.usesenko.app.office.docs.core.DocsEngine
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext
import java.io.File
import java.util.UUID

/**
 * State and actions behind the Documents screen (design spec §6). All file
 * work goes through [DocumentStore], so naming and safety rules live in core.
 * No Android types, so it is tested on the JVM. iOS mirror: OfficeDocumentsModel.swift.
 *
 * Every action does blocking file IO, so the screen runs them through [serial]:
 * one at a time, on Dispatchers.IO. One at a time matters because each action ends
 * by assigning [documents]; two overlapping refreshes could land out of order and
 * bring back a deleted row. Writes to Compose snapshot state (mutableStateOf) are
 * allowed from any thread and become visible to composition when the snapshot is applied.
 */
class OfficeDocumentsModel(
    private val store: DocumentStore,
    private val loadTemplate: (String) -> ByteArray,
    /** Where shareable exports go; each gets its own folder (the share sheet may stage files by name). */
    private val exportDir: File,
    /** Reads the folder for [refresh]; tests replace it to make a refresh slow. */
    private val listDocuments: () -> List<DocSummary> = store::list,
    /** A blank workbook's `.xlsx` bytes (the Sheets engine's; tests pass fixed bytes). Blocking. */
    private val newWorkbook: () -> ByteArray = { error("No Sheets engine") },
    /**
     * A Word document's body as Markdown, read by WordCraft (`WD_MARKDOWN`); it throws when WordCraft refuses the
     * file, so an import checks with it too. Blocking (the actions run on Dispatchers.IO); tests pass a fake.
     */
    private val readMarkdown: (File) -> String = { file ->
        runBlocking { DocsEngine.open(file.name, file.readBytes()).use { it.markdown() } }
    },
) {
    data class Template(val id: String, val title: String)

    var documents by mutableStateOf<List<DocSummary>>(emptyList())
        private set
    var errorMessage by mutableStateOf<String?>(null)

    /** The Sheets tab's files: `.xlsx`, `.xlsm` and `.csv`, newest first. */
    var sheets by mutableStateOf<List<DocSummary>>(emptyList())
        private set

    private val lane = Mutex()

    /** Runs [work] on Dispatchers.IO after any earlier model work has finished. */
    suspend fun <T> serial(work: OfficeDocumentsModel.() -> T): T =
        lane.withLock { withContext(Dispatchers.IO) { work() } }

    fun refresh() {
        perform {
            documents = listDocuments()
            sheets = store.listSheets()
        }
    }

    /** New Spreadsheet: a blank workbook saved as "Spreadsheet.xlsx" ("Spreadsheet 2.xlsx", …); returned to open. */
    fun createSheet(title: String = com.usesenko.app.office.sheets.SheetFiles.NEW_TITLE): File? {
        val file = perform { store.create(title, newWorkbook(), "xlsx") }
        refresh()
        return file
    }

    /** Adds a spreadsheet the caller already checked (it opened in the Sheets engine). */
    fun importSheet(source: File, extension: String): File? {
        val file = perform { store.importChecked(source, extension) }
        refresh()
        return file
    }

    /** Creates a document from a template and returns it so the caller can open it. */
    /** [title] is the first title, in the user's language (the screen passes it; plan ruling 4). */
    fun create(template: Template, title: String = if (template.id == "blank") "Untitled" else template.title): File? {
        val file = perform { store.create(title, loadTemplate(template.id)) }
        refresh()
        return file
    }

    /** Copies a picked file in once WordCraft opened it; a file that isn't a Word document never enters the list. */
    fun importDocument(source: File): File? {
        val file = perform {
            // A file that can't be read at all isn't a document Senko can open either.
            try {
                readMarkdown(source)
            } catch (e: java.io.IOException) {
                throw DocsEngine.BridgeException(0, "unreadable", e.message ?: "")
            }
            store.importCopy(source)
        }
        refresh()
        return file
    }

    fun rename(file: File, title: String) {
        perform { store.rename(file, title) }
        refresh()
    }

    fun duplicate(document: DocSummary) {
        perform { store.duplicate(document.file) }
        refresh()
    }

    fun delete(document: DocSummary) {
        perform { store.delete(document.file) }
        refresh()
    }

    /** A Markdown copy of the document to share, in its own export folder. */
    fun markdownExport(document: DocSummary): File? = perform {
        val folder = File(exportDir, UUID.randomUUID().toString()).apply { mkdirs() }
        File(folder, document.title + ".md").apply {
            writeText(readMarkdown(document.file))
        }
    }

    private fun <T> perform(work: () -> T): T? = try {
        work()
    } catch (e: DocsEngine.BridgeException) {
        // WordCraft refused the file.
        errorMessage = if (e.code == "unsupported") UNSUPPORTED_MESSAGE else NOT_WORD_MESSAGE
        null
    } catch (e: OutOfMemoryError) {
        // A document too big to hold in memory; the next allocation after unwinding succeeds.
        errorMessage = UNSUPPORTED_MESSAGE
        null
    } catch (e: Exception) {
        errorMessage = GENERIC_MESSAGE
        null
    }

    companion object {
        val TEMPLATES = listOf(
            Template("blank", "Blank"),
            Template("letter", "Letter"),
            Template("resume", "Resume"),
            Template("report", "Report"),
        )
        const val UNSUPPORTED_MESSAGE = "This file type isn't supported here. Open it in another app."
        /** Other failures can carry a file path in their message, so they get a generic one. */
        const val GENERIC_MESSAGE = "Couldn't do that with this file."
        const val NOT_WORD_MESSAGE = "This file isn't a Word document Senko can open."

        /**
         * DEBUG test seed (plan ruling 19; the editor's `officeTestLandscapeSection` extra): the document's page becomes
         * a landscape Letter page (15840 × 12240 twips, 792 × 612 points), margins kept, set by WordCraft
         * (`layout.orientation`, then `layout.size`, which keeps the orientation).
         * On the unfolded Fold (841 dp) that page is under the page view's 0.75 zoom (the phone layout), and at 1280 dp
         * it is the page view at 1:1. Does nothing in a release build. Blocking.
         */
        fun seedLandscapeSection(file: File) {
            if (!com.usesenko.app.BuildConfig.DEBUG) return
            runBlocking {
                DocsEngine.open(file.name, file.readBytes()).use { engine ->
                    val landscape = org.json.JSONObject().put("id", "layout.orientation")
                        .put("params", org.json.JSONObject().put("value", "landscape"))
                    engine.run(landscape.toString(), 1)
                    val size = org.json.JSONObject().put("id", "layout.size")
                        .put("params", org.json.JSONObject().put("width", 792.0).put("height", 612.0))
                    engine.run(size.toString(), 2)
                    file.writeBytes(engine.save("docx").bytes)
                }
            }
        }
    }
}
