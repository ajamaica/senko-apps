package com.usesenko.app.office.ui

import com.usesenko.app.ui.theme.senkoItemMotion
import com.usesenko.app.ui.components.SenkoNavigationBar
import com.usesenko.app.ui.components.SenkoActionButton
import com.usesenko.app.ui.components.SenkoActionKind
import com.usesenko.app.ui.components.SenkoDialog
import com.usesenko.app.ui.components.SenkoDialogAction
import com.usesenko.app.ui.components.SenkoEmptyState
import com.usesenko.app.ui.components.SenkoField
import com.usesenko.app.ui.components.SenkoMenu
import com.usesenko.app.ui.components.SenkoMenuDivider
import com.usesenko.app.ui.theme.SenkoRadius

import android.content.ActivityNotFoundException
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.provider.OpenableColumns
import android.text.format.DateUtils
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.ExperimentalFoundationApi
import androidx.compose.foundation.background
import androidx.compose.foundation.combinedClickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.grid.GridCells
import androidx.compose.foundation.lazy.grid.LazyVerticalGrid
import androidx.compose.foundation.lazy.grid.items
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.outlined.InsertDriveFile
import androidx.compose.material.icons.outlined.MoreHoriz
import androidx.compose.material.icons.outlined.Add
import androidx.compose.material.icons.outlined.Assessment
import androidx.compose.material.icons.outlined.Close
import androidx.compose.material.icons.outlined.Check
import androidx.compose.material.icons.outlined.Delete
import androidx.compose.material.icons.outlined.Description
import androidx.compose.material.icons.outlined.Email
import androidx.compose.material.icons.outlined.FileOpen
import androidx.compose.material.icons.outlined.GridOn
import androidx.compose.material.icons.outlined.Slideshow
import com.usesenko.app.decks.DeckActivity
import com.usesenko.app.decks.DeckModel
import com.usesenko.app.office.sheets.SheetFiles
import com.usesenko.app.office.sheets.SheetsActivity
import com.usesenko.app.office.sheets.SheetsOpenActivity
import com.usesenko.app.office.sheets.core.SheetsEngine
import kotlinx.coroutines.runBlocking
import androidx.compose.material.icons.outlined.Person
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.ModalBottomSheet
import androidx.compose.material3.Scaffold
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.ExperimentalComposeUiApi
import androidx.compose.foundation.layout.widthIn
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.testTagsAsResourceId
import androidx.compose.ui.Modifier
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalLifecycleOwner
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.TextRange
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.input.TextFieldValue
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import androidx.core.content.FileProvider
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.LifecycleEventObserver
import com.usesenko.app.R
import com.usesenko.app.office.editor.OfficeMessages
import com.usesenko.app.office.OfficeEnvironment
import com.usesenko.app.office.core.DocSummary
import com.usesenko.app.office.core.OfficeLayout
import com.usesenko.app.office.editor.OfficeExport
import com.usesenko.app.office.editor.OfficeExportCleanup
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import java.io.File
import com.usesenko.app.ui.components.SenkoMenuItem
import com.usesenko.app.ui.theme.SenkoIconSize
import com.usesenko.app.ui.components.SenkoMenuTone

private const val DOCX_MIME = "application/vnd.openxmlformats-officedocument.wordprocessingml.document"

/** Larger picked files are refused before copying; the whole document is held in memory to open it. */
private const val MAX_IMPORT_SIZE = 64L shl 20

/**
 * The Office home: recent documents, new from template, import (design spec §6).
 * Opening a document shows the editor. iOS mirror: OfficeDocumentsView.swift.
 */
@OptIn(ExperimentalComposeUiApi::class)
@Composable
fun OfficeDocumentsScreen(onClose: () -> Unit) {
    // Warm WordCraft up when Office opens, before the first Docs open.
    androidx.compose.runtime.LaunchedEffect(Unit) { com.usesenko.app.office.docs.editor.DocsEditorSetup.warmUp() }
    // Full screen over Home, like the Voice screen.
    Dialog(onDismissRequest = onClose, properties = DialogProperties(usePlatformDefaultWidth = false, decorFitsSystemWindows = false)) {
        // The dialog is a window of its own: its tags are exposed as resource ids there (layout tests, UI tooling).
        Surface(Modifier.fillMaxSize().semantics { testTagsAsResourceId = true }, color = MaterialTheme.colorScheme.surface) {
            OfficeDocumentsContent(onClose)
        }
    }
}

