package com.usesenko.app.office.editor

import androidx.compose.foundation.layout.isImeVisible
import androidx.compose.material.icons.outlined.ContentCopy
import androidx.compose.ui.focus.onFocusChanged
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.layout.LayoutCoordinates
import androidx.compose.ui.layout.onGloballyPositioned
import androidx.compose.ui.platform.LocalWindowInfo
import com.usesenko.app.office.docs.editor.DocsCanvasView
import com.usesenko.app.office.shell.OfficePrint
import com.usesenko.app.office.shell.OfficeShell
import com.usesenko.app.office.shell.OfficeTools
import com.usesenko.app.office.shell.rememberOfficeAskPlace
import com.usesenko.app.ui.components.SenkoPassingNoteHost
import com.usesenko.app.ui.components.rememberSenkoPassingNoteState
import com.usesenko.app.ui.shell.ShellAsk
import com.usesenko.app.ui.shell.ShellCommands
import com.usesenko.app.ui.shell.ShellIds
import com.usesenko.app.ui.shell.ShellTopForm
import com.usesenko.app.ui.shell.rememberShellMenuState
import com.usesenko.app.ui.theme.SenkoMotion
import kotlin.math.roundToInt
import android.Manifest
import androidx.compose.runtime.ReadOnlyComposable
import androidx.compose.material3.MaterialTheme
import android.app.Activity
import android.content.ActivityNotFoundException
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.PickVisualMediaRequest
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.material.icons.outlined.Folder
import androidx.compose.material.icons.outlined.PhotoLibrary
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.layout.offset
import androidx.compose.ui.layout.layout
import androidx.compose.ui.platform.LocalLayoutDirection
import androidx.compose.ui.unit.IntOffset
import androidx.compose.runtime.SideEffect
import androidx.compose.ui.ExperimentalComposeUiApi
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.semantics.testTagsAsResourceId
import com.usesenko.app.office.core.OfficeCommand
import com.usesenko.app.office.core.OfficeLayout
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.core.content.ContextCompat
import com.usesenko.app.ui.direction.numberedListGlyph
import java.util.UUID
import androidx.compose.material.icons.outlined.Close
import androidx.compose.material.icons.outlined.Delete
import androidx.compose.material.icons.outlined.Edit
import androidx.compose.material.icons.outlined.Share
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.withFrameNanos
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import androidx.lifecycle.lifecycleScope
import androidx.activity.compose.BackHandler
import com.usesenko.app.ui.editor.panel.EditorChatSheetMetrics
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.outlined.FormatListBulleted
import androidx.compose.material.icons.automirrored.outlined.Redo
import androidx.compose.material.icons.automirrored.outlined.Undo
import androidx.compose.material.icons.outlined.FormatBold
import androidx.compose.material.icons.outlined.FormatItalic
import androidx.compose.material.icons.outlined.FormatStrikethrough
import androidx.compose.material.icons.outlined.FormatUnderlined
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.unit.dp
import androidx.compose.ui.viewinterop.AndroidView
import androidx.core.content.FileProvider
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.LifecycleEventObserver
import androidx.lifecycle.compose.LocalLifecycleOwner
import com.usesenko.app.BuildConfig
import com.usesenko.app.ui.components.SenkoActionButton
import com.usesenko.app.ui.components.SenkoActionKind
import com.usesenko.app.ui.components.SenkoActionSize
import com.usesenko.app.ui.components.SenkoBanner
import com.usesenko.app.ui.components.SenkoBannerAction
import com.usesenko.app.ui.components.SenkoDialog
import com.usesenko.app.ui.components.SenkoDialogAction
import com.usesenko.app.ui.components.SenkoField
import com.usesenko.app.ui.components.SenkoKeyboardBar
import com.usesenko.app.ui.components.SenkoMark
import com.usesenko.app.ui.components.SenkoMenu
import com.usesenko.app.ui.components.SenkoSpinner
import com.usesenko.app.ui.theme.SenkoControl
import com.usesenko.app.ui.theme.SenkoIconSize
import com.usesenko.app.ui.theme.SenkoSpace
import com.usesenko.app.ui.theme.SenkoType
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material.icons.outlined.Check
import androidx.compose.material.icons.outlined.CloudDownload
import androidx.compose.material.icons.outlined.SwapHoriz
import androidx.compose.material.icons.automirrored.outlined.ShortText
import com.usesenko.app.R
import com.usesenko.app.office.OfficeEnvironment
import com.usesenko.app.office.core.DocumentSession
import com.usesenko.app.office.docs.editor.DocsListKind
import com.usesenko.app.office.docs.ask.DocsAskPanel
import com.usesenko.app.office.docs.ask.DocsEditorHost
import com.usesenko.app.ui.editor.panel.EditorChatPanel
import com.usesenko.app.ui.editor.panel.EditorChatSettings
import androidx.compose.runtime.collectAsState
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.withTimeoutOrNull
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import java.io.File
import com.usesenko.app.ui.components.SenkoMenuItem
import com.usesenko.app.ui.components.SenkoMenuTrailing
import com.usesenko.app.ui.components.SenkoMenuTone

private val Page: Color @Composable @ReadOnlyComposable get() = OfficeChrome.bar
private val Secondary: Color @Composable @ReadOnlyComposable get() = OfficeChrome.secondary

/**
 * The document's editor, in the Office app shell ([OfficeShell]): its top strip holds the agent's banner and find, its
 * canvas the WordCraft page, its bottom strip B / I / U / S and the lists while the page is typed in. What it puts in the
 * bar, the menu and the dock is in DocsShell.kt. The chrome follows the system's dark mode, and WordCraft draws the page
 * dark. iOS mirror: OfficeEditorView.swift.
 */
