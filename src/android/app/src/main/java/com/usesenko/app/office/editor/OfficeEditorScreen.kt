package com.usesenko.app.office.editor

import com.usesenko.app.ui.components.SenkoCircleButton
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
import androidx.compose.material.icons.outlined.BorderBottom
import androidx.compose.material.icons.outlined.BorderLeft
import androidx.compose.material.icons.outlined.BorderRight
import androidx.compose.material.icons.outlined.BorderTop
import androidx.compose.material.icons.outlined.Folder
import androidx.compose.material.icons.outlined.PhotoLibrary
import androidx.compose.material.icons.outlined.TableChart
import androidx.compose.material.icons.outlined.TableRows
import androidx.compose.material.icons.outlined.ViewColumn
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.layout.imeAnimationTarget
import androidx.compose.foundation.layout.navigationBars
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.layout.offset
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.layout.layout
import androidx.compose.ui.layout.onSizeChanged
import androidx.compose.ui.platform.LocalLayoutDirection
import androidx.compose.ui.unit.IntOffset
import androidx.compose.material.icons.outlined.ArrowDropDown
import androidx.compose.runtime.SideEffect
import androidx.compose.ui.ExperimentalComposeUiApi
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.semantics.testTagsAsResourceId
import androidx.compose.ui.window.PopupProperties
import com.usesenko.app.office.core.OfficeCommand
import com.usesenko.app.office.core.OfficeLayout
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.role
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.stateDescription
import androidx.compose.runtime.derivedStateOf
import androidx.compose.runtime.rememberUpdatedState
import androidx.core.content.ContextCompat
import com.usesenko.app.ui.direction.numberedListGlyph
import java.util.UUID
import android.text.format.Formatter
import androidx.compose.foundation.layout.Spacer
import androidx.compose.material.icons.automirrored.outlined.Article
import androidx.compose.material.icons.automirrored.outlined.ArrowBack
import androidx.compose.material.icons.automirrored.outlined.KeyboardArrowRight
import androidx.compose.material.icons.outlined.Close
import androidx.compose.material.icons.outlined.Delete
import androidx.compose.material.icons.outlined.Description
import androidx.compose.material.icons.outlined.Edit
import androidx.compose.material.icons.outlined.Info
import androidx.compose.material.icons.outlined.Lock
import androidx.compose.material.icons.outlined.MoreHoriz
import androidx.compose.material.icons.outlined.PictureAsPdf
import androidx.compose.material.icons.outlined.Search
import androidx.compose.material.icons.outlined.Share
import androidx.compose.material.icons.outlined.TextFields
import androidx.compose.material.icons.outlined.Add
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.withFrameNanos
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import androidx.lifecycle.lifecycleScope
import java.text.DateFormat
import java.text.NumberFormat
import java.util.Date
import androidx.activity.compose.BackHandler
import com.usesenko.app.ui.editor.panel.EditorChatSheetMetrics
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.outlined.FormatListBulleted
import androidx.compose.material.icons.automirrored.outlined.Redo
import androidx.compose.material.icons.automirrored.outlined.Undo
import androidx.compose.material.icons.outlined.FormatBold
import androidx.compose.material.icons.outlined.FormatItalic
import androidx.compose.material.icons.outlined.FormatStrikethrough
import androidx.compose.material.icons.outlined.FormatUnderlined
import androidx.compose.material3.HorizontalDivider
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
import androidx.compose.ui.text.TextRange
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.input.TextFieldValue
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
import com.usesenko.app.ui.components.SenkoEditorHeader
import com.usesenko.app.ui.components.SenkoEditorTitle
import com.usesenko.app.ui.components.SenkoField
import com.usesenko.app.ui.components.SenkoIconButton
import com.usesenko.app.ui.components.SenkoKeyboardBar
import com.usesenko.app.ui.components.SenkoMark
import com.usesenko.app.ui.components.SenkoMenu
import com.usesenko.app.ui.components.SenkoMenuDivider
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
import com.usesenko.app.ui.direction.startsOnRight
import com.usesenko.app.ui.editor.panel.EditorChatPanel
import com.usesenko.app.ui.editor.panel.EditorChatPanelPlacement
import com.usesenko.app.ui.editor.panel.EditorChatSettings
import com.usesenko.app.ui.editor.panel.rememberVerticalHinge
import androidx.compose.foundation.layout.absolutePadding
import androidx.compose.runtime.collectAsState
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.platform.LocalView
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.withTimeoutOrNull
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import java.io.File
import com.usesenko.app.ui.components.SenkoMenuItem
import com.usesenko.app.ui.components.SenkoMenuTrailing
import com.usesenko.app.ui.components.SenkoMenuTone

private val Ink: Color @Composable @ReadOnlyComposable get() = OfficeChrome.ink
private val Page: Color @Composable @ReadOnlyComposable get() = OfficeChrome.bar
private val Ember: Color @Composable @ReadOnlyComposable get() = OfficeChrome.accent
private val Secondary: Color @Composable @ReadOnlyComposable get() = OfficeChrome.secondary
private val Danger: Color @Composable @ReadOnlyComposable get() = MaterialTheme.colorScheme.error
/** Around the page column on a wide window. */
private val Gutter: Color @Composable @ReadOnlyComposable get() = OfficeChrome.gutter