@Composable
private fun OfficeDocumentsContent(onClose: () -> Unit) {
    val context = LocalContext.current
    // The editor and the Sheets screen are Activities; the list refreshes when they come back (ON_RESUME).
    DocumentsList(onClose) { file ->
        val intent = if (SheetFiles.isSheet(file.name)) SheetsActivity.intent(context, file)
        else com.usesenko.app.office.editor.OfficeEditorActivity.intent(context, file)
        context.startActivity(intent)
    }
}

/** The list's three kinds of file (the Docs | Sheets | Slides switch); the last one shown is remembered. */
private enum class OfficeTab(val key: String) { DOCS("docs"), SHEETS("sheets"), SLIDES("slides") }

/** The Office preference (OfficeEnvironment.preferences) holding the last tab, "docs", "sheets" or "slides". */
internal const val TAB_PREFERENCE = "documentsTab"

/** Picks that Import hands to Slides (DeckCraft) rather than to Docs or Sheets. */
private val PRESENTATION_EXTENSIONS = setOf("pptx", "potx", "ppsx", DeckModel.EXTENSION)
private val PRESENTATION_MIMES = arrayOf(
    "application/vnd.openxmlformats-officedocument.presentationml.presentation",
    "application/vnd.openxmlformats-officedocument.presentationml.template",
    "application/vnd.openxmlformats-officedocument.presentationml.slideshow",
)

