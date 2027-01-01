package com.usesenko.app.images.ui

import androidx.activity.compose.BackHandler
import androidx.compose.foundation.*
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.outlined.ArrowBack
import androidx.compose.material.icons.automirrored.outlined.Undo
import androidx.compose.material.icons.outlined.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.focus.focusTarget
import androidx.compose.ui.focus.onFocusChanged
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.input.key.KeyEventType
import androidx.compose.ui.input.key.key
import androidx.compose.ui.input.key.onKeyEvent
import androidx.compose.ui.input.key.type
import androidx.compose.ui.layout.layout
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalView
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.dp
import com.usesenko.app.R
import com.usesenko.app.images.*
import com.usesenko.app.ui.components.SenkoActionKind
import com.usesenko.app.ui.components.SenkoBanner
import com.usesenko.app.ui.components.SenkoBannerAction
import com.usesenko.app.ui.components.SenkoChoiceRow
import com.usesenko.app.ui.components.SenkoDialog
import com.usesenko.app.ui.components.SenkoDialogAction
import com.usesenko.app.ui.components.SenkoIconButton
import com.usesenko.app.ui.components.SenkoPassingNoteHost
import com.usesenko.app.ui.components.SenkoProgressBar
import com.usesenko.app.ui.components.SenkoStageBar
import com.usesenko.app.ui.components.rememberSenkoPassingNoteState
import com.usesenko.app.ui.shell.rememberShellMenuState
import com.usesenko.app.ui.shell.studio.StudioPanel
import com.usesenko.app.ui.shell.studio.StudioPanelApply
import com.usesenko.app.ui.shell.studio.StudioPanelHeader
import com.usesenko.app.ui.shell.studio.StudioShell
import com.usesenko.app.ui.shell.studio.StudioSizes
import com.usesenko.app.ui.shell.studio.StudioTools
import com.usesenko.app.ui.theme.SenkoBorder
import com.usesenko.app.ui.theme.SenkoControl
import com.usesenko.app.ui.theme.SenkoIconSize
import com.usesenko.app.ui.theme.SenkoMotion
import com.usesenko.app.ui.theme.SenkoRadius
import com.usesenko.app.ui.theme.SenkoSpace
import org.json.JSONArray
import org.json.JSONObject

/**
 * The open image on the Studio app shell (docs/design/senko-style.md, "Studio app shell"). [layout] says which form and how
 * much room; [insets] are the window's around the shell; [askSheet]: Ask Senko's panel is the sheet over the editor. iOS
 * twin: ImagesEditorView.
 */
