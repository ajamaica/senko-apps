package com.usesenko.app.decks

import android.content.Intent
import androidx.activity.compose.BackHandler
import androidx.compose.foundation.*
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
import com.usesenko.app.decks.office.SlidesFormatTab
import com.usesenko.app.decks.office.SlidesRibbon
import com.usesenko.app.decks.office.SlidesRouterHost
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.Check
import androidx.compose.material.icons.outlined.Close
import androidx.compose.material.icons.outlined.Delete
import androidx.compose.material.icons.outlined.Timer
import com.usesenko.app.ui.components.SenkoActionButton
import com.usesenko.app.ui.components.SenkoActionKind
import com.usesenko.app.ui.components.SenkoBanner
import com.usesenko.app.ui.components.SenkoDialogAction
import com.usesenko.app.ui.components.SenkoEmptyState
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
import androidx.compose.ui.platform.LocalLayoutDirection
import com.usesenko.app.ui.direction.physicalPosition
import androidx.compose.material.icons.outlined.ContentCopy
import androidx.compose.ui.platform.LocalWindowInfo
import com.usesenko.app.decks.office.SlidesPanel
import com.usesenko.app.decks.office.formatTabs
import com.usesenko.app.office.shell.OfficeShell
import com.usesenko.app.office.shell.OfficeShellRules
import com.usesenko.app.office.shell.OfficeToolPanel
import com.usesenko.app.office.shell.OfficeTools
import com.usesenko.app.office.shell.rememberOfficeAskPlace
import com.usesenko.app.ui.components.SenkoPassingNoteHost
import com.usesenko.app.ui.components.rememberSenkoPassingNoteState
import com.usesenko.app.ui.editor.panel.EditorChatSheetMetrics
import com.usesenko.app.ui.shell.holdsPlace
import com.usesenko.app.ui.shell.ShellAsk
import com.usesenko.app.ui.shell.ShellIds
import com.usesenko.app.ui.shell.ShellTopForm
import com.usesenko.app.ui.shell.rememberShellMenuState
import com.usesenko.app.ui.theme.SenkoBorder
import com.usesenko.app.ui.theme.SenkoMotion