@OptIn(ExperimentalMaterial3Api::class, ExperimentalComposeUiApi::class)
@Composable
private fun DocumentsList(onClose: () -> Unit, open: (File) -> Unit) {
    val context = LocalContext.current
    // The model is cheap and holds no state worth keeping (the list is re-read from disk),
    // so it is simply remembered and refreshed on resume; a rotation rebuilds it. What the
    // user was doing survives through rememberSaveable below.
    val model = remember {
        OfficeDocumentsModel(
            OfficeEnvironment.store(context),
            { name -> OfficeEnvironment.template(context, name) },
            OfficeExport.root(context),
            newWorkbook = { runBlocking { SheetsEngine.create().use { it.save("xlsx").bytes } } },
        )
    }
    val preferences = remember { OfficeEnvironment.preferences(context) }
    var tab by rememberSaveable {
        mutableStateOf(OfficeTab.entries.firstOrNull { it.key == preferences.getString(TAB_PREFERENCE, null) } ?: OfficeTab.DOCS)
    }
    fun choose(next: OfficeTab) {
        tab = next
        preferences.edit().putString(TAB_PREFERENCE, next.key).apply()
    }

    val scope = rememberCoroutineScope()
    // Slides: presentations are `.deckcraft` files in the same folder, listed by the shared Slides model,
    // which keeps each one's project id. Its work runs on the Slides engine's own thread.
    val decks = remember { DeckModel.get(context.applicationContext as android.app.Application) }
    fun <T> slides(work: DeckModel.() -> T, then: (T) -> Unit = {}) {
        scope.launch {
            val result = withContext(Dispatchers.IO) { runCatching { decks.office(work) } }
            result.onSuccess(then).onFailure { model.errorMessage = it.message ?: OfficeDocumentsModel.GENERIC_MESSAGE }
        }
    }
    fun openPresentation(project: DeckModel.Project) = context.startActivity(DeckActivity.intent(context, project.id))
    fun newPresentation() {
        choose(OfficeTab.SLIDES)
        slides({ officeCreate() }, ::openPresentation)
    }
    fun newSpreadsheet() {
        choose(OfficeTab.SHEETS)
        scope.launch {
            val title = context.getString(R.string.sheets_new_title)
            model.serial { createSheet(title) }?.let { open(it) }
        }
    }
    var addMenu by rememberSaveable { mutableStateOf(false) }
    var choosingTemplate by rememberSaveable { mutableStateOf(false) }
    // Paths, not DocSummary, so they can be saved; the summary is looked up in the list.
    var renamingPath by rememberSaveable { mutableStateOf<String?>(null) }
    var deletingPath by rememberSaveable { mutableStateOf<String?>(null) }
    // Presentations as list rows: the store's file, title and date (the project id is looked up by path).
    val presentations = decks.projects.map { DocSummary(it.file, it.title, it.modified) }
    fun project(file: File) = decks.projects.firstOrNull { it.file.path == file.path }
    val renaming = (model.documents + model.sheets + presentations).firstOrNull { it.file.path == renamingPath }
    val deleting = (model.documents + model.sheets + presentations).firstOrNull { it.file.path == deletingPath }
    /** A spreadsheet import: checked by the Sheets engine, then copied in by the store (as "Open with" does), and opened. */
    fun importSheet(uri: android.net.Uri, asWorkbook: Boolean) {
        scope.launch {
            // A cancelled import (the screen went) is a cancellation, never "couldn't import" (R5c review M9).
            val file = try {
                SheetsOpenActivity.import(context, uri, null, asWorkbook)
            } catch (e: kotlinx.coroutines.CancellationException) {
                throw e
            } catch (e: Exception) {
                null
            }
            if (file == null) model.errorMessage = context.getString(R.string.office_import_sheet_failed)
            model.serial { refresh() }
            file?.let { choose(OfficeTab.SHEETS); open(it) }
        }
    }
    // R5: a picked CSV or TSV asks first: open it as it is, or import its contents into a new spreadsheet.
    var textImport by rememberSaveable { mutableStateOf<android.net.Uri?>(null) }
    var textImportName by rememberSaveable { mutableStateOf("") }
    val importer = rememberLauncherForActivityResult(ActivityResultContracts.OpenDocument()) { uri ->
        if (uri != null) {
            scope.launch {
                // The provider query can be slow (a cloud provider): never on the main thread.
                val pickedSheet = withContext(Dispatchers.IO) { isPickedSheet(context, uri) }
                val name = withContext(Dispatchers.IO) { pickedName(context, uri) }
                val pickedDeck = name?.substringAfterLast('.', "")?.lowercase() in PRESENTATION_EXTENSIONS
                if (pickedDeck) {
                    // DeckCraft opens it first (a PowerPoint file becomes .deckcraft), then it is listed under Slides.
                    slides({ officeImport(uri) }) { choose(OfficeTab.SLIDES); openPresentation(it) }
                    return@launch
                }
                // By the name's extension; a name without one, by the MIME type (as isPickedSheet decides).
                val text = pickedSheet && (name?.takeIf { it.contains('.') }?.let(SheetFiles::isText)
                    ?: (SheetFiles.extensionForMime(withContext(Dispatchers.IO) { context.contentResolver.getType(uri) }) in setOf("csv", "tsv")))
                if (text) {
                    textImportName = name ?: ""
                    textImport = uri
                    return@launch
                }
                val opened = if (pickedSheet) {
                    importSheet(uri, asWorkbook = false)
                    null
                } else {
                    // A document: the list shows Docs on the way back, where it is.
                    model.serial { importPicked(context, this, uri) }?.also { choose(OfficeTab.DOCS) }
                }
                opened?.let { open(it) }
            }
        }
    }

    // ON_RESUME also arrives when the observer is added, so this is the first load too. Later
    // resumes pick up files the agent or the Files app added while the screen stayed open.
    val lifecycleOwner = LocalLifecycleOwner.current
    DisposableEffect(lifecycleOwner) {
        val onResume = LifecycleEventObserver { _, event ->
            if (event != Lifecycle.Event.ON_RESUME) return@LifecycleEventObserver
            scope.launch { model.serial { refresh() } }
            slides({ officeList() })
            scope.launch(Dispatchers.IO) { runCatching { OfficeExportCleanup.sweep(OfficeExport.root(context)) } }
        }
        lifecycleOwner.lifecycle.addObserver(onResume)
        onDispose { lifecycleOwner.lifecycle.removeObserver(onResume) }
    }

    Scaffold(
        modifier = Modifier.fillMaxSize().testTag("office.documents"),
    ) { padding ->
        Column(Modifier.padding(padding).fillMaxSize().background(MaterialTheme.colorScheme.surface)) {
        // iOS's bar: the X on the left, New / Import on the right, then the large title and the switch.
        SenkoNavigationBar(
            title = { Text(stringResource(when (tab) { OfficeTab.DOCS -> R.string.office_documents_title; OfficeTab.SHEETS -> R.string.office_tab_sheets; OfficeTab.SLIDES -> R.string.office_tab_slides })) },
            insetTop = false,
            navigationIcon = { com.usesenko.app.ui.components.SenkoCloseButton(onClose, Modifier.testTag("office.close")) },
        ) {
            Box {
                com.usesenko.app.ui.components.SenkoCircleButton(Icons.Outlined.Add, stringResource(R.string.office_new_or_import), { addMenu = true },
                    Modifier.testTag("office.add"))
                // A popup is a window of its own: its tags need their own resource-id switch.
                SenkoMenu(expanded = addMenu, onDismissRequest = { addMenu = false },
                    modifier = Modifier.semantics { testTagsAsResourceId = true }, minWidth = 112.dp, alignEnd = true) {
                    SenkoMenuItem(
                        stringResource(R.string.office_new_document),
                        onClick = { addMenu = false; choosingTemplate = true },
                        modifier = Modifier.testTag("office.new.document"),
                        icon = Icons.Outlined.Description,
                    )
                    SenkoMenuItem(
                        stringResource(R.string.office_new_spreadsheet),
                        onClick = { addMenu = false; newSpreadsheet() },
                        modifier = Modifier.testTag("office.new.sheet"),
                        icon = Icons.Outlined.GridOn,
                    )
                    SenkoMenuItem(
                        stringResource(R.string.office_new_presentation),
                        onClick = { addMenu = false; newPresentation() },
                        modifier = Modifier.testTag("office.new.presentation"),
                        icon = Icons.Outlined.Slideshow,
                    )
                    SenkoMenuDivider()
                    // .deckcraft has no registered type: octet-stream lets it be picked.
                    SenkoMenuItem(
                        stringResource(R.string.office_import),
                        onClick = { addMenu = false; importer.launch(arrayOf(DOCX_MIME) + SheetFiles.IMPORT_MIMES + PRESENTATION_MIMES + "application/octet-stream") },
                        icon = Icons.Outlined.FileOpen,
                    )
                }
            }
        }
            KindSwitch(tab, ::choose, Modifier.align(Alignment.CenterHorizontally).widthIn(max = OfficeLayout.LIST_MAX_WIDTH.dp))
            val sheetsTab = tab == OfficeTab.SHEETS
            val slidesTab = tab == OfficeTab.SLIDES
            val shown = when (tab) { OfficeTab.SHEETS -> model.sheets; OfficeTab.SLIDES -> presentations; OfficeTab.DOCS -> model.documents }
            Box(Modifier.weight(1f).fillMaxWidth()) {
                if (shown.isEmpty()) {
                    when (tab) {
                        OfficeTab.SHEETS -> SheetsEmptyState(::newSpreadsheet)
                        OfficeTab.SLIDES -> SlidesEmptyState(::newPresentation)
                        OfficeTab.DOCS -> EmptyState { choosingTemplate = true }
                    }
                } else if (slidesTab) {
                    LazyColumn(Modifier.align(Alignment.TopCenter).widthIn(max = OfficeLayout.LIST_MAX_WIDTH.dp).fillMaxSize().testTag("office.slides.list")) {
                        items(shown, key = { it.file.path }) { document ->
                            Box(Modifier.senkoItemMotion(this)) {
                                DocumentRow(
                                    document,
                                    kind = OfficeTab.SLIDES,
                                    onOpen = { project(document.file)?.let(::openPresentation) },
                                    onRename = { renamingPath = document.file.path },
                                    onDuplicate = { project(document.file)?.let { p -> slides({ officeDuplicate(p) }) } },
                                    onShare = { share(context, document.file, "application/octet-stream", model) },
                                    onExportMarkdown = null,
                                    onDelete = { deletingPath = document.file.path },
                                )
                            }
                        }
                    }
                } else {
                    // No wider than OfficeLayout.LIST_MAX_WIDTH, centered, on a wide window (plan ruling 7).
                    // Its own list for each tab: switching tabs swaps the files at once, with no rows moving.
                    androidx.compose.runtime.key(sheetsTab) {
                        LazyColumn(
                            Modifier.align(Alignment.TopCenter).widthIn(max = OfficeLayout.LIST_MAX_WIDTH.dp).fillMaxSize()
                                .testTag(if (sheetsTab) "office.sheets.list" else "office.documents.list"),
                        ) {
                            items(shown, key = { it.file.path }) { document ->
                                val isSheet = SheetFiles.isSheet(document.file.name)
                                Box(Modifier.senkoItemMotion(this)) {
                                    DocumentRow(
                                        document,
                                        kind = if (isSheet) OfficeTab.SHEETS else OfficeTab.DOCS,
                                        onOpen = { open(document.file) },
                                        onRename = { renamingPath = document.file.path },
                                        onDuplicate = { scope.launch { model.serial { duplicate(document) } } },
                                        onShare = { share(context, document.file, if (isSheet) SheetFiles.mime(document.file) else DOCX_MIME, model) },
                                        onExportMarkdown = if (isSheet) null else ({ exportMarkdown(scope, context, model, document) }),
                                        onDelete = { deletingPath = document.file.path },
                                    )
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    if (choosingTemplate) {
        // A sheet is a window of its own: its tags need their own resource-id switch.
        ModalBottomSheet(onDismissRequest = { choosingTemplate = false }, modifier = Modifier.semantics { testTagsAsResourceId = true }) {
            TemplatePicker(onClose = { choosingTemplate = false }) { template ->
                choosingTemplate = false
                scope.launch {
                    val title = context.getString(if (template.id == "blank") R.string.office_untitled else templateTitleId(template.id))
                    // The list shows Docs on the way back, where the new document is.
                    model.serial { create(template, title) }?.let { choose(OfficeTab.DOCS); open(it) }
                }
            }
        }
    }
    textImport?.let { uri ->
        TextImportSheet(
            name = textImportName,
            onDismiss = { textImport = null },
            onOpen = { textImport = null; importSheet(uri, asWorkbook = false) },
            onImport = { textImport = null; importSheet(uri, asWorkbook = true) },
        )
    }
    renaming?.let { document ->
        // The whole name starts selected, ready to type over, and survives rotation.
        var field by rememberSaveable(stateSaver = TextFieldValue.Saver) {
            mutableStateOf(TextFieldValue(document.title, TextRange(0, document.title.length)))
        }
        val text = field.text
        val focus = remember { FocusRequester() }
        LaunchedEffect(Unit) { focus.requestFocus() }
        val confirm = {
            renamingPath = null
            val deck = project(document.file)
            if (deck != null) slides({ officeRename(deck, text) })
            else scope.launch { model.serial { rename(document.file, text) } }
        }
        SenkoDialog(
            title = stringResource(R.string.office_rename_title),
            text = null,
            actions = listOf(
                SenkoDialogAction(stringResource(R.string.office_cancel), Icons.Outlined.Close, onClick = { renamingPath = null }),
                SenkoDialogAction(stringResource(R.string.office_rename), Icons.Outlined.Check, SenkoActionKind.Primary,
                    enabled = text.isNotBlank(), tag = "office.rename.save", onClick = { confirm() }),
            ),
            onDismiss = { renamingPath = null },
        ) {
            SenkoField(
                stringResource(R.string.office_rename), field, { field = it },
                keyboardOptions = KeyboardOptions(imeAction = ImeAction.Done),
                keyboardActions = KeyboardActions(onDone = { if (text.isNotBlank()) confirm() }),
                testTag = "office.rename.field", modifier = Modifier.focusRequester(focus),
            )
        }
    }
    deleting?.let { document ->
        val deck = project(document.file)
        SenkoDialog(
            title = stringResource(if (deck != null) R.string.office_delete_presentation_title else R.string.office_delete_title),
            text = stringResource(R.string.office_delete_message, document.title),
            actions = listOf(
                SenkoDialogAction(stringResource(R.string.office_cancel), Icons.Outlined.Close, onClick = { deletingPath = null }),
                SenkoDialogAction(stringResource(R.string.office_delete), Icons.Outlined.Delete, SenkoActionKind.Destructive,
                    tag = "office.delete.confirm", onClick = {
                        deletingPath = null
                        if (deck != null) slides({ officeDelete(deck) }) else scope.launch { model.serial { delete(document) } }
                    }),
            ),
            onDismiss = { deletingPath = null },
        )
    }
    model.errorMessage?.let { message ->
        SenkoDialog(
            title = stringResource(R.string.office_error_title),
            text = OfficeMessages.display(LocalContext.current, message),
            actions = listOf(SenkoDialogAction(stringResource(R.string.office_ok), Icons.Outlined.Check, onClick = { model.errorMessage = null })),
            onDismiss = { model.errorMessage = null },
        )
    }
}

/**
 * The import sheet for a picked CSV or TSV (R5): Open as CSV (the file as it is, one sheet saved as text) or Import
 * into New Spreadsheet (an `.xlsx` made from its contents, which can hold more sheets and formatting).
 */
@OptIn(ExperimentalMaterial3Api::class, ExperimentalComposeUiApi::class)
@Composable
internal fun TextImportSheet(name: String, onDismiss: () -> Unit, onOpen: () -> Unit, onImport: () -> Unit) {
    val kind = SheetFiles.extension(name)?.uppercase() ?: "CSV"
    ModalBottomSheet(onDismissRequest = onDismiss, modifier = Modifier.semantics { testTagsAsResourceId = true }.testTag("office.import.text")) {
        Column(Modifier.fillMaxWidth().padding(horizontal = 16.dp).padding(bottom = 32.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
            Text(
                stringResource(R.string.office_import_text_title, name.ifBlank { kind }),
                style = MaterialTheme.typography.titleMedium,
                maxLines = 2,
                overflow = TextOverflow.Ellipsis,
            )
            Text(stringResource(R.string.office_import_text_message), style = MaterialTheme.typography.bodyMedium, color = MaterialTheme.colorScheme.onSurfaceVariant)
            Spacer(Modifier.size(8.dp))
            ImportChoice(Icons.Outlined.GridOn, stringResource(R.string.office_import_new_sheet), "office.import.text.workbook", onImport)
            ImportChoice(Icons.AutoMirrored.Outlined.InsertDriveFile, stringResource(R.string.office_import_text_open, kind), "office.import.text.open", onOpen)
        }
    }
}

@Composable
private fun ImportChoice(icon: ImageVector, label: String, tag: String, onClick: () -> Unit) {
    Surface(onClick = onClick, shape = RoundedCornerShape(SenkoRadius.lg), color = MaterialTheme.colorScheme.surfaceContainer, modifier = Modifier.fillMaxWidth().testTag(tag)) {
        Row(Modifier.heightIn(min = 56.dp).padding(horizontal = 16.dp, vertical = 12.dp), verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(16.dp)) {
            Icon(icon, null, Modifier.size(SenkoIconSize.large), tint = MaterialTheme.colorScheme.onSurfaceVariant)
            Text(label, style = MaterialTheme.typography.titleSmall)
        }
    }
}

/** Docs | Sheets | Slides, under the title. */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun KindSwitch(tab: OfficeTab, onChoose: (OfficeTab) -> Unit, modifier: Modifier = Modifier) {
    com.usesenko.app.ui.components.SenkoModeControl(
        modes = OfficeTab.entries.map { entry -> com.usesenko.app.ui.components.SuiteMode(entry,
            stringResource(when(entry) { OfficeTab.DOCS -> R.string.office_tab_docs; OfficeTab.SHEETS -> R.string.office_tab_sheets; OfficeTab.SLIDES -> R.string.office_tab_slides }),
            when(entry) { OfficeTab.DOCS -> Icons.Outlined.Description; OfficeTab.SHEETS -> Icons.Outlined.GridOn; OfficeTab.SLIDES -> Icons.Outlined.Slideshow },
            "office.tab.${entry.key}") }, selection = tab, onSelect = onChoose,
        modifier = modifier.padding(horizontal = 18.dp, vertical = 8.dp).testTag("office.kind"),
    )
}

@Composable
private fun SheetsEmptyState(onNew: () -> Unit) {
    SenkoEmptyState(stringResource(R.string.office_sheets_empty_title), stringResource(R.string.office_sheets_empty_message), Icons.Outlined.GridOn) {
        SenkoActionButton(stringResource(R.string.office_new_spreadsheet), Icons.Outlined.Add, onNew, modifier = Modifier.testTag("office.empty.newsheet"))
    }
}

@Composable
private fun SlidesEmptyState(onNew: () -> Unit) {
    SenkoEmptyState(stringResource(R.string.office_slides_empty_title), stringResource(R.string.office_slides_empty_message), Icons.Outlined.Slideshow) {
        SenkoActionButton(stringResource(R.string.office_new_presentation), Icons.Outlined.Add, onNew, modifier = Modifier.testTag("office.empty.newpresentation"))
    }
}

@Composable
private fun EmptyState(onNew: () -> Unit) {
    SenkoEmptyState(stringResource(R.string.office_empty_title), stringResource(R.string.office_empty_message), Icons.Outlined.Description) {
        SenkoActionButton(stringResource(R.string.office_new_document), Icons.Outlined.Add, onNew, modifier = Modifier.testTag("office.empty.new"))
    }
}

@OptIn(ExperimentalFoundationApi::class)
@Composable
private fun DocumentRow(
    document: DocSummary,
    kind: OfficeTab = OfficeTab.DOCS,
    onOpen: () -> Unit,
    onRename: () -> Unit,
    onDuplicate: () -> Unit,
    onShare: () -> Unit,
    onExportMarkdown: (() -> Unit)?,
    onDelete: () -> Unit,
) {
    val isSheet = kind == OfficeTab.SHEETS
    var menu by remember { mutableStateOf(false) }
    // A rounded card on the list, like iOS's grouped rows.
    Box(Modifier.padding(horizontal = 18.dp)) {
        Row(
            Modifier.fillMaxWidth().heightIn(min = 88.dp)
                .combinedClickable(
                    onClick = onOpen,
                    onLongClickLabel = stringResource(R.string.office_more_actions),
                    onLongClick = { menu = true },
                )
                // Sheets rows by file name: "Data.csv" and "Data.xlsx" can both exist (names are unique per extension).
                .testTag(when (kind) {
                    OfficeTab.SHEETS -> "office.sheet.${document.file.name}"
                    OfficeTab.SLIDES -> "office.presentation.${document.title}"
                    OfficeTab.DOCS -> "office.document.${document.title}"
                })
                .padding(vertical = 12.dp),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(16.dp),
        ) {
            OfficeThumbnail(document.file, document.modifiedMs, when(kind) { OfficeTab.SHEETS -> Icons.Outlined.GridOn; OfficeTab.SLIDES -> Icons.Outlined.Slideshow; OfficeTab.DOCS -> Icons.Outlined.Description })
            Column(Modifier.weight(1f)) {
                Text(document.title, style = MaterialTheme.typography.titleMedium, maxLines = 2, overflow = TextOverflow.Ellipsis)
                Text(
                    DateUtils.getRelativeTimeSpanString(document.modifiedMs).toString().let { date ->
                        // Spreadsheets say their type ("CSV · 5 minutes ago"), which tells same-named files apart.
                        if (isSheet) stringResource(R.string.office_sheet_detail, document.file.extension.uppercase(), date) else date
                    },
                    style = MaterialTheme.typography.bodySmall,
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                )
            }
            com.usesenko.app.ui.components.SenkoCircleButton(Icons.Outlined.MoreHoriz, stringResource(R.string.office_more_actions), { menu = true }, Modifier.testTag("office.row.actions"))
        }
        HorizontalDivider(Modifier.align(Alignment.BottomCenter), color = MaterialTheme.colorScheme.outlineVariant)
        // The row menu opens at the row's start edge, as before (the + menu keeps the end edge).
        SenkoMenu(expanded = menu, onDismissRequest = { menu = false }, minWidth = 112.dp) {
            SenkoMenuItem(
                stringResource(R.string.office_rename),
                onClick = { menu = false; onRename() },
                modifier = Modifier.testTag("office.menu.rename"),
            )
            SenkoMenuItem(stringResource(R.string.office_duplicate), onClick = { menu = false; onDuplicate() })
            SenkoMenuItem(stringResource(R.string.office_share), onClick = { menu = false; onShare() })
            onExportMarkdown?.let { export ->
                SenkoMenuItem(stringResource(R.string.office_export_markdown), onClick = { menu = false; export() })
            }
            SenkoMenuItem(
                stringResource(R.string.office_delete),
                onClick = { menu = false; onDelete() },
                modifier = Modifier.testTag("office.menu.delete"),
                tone = SenkoMenuTone.Destructive,
            )
        }
    }
}

@Composable
private fun TemplatePicker(onClose: () -> Unit, onChoose: (OfficeDocumentsModel.Template) -> Unit) {
    Column(Modifier.padding(horizontal = 16.dp).padding(bottom = 32.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
        Row(verticalAlignment = Alignment.CenterVertically) {
            Text(stringResource(R.string.office_choose_template), Modifier.weight(1f), style = MaterialTheme.typography.titleMedium)
            com.usesenko.app.ui.components.SenkoCloseButton(onClick = onClose, description = stringResource(R.string.office_cancel))
        }
        LazyVerticalGrid(GridCells.Adaptive(140.dp), horizontalArrangement = Arrangement.spacedBy(12.dp),
            verticalArrangement = Arrangement.spacedBy(12.dp)) {
            items(OfficeDocumentsModel.TEMPLATES, key = { it.id }) { template ->
                Surface(
                    onClick = { onChoose(template) },
                    shape = RoundedCornerShape(SenkoRadius.lg),
                    color = MaterialTheme.colorScheme.surfaceContainer,
                    modifier = Modifier.testTag("office.template.${template.id}"),
                ) {
                    Column(Modifier.fillMaxWidth().padding(vertical = 20.dp), horizontalAlignment = Alignment.CenterHorizontally,
                        verticalArrangement = Arrangement.spacedBy(10.dp)) {
                        Icon(templateIcon(template.id), null, Modifier.size(SenkoIconSize.display), tint = MaterialTheme.colorScheme.primary)
                        Text(templateTitle(template.id), style = MaterialTheme.typography.titleSmall)
                    }
                }
            }
        }
    }
}

@Composable
private fun templateTitle(id: String): String = stringResource(templateTitleId(id))

private fun templateTitleId(id: String): Int = when (id) {
    "letter" -> R.string.office_template_letter
    "resume" -> R.string.office_template_resume
    "report" -> R.string.office_template_report
    else -> R.string.office_template_blank
}

private fun templateIcon(id: String): ImageVector = when (id) {
    "letter" -> Icons.Outlined.Email
    "resume" -> Icons.Outlined.Person
    "report" -> Icons.Outlined.Assessment
    else -> Icons.AutoMirrored.Outlined.InsertDriveFile
}

/**
 * Copies a picked document into a scratch folder under its display name (the store names the
 * copy after it), imports it, and always removes the scratch folder. Blocking: call through [OfficeDocumentsModel.serial].
 */
private fun importPicked(context: Context, model: OfficeDocumentsModel, uri: Uri): File? {
    val folder = File(context.cacheDir, "office-import/${System.nanoTime()}")
    try {
        val picked = try {
            copyToCache(context, uri, folder)
        } catch (_: ImportTooLarge) {
            model.errorMessage = context.getString(R.string.office_import_too_large)
            return null
        }
        if (picked == null) {
            model.errorMessage = context.getString(R.string.office_import_failed)
            return null
        }
        return model.importDocument(picked)
    } finally {
        folder.deleteRecursively()
    }
}

private class ImportTooLarge : Exception()

/** A picked file's display name, if the provider gives one. */
private fun pickedName(context: Context, uri: Uri): String? = runCatching {
    context.contentResolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)?.use { cursor ->
        if (cursor.moveToFirst() && !cursor.isNull(0)) cursor.getString(0) else null
    }
}.getOrNull()

/** Whether a picked file is a spreadsheet, by its name or else its MIME type. */
private fun isPickedSheet(context: Context, uri: Uri): Boolean {
    val name = runCatching {
        context.contentResolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)?.use { cursor ->
            if (cursor.moveToFirst() && !cursor.isNull(0)) cursor.getString(0) else null
        }
    }.getOrNull()
    if (name != null && SheetFiles.isSheet(name)) return true
    if (name != null && name.contains('.')) return false
    return SheetFiles.extensionForMime(context.contentResolver.getType(uri)) != null
}

/**
 * Copies the picked file under its display name. Throws [ImportTooLarge] past [MAX_IMPORT_SIZE],
 * checked against the provider's size up front and counted while copying (the size can be unknown or wrong).
 */
private fun copyToCache(context: Context, uri: Uri, folder: File): File? {
    val (name, size) = runCatching {
        context.contentResolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME, OpenableColumns.SIZE), null, null, null)?.use { cursor ->
            if (!cursor.moveToFirst()) return@use null
            val name = if (cursor.isNull(0)) null else cursor.getString(0)
            val size = if (cursor.isNull(1)) null else cursor.getLong(1)
            name to size
        }
    }.getOrNull() ?: (null to null)
    if (size != null && size > MAX_IMPORT_SIZE) throw ImportTooLarge()
    return runCatching {
        folder.mkdirs()
        val file = File(folder, File(name ?: "Imported.docx").name)
        context.contentResolver.openInputStream(uri)?.use { input -> file.outputStream().use { input.copyBounded(it) } } ?: return null
        file
    }.getOrElse { if (it is ImportTooLarge) throw it else null }
}

private fun java.io.InputStream.copyBounded(out: java.io.OutputStream) {
    val buffer = ByteArray(64 * 1024)
    var total = 0L
    while (true) {
        val n = read(buffer)
        if (n < 0) break
        total += n
        if (total > MAX_IMPORT_SIZE) throw ImportTooLarge()
        out.write(buffer, 0, n)
    }
}

private fun exportMarkdown(scope: CoroutineScope, context: Context, model: OfficeDocumentsModel, document: DocSummary) {
    scope.launch {
        // text/plain, not text/markdown, which many share targets don't list; the file keeps its .md name.
        model.serial { markdownExport(document) }?.let { share(context, it, "text/plain", model) }
    }
}

private fun uriFor(context: Context, file: File): Uri =
    FileProvider.getUriForFile(context, "${context.packageName}.fileprovider", file)

private fun share(context: Context, file: File, mime: String, model: OfficeDocumentsModel) {
    val send = Intent(Intent.ACTION_SEND).setType(mime)
        .putExtra(Intent.EXTRA_STREAM, uriFor(context, file))
        .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
    try {
        context.startActivity(Intent.createChooser(send, null).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
    } catch (_: ActivityNotFoundException) {
        model.errorMessage = context.getString(R.string.office_no_share_target)
    }
}