@Composable
fun OfficeEditorScreen(
    file: File,
    onFileChanged: (File) -> Unit,
    /**
     * Ask Senko's panel on the document: its host and chat (OfficeEditorActivity's, so they outlive the screen's scope);
     * null (the debug prototype screen): one of the screen's own.
     */
    askPanel: DocsAskPanel? = null,
    /** A chat-list row opened the document: the panel opens at half once it has loaded. */
    askOnOpen: Boolean = false,
    /** A WordCraft session already open (the debug prototype screen); null: the screen opens one itself. */
    wordcraft: com.usesenko.app.office.docs.editor.DocsCanvasSession? = null,
    onClose: () -> Unit,
) {
    val context = LocalContext.current
    val ask = askPanel ?: remember { DocsAskPanel(CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate)) }
    var model by remember(file) { mutableStateOf<OfficeEditorModel?>(null) }
    var failed by remember(file) { mutableStateOf(false) }
    LaunchedEffect(file) {
        withContext(Dispatchers.IO) {
            // Old share exports go now; a share in progress is newer than an hour.
            runCatching { OfficeExportCleanup.sweep(OfficeExport.root(context)) }
            // Camera captures left behind when the process died with the camera out.
            runCatching { OfficeExportCleanup.sweep(OfficeExport.cameraRoot(context), files = true) }
        }
        val opened = runCatching {
            OfficeEditorModel.open(file, OfficeEnvironment.store(context), HandlerAutosaveScheduler.forScreen(), OfficeExport.root(context))
        }.getOrNull()
        // A file WordCraft can't read or refuses shows the can't-open message (review I-1, M-6).
        val attached = when {
            opened == null -> false
            wordcraft != null -> { opened.attachWordCraft(wordcraft); true }
            else -> com.usesenko.app.office.docs.editor.DocsEditorSetup.attach(opened)
        }
        if (opened == null || !attached) {
            opened?.release()
            failed = true
        } else {
            model = opened
        }
    }
    Surface(Modifier.fillMaxSize(), color = Page) {
        val current = model
        when {
            failed -> SenkoDialog(
                stringResource(R.string.office_editor_cant_open_title), stringResource(R.string.office_editor_cant_open_message),
                listOf(
                    SenkoDialogAction(stringResource(R.string.office_ok), Icons.Outlined.Check, onClick = onClose),
                    SenkoDialogAction(stringResource(R.string.office_share), Icons.Outlined.Share, SenkoActionKind.Primary) { shareDocument(context, file); onClose() },
                ),
                onDismiss = onClose,
            )
            current == null -> Box(Modifier.fillMaxSize(), contentAlignment = Alignment.Center) { SenkoSpinner() }
            else -> Editor(current, onFileChanged, ask, askOnOpen, onClose)
        }
    }
}

/** The page's canvas, and what covers its foot: the tool panel's sheet, or Ask Senko's. */
private class EditorPage {
    var canvas: DocsCanvasView? = null
        set(value) { field = value; push() }
    /** The canvas's foot on screen and in the window, px. */
    private var foot = 0f to 0f
    /** Where the tool panel's sheet rests on screen, and Ask Senko's collapsed sheet in the window; 0: none. */
    private var panelTop = 0f
    private var askTop = 0f
    /** How much of the canvas's foot is covered, px: what is picked or edited stays clear of it. */
    var covered by mutableIntStateOf(0)
        private set

    fun place(coordinates: LayoutCoordinates) {
        val corner = Offset(0f, coordinates.size.height.toFloat())
        foot = coordinates.localToScreen(corner).y to coordinates.localToWindow(corner).y
        push()
    }

    fun panel(top: Float) { panelTop = top; push() }

    fun ask(top: Float) { askTop = top; push() }

    private fun push() {
        val panel = if (panelTop > 0) foot.first - panelTop else 0f
        val ask = if (askTop > 0) foot.second - askTop else 0f
        covered = maxOf(panel, ask, 0f).roundToInt()
        canvas?.setBarInsets(0f, covered.toFloat())
    }
}

