package com.usesenko.app.videos

import androidx.activity.compose.BackHandler
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.displayCutout
import androidx.compose.foundation.layout.displayCutoutPadding
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.ime
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.navigationBars
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.systemBars
import androidx.compose.foundation.layout.systemBarsPadding
import androidx.compose.foundation.layout.union
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.Close
import androidx.compose.material.icons.outlined.ContentCopy
import androidx.compose.material.icons.outlined.IosShare
import androidx.compose.material.icons.outlined.PhotoLibrary
import androidx.compose.material.icons.outlined.SaveAlt
import androidx.compose.material3.BottomSheetDefaults
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.ModalBottomSheet
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.key
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.layout.boundsInRoot
import androidx.compose.ui.layout.onGloballyPositioned
import androidx.compose.ui.layout.positionInRoot
import androidx.compose.ui.layout.positionInWindow
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalLayoutDirection
import androidx.compose.ui.platform.LocalView
import androidx.compose.ui.platform.LocalWindowInfo
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.isTraversalGroup
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.IntOffset
import androidx.compose.ui.unit.dp
import com.usesenko.app.R
import com.usesenko.app.images.ImagesFold
import com.usesenko.app.images.ImagesLayout
import com.usesenko.app.ui.components.SenkoActionKind
import com.usesenko.app.ui.components.SenkoDialog
import com.usesenko.app.ui.components.SenkoDialogAction
import com.usesenko.app.ui.components.SenkoPassingNoteHost
import com.usesenko.app.ui.components.SenkoStageBar
import com.usesenko.app.ui.components.rememberSenkoPassingNoteState
import com.usesenko.app.ui.direction.physicalPosition
import com.usesenko.app.ui.direction.startsOnRight
import com.usesenko.app.ui.editor.EditorPanelHeader
import com.usesenko.app.ui.editor.panel.EditorChatPanelPlacement
import com.usesenko.app.ui.editor.panel.rememberVerticalHinge
import com.usesenko.app.ui.shell.ShellMetrics
import com.usesenko.app.ui.shell.holdsPlace
import com.usesenko.app.ui.shell.rememberShellMenuState
import com.usesenko.app.ui.shell.studio.StudioPanel
import com.usesenko.app.ui.shell.studio.StudioPanelApply
import com.usesenko.app.ui.shell.studio.StudioPanelHeader
import com.usesenko.app.ui.shell.studio.StudioPanelRoom
import com.usesenko.app.ui.shell.studio.StudioShell
import com.usesenko.app.ui.shell.studio.StudioSizes
import com.usesenko.app.ui.shell.studio.StudioTools
import com.usesenko.app.ui.theme.SenkoMotion
import com.usesenko.app.ui.theme.SenkoSpace
import kotlin.math.roundToInt

/** The pickers the editor opens: the screen holds their launchers, so an answer lands whatever the editor shows by then. */
internal class VideosPickers(val photos: () -> Unit, val files: () -> Unit, val audio: () -> Unit, val record: () -> Unit,
                             val timeline: () -> Unit, val relink: (Long, Boolean) -> Unit)

/**
 * The open project in the Studio app shell, and where the shell sits in the window: under the system bars, over the software
 * keyboard, and beside Ask Senko's panel (its side column, or the pane beyond a vertical hinge). A phone's panel is a sheet
 * in the shell, under its bar.
 */
