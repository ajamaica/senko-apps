package com.usesenko.app.office.sheets

import androidx.compose.material.icons.outlined.MoreHoriz
import com.usesenko.app.ui.components.SenkoEditorApp
import com.usesenko.app.ui.components.SenkoDocumentHeading
import com.usesenko.app.office.editor.OfficeToolBar
import com.usesenko.app.office.editor.OfficeToolBarItem
import androidx.compose.material.icons.outlined.GridOn
import androidx.compose.material.icons.outlined.Functions
import androidx.compose.material.icons.outlined.SwapVert
import androidx.compose.ui.semantics.heading
import com.usesenko.app.ui.components.SenkoActionButton
import com.usesenko.app.ui.components.SenkoActionKind
import com.usesenko.app.ui.components.SenkoAskButton
import com.usesenko.app.ui.components.SenkoBadge
import com.usesenko.app.ui.components.SenkoBanner
import com.usesenko.app.ui.components.SenkoBannerAction
import com.usesenko.app.ui.components.SenkoChip
import com.usesenko.app.ui.components.SenkoDialog
import com.usesenko.app.ui.components.SenkoDialogAction
import com.usesenko.app.ui.components.SenkoField
import com.usesenko.app.ui.components.SenkoFindBar
import com.usesenko.app.ui.components.SenkoIconButton
import com.usesenko.app.ui.components.SenkoMark
import com.usesenko.app.ui.components.SenkoMenu
import com.usesenko.app.ui.components.SenkoPassingNoteHost
import com.usesenko.app.ui.components.SenkoSpinner
import com.usesenko.app.ui.components.SenkoTone
import com.usesenko.app.ui.components.rememberSenkoPassingNoteState
import com.usesenko.app.ui.components.senkoCard
import com.usesenko.app.ui.theme.LocalSenkoPalette
import com.usesenko.app.ui.theme.SenkoBorder
import com.usesenko.app.ui.theme.SenkoIconSize
import com.usesenko.app.ui.theme.SenkoMotion
import com.usesenko.app.ui.theme.SenkoRadius
import com.usesenko.app.ui.theme.SenkoSpace
import com.usesenko.app.office.editor.MENU_MIN_WIDTH
import androidx.compose.material.icons.outlined.ContentCopy
import androidx.compose.material.icons.outlined.Delete
import androidx.compose.material.icons.outlined.Edit
import androidx.compose.material.icons.outlined.Info
import android.content.ActivityNotFoundException
import android.content.Context
import android.content.Intent
import androidx.activity.compose.BackHandler
import androidx.annotation.StringRes
import androidx.compose.foundation.ExperimentalFoundationApi
import androidx.compose.foundation.combinedClickable
import androidx.compose.material3.ModalBottomSheet
import androidx.compose.material3.rememberModalBottomSheetState
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.ui.semantics.LiveRegionMode
import androidx.compose.ui.semantics.liveRegion
import androidx.compose.ui.text.TextRange
import androidx.compose.ui.text.input.TextFieldValue
import kotlinx.coroutines.delay
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.outlined.ArrowBack
import androidx.compose.material.icons.automirrored.outlined.Redo
import androidx.compose.material.icons.automirrored.outlined.Undo
import androidx.compose.material.icons.outlined.Add
import com.usesenko.app.office.sheets.ask.SheetsAskPanel
import com.usesenko.app.office.sheets.ask.SheetsEditorHost
import com.usesenko.app.ui.components.SenkoCircleButton
import com.usesenko.app.ui.components.SenkoCircleTone
import com.usesenko.app.ui.direction.startsOnRight
import com.usesenko.app.ui.editor.panel.EditorChatPanel
import com.usesenko.app.ui.editor.panel.askSenkoWorking
import com.usesenko.app.ui.editor.panel.askSenkoWorkingState
import com.usesenko.app.ui.editor.panel.EditorChatPanelPlacement
import com.usesenko.app.ui.editor.panel.rememberVerticalHinge
import androidx.compose.foundation.layout.absolutePadding
import androidx.compose.runtime.collectAsState
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.platform.LocalLayoutDirection
import androidx.compose.ui.platform.LocalView
import androidx.compose.material.icons.outlined.Check
import androidx.compose.material.icons.outlined.Close
import androidx.compose.material.icons.outlined.Info
import androidx.compose.material.icons.outlined.KeyboardArrowUp
import androidx.compose.material.icons.outlined.Remove
import androidx.compose.material.icons.outlined.Search
import androidx.compose.material.icons.outlined.Share
import androidx.compose.material.icons.outlined.PictureAsPdf
import androidx.compose.material.icons.outlined.Print
import com.usesenko.app.office.editor.OfficeExport
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import androidx.compose.material.icons.outlined.TextFields
import androidx.compose.material.icons.outlined.TableChart
import androidx.compose.material.icons.outlined.VisibilityOff
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Scaffold
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.CenterAlignedTopAppBar
import androidx.compose.material3.TopAppBarDefaults
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.SideEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.produceState
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.layout.onGloballyPositioned
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.input.key.Key
import androidx.compose.ui.input.key.KeyEventType
import androidx.compose.ui.input.key.isShiftPressed
import androidx.compose.ui.input.key.key
import androidx.compose.ui.input.key.onPreviewKeyEvent
import androidx.compose.ui.input.key.type
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalWindowInfo
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.pluralStringResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.role
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.testTagsAsResourceId
import androidx.compose.ui.text.font.FontStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.core.content.FileProvider
import com.usesenko.app.R
import com.usesenko.app.office.sheets.core.SheetInfo
import kotlinx.coroutines.launch
import java.io.File
import com.usesenko.app.ui.direction.KeepLtr
import com.usesenko.app.ui.components.SenkoMenuItem

/** Ember, the selected tab's underline and the selection (mockups). */
private val Ember: Color @Composable @androidx.compose.runtime.ReadOnlyComposable get() = MaterialTheme.colorScheme.primary

/**
 * The Sheets screen (mockups, Android phone and Fold): top app bar (back, title, Undo, Redo, Share,
 * More; Find on wide windows), the notice for files that open read-only, the formula bar (name box,
 * `fx`, content, Read only pill; zoom on wide windows), the grid and the sheet tabs.
 * iOS mirror: SheetsView.swift.
 */
