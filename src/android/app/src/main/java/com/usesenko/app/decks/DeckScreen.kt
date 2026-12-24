package com.usesenko.app.decks

import androidx.compose.foundation.focusGroup
import androidx.compose.ui.focus.focusProperties
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.draw.alpha
import android.content.Intent
import android.graphics.BitmapFactory
import androidx.activity.compose.BackHandler
import androidx.compose.foundation.*
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.draw.clipToBounds
import androidx.compose.foundation.layout.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.*
import androidx.compose.ui.input.key.*
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.focus.onFocusChanged
import androidx.compose.ui.platform.LocalView
import com.usesenko.app.decks.office.SlideKeys
import com.usesenko.app.office.editor.hand
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.testTagsAsResourceId
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.unit.*
import androidx.core.content.FileProvider
import com.usesenko.app.R
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusTarget
import com.usesenko.app.decks.office.LocalSlidesRouter
import com.usesenko.app.decks.office.SlideRibbon
import com.usesenko.app.decks.office.SlidesFormatPanel
import com.usesenko.app.decks.office.SlidesFormatSheet
import com.usesenko.app.decks.office.SlidesFormatTab
import com.usesenko.app.decks.office.SlidesInsertGrid
import com.usesenko.app.decks.office.SlidesInsertPanel
import com.usesenko.app.decks.office.SlidesRibbon
import com.usesenko.app.decks.office.SlidesRouterHost
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.PlayArrow
import androidx.compose.material.icons.outlined.Add
import androidx.compose.material.icons.outlined.MotionPhotosOn
import androidx.compose.material.icons.outlined.Palette
import androidx.compose.material.icons.outlined.TextFormat
import com.usesenko.app.office.editor.OfficeToolBar
import com.usesenko.app.office.editor.OfficeToolBarItem
import androidx.compose.material.icons.outlined.Check
import androidx.compose.material.icons.outlined.Close
import androidx.compose.material.icons.outlined.Delete
import androidx.compose.material.icons.outlined.Timer
import com.usesenko.app.ui.components.SenkoActionButton
import com.usesenko.app.ui.components.SenkoActionKind
import com.usesenko.app.ui.components.SenkoBanner
import com.usesenko.app.ui.components.SenkoDialogAction
import com.usesenko.app.ui.components.SenkoEmptyState
import com.usesenko.app.ui.components.SenkoField
import com.usesenko.app.ui.components.SenkoIconButton
import com.usesenko.app.ui.components.SenkoSpinner
import com.usesenko.app.ui.theme.SenkoIconSize
import com.usesenko.app.ui.theme.SenkoSpace
import com.usesenko.app.ui.theme.SenkoType
import androidx.compose.material.icons.outlined.HideSource
import androidx.compose.material.icons.outlined.WarningAmber
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.launch
import com.usesenko.app.ui.direction.startsOnRight
import com.usesenko.app.ui.editor.panel.EditorChatPanel
import com.usesenko.app.ui.editor.panel.EditorChatPanelPlacement
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.platform.LocalLayoutDirection
import com.usesenko.app.ui.direction.physicalPosition

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun DeckScreen(model: DeckModel, hinges: List<DeckLayout.Rect>, close: () -> Unit) {
    // Opened for one presentation: its library is Documents > Slides, so leaving the editor closes Slides.
    // [closing] is set before the editor goes away so the unavailable state never flashes during Done or Delete.
    var closing by remember { mutableStateOf(false) }
    val leave = { closing = true; if (model.opened) model.back(); close() }
    val context = LocalContext.current
    val density = LocalDensity.current
    val scope = rememberCoroutineScope()
    // "load requested", not "listing done": model.busy covers the gap until the listing or open finishes.
    var loaded by androidx.compose.runtime.saveable.rememberSaveable { mutableStateOf(false) }
    var renaming by remember { mutableStateOf(false) }
    var showingInfo by remember { mutableStateOf(false) }
    var confirmingDelete by remember { mutableStateOf(false) }
    LaunchedEffect(Unit) { model.audio.onFailure = {model.error=it};model.audio.onInterruption=model::interruptPlayback; model.load(); loaded = true }
    LaunchedEffect(model.opened) { while(model.opened) { model.pollMedia(); kotlinx.coroutines.delay(100) } }
    LaunchedEffect(model.export) {
        model.export?.let { file ->
            try {
                if(model.exportPurpose == "print") { deckPrint(context,file,model.title) }
                else {
                val uri = FileProvider.getUriForFile(context,"${context.packageName}.fileprovider",file)
                context.startActivity(Intent.createChooser(Intent(Intent.ACTION_SEND).apply {
                    type = when(file.extension) { "pptx" -> "application/vnd.openxmlformats-officedocument.presentationml.presentation"; "pdf" -> "application/pdf"; "png" -> "image/png"; "jpeg" -> "image/jpeg"; "zip" -> "application/zip"; else -> "application/octet-stream" }
                    putExtra(Intent.EXTRA_STREAM,uri); addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                },context.getString(R.string.deck_export)))
                }
            } catch (failure: Exception) { model.error = failure.message }
            model.export = null
        }
    }
    // Back stays usable while Ask Senko holds the deck: back() stops Ask, waits for its squash, then closes (plan ruling 4).
    BackHandler(model.opened && (!model.busy || model.askHolding)) { leave() }
    // The panel first (Ask plan ruling 4, Android; preflight 13): Back minimizes it (a running message goes on, Ask Senko
    // brings it back with its Stop); the next Back leaves the editor.
    BackHandler(model.askOpen) { model.minimizeAsk() }
    // Ask Senko goes with the editor (task-7 carry; iOS DeckAskTeardown): only when this screen leaves the window (the
    // activity finishing), never under a dialog, a sheet or another activity. A configuration change the manifest doesn't
    // list (Bold text, say) recreates the activity: the panel and its chat stay (Task 11 review 1).
    val activity = remember(context) { context.findActivity() }
    DisposableEffect(model) { onDispose { if (activity?.isChangingConfigurations != true) model.dropAsk() } }
    // The app going to the background is Stop (plan ruling 4): Ask's message squashes and lets go of the deck. The panel
    // closes its own chat then too, but it isn't composed while Aa has its room.
    DisposableEffect(model) {
        val observer = androidx.lifecycle.LifecycleEventObserver { _, event ->
            if (event == androidx.lifecycle.Lifecycle.Event.ON_STOP) model.askPanel.backgrounded()
        }
        val process = androidx.lifecycle.ProcessLifecycleOwner.get().lifecycle
        process.addObserver(observer)
        onDispose { process.removeObserver(observer) }
    }
    // The panel's context line and Undo follow the deck (the host doesn't watch DeckModel itself).
    LaunchedEffect(model.state, model.title) { model.askPanel.deckChanged() }
    // "Open AI Settings" from the panel (Ask plan ruling 12, as the old card had it): the editor closes first (every change
    // is saved), then Settings › Providers opens in Senko's own window.
    val openAISettings: () -> Unit = {
        runCatching { com.usesenko.app.ui.editor.panel.EditorChatSettings.open(context) }
        leave()
    }
    // A chat-list row opened this deck with the panel (DeckActivity's ask extra): it opens at half once the deck has.
    LaunchedEffect(model.opened, model.project?.id, model.askWhenOpened) {
        val wanted = model.askWhenOpened ?: return@LaunchedEffect
        if (model.opened && model.project?.id == wanted) { model.askWhenOpened = null; model.openAsk(withSelection = false) }
    }
    // The ribbon's tab and the Aa tab are saved per window and carried across width changes (iOS: @SceneStorage).
    var ribbonTab by rememberSaveable { mutableStateOf(SlideRibbon.Tab.HOME) }
    var formatTab by rememberSaveable { mutableStateOf(SlidesFormatTab.TEXT) }
    var formatOpen by rememberSaveable { mutableStateOf(false) }
    var insertOpen by rememberSaveable { mutableStateOf(false) }
    // Hardware keys reach the editor through a focus target at its root (the strip and inspector fields that used to
    // hold focus are gone): it takes focus back when the editor opens and whenever something over it closes.
    val keys = remember { FocusRequester() }
    SlidesRouterHost(model) {
        val router = LocalSlidesRouter.current
        // The editor root itself has the focus (not a control or field inside it): only then do the arrows nudge (ruling 5).
        var ownsKeys by remember { mutableStateOf(false) }
        val view = LocalView.current
        BoxWithConstraints(Modifier.fillMaxSize().onKeyEvent { event ->
            // The Slides shortcut table (OfficeShortcuts.SLIDES, spec §5.3) through SlideKeys; a key that does nothing now is not
            // taken, and the arrows nudge only while the root itself has the focus (ruling 5). While a text field in the window
            // is being edited (the view is the input method's text editor) every key is the field's (ruling 14).
            event.type == KeyEventType.KeyDown &&
                SlideKeys.handle(event.nativeKeyEvent, model, ownsFocus = ownsKeys, typing = !ownsKeys && view.onCheckIsTextEditor())
        }.focusRequester(keys).onFocusChanged { ownsKeys = it.isFocused }.focusTarget().semantics { testTagsAsResourceId = true }) {
            val regions = DeckLayout.regions(with(density) { maxWidth.roundToPx() },with(density) { maxHeight.roundToPx() },hinges)
            // A fold's hinge splits the window: pane 0 has the bar (and the ribbon when that pane is wide) and the canvas,
            // pane 1 the strip and the format panel, or the + grid while it is open (plan ruling 10; nothing spans the hinge).
            val hinged = model.opened && hinges.isNotEmpty() && regions.size == 2 && regions.all { with(density) { it.width.toDp() } >= 300.dp && with(density) { it.height.toDp() } >= 180.dp }
            val safe = DeckLayout.safeRegion(with(density) { maxWidth.roundToPx() },with(density) { maxHeight.roundToPx() },hinges)
            val chrome = if (hinged) SlidesLayout.chrome(with(density) { regions[0].width.toDp() }.value.toDouble(),with(density) { regions[0].height.toDp() }.value.toDouble())
                else SlidesLayout.chrome(with(density) { safe.width.toDp() }.value.toDouble(),with(density) { safe.height.toDp() }.value.toDouble())
            /** Aa as the bottom sheet: phones in portrait (the side panel otherwise, nothing with the ribbon or a hinge). */
            val formatSheetWanted = formatOpen && !chrome.wide && !chrome.formatBeside && !hinged
            val moreToolsGroup = { if (chrome.wide) SlideRibbon.moreToolsGroup(ribbonTab,model.selectionFormat.kind) else SlideRibbon.moreToolsGroup(formatTab,model.selectionFormat.kind) }
            // Into the ribbon with Aa open: the ribbon takes its tab and Aa and + close; out of it, Aa keeps the ribbon's tab
            // for its next opening (iOS: onChange(of: chrome.wide)). The first composition only closes what the ribbon replaces.
            var wasWide by remember { mutableStateOf<Boolean?>(null) }
            LaunchedEffect(chrome.wide) {
                val changed = wasWide != null && wasWide != chrome.wide
                wasWide = chrome.wide
                if (chrome.wide) {
                    if (changed && formatOpen) ribbonTab = SlideRibbon.Tab.carrying(formatTab)
                    formatOpen = false
                    insertOpen = false
                } else if (changed) SlidesFormatTab.carrying(ribbonTab)?.let { formatTab = it }
            }
            // Aa opens on the kept tab while the selection has it (Review Focus 2), else on the selection's own.
            LaunchedEffect(formatOpen) {
                val format = model.selectionFormat
                if (formatOpen && (format.editingText || formatTab !in format.phoneTabs)) formatTab = format.phoneTab
            }
            // The engine's "pane" request: Home on the ribbon; on a hinge, the second pane's format panel (it is always
            // there, so no Aa flag is left behind to pop the sheet after unfolding); else Aa.
            var seenRequests by remember { mutableIntStateOf(model.formatRequests) }
            LaunchedEffect(model.formatRequests) {
                if (model.formatRequests == seenRequests) return@LaunchedEffect
                seenRequests = model.formatRequests
                when (SlidesLayout.paneTarget(chrome, hinged)) {
                    SlidesLayout.PaneTarget.RIBBON_HOME -> ribbonTab = SlideRibbon.Tab.HOME
                    SlidesLayout.PaneTarget.HINGE_PANEL -> { insertOpen = false; formatTab = model.selectionFormat.phoneTab }
                    SlidesLayout.PaneTarget.AA -> formatOpen = true
                }
            }
            // Folding into the two-pane posture: the second pane shows the format panel, so Aa's flag is cleared there.
            LaunchedEffect(hinged) { if (hinged) formatOpen = false }
            // A text or table edit that starts while the Aa sheet is up (a canvas edit, the engine): Aa closes first.
            LaunchedEffect(model.textEditing || model.tableEditing) { if ((model.textEditing || model.tableEditing) && formatSheetWanted) formatOpen = false }
            val actions: @Composable (SlidesLayout.Chrome) -> Unit = { paneChrome ->
                SlidesTopBar(model,paneChrome,onDone = leave,onRename = { renaming = true },onInfo = { showingInfo = true },onDelete = { confirmingDelete = true },
                    onMoreTools = { router.moreTools(moreToolsGroup()) },onReview = { router.review(it) },onSheet = { router.sheet(it) })
                // Docs' order: the ribbon under the top bar, then the title row (S1 critique).
                if (paneChrome.wide) SlidesRibbon(model,ribbonTab,{ ribbonTab = it })
                if (paneChrome.showsTitleRow) { SlidesTitleRow(model) { renaming = true }; HorizontalDivider() }
            }
            // Ask Senko's panel (phase 3): beyond a vertical hinge it takes the second pane in place of the strip and the
            // format panel (panes in reading order: the editor keeps the reading-start pane, open or not, so the canvas
            // never moves; SlidesLayout.hingePanes); otherwise it hangs over the editor below the bar (phones) or runs beside it
            // on the trailing edge (tablet-sized windows), with the editor moved over. The bar stays reachable throughout.
            val askShown = model.opened && model.askOpen
            val rtl = LocalLayoutDirection.current.startsOnRight
            val verticalHinge = if (hinged) hinges.firstOrNull { it.height >= it.width }?.let { it.left until it.right } else null
            val (editorPane, panelPane) = SlidesLayout.hingePanes(rtl && verticalHinge != null, askShown && verticalHinge != null)
            val configuration = LocalConfiguration.current
            val askPlacement = EditorChatPanelPlacement.resolve(configuration.screenWidthDp.toFloat(), configuration.screenHeightDp.toFloat(), null)
            // Aa beside the canvas and the panel never sit side by side: the latest one opened stays, the panel's chat with it.
            LaunchedEffect(formatOpen) { if (formatOpen && chrome.formatBeside && model.askOpen) model.hideAsk() }
            LaunchedEffect(model.askOpen) { if (model.askOpen && chrome.formatBeside && formatOpen) formatOpen = false }
            // Phones (the editors' shared shell): the ribbon's tabs at the bottom. Format, Design and Animate open Aa on
            // their tab (beside a hinge, the second pane's format panel, which is always there); Insert the + grid or panel.
            val toolBar: @Composable () -> Unit = {
                val current = model.state.optJSONObject("document")?.optJSONObject("selection")?.optInt("slide") ?: 0
                val styleTab = formatTab == SlidesFormatTab.DESIGN || formatTab == SlidesFormatTab.ANIMATE
                val aaShown = formatOpen || (hinged && !insertOpen)
                fun format(tab: SlidesFormatTab) { formatTab = tab; insertOpen = false; if (!hinged) formatOpen = true }
                OfficeToolBar(listOf(
                    OfficeToolBarItem(Icons.Outlined.TextFormat, stringResource(R.string.deck_format), "slides.editor.format",
                        selected = aaShown && !styleTab) {
                        if (formatOpen && !styleTab) formatOpen = false else format(if (styleTab) model.selectionFormat.phoneTab else formatTab)
                    },
                    OfficeToolBarItem(Icons.Outlined.Add, stringResource(R.string.office_format_insert), "slides.editor.insert",
                        selected = insertOpen, enabled = !model.busy) { formatOpen = false; insertOpen = true },
                    OfficeToolBarItem(Icons.Outlined.Palette, stringResource(R.string.deck_ribbon_tab_design), "slides.tool.design",
                        selected = aaShown && formatTab == SlidesFormatTab.DESIGN) { format(SlidesFormatTab.DESIGN) },
                    OfficeToolBarItem(Icons.Outlined.MotionPhotosOn, stringResource(R.string.deck_ribbon_tab_animate), "slides.tool.animate",
                        selected = aaShown && formatTab == SlidesFormatTab.ANIMATE) { format(SlidesFormatTab.ANIMATE) },
                    OfficeToolBarItem(Icons.Filled.PlayArrow, stringResource(R.string.deck_play), "slides.tool.play",
                        enabled = !model.busy) { model.show("start", from = current) },
                ))
            }
            if (hinged) {
                regions.forEachIndexed { index, region ->
                    val regionWidth = with(density) { region.width.toDp() }
                    val regionHeight = with(density) { region.height.toDp() }
                    val place = Modifier.physicalPosition { IntOffset(region.left,region.top) }.size(regionWidth,regionHeight).background(MaterialTheme.colorScheme.background)
                    if (index == panelPane) Box(place) { SlidesAskPanelView(model, verticalHinge, openAISettings) }
                    else Box(place) {
                        Column(Modifier.fillMaxSize().safeDrawingPadding().imePadding()) {
                            if (index == editorPane) {
                                actions(chrome)
                                model.error?.let { message -> SlidesErrorBanner(message) { model.error = null } }
                                DeckMainView(model,Modifier.weight(1f).background(slidesSurround()).testTag("slides.canvas"),onCanvasTouch = { runCatching { keys.requestFocus() } })
                                if (!chrome.wide) toolBar()
                            } else {
                                SlidesRail(model,false)
                                if (insertOpen && !chrome.wide) SlidesInsertPanel(model,{ insertOpen = false },Modifier.weight(1f).fillMaxWidth())
                                else SlidesFormatPanel(model,formatTab,{ formatTab = it },{},Modifier.weight(1f).fillMaxWidth(),showClose = false)
                            }
                        }
                        // A horizontal (tabletop) hinge: the phone's sheet over the second pane.
                        if (askShown && verticalHinge == null && index != editorPane) {
                            SlidesAskPanelView(model, null, openAISettings, windowSize = androidx.compose.ui.unit.DpSize(regionWidth, regionHeight))
                        }
                    }
                }
            } else {
                // Hinge and safe regions are physical window rects; offset would mirror them in RTL.
                Box(Modifier.physicalPosition { IntOffset(safe.left,safe.top) }.size(with(density) { safe.width.toDp() },with(density) { safe.height.toDp() })) {
                    Column(Modifier.fillMaxSize().background(MaterialTheme.colorScheme.background).statusBarsPadding().navigationBarsPadding().imePadding()) {
                        when {
                            model.opened -> {
                                actions(chrome)
                                model.error?.let { message -> SlidesErrorBanner(message) { model.error = null } }
                                val side = (askPlacement as? EditorChatPanelPlacement.Side)?.takeIf { askShown }
                                Box(Modifier.weight(1f).fillMaxWidth()) {
                                    DeckEditor(model,chrome,formatOpen,formatTab,{ formatTab = it }, onCanvasTouch = { runCatching { keys.requestFocus() } },
                                        modifier = Modifier.padding(end = side?.widthDp?.dp ?: 0.dp)) { formatOpen = false }
                                    if (askShown) SlidesAskPanelView(model, null, openAISettings)
                                }
                                // Phones (the editors' shared shell): the ribbon's tabs at the bottom, hidden under Ask Senko.
                                if (!chrome.wide && !askShown) toolBar()
                            }
                            // The open (or the first listing) is still in flight, or the screen is closing: no unavailable flash.
                            closing || !loaded || model.busy -> Box(Modifier.fillMaxSize(),contentAlignment = Alignment.Center) { SenkoSpinner() }
                            else -> SlidesUnavailable(model.error,onDone = { closing = true; close() })
                        }
                    }
                }
            }
            // Phones: Aa and + as sheets over the canvas; each hands its requests to the router only once it has gone.
            if (model.opened && formatSheetWanted) SlidesFormatSheet(model,formatTab,{ formatTab = it }) { formatOpen = false }
            if (model.opened && insertOpen && !chrome.wide && !hinged) SlidesInsertGrid(model) { insertOpen = false }
            // The text and table editors wait for the Aa sheet to go (one presentation at a time).
            if (model.tableEditing && !formatSheetWanted) DeckTableEditor(model)
            if (model.textEditing && !model.tableEditing && !formatSheetWanted) DeckTextEditor(model)
            // Take the keys back when the editor opens and whenever something presented over it closes (the side panel
            // and the hinge's pane are not over it).
            val overlaid = formatSheetWanted || (insertOpen && !hinged) || renaming || showingInfo || confirmingDelete || model.textEditing ||
                model.tableEditing || model.presenting || model.showingPreferences || model.showingAbout || model.exportOptions
            LaunchedEffect(model.opened, overlaid) { if (model.opened && !overlaid) runCatching { keys.requestFocus() } }
        }
    }
    if(model.showingPreferences) DeckPreferences(model)
    if(model.showingAbout) DeckAbout(model)
    if(model.rehearsalTimings.isNotEmpty()) DeckAlertDialog({ model.rehearsalTimings = emptyList() },stringResource(R.string.deck_rehearsal_title),stringResource(R.string.deck_rehearsal_message),listOf(
        SenkoDialogAction(stringResource(R.string.deck_rehearsal_discard),Icons.Outlined.Delete) { model.rehearsalTimings = emptyList() },
        SenkoDialogAction(stringResource(R.string.deck_rehearsal_keep),Icons.Outlined.Timer,SenkoActionKind.Primary,onClick = model::saveRehearsal)))
    if(model.exportOptions) DeckExportOptions(model)
    if(model.presenting) DeckShowView(model)
    if (renaming) model.project?.let { project ->
        var text by androidx.compose.runtime.saveable.rememberSaveable(stateSaver = androidx.compose.ui.text.input.TextFieldValue.Saver) { mutableStateOf(androidx.compose.ui.text.input.TextFieldValue(model.title,androidx.compose.ui.text.TextRange(0,model.title.length))) }
        val focus = remember { androidx.compose.ui.focus.FocusRequester() }
        LaunchedEffect(Unit) { focus.requestFocus() }
        var problem by remember { mutableStateOf<String?>(null) }
        var saving by remember { mutableStateOf(false) }
        val blank = stringResource(R.string.deck_name_required)
        // The rename is a model task: wait for it, then close on success or show its refusal in the field.
        LaunchedEffect(saving) {
            if (saving) {
                snapshotFlow { model.busy }.first { !it }
                val failure = model.error
                if (failure == null) renaming = false else { problem = failure; model.error = null; saving = false }
            }
        }
        val title = stringResource(R.string.deck_rename_title)
        DeckAlertDialog({ if (!saving) renaming = false },title,null,listOf(
            SenkoDialogAction(stringResource(R.string.deck_cancel),Icons.Outlined.Close,enabled = !saving) { renaming = false },
            SenkoDialogAction(stringResource(R.string.deck_save),Icons.Outlined.Check,SenkoActionKind.Primary,enabled = !saving,tag = "slides.rename.save") {
                if (text.text.trim().isEmpty()) problem = blank
                else if (!model.busy) { saving = true; model.rename(project,text.text) }
            })) {
            SenkoField(title,text,{ text = it; problem = null },isError = problem != null,supportingText = problem?.let { slidesMessage(it) },
                testTag = "slides.rename.field",modifier = Modifier.focusRequester(focus))
        }
    }
    if (confirmingDelete) model.project?.let { project ->
        DeckAlertDialog({ confirmingDelete = false },stringResource(R.string.deck_delete_title),stringResource(R.string.deck_delete_message),listOf(
            SenkoDialogAction(stringResource(R.string.deck_cancel),Icons.Outlined.Close) { confirmingDelete = false },
            SenkoDialogAction(stringResource(R.string.office_delete),Icons.Outlined.Delete,SenkoActionKind.Destructive,enabled = !model.busy,tag = "slides.delete.confirm") {
                // model.delete starts synchronously, so nothing can make it drop silently; the button is disabled while busy.
                closing = true
                confirmingDelete = false
                model.delete(project)
                scope.launch {
                    snapshotFlow { model.busy }.first { !it }
                    // Close only when the file is gone; a failed delete keeps its error visible instead.
                    if (model.error == null && model.projects.none { it.id == project.id }) close() else closing = false
                }
            }))
    }
    if (showingInfo) model.project?.let { project -> SlidesInfoDialog(model,project) { showingInfo = false } }
}