@Composable
internal fun ImagesEditor(state: ImagesState, model: ImagesModel, layout: ImagesShellLayout, insets: PaddingValues, askSheet: Boolean,
                          onAddImage: (Boolean) -> Unit) {
    val context = LocalContext.current
    val mode = layout.mode
    val wide = mode == ImagesLayoutMode.WIDE
    val tabletop = mode == ImagesLayoutMode.TABLETOP
    val menuState = rememberShellMenuState()
    // Move's Position & size lives here, above the layouts, so it stays open (with its typed values) across rotation,
    // folding and the switch between the compact bar and the wide panel. So do the other dialogs, the colour sheet and the tab.
    var positioning by rememberSaveable(stateSaver = ImagesMovePositionRequest.Saver) { mutableStateOf<ImagesMovePositionRequest?>(null) }
    val position = { positioning = ImagesMovePositionRequest.of(model.state.value) }
    positioning?.let { request -> ImagesMovePositionDialog(state, model, request) { positioning = null } }
    LaunchedEffect(state.inspector) { if (state.inspector != ImagesTools.Inspector.MOVE) positioning = null }
    var colorSlot by rememberSaveable { mutableStateOf<ImagesColorSlot?>(null) }
    colorSlot?.let { slot -> ImagesColorSheet(model, slot) { colorSlot = null } }
    var tab by rememberSaveable { mutableStateOf(ImagesPanelTab.PROPERTIES) }
    // Image Size (the menu and the no-tool Properties' row) with the size and revision it opened on.
    var sizing by rememberSaveable(stateSaver = ImageSizeRequest.Saver) { mutableStateOf<ImageSizeRequest?>(null) }
    val imageSize = { model.state.value.let { now -> now.preview?.let { sizing = ImageSizeRequest(it.width, it.height, now.identity) } }; Unit }
    sizing?.let { request ->
        ImageSizeDialog(request, state.busy, onDismiss = { sizing = null }) { w, h -> model.resize(w, h, request.identity); sizing = null }
    }
    var exporting by rememberSaveable { mutableStateOf<String?>(null) }
    exporting?.let { format -> ExportDialog(state, model, format) { exporting = null } }
    var history by rememberSaveable { mutableStateOf(false) }
    if (history) ImagesHistorySheet(state, model, onDismiss = { history = false })
    var deleting by rememberSaveable { mutableStateOf(false) }
    if (deleting) SenkoDialog(stringResource(R.string.images_delete_title), stringResource(R.string.images_delete_message, state.project?.title.orEmpty()),
        listOf(
            SenkoDialogAction(stringResource(R.string.images_cancel), Icons.Outlined.Close, SenkoActionKind.Secondary) { deleting = false },
            SenkoDialogAction(stringResource(R.string.images_delete_action), Icons.Outlined.Delete, SenkoActionKind.Destructive, enabled = !state.busy,
                tag = "images.delete.confirm") { deleting = false; model.delete() },
        ),
        onDismiss = { deleting = false })
    // A layer rename in progress moves between the two layouts' Layers panels; it commits when the panel really goes away.
    val layersShown = ImagesEditorLayout.layersShown(mode, state.inspector)
    LaunchedEffect(layersShown) { if (!layersShown) model.commitLayerRename() }
    // The hardware keyboard (P3 Task 11, ImagesKeys) reaches the editor through a focus target at its root (Slides' rule): it
    // takes the focus when the editor opens, when something that held the keys goes away, and on a canvas touch. While a text
    // field in the window has the focus (the view is the input method's editor) or a layer rename is open, every key is the
    // field's. The canvas keeps the focus while Move's transform, Crop's frame or the eyedropper is open (its Return and Esc).
    val keys = remember { FocusRequester() }
    var ownsKeys by remember { mutableStateOf(false) }
    val view = LocalView.current
    val canvasKeys = model.sampling != null || (state.inspector == ImagesTools.Inspector.MOVE && state.pending != null) ||
        (state.inspector == ImagesTools.Inspector.CROP && state.crop != null)
    // While Ask Senko's panel is open the editor doesn't take the keys back on its own: its field may have them (ImagesKeys
    // also treats a focused field as typing). A canvas touch still takes them.
    val holding = canvasKeys || model.layerRename.current != null || model.textEditing || positioning != null || menuState.open ||
        exporting != null || history || deleting || colorSlot != null || model.askOpen
    // A canvas touch leaves a field that has the keys alone (iOS: a text input on screen keeps them).
    val reclaim = { if (!canvasKeys && !view.onCheckIsTextEditor()) runCatching { keys.requestFocus() } }
    val settings = model.commandSettings
    // A command's settings opening or closing too: the field that had the keys went away.
    LaunchedEffect(state.project?.id, holding, state.inspector, settings) { if (!holding) runCatching { keys.requestFocus() } }
    // They are Properties' in the wide inspector, where Back cancels them as it does in the panel.
    LaunchedEffect(settings) { if (settings != null) tab = ImagesPanelTab.PROPERTIES }
    BackHandler(wide && settings != null) { model.cancelCommand() }

    /** The open command's settings, or [inspector]'s panel; Move and Crop have one in the wide inspector only. */
    @Composable fun panel(inspector: ImagesTools.Inspector): StudioPanel? {
        if (settings != null) return StudioPanel("images.inspector.settings", imagesCommandTitle(settings.command), layout.panelRoom(ImagesTools.Inspector.NONE),
            close = model::cancelCommand, command = StudioPanelApply(settings.canApply(state), model::applyCommand)) {
            Column(Modifier.fillMaxWidth().padding(horizontal = SenkoSpace.s16).testTag("images.inspector")) { ImagesCommandForm(state, settings) }
        }
        val tool = ImagesTools.all.firstOrNull { it.inspector == inspector } ?: return null
        val adjusting = inspector == ImagesTools.Inspector.ADJUST && state.adjustEligible
        return StudioPanel("images.inspector.${tool.id}", imagesPanelTitle(state, inspector), layout.panelRoom(inspector),
            close = { model.inspector(ImagesTools.Inspector.NONE) },
            accessory = if (!adjusting) null else ({ ImagesAdjustActions(state, model, wide, tabletop, layout.adjustRoom) })) {
            // Adjust's ruler carries its own air below the knob.
            Column(Modifier.fillMaxWidth().padding(horizontal = SenkoSpace.s16).testTag("images.inspector")) {
                Inspector(state, model, inspector, position, onAddImage, imageSize, layout.layersRowsMax.dp, wide = false, tabletop = tabletop, available = layout.adjustRoom)
            }
        }
    }
    Box(Modifier.fillMaxSize().onKeyEvent { event ->
        event.type == KeyEventType.KeyDown && ImagesKeys.handle(event.nativeKeyEvent, model, mode,
            ownsFocus = ownsKeys, typing = !ownsKeys && view.onCheckIsTextEditor()) != ImagesKeys.Outcome.Pass
    }.focusRequester(keys).onFocusChanged { ownsKeys = it.isFocused }.focusTarget().testTag("images.editor.keys")) {
        // A command's settings take the place of their bar, as any tool's panel would.
        val moving = state.inspector == ImagesTools.Inspector.MOVE && settings == null
        val cropping = state.inspector == ImagesTools.Inspector.CROP && settings == null
        StudioShell(
            form = layout.form,
            document = imagesDocument(state),
            commands = imagesCommands(state, model),
            menu = model.shellMenu(context, state, mode, ImagesShellActions(export = { exporting = it }, imageSize = imageSize,
                history = { history = true }, delete = { deleting = true })),
            menuState = menuState,
            ids = imagesShellIds,
            tools = StudioTools(imagesTools(state, model, compact = true), stringResource(R.string.images_shortcuts_tools), "images.tools",
                column = imagesTools(state, model, compact = false),
                // Ask Senko's sheet (phone windows) is over the strip and the panel: no zone moves under it, so the canvas
                // doesn't resize. Its chat lives on the model, so a layout switch keeps it.
                covered = askSheet && !wide),
            // Move and Crop keep the canvas: their context bar stands in for a panel.
            panel = if (wide || moving || cropping) null else panel(state.inspector),
            sizes = StudioSizes(stageLeast = layout.stageLeast.dp),
            keyboardUp = layout.keyboardUp,
            insets = insets,
            notice = { Notices(state, model) },
            stageBar = if (!layout.showsCanvasBar(state.inspector)) null else ({ SenkoStageBar { ImagesCanvasBar(state, model, wide, onAddImage) } }),
            // A fold's flat half: Properties' no-tool pane (Add and Image) while no tool is open.
            workspace = if (!tabletop) null else ({
                Box(Modifier.fillMaxSize().background(MaterialTheme.colorScheme.surfaceContainer).testTag("images.tabletop.flat")) {
                    if (settings == null && ImagesNoToolPane.shows(mode, state.inspector)) {
                        val scroll = rememberScrollState()
                        ImagesNoToolPane(state, model, onAddImage, imageSize,
                            Modifier.fillMaxSize().verticalScroll(scroll).padding(horizontal = SenkoSpace.s16, vertical = SenkoSpace.s12))
                        ImagesScrollFade(scroll.canScrollForward)
                    }
                }
            }),
            contextBar = when {
                moving -> ({ SenkoStageBar { ImagesMoveBar(state, model, compact = true, onPosition = position) } })
                cropping -> ({ SenkoStageBar { ImagesCropBar(state, model, compact = true) } })
                else -> null
            },
            columnFoot = {
                HorizontalDivider(thickness = SenkoBorder.regular, color = MaterialTheme.colorScheme.outlineVariant)
                ImagesColorPair(model) { colorSlot = it }
            },
            inspector = { WidePanel(state, model, layout, tab, { tab = it }, { panel(it) }, position, onAddImage, imageSize) },
            over = { if (askSheet) ImagesAskPanelView(model, verticalHinge = null) },
        ) {
            Box(Modifier.fillMaxSize().padding(SenkoSpace.s8).clip(RoundedCornerShape(SenkoRadius.md)).testTag("images.canvas.panel")) {
                ImageCanvas(state, model, Modifier.fillMaxSize(), onAddImage, onTouch = reclaim)
            }
            // Over the canvas's top edge, so work that starts and ends never moves it.
            if (state.busy) SenkoProgressBar(Modifier.align(Alignment.TopCenter).fillMaxWidth())
            CopiedNote(model, Modifier.align(Alignment.TopCenter))
        }
    }
}