@OptIn(ExperimentalMaterial3Api::class, androidx.compose.ui.ExperimentalComposeUiApi::class)
@Composable
fun SheetsScreen(
    model: SheetsModel,
    onOpen: (File) -> Unit,
    /** Done (and Back): the activity stops Ask Senko's message first, then finishes. */
    onClose: () -> Unit,
    /** Ask Senko's panel on this spreadsheet: its host and chat (the activity's, so they outlive the screen's scope). */
    askPanel: SheetsAskPanel,
    /** A chat-list row opened the spreadsheet: the panel opens at half once it has loaded. */
    askOnOpen: Boolean = false,
    /** The panel's "Open AI Settings": the activity closes the editor first, then opens Settings › Providers. */
    onOpenSettings: () -> Unit = { onClose() },
) {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    val scroll = remember { SheetScroll() }
    val gridFocus = remember { FocusRequester() }
    val wide = with(LocalDensity.current) { LocalWindowInfo.current.containerSize.width.toDp() } >= WIDE_DP.dp
    var menu by remember { mutableStateOf(false) }
    var finding by rememberSaveable { mutableStateOf(false) }
    // The ribbon's tab, kept at screen level as Docs keeps its own: folding, unfolding or a narrow window keeps it.
    var ribbonTab by rememberSaveable { mutableStateOf(SheetRibbon.Tab.HOME) }

    LaunchedEffect(model) { model.load() }
    // Back with Ask Senko's host in hand (and no panel or draft to close first) is Done: the message stops and lets go of
    // the sheet before the screen goes. Composed first, so every handler below comes before it.
    BackHandler(enabled = askPanel.host != null) { onClose() }
    BackHandler(enabled = model.editing) { model.cancelEdit(); runCatching { gridFocus.requestFocus() } }
    // Phones: Format… in the context menu and the Format button; wide windows: the ribbon (R3 Part 2).
    SideEffect { model.formatInMenu = !wide }
    LaunchedEffect(wide) {
        if (wide) model.formatOpen = false
        // The ribbon (and its Custom… dialog) goes with a narrow window: nothing it awaited may close a later dialog.
        else model.resetCustom()
    }
    // The system clipboard may change in another app: Paste follows it whenever the window comes back.
    val focused = LocalWindowInfo.current.isWindowFocused
    LaunchedEffect(focused, model.phase) { if (focused) model.refreshClipboard() }
    // No sheet over the grid: nothing to keep the selection above.
    LaunchedEffect(model.formatOpen, model.menuOpen, model.pivotPanelOpen) {
        if (!model.formatOpen && !model.menuOpen && !model.pivotPanelOpen) scroll.sheetTop = 0f
    }
    // R5 wave 2: on wide windows, a cell of a PivotTable's report opens its field panel beside the grid.
    val pivotName = model.activePivot?.name
    LaunchedEffect(pivotName, wide) { if (wide && pivotName != null) model.openPivotPanel() }

    fun saveCopyAndOpen() {
        scope.launch { model.saveCopy()?.let(onOpen) }
    }

    var shareMenu by remember { mutableStateOf(false) }

    /** R5 wave 2: the PDF options before Export as PDF (false) or Print (true); null: closed. */
    var pdfDialog by rememberSaveable { mutableStateOf<Boolean?>(null) }

    /**
     * Export as PDF (shared through the chooser) or Print (the system's print dialog): the engine's PDF, written as
     * "‹name›.pdf" under Office's export folder (swept after an hour), off the main thread.
     */
    fun exportPdf(print: Boolean, options: SheetPdfOptions) {
        scope.launch {
            val bytes = model.pdf(options) ?: return@launch
            val title = model.file.nameWithoutExtension
            val pdf = runCatching {
                withContext(Dispatchers.IO) { SheetsExport.write(OfficeExport.root(context), SheetsExport.pdfName(model.file), bytes) }
            }.getOrElse {
                model.alert = SheetsModel.Alert(R.string.sheets_export_failed, null)
                return@launch
            }
            if (print) {
                runCatching { SheetsExport.print(context, pdf, title) }
                    .onFailure { model.alert = SheetsModel.Alert(R.string.sheets_export_failed, it.message) }
            } else {
                share(context, pdf, SheetsExport.PDF_MIME)
            }
        }
    }

    // Ask Senko (phase 3): the shared chat panel on the spreadsheet's own chat. The top bar's formula-bar button and the
    // ribbon open it with no chip; the cell menu puts the selection on it.
    val askShown = askPanel.isOpen && model.phase == SheetsModel.Phase.Ready
    // Minimized while Senko works: the formula bar's and the ribbon's Ask Senko wear a turning ring.
    val askWorking = askSenkoWorking(askPanel)
    fun openAsk(withSelection: Boolean) {
        if (!model.canAsk) return
        model.formatOpen = false
        model.menuOpen = false
        val messages = SheetsEditorHost.Messages.from(context)
        askPanel.open(model, withSelection) { m, id -> SheetsEditorHost(m, askPanel.scope, messages, documentId = id) }
    }
    LaunchedEffect(model.askRequested) {
        if (model.askRequested) {
            model.askRequested = false
            openAsk(model.askWithSelection)
        }
    }
    // A chat-list row opened this spreadsheet (EditorDocumentCatalog): the panel opens once the workbook is ready.
    var askOnOpenPending by rememberSaveable { mutableStateOf(askOnOpen) }
    LaunchedEffect(model.phase, askOnOpenPending) {
        if (askOnOpenPending && model.phase == SheetsModel.Phase.Ready) {
            askOnOpenPending = false
            openAsk(withSelection = false)
        }
    }
    // The panel first: Back minimizes it, as its Minimize (a running message goes on, Ask Senko brings it back with its
    // Stop); a formula-bar draft's own Back comes before it.
    BackHandler(enabled = askShown && !model.editing) { askPanel.minimize() }
    // The PivotTable field panel and Ask Senko's panel never sit together: the latest one opened stays, the panel's chat
    // with it. While Senko holds the sheet or a message runs, the panel (and its Stop) stays, and the field panel waits.
    LaunchedEffect(model.pivotPanelOpen) {
        if (!model.pivotPanelOpen || !askPanel.isOpen) return@LaunchedEffect
        if (askPanel.busy) model.pivotPanelOpen = false else askPanel.hide()
    }
    LaunchedEffect(askPanel.isOpen) { if (askPanel.isOpen && model.pivotPanelOpen) model.pivotPanelOpen = false }
    // The note's own clock, whether it shows or not: closing Ask Senko never restarts it (final review I2).
    val noteId = model.senkoEdit?.id
    LaunchedEffect(noteId) {
        if (noteId == null) return@LaunchedEffect
        delay(NOTE_MS)
        if (model.senkoEdit?.id == noteId) model.senkoEdit = null
    }
    val density = LocalDensity.current
    // Phones (the editors' shared shell): the name moves to the title row under the bar, so Redo always has its room.
    val redoInBar = model.readOnly == null
    // The bottom tool bar's open tools sheet (Cells, Data, Insert).
    var toolsSheet by rememberSaveable { mutableStateOf<SheetsToolsKind?>(null) }

    Scaffold(
        modifier = Modifier.fillMaxSize().testTag("sheets.screen"),
        containerColor = MaterialTheme.colorScheme.surface,
        topBar = {
            CenterAlignedTopAppBar(
                title = { if (wide) SenkoDocumentHeading(model.file.nameWithoutExtension, SenkoEditorApp.Sheets) },
                navigationIcon = {
                    // It stays usable while Senko holds the sheet: the close stops Ask first. Phones: ✕, as Docs and Slides
                    // (the editors' shared shell); wide windows keep the checkmark labelled "Done".
                    if (wide) SenkoCircleButton(Icons.Outlined.Check, stringResource(R.string.office_done), onClose,
                        Modifier.padding(start = 4.dp).testTag("sheets.back"), tone = SenkoCircleTone.Ember)
                    else com.usesenko.app.ui.components.SenkoCloseButton(onClose, Modifier.padding(start = 4.dp).testTag("sheets.back"),
                        description = stringResource(R.string.office_done))
                },
                actions = {
                    if (wide) {
                        SenkoIconButton(Icons.Outlined.Search, stringResource(R.string.sheets_find), { finding = !finding }, selected = null,
                            modifier = Modifier.testTag("sheets.find"))
                    }
                    if (model.readOnly == null) {
                        SenkoIconButton(Icons.AutoMirrored.Outlined.Undo, stringResource(R.string.sheets_undo), model::undo, selected = null,
                            enabled = model.undoEnabled, modifier = Modifier.testTag("sheets.undo"))
                        if (redoInBar) {
                            SenkoIconButton(Icons.AutoMirrored.Outlined.Redo, stringResource(R.string.sheets_redo), model::redo, selected = null,
                                enabled = model.redoEnabled, modifier = Modifier.testTag("sheets.redo"))
                        }
                        // Phones: Ask Senko in the bar, before Share (wide: on the ribbon's tab row).
                        if (!wide) SenkoAskButton(stringResource(R.string.sheets_ask), { openAsk(false) }, enabled = model.canAsk,
                            working = askWorking, modifier = Modifier.askSenkoWorkingState(askWorking).testTag("sheets.ask"))
                    }
                    // Share ▾ (R5): the file itself, the workbook as a PDF, or Print.
                    Box {
                        SenkoCircleButton(Icons.Outlined.Share, stringResource(R.string.sheets_share), { shareMenu = true },
                            enabled = !model.exporting, modifier = Modifier.testTag("sheets.share"))
                        SenkoMenu(expanded = shareMenu, onDismissRequest = { shareMenu = false }, modifier = Modifier.semantics { testTagsAsResourceId = true },
                            minWidth = MENU_MIN_WIDTH, alignEnd = true) {
                            SenkoMenuItem(
                                stringResource(R.string.sheets_share_file),
                                onClick = {
                                    shareMenu = false
                                    scope.launch {
                                        // Never a stale file: the share waits for the save, and a failed save shares nothing.
                                        if (model.flush()) share(context, model.file)
                                        else model.alert = SheetsModel.Alert(R.string.sheets_share_unsaved, null)
                                    }
                                },
                                modifier = Modifier.testTag("sheets.share.file"),
                                icon = Icons.Outlined.Share,
                            )
                            SenkoMenuItem(
                                stringResource(R.string.sheets_export_pdf),
                                onClick = { shareMenu = false; pdfDialog = false },
                                modifier = Modifier.testTag("sheets.share.pdf"),
                                icon = Icons.Outlined.PictureAsPdf,
                                enabled = model.phase == SheetsModel.Phase.Ready,
                            )
                            SenkoMenuItem(
                                stringResource(R.string.sheets_print),
                                onClick = { shareMenu = false; pdfDialog = true },
                                modifier = Modifier.testTag("sheets.share.print"),
                                icon = Icons.Outlined.Print,
                                enabled = model.phase == SheetsModel.Phase.Ready,
                            )
                        }
                    }
                    Box {
                        SenkoCircleButton(Icons.Outlined.MoreHoriz, stringResource(R.string.sheets_more), { menu = true },
                            modifier = Modifier.testTag("sheets.more"))
                        SenkoMenu(expanded = menu, onDismissRequest = { menu = false }, modifier = Modifier.semantics { testTagsAsResourceId = true },
                            minWidth = MENU_MIN_WIDTH, alignEnd = true) {
                            if (!redoInBar && model.readOnly == null) {
                                SenkoMenuItem(
                                    stringResource(R.string.sheets_redo),
                                    onClick = { menu = false; model.redo() },
                                    modifier = Modifier.testTag("sheets.redo"),
                                    icon = Icons.AutoMirrored.Outlined.Redo,
                                    enabled = model.redoEnabled,
                                )
                            }
                            if (model.phase == SheetsModel.Phase.Ready) {
                                SenkoMenuItem(
                                    stringResource(R.string.sheets_make_copy),
                                    onClick = { menu = false; saveCopyAndOpen() },
                                )
                            }
                            SenkoMenuItem(
                                stringResource(R.string.sheets_zoom_reset),
                                onClick = { menu = false; scroll.zoom = 1f },
                            )
                        }
                    }
                },
                colors = TopAppBarDefaults.topAppBarColors(containerColor = MaterialTheme.colorScheme.surface),
            )
        },
    ) { padding ->
        // Where Ask Senko's panel sits: the phone's sheet over the editor below the bar; a side column on the trailing edge
        // of a tablet-sized window, with the editor narrowed beside it; beyond a vertical hinge, the pane after it in
        // reading order (EditorChatPanel's BeyondHinge), with the editor in the reading-start pane. The editor only gets
        // narrower on the panel's side, so the grid keeps its place and its scroll; the bar stays reachable throughout.
        val configuration = LocalConfiguration.current
        val hinge = rememberVerticalHinge()
        val rtl = LocalLayoutDirection.current.startsOnRight
        val windowWidthPx = LocalView.current.rootView.width
        val placement = EditorChatPanelPlacement.resolve(
            configuration.screenWidthDp.toFloat(), configuration.screenHeightDp.toFloat(), hinge, windowWidthPx, rtl,
        )
        val beside = when {
            !askShown -> Modifier
            placement is EditorChatPanelPlacement.Side -> Modifier.padding(end = placement.widthDp.dp)
            placement is EditorChatPanelPlacement.BeyondHinge && hinge != null -> {
                // The hinge band too: on an occluding hinge the grid's edge must not sit under it.
                val pane = with(density) { SheetsHingePadding.px(hinge, windowWidthPx, rtl).toDp() }
                if (rtl) Modifier.absolutePadding(left = pane) else Modifier.absolutePadding(right = pane)
            }
            else -> Modifier
        }
        Box(Modifier.padding(padding).fillMaxSize()) {
            // While the panel is open only the panel avoids the keyboard (iOS twin: the editor ignores the keyboard
            // while the panel is open): the panel's field raising it would shrink the grid, and its size-keyed reveal
            // would scroll the selection to the top and leave it there (the title rows gone after every Ask).
            Box(Modifier.fillMaxSize().then(beside).then(if (askShown) Modifier else Modifier.imePadding())) {
                Column(Modifier.fillMaxSize()) {
                    when (val phase = model.phase) {
                        SheetsModel.Phase.Loading -> Box(Modifier.fillMaxSize(), contentAlignment = Alignment.Center) { SenkoSpinner() }
                        is SheetsModel.Phase.Failed -> Box(Modifier.fillMaxSize().padding(32.dp), contentAlignment = Alignment.Center) {
                            Column(horizontalAlignment = Alignment.CenterHorizontally) {
                                Text(stringResource(phase.message), style = MaterialTheme.typography.bodyLarge, modifier = Modifier.testTag("sheets.failed"))
                                // A refused .xls: the engine's reason (R5 wave 2).
                                phase.detail?.let {
                                    Spacer(Modifier.height(8.dp))
                                    Text(it, style = MaterialTheme.typography.bodyMedium, color = MaterialTheme.colorScheme.onSurfaceVariant,
                                        modifier = Modifier.testTag("sheets.failed.detail"))
                                }
                            }
                        }
                        SheetsModel.Phase.Ready -> {
                            if (!wide) {
                                // Phones: the title row under the bar (the editors' shared shell).
                                SenkoDocumentHeading(model.file.nameWithoutExtension, SenkoEditorApp.Sheets,
                                    Modifier.fillMaxWidth().padding(horizontal = SenkoSpace.s20, vertical = SenkoSpace.s8)
                                        .semantics { heading() }.testTag("sheets.title"))
                                HorizontalDivider(color = MaterialTheme.colorScheme.outlineVariant)
                            }
                            if (wide && model.readOnly == null) SheetsRibbon(model, ribbonTab, { ribbonTab = it }, askWorking = askWorking)
                            if (finding && wide) FindBar(model) { finding = false }
                            Notice(model)
                            // Ask Senko is in the top bar (phones) or on the ribbon (wide), not the formula bar.
                            FormulaBar(model, scroll, wide, gridFocus)
                            HorizontalDivider(color = MaterialTheme.colorScheme.outline)
                            // R5 wave 2: on wide windows the PivotTable field panel sits beside the grid.
                            Box(Modifier.weight(1f).fillMaxWidth()) {
                                Row(Modifier.fillMaxSize()) {
                                    SheetsGrid(model, scroll, gridFocus, Modifier.weight(1f).fillMaxSize()) { if (wide) SheetContextMenu(model) }
                                    if (wide && model.pivotPanelOpen) {
                                        Box(Modifier.width(1.dp).fillMaxHeight().background(MaterialTheme.colorScheme.outline))
                                        Surface(color = MaterialTheme.colorScheme.surfaceContainerLow, modifier = Modifier.width(PIVOT_PANEL_DP.dp).fillMaxHeight()) {
                                            PivotPanelContent(model, onClose = { model.pivotPanelOpen = false })
                                        }
                                    }
                                }
                                // With Ask Senko's panel open the note (another chat's edit; the panel's own carry its
                                // Undo) sits at the grid's top, under the formula bar or ribbon, clear of the panel's
                                // composer (iOS twin: SheetsScreen's agentNote).
                                if (askShown) SenkoEditNote(model, Modifier.align(Alignment.TopCenter), top = true)
                            }
                            if (!wide) SheetContextSheet(model) { scroll.sheetTop = it }
                            if (!wide && model.pivotPanelOpen) PivotPanelSheet(model) { scroll.sheetTop = it }
                            if (!wide && !model.pivotPanelOpen && model.activePivot != null) PivotFieldsPill(model)
                            if (!wide && model.formatOpen) SheetFormatSheet(model) { scroll.sheetTop = it }
                            if (model.filling) FillHint(model)
                            if (model.moving) MoveHint(model)
                            SheetTabs(model)
                            // Phones (the editors' shared shell): the ribbon's tabs at the bottom, hidden under Ask Senko.
                            if (!wide && model.readOnly == null && !askShown) {
                                OfficeToolBar(listOf(
                                    OfficeToolBarItem(Icons.Outlined.TextFields, stringResource(R.string.office_format), "sheets.format",
                                        selected = model.formatOpen, enabled = model.editable) { model.menuOpen = false; model.formatOpen = true },
                                    OfficeToolBarItem(Icons.Outlined.GridOn, stringResource(R.string.sheets_tab_cells), "sheets.tool.cells",
                                        selected = toolsSheet == SheetsToolsKind.CELLS, enabled = model.editable) { toolsSheet = SheetsToolsKind.CELLS },
                                    OfficeToolBarItem(Icons.Outlined.Functions, stringResource(R.string.sheets_tool_function), "sheets.tool.function",
                                        enabled = model.editable) { model.beginEdit("=") },
                                    OfficeToolBarItem(Icons.Outlined.SwapVert, stringResource(R.string.sheets_tab_data), "sheets.tool.data",
                                        selected = toolsSheet == SheetsToolsKind.DATA, enabled = model.editable) { toolsSheet = SheetsToolsKind.DATA },
                                    OfficeToolBarItem(Icons.Outlined.Add, stringResource(R.string.sheets_short_insert), "sheets.tool.insert",
                                        selected = toolsSheet == SheetsToolsKind.INSERT, enabled = model.editable) { toolsSheet = SheetsToolsKind.INSERT },
                                ))
                            }
                            toolsSheet?.let { kind -> SheetsToolsSheet(model, kind, { scroll.sheetTop = it }) { toolsSheet = null; scroll.sheetTop = 0f } }
                        }
                    }
                }
                // The toast belongs to the editor: Ask Senko's panel draws over it, so it never covers the composer.
                // The screen's passing notes (Sheets' toasts), above the tabs.
                val notes = rememberSenkoPassingNoteState()
                // The model's note (a string resource) passes for 4 seconds (`motion.toastLong`), then clears.
                model.toast?.let { note ->
                    val text = stringResource(note)
                    LaunchedEffect(note) {
                        notes.show(text, Icons.Outlined.Info, SenkoMotion.TOAST_LONG.toLong())
                        delay(TOAST_MS)
                        model.toast = null
                    }
                }
                // An Analyze tool's note ("Cells changed to numbers: 3") passes the same way.
                model.toolNote?.let { note ->
                    val text = if (note.arg != null) stringResource(note.text, note.arg) else stringResource(note.text)
                    LaunchedEffect(note) {
                        notes.show(text, Icons.Outlined.Info, SenkoMotion.TOAST_LONG.toLong())
                        delay(TOAST_MS)
                        model.toolNote = null
                    }
                }
                SenkoPassingNoteHost(notes, Modifier.align(Alignment.BottomCenter).padding(start = 16.dp, end = 16.dp, bottom = 64.dp).testTag("sheets.toast"))
                if (model.exporting) ExportingNote(Modifier.align(Alignment.Center))
                // The note is for other chats' edits (the panel's own carry its Undo); with the panel open it sits at the
                // grid's top instead (above), so it never covers the panel's composer.
                if (!askShown) SenkoEditNote(model, Modifier.align(Alignment.BottomCenter))
            }
            if (askShown) {
                // "Open AI Settings": the editor closes first (every change is saved), then Settings › Providers opens.
                SheetsAskPanelView(askPanel, hinge, onOpenSettings)
            }
        }
    }

    model.alert?.let { alert ->
        val lines = listOfNotNull(alert.detailRes?.let { stringResource(it) }, alert.detail) + alert.warnings?.let { warningLines(it) }.orEmpty()
        SenkoDialog(
            stringResource(alert.title), lines.takeIf { it.isNotEmpty() }?.joinToString("\n"),
            listOf(SenkoDialogAction(stringResource(R.string.sheets_ok), Icons.Outlined.Check, SenkoActionKind.Primary) { model.alert = null }),
            onDismiss = { model.alert = null },
        )
    }
    if (model.merging) MergeDialog(model)
    if (model.seriesOpen) FillSeriesDialog(model) { model.seriesOpen = false }
    ChartTypeDialog(model)
    ChartTitleDialog(model)
    PivotDialogs(model)
    SheetsToolsDialogs(model)
    pdfDialog?.let { print ->
        PdfOptionsDialog(model, print, onDismiss = { pdfDialog = null }) { options ->
            pdfDialog = null
            exportPdf(print, options)
        }
    }
    if (model.prompting) {
        EditPrompt(
            model,
            onEditCopy = { scope.launch { model.editCopy()?.let(onOpen) } },
        )
    }
}