@OptIn(ExperimentalLayoutApi::class)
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
    var confirmingDelete by rememberSaveable { mutableStateOf(false) }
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
    val menuState = rememberShellMenuState()
    val viewport = rememberSlideViewport()
    /** The open tool group ([SlidesGroup]), kept through a fold, an unfold and a rotation. */
    var openGroup by rememberSaveable { mutableStateOf<String?>(null) }
    // The ribbon's tab and Format's own tab carry over when the window turns wide and back (iOS: @SceneStorage).
    var ribbonTab by rememberSaveable { mutableStateOf(SlideRibbon.Tab.HOME) }
    var formatTab by rememberSaveable { mutableStateOf(SlidesFormatTab.TEXT) }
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
            // A fold's hinge splits the window: the first pane has the bar, the canvas and the dock (or the ribbon when it is
            // wide), the second the strip and the tool panel (plan ruling 10; nothing spans the hinge).
            val hinged = model.opened && hinges.isNotEmpty() && regions.size == 2 && regions.all { with(density) { it.width.toDp() } >= 300.dp && with(density) { it.height.toDp() } >= 180.dp }
            val safe = DeckLayout.safeRegion(with(density) { maxWidth.roundToPx() },with(density) { maxHeight.roundToPx() },hinges)
            val chrome = if (hinged) SlidesLayout.chrome(with(density) { regions[0].width.toDp() }.value.toDouble(),with(density) { regions[0].height.toDp() }.value.toDouble())
                else SlidesLayout.chrome(with(density) { safe.width.toDp() }.value.toDouble(),with(density) { safe.height.toDp() }.value.toDouble())
            val form = if (chrome.wide) ShellTopForm.Wide else ShellTopForm.Phone
            val width = with(density) { (if (hinged) regions[0] else safe).width.toDp() }.value.toDouble()
            /** The panel lies over the canvas: what its tools open waits for it to go. */
            val panelCovers = !hinged && OfficeShellRules.panelPlace(form, width) == OfficeShellRules.PanelPlace.Sheet
            fun openTools(group: String?) {
                // Into the ribbon with the panel open: the ribbon takes its place, on the same tools.
                if (group == null && chrome.wide) openGroup?.let { ribbonTab = SlidesGroup.ribbonTab(it, formatTab) }
                openGroup = group
            }
            // Out of the ribbon: Format's next opening is on the ribbon's tab.
            var wasWide by remember { mutableStateOf(chrome.wide) }
            LaunchedEffect(chrome.wide) {
                if (wasWide && !chrome.wide) SlidesFormatTab.carrying(ribbonTab)?.let { formatTab = it }
                wasWide = chrome.wide
            }
            // The second pane always shows a group; flattened again, no panel opens by itself.
            var wasHinged by remember { mutableStateOf(hinged) }
            LaunchedEffect(hinged) {
                if (wasHinged && !hinged) openGroup = null
                wasHinged = hinged
            }
            // Format opens on the kept tab while the selection has it (Review Focus 2), else on the selection's own.
            LaunchedEffect(openGroup) {
                val format = model.selectionFormat
                if (openGroup == SlidesGroup.FORMAT && (format.editingText || formatTab !in format.formatTabs)) formatTab = format.phoneTab
            }
            // The engine's "pane" request: Home on the ribbon, else Format.
            var seenRequests by remember { mutableIntStateOf(model.formatRequests) }
            LaunchedEffect(model.formatRequests) {
                if (model.formatRequests == seenRequests) return@LaunchedEffect
                seenRequests = model.formatRequests
                if (chrome.wide) ribbonTab = SlideRibbon.Tab.HOME
                if (!chrome.wide || hinged) { formatTab = model.selectionFormat.phoneTab; openGroup = SlidesGroup.FORMAT }
            }
            val askShown = model.opened && model.askOpen
            // The notes have the keyboard (a dialog is a window of its own, with a keyboard of its own), or an editor is up.
            val typing = WindowInsets.isImeVisible && LocalWindowInfo.current.isWindowFocused
            val isEditingText = (typing && !askShown) || model.textEditing || model.tableEditing
            val commands = slidesCommands(model, leave)
            val groups = slidesToolGroups(model)
            val ask = rememberOfficeAskPlace(askShown && !hinged, hinge = null)
            val shell: @Composable (@Composable BoxScope.() -> Unit, @Composable BoxScope.() -> Unit) -> Unit = { over, canvas ->
                OfficeShell(
                    form = form,
                    document = slidesDocument(model),
                    commands = commands,
                    menu = model.shellMenu(context, viewport, router) { confirmingDelete = true },
                    menuState = menuState,
                    tools = OfficeTools(groups, openGroup, ::openTools, elsewhere = hinged) { group ->
                        SlidesPanel(model, group, formatTab, { formatTab = it }, if (panelCovers) ({ openTools(null) }) else null)
                    },
                    action = model.shellAction(context),
                    isEditingText = isEditingText,
                    beside = ask.beside,
                    overBar = ask.isSheet && typing && maxHeight.value < EditorChatSheetMetrics.SHORT_WINDOW_HEIGHT,
                    ribbon = { SlidesRibbon(model, ribbonTab, { ribbonTab = it }) { ShellAsk(commands, ShellIds.office.ask, labelled = true) } },
                    topStrip = model.error?.let { message -> { SlidesErrorBanner(message) { model.error = null } } },
                    over = over,
                ) {
                    canvas()
                    val notes = rememberSenkoPassingNoteState()
                    model.copied?.let { name ->
                        val text = stringResource(R.string.office_saved_copy, name)
                        LaunchedEffect(name) {
                            notes.show(text, Icons.Outlined.ContentCopy, SenkoMotion.TOAST_LONG.toLong())
                            model.copied = null
                        }
                    }
                    // At the canvas's top while a panel covers its foot.
                    SenkoPassingNoteHost(notes, Modifier.align(if (openGroup != null || askShown) Alignment.TopCenter else Alignment.BottomCenter)
                        .padding(SenkoSpace.s16).testTag("office.editor.note"))
                }
            }
            val onCanvasTouch: () -> Unit = { runCatching { keys.requestFocus() } }
            if (hinged) {
                // Ask Senko's panel beyond a vertical hinge takes the second pane in place of the strip and the tools (panes in
                // reading order: the editor keeps the reading-start pane, open or not, so the canvas never moves).
                val rtl = LocalLayoutDirection.current.startsOnRight
                val verticalHinge = hinges.firstOrNull { it.height >= it.width }?.let { it.left until it.right }
                val (editorPane, panelPane) = SlidesLayout.hingePanes(rtl && verticalHinge != null, askShown && verticalHinge != null)
                regions.forEachIndexed { index, region ->
                    val regionWidth = with(density) { region.width.toDp() }
                    val regionHeight = with(density) { region.height.toDp() }
                    val place = Modifier.physicalPosition { IntOffset(region.left,region.top) }.size(regionWidth,regionHeight).background(MaterialTheme.colorScheme.background)
                    if (index == panelPane) Box(place) { SlidesAskPanelView(model, verticalHinge, openAISettings) }
                    else if (index == editorPane) Box(place) {
                        shell({}) { DeckMainView(model,Modifier.fillMaxSize().background(slidesSurround()).testTag("slides.canvas"),viewport,onCanvasTouch) }
                    } else Box(place) {
                        Column(Modifier.fillMaxSize().safeDrawingPadding().imePadding()) {
                            SlidesRail(model,false)
                            HorizontalDivider(thickness = SenkoBorder.regular,color = MaterialTheme.colorScheme.outlineVariant)
                            OfficeToolPanel(groups, openGroup ?: SlidesGroup.FORMAT, ::openTools, Modifier.weight(1f).padding(top = SenkoSpace.s8).testTag("office.panel"), closes = false) { group ->
                                // Insert gives the pane back to Format once it has inserted something.
                                SlidesPanel(model, group, formatTab, { formatTab = it }, if (group == SlidesGroup.INSERT) ({ openTools(null) }) else null)
                            }
                        }
                        // A horizontal (tabletop) hinge: the phone's sheet over the second pane.
                        if (askShown && verticalHinge == null) {
                            SlidesAskPanelView(model, null, openAISettings, windowSize = androidx.compose.ui.unit.DpSize(regionWidth, regionHeight))
                        }
                    }
                }
            } else {
                // Hinge and safe regions are physical window rects; offset would mirror them in RTL.
                Box(Modifier.physicalPosition { IntOffset(safe.left,safe.top) }.size(with(density) { safe.width.toDp() },with(density) { safe.height.toDp() })
                    .background(MaterialTheme.colorScheme.background)) {
                    when {
                        model.opened -> shell({ if (askShown) SlidesAskPanelView(model, null, openAISettings) }) { DeckEditor(model,chrome,viewport,onCanvasTouch) }
                        // The open (or the first listing) is still in flight, or the screen is closing: no unavailable flash.
                        closing || !loaded || model.busy -> Box(Modifier.fillMaxSize(),contentAlignment = Alignment.Center) { SenkoSpinner() }
                        else -> Box(Modifier.fillMaxSize().safeDrawingPadding()) { SlidesUnavailable(model.error,onDone = { closing = true; close() }) }
                    }
                }
            }
            if (model.tableEditing) DeckTableEditor(model)
            if (model.textEditing && !model.tableEditing) DeckTextEditor(model)
            // Take the keys back when the editor opens and whenever something presented over it closes.
            val overlaid = menuState.open || confirmingDelete || model.textEditing || model.tableEditing || model.presenting ||
                model.showingPreferences || model.showingAbout || model.exportOptions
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
 * The shell's canvas: the rail beside the slide (wide or short windows), or the slide over the strip (phones). Nothing
 * covers the strip's room, so the slide keeps its size under Ask Senko's panel.
 */
@Composable
private fun DeckEditor(
    model: DeckModel, chrome: SlidesLayout.Chrome, viewport: SlideViewport,
    /** A touch on the slide: the editor root takes the keys back (from the notes field, say). */
    onCanvasTouch: () -> Unit,
) {
    Row(Modifier.fillMaxSize()) {
        if (chrome.rail) SlidesRail(model,true)
        Column(Modifier.weight(1f)) {
            DeckMainView(model,Modifier.weight(1f).background(slidesSurround()).testTag("slides.canvas"),viewport,onCanvasTouch)
            if (chrome.strip) {
                // Under the phone's Ask card the strip goes, but keeps its room, so the slide doesn't resize (S4 #16, fix round 1).
                Box(Modifier.holdsPlace(SlidesLayout.showsStrip(chrome, model.askOpen))) { SlidesRail(model,false) }
            }
        }
    }
}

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
