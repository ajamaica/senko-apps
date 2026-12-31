package com.usesenko.app.videos

import com.usesenko.app.ui.theme.senkoItemMotion
import com.usesenko.app.ui.components.SenkoNavigationBar
import com.usesenko.app.ui.theme.SenkoIconSize
import com.usesenko.app.ui.components.SenkoCircleButton
import com.usesenko.app.ui.components.SenkoIconButton
import com.usesenko.app.ui.direction.startsOnRight
import com.usesenko.app.ui.components.SenkoActionButton
import com.usesenko.app.ui.components.SenkoActionKind
import com.usesenko.app.ui.components.SenkoDialog
import com.usesenko.app.ui.components.SenkoDialogAction
import com.usesenko.app.ui.components.SenkoField
import com.usesenko.app.ui.components.SenkoEmptyState
import com.usesenko.app.ui.components.SenkoMenu
import com.usesenko.app.ui.components.SenkoMenuDivider
import com.usesenko.app.ui.components.SenkoSearchField
import com.usesenko.app.ui.components.SenkoSegmented
import com.usesenko.app.ui.components.SenkoStackedToolButton
import com.usesenko.app.ui.theme.SenkoRadius
import com.usesenko.app.ui.theme.SenkoSpace
import com.usesenko.app.ui.theme.SenkoType
import android.content.Intent
import android.graphics.BitmapFactory
import androidx.activity.compose.BackHandler
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.PickVisualMediaRequest
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.*
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.selection.toggleable
import androidx.compose.material.icons.automirrored.outlined.Backspace
import androidx.compose.material.icons.automirrored.outlined.Undo
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Stop
import androidx.compose.material.icons.outlined.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.clipToBounds
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.disabled
import androidx.compose.ui.semantics.isTraversalGroup
import androidx.compose.ui.semantics.liveRegion
import androidx.compose.ui.semantics.LiveRegionMode
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.stateDescription
import androidx.compose.ui.semantics.testTagsAsResourceId
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.role
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.Dp
import com.usesenko.app.decks.slidesStripVisibility
import androidx.compose.ui.layout.onGloballyPositioned
import androidx.compose.ui.layout.boundsInRoot
import androidx.compose.ui.layout.boundsInWindow
import androidx.compose.ui.layout.positionInRoot
import androidx.compose.ui.layout.positionInWindow
import androidx.compose.ui.layout.findRootCoordinates
import kotlin.math.roundToInt
import androidx.core.content.FileProvider
import androidx.lifecycle.viewmodel.compose.viewModel
import com.usesenko.app.R
import org.json.JSONObject
import com.usesenko.app.ui.direction.KeepLtr
import com.usesenko.app.ui.components.SenkoMenuItem
import com.usesenko.app.ui.components.SenkoMenuTone