/** A summary's lines, worded by effect (never by the engine's English messages). */
@Composable
private fun warningLines(summary: SheetFiles.Summary): List<String> = listOfNotNull(
    warningTexts(summary.dropped).takeIf { it.isNotEmpty() }?.let { stringResource(R.string.sheets_notice_dropped, it.joinToString(stringResource(R.string.sheets_list_separator))) },
    warningTexts(summary.changed).takeIf { it.isNotEmpty() }?.let { stringResource(R.string.sheets_notice_changed, it.joinToString(stringResource(R.string.sheets_list_separator))) },
    warningTexts(summary.kept).takeIf { it.isNotEmpty() }?.let { stringResource(R.string.sheets_notice_kept, it.joinToString(stringResource(R.string.sheets_list_separator))) },
)

/** Listed warnings in the user's language, by code ([SheetWarningText]); the engine's English for a code it lacks. */
@Composable
private fun warningTexts(items: List<SheetFiles.Listed>): List<String> {
    val words = items.associate { item -> item.code to SheetWarningText.summary(item.code)?.let { stringResource(it) } }
    return SheetFiles.shownText(items, words::get)
}

/**
 * U-3, "warn once, then edit": before the first content-changing action of this open on a file whose save
 * would remove content. Keep Editing applies it; Edit a Copy opens a copy instead; Cancel applies nothing.
 */