@OptIn(ExperimentalComposeUiApi::class, ExperimentalLayoutApi::class)
@Composable
private fun Editor(model: OfficeEditorModel, onFileChanged: (File) -> Unit, askPanel: DocsAskPanel, askOnOpen: Boolean, onClose: () -> Unit) {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    val page = remember { EditorPage() }
    val menuState = rememberShellMenuState()
    var closeBlocked by rememberSaveable { mutableStateOf(false) }
    /** The open tool group ([DocsGroup]), kept through a fold, an unfold and a rotation. */
    var openGroup by rememberSaveable { mutableStateOf<String?>(null) }
    // The page view's ribbon tab (SPEC "Wide layout, ribbon, shortcuts and pointer" 5); it takes the open group when the window widens.
    var ribbonTab by rememberSaveable { mutableStateOf(RibbonTab.HOME) }
    var finding by rememberSaveable { mutableStateOf(false) }
    /** Counts the find requests: each one focuses the find field, even with the bar already open. */
    var findFocus by remember { mutableIntStateOf(0) }
    /** A field of the find bar has the keys. */
    var findFocused by remember { mutableStateOf(false) }
    var confirmingDelete by rememberSaveable { mutableStateOf(false) }
    var exporting by remember { mutableStateOf(false) }
    // The camera's file while it is out, saved, as a picker may outlive the process.
    var editingAlt by rememberSaveable { mutableStateOf(false) }
    // A selected picture's Replace menu (Photos, Files).
    var replaceMenu by remember { mutableStateOf(false) }
    LaunchedEffect(model.selectedPicture) { if (!model.selectedPicture) replaceMenu = false }
    var cameraPath by rememberSaveable { mutableStateOf<String?>(null) }
    // Ask Senko (phase 5): the shared chat panel on the document's own chat. The text selection goes along on its chip.
    val askShown = askPanel.isOpen
    val askChat by (askPanel.session?.vm ?: NO_CHAT).collectAsState()
    val askStreaming by (askChat?.isStreaming ?: NOT_STREAMING).collectAsState()
    // Minimized while Senko works: the Ask Senko buttons' ring.
    val askWorking = askPanel.isMinimized && askStreaming
    val askMessages = remember(context) { DocsEditorHost.Messages.from(context) }
    fun openAsk(withSelection: Boolean) {
        if (!model.askEnabled) return
        openGroup = null
        // As on iOS, the page gives up the keyboard as the panel opens, so nothing typed lands in it by mistake.
        page.canvas?.hideKeyboard()
        askPanel.open(model, withSelection) { m, id -> DocsEditorHost.forOpenDocument(m, askPanel.scope, id, askMessages) }
    }
    // The bar's and the ribbon's Ask Senko, and a shortcut, ask through the model.
    LaunchedEffect(model.askRequested) {
        if (model.askRequested) {
            model.askRequested = false
            openAsk(model.askWithSelection)
        }
    }
    // A chat-list row opened this document (EditorDocumentCatalog): the panel opens once the editor shows it.
    var askOnOpenPending by rememberSaveable { mutableStateOf(askOnOpen) }
    LaunchedEffect(askOnOpenPending) {
        if (askOnOpenPending) {
            askOnOpenPending = false
            openAsk(withSelection = false)
        }
    }
    fun place(uri: Uri?) {
        uri ?: return
        // Read and prepared off the main thread by the model; WordCraft puts it in place of the selection (a picture
        // being replaced is the selection).
        scope.launch { model.insertImage { context.contentResolver.openInputStream(uri)?.use { it.readBytes() } } }
    }
    val pickPhoto = rememberLauncherForActivityResult(ActivityResultContracts.PickVisualMedia()) { place(it) }
    val pickFile = rememberLauncherForActivityResult(ActivityResultContracts.OpenDocument()) { place(it) }
    val takePicture = rememberLauncherForActivityResult(ActivityResultContracts.TakePicture()) { taken ->
        val path = cameraPath ?: return@rememberLauncherForActivityResult
        cameraPath = null
        val file = File(path)
        if (!taken) {
            file.delete()
            return@rememberLauncherForActivityResult
        }
        scope.launch { model.insertImage(reencode = true) { try { file.readBytes() } finally { file.delete() } } }
    }
    fun openCamera() {
        val folder = OfficeExport.cameraRoot(context).apply { mkdirs() }
        val file = File(folder, "${UUID.randomUUID()}.jpg")
        cameraPath = file.path
        try {
            takePicture.launch(FileProvider.getUriForFile(context, "${context.packageName}.fileprovider", file))
        } catch (_: ActivityNotFoundException) {
            cameraPath = null
        }
    }
    val cameraDenied = stringResource(R.string.office_camera_denied)
    val cameraPermission = rememberLauncherForActivityResult(ActivityResultContracts.RequestPermission()) { granted ->
        if (granted) openCamera() else model.errorMessage = cameraDenied
    }
    fun openPicker(source: OfficeEditorModel.PictureSource) {
        try {
            when (source) {
                OfficeEditorModel.PictureSource.PHOTOS ->
                    pickPhoto.launch(PickVisualMediaRequest(ActivityResultContracts.PickVisualMedia.ImageOnly))
                OfficeEditorModel.PictureSource.FILES -> pickFile.launch(arrayOf("image/*"))
                OfficeEditorModel.PictureSource.CAMERA ->
                    // The app declares CAMERA (for its own scanners), so the camera app may only be asked once it is granted.
                    if (ContextCompat.checkSelfPermission(context, Manifest.permission.CAMERA) == PackageManager.PERMISSION_GRANTED) openCamera()
                    else cameraPermission.launch(Manifest.permission.CAMERA)
            }
        } catch (_: ActivityNotFoundException) {
        }
    }
    // What the Insert tools or a picture's actions asked for: the panel goes, then the picker or field opens.
    LaunchedEffect(model.pictureRequest) {
        val request = model.pictureRequest ?: return@LaunchedEffect
        model.pictureRequest = null
        openGroup = null
        when (request) {
            is OfficeEditorModel.PictureRequest.Insert -> openPicker(request.source)
            is OfficeEditorModel.PictureRequest.Replace -> openPicker(request.source)
            OfficeEditorModel.PictureRequest.AltText -> editingAlt = true
        }
    }
    val lifecycle = LocalLifecycleOwner.current.lifecycle
    DisposableEffect(lifecycle, model) {
        // Leaving the app saves now; coming back checks for changes made elsewhere.
        val observer = LifecycleEventObserver { _, event ->
            when (event) {
                Lifecycle.Event.ON_STOP -> {
                    // Saves now. While Ask Senko holds the document this waits: the app going to the background (below)
                    // stops the message first, and its squash and release save once.
                    model.close()
                    // An edit still running on WordCraft is saved once it lands, as on iOS (D2 review I-5).
                    model.wordcraft?.let { canvas ->
                        androidx.lifecycle.ProcessLifecycleOwner.get().lifecycleScope.launch {
                            canvas.idle()
                            model.close()
                        }
                    }
                }
                Lifecycle.Event.ON_RESUME -> model.checkForExternalChange()
                else -> Unit
            }
        }
        lifecycle.addObserver(observer)
        onDispose {
            lifecycle.removeObserver(observer)
            // The editor's final close (Done, Back, or its Activity finishing otherwise): WordCraft's session goes.
            if ((context as? Activity)?.isFinishing != false) model.release()
        }
    }
    // The app going to the background is Stop (spec §4.2): the panel's message stops, squashes into one step and lets go of
    // the document (bounded; past that the host is abandoned), then the document saves, after WordCraft's queued edits. The
    // editor stays open, and the reopened panel offers the message's Undo.
    DisposableEffect(model, askPanel) {
        val process = androidx.lifecycle.ProcessLifecycleOwner.get()
        val observer = LifecycleEventObserver { _, event ->
            if (event != Lifecycle.Event.ON_STOP || askPanel.host == null) return@LifecycleEventObserver
            askPanel.backgrounded()
            process.lifecycleScope.launch {
                withTimeoutOrNull(ASK_LET_GO_MS) { while (model.askHolding) delay(30) }
                model.wordcraft?.idle()
                model.close()
            }
        }
        process.lifecycle.addObserver(observer)
        onDispose { process.lifecycle.removeObserver(observer) }
    }
    // Open for the agent (SPEC F.1, F.6) from when the editor shows the document until it really
    // closes: Done, Close Without Saving, Delete, or the editor going away. Leaving the app,
    // sharing, a picker or a dialog over the editor keep it open (model.close() only saves now).
    DisposableEffect(model) {
        com.usesenko.app.office.OfficeOpenDocuments.register(model)
        onDispose {
            com.usesenko.app.office.OfficeOpenDocuments.unregister(model)
            // The editor's WordCraft session goes with it, once its queued edits are saved (D2 review I-5).
            model.closeWordCraftWhenIdle()
        }
    }
    // The Activity's shortcut fallback acts on this model while the screen shows it (focus in Compose).
    DisposableEffect(model) {
        val activity = context as? OfficeEditorActivity
        activity?.shortcutModel = model
        onDispose { if (activity?.shortcutModel === model) activity.shortcutModel = null }
    }
    // An agent edit closes find (SPEC F.2): the bar follows.
    LaunchedEffect(model.agentUpdate) { if (model.agentUpdate != null) finding = false }
    var closing by remember { mutableStateOf(false) }
    /**
     * Done (and Back, and "Open AI Settings" with [then]): a running Ask Senko message stops first and lets go of the
     * document (its squash; bounded, then the host is abandoned), WordCraft's queued edits finish, and the document saves
     * as Senko left it; then the editor closes. Never the couldn't-save prompt for a message still running.
     */
    fun done(then: (() -> Unit)? = null) {
        if (closing) return
        closing = true
        scope.launch {
            try {
                askPanel.stopForClose()
                model.wordcraft?.idle()
                when {
                    model.closeStoppingAsk() -> {
                        com.usesenko.app.office.OfficeOpenDocuments.unregister(model)
                        model.release()
                        onClose()
                        then?.invoke()
                    }
                    model.state != DocumentSession.SaveState.Conflict -> closeBlocked = true
                }
            } finally {
                closing = false
            }
        }
    }
    /** Opens a tool group ([group]) or closes the panel. The keyboard goes as it opens; the selection stays put. */
    fun openTools(group: String?) {
        if (group != null && openGroup == null) {
            page.canvas?.hideKeyboard()
            finding = false
        }
        openGroup = group
    }
    fun showFind() {
        openGroup = null
        finding = true
        // Again with the bar already open (Ctrl+F, Find): its field takes the focus back (final review 9).
        findFocus++
    }
    /** After find closed (Done, Back): the page takes the focus, so typing reaches the document (final review 11). */
    fun afterFind() {
        finding = false
        page.canvas?.requestFocus()
    }
    // Find from a command (the menu, a shortcut): OfficeCommand.FIND sets it.
    LaunchedEffect(model.findRequested) {
        if (model.findRequested) {
            model.findRequested = false
            showFind()
        }
    }
    // WordCraft makes the exports off the main thread. Two frames go by first, so "Preparing…" is drawn.
    fun export(make: suspend () -> File?, then: (File) -> Unit) {
        if (exporting) return
        exporting = true
        scope.launch {
            withFrameNanos {}
            withFrameNanos {}
            val file = make()
            exporting = false
            if (file != null) then(file)
        }
    }
    fun share(kind: DocsExport) = when (kind) {
        DocsExport.Word -> export(model::exportDocx) { shareFile(context, it, DOCX_MIME, model.title) }
        DocsExport.Pdf -> export(model::exportPDF) { shareFile(context, it, PDF_MIME, model.title) }
        DocsExport.Markdown -> export(model::exportMarkdown) { shareFile(context, it, MARKDOWN_MIME, model.title) }
    }
    fun printDocument() = export(model::exportPDF) { pdf ->
        runCatching { OfficePrint.print(context, pdf, model.title) }
            .onFailure { model.errorMessage = OfficeEditorModel.exportFailed(it.localizedMessage ?: it.javaClass.simpleName) }
    }
    // Back is Done: it must not skip the couldn't-save and conflict prompts.
    BackHandler { done() }
    // Registered later, so it wins while find is up.
    BackHandler(enabled = finding) { model.closeFind(); afterFind() }
    // Registered last: Back minimizes Ask Senko's panel first, as its Minimize: the chat stays attached, so a running
    // message goes on (Senko may keep holding the document) and the bar's Ask Senko shows it working and brings the
    // panel, and its Stop, back. When the page takes typing (Senko doesn't hold it), it gets the focus and the keyboard back,
    // as Draft's close did (R7). Done and the app going to the background never refocus; nor does the panel's Minimize.
    BackHandler(enabled = askShown) {
        val refocus = model.acceptsInput
        askPanel.minimize()
        if (refocus) scope.launch {
            // Two frames: the panel's field is gone, so its focus loss can't take the keyboard down after the page asked.
            withFrameNanos {}
            withFrameNanos {}
            if (model.acceptsInput) page.canvas?.focusAndShowKeyboard()
        }
    }
    // A rename moves the file; the Activity reopens the new path if it is re-created.
    LaunchedEffect(model.title) { onFileChanged(model.session.target) }

    // The window's size decides the layout (OfficeLayout). The tags are exposed as resource ids for the layout tests
    // (UiAutomation) and UI tooling.
    BoxWithConstraints(Modifier.fillMaxSize().semantics { testTagsAsResourceId = true }) {
        val width = maxWidth.value.toDouble()
        val height = maxHeight.value.toDouble()
        val chrome = OfficeLayout.chrome(OfficeLayout.Input(
            width = width, textWidthTwips = model.textWidth, formatOpen = openGroup != null,
            // SPEC "Wide layout, ribbon, shortcuts and pointer" 1 and 3: the page view on a wide window where the page fits.
            wideClass = OfficeLayout.isWideWindow(width, height), page = model.page, hardwareKeyboard = rememberHardwareKeyboard(),
        ))
        // The instrumented tests run the debug build; a release build never writes the probe.
        SideEffect { if (BuildConfig.DEBUG) OfficeChromeProbe.last = chrome }
        val pageView = chrome.mode == OfficeLayout.Mode.PAGE
        // SPEC "Wide layout…" 4 (plan ruling 5): the zoom follows 150 ms after the window last changed; back to 1 in the
        // phone layout.
        val zoom = chrome.page?.zoom
        // Opening the editor isn't a window change: the first zoom applies at once, so the page never shows zoom-1 text first.
        var firstZoom by remember(model) { mutableStateOf(true) }
        LaunchedEffect(model, zoom) {
            if (!firstZoom) delay(ZOOM_DELAY_MS)
            firstZoom = false
            model.setPageZoom((zoom ?: 1.0).toFloat())
        }
        val ask = rememberOfficeAskPlace(askShown)
        // Without the phone sheet nothing of Ask Senko's covers the page's foot.
        LaunchedEffect(ask.isSheet) { if (!ask.isSheet) page.ask(0f) }
        // The menu, a picker and a dialog are windows of their own: a keyboard over one of those isn't for the page.
        val typing = WindowInsets.isImeVisible && LocalWindowInfo.current.isWindowFocused
        val isEditingText = typing && !askShown
        val commands = ShellCommands(
            close = ::done, undo = { model.perform(OfficeCommand.UNDO) }, redo = { model.perform(OfficeCommand.REDO) },
            // While Ask Senko holds the document the editor's Undo waits (the panel's Undo is the message's).
            canUndo = model.canUndo && !model.askHolding, canRedo = model.canRedo && !model.askHolding,
            ask = { model.requestAsk(withSelection = true) }, canAsk = model.askEnabled, askWorking = askWorking, askOpen = askShown,
        )
        OfficeShell(
            form = if (pageView) ShellTopForm.Wide else ShellTopForm.Phone,
            document = docsDocument(model),
            commands = commands,
            menu = model.shellMenu(
                context, exporting, zoomBy = if (pageView) ({ page.canvas?.scale(it) }) else null,
                onShare = ::share, onPrint = ::printDocument, onCopy = { scope.launch { model.duplicate() } },
                onFind = { model.perform(OfficeCommand.FIND) }, onDelete = { confirmingDelete = true },
            ),
            menuState = menuState,
            tools = OfficeTools(docsToolGroups(model), openGroup, { group ->
                // Into the page view with the panel open: the ribbon takes its place, on the same tools.
                if (group == null && pageView) ribbonTab = ribbonTabOf(openGroup) ?: ribbonTab
                openTools(group)
            }, page::panel) { DocsPanel(model, it) },
            isEditingText = isEditingText,
            beside = ask.beside,
            overBar = ask.isSheet && typing && height < EditorChatSheetMetrics.SHORT_WINDOW_HEIGHT,
            ribbon = { OfficeRibbon(model, ribbonTab, { ribbonTab = it }) { ShellAsk(commands, ShellIds.office.ask, labelled = true) } },
            topStrip = if (!finding && !model.showsAgentBanner) null else {
                {
                    // Never while Ask Senko holds the document: its writes are the panel's, with its own Undo.
                    if (model.showsAgentBanner) model.agentUpdate?.let { AgentBanner(it, model) }
                    if (finding) Box(Modifier.onFocusChanged { findFocused = it.hasFocus }) {
                        OfficeFindBar(model, focusRequest = findFocus, onDone = ::afterFind)
                    }
                }
            },
            // The page is typed in; in the page view with a hardware keyboard the ribbon has these.
            bottomStrip = if (!isEditingText || (finding && findFocused) || !chrome.showsKeyboardBar) null else { { PageKeyboardBar(model) } },
            // "Open AI Settings": the editor closes first (every change saved), then Settings › Providers.
            over = {
                if (askShown) DocsAskPanelView(askPanel, ask.hinge, openSettings = { done { EditorChatSettings.open(context) } }) { top ->
                    if (ask.isSheet) page.ask(top)
                }
            },
        ) {
            val session = model.wordcraft
            val dark = LocalOfficeChromeDark.current
            // On a wide window the pages fit to the page column (ruling 6), centered on gray; zoomed in they use the full width.
            val column = with(LocalDensity.current) { chrome.pageColumnWidth.dp.toPx() }
            Box(Modifier.fillMaxSize().background(OfficeChrome.gutter).testTag("office.editor.page")) {
                if (session != null) AndroidView(
                    factory = {
                        DocsCanvasView(it, session).also { canvas ->
                            canvas.onShortcut = { event -> OfficeKeys.handle(event, model, inCell = false) }
                            canvas.officeEditor = model
                            page.canvas = canvas
                        }
                    },
                    update = {
                        it.session.setDark(dark)
                        it.setPageColumnWidth(column)
                    },
                    modifier = Modifier.fillMaxSize().onGloballyPositioned(page::place),
                )
            }
            if (model.selectedPicture) PictureActions(model, replaceMenu, { replaceMenu = it },
                Modifier.align(Alignment.BottomCenter).offset { IntOffset(0, -page.covered) })
            if (exporting) PreparingNote(Modifier.align(Alignment.TopCenter))
            val notes = rememberSenkoPassingNoteState()
            model.copied?.let { name ->
                val text = stringResource(R.string.office_saved_copy, name)
                LaunchedEffect(name) {
                    notes.show(text, Icons.Outlined.ContentCopy, SenkoMotion.TOAST_LONG.toLong())
                    model.copied = null
                }
            }
            // At the page's top while a panel covers its foot.
            SenkoPassingNoteHost(notes, Modifier.align(if (openGroup != null || askShown) Alignment.TopCenter else Alignment.BottomCenter)
                .padding(SenkoSpace.s16).testTag("office.editor.note"))
        }
    }

    if (model.state == DocumentSession.SaveState.Conflict) {
        SenkoDialog(
            stringResource(R.string.office_conflict_title), stringResource(R.string.office_conflict_message, model.title),
            listOf(
                SenkoDialogAction(stringResource(R.string.office_take_theirs), Icons.Outlined.CloudDownload, onClick = model::takeTheirs),
                SenkoDialogAction(stringResource(R.string.office_keep_mine), Icons.Outlined.Check, SenkoActionKind.Primary, onClick = model::keepMine),
            ),
            onDismiss = {},
        )
    }
    if (closeBlocked) {
        SenkoDialog(
            stringResource(R.string.office_couldnt_save_title), stringResource(R.string.office_couldnt_save_message),
            listOf(
                SenkoDialogAction(stringResource(R.string.office_close_without_saving), Icons.Outlined.Close) {
                    closeBlocked = false
                    com.usesenko.app.office.OfficeOpenDocuments.unregister(model)
                    askPanel.drop()
                    onClose()
                },
                SenkoDialogAction(stringResource(R.string.office_keep_editing), Icons.Outlined.Edit, SenkoActionKind.Primary) { closeBlocked = false },
            ),
            onDismiss = { closeBlocked = false },
        )
    }
    if (confirmingDelete) {
        SenkoDialog(
            stringResource(R.string.office_delete_title), stringResource(R.string.office_delete_message, model.title),
            listOf(
                SenkoDialogAction(stringResource(R.string.office_cancel), Icons.Outlined.Close) { confirmingDelete = false },
                SenkoDialogAction(stringResource(R.string.office_delete), Icons.Outlined.Delete, SenkoActionKind.Destructive,
                    tag = "office.delete.confirm") {
                    confirmingDelete = false
                    if (model.deleteDocument()) {
                        askPanel.drop()
                        onClose()
                    }
                },
            ),
            onDismiss = { confirmingDelete = false },
            modifier = Modifier.semantics { testTagsAsResourceId = true },
        )
    }
    // A tool's form (a chart's data, a form field's choices).
    model.formRequest?.let { form ->
        OfficeToolFormDialog(form, onDismiss = { model.formRequest = null }) { model.submit(form, it) }
    }
    model.errorMessage?.let { message ->
        SenkoDialog(
            stringResource(R.string.office_error_title), OfficeMessages.display(LocalContext.current, message),
            listOf(SenkoDialogAction(stringResource(R.string.office_ok), Icons.Outlined.Check, SenkoActionKind.Primary) { model.errorMessage = null }),
            onDismiss = { model.errorMessage = null },
        )
    }
    if (editingAlt) {
        AltTextDialog(model.altText(), onDismiss = { editingAlt = false }) { alt ->
            editingAlt = false
            model.setAltText(alt)
        }
    }
}