/** Videos: the project list or, in its place, the open project. With [singleProject] (VideosActivity) only the project: closing it is [onClose]. */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun VideosScreen(onClose: () -> Unit, model: VideosModel = viewModel(), switcher: (@Composable () -> Unit)? = null,
                 folds: List<com.usesenko.app.images.ImagesFold> = emptyList(), singleProject: Boolean = false) {
    val context = LocalContext.current
    // A project asked for by itself has no list to go back to. One that didn't open leaves too, once its error is dismissed.
    LaunchedEffect(singleProject, model.open, model.openingID, model.error == null) {
        if (singleProject && !model.open && !model.openingID && model.error == null) onClose()
    }
    var creating by rememberSaveable { mutableStateOf(false) }
    var name by rememberSaveable { mutableStateOf("") }
    var preset by rememberSaveable { mutableStateOf("landscape") }
    var fps by rememberSaveable { mutableIntStateOf(30) }
    /** ⋯ › History's sheet (compact, landscape and tabletop; wide shows History in its inspector). */
    var history by rememberSaveable { mutableStateOf(false) }
    var projectMenu by remember { mutableStateOf(false) }
    /** The Media or Clip panel's sheet ("media", "clip"); wide shows them as inspector tabs. The open form and Editing tools
     *  live on the model (VideosModel.selectedCommand, toolsOpen), so a layout change moves them without closing them. */
    var panel by rememberSaveable { mutableStateOf<String?>(null) }
    var relinkItem by rememberSaveable { mutableStateOf<Long?>(null) }
    var forceReplacement by rememberSaveable { mutableStateOf(false) }
    var importingTimeline by rememberSaveable { mutableStateOf(false) }
    var deleting by remember { mutableStateOf<VideoProject?>(null) }
    var renaming by rememberSaveable { mutableStateOf(false) }
    var deletingOpen by rememberSaveable { mutableStateOf(false) }
    /** The exported file Save to Files is writing (its path), while the system's picker is open. */
    var saving by rememberSaveable { mutableStateOf<String?>(null) }
    val importer = rememberLauncherForActivityResult(ActivityResultContracts.OpenDocument()) { uri ->
        if (uri != null) model.importMedia(uri, relinkItem, forceReplacement, importingTimeline)
        relinkItem = null; importingTimeline = false
    }
    val projectImporter = rememberLauncherForActivityResult(ActivityResultContracts.OpenDocument()) { uri -> if (uri != null) model.importProject(uri) }
    val photoPicker = rememberLauncherForActivityResult(ActivityResultContracts.PickVisualMedia()) { uri -> if (uri != null) model.importMedia(uri) }
    // The type follows the chosen format (set when Share starts, before the export finishes).
    val saver = rememberLauncherForActivityResult(ActivityResultContracts.CreateDocument(model.sharingFormat.mime)) { uri ->
        saving?.let { model.saveShared(java.io.File(it), uri) }; saving = null
    }
    val choose: (String) -> Unit = { id -> model.openCommand(model.commands.objects().firstOrNull { it.optString("id") == id }) }
    // Closing a form ends its eyedropper, typing and preview shape (VideosModel's open form, VideoFormOwner).
    val closeCommand: () -> Unit = { model.endSampling(); model.closeCommand() }
    // A closed project leaves no form (or armed eyedropper) to come back with the next one (VideosModel.close).
    LaunchedEffect(model.open) { if (!model.open) model.endSampling() }
    // The clip menus wait while a form or Editing tools are open (the timeline's own gating is `editsLocked`).
    LaunchedEffect(model.formOpen) {
        model.timeline.formOpen = model.formOpen
        if (model.timeline.formOpen) model.timeline.menu = null
    }
    /** The open form: the Title or Transition panel (pseudo-commands), else the chosen command's. */
    val active = when {
        model.titlePanelOpen -> VideoTitleModel.panelCommand
        model.transitionPanelOpen -> VideoTimelineModel.panelCommand
        else -> model.selectedCommand
    }
    /** Where the editor and the open form sit (root coordinates): while sampling, taps outside the monitor and the form end it. */
    var editorOrigin by remember { mutableStateOf(androidx.compose.ui.geometry.Offset.Zero) }
    /** The editor in its window (pixels: its left, top and bottom, and the window's height): with the folds it places the
     *  crease, and with the soft keyboard's inset what the keyboard covers of it. */
    var editorInWindow by remember { mutableStateOf(EditorWindowFrame()) }
    var panelBounds by remember { mutableStateOf<androidx.compose.ui.geometry.Rect?>(null) }
    /** Where wide's Properties and landscape's side column hold the open form (root coordinates): the form's one host
     *  draws it there (VideoFormPanel). */
    var formSlot by remember { mutableStateOf<androidx.compose.ui.geometry.Rect?>(null) }
    var sideSlot by remember { mutableStateOf<androidx.compose.ui.geometry.Rect?>(null) }
    /** Tabletop: the panel and Editing tools sheets' greatest height (dp), the flat half at rest measured from the window's
     *  foot, so a sheet never covers the preview; null in the other arrangements. */
    var tabletopSheetMax by remember { mutableStateOf<Float?>(null) }
    /** The workspace's top (root pixels): tabletop's split, measured from the editor area's top, is shifted by what sits
     *  between them (a recording banner). */
    var workspaceTop by remember { mutableStateOf<Float?>(null) }
    /** The wide inspector (root coordinates): the guards let presses there through. */
    var inspectorBounds by remember { mutableStateOf<androidx.compose.ui.geometry.Rect?>(null) }
    /** The header's Done and its button capsule (the inline title, in wide and landscape bars, is not among them). */
    var headerBounds by remember { mutableStateOf(listOf<androidx.compose.ui.geometry.Rect>()) }
    // A form shows a mask or an effect's points on the preview: no scrim (the monitor takes the drags), and only the
    // monitor, the transport, the form and the header take presses.
    val shapeForm = active?.let { model.formShowsPreview(it.optString("id")) } == true
    val form: @Composable (JSONObject) -> Unit = { tool ->
        key(tool.optString("id"), model.commandAdvanced) {
            CommandForm(tool, model, model.commandAdvanced, open = { id -> model.endSampling(); choose(id) }, dismiss = closeCommand)
        }
    }
    val addFiles: () -> Unit = { importer.launch(arrayOf("video/*", "audio/*", "image/*")) }
    val addAudio: () -> Unit = { importer.launch(arrayOf("audio/*")) }
    val addPhotos: () -> Unit = { photoPicker.launch(PickVisualMediaRequest(ActivityResultContracts.PickVisualMedia.ImageAndVideo)) }
    // Record (the Media list's tile): the voice-over recording Editing tools › Speech starts, with its microphone check
    // (VideoAdvancedTools' SpeechPanel). Here at the screen, so a phone's Media sheet can close first and the request's
    // answer still lands.
    val microphone = rememberLauncherForActivityResult(ActivityResultContracts.RequestPermission()) { granted ->
        if (granted) model.startRecording() else model.error = context.getString(R.string.videos_speech_allow_mic_android)
    }
    val recordVoiceOver: () -> Unit = {
        if (androidx.core.content.ContextCompat.checkSelfPermission(context, android.Manifest.permission.RECORD_AUDIO) == android.content.pm.PackageManager.PERMISSION_GRANTED) model.startRecording()
        else microphone.launch(android.Manifest.permission.RECORD_AUDIO)
    }
    val importTimeline: () -> Unit = { importingTimeline = true; relinkItem = null; model.toolsOpen = false; importer.launch(arrayOf("*/*")) }
    val relinkMedia: (Long, Boolean) -> Unit = { item, force -> relinkItem = item; forceReplacement = force; importingTimeline = false; model.toolsOpen = false; addFiles() }
    /** Editing tools (the sheet, or Properties in wide); All editing commands is their page, a pick opens its raw form. */
    val editingTools: @Composable (Modifier) -> Unit = { modifier ->
        VideoAdvancedTools(model, done = { model.toolsOpen = false }, importTimeline = importTimeline, relink = relinkMedia, modifier = modifier) { list ->
            VideoAllCommands(model, list) { model.openCommand(it, advanced = true) }
        }
    }
    LaunchedEffect(Unit) { model.refresh() }
    // Ask Senko: the app going to the background is Stop (spec §4.2; R9): a running message squashes into one saved step and
    // lets go of the editor. The process's stop, not the activity's: the panel's own pickers stop the activity too (Photos'
    // and Slides' rule). The panel goes with the editor when this screen leaves for good (iOS VideosAskTeardown, Photos'
    // DisposableEffect); never across a configuration change, which keeps the model, its panel and its chat.
    val activity = remember(context) {
        generateSequence(context) { (it as? android.content.ContextWrapper)?.baseContext }.firstOrNull { it is android.app.Activity } as? android.app.Activity
    }
    DisposableEffect(model) {
        val observer = androidx.lifecycle.LifecycleEventObserver { _, event ->
            if (event == androidx.lifecycle.Lifecycle.Event.ON_STOP) model.enteredBackground()
        }
        val process = androidx.lifecycle.ProcessLifecycleOwner.get().lifecycle
        process.addObserver(observer)
        onDispose { process.removeObserver(observer) }
    }
    DisposableEffect(model, activity) { onDispose { if (activity?.isChangingConfigurations != true) model.dropAsk() } }
    // The panel's chip, context line (the project, the scope, the playhead) and Undo follow the editor (the host doesn't watch
    // VideosModel itself).
    LaunchedEffect(model.snapshot, model.frame, model.open, model.previewTool.target) { model.askPanel.projectChanged() }
    // A chat-list row opened this project with the panel (VideosActivity's ask extra): it opens at half, with no chip, once
    // the project has.
    LaunchedEffect(model.open, model.projectID, model.askWhenOpened) {
        val wanted = model.askWhenOpened ?: return@LaunchedEffect
        if (model.open && model.projectID == wanted) { model.askWhenOpened = null; model.openAsk(com.usesenko.app.videos.ask.VideosAskScope.Sequence) }
    }
    // Back leaves the project as Done does. While Ask Senko holds the editor it is never swallowed: close() stops the
    // message, waits for its squash, then closes.
    BackHandler(model.open || model.busy) { if ((!model.busy || model.askHolding) && model.recordingSince == null) model.close() }
    // Wide: Editing tools in the inspector take Back whether Properties shows them or another tab parks them (a page up,
    // then close), never the project. Their sheet handles Back elsewhere.
    BackHandler(model.open && model.toolsOpen && model.layoutMode == VideosLayoutMode.WIDE) {
        if (model.toolsPage.isNotEmpty()) model.toolsPage = "" else model.toolsOpen = false
    }
    // Ask Senko's panel first: Back minimizes it (a running message goes on, Ask Senko brings it back with its Stop); the
    // next Back leaves the project.
    BackHandler(model.open && model.askOpen) { model.minimizeAsk() }
    LaunchedEffect(model.sharing) {
        val file = model.sharing ?: return@LaunchedEffect
        try {
            if (model.sharingKind == VideoShareKind.SAVE) {
                saving = file.path
                saver.launch(VideosChrome.saveName(model.projectTitle, file.extension))
            } else {
                val uri = FileProvider.getUriForFile(context, "${context.packageName}.fileprovider", file)
                val mime = when (file.extension) { "zip" -> "application/zip"; "gif" -> "image/gif"; "wav" -> "audio/wav"; "mov" -> "video/quicktime"; else -> "video/mp4" }
                context.startActivity(Intent.createChooser(Intent(Intent.ACTION_SEND).setType(mime).putExtra(Intent.EXTRA_STREAM, uri)
                    .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION), context.getString(R.string.videos_share_video)))
            }
        } catch (e: android.content.ActivityNotFoundException) { model.error = context.getString(R.string.videos_share_no_app) }
        catch (e: Exception) { model.error = e.localizedMessage }
        finally { model.sharingHandled() }
    }
    Scaffold(modifier = Modifier.semantics { testTagsAsResourceId = true }.testTag("videos.screen"), bottomBar = {
        // The library shows the notices at the bottom; the editor shows them under its title row.
        if (!model.open) Column(Modifier.navigationBarsPadding()) { VideosBanners(model) }
    }) { padding ->
        if (!model.open && singleProject) Box(Modifier.padding(padding).fillMaxSize(), contentAlignment = Alignment.Center) {
            if (model.openingID) com.usesenko.app.ui.components.SenkoSpinner()
        } else if (!model.open) Column(Modifier.padding(padding).fillMaxSize()) {
            val idle = !model.busy && model.recordingSince == null
            // Compact library header; mode control stays directly below.
            SenkoNavigationBar(
                title = { Text(stringResource(R.string.videos_library_title)) },
                insetTop = false,
                navigationIcon = { com.usesenko.app.ui.components.SenkoCloseButton(onClose, Modifier.testTag("videos.close"), enabled = idle) },
            ) {
                Box {
                    com.usesenko.app.ui.components.SenkoCircleButton(Icons.Outlined.Add, stringResource(R.string.videos_new_or_import), { projectMenu = true }, Modifier.testTag("videos.add"), enabled = idle)
                    SenkoMenu(projectMenu, { projectMenu = false }, alignEnd = true) {
                        SenkoMenuItem(
                            stringResource(R.string.videos_new_video),
                            onClick = { projectMenu = false; creating = true },
                            modifier = Modifier.testTag("videos.add.new"),
                            icon = Icons.Outlined.Movie,
                        )
                        SenkoMenuDivider()
                        SenkoMenuItem(
                            stringResource(R.string.videos_import_project),
                            onClick = { projectMenu = false; projectImporter.launch(arrayOf("application/zip", "application/octet-stream")) },
                            modifier = Modifier.testTag("videos.add.import"),
                            icon = Icons.Outlined.FileOpen,
                        )
                    }
                }
            }
            switcher?.invoke()
            Box(Modifier.weight(1f).fillMaxWidth()) {
                if (model.projects.isEmpty()) {
                    SenkoEmptyState(stringResource(R.string.videos_library_empty), stringResource(R.string.videos_library_empty_detail), Icons.Outlined.Movie) {
                        SenkoActionButton(stringResource(R.string.videos_new_video), Icons.Outlined.Add, { creating = true }, enabled = idle, modifier = Modifier.testTag("videos.empty.new"))
                    }
                } else LazyColumn(Modifier.align(Alignment.TopCenter).widthIn(max = 720.dp).fillMaxSize().testTag("videos.list"), contentPadding = PaddingValues(vertical = 8.dp)) {
                    items(model.projects, key = { it.root.name }) { project ->
                        Box(Modifier.senkoItemMotion(this)) { VideoProjectRow(project, idle, onOpen = { model.open(project) }, onDelete = { deleting = project }) }
                    }
                }
            }
        } else VideoEditorKeys(model, listOf(model.layoutMode, model.formOpen, model.toolsOpen, history, panel, renaming, deletingOpen,
            model.error, model.sharing, model.askOpen), Modifier.padding(padding).fillMaxSize()) {
          // Ask Senko's panel (phase 4) takes the shared placement, as every editor: a phone's sheet over the workspace, below
          // the bar (the docked card in the monitor column is gone, plan decision "Videos landscape"); the side column on a
          // tablet-sized window, with the editor moved over; beyond a vertical hinge the pane the editor leaves, the editor
          // keeping the reading-start one. Tabletop uses the sheet (no horizontal-hinge input). The panel lies outside the
          // editor's form and sampling guards, so it always takes its own presses.
          val askShown = model.open && model.askOpen
          val verticalHinge = com.usesenko.app.ui.editor.panel.rememberVerticalHinge()
          val rtl = androidx.compose.ui.platform.LocalLayoutDirection.current.startsOnRight
          val configuration = androidx.compose.ui.platform.LocalConfiguration.current
          val askPlacement = com.usesenko.app.ui.editor.panel.EditorChatPanelPlacement.resolve(configuration.screenWidthDp.toFloat(),
              configuration.screenHeightDp.toFloat(), verticalHinge, androidx.compose.ui.platform.LocalView.current.rootView.width, rtl)
          val askSheet = askShown && askPlacement == com.usesenko.app.ui.editor.panel.EditorChatPanelPlacement.Sheet
          val outerDensity = LocalDensity.current
          /** The editor's whole area in the window (px): the panel's side room and the hinge's pane are measured from it. */
          var outer by remember { mutableStateOf<androidx.compose.ui.geometry.Rect?>(null) }
          val askEndPx = when {
              !askShown -> 0f
              askPlacement is com.usesenko.app.ui.editor.panel.EditorChatPanelPlacement.Side -> with(outerDensity) { askPlacement.widthDp.dp.toPx() }
              askPlacement is com.usesenko.app.ui.editor.panel.EditorChatPanelPlacement.BeyondHinge && verticalHinge != null -> outer?.let { box ->
                  if (rtl) (verticalHinge.last + 1 - box.left) else (box.right - verticalHinge.first)
              }?.coerceIn(0f, outer?.width ?: 0f) ?: 0f
              else -> 0f
          }
          /** Where the collapsed sheet rests (window px) and where the workspace ends: landscape's monitor leaves the sheet
           *  the difference, so the transport stays above it and in reach. */
          var askCollapsedTop by remember { mutableStateOf<Float?>(null) }
          var workspaceBottom by remember { mutableStateOf<Float?>(null) }
          val askReserve = if (!askSheet) 0f else {
              val top = askCollapsedTop; val bottom = workspaceBottom
              if (top == null || bottom == null) 0f else maxOf(0f, (bottom - top) / outerDensity.density)
          }
          Box(Modifier.fillMaxSize().onGloballyPositioned { val bounds = it.boundsInWindow(); if (bounds != outer) outer = bounds }) {
          BoxWithConstraints(Modifier.fillMaxSize().padding(end = with(outerDensity) { askEndPx.toDp() }).onGloballyPositioned { coordinates ->
                editorOrigin = coordinates.positionInRoot()
                val top = coordinates.positionInWindow()
                val frame = EditorWindowFrame(top.x.roundToInt(), top.y.roundToInt(), top.y.roundToInt() + coordinates.size.height,
                    coordinates.findRootCoordinates().size.height)
                if (frame != editorInWindow) editorInWindow = frame
            }
            // One traversal group: TalkBack orders the form (drawn over wide's Properties) by its place, after the tabs.
            .semantics { isTraversalGroup = true }.testTag("videos.editor")
            .samplingGuard(model, editorOrigin) { if (model.layoutMode == VideosLayoutMode.WIDE) inspectorBounds else panelBounds }
            // Wide shows every form beside the preview with no scrim: the guard keeps the timeline and the tools out of
            // reach while one is open (the inspector, the monitor, the transport, the ruler and the header take presses).
            .formGuard((shapeForm || (model.layoutMode == VideosLayoutMode.WIDE && active != null)) && model.samplingId == null, editorOrigin) {
                listOfNotNull(model.monitorBounds, model.transportBounds, if (model.layoutMode == VideosLayoutMode.WIDE) inspectorBounds else panelBounds, model.rulerBounds) + headerBounds
            }) {
            // The arrangement follows the editor area under the header (VideosLayout; layout-cases.json). Its height counts
            // the soft keyboard back in: the keyboard draws over the editor's foot (forms lift themselves), so what shows is
            // the area less what the keyboard covers of it, and the rule adds the keyboard's share back (the Photos rule):
            // typing never flips the arrangement. A half-open fold's crease across the area puts it in tabletop.
            val density = LocalDensity.current
            val fontScale = density.fontScale
            val barPx = with(density) { EDITOR_BAR_HEIGHT.roundToPx() }
            val imePx = WindowInsets.ime.getBottom(density)
            val navigationPx = WindowInsets.navigationBars.getBottom(density)
            val coveredPx = (editorInWindow.bottom - (editorInWindow.windowHeight - imePx)).coerceIn(0, maxOf(0, editorInWindow.bottom - editorInWindow.top - barPx))
            val areaDp = (maxHeight - EDITOR_BAR_HEIGHT).value
            val layoutDp = VideosLayout.layoutHeight(areaDp - coveredPx / density.density, imePx / density.density, navigationPx / density.density)
            val widthPx = with(density) { maxWidth.roundToPx() }
            val layoutPx = (layoutDp * density.density).roundToInt()
            val areaTop = editorInWindow.top + barPx
            val crease = VideosLayout.crease(folds, com.usesenko.app.images.ImagesLayout.Rect(editorInWindow.left, areaTop, editorInWindow.left + widthPx, areaTop + layoutPx),
                layoutPx, density.density, VideosLayout.tabletopAnyWindow)
            val mode = VideosLayout.mode(maxWidth.value, layoutDp, fontScale, crease, VideosLayout.wideMinWidth)
            // Tabletop's halves, from the area's top (VideosLayout.tabletopSplit): the keyboard squeezes the flat half to its
            // typing room. What sizes the form panel, the sheets and the scrolling choice is the resting split (keyboard 0),
            // so typing never resizes them nor switches the tree.
            val tabletopCrease = crease?.takeIf { mode == VideosLayoutMode.TABLETOP }
            val visibleDp = areaDp - coveredPx / density.density
            val split = tabletopCrease?.let { VideosLayout.tabletopSplit(it, visibleDp, (layoutDp - visibleDp).coerceAtLeast(0f)) }
            val restFlatTop = tabletopCrease?.let { VideosLayout.tabletopSplit(it, layoutDp, 0f).flatTop }
            val flatScrolls = tabletopCrease != null && VideosLayout.tabletopFlatScrolls(layoutDp, tabletopCrease, fontScale)
            // The bottom panel sits at the editor's foot, the area's foot: at most the area less flatTop. A field typed in
            // lifts it over the keyboard (imePadding): then at most what the keyboard leaves under the squeezed flatTop, its
            // content scrolling (only its height changes: same host, same tree, same mode).
            val lifts = !model.titles.typingInline
            val panelMax = restFlatTop?.let { rest ->
                val resting = VideosLayout.tabletopPanelMax(layoutDp, rest)
                (if (lifts && split != null) VideosLayout.tabletopTypingPanelMax(resting, areaDp, imePx / density.density, split.flatTop) else resting).dp
            }
            // The sheets sit at the window's foot: at most the window under flatTop.
            val sheetMax = restFlatTop?.let { maxOf(VideosLayout.TABLETOP_PANEL_MIN, (editorInWindow.windowHeight - areaTop) / density.density - it) }
            SideEffect { if (sheetMax != tabletopSheetMax) tabletopSheetMax = sheetMax }
            // The workspace's offset under the area's top (a recording banner pushes it down).
            val workspaceOffset = workspaceTop?.let { (it - editorOrigin.y - barPx) / density.density } ?: 0f
            // The model keeps the real mode (menus and shortcuts read it).
            LaunchedEffect(mode) {
                val entering = mode == VideosLayoutMode.WIDE && model.layoutMode != VideosLayoutMode.WIDE
                model.layoutMode = mode
                // Into wide, what was up moves inline: a History sheet becomes the History tab, a form or the tools
                // Properties, a Media or Clip panel its tab (and the sheet closes). Out of wide the tab is kept; forms and
                // tools go back to their sheet, History does not reopen.
                if (entering) {
                    model.inspectorTab = VideoInspectorRules.tabEnteringWide(model.inspectorTab, history, model.formOpen, panel)
                    history = false; panel = null
                }
            }
            val arranged = mode
            val wide = arranged == VideosLayoutMode.WIDE
            val widthDp = maxWidth.value.toInt()
            // Landscape windows give a tool form its own column: the workspace reflows beside it (its own arrangement for
            // the narrower width), so the monitor is never under the form. Wide shows it in the inspector.
            val side = active != null && arranged == VideosLayoutMode.LANDSCAPE
            Column(Modifier.fillMaxSize()) {
                // The bar holds the title where it has room; compact and a narrow tabletop window keep its row.
                val titleInline = VideosLayout.titleInline(arranged, widthDp.toFloat())
                VideosEditorBar(model, widthDp, inline = titleInline, onRename = { renaming = true }, onSettings = { choose("sequence.settings") },
                    onMixer = { choose("mixer.setStrip") }, onTools = { model.toolsOpen = true }, onDelete = { deletingOpen = true },
                    // Done closes the open form (and its mask or points) with the project.
                    formOpen = active != null, onDone = { model.close(); closeCommand() }, onHistory = { history = true },
                    onHeaderBounds = { headerBounds = it })
                if (!titleInline) Box(Modifier.padding(horizontal = 20.dp)) { VideosTitleLine(model, inline = false) { renaming = true } }
                // A voice-over recording pushes the workspace down (it lasts); the passing notices float over the monitor.
                VideosBanners(model, transient = false)
                Row(Modifier.weight(1f).fillMaxWidth()) {
                BoxWithConstraints(Modifier.weight(1f).fillMaxHeight().onGloballyPositioned {
                    val top = it.positionInRoot().y; if (top != workspaceTop) workspaceTop = top
                    val bottom = it.boundsInWindow().bottom; if (bottom != workspaceBottom) workspaceBottom = bottom
                }) {
                    val area = if (side) VideosLayout.mode(maxWidth.value, maxHeight.value, fontScale, null, VideosLayout.wideMinWidth) else arranged
                    val properties = VideoInspectorRules.properties(command = active != null, tools = model.toolsOpen, clip = model.selected != null)
                    VideosWorkspace(model, area, panel, active?.optString("id"), side, Modifier.fillMaxSize(),
                        split = split?.let { VideosTabletopSplit(it.upper - workspaceOffset, it.flatTop - workspaceOffset) }, flatScrolls = flatScrolls,
                        // Wide: a panel is an inspector tab (Media, or Properties for the clip); elsewhere its sheet.
                        openPanel = { if (area == VideosLayoutMode.WIDE) model.inspectorTab = VideoInspectorRules.tab(it) else panel = it },
                        choose = choose, openTools = { model.toolsOpen = true }, clipShown = properties == VideoInspectorRules.Properties.CLIP,
                        askCovers = askSheet, askReserve = askReserve) { width ->
                        VideoInspector(model, width, formOpen = model.formOpen,
                            modifier = Modifier.onGloballyPositioned { inspectorBounds = it.boundsInRoot() },
                            media = {
                                // The bottom inset lets the Create footer's last line scroll clear of the card's edge (tour item 8).
                                Column(Modifier.fillMaxSize().verticalScroll(rememberScrollState()).padding(start = 16.dp, end = 16.dp, top = 8.dp, bottom = 24.dp)) {
                                    MediaPanel(model, addFiles, addPhotos, addAudio, recordVoiceOver, { model.openCommand(it) }, { model.toolsOpen = true }, tags = "videos.mediaColumn", gated = model.formOpen)
                                }
                            }) {
                            InspectorProperties(model, properties, editingTools, choose) { slot -> if (slot != formSlot) formSlot = slot }
                        }
                    }
                    // Over the monitor's column only: the timeline and the rail stay uncovered.
                    val (noticeStart, noticeWidth) = VideosLayout.noticeFrame(area, maxWidth.value)
                    // The large-text column scrolls: its notices sit inline at its top instead (a push is fine there).
                    val scrolling = area == VideosLayoutMode.COMPACT && LocalDensity.current.fontScale >= VideosLayout.LARGE_FONT_SCALE ||
                        area == VideosLayoutMode.TABLETOP && flatScrolls
                    if (!scrolling) Box(Modifier.align(Alignment.TopStart).padding(start = noticeStart.dp).width(noticeWidth.dp).padding(start = 24.dp, end = 24.dp, top = VideosLayout.noticeTop(area).dp)) { VideosBanners(model, recording = false, floating = true) }
                    // The form's column dims the workspace beside it (a tap closes the form), except while the eyedropper picks.
                    if (side && model.samplingId == null && !shapeForm) VideoScrim(closeCommand)
                }
                // The side column's place: the form's host draws the form there (below).
                if (side) {
                    DisposableEffect(Unit) { onDispose { sideSlot = null } }
                    Spacer(Modifier.width(VIDEO_FORM_COLUMN).fillMaxHeight().onGloballyPositioned { coordinates ->
                        val bounds = coordinates.boundsInRoot()
                        if (bounds != sideSlot) sideSlot = bounds
                    })
                }
                }
            }
            // The open form's one host (VideoFormPanel): a phone's bottom panel over the editor, the monitor in sight (the
            // eyedropper picks from it); landscape's side column; wide's Properties in the inspector. One place in the
            // composition, so a layout change moves the form with its state; another inspector tab parks it, ending nothing.
            val tool = active
            if (tool != null) {
                val place = when { wide -> VideoFormPlace.INSPECTOR; side -> VideoFormPlace.SIDE; else -> VideoFormPlace.BOTTOM }
                val slot = when (place) { VideoFormPlace.INSPECTOR -> formSlot; VideoFormPlace.SIDE -> sideSlot; VideoFormPlace.BOTTOM -> null }
                    ?.translate(-editorOrigin.x, -editorOrigin.y)
                val shown = when (place) {
                    VideoFormPlace.INSPECTOR -> slot != null && model.inspectorTab == VideoInspectorTab.PROPERTIES
                    VideoFormPlace.SIDE -> slot != null
                    VideoFormPlace.BOTTOM -> true
                }
                // Typing on the preview keeps the panel where it is under the keyboard, so the title stays in sight.
                // Tabletop: the panel is at most the flat half (panelMax), so it never covers the preview.
                VideoFormPanel(place, slot, shown, sampling = model.samplingId != null, maxHeight = maxHeight, cap = panelMax, onDismiss = closeCommand,
                    onCancelSampling = { model.endSampling() }, onBounds = { panelBounds = it }, preview = shapeForm, liftsForKeyboard = lifts) {
                    CompositionLocalProvider(LocalVideoFormVisible provides shown, VideoSliderMoves provides model.editorView) { form(tool) }
                }
            }
        }
          // The phone's sheet hangs from the workspace's top (the bar, the title row and the banners stay above it); the side
          // column and the pane beyond the hinge take the whole editor area.
          if (askShown) {
              val sheetTop = if (askSheet) with(outerDensity) { ((workspaceTop ?: 0f) - editorOrigin.y).coerceAtLeast(0f).toDp() } else 0.dp
              VideosAskPanelView(model, if (askPlacement is com.usesenko.app.ui.editor.panel.EditorChatPanelPlacement.BeyondHinge) verticalHinge else null,
                  Modifier.fillMaxSize().padding(top = sheetTop), onCollapsedTop = { if (it != askCollapsedTop) askCollapsedTop = it })
          }
          }
        }
    }
    // Wide shows the panels, History and Editing tools in the inspector (VideoInspectorRules.isSheet): their sheets wait.
    val sheets = VideoInspectorRules.isSheet(VideoInspectorRules.Host.PANEL, model.layoutMode)
    // Tabletop: the sheets are no taller than the flat half (tabletopSheetMax), so they never cover the preview. The cap is
    // on their content (less the drag handle and the navigation bar the sheet adds around it): a cap on the sheet itself
    // would be the height its anchors are measured in, and would lift it.
    val navigationDp = WindowInsets.navigationBars.getBottom(LocalDensity.current) / LocalDensity.current.density
    val sheetCap = tabletopSheetMax?.takeIf { model.layoutMode == VideosLayoutMode.TABLETOP }
        ?.let { Modifier.heightIn(max = (it - VIDEO_SHEET_HANDLE - navigationDp).coerceAtLeast(VideosLayout.TABLETOP_PANEL_MIN / 2).dp) } ?: Modifier
    // The sheets' drag handle, tagged: its box is the sheet's top (the tabletop test measures it against the crease).
    val sheetHandle: @Composable () -> Unit = { BottomSheetDefaults.DragHandle(Modifier.testTag("videos.sheet.handle")) }
    if (panel != null && sheets) ModalBottomSheet(onDismissRequest = { panel = null }, containerColor = MaterialTheme.colorScheme.surface, dragHandle = sheetHandle) {
        val media = panel == "media"
        Column(sheetCap) {
            Box(Modifier.padding(horizontal = 12.dp)) {
                com.usesenko.app.ui.editor.EditorPanelHeader(if (media) Icons.Outlined.PhotoLibrary else Icons.Outlined.Tune,
                    stringResource(if (media) R.string.videos_tool_media else R.string.videos_tool_clip), "videos.panel.header", "videos.panel.close") { panel = null }
            }
            Column(Modifier.weight(1f, fill = false).fillMaxWidth().verticalScroll(rememberScrollState()).padding(horizontal = 16.dp).padding(bottom = 24.dp)) {
                // Record closes the sheet first, so the recording banner's Stop is in reach.
                if (media) MediaPanel(model, addFiles, addPhotos, addAudio, { panel = null; recordVoiceOver() }, { panel = null; model.openCommand(it) }, { panel = null; model.toolsOpen = true }, onTitle = { panel = null })
                else ClipPanel(model, { panel = null; model.openCommand(it) }, onTitle = { panel = null })
            }
        }
    }
    // Editing tools' sheet: their page is the model's, so a layout change shows the same page here or in the inspector.
    if (model.toolsOpen && VideoInspectorRules.isSheet(VideoInspectorRules.Host.TOOLS, model.layoutMode))
        ModalBottomSheet(onDismissRequest = { model.toolsOpen = false }, containerColor = MaterialTheme.colorScheme.surface, dragHandle = sheetHandle) { editingTools(sheetCap) }
    // Same shape as the editor's panels: the header (film, New video, close), the name, the format chips, the frame rate
    // menu, and the ember Create.
    if (creating) ModalBottomSheet(onDismissRequest = { creating = false }, sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true),
        containerColor = MaterialTheme.colorScheme.surface) {
        Box(Modifier.padding(horizontal = 12.dp)) {
            com.usesenko.app.ui.editor.EditorPanelHeader(Icons.Outlined.Movie, stringResource(R.string.videos_form_new_video_title), "videos.panel.header", "videos.panel.close") { creating = false }
        }
        Column(Modifier.fillMaxWidth().verticalScroll(rememberScrollState()).padding(horizontal = 16.dp).padding(bottom = 8.dp).imePadding(), verticalArrangement = Arrangement.spacedBy(12.dp)) {
            VideoFormSection { VideoTextRow(stringResource(R.string.videos_form_video_name), name, "videos.new.name") { name = it } }
            VideoFormSection(header = stringResource(R.string.videos_form_format), footer = when (preset) { "portrait" -> "9:16 · 1080 × 1920"; "square" -> "1:1 · 1080 × 1080"; else -> "16:9 · 1920 × 1080" }) {
                // Three exclusive formats: the Style segmented control (the ratio and size are the section's footnote).
                SenkoSegmented(listOf("landscape" to stringResource(R.string.videos_form_landscape), "portrait" to stringResource(R.string.videos_form_portrait),
                    "square" to stringResource(R.string.videos_form_square)), preset, { preset = it }, Modifier.padding(vertical = SenkoSpace.s6),
                    optionTag = { "videos.new.format.$it" },
                    optionIcon = { when (it) { "portrait" -> Icons.Outlined.CropPortrait; "square" -> Icons.Outlined.CropSquare; else -> Icons.Outlined.Crop169 } })
            }
            VideoFormSection {
                VideoMenuRow(stringResource(R.string.videos_form_frame_rate), listOf(24, 30, 60).map { it.toString() to stringResource(R.string.videos_form_fps_value, it) }, fps.toString(), "videos.new.fps") {
                    fps = it.toIntOrNull() ?: 30
                }
            }
        }
        Box(Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 8.dp).navigationBarsPadding()) {
            com.usesenko.app.ui.editor.EditorPrimaryAction(stringResource(R.string.videos_form_create), Icons.Outlined.Add, { creating = false; model.create(name, preset, fps) },
                Modifier.testTag("videos.new.create"), enabled = !model.busy && model.recordingSince == null)
        }
    }
    // History is this editor session's: closing the project closes its sheet.
    LaunchedEffect(model.open) { if (!model.open) history = false }
    if (history && model.open && VideoInspectorRules.isSheet(VideoInspectorRules.Host.HISTORY, model.layoutMode)) VideoHistorySheet(model, tabletopSheetMax?.takeIf { model.layoutMode == VideosLayoutMode.TABLETOP }?.dp) { history = false }
    model.error?.let { message ->
        SenkoDialog(stringResource(R.string.videos_error_title), message,
            listOf(SenkoDialogAction(stringResource(R.string.videos_ok), Icons.Outlined.Check, SenkoActionKind.Primary) { model.error = null }),
            onDismiss = { model.error = null })
    }
    // A name field (at most the header's title limit, counted by grapheme); Rename is off until the name is valid.
    if (renaming && model.open) {
        var name by rememberSaveable { mutableStateOf(model.projectTitle) }
        val valid = VideosChrome.validTitle(name)
        SenkoDialog(
            title = stringResource(R.string.videos_rename_title),
            text = null,
            actions = listOf(
                SenkoDialogAction(stringResource(R.string.editor_cancel), Icons.Outlined.Close, tag = "videos.rename.cancel", onClick = { renaming = false }),
                SenkoDialogAction(stringResource(R.string.editor_rename), Icons.Outlined.Check, SenkoActionKind.Primary,
                    enabled = valid != null && model.recordingSince == null, tag = "videos.rename.confirm") { valid?.let { renaming = false; model.rename(it) } },
            ),
            onDismiss = { renaming = false },
        ) {
            SenkoField(stringResource(R.string.videos_rename_field), name,
                { name = com.usesenko.app.ui.editor.EditorHeaderRules.cut(it, com.usesenko.app.ui.editor.EditorHeaderRules.TITLE_LIMIT) },
                testTag = "videos.rename.field")
        }
    }
    deleting?.let { project -> VideoDeleteDialog(project.name.ifBlank { stringResource(R.string.videos_untitled) }, "videos.delete.confirm", model.busy, { deleting = null }) { deleting = null; model.delete(project) } }
    // ⋯ › Delete Video…: deletes first, then returns to the library (the project stays open if the delete fails).
    if (deletingOpen && model.open) VideoDeleteDialog(model.projectTitle.ifBlank { stringResource(R.string.videos_untitled) }, "videos.delete.confirm", model.busy, { deletingOpen = false }) {
        deletingOpen = false; model.deleteOpenProject()
    }
}