@OptIn(androidx.compose.ui.ExperimentalComposeUiApi::class)
@Composable
private fun EditPrompt(model: SheetsModel, onEditCopy: () -> Unit) {
    val list = warningTexts(model.dropped)
    // Three answers stacked at full width, Keep Editing first (the answers are the dialog's content).
    SenkoDialog(
        stringResource(R.string.sheets_u3_title),
        stringResource(R.string.sheets_u3_message, model.file.name, list.joinToString(stringResource(R.string.sheets_list_separator))),
        emptyList(),
        onDismiss = model::cancelPrompt,
        modifier = Modifier.semantics { testTagsAsResourceId = true }.testTag("sheets.u3"),
    ) {
        Column(verticalArrangement = Arrangement.spacedBy(SenkoSpace.s8)) {
            SenkoActionButton(stringResource(R.string.sheets_u3_keep), Icons.Outlined.Edit, model::keepEditing, fillWidth = true,
                modifier = Modifier.fillMaxWidth().testTag("sheets.u3.keep"))
            SenkoActionButton(stringResource(R.string.sheets_u3_copy), Icons.Outlined.ContentCopy, onEditCopy, kind = SenkoActionKind.Secondary,
                fillWidth = true, modifier = Modifier.fillMaxWidth().testTag("sheets.u3.copy"))
            SenkoActionButton(stringResource(R.string.sheets_cancel), Icons.Outlined.Close, model::cancelPrompt, kind = SenkoActionKind.Secondary,
                fillWidth = true, modifier = Modifier.fillMaxWidth().testTag("sheets.u3.cancel"))
        }
    }
}

/**
 * R4: "Senko edited this sheet", with Undo (a normal undo of the agent's one step), after an edit from chat or Ask
 * Senko; it goes after [NOTE_MS], on ✕, or with Undo.
 */
@Composable
private fun SenkoEditNote(model: SheetsModel, modifier: Modifier, top: Boolean = false) {
    model.senkoEdit ?: return
    // A Style banner on a card, floating over the grid's edge.
    Box(
        modifier
            .padding(start = 16.dp, end = 16.dp, top = if (top) 8.dp else 0.dp, bottom = if (top) 0.dp else 64.dp)
            .widthIn(max = 480.dp).senkoCard()
            .semantics { liveRegion = LiveRegionMode.Polite }
            .testTag("sheets.senko.note"),
    ) {
        SenkoBanner(stringResource(R.string.sheets_senko_edited), { SenkoMark(SenkoIconSize.control) }, "sheets.senko.banner", floating = true) {
            // Undo only while it would undo Senko's step: nothing changed the sheet since (final review I2).
            SenkoBannerAction(stringResource(R.string.sheets_senko_undo), Icons.AutoMirrored.Outlined.Undo, model.canUndoSenkoEdit, "sheets.senko.undo",
                model::undoSenkoEdit)
            SenkoIconButton(Icons.Outlined.Close, stringResource(R.string.sheets_dismiss), { model.senkoEdit = null }, selected = null,
                modifier = Modifier.testTag("sheets.senko.dismiss"))
        }
    }
}

/** "Preparing PDF…" while the engine prints the workbook (a large one takes a moment). */
@Composable
private fun ExportingNote(modifier: Modifier) {
    Surface(
        shape = RoundedCornerShape(SenkoRadius.lg), tonalElevation = 6.dp, shadowElevation = 6.dp,
        modifier = modifier.semantics { liveRegion = LiveRegionMode.Polite }.testTag("sheets.exporting"),
    ) {
        Row(Modifier.padding(horizontal = 24.dp, vertical = 20.dp), verticalAlignment = Alignment.CenterVertically) {
            SenkoSpinner()
            Spacer(Modifier.width(16.dp))
            Text(stringResource(R.string.sheets_exporting), style = MaterialTheme.typography.bodyLarge)
        }
    }
}