@Composable
internal fun VideosEditor(model: VideosModel, folds: List<ImagesFold>, pickers: VideosPickers) {
    val density = LocalDensity.current
    val direction = LocalLayoutDirection.current
    val rtl = direction.startsOnRight
    val window = LocalWindowInfo.current.containerSize
    val configuration = LocalConfiguration.current
    val hinge = rememberVerticalHinge()
    val askShown = model.askOpen
    val placement = EditorChatPanelPlacement.resolve(configuration.screenWidthDp.toFloat(), configuration.screenHeightDp.toFloat(), hinge,
        LocalView.current.rootView.width, rtl)
    val bars = WindowInsets.systemBars.union(WindowInsets.displayCutout)
    val safe = ImagesLayout.Rect(bars.getLeft(density, direction), bars.getTop(density), bars.getRight(density, direction), bars.getBottom(density))
    var origin by remember { mutableStateOf(IntOffset.Zero) }
    // While Ask Senko's panel is open only the panel avoids the keyboard, as in every editor.
    val imePx = if (askShown) 0 else WindowInsets.ime.getBottom(density)
    BoxWithConstraints(Modifier.fillMaxSize().then(if (askShown) Modifier else Modifier.imePadding())
        .onGloballyPositioned { coordinates -> coordinates.positionInWindow().let { IntOffset(it.x.roundToInt(), it.y.roundToInt()) }.let { if (it != origin) origin = it } }) {
        val width = with(density) { maxWidth.roundToPx() }
        val height = with(density) { maxHeight.roundToPx() }
        /** What the panel takes from the editor's trailing edge. */
        val askPx = when {
            !askShown -> 0
            placement is EditorChatPanelPlacement.Side -> with(density) { placement.widthDp.dp.roundToPx() } + if (rtl) safe.left else safe.right
            placement is EditorChatPanelPlacement.BeyondHinge && hinge != null -> if (rtl) hinge.last + 1 - origin.x else origin.x + width - hinge.first
            else -> 0
        }.coerceIn(0, width)
        // The editor's pane, in window pixels, and what it reaches of the window's insets: none at an edge the panel makes.
        val pane = ImagesLayout.Rect(origin.x + if (rtl) askPx else 0, origin.y, origin.x + width - if (rtl) 0 else askPx, origin.y + height)
        val left = (safe.left - pane.left).coerceAtLeast(0)
        val top = (safe.top - pane.top).coerceAtLeast(0)
        val right = (safe.right - (window.width - pane.right)).coerceAtLeast(0)
        val bottom = (safe.bottom - (window.height - pane.bottom)).coerceAtLeast(0)
        fun dp(px: Int) = px / density.density
        // A half-open fold's crease across the room under the bar, the keyboard's share of it counted in.
        val barFoot = top + with(density) { ShellMetrics.bar.roundToPx() }
        val keyboard = (imePx - safe.bottom).coerceAtLeast(0)
        val area = ImagesLayout.Rect(pane.left, pane.top + barFoot, pane.right, maxOf(pane.top + barFoot, pane.bottom - bottom))
        val crease = VideosLayout.crease(folds, area, area.height + keyboard, density.density, VideosLayout.tabletopAnyWindow)?.plus(dp(barFoot))
        val layout = VideosShellLayout(width = dp(pane.width - left - right), height = dp(height), top = dp(top), bottom = dp(bottom), keyboard = dp(keyboard),
            keyboardUp = dp(keyboard) > 1f, crease = crease, fontScale = density.fontScale)
        // The pane is a physical window rect; offset would mirror it in RTL.
        Box(Modifier.physicalPosition { IntOffset(pane.left - origin.x, 0) }.size(with(density) { pane.width.toDp() }, maxHeight)) {
            EditorShell(model, layout, PaddingValues.Absolute(dp(left).dp, dp(top).dp, dp(right).dp, dp(bottom).dp),
                askSheet = askShown && placement == EditorChatPanelPlacement.Sheet, foot = pane.bottom - bottom, pickers = pickers)
        }
        if (askShown && placement != EditorChatPanelPlacement.Sheet) Box(Modifier.fillMaxSize().systemBarsPadding().displayCutoutPadding()) {
            VideosAskPanelView(model, hinge.takeIf { placement is EditorChatPanelPlacement.BeyondHinge })
        }
    }
}

/**
 * The editor in the shell's slots, in the form [layout] picks. [askSheet]: Ask Senko's panel is a sheet over the shell;
 * [foot]: where the shell's zones end, in window pixels (landscape's transport stays above the collapsed sheet).
 *
 * A command's form is drawn once, by [VideoFormHost] over the empty place its panel holds, so it keeps its values, typing and
 * eyedropper when the window folds or turns. The Clip panel and Editing tools keep nothing of their own (it is the model's),
 * so they are drawn where they show.
 */