/** Alt Text, Replace (Photos or Files) and Delete for WordCraft's selected picture (spec §6 "Image editing"), over the page's bottom edge. */
@Composable
private fun PictureActions(model: OfficeEditorModel, replacing: Boolean, onReplacing: (Boolean) -> Unit, modifier: Modifier) {
    // Three equal actions: dense compact capsules on a `raised` capsule.
    Row(
        modifier.padding(bottom = 12.dp).background(MaterialTheme.colorScheme.surfaceContainerHigh, CircleShape).padding(horizontal = 4.dp)
            .testTag("office.picture.actions"),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(SenkoSpace.s4),
    ) {
        // Each action's name also sits on its clickable node (beside the tag), as the old text buttons had it.
        val alt = stringResource(R.string.office_picture_alt_text)
        val replace = stringResource(R.string.office_picture_replace)
        val delete = stringResource(R.string.office_picture_delete)
        SenkoActionButton(alt, Icons.AutoMirrored.Outlined.ShortText,
            { model.pictureRequest = OfficeEditorModel.PictureRequest.AltText }, kind = SenkoActionKind.Secondary, size = SenkoActionSize.Compact,
            dense = true, modifier = Modifier.hand().testTag("office.picture.alt").semantics { contentDescription = alt })
        Box {
            SenkoActionButton(replace, Icons.Outlined.SwapHoriz, { onReplacing(true) },
                kind = SenkoActionKind.Secondary, size = SenkoActionSize.Compact, dense = true,
                modifier = Modifier.hand().testTag("office.picture.replace").semantics { contentDescription = replace })
            SenkoMenu(replacing, { onReplacing(false) }, minWidth = MENU_MIN_WIDTH) {
                MenuItem(Icons.Outlined.PhotoLibrary, R.string.office_picture_photos, "office.picture.replace.photos") {
                    onReplacing(false)
                    model.pictureRequest = OfficeEditorModel.PictureRequest.Replace(OfficeEditorModel.PictureSource.PHOTOS)
                }
                MenuItem(Icons.Outlined.Folder, R.string.office_picture_files, "office.picture.replace.files") {
                    onReplacing(false)
                    model.pictureRequest = OfficeEditorModel.PictureRequest.Replace(OfficeEditorModel.PictureSource.FILES)
                }
            }
        }
        SenkoActionButton(delete, Icons.Outlined.Delete, { model.deleteImage() },
            kind = SenkoActionKind.Destructive, size = SenkoActionSize.Compact, dense = true,
            modifier = Modifier.hand().testTag("office.picture.delete").semantics { contentDescription = delete })
    }
}