/** Phones (R5 wave 2): on a PivotTable's report, a pill above the tabs opens its field panel. */
@Composable
private fun PivotFieldsPill(model: SheetsModel) {
    Box(Modifier.fillMaxWidth().padding(vertical = 6.dp), contentAlignment = Alignment.Center) {
        SenkoChip(stringResource(R.string.sheets_pivot_fields), Icons.Outlined.TableChart, null, model::openPivotPanel,
            Modifier.testTag("sheets.pivot.open"))
    }
}

/** Fill mode's hint, with ✕ to leave it without filling. */
@Composable
private fun FillHint(model: SheetsModel) {
    val colors = MaterialTheme.colorScheme
    Surface(color = colors.surfaceContainerHigh, modifier = Modifier.fillMaxWidth().testTag("sheets.fillhint")) {
        Row(Modifier.padding(start = 16.dp, end = 4.dp), verticalAlignment = Alignment.CenterVertically) {
            Text(stringResource(R.string.sheets_fill_hint), style = MaterialTheme.typography.bodySmall, color = colors.onSurface, modifier = Modifier.weight(1f))
            SenkoIconButton(Icons.Outlined.Close, stringResource(R.string.sheets_dismiss), model::endFill, selected = null,
                modifier = Modifier.testTag("sheets.fillhint.close"))
        }
    }
}

/**
 * The context menu's items: Cut, Copy, Paste, Paste Values, Fill, Clear Contents, Insert, Delete, Sort and Filter,
 * each disabled while its command isn't enabled. Insert… and Delete… on cells open their choice of entire rows or
 * entire columns in place, with a Back row. Shared by the dropdown (wide) and the bottom sheet (phones).
 */
@Composable
private fun ContextMenuItems(model: SheetsModel, choice: SheetAction?, columns: Int = 1, onChoice: (SheetAction?) -> Unit) {
    // R5 wave 2: with a chart selected, the menu is the chart's.
    if (model.selectedChartInfo != null) {
        ChartMenuItems(model)
        return
    }
    val items = if (choice != null) SheetMenu.choices(choice, model.commands, model.editable) else model.menuItems
    if (choice != null) {
        SenkoMenuItem(
            stringResource(R.string.sheets_menu_back),
            onClick = { onChoice(null) },
            modifier = Modifier.testTag("sheets.menu.back"),
            icon = Icons.AutoMirrored.Outlined.ArrowBack,
        )
    }
    @Composable
    fun entry(item: SheetMenu.Item, modifier: Modifier) {
        val opens = item.action == SheetAction.INSERT_CHOICE || item.action == SheetAction.DELETE_CHOICE
        SenkoMenuItem(
            stringResource(item.action.label),
            onClick = { if (opens) onChoice(item.action) else model.perform(item.action) },
            modifier = modifier.testTag("sheets.menu.${item.action.tag}"),
            enabled = item.enabled,
            // Ask Senko wears the Senko mark, as Docs' Draft does.
            senkoMark = item.action == SheetAction.ASK,
            labelMaxLines = 2,
        )
    }
    if (columns <= 1) {
        for (item in items) entry(item, Modifier)
    } else {
        // Rows of [columns] items: half the height, so the sheet leaves the selection in view.
        for (row in items.chunked(columns)) {
            Row(Modifier.fillMaxWidth()) {
                for (item in row) entry(item, Modifier.weight(1f))
                repeat(columns - row.size) { Spacer(Modifier.weight(1f)) }
            }
        }
    }
}

/** Wide layouts: the context menu as a dropdown hung next to the selection. */
@OptIn(androidx.compose.ui.ExperimentalComposeUiApi::class)
// style: exception (Style composition: composes SenkoMenu with the context menu's rows; draws no control look of its own)
@Composable private fun SheetContextMenu(model: SheetsModel) {
    var choice by remember { mutableStateOf<SheetAction?>(null) }
    LaunchedEffect(model.menuOpen) { if (!model.menuOpen) choice = null }
    SenkoMenu(
        expanded = model.menuOpen,
        onDismissRequest = { model.menuOpen = false },
        modifier = Modifier.semantics { testTagsAsResourceId = true }.testTag("sheets.menu"),
        minWidth = MENU_MIN_WIDTH,
    ) {
        ContextMenuItems(model, choice) { choice = it }
    }
}

/**
 * Phones (review M5): the context menu as a modal bottom sheet, so it never covers the top bar, and in two columns,
 * so it stays low enough to leave the selection in view. Headed by the selection's name; a light scrim, as Docs'
 * format sheet, keeps the grid readable behind.
 */
@OptIn(ExperimentalMaterial3Api::class, androidx.compose.ui.ExperimentalComposeUiApi::class)
@Composable
private fun SheetContextSheet(model: SheetsModel, onTop: (Float) -> Unit) {
    if (!model.menuOpen) return
    var choice by remember { mutableStateOf<SheetAction?>(null) }
    val colors = MaterialTheme.colorScheme
    ModalBottomSheet(
        onDismissRequest = { model.menuOpen = false },
        sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true),
        containerColor = colors.surfaceContainerLow,
        scrimColor = LocalSenkoPalette.current.scrim,
        // The sheet is a window of its own: its tags are exposed there too.
        modifier = Modifier.semantics { testTagsAsResourceId = true }.testTag("sheets.menu"),
        dragHandle = { SheetHandle(onTop) },
    ) {
        Column(Modifier.fillMaxWidth().verticalScroll(rememberScrollState()).navigationBarsPadding().padding(bottom = 8.dp)) {
            Text(
                model.nameBox,
                style = MaterialTheme.typography.titleSmall,
                color = colors.onSurfaceVariant,
                modifier = Modifier.padding(horizontal = 16.dp, vertical = 4.dp).testTag("sheets.menu.title"),
            )
            ContextMenuItems(model, choice, columns = 2) { choice = it }
        }
    }
}

/**
 * The notice above the formula bar: a file read-only because another window has it open says so; a failed save
 * says so; otherwise the open's warnings are noted once, worded by effect (what saving removes or changes, what
 * is kept but not active). Dismissible. iOS: SheetsScreen.notice.
 */
@Composable
private fun Notice(model: SheetsModel) {
    // R5 wave 2: an .xls says what saving does, until it has saved as .xlsx.
    model.xlsSource?.let { xls ->
        // The name the save will make needs a look at the Documents folder: off the main thread (R5e N4).
        val xlsxName by produceState(SheetFiles.xlsxTitle(xls) + ".xlsx", xls) {
            value = withContext(Dispatchers.IO) { model.xlsxName() } ?: value
        }
        Surface(color = MaterialTheme.colorScheme.surfaceContainerHigh, modifier = Modifier.fillMaxWidth().testTag("sheets.xlsnote")) {
            Row(Modifier.padding(start = 16.dp, end = 16.dp, top = 10.dp, bottom = 10.dp), verticalAlignment = Alignment.CenterVertically) {
                Icon(Icons.Outlined.Info, null, tint = MaterialTheme.colorScheme.onSurfaceVariant, modifier = Modifier.size(SenkoIconSize.control))
                Spacer(Modifier.width(12.dp))
                Text(
                    stringResource(R.string.sheets_xls_note, xlsxName, "." + xls.extension.lowercase()),
                    style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurface,
                )
            }
        }
    }
    val reason = model.readOnly
    val failed = model.saveFailed
    val note = reason == null && !model.warnings.isEmpty
    if (((reason == null && !note) || model.noticeDismissed) && !failed) return
    val lines = if (note) warningLines(model.warnings) else emptyList()
    Surface(color = MaterialTheme.colorScheme.surfaceContainerHigh, modifier = Modifier.fillMaxWidth().testTag("sheets.notice")) {
        Row(Modifier.padding(start = 16.dp, end = 4.dp, top = 8.dp, bottom = 8.dp), verticalAlignment = Alignment.CenterVertically) {
            Icon(Icons.Outlined.Info, null, tint = MaterialTheme.colorScheme.onSurfaceVariant, modifier = Modifier.size(SenkoIconSize.control))
            Spacer(Modifier.width(12.dp))
            Column(Modifier.weight(1f)) {
                val message = when {
                    failed -> stringResource(R.string.sheets_save_failed)
                    reason == SheetFiles.ReadOnly.OPEN_ELSEWHERE -> stringResource(R.string.sheets_notice_elsewhere)
                    else -> lines.joinToString("\n")
                }
                Text(message, style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurface)
            }
            if (!failed) {
                SenkoIconButton(Icons.Outlined.Close, stringResource(R.string.sheets_dismiss), { model.noticeDismissed = true }, selected = null)
            }
        }
    }
}