/** Presentation Info (Docs' Document Info pattern): the deck's name as the title, then slides, last change and size. */
// style: exception (Style composition: composes the hinge-safe Style dialog and its Done action; draws no control look of its own)
@Composable private fun SlidesInfoDialog(model: DeckModel, project: DeckModel.Project, dismiss: () -> Unit) {
    val context = LocalContext.current
    val slides = model.state.optJSONObject("document")?.optJSONArray("slides")?.length() ?: 0
    DeckAlertDialog(dismiss,model.title,null,listOf(SenkoDialogAction(stringResource(R.string.office_done),Icons.Outlined.Check,SenkoActionKind.Primary,onClick = dismiss))) {
        Column(Modifier.testTag("slides.editor.info.dialog"),verticalArrangement = Arrangement.spacedBy(SenkoSpace.s10)) {
            InfoRow(R.string.deck_info_slides,slides.toString())
            InfoRow(R.string.deck_info_modified,java.text.DateFormat.getDateTimeInstance(java.text.DateFormat.MEDIUM,java.text.DateFormat.SHORT).format(java.util.Date(project.file.lastModified())))
            InfoRow(R.string.deck_info_size,android.text.format.Formatter.formatShortFileSize(context,project.file.length()))
        }
    }
}

@Composable
private fun InfoRow(label: Int, value: String) {
    Row(Modifier.fillMaxWidth(),horizontalArrangement = Arrangement.spacedBy(SenkoSpace.s10)) {
        Text(stringResource(label),color = MaterialTheme.colorScheme.onSurface,style = SenkoType.body,modifier = Modifier.weight(1f).padding(end = SenkoSpace.s6))
        Text(value,color = MaterialTheme.colorScheme.onSurfaceVariant,style = SenkoType.body,textAlign = androidx.compose.ui.text.style.TextAlign.End)
    }
}