// style: exception (Style composition: composes SenkoDialog, SenkoDialogAction and SenkoField; draws no control look of its own)
@Composable private fun AltTextDialog(alt: String, onDismiss: () -> Unit, onSave: (String) -> Unit) {
    var text by rememberSaveable { mutableStateOf(alt) }
    val focus = remember { FocusRequester() }
    LaunchedEffect(Unit) { focus.requestFocus() }
    SenkoDialog(
        stringResource(R.string.office_picture_alt_text), stringResource(R.string.office_picture_alt_message),
        listOf(
            SenkoDialogAction(stringResource(R.string.office_cancel), Icons.Outlined.Close, onClick = onDismiss),
            SenkoDialogAction(stringResource(R.string.office_save), Icons.Outlined.Check, SenkoActionKind.Primary, tag = "office.picture.alt.save") { onSave(text) },
        ),
        onDismiss = onDismiss,
    ) {
        SenkoField(stringResource(R.string.office_picture_alt_text), text, { text = it },
            placeholder = stringResource(R.string.office_picture_alt_placeholder), singleLine = false,
            modifier = Modifier.focusRequester(focus), testTag = "office.picture.alt.field")
    }
}

@Composable
private fun MenuItem(icon: ImageVector, label: Int, tag: String, enabled: Boolean = true, destructive: Boolean = false, submenu: Boolean = false, onClick: () -> Unit) =
    SenkoMenuItem(stringResource(label), onClick, Modifier.hand().testTag(tag), icon = icon, enabled = enabled, tone = if (destructive) SenkoMenuTone.Destructive else SenkoMenuTone.Default,
        trailing = if (submenu) SenkoMenuTrailing.Submenu else null)