@Composable
private fun EditorShell(model: VideosModel, layout: VideosShellLayout, insets: PaddingValues, askSheet: Boolean, foot: Int, pickers: VideosPickers) {
    val context = LocalContext.current
    val mode = layout.mode
    val wide = mode == VideosLayoutMode.WIDE
    val landscape = mode == VideosLayoutMode.LANDSCAPE
    val menuState = rememberShellMenuState()
    var history by rememberSaveable { mutableStateOf(false) }
    var deleting by rememberSaveable { mutableStateOf(false) }
    var exporting by rememberSaveable { mutableStateOf<VideoShareFormat?>(null) }
    LaunchedEffect(mode) {
        val entering = wide && model.layoutMode != VideosLayoutMode.WIDE
        // The model keeps the mode: menus and shortcuts read it.
        model.layoutMode = mode
        if (entering) { model.enterWide(history); history = false }
    }
    /** Where the open form shows (root coordinates). */
    var slot by remember { mutableStateOf<Rect?>(null) }
    var origin by remember { mutableStateOf(Offset.Zero) }
    /** Where Ask Senko's collapsed sheet rests, in window pixels. */
    var askCollapsedTop by remember { mutableStateOf<Float?>(null) }
    val askReserve = if (!askSheet || !landscape) 0f
        else askCollapsedTop?.let { ((foot - it) / LocalDensity.current.density).coerceIn(0f, layout.askReserveMost) } ?: 0f
    val form = openForm(model)
    val panel = openPanel(model, form, pickers) { if (it != slot) slot = it }
    val timelineGuarded = wide && form != null && model.samplingId == null

    VideoEditorKeys(model, listOf(mode, model.formOpen, model.panel, menuState.open, history, deleting, exporting, model.error, model.sharing, model.askOpen), Modifier.fillMaxSize()) {
        // One traversal group: TalkBack orders the form, drawn over its panel, by its place.
        Box(Modifier.fillMaxSize().onGloballyPositioned { origin = it.positionInRoot() }.semantics { isTraversalGroup = true }.testTag("videos.editor")
            .samplingGuard(model, origin) { slot }) {
            // The shell's panel takes Back where it shows one; before the form's host, whose Back comes first.
            BackHandler(panel != null && (wide || landscape) && !model.askOpen) { panel?.let { (it.back ?: it.close)() } }
            val viewerBar: @Composable () -> Unit = {
                SenkoStageBar { VideoViewerBar(model, stacked = VideoViewerBarRules.stacked(LocalDensity.current.fontScale, scrolls = layout.scrolls)) }
            }
            // Over the panel the viewer's bar keeps its place under the picture, but for the keyboard, which needs its room.
            val barOnStage = if (panel == null || wide || landscape) !layout.scrolls else !layout.keyboardUp
            val covered = askSheet && (mode == VideosLayoutMode.COMPACT || mode == VideosLayoutMode.TABLETOP)
            val typingInInspector = model.formOpen && model.inspectorTab == VideoInspectorTab.PROPERTIES && model.titles.editing?.inline != true
            StudioShell(
                form = layout.form,
                document = videosDocument(model),
                commands = videosCommands(model),
                menu = model.shellMenu(context, VideosShellActions(export = { exporting = it }, history = { history = true }, delete = { deleting = true })),
                menuState = menuState,
                ids = videosShellIds,
                tools = StudioTools(videosTools(model, column = false), stringResource(R.string.videos_tools_label), "videos.tools",
                    column = videosTools(model, column = true), covered = covered),
                panel = panel,
                // A form in the inspector with the keyboard takes the timeline's height beside the picture.
                sizes = StudioSizes(stageMost = layout.monitorMost?.dp, workspaceUnderInspector = !(layout.keyboardUp && typingInInspector),
                    landscapeStageWidth = layout.landscapeStageWidth.dp),
                keyboardUp = layout.keyboardUp,
                insets = insets,
                // A recording lasts, so its banner takes room of its own; the passing notices float over the picture.
                notice = if (model.recordingSince == null) null else ({ VideosBanners(model, transient = false) }),
                stageBar = if (!barOnStage) null else ({ Box(Modifier.padding(bottom = askReserve.dp)) { viewerBar() } }),
                workspace = {
                    Box(Modifier.fillMaxSize().formGuard(timelineGuarded, origin) { listOfNotNull(model.rulerBounds) }) {
                        // Landscape: an open panel has the timeline's place, which waits behind it as in the shell's own panel.
                        val beside = panel.takeIf { landscape }
                        Box(Modifier.fillMaxSize().parked(beside != null)) { Workspace(model, layout, if (barOnStage) null else viewerBar) }
                        if (beside != null) Column(Modifier.fillMaxSize().background(MaterialTheme.colorScheme.surfaceContainer).testTag("videos.panel.beside")) {
                            StudioPanelHeader(beside, Modifier.padding(start = SenkoSpace.s16, end = SenkoSpace.s8))
                            Box(Modifier.weight(1f).fillMaxWidth()) { beside.content() }
                        }
                    }
                },
                contextBar = if (model.selected == null) null else ({
                    SenkoStageBar(Modifier.holdsPlace(!covered)) { VideoContextBar(model, locked = model.formOpen) { model.choose(it) } }
                }),
                inspector = { Inspector(model, panel, pickers) },
                over = {
                    if (form != null) VideoFormHost(slot, shown = !wide || model.inspectorTab == VideoInspectorTab.PROPERTIES, takesBack = !model.askOpen,
                        onBack = { if (model.samplingId != null) model.endSampling() else model.closeTop() }) {
                        CompositionLocalProvider(VideoSliderMoves provides model.editorView) {
                            key(form.optString("id"), model.commandAdvanced) {
                                CommandForm(form, model, model.commandAdvanced, open = { id -> model.openCommand(model.command(id)) }, dismiss = model::closeTop)
                            }
                        }
                    }
                    if (askSheet) VideosAskPanelView(model, verticalHinge = null, onCollapsedTop = { if (it != askCollapsedTop) askCollapsedTop = it })
                },
            ) {
                Monitor(model, Modifier.fillMaxSize())
                if (!layout.scrolls) Box(Modifier.align(Alignment.TopCenter).padding(horizontal = SenkoSpace.s24, vertical = SenkoSpace.s8)) {
                    VideosBanners(model, recording = false, floating = true)
                }
                CopiedNote(model, Modifier.align(Alignment.TopCenter))
            }
        }
    }

    // Media and History are sheets where the inspector isn't there to show them.
    if (!wide && model.panel == VideoPanels.MEDIA) MediaSheet(model, layout.sheetMost, pickers)
    if (!wide && history) {
        val navigation = with(LocalDensity.current) { WindowInsets.navigationBars.getBottom(this).toDp() }
        VideoHistorySheet(model, layout.sheetMost?.dp?.plus(navigation)) { history = false }
    }
    exporting?.let { format -> ExportDialog(model, format) { exporting = null } }
    // Deletes first, then returns to the library (the project stays open if the delete fails).
    if (deleting) VideoDeleteDialog(model.projectTitle.ifBlank { stringResource(R.string.videos_untitled) }, "videos.delete.confirm", model.busy, { deleting = false }) {
        deleting = false; model.deleteOpenProject()
    }
}