/** Shown when no presentation is open and none is opening: it was deleted or renamed in Documents. */
@Composable
private fun SlidesUnavailable(failure: String?, onDone: () -> Unit) {
    SenkoEmptyState(stringResource(R.string.deck_unavailable_title),stringResource(R.string.deck_unavailable_message),Icons.Outlined.HideSource,
        Modifier.testTag("slides.editor.unavailable")) {
        failure?.let { Text(slidesMessage(it),color = MaterialTheme.colorScheme.error,style = SenkoType.body) }
        SenkoActionButton(stringResource(R.string.office_done),Icons.Outlined.Check,onDone,SenkoActionKind.Primary,modifier = Modifier.testTag("slides.editor.unavailable.done"))
    }
}

/**
 * A Style banner over the editor: the localized lead line, then the message (a boundary message in the app language, the
 * engine's own text as it is: slidesMessage) on the lines under it, and a ✕. More Tools shows it too, tagged
 * `slides.moretools.error`.
 */
// style: exception (Style composition: composes SenkoBanner and SenkoIconButton; draws no control look of its own)
@Composable internal fun SlidesErrorBanner(message: String, tag: String = "slides.editor.error", dismiss: () -> Unit) {
    Box(Modifier.padding(horizontal = SenkoSpace.s16,vertical = SenkoSpace.s8)) {
        SenkoBanner(stringResource(R.string.deck_error_lead) + "\n" + slidesMessage(message),
            { Icon(Icons.Outlined.WarningAmber,null,Modifier.size(SenkoIconSize.control)) },tag,wrapLines = Int.MAX_VALUE) {
            SenkoIconButton(Icons.Outlined.Close,stringResource(R.string.deck_dismiss),dismiss,selected = null,modifier = Modifier.hand().testTag("$tag.dismiss"))
        }
    }
}