/**
 * "Updated by Senko · Undo" after an agent edit (SPEC F.4): it hides after
 * [OfficeEditorModel.AGENT_BANNER_MS] or on the next local edit (the model clears it).
 */
// style: exception (Style composition: composes SenkoBanner, SenkoMark and SenkoBannerAction; draws no control look of its own)
@Composable private fun AgentBanner(update: Long, model: OfficeEditorModel) {
    LaunchedEffect(update) {
        delay(OfficeEditorModel.AGENT_BANNER_MS)
        model.agentUpdateExpired(update)
    }
    // The insets the banner had before 1.0: 16 at the sides and 8 under it, above the find bar or the rule.
    Box(Modifier.padding(start = SenkoSpace.s16, end = SenkoSpace.s16, bottom = SenkoSpace.s8)) {
        SenkoBanner(stringResource(R.string.office_agent_updated), { SenkoMark(SenkoIconSize.control) }, "office.editor.agentBanner") {
            SenkoBannerAction(stringResource(R.string.office_agent_undo), Icons.AutoMirrored.Outlined.Undo, true, "office.editor.agentUndo", model::undoAgentEdit)
        }
    }
}

/** B I U S and the lists, above the keyboard while the page is typed in. The bar above has Undo, Redo and Ask Senko. */
@Composable
private fun PageKeyboardBar(model: OfficeEditorModel) = SenkoKeyboardBar("office.editor.keyboardButtons") {
    val traits = model.traits
    val list = model.format.list
    for ((icon, label, tag, trait, command) in RUN_BUTTONS) FormatButton(icon, label, tag, trait in traits, filled = false) { model.perform(command) }
    FormatButton(Icons.AutoMirrored.Outlined.FormatListBulleted, R.string.office_bullets, "office.editor.bullets", list == DocsListKind.BULLET,
        filled = false, enabled = model.canPerform(OfficeCommand.BULLETS)) { model.perform(OfficeCommand.BULLETS) }
    FormatButton(numberedListGlyph(LocalLayoutDirection.current), R.string.office_numbering, "office.editor.numbering", list == DocsListKind.NUMBER,
        filled = false, enabled = model.canPerform(OfficeCommand.NUMBERING)) { model.perform(OfficeCommand.NUMBERING) }
}