/** A modal sheet's drag handle (Material's: 4 dp with 22 dp above and below), above its content. */
private const val VIDEO_SHEET_HANDLE = 48f

/** The editor header's height (a 48dp row with its padding): the layout rule reads the area under it. */
private val EDITOR_BAR_HEIGHT = 56.dp

/** Where the editor sits in its window (pixels) and the window's height. */
private data class EditorWindowFrame(val left: Int = 0, val top: Int = 0, val bottom: Int = 0, val windowHeight: Int = 0)

/** "Delete Video?": the project and its imported media go, with no undo. */
/** Delete Video?: Delete waits while the model works ([busy]); a delete then would close the dialog and do nothing (M7). */
@Composable
// style: exception (Style composition: composes SenkoDialog with its Cancel and destructive Delete actions; draws no control look of its own)
private fun VideoDeleteDialog(title: String, confirmTag: String, busy: Boolean, onDismiss: () -> Unit, onDelete: () -> Unit) {
    SenkoDialog(stringResource(R.string.videos_delete_title), stringResource(R.string.videos_delete_message, title),
        listOf(
            SenkoDialogAction(stringResource(R.string.editor_cancel), Icons.Outlined.Close, SenkoActionKind.Secondary, onClick = onDismiss),
            SenkoDialogAction(stringResource(R.string.videos_delete), Icons.Outlined.Delete, SenkoActionKind.Destructive, enabled = !busy, tag = confirmTag, onClick = onDelete),
        ),
        onDismiss = onDismiss)
}