/**
 * The Android editor screen (design spec §6): Word's top bar (Done · undo ·
 * Aa · find · share · ⋯), the title row with the save state, the WordCraft
 * page, and B / I / U / S and Aa above the keyboard. The chrome follows the
 * system's dark mode, and WordCraft draws the page dark. iOS mirror: OfficeEditorView.swift.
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

/** Holds the page's canvas for the sheet (keyboard) and the focus, and how Format shows now. */
private class EditorRef {
    /** The WordCraft canvas (the Docs editor's page). */
    var canvas: com.usesenko.app.office.docs.editor.DocsCanvasView? = null
    /** OfficeLayout.Chrome.formatAsSidePanel as last laid out: Format opens beside the page and keeps the keyboard. */
    var sidePanel = false
}

private enum class ShareKind { WORD, PDF, MARKDOWN }

/**
 * The heights of the editor's bars over the page, in pixels (edge to edge): the canvas takes [top] and [bottom] as its
 * content insets. Snapshot state read only at layout and placement, so the keyboard's animation recomposes nothing.
 */
private class EditorBars {
    /** The top bar across the window (the status bar and, in the page view, the ribbon included). */
    var topBar by mutableIntStateOf(0)
    /** All the chrome above the page: the top bar, the title row, the agent banner, find. */
    var top by mutableIntStateOf(0)
    /** All the chrome below the page: the keyboard bar, the navigation bar and the keyboard. */
    var bottom by mutableIntStateOf(0)
    /** What Ask Senko's phone sheet covers at the window's bottom when collapsed (0 without it): Senko's edits scroll clear of it. */
    var askCover by mutableIntStateOf(0)

    fun setTop(height: Int, canvas: com.usesenko.app.office.docs.editor.DocsCanvasView?) {
        top = height
        canvas?.let(::push)
    }

    fun setBottom(height: Int, canvas: com.usesenko.app.office.docs.editor.DocsCanvasView?) {
        bottom = height
        canvas?.let(::push)
    }

    fun setAskCover(height: Int, canvas: com.usesenko.app.office.docs.editor.DocsCanvasView?) {
        if (askCover == height) return
        askCover = height
        canvas?.let(::push)
    }

    fun push(canvas: com.usesenko.app.office.docs.editor.DocsCanvasView) = canvas.setBarInsets(top.toFloat(), maxOf(bottom, askCover).toFloat())
}

/** The chrome's background over the page: its colour, translucent, so the page shows through as it scrolls under it. */
private val BarsOverPage: Color @Composable @ReadOnlyComposable get() = OfficeChrome.barOverPage

/**
 * A bar over the page takes every touch on it: the page under it gets none (Compose gives a touch to the topmost
 * sibling that takes pointer input, so the canvas never sees it).
 */
private fun Modifier.overPage(): Modifier = pointerInput(Unit) {
    awaitPointerEventScope { while (true) awaitPointerEvent() }
}

/** Room for the top bar drawn over this (its height, read at layout). */
private fun Modifier.topBarRoom(bars: EditorBars): Modifier = layout { measurable, constraints ->
    val room = bars.topBar
    val placeable = measurable.measure(constraints.copy(minHeight = 0, maxHeight = (constraints.maxHeight - room).coerceAtLeast(0)))
    val height = (placeable.height + room).coerceIn(constraints.minHeight, constraints.maxHeight)
    layout(placeable.width, height) { placeable.place(0, room) }
}