/** The open form: the Title or Transition panel (pseudo-commands), else the chosen command's. */
private fun openForm(model: VideosModel) = when {
    model.titlePanelOpen -> VideoTitleModel.panelCommand
    model.transitionPanelOpen -> VideoTimelineModel.panelCommand
    else -> model.selectedCommand
}

/** What is open: a form ([onSlot] hears the place held for it), Editing tools or the Clip panel. */
@Composable
private fun openPanel(model: VideosModel, form: org.json.JSONObject?, pickers: VideosPickers, onSlot: (Rect?) -> Unit): StudioPanel? = when {
    form != null -> {
        val id = form.optString("id")
        // These two write as they are used: nothing to apply.
        val direct = id == VideoTitleModel.PANEL_ID || id == VideoTimelineModel.PANEL_ID
        val title = when (id) {
            VideoTitleModel.PANEL_ID -> stringResource(R.string.videos_label_title)
            VideoTimelineModel.PANEL_ID -> stringResource(R.string.videos_timeline_transition)
            "effects.setParam" -> if (model.commandAdvanced) videoCommandTitle(form) else stringResource(R.string.videos_form_effect_controls)
            else -> videoCommandTitle(form)
        }
        StudioPanel("videos.panel.$id", title, StudioPanelRoom.ReplacesWorkspace, close = model::closeTop,
            command = if (direct) null else StudioPanelApply(model.formHeader.canApply) { model.formHeader.apply() }, contentScrolls = true) {
            // A place that goes (another tab, a fold) is forgotten, never drawn into for a frame.
            DisposableEffect(Unit) { onDispose { onSlot(null) } }
            Box(Modifier.fillMaxSize().onGloballyPositioned { onSlot(it.boundsInRoot()) })
        }
    }
    model.toolsOpen -> StudioPanel("videos.panel.tools", stringResource(videoToolsPages[model.toolsPage]?.first ?: R.string.videos_menu_tools),
        StudioPanelRoom.ReplacesWorkspace, close = model::closeTop, contentScrolls = true,
        back = if (model.toolsPage.isEmpty()) null else ({ model.toolsPage = "" })) {
        VideoAdvancedTools(model, pickers.timeline, pickers.relink, Modifier.fillMaxSize()) { list ->
            VideoAllCommands(model, list) { model.openCommand(it, advanced = true) }
        }
    }
    model.panel == VideoPanels.CLIP -> StudioPanel("videos.panel.clip", stringResource(R.string.videos_tool_clip), StudioPanelRoom.ReplacesWorkspace,
        close = model::closeTop, contentScrolls = true) { ClipList(model) }
    else -> null
}