/** Name box, `fx`, the content (a text field while editing), the Read only pill; zoom on wide windows. */
@Composable
private fun FormulaBar(model: SheetsModel, scroll: SheetScroll, wide: Boolean, gridFocus: FocusRequester) {
    val colors = MaterialTheme.colorScheme
    val field = remember { FocusRequester() }
    val name = model.nameBox
    fun done(move: SheetsModel.Move) {
        model.commit(move)
        runCatching { gridFocus.requestFocus() }
    }
    fun cancel() {
        model.cancelEdit()
        runCatching { gridFocus.requestFocus() }
    }
    LaunchedEffect(model.editing) { if (model.editing) runCatching { field.requestFocus() } }
    Surface(color = colors.surfaceContainer, modifier = Modifier.fillMaxWidth()) {
        Row(Modifier.heightIn(min = 48.dp).padding(horizontal = 8.dp), verticalAlignment = Alignment.CenterVertically) {
            val nameLabel = if (model.selection.isSingleCell || model.selectedMerge != null) stringResource(R.string.sheets_name_box, name)
            else stringResource(R.string.sheets_name_box_range, name)
            // Cell references and formulas read left-to-right like the grid; the bar around them mirrors.
            KeepLtr {
                Box(
                    Modifier.widthIn(min = 64.dp).height(32.dp)
                        .background(colors.surfaceContainerHigh, RoundedCornerShape(SenkoRadius.sm))
                        .border(SenkoBorder.regular, colors.outline, RoundedCornerShape(SenkoRadius.sm))
                        .padding(horizontal = 10.dp)
                        .semantics { contentDescription = nameLabel }
                        .testTag("sheets.namebox"),
                    contentAlignment = Alignment.Center,
                ) {
                    Text(name, style = MaterialTheme.typography.labelLarge, color = colors.onSurface, maxLines = 1)
                }
            }
            Text(
                "fx", modifier = Modifier.padding(horizontal = 12.dp), color = colors.onSurfaceVariant,
                fontStyle = FontStyle.Italic, fontWeight = FontWeight.Medium, style = MaterialTheme.typography.bodyLarge,
            )
            val contentLabel = stringResource(R.string.sheets_formula_label)
            KeepLtr {
                Box(Modifier.weight(1f).heightIn(min = 48.dp), contentAlignment = Alignment.CenterStart) {
                    if (model.editing) {
                        BasicTextField(
                            value = model.draft,
                            onValueChange = { model.draft = it },
                            singleLine = true,
                            textStyle = MaterialTheme.typography.bodyLarge.copy(color = colors.onSurface),
                            cursorBrush = SolidColor(Ember),
                            keyboardOptions = KeyboardOptions(imeAction = ImeAction.Done, autoCorrectEnabled = false),
                            keyboardActions = KeyboardActions(onDone = { done(SheetsModel.Move.DOWN) }),
                            modifier = Modifier.fillMaxWidth().focusRequester(field).testTag("sheets.formula.field")
                                .semantics { contentDescription = contentLabel }
                                .onPreviewKeyEvent { event ->
                                    if (event.type != KeyEventType.KeyDown) return@onPreviewKeyEvent false
                                    // Docs' IME rule: while the keyboard composes (Japanese conversion), its keys are the input method's.
                                    if (model.draft.composition != null) return@onPreviewKeyEvent false
                                    when (event.key) {
                                        Key.Enter, Key.NumPadEnter -> { done(if (event.isShiftPressed) SheetsModel.Move.UP else SheetsModel.Move.DOWN); true }
                                        Key.Tab -> { done(if (event.isShiftPressed) SheetsModel.Move.LEFT else SheetsModel.Move.RIGHT); true }
                                        Key.Escape -> { cancel(); true }
                                        else -> false
                                    }
                                },
                        )
                    } else {
                        Text(
                            model.content.ifEmpty { if (model.editable) stringResource(R.string.sheets_formula_hint) else "" },
                            color = if (model.content.isEmpty()) colors.onSurfaceVariant.copy(alpha = 0.6f) else colors.onSurface,
                            style = MaterialTheme.typography.bodyLarge,
                            maxLines = 1,
                            overflow = TextOverflow.Ellipsis,
                            modifier = Modifier.fillMaxWidth().heightIn(min = 48.dp)
                                .clickable(enabled = model.editable, onClickLabel = contentLabel) { model.beginEdit() }
                                .wrapContentHeightCenter()
                                .testTag("sheets.formula"),
                        )
                    }
                }
            }
            if (model.editing) {
                SenkoIconButton(Icons.Outlined.Close, stringResource(R.string.sheets_formula_cancel), ::cancel, selected = null,
                    modifier = Modifier.testTag("sheets.formula.cancel"))
                SenkoIconButton(Icons.Outlined.Check, stringResource(R.string.sheets_formula_commit), { done(SheetsModel.Move.DOWN) }, selected = null,
                    modifier = Modifier.testTag("sheets.formula.commit"))
            }
            if (model.readOnly != null) {
                Box(Modifier.padding(start = 8.dp).testTag("sheets.readonly")) {
                    SenkoBadge(stringResource(R.string.sheets_read_only), SenkoTone.Neutral)
                }
            }
            if (wide) {
                Spacer(Modifier.width(8.dp))
                SenkoIconButton(Icons.Outlined.Remove, stringResource(R.string.sheets_zoom_out),
                    { scroll.zoom = SheetScroll.STEPS.lastOrNull { it < scroll.zoom - 0.001f } ?: SheetScroll.MIN_ZOOM }, selected = null)
                Text(
                    stringResource(R.string.sheets_zoom_percent, (scroll.zoom * 100).toInt()),
                    style = MaterialTheme.typography.labelLarge, color = colors.onSurfaceVariant,
                    modifier = Modifier.widthIn(min = 44.dp).testTag("sheets.zoom"),
                )
                SenkoIconButton(Icons.Outlined.Add, stringResource(R.string.sheets_zoom_in),
                    { scroll.zoom = SheetScroll.STEPS.firstOrNull { it > scroll.zoom + 0.001f } ?: SheetScroll.MAX_ZOOM }, selected = null)
            }
        }
    }
}

private fun Modifier.wrapContentHeightCenter(): Modifier = this.then(Modifier.padding(vertical = 13.dp))

/**
 * The bottom tab row: hidden sheets behind a count, + (Add Sheet; with hidden sheets, a menu that also unhides
 * them), and the tabs (a colour dot per tab colour, an ember underline on the shown one). A long press on a tab
 * opens Rename, Duplicate, Move Left, Move Right, Hide and Delete (a hidden tab: Unhide). A CSV holds one sheet.
 */