@OptIn(ExperimentalComposeUiApi::class, ExperimentalLayoutApi::class)
@Composable
private fun Editor(model: OfficeEditorModel, onFileChanged: (File) -> Unit, askPanel: DocsAskPanel, askOnOpen: Boolean, onClose: () -> Unit) {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    val editor = remember { EditorRef() }
    val bars = remember { EditorBars() }
    var renaming by rememberSaveable { mutableStateOf(false) }
    var closeBlocked by rememberSaveable { mutableStateOf(false) }
    var formatting by rememberSaveable { mutableStateOf(false) }
    // Held here, so the open tab survives the sheet becoming the side panel and back (a fold or unfold).
    var formatTab by rememberSaveable { mutableStateOf(0) }
    // The page view's ribbon tab (SPEC "Wide layout, ribbon, shortcuts and pointer" 5); it takes Format's tab when the window widens.
    var ribbonTab by rememberSaveable { mutableStateOf(RibbonTab.HOME) }
    var finding by rememberSaveable { mutableStateOf(false) }
    /** Counts the find requests: each one focuses the find field, even with the bar already open. */
    var findFocus by remember { mutableIntStateOf(0) }
    var sharingMenu by remember { mutableStateOf(false) }
    var moreMenu by remember { mutableStateOf(false) }
    // ⋯'s page: 0 its items, 1 Share's formats (a compact width; the content changes in place, as Slides').
    var morePage by remember { mutableStateOf(0) }
    var showingInfo by rememberSaveable { mutableStateOf(false) }
    var confirmingDelete by rememberSaveable { mutableStateOf(false) }
    var exporting by remember { mutableStateOf(false) }
    var sheetTop by remember { mutableStateOf(0f) }
    // The camera's file while it is out, saved, as a picker may outlive the process.
    var editingAlt by rememberSaveable { mutableStateOf(false) }
    // A selected picture's Replace menu (Photos, Files).
    var replaceMenu by remember { mutableStateOf(false) }
    LaunchedEffect(model.selectedPicture) { if (!model.selectedPicture) replaceMenu = false }
    var cameraPath by rememberSaveable { mutableStateOf<String?>(null) }
    // Ask Senko (phase 5): the shared chat panel on the document's own chat, in place of Draft with Senko. The top bar opens
    // it with no chip; the keyboard bar and the format sheet put the selection on it.
    val askShown = askPanel.isOpen
    // A message runs or Senko holds the document ([EditorAskPanel.busy], as state the bar can follow).
    val askChat by (askPanel.session?.vm ?: NO_CHAT).collectAsState()
    val askStreaming by (askChat?.isStreaming ?: NOT_STREAMING).collectAsState()
    val askBusy = model.askHolding || askStreaming
    // Minimized while Senko works: the Ask Senko buttons' ring.
    val askWorking = askPanel.isMinimized && askStreaming
    val askMessages = remember(context) { DocsEditorHost.Messages.from(context) }
    fun openAsk(withSelection: Boolean) {
        if (!model.askEnabled) return
        formatting = false
        // As on iOS, the page gives up the keyboard as the panel opens, so nothing typed lands in it by mistake.
        editor.canvas?.hideKeyboard()
        askPanel.open(model, withSelection) { m, id -> DocsEditorHost.forOpenDocument(m, askPanel.scope, id, askMessages) }
    }
    // The top bar's, the keyboard bar's and the format sheet's Ask Senko ask through the model.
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
    // What the Insert tab or a picture's actions asked for: the sheet goes, then the picker or field opens.
    LaunchedEffect(model.pictureRequest) {
        val request = model.pictureRequest ?: return@LaunchedEffect
        model.pictureRequest = null
        formatting = false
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
    // The keyboard goes away first, so the sheet never sits under it; the selection stays put.
    fun showFormat() {
        // Format and Ask Senko's panel never show together: while Senko holds the document (or a message runs) the panel
        // and its Stop stay, else the panel steps aside with its chat attached.
        if (askPanel.isOpen) {
            if (askPanel.busy) return
            askPanel.hide()
        }
        // The side panel covers nothing, so typing goes on beside it.
        if (!editor.sidePanel) editor.canvas?.hideKeyboard()
        finding = false
        // Each opening starts on Home; the tab is kept only while Format stays open (a fold or unfold).
        if (!formatting) formatTab = 0
        formatting = true
    }
    fun showFind() {
        formatting = false
        finding = true
        // Again with the bar already open (Ctrl+F, Find): its field takes the focus back (final review 9).
        findFocus++
    }
    /** After find closed (Done, Back): the page takes the focus, so typing reaches the document (final review 11). */
    fun afterFind() {
        finding = false
        editor.canvas?.requestFocus()
    }
    // Find from a command (the top bar, a shortcut): OfficeCommand.FIND sets it.
    LaunchedEffect(model.findRequested) {
        if (model.findRequested) {
            model.findRequested = false
            showFind()
        }
    }
    // WordCraft makes the exports off the main thread. Two frames go by first, so "Preparing…" is drawn.
    fun share(kind: ShareKind) {
        if (exporting) return
        exporting = true
        scope.launch {
            withFrameNanos {}
            withFrameNanos {}
            val file = when (kind) {
                ShareKind.WORD -> model.exportDocx()
                ShareKind.PDF -> model.exportPDF()
                ShareKind.MARKDOWN -> model.exportMarkdown()
            }
            exporting = false
            val mime = when (kind) {
                ShareKind.WORD -> DOCX_MIME
                ShareKind.PDF -> PDF_MIME
                ShareKind.MARKDOWN -> MARKDOWN_MIME
            }
            if (file != null) shareFile(context, file, mime, model.title)
        }
    }
    // Back is Done: it must not skip the couldn't-save and conflict prompts.
    BackHandler { done() }
    // Registered later, so it wins while find is up.
    BackHandler(enabled = finding) { model.closeFind(); afterFind() }
    // Registered last: Back minimizes Ask Senko's panel first, as its Minimize: the chat stays attached, so a running
    // message goes on (Senko may keep holding the document) and the top bar's Ask Senko shows it working and brings the
    // panel, and its Stop, back. When the page takes typing (Senko doesn't hold it), it gets the focus and the keyboard back,
    // as Draft's close did (R7). Done and the app going to the background never refocus; nor does the panel's Minimize.
    BackHandler(enabled = askShown) {
        val refocus = model.acceptsInput
        askPanel.minimize()
        if (refocus) scope.launch {
            // Two frames: the panel's field is gone, so its focus loss can't take the keyboard down after the page asked.
            withFrameNanos {}
            withFrameNanos {}
            if (model.acceptsInput) editor.canvas?.focusAndShowKeyboard()
        }
    }
    // A rename moves the file; the Activity reopens the new path if it is re-created.
    LaunchedEffect(model.title) { onFileChanged(model.session.target) }

    // The window's size and the keyboard decide the layout (OfficeLayout, plan rulings 7–9). The
    // tags are exposed as resource ids for the layout tests (UiAutomation) and UI tooling.
    BoxWithConstraints(Modifier.fillMaxSize().semantics { testTagsAsResourceId = true }) {
        val density = LocalDensity.current
        // The keyboard as it will be once its animation ends: the bars swap once, not at the frame where the room
        // crosses the threshold. Insets are snapshot state, read only inside derivedStateOf below, so a frame of
        // the keyboard's animation recomposes nothing here (imePadding lays the page out without composing).
        val keyboardInsets = WindowInsets.imeAnimationTarget
        val navigationInsets = WindowInsets.navigationBars
        val textWidth = model.textWidth
        val width by rememberUpdatedState(maxWidth.value.toDouble())
        val height by rememberUpdatedState(maxHeight.value.toDouble())
        val sectionWidth by rememberUpdatedState(textWidth)
        val pixels by rememberUpdatedState(density)
        val hardwareKeyboard by rememberUpdatedState(rememberHardwareKeyboard())
        // Recomposes the chrome only when the layout it gives changes.
        val chrome by remember(model) {
            derivedStateOf {
                // The system keyboard over the window, without the navigation bar under it; 0 while hidden.
                val keyboard = with(pixels) {
                    (keyboardInsets.getBottom(pixels) - navigationInsets.getBottom(pixels)).coerceAtLeast(0).toDp().value.toDouble()
                }
                OfficeLayout.chrome(OfficeLayout.Input(
                    width = width, height = height, keyboard = keyboard, textWidthTwips = sectionWidth,
                    editingCell = false, formatOpen = formatting, saveError = isError(model.state),
                    // SPEC "Wide layout, ribbon, shortcuts and pointer" 1 and 3: the page view on a wide window where the page fits.
                    wideClass = OfficeLayout.isWideWindow(width, height), page = model.page, hardwareKeyboard = hardwareKeyboard,
                ))
            }
        }
        // A short window (a landscape phone) with the keyboard up: under the top bar the panel's sheet has no room for its
        // composer above the keyboard, so it rises over the bar to the status bar while the keyboard shows (Task 7). Only the
        // phone sheet: a side or beyond-hinge panel keeps under the bar (and ribbon), which stay reachable (fix round 1).
        val askOverBar by remember(model) {
            derivedStateOf { keyboardInsets.getBottom(pixels) > 0 && height < EditorChatSheetMetrics.SHORT_WINDOW_HEIGHT }
        }
        SideEffect {
            // The instrumented tests run the debug build; a release build never writes the probe.
            if (BuildConfig.DEBUG) OfficeChromeProbe.last = chrome
            editor.sidePanel = chrome.formatAsSidePanel
        }
        val pageView = chrome.mode == OfficeLayout.Mode.PAGE
        // A very narrow window: Share goes inside ⋯, so the bar keeps its icons beside Done (R7). Phones otherwise have the
        // editors' shared shell's five: Undo, Redo, Ask Senko, Share, ⋯ (iOS twin: the phone bar).
        val compactBar = maxWidth < COMPACT_BAR_MAX_WIDTH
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
        // SPEC "Wide layout…" 6: into the page view with Format open, the sheet or panel closes and the ribbon shows its tab.
        LaunchedEffect(pageView) {
            if (pageView && formatting) {
                ribbonTab = listOf(RibbonTab.HOME, RibbonTab.INSERT, RibbonTab.STYLES, RibbonTab.REVIEW)[formatTab.coerceIn(0, 3)]
                formatting = false
            }
        }
        // Back's order: the handlers registered later win. This one is registered here, inside the layout, so after
        // done, find and Ask Senko's panel above: it closes the panel first. That is right only because the panel is
        // never open together with find (showFind closes Format) or Ask Senko's panel (openAsk closes it, showFormat hides
        // the panel); a change
        // that lets them show together must move this handler.
        // The side panel closes on Back, as the sheet does (the sheet handles its own Back).
        BackHandler(enabled = formatting && chrome.formatAsSidePanel && !pageView) { formatting = false }
        // Edge to edge, as Word and Pages on a phone: the page fills the editor from the window's top to its bottom, under
        // the status bar, the chrome, the keyboard bar, the navigation bar and the keyboard, and the bars draw over it on
        // the chrome colour, translucent. The canvas takes their heights as content insets ([EditorBars]), so at rest the
        // page sits between them as before; scrolled or zoomed in it passes under them. The bars take the touches on them.
        val columnPixels = with(density) { chrome.pageColumnWidth.dp.toPx() }
        // Where Ask Senko's panel sits (as Sheets): the phone's sheet over the page below the top bar; a side column on the
        // trailing edge of a tablet-sized window, with the page narrowed beside it; beyond a vertical hinge, the pane after
        // it in reading order, with the page in the reading-start pane. The top bar stays across the window.
        val configuration = LocalConfiguration.current
        val hinge = rememberVerticalHinge()
        val rtl = LocalLayoutDirection.current.startsOnRight
        val rootView = LocalView.current.rootView
        val placement = EditorChatPanelPlacement.resolve(
            configuration.screenWidthDp.toFloat(), configuration.screenHeightDp.toFloat(), hinge, rootView.width, rtl,
        )
        val askSheet = askShown && placement == EditorChatPanelPlacement.Sheet
        val beside = when {
            !askShown -> Modifier
            placement is EditorChatPanelPlacement.Side -> Modifier.padding(end = placement.widthDp.dp)
            placement is EditorChatPanelPlacement.BeyondHinge && hinge != null -> {
                // The hinge band too: on an occluding hinge the page's edge must not sit under it.
                val pane = with(density) { (if (rtl) hinge.last + 1 else rootView.width - hinge.first).coerceAtLeast(0).toDp() }
                if (rtl) Modifier.absolutePadding(left = pane) else Modifier.absolutePadding(right = pane)
            }
            else -> Modifier
        }
        // Without the phone sheet nothing covers the page's bottom.
        LaunchedEffect(askSheet) { if (!askSheet) bars.setAskCover(0, editor.canvas) }
        Box(Modifier.fillMaxSize().background(Gutter)) {
            Row(Modifier.fillMaxSize().then(beside)) {
                // The editor's column: the page under its chrome. On a wide window the pages fit to the page column (ruling
                // 6), centered on gray; zoomed in they use the full width. In the page view the column is the window.
                Box(Modifier.weight(1f).fillMaxHeight().testTag("office.editor.page")) {
                    // The WordCraft canvas.
                    val session = model.wordcraft
                    val dark = LocalOfficeChromeDark.current
                    if (session != null) AndroidView(
                        factory = {
                            com.usesenko.app.office.docs.editor.DocsCanvasView(it, session).also { canvas ->
                                canvas.onShortcut = { event -> OfficeKeys.handle(event, model, inCell = false) }
                                canvas.officeEditor = model
                                editor.canvas = canvas
                                bars.push(canvas)
                            }
                        },
                        update = {
                            it.session.setDark(dark)
                            it.setPageColumnWidth(columnPixels)
                        },
                        modifier = Modifier.fillMaxSize(),
                    )
                    if (model.selectedPicture) {
                        // Above the bottom chrome (read at placement: the keyboard's animation recomposes nothing).
                        PictureActions(model, replaceMenu, { replaceMenu = it },
                            Modifier.align(Alignment.BottomCenter).offset { IntOffset(0, -bars.bottom) })
                    }
                    if (exporting) {
                        Row(
                            Modifier.align(Alignment.TopCenter).offset { IntOffset(0, bars.top) }.padding(top = 12.dp)
                                .background(MaterialTheme.colorScheme.surfaceContainerHigh, CircleShape).padding(horizontal = 14.dp, vertical = 8.dp)
                                .testTag("office.editor.exporting"),
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.spacedBy(8.dp),
                        ) {
                            SenkoSpinner(SenkoControl.Spinner.small)
                            Text(stringResource(R.string.office_preparing), color = Ink, style = SenkoType.footnote)
                        }
                    }
                    // The chrome over the page's top: room for the top bar (drawn across the window, below), then the title
                    // row, the agent banner and find. Its height is the canvas's top inset.
                    Column(Modifier.fillMaxWidth().overPage().onSizeChanged { bars.setTop(it.height, editor.canvas) }) {
                        Spacer(Modifier.fillMaxWidth().topBarRoom(bars))
                        Column(Modifier.fillMaxWidth().background(BarsOverPage)) {
                            // The title row: tap to rename; the save state beside it. It goes while the keyboard leaves
                            // too little room (ruling 9), unless saving failed.
                            // At least 48 dp, so its touch target doesn't reach up into the top bar's buttons (Task 5 audit).
                            if (chrome.showsTitleRow) SenkoEditorTitle(model.title, stateText(model.state), isError(model.state),
                                stringResource(R.string.office_rename), "office.editor.title") { renaming = true }
                            // Never while Ask Senko holds the document: its writes are the panel's, with its own Undo.
                            if (model.showsAgentBanner) model.agentUpdate?.let { update -> AgentBanner(update, model) }
                            if (finding) {
                                OfficeFindBar(model, focusRequest = findFocus, onDone = ::afterFind)
                            }
                            HorizontalDivider(color = OfficeChrome.rule)
                        }
                    }
                    // The chrome over the page's bottom: the keyboard bar, above the navigation bar and the keyboard. Its
                    // height, those included, is the canvas's bottom inset (it follows the keyboard's animation). Under Ask
                    // Senko's phone sheet there is no keyboard bar, and the panel's own keyboard moves nothing on the page.
                    Column(
                        Modifier.align(Alignment.BottomCenter).fillMaxWidth().overPage().onSizeChanged { bars.setBottom(it.height, editor.canvas) }
                            // The tool bar is opaque, so the page never shows through its labels; the keyboard bar alone stays see-through.
                            .background(if (!pageView && !askSheet) OfficeChrome.bar else BarsOverPage)
                            .navigationBarsPadding().then(if (askSheet) Modifier else Modifier.imePadding()),
                    ) {
                        HorizontalDivider(color = OfficeChrome.rule)
                        // Phones: the ribbon's tabs at the bottom (the editors' shared shell), also while typing, so Format and
                        // Find stay one tap away. Under Ask Senko's phone sheet it goes, as the keyboard bar does.
                        if (!pageView && !askSheet) {
                            val formatEnabled = !askBusy
                            fun format(tab: Int) { showFormat(); formatTab = tab }
                            OfficeToolBar(listOf(
                                OfficeToolBarItem(Icons.Outlined.TextFields, stringResource(R.string.office_format), "office.editor.format",
                                    selected = formatting && formatTab == 0, enabled = formatEnabled) { format(0) },
                                OfficeToolBarItem(Icons.Outlined.Add, stringResource(R.string.office_format_insert), "office.tool.insert",
                                    selected = formatting && formatTab == 1, enabled = formatEnabled) { format(1) },
                                OfficeToolBarItem(Icons.AutoMirrored.Outlined.FormatListBulleted, stringResource(R.string.office_format_styles),
                                    "office.tool.styles", selected = formatting && formatTab == 2, enabled = formatEnabled) { format(2) },
                                OfficeToolBarItem(Icons.Outlined.MoreHoriz, stringResource(R.string.office_more), "office.tool.more",
                                    selected = formatting && formatTab == 3, enabled = formatEnabled) { format(3) },
                                OfficeToolBarItem(Icons.Outlined.Search, stringResource(R.string.office_find), "office.editor.find",
                                    selected = finding) { model.perform(OfficeCommand.FIND) },
                            ), background = Color.Transparent, divider = false, equalWidths = false)
                        }
                        // Ask Senko's phone sheet covers the bar: it goes while the sheet shows.
                        if (!askSheet && chrome.showsKeyboardBar) {
                            // In the page view with a hardware keyboard there is no bar: the table commands are on the ribbon's
                            // Table tab. Above the keyboard: B I U S, Bullets, Numbering, then the Senko mark (Ask Senko). Undo and
                            // Format (Aa) are in the top bar only. The format buttons scroll on a narrow phone; the logo stays.
                            SenkoKeyboardBar("office.editor.keyboardButtons", trailing = {
                                AskButton(model.askEnabled, "office.editor.draft", tint = Ink, working = askWorking) { model.requestAsk(withSelection = true) }
                            }) {
                                    val traits = model.traits
                                    FormatButton(Icons.Outlined.FormatBold, R.string.office_bold, "office.editor.bold", OfficeEditorModel.Trait.BOLD in traits, filled = false) {
                                        model.perform(OfficeCommand.BOLD)
                                    }
                                    FormatButton(Icons.Outlined.FormatItalic, R.string.office_italic, "office.editor.italic", OfficeEditorModel.Trait.ITALIC in traits, filled = false) {
                                        model.perform(OfficeCommand.ITALIC)
                                    }
                                    FormatButton(
                                        Icons.Outlined.FormatUnderlined, R.string.office_underline, "office.editor.underline",
                                        OfficeEditorModel.Trait.UNDERLINE in traits, filled = false,
                                    ) { model.perform(OfficeCommand.UNDERLINE) }
                                    FormatButton(
                                        Icons.Outlined.FormatStrikethrough, R.string.office_strike, "office.editor.strike",
                                        OfficeEditorModel.Trait.STRIKE in traits, filled = false,
                                    ) { model.perform(OfficeCommand.STRIKETHROUGH) }
                                    val list = model.format.list
                                    FormatButton(Icons.AutoMirrored.Outlined.FormatListBulleted, R.string.office_bullets, "office.editor.bullets",
                                        list == DocsListKind.BULLET, filled = false, enabled = model.canPerform(OfficeCommand.BULLETS)) {
                                        model.perform(OfficeCommand.BULLETS)
                                    }
                                    FormatButton(numberedListGlyph(LocalLayoutDirection.current), R.string.office_numbering, "office.editor.numbering",
                                        list == DocsListKind.NUMBER, filled = false, enabled = model.canPerform(OfficeCommand.NUMBERING)) { model.perform(OfficeCommand.NUMBERING) }
                            }
                        }
                    }
                }
                if (formatting && chrome.formatAsSidePanel && !pageView) {
                    // The format panel takes the full height beside everything under the top bar, above the navigation bar
                    // and the keyboard; it is opaque (nothing scrolls under it).
                    Box(Modifier.fillMaxHeight().background(Page).topBarRoom(bars).navigationBarsPadding().imePadding()) {
                        OfficeFormatPanel(model, onDismiss = { formatting = false }, tab = formatTab, onTab = { formatTab = it })
                    }
                }
            }
            // Word's top bar (spec §6) across the window, under the status bar: Done · undo · Aa · find · share · ⋯, and in
            // the page view the ribbon under it. Its height is read by the chrome under it ([EditorBars.topBar]).
            Column(Modifier.fillMaxWidth().overPage().onSizeChanged { bars.topBar = it.height }.background(BarsOverPage).statusBarsPadding()) {
                SenkoEditorHeader(leading = {
                    com.usesenko.app.ui.components.SenkoCloseButton(onClick = ::done,
                        modifier = Modifier.hand().testTag("office.editor.done"))
                }) {
                    // While Ask Senko holds the document the editor's Undo waits (the panel's Undo is the message's).
                    val undoable = model.canUndo && !model.askHolding
                    SenkoIconButton(Icons.AutoMirrored.Outlined.Undo, stringResource(R.string.office_undo), { model.perform(OfficeCommand.UNDO) },
                        selected = null, enabled = undoable, modifier = Modifier.hand().testTag("office.editor.undo"))
                    // The editors' shared shell: Done · Undo · Redo · Ask Senko · Share · More on a phone, with Format, Insert, Styles
                    // and Find in the bottom tool bar; in the page view Done · Undo · Redo · Ask Senko · Find · Share · More (the
                    // ribbon is Format). Ask Senko here opens the panel with no chip. On a very narrow window Share is inside More.
                    val redoable = model.canRedo && !model.askHolding
                    SenkoIconButton(Icons.AutoMirrored.Outlined.Redo, stringResource(R.string.office_redo), { model.perform(OfficeCommand.REDO) },
                        selected = null, enabled = redoable, modifier = Modifier.hand().testTag("office.editor.redo"))
                    AskButton(model.askEnabled, "office.editor.topDraft", tint = Ember, working = askWorking) { model.requestAsk(withSelection = false) }
                    if (pageView) {
                        SenkoIconButton(Icons.Outlined.Search, stringResource(R.string.office_find), { model.perform(OfficeCommand.FIND) },
                            selected = null, modifier = Modifier.hand().testTag("office.editor.find"))
                    }
                    @Composable
                    fun ShareFormats(close: () -> Unit) {
                        MenuItem(Icons.Outlined.Description, R.string.office_share_word, "office.editor.share.word") { close(); share(ShareKind.WORD) }
                        MenuItem(Icons.Outlined.PictureAsPdf, R.string.office_share_pdf, "office.editor.share.pdf") { close(); share(ShareKind.PDF) }
                        MenuItem(Icons.AutoMirrored.Outlined.Article, R.string.office_share_markdown, "office.editor.share.markdown") {
                            close()
                            share(ShareKind.MARKDOWN)
                        }
                    }
                    if (!compactBar) Box {
                        SenkoCircleButton(Icons.Outlined.Share, stringResource(R.string.office_share), { sharingMenu = true }, enabled = !exporting, modifier = Modifier.hand().testTag("office.editor.share"))
                        SenkoMenu(sharingMenu, { sharingMenu = false }, MenuTags, minWidth = MENU_MIN_WIDTH, alignEnd = true) { ShareFormats { sharingMenu = false } }
                    }
                    Box {
                        SenkoCircleButton(Icons.Outlined.MoreHoriz, stringResource(R.string.office_more), { morePage = 0; moreMenu = true }, modifier = Modifier.hand().testTag("office.editor.more"))
                        val closeMore = { moreMenu = false; morePage = 0 }
                        SenkoMenu(moreMenu, closeMore, MenuTags, minWidth = MENU_MIN_WIDTH, alignEnd = true) {
                            if (morePage == 1) {
                                MenuItem(Icons.AutoMirrored.Outlined.ArrowBack, R.string.office_share, "office.editor.share.up") { morePage = 0 }
                                SenkoMenuDivider()
                                ShareFormats(closeMore)
                            } else {
                                // A compact width: Share leads ⋯ and opens its formats in place (a nested popup anchors to the
                                // window's edge).
                                if (compactBar) MenuItem(Icons.Outlined.Share, R.string.office_share, "office.editor.share", enabled = !exporting,
                                    submenu = true) { morePage = 1 }
                                MenuItem(Icons.Outlined.Edit, R.string.office_rename, "office.editor.rename") { moreMenu = false; renaming = true }
                                MenuItem(Icons.Outlined.Info, R.string.office_document_info, "office.editor.info") { moreMenu = false; showingInfo = true }
                                SenkoMenuDivider()
                                MenuItem(Icons.Outlined.Delete, R.string.office_delete, "office.editor.delete", destructive = true) {
                                    moreMenu = false
                                    confirmingDelete = true
                                }
                            }
                        }
                    }
                }
                // On a wide window in the page view the ribbon is part of the top chrome, over the page too.
                if (pageView) OfficeRibbon(model, ribbonTab, { ribbonTab = it }, background = Color.Transparent)
            }
            if (askShown) {
                // Under the top bar. "Open AI Settings": the editor closes first (every change saved), then Settings › Providers.
                Box(Modifier.fillMaxSize().then(if (askOverBar && askSheet) Modifier else Modifier.topBarRoom(bars))) {
                    DocsAskPanelView(askPanel, hinge, openSettings = { done { EditorChatSettings.open(context) } }) { top ->
                        if (askSheet) bars.setAskCover((rootView.height - top.toInt()).coerceAtLeast(0), editor.canvas)
                    }
                }
            }
        }

        // Format is the sheet below the side panel's width; folding or unfolding moves it, still open.
        val sheet = formatting && !chrome.formatAsSidePanel && !pageView
        if (sheet) {
            OfficeFormatSheet(model, onTop = { sheetTop = it }, tab = formatTab, onTab = { formatTab = it }) { formatting = false }
        }
        // Whenever the sheet is up (also when it comes back after process death), the keyboard is away.
        LaunchedEffect(sheet) {
            if (sheet) editor.canvas?.hideKeyboard() else sheetTop = 0f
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
    if (showingInfo) DocumentInfoDialog(model.title, remember { model.documentInfo() }) { showingInfo = false }
    if (confirmingDelete) {
        SenkoDialog(
            stringResource(R.string.office_delete_title), stringResource(R.string.office_delete_message, model.title),
            listOf(
                SenkoDialogAction(stringResource(R.string.office_cancel), Icons.Outlined.Close) { confirmingDelete = false },
                SenkoDialogAction(stringResource(R.string.office_delete), Icons.Outlined.Delete, SenkoActionKind.Destructive,
                    tag = "office.editor.delete.confirm") {
                    confirmingDelete = false
                    if (model.deleteDocument()) {
                        askPanel.drop()
                        onClose()
                    }
                },
            ),
            onDismiss = { confirmingDelete = false },
        )
    }
    // A tool's form (a chart's data, a form field's choices): the format sheet steps aside for it.
    model.formRequest?.let { form ->
        LaunchedEffect(form) { if (!editor.sidePanel) formatting = false }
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
    if (renaming) {
        RenameTitle(model.title, onDismiss = { renaming = false }) { title ->
            renaming = false
            model.rename(title)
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

/** Words, characters, paragraphs, size and modified date (the ⋯ menu's Document Info). */
// style: exception (Style composition: composes SenkoDialog and SenkoDialogAction; draws no control look of its own)
@Composable private fun DocumentInfoDialog(title: String, info: OfficeEditorModel.DocumentInfo, onDismiss: () -> Unit) {
    val context = LocalContext.current
    val numbers = NumberFormat.getIntegerInstance()
    SenkoDialog(
        title, null,
        listOf(SenkoDialogAction(stringResource(R.string.office_done), Icons.Outlined.Check, SenkoActionKind.Primary, onClick = onDismiss)),
        onDismiss = onDismiss,
    ) {
        Column(Modifier.testTag("office.editor.info.dialog"), verticalArrangement = Arrangement.spacedBy(SenkoSpace.s10)) {
            InfoRow(R.string.office_info_words, numbers.format(info.words))
            InfoRow(R.string.office_info_characters, numbers.format(info.characters))
            InfoRow(R.string.office_info_paragraphs, numbers.format(info.paragraphs))
            info.bytes?.let { InfoRow(R.string.office_info_size, Formatter.formatShortFileSize(context, it)) }
            info.modifiedMs?.let {
                InfoRow(R.string.office_info_modified, DateFormat.getDateTimeInstance(DateFormat.MEDIUM, DateFormat.SHORT).format(Date(it)))
            }
        }
    }
}

@Composable
private fun InfoRow(label: Int, value: String) {
    Row(Modifier.fillMaxWidth()) {
        Text(stringResource(label), color = Ink, modifier = Modifier.weight(1f))
        Text(value, color = Secondary)
    }
}

@Composable
private fun RenameTitle(title: String, onDismiss: () -> Unit, onRename: (String) -> Unit) {
    var text by rememberSaveable(stateSaver = TextFieldValue.Saver) { mutableStateOf(TextFieldValue(title, TextRange(0, title.length))) }
    val focus = remember { FocusRequester() }
    LaunchedEffect(Unit) { focus.requestFocus() }
    SenkoDialog(
        stringResource(R.string.office_rename_title), null,
        listOf(
            SenkoDialogAction(stringResource(R.string.office_cancel), Icons.Outlined.Close, onClick = onDismiss),
            SenkoDialogAction(stringResource(R.string.office_rename), Icons.Outlined.Edit, SenkoActionKind.Primary, enabled = text.text.isNotBlank()) {
                onRename(text.text)
            },
        ),
        onDismiss = onDismiss,
    ) {
        SenkoField(stringResource(R.string.office_rename_title), text, { text = it },
            keyboardOptions = KeyboardOptions(imeAction = ImeAction.Done),
            keyboardActions = KeyboardActions(onDone = { if (text.text.isNotBlank()) onRename(text.text) }),
            modifier = Modifier.focusRequester(focus), testTag = "office.editor.rename.field")
    }
}

@Composable
private fun stateText(state: DocumentSession.SaveState): String = stringResource(when (state) {
    DocumentSession.SaveState.Saved -> R.string.office_state_saved
    DocumentSession.SaveState.Dirty -> R.string.office_state_editing
    DocumentSession.SaveState.Conflict -> R.string.office_state_conflict
    is DocumentSession.SaveState.Failed -> R.string.office_state_failed
})

private fun isError(state: DocumentSession.SaveState) =
    state == DocumentSession.SaveState.Conflict || state is DocumentSession.SaveState.Failed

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

/** A menu is a window of its own: its items' tags are resource ids too (as the screen's), for UI tests and audits. */
private val MenuTags = Modifier.semantics { testTagsAsResourceId = true }

/** Below this width Share folds into ⋯ (R7; iOS: a compact horizontal size class). */
private val COMPACT_BAR_MAX_WIDTH = 340.dp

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