private data class RunButton(val icon: ImageVector, val label: Int, val tag: String, val trait: OfficeEditorModel.Trait, val command: OfficeCommand)

private val RUN_BUTTONS = listOf(
    RunButton(Icons.Outlined.FormatBold, R.string.office_bold, "office.editor.bold", OfficeEditorModel.Trait.BOLD, OfficeCommand.BOLD),
    RunButton(Icons.Outlined.FormatItalic, R.string.office_italic, "office.editor.italic", OfficeEditorModel.Trait.ITALIC, OfficeCommand.ITALIC),
    RunButton(Icons.Outlined.FormatUnderlined, R.string.office_underline, "office.editor.underline", OfficeEditorModel.Trait.UNDERLINE, OfficeCommand.UNDERLINE),
    RunButton(Icons.Outlined.FormatStrikethrough, R.string.office_strike, "office.editor.strike", OfficeEditorModel.Trait.STRIKE, OfficeCommand.STRIKETHROUGH),
)

/** A file to share or print is being made. */
@Composable
private fun PreparingNote(modifier: Modifier) = Row(
    modifier.padding(top = SenkoSpace.s12).background(MaterialTheme.colorScheme.surfaceContainerHigh, CircleShape)
        .padding(horizontal = SenkoSpace.s14, vertical = SenkoSpace.s8).testTag("office.editor.exporting"),
    horizontalArrangement = Arrangement.spacedBy(SenkoSpace.s8), verticalAlignment = Alignment.CenterVertically,
) {
    SenkoSpinner(SenkoControl.Spinner.small)
    Text(stringResource(R.string.office_preparing), color = OfficeChrome.ink, style = SenkoType.footnote)
}