@OptIn(androidx.compose.ui.ExperimentalComposeUiApi::class)
@Composable
private fun SheetTabs(model: SheetsModel) {
    val colors = MaterialTheme.colorScheme
    var hiddenMenu by remember { mutableStateOf(false) }
    var addMenu by remember { mutableStateOf(false) }
    var tabMenu by remember { mutableStateOf<Int?>(null) }
    var renaming by remember { mutableStateOf<Int?>(null) }
    var deleting by remember { mutableStateOf<Int?>(null) }
    val tabsLabel = stringResource(R.string.sheets_tabs_label)
    val menuTags = Modifier.semantics { testTagsAsResourceId = true }
    Surface(color = colors.surfaceContainer, modifier = Modifier.fillMaxWidth().navigationBarsPadding()) {
        Column {
            HorizontalDivider(color = colors.outline)
            Row(Modifier.height(48.dp), verticalAlignment = Alignment.CenterVertically) {
                val hidden = model.hiddenSheets.filter { model.sheets[it].name !in model.revealed }
                if (hidden.isNotEmpty()) {
                    Box {
                        val label = pluralStringResource(R.plurals.sheets_hidden_count, hidden.size, hidden.size)
                        Row(
                            Modifier.fillMaxHeight().clickable(onClickLabel = label) { hiddenMenu = true }
                                .semantics { contentDescription = label }
                                .testTag("sheets.hidden")
                                .padding(horizontal = 12.dp),
                            verticalAlignment = Alignment.CenterVertically,
                        ) {
                            Icon(Icons.Outlined.VisibilityOff, null, Modifier.size(SenkoIconSize.control), tint = colors.onSurfaceVariant)
                            Spacer(Modifier.width(4.dp))
                            Text(hidden.size.toString(), style = MaterialTheme.typography.labelLarge, color = colors.onSurfaceVariant)
                            Icon(Icons.Outlined.KeyboardArrowUp, null, Modifier.size(SenkoIconSize.control), tint = colors.onSurfaceVariant)
                        }
                        SenkoMenu(expanded = hiddenMenu, onDismissRequest = { hiddenMenu = false }, modifier = menuTags, minWidth = MENU_MIN_WIDTH) {
                            for (index in hidden) {
                                val name = model.sheets[index].name
                                SenkoMenuItem(
                                    name,
                                    onClick = { hiddenMenu = false; model.reveal(index) },
                                    modifier = Modifier.testTag("sheets.hidden.$name"),
                                )
                            }
                        }
                    }
                    Box(Modifier.width(1.dp).height(24.dp).background(colors.outline))
                }
                if (model.editable) {
                    Box {
                        val unhide = model.hiddenSheets
                        SenkoIconButton(Icons.Outlined.Add, stringResource(R.string.sheets_add_sheet_label),
                            { if (model.csv || unhide.isNotEmpty()) addMenu = true else model.addSheet() }, selected = null,
                            modifier = Modifier.testTag("sheets.addsheet"))
                        SenkoMenu(expanded = addMenu, onDismissRequest = { addMenu = false }, modifier = menuTags, minWidth = MENU_MIN_WIDTH) {
                            SenkoMenuItem(
                                stringResource(R.string.sheets_add_sheet),
                                onClick = { addMenu = false; model.addSheet() },
                                modifier = Modifier.testTag("sheets.addsheet.add"),
                                enabled = SheetTabRules.canAdd(model.csv, model.editable),
                            )
                            for (index in unhide) {
                                val name = model.sheets[index].name
                                SenkoMenuItem(
                                    stringResource(R.string.sheets_unhide_named, name),
                                    onClick = { addMenu = false; model.unhideSheet(index) },
                                    modifier = Modifier.testTag("sheets.addsheet.unhide.$name"),
                                    enabled = SheetTabRules.canUnhide(model.csv, model.editable),
                                )
                            }
                            if (model.csv) CsvNote()
                        }
                    }
                }
                LazyRow(Modifier.fillMaxHeight().weight(1f).semantics { contentDescription = tabsLabel }) {
                    items(model.tabs, key = { model.sheets[it].name }) { index ->
                        Box {
                            SheetTab(
                                model.sheets[index], selected = index == model.sheet,
                                onClick = { model.selectSheet(index) },
                                onLongClick = if (model.editable) ({ tabMenu = index }) else null,
                            )
                            SenkoMenu(expanded = tabMenu == index, onDismissRequest = { tabMenu = null }, modifier = menuTags, minWidth = MENU_MIN_WIDTH) {
                                TabMenu(model, index, close = { tabMenu = null }, onRename = { renaming = index }, onDelete = { deleting = index })
                            }
                        }
                    }
                }
            }
        }
    }
    renaming?.let { index ->
        val name = model.sheets.getOrNull(index)?.name
        if (name == null) renaming = null
        else RenameSheetDialog(name, onDismiss = { renaming = null }) { text, done -> model.renameSheet(index, text, done) }
    }
    deleting?.let { index -> DeleteSheetDialog(model, index) { deleting = null } }
}

/**
 * "Delete the sheet “‹name›”? You can undo this.": Delete or Cancel. The tab menu's Delete and the ribbon's Delete
 * Sheet both ask through it (after U-3). [onDismiss] closes it either way; nothing shows for a sheet that's gone.
 */
@OptIn(androidx.compose.ui.ExperimentalComposeUiApi::class)
// style: exception (Style composition: composes SenkoDialog; draws no control look of its own)
@Composable internal fun DeleteSheetDialog(model: SheetsModel, index: Int, onDismiss: () -> Unit) {
    val name = model.sheets.getOrNull(index)?.name
    LaunchedEffect(name) { if (name == null) onDismiss() }
    if (name == null) return
    SenkoDialog(
        stringResource(R.string.sheets_delete_title), stringResource(R.string.sheets_delete_message, name),
        listOf(
            SenkoDialogAction(stringResource(R.string.sheets_cancel), Icons.Outlined.Close, onClick = onDismiss),
            SenkoDialogAction(stringResource(R.string.sheets_delete_confirm), Icons.Outlined.Delete, SenkoActionKind.Destructive,
                tag = "sheets.delete.confirm") { onDismiss(); model.deleteSheet(index) },
        ),
        onDismiss = onDismiss,
        modifier = Modifier.semantics { testTagsAsResourceId = true }.testTag("sheets.delete"),
    )
}

/** A tab's menu, by SheetTabRules. Rename and Delete go through [onRename] and [onDelete] (a dialog first). */
// style: exception (Style composition: composes SenkoMenuItem rows for a tab's SenkoMenu; draws no control look of its own)
@Composable private fun TabMenu(model: SheetsModel, index: Int, close: () -> Unit, onRename: () -> Unit, onDelete: () -> Unit) {
    val rules = SheetTabRules.menu(model.sheets, index, model.csv, model.editable)
    @Composable
    fun item(@StringRes label: Int, tag: String, enabled: Boolean, action: () -> Unit) {
        SenkoMenuItem(
            stringResource(label),
            onClick = { close(); action() },
            modifier = Modifier.testTag("sheets.tabmenu.$tag"),
            enabled = enabled,
        )
    }
    if (model.sheets.getOrNull(index)?.visibility != SheetInfo.Visibility.VISIBLE) {
        item(R.string.sheets_tab_unhide, "unhide", rules.unhide) { model.unhideSheet(index) }
    } else {
        // Renaming asks U-3 first, before its dialog, so nothing typed is lost to the prompt.
        item(R.string.sheets_tab_rename, "rename", rules.rename) { model.ask(onRename) }
        item(R.string.sheets_tab_duplicate, "duplicate", rules.duplicate) { model.duplicateSheet(index) }
        item(R.string.sheets_tab_move_earlier, "moveleft", rules.moveLeft) { model.moveSheet(index, -1) }
        item(R.string.sheets_tab_move_later, "moveright", rules.moveRight) { model.moveSheet(index, 1) }
        item(R.string.sheets_tab_hide, "hide", rules.hide) { model.hideSheet(index) }
        item(R.string.sheets_tab_delete, "delete", rules.delete) { model.ask(onDelete) }
    }
    if (rules.csvNote) CsvNote()
}

@Composable
private fun CsvNote() {
    Text(
        stringResource(R.string.sheets_csv_one_sheet),
        style = MaterialTheme.typography.bodySmall,
        color = MaterialTheme.colorScheme.onSurfaceVariant,
        modifier = Modifier.padding(horizontal = 16.dp, vertical = 8.dp).widthIn(max = 240.dp).testTag("sheets.csvnote"),
    )
}

/**
 * Rename: the name, prefilled and selected. A refusal shows under the field (GridCraft's reason as a sentence,
 * else its message) and the dialog stays open until a name is taken or the user cancels.
 */