/**
 * The canvas row: the rail (wide or short windows), the canvas over the strip (phones), and in phone landscape the
 * Aa side panel beside them while Format is open ([SlidesLayout.Chrome.formatBeside]). Nothing covers the canvas, so
 * the panel stays up while its Edit Text / Edit Cells editors run (iOS: the 320 panel stays).
 */
@Composable
private fun DeckEditor(
    model: DeckModel, chrome: SlidesLayout.Chrome, formatOpen: Boolean, formatTab: SlidesFormatTab, onFormatTab: (SlidesFormatTab) -> Unit,
    /** A touch on the slide: the editor root takes the keys back (from the notes field, say). */
    onCanvasTouch: () -> Unit,
    /** Room left for Ask Senko's side panel on the trailing edge. */
    modifier: Modifier = Modifier,
    onCloseFormat: () -> Unit,
) {
    Row(modifier.fillMaxSize()) {
        if (chrome.rail) SlidesRail(model,true)
        Column(Modifier.weight(1f)) {
            DeckMainView(model,Modifier.weight(1f).background(slidesSurround()).testTag("slides.canvas"),onCanvasTouch = onCanvasTouch)
            if (chrome.strip) {
                // Under the phone's Ask card the strip goes, but keeps its room, so the slide doesn't resize (S4 #16, fix round 1).
                val shown = SlidesLayout.showsStrip(chrome, model.askOpen)
                Box(Modifier.slidesStripVisibility(shown)) { SlidesRail(model,false) }
            }
        }
        if (chrome.formatBeside && formatOpen) {
            VerticalDivider()
            SlidesFormatPanel(model,formatTab,onFormatTab,onCloseFormat,Modifier.width(chrome.inspectorWidth.dp).fillMaxHeight())
        }
    }
}