/** The selected clip's list. A form it opens goes back to it. */
@Composable
private fun ClipList(model: VideosModel, modifier: Modifier = Modifier) =
    Column(modifier.fillMaxSize().verticalScroll(rememberScrollState()).padding(horizontal = SenkoSpace.s16, vertical = SenkoSpace.s8)) {
        ClipPanel(model) { model.openCommand(it) }
    }

/** The timeline; where the room is too short for it or the text is large, it scrolls with the notices and [viewerBar]. */
@Composable
private fun Workspace(model: VideosModel, layout: VideosShellLayout, viewerBar: (@Composable () -> Unit)?) {
    if (layout.scrolls) Column(Modifier.fillMaxSize().testTag("videos.workspace.scroll").verticalScroll(rememberScrollState()).padding(bottom = SenkoSpace.s12),
        verticalArrangement = Arrangement.spacedBy(SenkoSpace.s12)) {
        VideosBanners(model, recording = false)
        viewerBar?.invoke()
        Box(Modifier.padding(horizontal = SenkoSpace.s12)) { Timeline(model, editsLocked = model.formOpen, addMedia = { model.show(VideoPanels.MEDIA) }) }
    } else {
        val wide = layout.mode == VideosLayoutMode.WIDE
        TimelinePanel(model, editsLocked = model.formOpen, wide = wide, clipActions = VideoTimelineToolbarRules.clipActions(layout.mode),
            chooseClipAction = { action -> model.selectedClipRef?.let { model.timeline.performContext(action, it, model::choose) } }) { model.show(VideoPanels.MEDIA) }
    }
}