/** "Saved a copy: …", once the menu's Copy has made one. */
@Composable
private fun CopiedNote(model: ImagesModel, modifier: Modifier) {
    val notes = rememberSenkoPassingNoteState()
    model.copied?.let { name ->
        val text = stringResource(R.string.office_saved_copy, name)
        LaunchedEffect(name) {
            notes.show(text, Icons.Outlined.ContentCopy, SenkoMotion.TOAST_LONG.toLong())
            model.copied = null
        }
    }
    SenkoPassingNoteHost(notes, modifier.padding(SenkoSpace.s16).testTag("images.editor.note"))
}

/** An export in [format]: share the file, or save it where the person picks. */
@Composable
// style: exception (Style composition: composes SenkoDialog with the export's two actions; draws no control look of its own)
private fun ExportDialog(state: ImagesState, model: ImagesModel, format: String, close: () -> Unit) {
    fun export(kind: ImagesExportKind) { close(); model.whenAvailable { model.export(kind, format) } }
    SenkoDialog(
        title = stringResource(R.string.deck_export_action),
        text = ImagesExportRules.fileName(state.project?.title, format),
        actions = listOf(
            SenkoDialogAction(stringResource(R.string.images_cancel), Icons.Outlined.Close, SenkoActionKind.Secondary, onClick = close),
            SenkoDialogAction(stringResource(R.string.images_save_to_files), Icons.Outlined.SaveAlt, SenkoActionKind.Secondary, tag = "images.export.save") {
                export(ImagesExportKind.SAVE)
            },
            SenkoDialogAction(stringResource(R.string.images_share), Icons.Outlined.IosShare, SenkoActionKind.Primary, tag = "images.export.share") {
                export(ImagesExportKind.SHARE)
            },
        ),
        onDismiss = close,
    )
}