/**
 * The phone strip under Ask Senko's card (S4 #16): hidden, it keeps its room but takes no touches, no TalkBack and no
 * keyboard focus (fix round 2: Tab and the D-pad pass it by). iOS twin: SlidesStripVisibility.
 */
internal fun Modifier.slidesStripVisibility(shown: Boolean): Modifier = if (shown) this else this.alpha(0f).clearAndSetSemantics {}
    .pointerInput(Unit) {
        awaitPointerEventScope { while (true) awaitPointerEvent(androidx.compose.ui.input.pointer.PointerEventPass.Initial).changes.forEach { it.consume() } }
    }
    .focusProperties { canFocus = false; onEnter = { cancelFocusChange() } }.focusGroup()

/** The canvas surround (spec §3.4): the theme's `raised` (surfaceContainerHigh), so the page and the strip/rail read apart. */
@Composable
internal fun slidesSurround(): androidx.compose.ui.graphics.Color = MaterialTheme.colorScheme.surfaceContainerHigh

/** The activity behind [this] context (the editor's window), or null. */
private tailrec fun android.content.Context.findActivity(): android.app.Activity? = when (this) {
    is android.app.Activity -> this
    is android.content.ContextWrapper -> baseContext.findActivity()
    else -> null
}

/**
 * Ask Senko's panel on the open deck (phase 3): the shared chat panel on the deck's own chat, its ids under `slides.ask`.
 * [verticalHinge] (window px) puts it beyond the hinge; [windowSize] is the size it plans for (the window's by default).
 * Its close (or the app going to the background) tells the model the panel went.
 */