/** The wide inspector: the media list, and in Properties what is open, else the selected clip, else the project. */
@Composable
private fun Inspector(model: VideosModel, panel: StudioPanel?, pickers: VideosPickers) = VideoInspector(model, formOpen = model.formOpen,
    media = {
        Column(Modifier.fillMaxSize().verticalScroll(rememberScrollState()).padding(start = SenkoSpace.s16, end = SenkoSpace.s16, top = SenkoSpace.s8, bottom = SenkoSpace.s24)) {
            MediaPanel(model, pickers.files, pickers.photos, pickers.audio, pickers.record, { model.openCommand(it) }, model::openTools, tags = "videos.mediaColumn",
                gated = model.formOpen)
        }
    },
    properties = {
        if (panel != null) Column(Modifier.fillMaxSize()) {
            StudioPanelHeader(panel, Modifier.padding(start = SenkoSpace.s16, end = SenkoSpace.s8))
            Box(Modifier.weight(1f).fillMaxWidth()) { panel.content() }
        } else if (model.selected != null) ClipList(model, Modifier.testTag("videos.inspector.clip"))
        else VideoProjectSummary(model) { model.choose("sequence.settings") }
    })

/** A modal sheet's drag handle (Material's: 4 dp with 22 dp above and below), above its content. */
private const val SHEET_HANDLE = 48f

/** The phone's Media sheet, at most [most] dp tall with its handle (a half-open fold keeps the picture in sight). */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun MediaSheet(model: VideosModel, most: Float?, pickers: VideosPickers) {
    ModalBottomSheet(onDismissRequest = model::closeTop, containerColor = MaterialTheme.colorScheme.surface,
        // Tagged: its box is the sheet's top.
        dragHandle = { BottomSheetDefaults.DragHandle(Modifier.testTag("videos.sheet.handle")) }) {
        // The cap is on the content: one on the sheet would be the height its anchors are measured in, and would lift it.
        Column(if (most == null) Modifier else Modifier.heightIn(max = (most - SHEET_HANDLE).coerceAtLeast(0f).dp)) {
            Box(Modifier.padding(horizontal = SenkoSpace.s12)) {
                EditorPanelHeader(Icons.Outlined.PhotoLibrary, stringResource(R.string.videos_tool_media), "videos.panel.header", "videos.panel.close", model::closeTop)
            }
            Column(Modifier.weight(1f, fill = false).fillMaxWidth().verticalScroll(rememberScrollState()).padding(horizontal = SenkoSpace.s16).padding(bottom = SenkoSpace.s24)) {
                // The sheet closes first: a form takes its place, and a recording's Stop is in reach.
                MediaPanel(model, pickers.files, pickers.photos, pickers.audio, { model.closeForms(); pickers.record() },
                    { model.closeForms(); model.openCommand(it) }, model::openTools, onTitle = model::closeForms)
            }
        }
    }
}

/** "Saved a copy: …", once the menu's Copy has made one. */
@Composable
private fun CopiedNote(model: VideosModel, modifier: Modifier) {
    val notes = rememberSenkoPassingNoteState()
    model.copied?.let { name ->
        val text = stringResource(R.string.office_saved_copy, name)
        LaunchedEffect(name) {
            notes.show(text, Icons.Outlined.ContentCopy, SenkoMotion.TOAST_LONG.toLong())
            model.copied = null
        }
    }
    SenkoPassingNoteHost(notes, modifier.padding(SenkoSpace.s16).testTag("videos.editor.note"))
}

/** An export in [format]: share the file, or save it where the person picks. */
@Composable
// style: exception (Style composition: composes SenkoDialog with the export's two actions; draws no control look of its own)
private fun ExportDialog(model: VideosModel, format: VideoShareFormat, close: () -> Unit) {
    fun export(kind: VideoShareKind) { close(); model.whenAvailable { model.share(format, kind) } }
    SenkoDialog(
        title = stringResource(R.string.deck_export_action),
        text = stringResource(format.label),
        actions = listOf(
            SenkoDialogAction(stringResource(R.string.editor_cancel), Icons.Outlined.Close, SenkoActionKind.Secondary, onClick = close),
            SenkoDialogAction(stringResource(R.string.videos_save_to_files), Icons.Outlined.SaveAlt, SenkoActionKind.Secondary, tag = "videos.share.save") {
                export(VideoShareKind.SAVE)
            },
            SenkoDialogAction(stringResource(R.string.videos_share_send), Icons.Outlined.IosShare, SenkoActionKind.Primary, tag = "videos.share.send") {
                export(VideoShareKind.SHARE)
            },
        ),
        onDismiss = close,
    )
}