/** What the editor has to say, under the bar: an error, the mode banners and what an export left out. Nothing: no room. */
@Composable
private fun Notices(state: ImagesState, model: ImagesModel) = Column(Modifier.fillMaxWidth().padding(horizontal = SenkoSpace.s12)) {
    state.error?.let { ImagesErrorNotice(it) { model.error(null) } }
    Banners(state, model)
    state.exportWarnings.forEach { warning ->
        Text(warning, Modifier.padding(horizontal = SenkoSpace.s8), style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
    }
}

/**
 * The wide inspector: Properties | History over the Layers panel, which is always open and about half the column at most.
 * While the software keyboard is up for one of Properties' fields, Layers steps aside (a layer's name is typed in Layers, so
 * then it stays). iOS twin: ImagesEditorView.widePanel.
 */
@Composable
private fun WidePanel(state: ImagesState, model: ImagesModel, layout: ImagesShellLayout, tab: ImagesPanelTab, onTab: (ImagesPanelTab) -> Unit,
                      panel: @Composable (ImagesTools.Inspector) -> StudioPanel?, position: () -> Unit, onAddImage: (Boolean) -> Unit, onImageSize: () -> Unit) {
    BoxWithConstraints(Modifier.fillMaxSize().background(MaterialTheme.colorScheme.surfaceContainer)) {
        val panelHeight = maxHeight
        val layersAside = layout.keyboardUp && model.layerRename.current == null
        Column(Modifier.fillMaxSize().testTag("images.panel")) {
            Box(Modifier.padding(horizontal = SenkoSpace.s12).padding(top = SenkoSpace.s4)) { ImagesPanelTabs(tab, onTab) }
            Box(Modifier.weight(1f).fillMaxWidth()) {
                when (tab) {
                    ImagesPanelTab.PROPERTIES -> {
                        // Layers chosen on the phone shows no tool here: the panel below is Layers (the choice is kept).
                        val tool = ImagesEditorLayout.properties(layout.mode, state.inspector)
                        val settings = model.commandSettings
                        val scroll = key(tool, settings) { rememberScrollState() }
                        Column(Modifier.fillMaxSize()) {
                            val open = panel(tool)
                            if (open != null) StudioPanelHeader(open, Modifier.padding(start = SenkoSpace.s16, end = SenkoSpace.s8))
                            Box(Modifier.weight(1f).fillMaxWidth()) {
                                Column(Modifier.fillMaxSize().verticalScroll(scroll).padding(horizontal = SenkoSpace.s16)
                                    .padding(top = if (open == null) SenkoSpace.s12 else 0.dp, bottom = SenkoSpace.s16)
                                    .testTag("images.inspector")) {
                                    if (settings != null) { ImagesCommandForm(state, settings); return@Column }
                                    Inspector(state, model, tool, position, onAddImage, onImageSize, wide = true)
                                    // The selected layer's extras (adjustment settings, mask view, Smart Object) are its
                                    // properties, under their own header.
                                    if (state.activeLayer() != null) Text(stringResource(R.string.images_param_layer),
                                        Modifier.padding(top = SenkoSpace.s12).semantics { heading() }, style = MaterialTheme.typography.labelMedium,
                                        color = MaterialTheme.colorScheme.onSurfaceVariant)
                                    LayerProperties(state, model)
                                }
                                ImagesScrollFade(scroll.canScrollForward)
                            }
                        }
                    }
                    ImagesPanelTab.HISTORY -> Box(Modifier.fillMaxSize().padding(horizontal = SenkoSpace.s12).padding(top = SenkoSpace.s8).testTag("images.panel.history")) {
                        ImagesHistoryPanel(state, model, Modifier.fillMaxSize())
                    }
                }
            }
            if (!layersAside) {
                HorizontalDivider(thickness = SenkoBorder.regular, color = MaterialTheme.colorScheme.outlineVariant)
                Column(Modifier.padding(horizontal = SenkoSpace.s12)) {
                    Row(Modifier.fillMaxWidth().heightIn(min = SenkoControl.hitArea).padding(horizontal = SenkoSpace.s4), verticalAlignment = Alignment.CenterVertically) {
                        Text(stringResource(R.string.images_tool_layers), Modifier.semantics { heading() }, style = MaterialTheme.typography.titleMedium, maxLines = 1)
                    }
                    // Blend and Opacity, the rows (at least three when there are), the icon toolbar.
                    ImagesLayersPanel(state, model, onAddImage,
                        modifier = Modifier.heightIn(max = maxOf(panelHeight * 0.5f - 48.dp, 48.dp + LAYER_ROW_HEIGHT * 3 + 80.dp)).padding(bottom = SenkoSpace.s8))
                }
            }
        }
    }
}

@Composable
private fun Banners(state: ImagesState, model: ImagesModel) {
    state.document?.optString("contentsParent")?.takeIf { it.isNotEmpty() && it != "null" }?.let { parent ->
        SenkoBanner(stringResource(R.string.images_contents_banner, parent), { Icon(Icons.Outlined.Layers, null, Modifier.size(SenkoIconSize.control)) }, "images.editor.banner.contents") {
            SenkoBannerAction(stringResource(R.string.images_back_to_image), Icons.AutoMirrored.Outlined.ArrowBack, !state.busy, "images.contents.back") { model.run("senko.closeContents") }
        }
    }
    val mask = state.document?.optJSONObject("layerMaskView")
    if (mask != null) {
        val mode = stringResource(if (mask.optString("mode") == "gray") R.string.images_mask_gray else R.string.images_mask_overlay)
        SenkoBanner(stringResource(R.string.images_mask_banner, mode), { Icon(Icons.Outlined.FilterCenterFocus, null, Modifier.size(SenkoIconSize.control)) }, "images.editor.banner.mask") {
            SenkoBannerAction(stringResource(R.string.images_image), Icons.Outlined.Image, !state.busy, "images.mask.exit") { model.run("view.layerMask", JSONObject().put("mode", "off")) }
        }
    } else {
        val channels = state.document?.optJSONObject("channels")
        val target = channels?.optJSONObject("target")
        val kind = target?.optString("kind")
        val quick = state.document?.optBoolean("quickMask") == true
        // What the banner says is being edited, localized; an alpha channel keeps the name it was given.
        val label = when (kind) {
            "composite" -> if (quick) stringResource(R.string.images_quick_mask) else null
            "color" -> channels?.optJSONArray("colors")?.optJSONObject(target?.optInt("index") ?: -1)?.optString("name")
                ?.let { stringResource(R.string.images_channel_target, channelDisplayName(it)) }
            "alpha" -> channels?.optJSONArray("alpha")?.optJSONObject(target?.optInt("index") ?: -1)?.optString("name")
            "layerMask" -> stringResource(R.string.images_layer_mask_target)
            else -> null
        }
        if (label != null) {
            val finishing = quick && kind == "composite"
            SenkoBanner(if (finishing) stringResource(R.string.images_quick_mask_banner) else stringResource(R.string.images_editing_target, label),
                { Icon(if (finishing) Icons.Outlined.HighlightAlt else Icons.Outlined.ViewWeek, null, Modifier.size(SenkoIconSize.control)) }, "images.editor.banner.channel") {
                SenkoBannerAction(stringResource(if (finishing) R.string.images_finish_selection else if (quick) R.string.images_composite else R.string.images_image),
                    if (finishing) Icons.Outlined.Check else Icons.Outlined.Image, !state.busy, "images.channel.exit") {
                    if (finishing) model.run("select.editInQuickMaskMode", JSONObject().put("on", false))
                    else model.run("channel.target", JSONObject().put("channel", "composite"))
                }
            }
        }
    }
    if (state.updatedBySenko) {
        // Auto-dismisses 6 s after the latest Senko update, like iOS: a second update restarts the countdown.
        LaunchedEffect(state.identity) { kotlinx.coroutines.delay(6_000); model.dismissUpdate() }
        SenkoBanner(stringResource(R.string.images_updated_by_senko), { Icon(painterResource(R.drawable.senko_mark), null, Modifier.size(SenkoIconSize.control)) }, "images.editor.banner.senko") {
            SenkoBannerAction(stringResource(R.string.images_undo), Icons.AutoMirrored.Outlined.Undo, !state.busy && model.commandSettings == null, "images.agentNotice.undo") { model.apply("""{"op":"undo"}""") }
            SenkoIconButton(Icons.Outlined.Close, stringResource(R.string.images_dismiss_update), model::dismissUpdate, selected = null,
                modifier = Modifier.testTag("images.agentNotice.dismiss"))
        }
    }
}

/** The selected layer's extras under the Layers panel: its adjustment's settings, its mask view, Smart Object. */
@Composable
private fun LayerProperties(state: ImagesState, model: ImagesModel) {
    fun flattened(array: JSONArray?): List<JSONObject> = buildList {
        if (array != null) for (i in 0 until array.length()) { val layer = array.getJSONObject(i); add(layer); addAll(flattened(layer.optJSONArray("children"))) }
    }
    val active = flattened(state.document?.optJSONArray("layers")).firstOrNull { it.getLong("id") == state.document?.optLong("activeLayer") }
    if (active != null) {
        ImagesAdjustmentControls(state,model,active)
        if (active.optBoolean("hasMask")) {
            Text(stringResource(R.string.images_mask_view), style = MaterialTheme.typography.labelMedium)
            Row(Modifier.horizontalScroll(rememberScrollState())) {
                listOf(Triple(R.string.images_image,"off",Icons.Outlined.Image),Triple(R.string.images_mask_view_mask,"gray",Icons.Outlined.Gradient),
                    Triple(R.string.images_blend_overlay,"overlay",Icons.Outlined.Opacity)).forEach { (label,mode,icon) ->
                    // One line each: the row scrolls rather than break a label inside a word (iOS ImagesChipLabel).
                    ImagesTextAction(stringResource(label), icon, { model.run("view.layerMask",JSONObject().put("layer",active.getLong("id")).put("mode",mode)) },
                        Modifier.testTag("images.maskView.$mode"), singleLine = true)
                }
            }
            Text(stringResource(R.string.images_mask_hint), style = MaterialTheme.typography.bodySmall)
        }
        val smart = active.getString("kind") == "Smart Object"
        ImagesTextAction(stringResource(if (smart) R.string.images_edit_contents else R.string.images_convert_smart), if (smart) Icons.Outlined.Edit else Icons.Outlined.Transform,
            { model.run(if (smart) "layer.smartObjects.editContents" else "layer.smartObjects.convertToSmartObject",JSONObject().put("layer",active.getLong("id"))) })
    }
}

/** The open tool's controls ([inspector]: the phone's panel, or what the wide Properties tab shows). */
@Composable
private fun Inspector(state: ImagesState, model: ImagesModel, inspector: ImagesTools.Inspector, onPosition: () -> Unit, onAddImage: (Boolean) -> Unit,
                      onImageSize: () -> Unit, layersRowsMax: androidx.compose.ui.unit.Dp = androidx.compose.ui.unit.Dp.Unspecified,
                      wide: Boolean = false, tabletop: Boolean = false, available: Float = Float.POSITIVE_INFINITY) {
    when (inspector) {
        // The phone's Layers (the wide layout's is always open under Properties): the panel, then the layer's extras.
        ImagesTools.Inspector.LAYERS -> { ImagesLayersPanel(state, model, onAddImage, rowsMaxHeight = layersRowsMax); LayerProperties(state, model) }
        ImagesTools.Inspector.CHANNELS -> {
            // As iOS: the hint first, the actions drawn as its panel actions (raised, icon then label, full width).
            Text(stringResource(R.string.images_channels_hint),style = MaterialTheme.typography.bodySmall,color = MaterialTheme.colorScheme.onSurfaceVariant)
            Spacer(Modifier.height(8.dp))
            val mask = state.document?.optJSONObject("layerMaskView") != null
            if (mask) ImagesPanelAction(stringResource(R.string.images_return_to_image), Icons.Outlined.Image, { model.run("view.layerMask",JSONObject().put("mode","off")) },
                Modifier.padding(bottom = 8.dp))
            val channels = state.document?.optJSONObject("channels")
            SenkoChoiceRow(channels?.optString("composite") ?: stringResource(R.string.images_image), { model.run("channel.target",JSONObject().put("channel","composite")) },
                // The document's composite name is its content, as the per-channel names are (the fallback is ours).
                icon = Icons.Outlined.ViewWeek, userContent = channels != null, enabled = !mask)
            listOf("colors" to false,"alpha" to true).forEach { (key,alpha) ->
                val array = channels?.optJSONArray(key)
                if (array != null) for (i in 0 until array.length()) {
                    val item = array.getJSONObject(i)
                    val name = item.getString("name")
                    val channel:Any = if (alpha) item.getInt("index") else name
                    val visible = item.getBoolean("visible")
                    Row(verticalAlignment = Alignment.CenterVertically) {
                        SenkoIconButton(if (visible) Icons.Outlined.Visibility else Icons.Outlined.VisibilityOff, stringResource(if (visible) R.string.images_hide_channel else R.string.images_show_channel),
                            { model.run("channel.setVisible",JSONObject().put("channel",channel).put("visible",!visible)) }, selected = null, enabled = !mask)
                        // A list row that acts at once (target this channel): the choice row's action form.
                        SenkoChoiceRow(name, { model.run("channel.target",JSONObject().put("channel",channel)) }, Modifier.weight(1f),
                            icon = Icons.Outlined.Tonality, userContent = true, enabled = !mask)
                    }
                }
            }
            val quick = state.document?.optBoolean("quickMask") == true
            Row(Modifier.fillMaxWidth().padding(top = 8.dp), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                ImagesPanelAction(stringResource(R.string.images_new_alpha), Icons.Outlined.Add, { model.run("channel.new") },
                    Modifier.weight(1f).testTag("images.channels.new"), enabled = !mask)
                ImagesPanelAction(stringResource(if (quick) R.string.images_finish_selection else R.string.images_quick_mask), if (quick) Icons.Outlined.Check else Icons.Outlined.HighlightAlt,
                    { model.run("select.editInQuickMaskMode",JSONObject().put("on",!quick)) }, Modifier.weight(1f).testTag("images.channels.quickMask"), enabled = !mask)
            }
        }
        ImagesTools.Inspector.PAINT -> ImagesBrushControls(model)
        ImagesTools.Inspector.SELECTION -> {
            Text(stringResource(R.string.images_select_hint))
            // As iOS: All and None side by side, Invert below, drawn as its panel actions.
            Column(Modifier.fillMaxWidth().padding(top = 8.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    ImagesPanelAction(stringResource(R.string.images_select_all), Icons.Outlined.SelectAll, { model.run("select.all") },
                        Modifier.weight(1f).testTag("images.select.all"))
                    ImagesPanelAction(stringResource(R.string.images_select_none), Icons.Outlined.Deselect, { model.run("select.deselect") },
                        Modifier.weight(1f).testTag("images.select.none"))
                }
                ImagesPanelAction(stringResource(R.string.images_select_invert), Icons.Outlined.FlipToBack, { model.run("select.inverse") },
                    Modifier.testTag("images.select.invert"))
            }
        }
        ImagesTools.Inspector.TEXT -> {
            key(state.inspectorVersion) {ImagesTextControls(state,model)}
        }
        ImagesTools.Inspector.PATHS -> ImagesPathControls(state,model)
        ImagesTools.Inspector.MOVE -> ImagesMoveBar(state, model, compact = false, onPosition = onPosition)
        ImagesTools.Inspector.CROP -> ImagesCropBar(state, model, compact = false)
        // The dials and looks first; "All adjustments" opens today's list (Invert and every adjustment's form).
        ImagesTools.Inspector.ADJUST -> ImagesAdjustPanel(state, model, wide = wide, tabletop = tabletop, available = available)
        ImagesTools.Inspector.EFFECTS, ImagesTools.Inspector.COMMANDS -> ImagesCommandCatalog(state,model,if (inspector == ImagesTools.Inspector.EFFECTS) "filter." else "")
        // No tool open (only the wide Properties reaches here; the phone's panel needs a tool): Add and Image.
        ImagesTools.Inspector.NONE -> ImagesNoToolPane(state, model, onAddImage, onImageSize)
    }

}