@Composable
private fun SlidesAskPanelView(model: DeckModel, verticalHinge: IntRange?, openSettings: () -> Unit, windowSize: androidx.compose.ui.unit.DpSize? = null) {
    val app = LocalContext.current.applicationContext as? com.usesenko.app.SenkoApp
    val session = model.askPanel.session
    val host = model.askPanel.host
    val chats = app?.chatRepositoryOrNull
    val providers = app?.providerRepositoryOrNull
    if (session == null || host == null || app == null || chats == null || providers == null) {
        // Nothing to show (no chat store, safe mode): the panel counts as closed, so Back isn't swallowed by it.
        LaunchedEffect(Unit) { model.askPanel.closed() }
        return
    }
    val vm by session.vm.collectAsState()
    LaunchedEffect(vm) { vm?.let(model::prepareAskChat) }
    EditorChatPanel(
        session = session, state = host.state, idPrefix = "slides.ask", chatRepository = chats, providerRepository = providers,
        memoryRepository = runCatching { app.memoryRepository }.getOrNull(), skillRepository = app.skillRepositoryOrNull,
        mcpRepository = runCatching { app.mcpRepository }.getOrNull(),
        onClose = { model.askPanel.closed() }, verticalHinge = verticalHinge, windowSize = windowSize, onOpenSettings = openSettings,
        onMinimize = { model.minimizeAsk() },
    )
}