/**
 * The editor's arrangement ([VideosLayout]). Wide: the tool column, monitor and transport beside the inspector ([inspector],
 * given its width), the timeline panel taking the rest of the height. Landscape: monitor column, timeline panel, rail.
 * Compact: monitor, transport, the timeline panel filling the height, the tool strip below (large text scrolls the whole
 * column). Tabletop ([split], from this workspace's top): the monitor fills the upright half to `upper`, the transport
 * starts at `flatTop` with the timeline panel, the context bar and the tool strip below it ([flatScrolls]: the transport and
 * timeline scroll there, their notices inline, the bar and the strip pinned). While a form or Editing tools are open the
 * tools, the rail and the context bar are disabled (TalkBack too) and timeline edits wait, in every arrangement.
 * Ask Senko's sheet over the workspace ([askCovers]): the context bar and the strip step aside under it, keeping their room
 * (the editor draws the sheet). Landscape's monitor also gives up [askReserve] dp, how far the collapsed sheet reaches over
 * the workspace's foot, so the transport stays above it and in reach.
 */
@Composable private fun VideosWorkspace(model: VideosModel, mode: VideosLayoutMode, panel: String?, command: String?, formBeside: Boolean, modifier: Modifier,
                                        split: VideosTabletopSplit?, flatScrolls: Boolean, openPanel: (String) -> Unit, choose: (String) -> Unit, openTools: () -> Unit, clipShown: Boolean,
                                        askCovers: Boolean = false, askReserve: Float = 0f, inspector: @Composable (Dp) -> Unit) {
    val idle = !model.busy && model.recordingSince == null
    val formOpen = model.formOpen
    val live = idle && !formOpen
    val clip = model.selected != null
    val largeText = LocalDensity.current.fontScale >= VideosLayout.LARGE_FONT_SCALE
    val wide = mode == VideosLayoutMode.WIDE
    // Wide: Clip shows the clip in Properties (selected while it does); there is no Media tool (the Media tab is it).
    val clipSelected = if (wide) clipShown && model.inspectorTab == VideoInspectorTab.PROPERTIES else panel == "clip"
    val ids = VideoInspectorRules.toolIds(mode)
    val tools = listOf(
        VideoToolItem(R.string.videos_tool_media, Icons.Outlined.PhotoLibrary, "media", live, panel == "media") { openPanel("media") },
        VideoToolItem(R.string.videos_tool_clip, Icons.Outlined.Tune, "clip", live && clip, clipSelected, needsClip = !clip) { openPanel("clip") },
        VideoToolItem(R.string.videos_tool_split, Icons.Outlined.ContentCut, "split", live && clip, needsClip = !clip) { model.runEdit("sequence.addEdit") },
        // A filter, never a sparkle (Senko's mark is for Senko's own features).
        VideoToolItem(R.string.videos_tool_effects, Icons.Outlined.Tonality, "effects", live && clip, command == "effects.apply", needsClip = !clip) { choose("effects.apply") },
        VideoToolItem(R.string.videos_tool_audio, Icons.Outlined.GraphicEq, "audio", live, command == "mixer.setStrip") { choose("mixer.setStrip") },
        VideoToolItem(R.string.videos_tool_tools, Icons.Outlined.Build, "tools", live, model.toolsOpen) { openTools() },
    ).filter { it.id in ids }
    /** The guarded areas read as disabled to TalkBack while a form is open (each tool is disabled too). */
    val gate = Modifier.semantics { if (formOpen) disabled() }
    /** Wide and landscape keep the timeline tall by moving the tools to a side rail, as Photos does. [leading]: wide's tool
     *  column on the left (the inspector takes the right), 60 dp of 52 dp tiles, inset and rounded all round; else
     *  landscape's 80 dp rail of 72 dp tiles, flush with the right edge. */
    @Composable fun Rail(leading: Boolean) {
        val shape = if (leading) RoundedCornerShape(SenkoRadius.md) else RoundedCornerShape(topStart = SenkoRadius.md, bottomStart = SenkoRadius.md)
        val width = if (leading) VideosLayout.WIDE_TOOL_COLUMN else VideosLayout.LANDSCAPE_TOOL_RAIL
        Surface(Modifier.width(width.dp), color = MaterialTheme.colorScheme.surfaceContainer, shape = shape) {
            Column(Modifier.fillMaxHeight().verticalScroll(rememberScrollState()).padding(horizontal = 4.dp, vertical = 8.dp).then(gate).testTag("videos.tools"),
                verticalArrangement = Arrangement.spacedBy(4.dp), horizontalAlignment = Alignment.CenterHorizontally) {
                tools.forEach { EditorTool(it, Modifier.width((width - 8f).dp), rail = true, tile = leading) }
            }
        }
    }
    /** The phone's bar shows: a clip is selected, and no bottom form covers it (a form beside it leaves it, waiting). */
    val compactBar = model.selected != null && (command == null || formBeside)
    /** Under Ask Senko's sheet the strip and the phone's context bar step aside but keep their room (Photos' rule). */
    val covered = Modifier.slidesStripVisibility(!askCovers)
    /** The context bar (VideoContextBar.kt): busy or recording disables it; a form beside it does too. */
    @Composable fun ContextBar(panel: Boolean = false) {
        if (model.selected == null) return
        if (panel) Column {
            VideoContextBar(model, locked = formOpen, modifier = Modifier.padding(top = 4.dp), open = choose)
            HorizontalDivider(color = MaterialTheme.colorScheme.outlineVariant)
        } else Surface(covered, color = MaterialTheme.colorScheme.surfaceContainer) {
            Column {
                HorizontalDivider(color = MaterialTheme.colorScheme.outlineVariant)
                VideoContextBar(model, locked = formOpen, open = choose)
            }
        }
    }
    // Same views, same slots (the Images pattern, iOS's one tree): one monitor, one viewer bar and one timeline panel move
    // between the arrangements below, so a fold, unfold, rotation or mode change keeps their identity (the timeline's zoom
    // and scroll live on the model besides). The latest callbacks are read through state, so the moved content never
    // calls a stale one.
    val panelBar = rememberUpdatedState<@Composable () -> Unit> { ContextBar(panel = true) }
    val addMedia = rememberUpdatedState { openPanel("media") }
    /** A timeline toolbar clip action (Split, Duplicate, Delete), for the selected clip: the context bar's path. */
    val clipAction = rememberUpdatedState { action: VideoContextAction -> model.selectedClipRef?.let { model.timeline.performContext(action, it, choose) }; Unit }
    // The viewer panel: the picture and its bar, joined (rounded at the panel's outer corners), or split around tabletop's
    // crease (each half rounded all round). The same shape types in every mode, so the slots keep their identity.
    val monitorContent = remember(model) { movableContentOf { monitorModifier: Modifier, monitorHeight: Dp, split: Boolean -> Monitor(model, monitorModifier, monitorHeight, videoPictureShape(split)) } }
    val transportContent = remember(model) { movableContentOf { split: Boolean -> VideoViewerBar(model, shape = videoViewerBarShape(split)) } }
    val timelineContent = remember(model) {
        movableContentOf { compact: Boolean, locked: Boolean, arrangement: VideosLayoutMode, panelModifier: Modifier ->
            // Wide and landscape: the toolbar has the clip actions (wide also the zoom slider), and no context bar shows (the
            // rest is in the Clip list: Properties, or the rail's Clip; VideoTimelineToolbarRules.LANDSCAPE_CLIP_ACTIONS).
            TimelinePanel(model, compact, locked, panelModifier, wide = arrangement == VideosLayoutMode.WIDE,
                clipActions = VideoTimelineToolbarRules.clipActions(arrangement),
                bar = if (VideoTimelineToolbarRules.contextBarInPanel(arrangement)) ({ panelBar.value() }) else null,
                chooseClipAction = { clipAction.value(it) }) { addMedia.value() }
        }
    }
    BoxWithConstraints(modifier) {
        val height = maxHeight
        val width = maxWidth
        Column(Modifier.fillMaxSize()) {
            when (mode) {
                VideosLayoutMode.WIDE -> {
                    // Tool column | monitor column beside the inspector | the timeline under both, with 12 around and
                    // between them (VideosLayout.wideMonitorColumn). The top row is at least half the height so a form has
                    // room in the inspector; the viewer panel centres in it (layout-cases.json, wideTopRow).
                    val column = VideosLayout.wideMonitorColumn(width.value).dp
                    val monitor = VideosLayout.wideMonitorHeight(column.value, height.value)
                    val row = VideosLayout.wideTopRowHeight(monitor, height.value)
                    Row(Modifier.weight(1f).padding(12.dp), horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                        Rail(leading = true)
                        Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(12.dp)) {
                            Row(Modifier.height(row.dp), horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                                // Never wider than its share: the inspector and the timeline stay on screen.
                                Column(Modifier.weight(1f).fillMaxHeight().clipToBounds(), verticalArrangement = Arrangement.Center) {
                                    monitorContent(Modifier.fillMaxWidth(), monitor.dp, false)
                                    transportContent(false)
                                }
                                inspector(VideosLayout.wideInspectorWidth(width.value).dp)
                            }
                            timelineContent(false, formOpen, VideosLayoutMode.WIDE, Modifier.weight(1f))
                        }
                    }
                }
                VideosLayoutMode.LANDSCAPE -> Row(Modifier.weight(1f).padding(start = 12.dp, top = 12.dp, bottom = 12.dp), horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                    Column(Modifier.width(width * 0.42f)) {
                        // Never taller than a 16:9 frame of the column, so wide screens do not letterbox; with Ask Senko's
                        // sheet open it also leaves the collapsed sheet the workspace's foot, so the viewer bar stays above it.
                        monitorContent(Modifier.fillMaxWidth(), VideosLayout.landscapeMonitorHeight(height.value, width.value * 0.42f, askReserve).dp, false)
                        transportContent(false)
                    }
                    timelineContent(true, formOpen, VideosLayoutMode.LANDSCAPE, Modifier.weight(1f).fillMaxHeight())
                    Rail(leading = false)
                }
                VideosLayoutMode.TABLETOP -> {
                    // The split around the crease (VideosLayout.tabletopSplit): the monitor sits 12 below the top and ends at
                    // `upper`; 16 on, the flat half starts at `flatTop`. A keyboard moves the line up (the flat half keeps its
                    // typing room); the column keeps its height, so the bar and the strip stay under the keyboard as compact's.
                    val halves = split ?: VideosTabletopSplit(height.value / 2 - VideosLayout.TABLETOP_CREASE_GAP, height.value / 2 + VideosLayout.TABLETOP_CREASE_GAP)
                    val monitor = (halves.upper - 12f).coerceAtLeast(0f).dp
                    val gap = (halves.flatTop - halves.upper).dp
                    // Large text or a short flat half: the picture keeps the upright half, the viewer bar (first on the flat
                    // half) and the bare timeline scroll (not the movable slots, as the compact large-text column; zoom and
                    // scroll live on the model).
                    if (flatScrolls) Column(Modifier.weight(1f).fillMaxWidth()) {
                        Monitor(model, Modifier.padding(start = 12.dp, end = 12.dp, top = 12.dp).fillMaxWidth(), monitor, videoPictureShape(split = true))
                        Column(Modifier.padding(top = gap).weight(1f).fillMaxWidth().testTag("videos.tabletop.flat").verticalScroll(rememberScrollState())
                            .padding(start = 12.dp, end = 12.dp, bottom = 12.dp),
                            verticalArrangement = Arrangement.spacedBy(12.dp)) {
                            VideosBanners(model, recording = false)
                            VideoViewerBar(model, stacked = VideoViewerBarRules.stacked(LocalDensity.current.fontScale, scrolls = true), shape = videoViewerBarShape(split = true))
                            Timeline(model, editsLocked = formOpen, addMedia = { openPanel("media") })
                        }
                    } else Column(Modifier.weight(1f).fillMaxWidth().padding(start = 12.dp, end = 12.dp, top = 12.dp, bottom = 8.dp)) {
                        monitorContent(Modifier.fillMaxWidth(), monitor, true)
                        Spacer(Modifier.height(gap))
                        transportContent(true)
                        Spacer(Modifier.height(12.dp))
                        timelineContent(true, formOpen, VideosLayoutMode.TABLETOP, Modifier.weight(1f))
                    }
                    if (compactBar) ContextBar()
                    ToolStrip(tools, gate, covered)
                }
                VideosLayoutMode.COMPACT -> {
                    // Not the movable slots: this column scrolls as a whole (the bare timeline, no panel), as iOS's own branch;
                    // the timeline's zoom and scroll survive the switch through the model.
                    if (largeText) Column(Modifier.weight(1f).verticalScroll(rememberScrollState()).padding(12.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                        VideosBanners(model, recording = false)
                        // One panel: the picture and its bar (stacked at large text: this column scrolls, so it may grow).
                        Column {
                            Monitor(model, Modifier.fillMaxWidth(), (height * 0.3f).coerceIn(80.dp, 200.dp), videoPictureShape(split = false))
                            VideoViewerBar(model, stacked = VideoViewerBarRules.stacked(LocalDensity.current.fontScale, scrolls = true))
                        }
                        Timeline(model, editsLocked = formOpen, addMedia = { openPanel("media") })
                    } else BoxWithConstraints(Modifier.weight(1f).fillMaxWidth()) {
                        // The preview grows with the width, but leaves the timeline room for its header, ruler and two tracks.
                        val fontScale = LocalDensity.current.fontScale
                        // The context bar's 48 dp count whether or not it shows, so selecting a clip never moves the
                        // monitor or the timeline's top (only the panel's foot).
                        val bar = if (compactBar) 0f else 48f
                        val monitor = VideosLayout.compactMonitorHeight(maxWidth.value, maxHeight.value - 16f - bar, fontScale).dp
                        Column(Modifier.fillMaxSize().padding(horizontal = 12.dp).padding(top = 8.dp, bottom = 8.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
                            // The viewer panel: the picture and its bar, joined.
                            Column {
                                monitorContent(Modifier.fillMaxWidth(), monitor, false)
                                transportContent(false)
                            }
                            timelineContent(true, formOpen, VideosLayoutMode.COMPACT, Modifier.weight(1f))
                        }
                    }
                    // The selected clip's actions above the strip; a phone's bottom form covers them (hidden meanwhile),
                    // a form beside a compact column (the Fold) leaves them in sight, waiting.
                    if (compactBar) ContextBar()
                    ToolStrip(tools, gate, covered)
                }
            }
        }
    }
}

/**
 * The inspector's Properties in wide (VideoInspectorRules.properties): the open form's slot ([onSlot], root coordinates: the
 * editor draws the form there, the same piece the bottom panel and the side column show), Editing tools in place
 * ([editingTools]; Back goes up a page, then closes them), the selected clip's list (`videos.inspector.clip`), else the
 * project's summary (`videos.inspector.project`; its Project settings opens through [choose]).
 */
@Composable private fun InspectorProperties(model: VideosModel, properties: VideoInspectorRules.Properties, editingTools: @Composable (Modifier) -> Unit,
                                            choose: (String) -> Unit, onSlot: (androidx.compose.ui.geometry.Rect?) -> Unit) {
    when (properties) {
        VideoInspectorRules.Properties.COMMAND -> {
            // A slot that goes (another tab, a resize, leaving wide) is forgotten, never drawn into stale for a frame.
            DisposableEffect(Unit) { onDispose { onSlot(null) } }
            Box(Modifier.fillMaxSize().onGloballyPositioned { onSlot(it.boundsInRoot()) })
        }
        // Back is the editor's (it takes Back for the tools while they are parked too).
        VideoInspectorRules.Properties.TOOLS -> editingTools(Modifier.fillMaxSize())
        VideoInspectorRules.Properties.CLIP -> Column(Modifier.fillMaxSize().verticalScroll(rememberScrollState()).padding(horizontal = 16.dp, vertical = 12.dp)
            .testTag("videos.inspector.clip")) {
            ClipPanel(model, { model.openCommand(it) })
        }
        VideoInspectorRules.Properties.PROJECT -> VideoProjectSummary(model) { choose("sequence.settings") }
    }
}

/** All editing commands (a page of Editing tools): the search (`videos.tools.search`) over every supported command; a pick
 *  opens its raw form ([pick]). */
@Composable private fun VideoAllCommands(model: VideosModel, modifier: Modifier, pick: (JSONObject) -> Unit) {
    val search = model.toolsSearch
    // Each row's title: the curated, translated one when the command has it, else the engine's label.
    val titles = model.commands.objects().associate { it.optString("id") to videoCommandTitle(it) }
    LazyColumn(modifier.fillMaxWidth(), contentPadding = PaddingValues(horizontal = 20.dp, vertical = 8.dp), verticalArrangement = Arrangement.spacedBy(4.dp)) {
        item {
            SenkoSearchField(search, { model.toolsSearch = it }, stringResource(R.string.videos_find_tool), modifier = Modifier.fillMaxWidth(), testTag = "videos.tools.search")
        }
        items(model.commands.objects().filter { it.optBoolean("supported") && (search.isBlank() || titles[it.optString("id")].orEmpty().contains(search, true) || it.optString("label").contains(search, true) || it.optString("id").contains(search, true)) }, key = { it.optString("id") }) { tool ->
            ListItem(headlineContent = { Text(titles[tool.optString("id")] ?: videoTitle(tool.optString("label"))) }, supportingContent = tool.optString("reason").takeIf { it.isNotBlank() }?.let { reason -> { Text(reason) } },
                leadingContent = { Icon(VideoCommandLabels.table[tool.optString("id")]?.icon ?: Icons.Outlined.Tune, null, tint = MaterialTheme.colorScheme.onSurface) },
                colors = ListItemDefaults.colors(containerColor = Color.Transparent),
                modifier = Modifier.clickable(enabled = tool.optBoolean("enabled")) { pick(tool) })
        }
    }
}

/** The timeline on a raised panel that takes the rest of the height, so a short sequence doesn't leave the window half
 *  empty (an unfolded Fold, tablets). */
@Composable private fun TimelinePanel(model: VideosModel, compact: Boolean, editsLocked: Boolean, modifier: Modifier, wide: Boolean, clipActions: Boolean,
                                      bar: (@Composable () -> Unit)? = null, chooseClipAction: (VideoContextAction) -> Unit, addMedia: () -> Unit) {
    Box(modifier.fillMaxWidth().clip(RoundedCornerShape(SenkoRadius.md)).background(MaterialTheme.colorScheme.surfaceContainerHigh.copy(alpha = 0.45f)).testTag("videos.timeline.panel")) {
        Column(Modifier.fillMaxSize()) {
            // Landscape: the context bar at the panel's top (phones show it above the tool strip; wide has none).
            bar?.invoke()
            // The toolbar starts at the panel's top and stays put; only the tracks scroll up and down under it.
            Box(Modifier.weight(1f).fillMaxWidth().padding(horizontal = if (compact) 4.dp else 8.dp)) {
                Timeline(model, wide = wide, clipActions = clipActions, editsLocked = editsLocked, scrollsTracks = true, addMedia = addMedia,
                    chooseClipAction = chooseClipAction)
            }
        }
    }
}

/** One tool of the strip or rail. */
private class VideoToolItem(val label: Int, val icon: androidx.compose.ui.graphics.vector.ImageVector, val id: String, val enabled: Boolean, val selected: Boolean = false,
                            val needsClip: Boolean = false, val onClick: () -> Unit)

/** The tool icon's name ("Outlined.Tonality"), for tests: not read by TalkBack. */
internal val VideoToolIconKey = androidx.compose.ui.semantics.SemanticsPropertyKey<String>("VideoToolIcon") // l10n-ok: a semantics key

/**
 * The bottom strip: the six tools fill the width when every label fits whole in an equal share; otherwise the strip
 * scrolls (labels never shrink or cut).
 */
@Composable private fun ToolStrip(tools: List<VideoToolItem>, gate: Modifier, modifier: Modifier = Modifier) {
    // `videos.toolStrip`: the strip's place, which stays while it steps aside under Ask Senko's sheet ([modifier]).
    Surface(Modifier.testTag("videos.toolStrip").then(modifier), color = MaterialTheme.colorScheme.surfaceContainer) {
        Column {
            HorizontalDivider(color = MaterialTheme.colorScheme.outlineVariant)
            BoxWithConstraints(Modifier.fillMaxWidth()) {
                val measurer = androidx.compose.ui.text.rememberTextMeasurer()
                val style = SenkoType.micro
                val density = LocalDensity.current
                val labels = tools.map { stringResource(it.label) }
                // Fills when the widest label, whole on one line, with the tile's 4dp padding each side, fits an equal share of the
                // row (a scrolling strip's long translation takes the tile's second line, as Photos' strip).
                val widest = remember(labels, style, density) { labels.maxOf { with(density) { measurer.measure(it, style).size.width.toDp() } } + 8.dp }
                val fill = widest <= (maxWidth - 16.dp - 4.dp * (tools.size - 1)) / tools.size
                Row(Modifier.fillMaxWidth().then(if (fill) Modifier else Modifier.horizontalScroll(rememberScrollState())).padding(horizontal = 8.dp, vertical = 6.dp).then(gate).testTag("videos.tools"),
                    horizontalArrangement = Arrangement.spacedBy(4.dp)) {
                    tools.forEach { EditorTool(it, if (fill) Modifier.weight(1f) else Modifier.widthIn(min = 64.dp), rail = false) }
                }
            }
        }
    }
}

/** As the Photos tool strip: the Style stacked tool (an ink glyph over a two-line label), chosen ember over its ember tone
 *  fill, dimmed when unavailable. [tile]: wide's 60 dp column, a 52 dp square tile; [rail]: landscape's 72 dp tiles. */
@Composable private fun EditorTool(tool: VideoToolItem, size: Modifier, rail: Boolean, tile: Boolean = false) {
    val needsClip = stringResource(R.string.videos_needs_clip)
    val label = stringResource(tool.label)
    SenkoStackedToolButton(tool.icon, label, label, enabled = tool.enabled,
        modifier = size.heightIn(min = if (tile) VideosLayout.WIDE_TOOL_TILE.dp else VIDEO_TOOL_MIN_HEIGHT)
            .testTag("videos.tool.${tool.id}")
            .semantics { set(VideoToolIconKey, tool.icon.name); if (tool.needsClip) stateDescription = needsClip },
        // The tile's side room as before: 4 dp (the strip's fill rule measures labels with it), 2 in the wide tile column.
        selected = tool.selected, sidePadding = if (tile) SenkoSpace.s2 else SenkoSpace.s4, onClick = tool.onClick)
}

/** The phone strip's tile height (the strip kept its height when its tiles moved to the Style stacked tool). */
private val VIDEO_TOOL_MIN_HEIGHT = 52.dp

/** Office's row: a rounded card, tap to open, hold for Delete. */
@OptIn(ExperimentalFoundationApi::class)
@Composable private fun VideoProjectRow(project: VideoProject, enabled: Boolean, onOpen: () -> Unit, onDelete: () -> Unit) {
    var menu by remember { mutableStateOf(false) }
    val title = project.name.ifBlank { stringResource(R.string.videos_untitled) }
    val moreActions = stringResource(R.string.videos_more_actions)
    Box(Modifier.padding(horizontal = 18.dp)) {
        Row(Modifier.fillMaxWidth().heightIn(min = 88.dp)
            .combinedClickable(enabled = enabled, onClick = onOpen, onLongClickLabel = moreActions, onLongClick = { menu = true })
            .testTag("videos.project.$title")
            .padding(vertical = 12.dp),
            verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(16.dp)) {
            var thumbnail by remember(project.thumbnail, project.modified) { mutableStateOf<android.graphics.Bitmap?>(null) }
            LaunchedEffect(project.thumbnail, project.modified) { thumbnail = kotlinx.coroutines.withContext(kotlinx.coroutines.Dispatchers.IO) { if (project.thumbnail.length() in 1..(128L shl 10)) BitmapFactory.decodeFile(project.thumbnail.path) else null } }
            Box(Modifier.size(width = 64.dp, height = 60.dp).clip(RoundedCornerShape(SenkoRadius.sm)).background(MaterialTheme.colorScheme.surfaceContainer), contentAlignment = Alignment.Center) {
                // An empty project has no picture yet: show the film icon rather than a blank frame.
                if (thumbnail != null && project.duration > 0) Image(thumbnail!!.asImageBitmap(), null, Modifier.fillMaxSize()) else Icon(Icons.Outlined.Movie, null, tint = MaterialTheme.colorScheme.onSurface)
            }
            Column(Modifier.weight(1f)) {
                Text(title, style = MaterialTheme.typography.titleMedium, maxLines = 2, overflow = TextOverflow.Ellipsis)
                Text("${videoLibraryDuration(project.duration)} · ${if (VideosChrome.isJustNow(project.modified, System.currentTimeMillis())) stringResource(R.string.videos_just_now) else android.text.format.DateUtils.getRelativeTimeSpanString(project.modified)}",
                    style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
            }
            com.usesenko.app.ui.components.SenkoCircleButton(Icons.Outlined.MoreHoriz, moreActions, { menu = true }, enabled = enabled)
        }
        HorizontalDivider(Modifier.align(Alignment.BottomCenter), color = MaterialTheme.colorScheme.outlineVariant)
        SenkoMenu(expanded = menu, onDismissRequest = { menu = false }, alignEnd = true) {
            SenkoMenuItem(
                stringResource(R.string.videos_delete),
                onClick = { menu = false; onDelete() },
                modifier = Modifier.testTag("videos.menu.deleteVideo"),
                icon = Icons.Outlined.Delete,
                tone = SenkoMenuTone.Destructive,
            )
        }
    }
}

/**
 * Previous frame · Play/Pause · Next frame, centred in the viewer bar ([VideoViewerBar]), each in a 48 dp target: Play an
 * ember disc of 38, the frame steps plain ink icons. While the preview prepares or stalls, Play becomes an ember ring
 * filling with the progress around a stop glyph (no spinner over the preview); tapping it cancels. TalkBack hears
 * "Preparing preview" when a start or a stall begins and "Playing" once it plays (the status row's live region,
 * [VideoPlaybackStatus]). Ember (theme primary) for Play, never the olive secondaryContainer.
 * iOS twin: src/ios/Videos/UI/VideoTransport.swift.
 */
@Composable internal fun Transport(model: VideosModel, modifier: Modifier = Modifier) {
    val locked = model.busy || model.recordingSince != null
    val durationFrames = model.sequence.optLong("durationFrames")
    val steps = VideoViewerBarRules.stepsEnabled(durationFrames, locked)
    val playing = model.isPlaying
    val phase by model.playback.phase.collectAsState()
    val waiting = VideoPlayback.waitingProgress(phase)
    val announcePlaying = stringResource(R.string.videos_playing)
    DisposableEffect(model) { onDispose { model.transportBounds = null } }
    // Transport keeps previous-play-next left-to-right in every app language, like the timeline.
    KeepLtr { Row(modifier.onGloballyPositioned { model.transportBounds = it.boundsInRoot() }, horizontalArrangement = Arrangement.spacedBy(4.dp), verticalAlignment = Alignment.CenterVertically) {
        TransportButton(Icons.Outlined.SkipPrevious, stringResource(R.string.videos_previous_frame), steps, "videos.transport.previous") { model.stepFrame(-1) }
        // Pause and cancel always work; a new start waits for the engine (a commit in flight),
        // shown as disabled rather than a tap that does nothing.
        val label = stringResource(if (waiting != null) R.string.videos_cancel_preview else if (playing) R.string.videos_pause else R.string.videos_play)
        val value = when {
            waiting != null -> stringResource(R.string.videos_preparing_preview_value, java.text.NumberFormat.getPercentInstance().format(waiting))
            phase == VideoPlayback.Phase.Playing -> announcePlaying
            else -> ""
        }
        // Play also works while Ask Senko holds the editor (playback only reads); the frame steps write, so they wait.
        val playLocked = (model.busy && !model.askHolding) || model.recordingSince != null
        PlayButton(waiting, playing, durationFrames > 0 && (playing || !playLocked), label, value) { model.togglePlay() }
        TransportButton(Icons.Outlined.SkipNext, stringResource(R.string.videos_next_frame), steps, "videos.transport.next") { model.stepFrame(1) }
    } }
}

/** A frame step: the Style toolbar icon (an ink glyph in a 48 dp target, no disc). */
@Composable
// style: exception (Style composition: composes SenkoIconButton; draws no control look of its own)
private fun TransportButton(icon: androidx.compose.ui.graphics.vector.ImageVector, label: String, enabled: Boolean, tag: String, onClick: () -> Unit) {
    SenkoIconButton(icon, label, onClick, selected = null, enabled = enabled, modifier = Modifier.testTag(tag))
}

/** Play/Pause: the Style filled circle (an ember disc, raised while it can't start), its ring filling while the preview
 *  prepares (Stop cancels it). */
@Composable
// style: exception (Style composition: composes SenkoCircleButton's filled form and its ring; draws no control look of its own)
private fun PlayButton(waiting: Double?, playing: Boolean, enabled: Boolean, label: String, value: String, onClick: () -> Unit) {
    SenkoCircleButton(
        when { waiting != null -> Icons.Filled.Stop; playing -> Icons.Outlined.Pause; else -> Icons.Outlined.PlayArrow }, label, onClick,
        Modifier.semantics { stateDescription = value }.testTag("videos.transport.play"), enabled = enabled, filled = true,
        progress = waiting?.toFloat(), glyphSize = if (waiting != null) SenkoIconSize.control else SenkoIconSize.large,
    )
}

/** Under the viewer bar's timecode while the preview prepares or stalls. Always laid out, 1 dp tall
 *  and invisible when not waiting (so the timecode centres in the fixed bar and the live region
 *  stays in the tree); TalkBack reads only its live announcement (empty while stopped). */
@Composable internal fun VideoPlaybackStatus(playback: VideoPlayback) {
    val phase by playback.phase.collectAsState()
    val waiting = VideoPlayback.waitingProgress(phase) != null
    val color = MaterialTheme.colorScheme.onSurfaceVariant
    // The transport's announcements, as a polite live region: "Preparing preview" when a start or
    // a stall begins, "Playing" once it plays; cleared when playback stops, so the next start is
    // a change TalkBack reads.
    val preparing = stringResource(R.string.videos_preparing_preview_announce)
    val playingText = stringResource(R.string.videos_playing)
    var announcement by remember(playback) { mutableStateOf("") }
    LaunchedEffect(playback, preparing, playingText) {
        var old = playback.phase.value
        playback.phase.collect { new ->
            when (VideoPlayback.announcement(old, new)) {
                VideoPlayback.Announcement.Preparing -> announcement = preparing
                VideoPlayback.Announcement.Playing -> announcement = playingText
                null -> if (VideoPlayback.waitingProgress(new) == null && new != VideoPlayback.Phase.Playing) announcement = ""
            }
            old = new
        }
    }
    // The row stays opaque (its children fade), so its live region is never a transparent node.
    Row(Modifier.then(if (waiting) Modifier.testTag("videos.status") else Modifier.height(1.dp)).testTag("videos.status.live")
        .clearAndSetSemantics { liveRegion = LiveRegionMode.Polite; contentDescription = announcement },
        verticalAlignment = Alignment.CenterVertically) {
        val alpha = if (waiting) 1f else 0f
        Icon(Icons.Outlined.HourglassEmpty, null, Modifier.size(SenkoIconSize.inline).alpha(alpha), tint = color)
        Spacer(Modifier.width(4.dp))
        Text(stringResource(R.string.videos_preparing_preview), Modifier.alpha(alpha), style = MaterialTheme.typography.bodySmall, color = color, maxLines = 1,
            overflow = TextOverflow.Ellipsis)
    }
}

/** Media and Clip use the same grouped cards as the tool forms: ember rows with their icons. [tags]: the wide layout's media
 *  column is `videos.mediaColumn.*` (the Media panel's rows stay `videos.media.*`), so each control has one tag even while
 *  the panel is open over the column. Import from (Photos, Files, Record tiles), then the project's media (a dashed box
 *  while empty), then Create and Relink (VideoProjectSummary.kt holds the tiles and the box). [record] starts the
 *  voice-over recording. iOS twin: VideosScreen.media(column:). */
@Composable private fun MediaPanel(model: VideosModel, addFiles: () -> Unit, addPhotos: () -> Unit, addAudio: () -> Unit, record: () -> Unit, choose: (JSONObject) -> Unit, relink: () -> Unit,
                                   onTitle: () -> Unit = {}, tags: String = "videos.media", gated: Boolean = false) {
    // [gated]: a form is open beside the list (wide): its rows wait, disabled (TalkBack too).
    val idle = !model.editsRefused && !gated
    val placeholder = stringResource(R.string.videos_label_title)
    fun open(id: String) { model.commands.objects().firstOrNull { it.optString("id") == id }?.let(choose) }
    Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
        Column(Modifier.fillMaxWidth(), verticalArrangement = Arrangement.spacedBy(6.dp)) {
            MediaSectionHeader(stringResource(R.string.videos_media_import_from))
            VideoMenuRow(stringResource(R.string.videos_label_track),
                listOf("" to stringResource(R.string.appearance_app_icon_auto)) + model.tracks.filter { !it.optBoolean("locked") }.map { it.getLong("id").toString() to it.optString("name") },
                model.mediaTrackID?.toString().orEmpty(), "$tags.track", idle) { model.mediaTrackID = it.toLongOrNull() }
            VideoMediaImportRow(tags, idle, photos = addPhotos, files = addFiles, audio = addAudio, record = record)
        }
        val footer = if (model.media.isNotEmpty()) stringResource(R.string.videos_media_in_project_footer) else null
        if (model.media.isEmpty()) Column(Modifier.fillMaxWidth(), verticalArrangement = Arrangement.spacedBy(6.dp)) {
            MediaSectionHeader(stringResource(R.string.videos_media_project))
            VideoMediaEmptyBox(tags)
        } else VideoFormSection(header = stringResource(R.string.videos_media_project), footer = footer) {
            model.media.forEach { item ->
                val addLabel = stringResource(R.string.videos_media_add_to_timeline, item.mediaName())
                Row(Modifier.fillMaxWidth().heightIn(min = 48.dp).clickable(enabled = idle, role = Role.Button) { model.placeMedia(item.getLong("item")) }
                    .semantics(mergeDescendants = true) { contentDescription = addLabel }, verticalAlignment = Alignment.CenterVertically) {
                    Text(item.mediaName(), Modifier.weight(1f), maxLines = 2, overflow = TextOverflow.Ellipsis)
                    Icon(Icons.Outlined.AddCircleOutline, null, tint = MaterialTheme.colorScheme.primary)
                }
            }
        }
        VideoFormSection(header = stringResource(R.string.videos_media_create), footer = stringResource(R.string.videos_media_create_footer)) {
            // The color clip's own form (swatches, ember by default, a duration slider).
            VideoActionRow(stringResource(R.string.videos_label_color_clip), Icons.Outlined.Palette, idle, Modifier.testTag("$tags.colorClip")) { open("file.newColorMatte") } // l10n-ok: a test tag
            VideoActionRow(stringResource(R.string.videos_label_title), Icons.Outlined.Title, idle, Modifier.testTag("$tags.title")) {
                // A title goes straight onto the timeline at the playhead, typed on the preview with the Title panel open.
                onTitle(); model.titles.addTitle(placeholder)
            }
        }
        if (model.missingMedia.isNotEmpty()) VideoFormSection {
            VideoActionRow(stringResource(R.string.videos_media_relink_missing, model.missingMedia.size), Icons.Outlined.Warning, idle) { relink() }
        }
    }
}

/** A section's label over content that is not a card (the import tiles, the empty box): VideoFormSection's header. */
@Composable private fun MediaSectionHeader(text: String) =
    Text(text, Modifier.padding(horizontal = 4.dp), style = MaterialTheme.typography.labelLarge, color = MaterialTheme.colorScheme.onSurfaceVariant)

/** The selected clip's list (the Clip sheet, wide's Properties): its header, its Sound, Timing and Effects
 *  (VideoClipHeader.kt), then Ask Senko, Move, Split at playhead and Fit to frame, its title, the nudges, the masks and
 *  Delete. Every row waits while the editor refuses an edit (VideosModel.editsRefused). iOS twin: VideosScreen.inspector. */
@Composable private fun ClipPanel(model: VideosModel, choose: (JSONObject) -> Unit, onTitle: () -> Unit = {}) {
    val idle = !model.editsRefused
    val clip = model.selected
    fun open(id: String) { model.commands.objects().firstOrNull { it.optString("id") == id }?.let(choose) }
    @Composable fun title(id: String) = stringResource(VideoCommandLabels.table.getValue(id).title)
    fun icon(id: String) = VideoCommandLabels.table.getValue(id).icon
    if (clip == null) { com.usesenko.app.ui.components.SenkoSectionEmpty(stringResource(R.string.videos_clip_none), message = stringResource(R.string.videos_clip_none_detail), icon = Icons.Outlined.CropFree); return }
    Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
        VideoFormSection { VideoClipHeader(model, clip) }
        VideoClipQuickSections(model, clip, idle) { open(it) }
        VideoFormSection {
            // Ask Senko about this clip (its chip names it), as the phone context bar's chip: the Senko mark, ember.
            val ref = model.selectedClipRef
            VideoActionRow(stringResource(R.string.editor_ask), null, ref != null && model.askEntryEnabled, Modifier.testTag("videos.clip.askSenko"), senkoMark = true) {
                ref?.let { model.timeline.performContext(VideoContextAction.AskSenko, it) {} }
            }
            VideoActionRow(title("timeline.move"), icon("timeline.move"), idle) { open("timeline.move") }
            VideoActionRow(title("sequence.addEdit"), icon("sequence.addEdit"), idle) { model.runEdit("sequence.addEdit") }
            if (model.sequence.optJSONArray("video").objects().any { track -> track.optJSONArray("items").objects().any { it.optLong("clip") == clip.optLong("clip") } }) {
                Row(Modifier.fillMaxWidth().heightIn(min = 48.dp).toggleable(clip.optBoolean("scaleToFrame"), idle, Role.Switch) { model.runEdit("clip.scaleToFrameSize") },
                    verticalAlignment = Alignment.CenterVertically) {
                    val tint = MaterialTheme.colorScheme.primary.let { if (idle) it else it.copy(alpha = 0.38f) }
                    Icon(icon("clip.scaleToFrameSize"), null, tint = tint); Spacer(Modifier.width(16.dp))
                    Text(title("clip.scaleToFrameSize"), Modifier.weight(1f), color = tint)
                    Switch(clip.optBoolean("scaleToFrame"), onCheckedChange = null, enabled = idle)
                }
            }
        }
        VideoTitleModel.firstTitle(clip)?.let { title ->
            VideoFormSection {
                VideoActionRow(stringResource(R.string.videos_label_title), Icons.Outlined.Title, idle, Modifier.testTag("videos.clip.title")) { onTitle(); model.titles.openPanel(title) }
            }
        }
        VideoFormSection(header = stringResource(R.string.videos_clip_nudge)) {
            VideoActionRow(stringResource(R.string.videos_clip_trim_start_later), Icons.Outlined.East, idle) { model.runEdit("timeline.trim", JSONObject().put("clip", clip.getLong("clip")).put("edge", "in").put("deltaFrames", 1)) }
            VideoActionRow(stringResource(R.string.videos_clip_trim_end_earlier), Icons.Outlined.West, idle) { model.runEdit("timeline.trim", JSONObject().put("clip", clip.getLong("clip")).put("edge", "out").put("deltaFrames", -1)) }
        }
        VideoFormSection(header = stringResource(R.string.videos_clip_masks)) {
            VideoActionRow(title("masks.add"), icon("masks.add"), idle) { open("masks.add") }
            VideoActionRow(title("masks.set"), icon("masks.set"), idle) { open("masks.set") }
        }
        VideoFormSection {
            VideoActionRow(title("edit.clear"), icon("edit.clear"), idle, destructive = true) { model.runEdit("edit.clear") }
            // Delete leaves the clip's place empty; this one brings the later clips of its tracks up to close it.
            VideoActionRow(stringResource(R.string.videos_history_ripple_delete), Icons.AutoMirrored.Outlined.Backspace, idle, Modifier.testTag("videos.clip.rippleDelete"), destructive = true) { model.rippleDelete() }
        }
    }
}

/** A full-width 48 dp action row: icon and label in the primary colour (error for destructive). */
@Composable internal fun VideoActionRow(label: String, icon: androidx.compose.ui.graphics.vector.ImageVector?, enabled: Boolean, modifier: Modifier = Modifier, destructive: Boolean = false,
                                       senkoMark: Boolean = false, onClick: () -> Unit) {
    val color = (if (destructive) MaterialTheme.colorScheme.error else MaterialTheme.colorScheme.primary).let { if (enabled) it else it.copy(alpha = 0.38f) }
    Row(modifier.fillMaxWidth().heightIn(min = 48.dp).clickable(enabled = enabled, role = Role.Button, onClick = onClick), verticalAlignment = Alignment.CenterVertically) {
        // [senkoMark]: Senko's own feature (Ask Senko) draws its mark, never a sparkle.
        if (senkoMark) Icon(androidx.compose.ui.res.painterResource(R.drawable.senko_mark), null, Modifier.size(SenkoIconSize.large), tint = color)
        else if (icon != null) Icon(icon, null, tint = color)
        Spacer(Modifier.width(16.dp)); Text(label, color = color)
    }
}