@OptIn(androidx.compose.ui.ExperimentalComposeUiApi::class)
// style: exception (Style composition: composes SenkoDialog and SenkoField; draws no control look of its own)
@Composable private fun RenameSheetDialog(name: String, onDismiss: () -> Unit, onRename: (String, (SheetsModel.NameRefusal?) -> Unit) -> Unit) {
    var field by rememberSaveable(stateSaver = TextFieldValue.Saver) { mutableStateOf(TextFieldValue(name, TextRange(0, name.length))) }
    var refusal by remember { mutableStateOf<SheetsModel.NameRefusal?>(null) }
    var busy by remember { mutableStateOf(false) }
    val focus = remember { FocusRequester() }
    LaunchedEffect(Unit) { runCatching { focus.requestFocus() } }
    fun submit() {
        if (busy) return
        busy = true
        onRename(field.text) { refused ->
            busy = false
            if (refused == null) onDismiss() else refusal = refused
        }
    }
    val error = refusal?.let { r ->
        if (r.failed) stringResource(R.string.sheets_rename_failed) else SheetNames.message(r.reason)?.let { stringResource(it) } ?: r.message
    }
    SenkoDialog(
        stringResource(R.string.sheets_rename_title), null,
        listOf(
            SenkoDialogAction(stringResource(R.string.sheets_cancel), Icons.Outlined.Close, onClick = onDismiss),
            SenkoDialogAction(stringResource(R.string.sheets_rename_save), Icons.Outlined.Check, SenkoActionKind.Primary, enabled = !busy,
                tag = "sheets.rename.save", onClick = ::submit),
        ),
        onDismiss = onDismiss,
        modifier = Modifier.semantics { testTagsAsResourceId = true }.testTag("sheets.rename"),
    ) {
        Column {
            SenkoField(stringResource(R.string.sheets_rename_field), field, { field = it; refusal = null },
                isError = error != null,
                keyboardOptions = KeyboardOptions(imeAction = ImeAction.Done),
                keyboardActions = KeyboardActions(onDone = { submit() }),
                modifier = Modifier.focusRequester(focus), testTag = "sheets.rename.field")
            error?.let { SheetsFieldError(it, "sheets.rename.error") }
        }
    }
}

@OptIn(ExperimentalFoundationApi::class)
@Composable
private fun SheetTab(info: SheetInfo, selected: Boolean, onClick: () -> Unit, onLongClick: (() -> Unit)?) {
    val colors = MaterialTheme.colorScheme
    val menuLabel = stringResource(R.string.sheets_tab_menu_label, info.name)
    val ember = Ember
    Row(
        Modifier.fillMaxHeight()
            .semantics { role = Role.Tab; this.selected = selected }
            .combinedClickable(onClick = onClick, onLongClick = onLongClick, onLongClickLabel = if (onLongClick != null) menuLabel else null)
            .drawBehind {
                if (selected) {
                    val h = 3.dp.toPx()
                    drawRect(ember, topLeft = Offset(0f, size.height - h), size = androidx.compose.ui.geometry.Size(size.width, h))
                }
            }
            .padding(horizontal = 16.dp)
            .testTag("sheets.tab.${info.name}"),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        info.tabColor?.let { color ->
            Box(Modifier.size(8.dp).background(Color(color.argb), CircleShape))
            Spacer(Modifier.width(8.dp))
        }
        Text(
            info.name,
            style = MaterialTheme.typography.labelLarge,
            fontWeight = if (selected) FontWeight.SemiBold else FontWeight.Normal,
            color = if (selected) colors.onSurface else colors.onSurfaceVariant,
            maxLines = 1,
        )
    }
}

/** Find (wide windows): every match in the workbook, stepped through with next and previous. */
@Composable
private fun FindBar(model: SheetsModel, onClose: () -> Unit) {
    val colors = MaterialTheme.colorScheme
    val scope = rememberCoroutineScope()
    var query by rememberSaveable { mutableStateOf("") }
    var hits by remember { mutableStateOf<List<Triple<Int, Int, Int>>>(emptyList()) }
    var at by remember { mutableIntStateOf(0) }
    var searched by remember { mutableStateOf(false) }
    val focus = remember { FocusRequester() }
    LaunchedEffect(Unit) { runCatching { focus.requestFocus() } }
    fun show(i: Int) {
        if (hits.isEmpty()) return
        at = (i + hits.size) % hits.size
        val (s, r, c) = hits[at]
        model.goTo(s, r, c)
    }
    fun search() {
        scope.launch {
            hits = model.find(query)
            searched = true
            at = 0
            show(0)
        }
    }
    val step = { by: Int -> if (searched) show(at + by) else search() }
    Surface(color = colors.surfaceContainer, modifier = Modifier.fillMaxWidth().testTag("sheets.findbar")) {
        SenkoFindBar(
            query, { query = it; searched = false }, stringResource(R.string.sheets_find_hint), "sheets.find.field",
            count = if (!searched) null else if (hits.isEmpty()) stringResource(R.string.sheets_find_none) else stringResource(R.string.sheets_find_count, at + 1, hits.size),
            canStep = query.isNotBlank(),
            previousLabel = stringResource(R.string.sheets_find_previous), nextLabel = stringResource(R.string.sheets_find_next),
            onPrevious = { step(-1) }, onNext = { step(1) },
            fieldModifier = Modifier.focusRequester(focus).onPreviewKeyEvent { event ->
                if (event.type == KeyEventType.KeyDown && (event.key == Key.Enter || event.key == Key.NumPadEnter)) {
                    if (searched) show(if (event.isShiftPressed) at - 1 else at + 1) else search()
                    true
                } else if (event.type == KeyEventType.KeyDown && event.key == Key.Escape) {
                    onClose(); true
                } else {
                    false
                }
            },
        ) {
            SenkoIconButton(Icons.Outlined.Close, stringResource(R.string.sheets_find_close), onClose, selected = null)
        }
    }
}

/** Shares [file] (the spreadsheet itself, or its PDF) through the chooser (read access through the FileProvider). */
private fun share(context: Context, file: File, mime: String = SheetFiles.mime(file)) {
    val uri = FileProvider.getUriForFile(context, "${context.packageName}.fileprovider", file)
    val send = Intent(Intent.ACTION_SEND).setType(mime).putExtra(Intent.EXTRA_STREAM, uri)
        .putExtra(Intent.EXTRA_TITLE, file.nameWithoutExtension).addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
    try {
        context.startActivity(Intent.createChooser(send, null))
    } catch (_: ActivityNotFoundException) {
    }
}

/** Window width (dp) from which the formula bar shows zoom and the top bar Find (the unfolded Fold is 841). */
const val WIDE_DP = 600

/**
 * A bottom sheet's drag handle (Material's own), which also says where the sheet starts on screen: the handle is the
 * sheet's top and slides with it, so the grid keeps the selection above the sheet (R3c review carry-over) without
 * knowing the handle's size (review M3).
 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
internal fun SheetHandle(onTop: (Float) -> Unit) {
    androidx.compose.material3.BottomSheetDefaults.DragHandle(Modifier.onGloballyPositioned { onTop(it.localToScreen(Offset.Zero).y) })
}

/** The PivotTable field panel's width beside the grid on wide windows (dp). */
private const val PIVOT_PANEL_DP = 320

/** How long a note shows (iOS's toast: 4 s). */
private const val TOAST_MS = 4_000L

/** How long "Senko edited this sheet" stays, with its Undo. */
private const val NOTE_MS = 10_000L

/**
 * Ask Senko's panel on the spreadsheet (phase 3): the shared chat panel on the spreadsheet's own chat, its ids under
 * `sheets.ask`. [verticalHinge] (window px) puts it beyond the hinge. Its close (or the app going to the background) tells
 * the panel model it went; with nothing to show (no chat store, safe mode) it counts as closed, so Back isn't swallowed.
 */
@Composable
private fun SheetsAskPanelView(askPanel: SheetsAskPanel, verticalHinge: IntRange?, openSettings: () -> Unit) {
    val app = LocalContext.current.applicationContext as? com.usesenko.app.SenkoApp
    val session = askPanel.session
    val host = askPanel.host
    val chats = app?.chatRepositoryOrNull
    val providers = app?.providerRepositoryOrNull
    if (session == null || host == null || app == null || chats == null || providers == null) {
        LaunchedEffect(Unit) { askPanel.closed() }
        return
    }
    val vm by session.vm.collectAsState()
    LaunchedEffect(vm) { vm?.let(askPanel::prepareChat) }
    EditorChatPanel(
        session = session, state = host.state, idPrefix = "sheets.ask", chatRepository = chats, providerRepository = providers,
        memoryRepository = runCatching { app.memoryRepository }.getOrNull(), skillRepository = app.skillRepositoryOrNull,
        mcpRepository = runCatching { app.mcpRepository }.getOrNull(),
        onClose = { askPanel.closed() }, verticalHinge = verticalHinge, onOpenSettings = openSettings,
        onMinimize = { askPanel.minimize() },
    )
}

/** How much of the window the editor gives up beside a vertical hinge while Ask Senko's panel is beyond it. */
internal object SheetsHingePadding {
    /** The pane beyond [hinge] (window px, inclusive) in reading order, and the hinge band itself. */
    fun px(hinge: IntRange, windowWidthPx: Int, rtl: Boolean): Int =
        (if (rtl) hinge.last + 1 else windowWidthPx - hinge.first).coerceAtLeast(0)
}