/** The ribbon tab with the tools of a dock group ([DocsGroup]). */
private fun ribbonTabOf(group: String?): RibbonTab? = when (group) {
    DocsGroup.FORMAT -> RibbonTab.HOME
    DocsGroup.INSERT -> RibbonTab.INSERT
    DocsGroup.STYLES -> RibbonTab.STYLES
    DocsGroup.REVIEW -> RibbonTab.REVIEW
    else -> null
}

/** Hands a document Senko can't edit to another app. */
private fun shareDocument(context: Context, file: File) = shareFile(context, file, DOCX_MIME, file.nameWithoutExtension)

/** Shares [file] (titled [title], e.g. a mail subject) through the chooser, with read access granted through the FileProvider. */
private fun shareFile(context: Context, file: File, mime: String, title: String) {
    val uri = FileProvider.getUriForFile(context, "${context.packageName}.fileprovider", file)
    val send = Intent(Intent.ACTION_SEND).setType(mime).putExtra(Intent.EXTRA_STREAM, uri)
        .putExtra(Intent.EXTRA_SUBJECT, title).putExtra(Intent.EXTRA_TITLE, title).addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
    try {
        context.startActivity(Intent.createChooser(send, null))
    } catch (_: ActivityNotFoundException) {
    }
}

private const val DOCX_MIME = "application/vnd.openxmlformats-officedocument.wordprocessingml.document"
private const val PDF_MIME = "application/pdf"
/** Markdown goes as plain text (the file keeps its .md name), which more apps accept. */
private const val MARKDOWN_MIME = "text/plain"
/** SPEC "Wide layout, ribbon, shortcuts and pointer" 4: a new zoom is applied this long after the window last changed. */
private const val ZOOM_DELAY_MS = 150L

private val NO_CHAT: kotlinx.coroutines.flow.StateFlow<com.usesenko.app.ui.chat.ChatViewModel?> = kotlinx.coroutines.flow.MutableStateFlow(null)
private val NOT_STREAMING: kotlinx.coroutines.flow.StateFlow<Boolean> = kotlinx.coroutines.flow.MutableStateFlow(false)


/** How long the app going to the background waits for Ask Senko to let go of the document before it saves. */
private const val ASK_LET_GO_MS = 10_000L

/**
 * Ask Senko's panel on the document (phase 5): the shared chat panel on the document's own chat, its ids under `docs.ask`.
 * [verticalHinge] (window px) puts it beyond the hinge; [onCollapsedTop] gets where the phone sheet's collapsed top rests
 * (window px). Its close (or the app going to the background) tells the panel model it went; with nothing to show (no chat
 * store, safe mode) it counts as closed, so Back isn't swallowed. iOS twin: OfficeEditorView's askPanel.
 */
@Composable
private fun DocsAskPanelView(askPanel: DocsAskPanel, verticalHinge: IntRange?, openSettings: () -> Unit, onCollapsedTop: (Float) -> Unit) {
    val app = LocalContext.current.applicationContext as? com.usesenko.app.SenkoApp
    val session = askPanel.session
    val host = askPanel.host
    val chats = app?.chatRepositoryOrNull
    val providers = app?.providerRepositoryOrNull
    if (session == null || host == null || app == null || chats == null || providers == null) {
        // The host is still being made (its id read off the main thread): nothing to show yet.
        if (host == null && askPanel.isOpen) return
        LaunchedEffect(Unit) { askPanel.closed() }
        return
    }
    val vm by session.vm.collectAsState()
    LaunchedEffect(vm) { vm?.let(askPanel::prepareChat) }
    EditorChatPanel(
        session = session, state = host.state, idPrefix = "docs.ask", chatRepository = chats, providerRepository = providers,
        memoryRepository = runCatching { app.memoryRepository }.getOrNull(), skillRepository = app.skillRepositoryOrNull,
        mcpRepository = runCatching { app.mcpRepository }.getOrNull(),
        onClose = { askPanel.closed() }, verticalHinge = verticalHinge, onOpenSettings = openSettings, onCollapsedTop = onCollapsedTop,
        onMinimize = { askPanel.minimize() },
    )
}

/**
 * Test seam, debug builds only: the chrome the editor screen last computed
 * (OfficeLayout.chrome), so the instrumented tests read the layout it chose
 * instead of guessing it. Release builds never write it.
 */
internal object OfficeChromeProbe {
    @Volatile var last: com.usesenko.app.office.core.OfficeLayout.Chrome? = null
}
