package com.usesenko.app.images.ui

import androidx.compose.foundation.layout.displayCutout
import androidx.compose.foundation.layout.systemBars
import androidx.compose.foundation.layout.union
import androidx.compose.ui.platform.LocalWindowInfo
import com.usesenko.app.ui.theme.rememberSenkoRowsMove
import com.usesenko.app.ui.theme.senkoItemMotion
import com.usesenko.app.ui.components.SenkoNavigationBar
import com.usesenko.app.ui.theme.SenkoType
import com.usesenko.app.ui.theme.SenkoIconSize
import com.usesenko.app.ui.theme.SenkoSpace
import com.usesenko.app.ui.theme.SenkoRadius
import com.usesenko.app.ui.theme.SenkoControl
import com.usesenko.app.ui.theme.SenkoBorder
import com.usesenko.app.ui.components.SenkoDialogAction
import com.usesenko.app.ui.components.SenkoDialog
import com.usesenko.app.ui.components.SenkoField
import com.usesenko.app.ui.components.SenkoProgressBar
import com.usesenko.app.ui.components.SenkoActionSize
import com.usesenko.app.ui.components.SenkoActionKind
import com.usesenko.app.ui.components.SenkoActionButton
import com.usesenko.app.ui.components.SenkoMenu
import com.usesenko.app.ui.components.SenkoMenuDivider
import com.usesenko.app.ui.direction.startsOnRight
import com.usesenko.app.ui.components.SenkoCloseButton
import com.usesenko.app.ui.components.SenkoEmptyState
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.ui.layout.positionOnScreen
import android.content.ClipData
import android.content.Intent
import androidx.activity.compose.BackHandler
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.activity.result.PickVisualMediaRequest
import androidx.compose.foundation.*
import androidx.compose.foundation.gestures.awaitEachGesture
import androidx.compose.foundation.gestures.awaitFirstDown
import androidx.compose.foundation.gestures.calculateZoom
import androidx.compose.ui.input.pointer.PointerId
import androidx.compose.ui.input.pointer.changedToDownIgnoreConsumed
import androidx.compose.ui.input.pointer.isSecondaryPressed
import androidx.compose.ui.input.pointer.AwaitPointerEventScope
import com.usesenko.app.decks.office.SlideCanvas
import kotlinx.coroutines.launch
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.input.key.Key
import androidx.compose.ui.input.key.KeyEventType
import androidx.compose.ui.input.key.key
import androidx.compose.ui.input.key.onPreviewKeyEvent
import androidx.compose.ui.platform.LocalView
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.platform.LocalLayoutDirection
import androidx.compose.ui.input.key.type
import org.json.JSONObject
import com.usesenko.app.images.*
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material3.*
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.outlined.Undo
import androidx.compose.material.icons.outlined.*
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.platform.testTag
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.layout.displayCutoutPadding
import androidx.compose.ui.draw.clipToBounds
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.graphics.drawscope.withTransform
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.layout.layout
import androidx.compose.ui.layout.onGloballyPositioned
import androidx.compose.ui.layout.positionInWindow
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.testTagsAsResourceId
import com.usesenko.app.ui.editor.panel.EditorChatPanelPlacement
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.res.stringResource
import com.usesenko.app.R
import com.usesenko.app.ui.editor.EditorBoxGuide
import com.usesenko.app.ui.editor.EditorBoxHandle
import com.usesenko.app.ui.editor.EditorTransformBox
import androidx.compose.ui.unit.IntOffset
import androidx.compose.ui.unit.IntSize
import kotlin.math.roundToInt
import androidx.compose.foundation.selection.selectable
import androidx.compose.ui.semantics.Role
import com.usesenko.app.ui.components.SenkoFootnote
import com.usesenko.app.ui.components.SenkoSectionLabel
import com.usesenko.app.ui.components.SenkoSheetHeader
import com.usesenko.app.ui.direction.physicalPosition
import com.usesenko.app.ui.direction.leftToRight
import com.usesenko.app.ui.components.SenkoMenuItem
import com.usesenko.app.ui.components.SenkoMenuTone

/** Images: the library and, over it, the open image. With [singleImage] (ImagesActivity) only the image: closing it is [onClose]. */
@Composable
fun ImagesScreen(model: ImagesModel, hinges: List<ImagesLayout.Rect>, folds: List<ImagesFold> = emptyList(), switcher: (@Composable () -> Unit)? = null,
    singleImage: Boolean = false, onClose: () -> Unit) {
    val state by model.state.collectAsState()
    // The image closed (or was deleted): there is no library to go back to. Not while one opens, nor over an error, which
    // stays until it is dismissed. The model's own state is read: the collected one can be a frame behind [openingID].
    LaunchedEffect(singleImage, state.project == null, state.error == null, model.openingID) {
        val now = model.state.value
        if (singleImage && now.project == null && now.error == null && !model.openingID) onClose()
    }
    val context = LocalContext.current
    var addingLayer by remember { mutableStateOf(false) }
    var creatingImage by rememberSaveable { mutableStateOf(false) }
    val picker = rememberLauncherForActivityResult(ActivityResultContracts.OpenDocument()) { uri -> uri?.let { if (addingLayer) model.addImage(it) else model.import(it) } }
    val photos = rememberLauncherForActivityResult(ActivityResultContracts.PickVisualMedia()) { uri -> uri?.let { if (addingLayer) model.addImage(it) else model.import(it) } }
    val chooseImage: (Boolean, Boolean) -> Unit = { layer, fromPhotos ->
        addingLayer = layer
        if (fromPhotos) photos.launch(PickVisualMediaRequest(ActivityResultContracts.PickVisualMedia.ImageOnly))
        else picker.launch(arrayOf("image/*", "application/octet-stream", "image/vnd.adobe.photoshop"))
    }
    val exporter = rememberLauncherForActivityResult(ActivityResultContracts.CreateDocument(exportMime(state.exportFormat))) { model.exportTo(it) }
    // Going to the background keeps Move's open transform: it commits (and saves) as the screen stops.
    // A configuration change (rotation, fold, dark mode) also stops the Activity on its way to being recreated: the
    // singleton model keeps the transform open across it, as iOS does, so only a real stop commits.
    val lifecycle = androidx.lifecycle.compose.LocalLifecycleOwner.current.lifecycle
    val activity = remember(context) { generateSequence(context) { (it as? android.content.ContextWrapper)?.baseContext }.firstOrNull { it is android.app.Activity } as? android.app.Activity }
    DisposableEffect(lifecycle, activity) {
        val observer = androidx.lifecycle.LifecycleEventObserver { _, event ->
            // A layer name being typed is applied too (a configuration change keeps it open, for the other layout's panel).
            if (event == androidx.lifecycle.Lifecycle.Event.ON_STOP && activity?.isChangingConfigurations != true) model.activityStopped()
        }
        lifecycle.addObserver(observer)
        onDispose { lifecycle.removeObserver(observer) }
    }
    // The app going to the background is Stop (spec §4.2; R7): Ask's message squashes and lets go of the image, which
    // saves, then the drafts commit. Not the activity's own stop: the panel's pickers stop it too (Slides' rule).
    DisposableEffect(model) {
        val observer = androidx.lifecycle.LifecycleEventObserver { _, event ->
            if (event == androidx.lifecycle.Lifecycle.Event.ON_STOP) model.enteredBackground()
        }
        val process = androidx.lifecycle.ProcessLifecycleOwner.get().lifecycle
        process.addObserver(observer)
        onDispose { process.removeObserver(observer) }
    }
    // Back closes the image as Done does: a layer name being typed is applied first. While Ask Senko holds the image, Back
    // stays usable: close() stops Ask, waits for its squash, then closes (Slides' ruling 4).
    BackHandler { if (!state.busy || state.askHolding) { if (state.project != null) model.close() else onClose() } }
    // Ask Senko's panel first: Back minimizes it, as Slides' (a running message goes on, Ask Senko brings it back with its
    // Stop); the next Back leaves the image.
    BackHandler(state.project != null && model.askOpen) { model.minimizeAsk() }
    // Ask Senko goes with the editor (iOS ImagesAskTeardown): only when this screen leaves for good, never across a
    // configuration change (the singleton model keeps the panel and its chat, as it keeps Move's transform).
    DisposableEffect(model, activity) { onDispose { if (activity?.isChangingConfigurations != true) model.dropAsk() } }
    // The panel's context line (the active layer) and Undo follow the image (the host doesn't watch ImagesModel itself).
    LaunchedEffect(state) { model.askPanel.imageChanged() }
    // A chat-list row opened this image with the panel (ImagesActivity's ask extra): it opens at half once the image has.
    LaunchedEffect(state.project?.id, state.identity != null, model.askWhenOpened) {
        val wanted = model.askWhenOpened ?: return@LaunchedEffect
        if (state.project?.id == wanted && state.identity != null) { model.askWhenOpened = null; model.openAsk(withSelection = false) }
    }
    LaunchedEffect(state.export, state.exportPending) {
        if (!state.exportPending) return@LaunchedEffect
        model.exportPresented()
        state.export?.let { uri ->
            if (state.exportKind == ImagesExportKind.SAVE) {
                exporter.launch(ImagesExportRules.fileName(state.project?.title, state.exportFormat))
                return@LaunchedEffect
            }
            try {
                val send = Intent(Intent.ACTION_SEND).setType(exportMime(state.exportFormat)).putExtra(Intent.EXTRA_STREAM, uri)
                    .apply { clipData = ClipData.newRawUri("Image", uri) }.addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                context.startActivity(Intent.createChooser(send, context.getString(R.string.images_share_image)))
            } catch (_: android.content.ActivityNotFoundException) { model.error(context.getString(R.string.images_share_no_app)) }
            finally { model.exportHandled() }
        }
    }
    // Test tags are resource ids too (UI Automator, screenshot tours), as Sheets has them.
    Surface(Modifier.fillMaxSize().semantics { testTagsAsResourceId = true }, color = MaterialTheme.colorScheme.surface) {
        // Hinges and insets are in window coordinates. The library stays inside the system bars; the open image's shell runs
        // on under them, each of its edges keeping clear of the inset it reaches. Folding never replaces the ViewModel.
        // While Ask Senko's panel is open only the panel avoids the keyboard (Sheets' rule; iOS: the editor ignores the
        // keyboard while the panel is open): its field raising the keyboard would shrink the panel's container, and a sheet
        // that short would take the short-window rule (one-row header, a short half) only while typing.
        val editing = state.project != null
        val askShown = editing && model.askOpen
        // Keyed: dropping the library's inset padding from a box that stays leaves the editor measured inside the bars.
        key(editing) { BoxWithConstraints(Modifier.fillMaxSize().then(if (editing) Modifier else Modifier.systemBarsPadding().displayCutoutPadding())
            .then(if (askShown) Modifier else Modifier.imePadding())) {
            val density = LocalDensity.current
            val direction = LocalLayoutDirection.current
            val rtl = direction.startsOnRight
            var origin by remember { mutableStateOf(Offset.Zero) }
            val width = with(density) { maxWidth.roundToPx() }
            val height = with(density) { maxHeight.roundToPx() }
            val bounds = ImagesLayout.Rect(origin.x.roundToInt(), origin.y.roundToInt(), origin.x.roundToInt() + width, origin.y.roundToInt() + height)
            val bars = WindowInsets.systemBars.union(WindowInsets.displayCutout)
            val safe = ImagesLayout.Rect(bars.getLeft(density, direction), bars.getTop(density), bars.getRight(density, direction), bars.getBottom(density))
            // With the panel open the area isn't IME-padded, so there is nothing to add back.
            val imePx = if (askShown) 0 else WindowInsets.ime.getBottom(density)
            val largeFont = ImagesEditorLayout.largeFont(density.fontScale)
            // Tabletop (the editor only): a half-open fold across the window splits the whole area at its crease, so the
            // area is not cut to one side of that fold as safePane would. Derived from the fold state (it changes only with
            // the window's layout info) and the area with the keyboard's share added back; anything else keeps the safe pane.
            val anyWindow = ImagesEditorLayout.tabletopAnyWindow
            val areaPx = height + imePx
            val tabletopCrease = remember(editing, folds, bounds, areaPx, safe, density.density, anyWindow, largeFont) {
                ImagesEditorLayout.crease(folds, bounds, areaPx, density.density, anyWindow)?.takeIf { crease ->
                    editing && ImagesEditorLayout.mode(width / density.density, (areaPx - safe.top - safe.bottom) / density.density, largeFont,
                        crease - safe.top / density.density) == ImagesLayoutMode.TABLETOP
                }
            }
            // Ask Senko's panel (phase 4) takes the shared placement: beyond a vertical hinge it takes the pane the editor
            // leaves (the editor keeps the reading-start pane, open or not, so the canvas never moves); a tablet-sized
            // window gets the side column, with the editor moved over; a phone the sheet over the editor, below its bar.
            // Tabletop uses the shared placement too (the plan's decision: it has no horizontal-hinge input).
            val configuration = LocalConfiguration.current
            val verticalHinge = if (tabletopCrease != null || state.project == null) null
                else ImagesLayout.verticalHinge(bounds, hinges)?.let { it.left until it.right }
            val askPlacement = EditorChatPanelPlacement.resolve(configuration.screenWidthDp.toFloat(), configuration.screenHeightDp.toFloat(),
                verticalHinge, LocalView.current.rootView.width, rtl)
            val askSidePx = (askPlacement as? EditorChatPanelPlacement.Side)?.takeIf { askShown }
                ?.let { with(density) { it.widthDp.dp.roundToPx() } + if (rtl) safe.left else safe.right } ?: 0
            val editorPane = if (tabletopCrease != null) bounds else if (state.project == null) ImagesLayout.safePane(bounds, hinges)
                else ImagesLayout.editorPane(bounds, hinges, rtl)
            // The side column's room comes off the editor's trailing edge (the right in LTR): the layout fits what is left.
            val pane = if (askSidePx == 0) editorPane else if (rtl) editorPane.copy(left = minOf(editorPane.right, editorPane.left + askSidePx))
                else editorPane.copy(right = maxOf(editorPane.left, editorPane.right - askSidePx))
            Box(Modifier.fillMaxSize().onGloballyPositioned { origin = it.positionInWindow() }) {
                // The pane is a physical window rect (hinges); offset would mirror it in RTL.
                Box(Modifier.physicalPosition { IntOffset(pane.left - bounds.left, pane.top - bounds.top) }
                    .size(with(density) { pane.width.toDp() }, with(density) { pane.height.toDp() }).testTag("images.editor.area")) {
                    if (!editing) Column(Modifier.fillMaxSize()) {
                        // Office's bar: the X on the left, one + menu on the right, then the large title.
                        SenkoNavigationBar(
                            title = { if (!singleImage) Text(stringResource(R.string.home_images_title)) },
                            insetTop = false,
                            navigationIcon = { com.usesenko.app.ui.components.SenkoCloseButton(onClose, Modifier.testTag("images.close"), enabled = !state.busy) },
                        ) {
                            // One + menu, like Office: new first, then the imports.
                            var addMenu by remember { mutableStateOf(false) }
                            if (!singleImage) Box {
                                com.usesenko.app.ui.components.SenkoCircleButton(Icons.Outlined.Add, stringResource(R.string.images_new_or_import), { addMenu = true }, Modifier.testTag("images.library.add"), enabled = !state.busy)
                                SenkoMenu(addMenu, { addMenu = false }) {
                                    SenkoMenuItem(
                                        stringResource(R.string.images_new_image),
                                        onClick = { addMenu = false; creatingImage = true },
                                        modifier = Modifier.testTag("images.library.create"),
                                        icon = Icons.Outlined.AddPhotoAlternate,
                                    )
                                    SenkoMenuDivider()
                                    SenkoMenuItem(
                                        stringResource(R.string.images_import_from_photos),
                                        onClick = { addMenu = false; chooseImage(false, true) },
                                        icon = Icons.Outlined.PhotoLibrary,
                                    )
                                    SenkoMenuItem(
                                        stringResource(R.string.images_import_from_files),
                                        onClick = { addMenu = false; chooseImage(false, false) },
                                        icon = Icons.Outlined.FileOpen,
                                    )
                                }
                            }
                        }
                        switcher?.invoke()
                        if (state.busy) SenkoProgressBar(Modifier.fillMaxWidth())
                        state.error?.let { error -> ImagesErrorNotice(error, Modifier.padding(horizontal = SenkoSpace.s16)) { model.error(null) } }
                        if (!singleImage) Library(state, model, creatingImage, { creatingImage = it }) { photos -> chooseImage(false, photos) }
                    } else {
                        // What the pane reaches of the window's insets: none at an edge that a hinge or Ask Senko's column makes.
                        val window = LocalWindowInfo.current.containerSize
                        val left = (safe.left - pane.left).coerceAtLeast(0)
                        val top = (safe.top - pane.top).coerceAtLeast(0)
                        val right = (safe.right - (window.width - pane.right)).coerceAtLeast(0)
                        val bottom = (safe.bottom - (window.height - pane.bottom)).coerceAtLeast(0)
                        val px = { value: Int -> value / density.density }
                        val layout = ImagesShellLayout(width = px(pane.width - left - right), height = px(pane.height), top = px(top), bottom = px(bottom),
                            keyboard = px((imePx - safe.bottom).coerceAtLeast(0)), keyboardUp = px(imePx - safe.bottom) > 1f, crease = tabletopCrease,
                            largeFont = largeFont, wideMinWidth = ImagesEditorLayout.wideMinWidth)
                        ImagesEditor(state, model, layout, PaddingValues.Absolute(px(left).dp, px(top).dp, px(right).dp, px(bottom).dp),
                            askSheet = askShown && askPlacement == EditorChatPanelPlacement.Sheet) { photos -> chooseImage(true, photos) }
                    }
                }
                // Beside the editor or beyond the hinge: over the whole window area (the sheet hangs in the editor's shell).
                if (askShown && askPlacement != EditorChatPanelPlacement.Sheet) Box(Modifier.fillMaxSize().systemBarsPadding().displayCutoutPadding()) {
                    ImagesAskPanelView(model, verticalHinge)
                }
            }
        } }
    }
}

/** An error, over the library's list or under the editor's bar; a long one scrolls. */
@Composable
internal fun ImagesErrorNotice(error: String, modifier: Modifier = Modifier, dismiss: () -> Unit) =
    Column(modifier.fillMaxWidth().heightIn(max = 160.dp).verticalScroll(rememberScrollState())) {
        Text(error, color = MaterialTheme.colorScheme.error)
        SenkoActionButton(stringResource(R.string.images_dismiss), Icons.Outlined.Close, dismiss, SenkoActionKind.Secondary,
            SenkoActionSize.Compact, modifier = Modifier.testTag("images.error.dismiss"))
    }

@Composable
// style: exception (Style composition: composes SenkoMenu and its rows around the caller's trigger; draws no control look of its own)
private fun ImageSourceMenu(enabled: Boolean, onChoose: (Boolean) -> Unit, trigger: @Composable (onClick: () -> Unit) -> Unit) {
    var expanded by remember { mutableStateOf(false) }
    Box {
        trigger { if (enabled) expanded = true }
        SenkoMenu(expanded, { expanded = false }) {
            SenkoMenuItem(
                stringResource(R.string.images_source_from_photos),
                onClick = { expanded = false; onChoose(true) },
                icon = Icons.Outlined.PhotoLibrary,
            )
            SenkoMenuItem(
                stringResource(R.string.images_source_from_files),
                onClick = { expanded = false; onChoose(false) },
                icon = Icons.Outlined.FileOpen,
            )
        }
    }
}

/** Pixel size of a New image format; null for Custom. Matches iOS `ImagesLibraryView.formatSize`. */
internal fun imageFormatSize(format: String): Pair<Int, Int>? = when (format) {
    "landscape" -> 1920 to 1080
    "portrait" -> 1080 to 1920
    "square" -> 1080 to 1080
    else -> null
}

@OptIn(ExperimentalFoundationApi::class, ExperimentalMaterial3Api::class)
@Composable
private fun Library(state: ImagesState, model: ImagesModel, creating: Boolean, setCreating: (Boolean) -> Unit, onImport: (Boolean) -> Unit) {
    var actionId by rememberSaveable { mutableStateOf<String?>(null) }
    var action by rememberSaveable { mutableStateOf("") }
    var title by rememberSaveable { mutableStateOf("") }
    val untitled = stringResource(R.string.images_untitled)
    var newName by rememberSaveable { mutableStateOf(untitled) }
    var newWidth by rememberSaveable { mutableStateOf("1920") }
    var newHeight by rememberSaveable { mutableStateOf("1080") }
    var newFormat by rememberSaveable { mutableStateOf("landscape") }
    val project = state.projects.find { it.id.toString() == actionId }
    // The inline confirmation opens inside a row.
    val rowsMove = rememberSenkoRowsMove(state.projects.map { it.id }, open = project?.let { it.id to action })
    Column(Modifier.fillMaxSize()) {
        if (state.projects.isEmpty()) {
            SenkoEmptyState(stringResource(R.string.images_empty_title), stringResource(R.string.images_empty_message), Icons.Outlined.PhotoLibrary,
                modifier = Modifier.weight(1f)) {
                SenkoActionButton(stringResource(R.string.images_new_image), Icons.Outlined.Add, { setCreating(true) }, enabled = !state.busy)
                ImageSourceMenu(!state.busy, onImport) { open ->
                    SenkoActionButton(stringResource(R.string.images_import_image), Icons.Outlined.FileDownload, open, SenkoActionKind.Secondary,
                        enabled = !state.busy)
                }
            }
        }
        // The same sheet as New video: Cancel, centred title, Create; a name, then a format with its size.
        if (creating) ModalBottomSheet(onDismissRequest = { setCreating(false) }, sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true)) {
            val preset = imageFormatSize(newFormat)
            SenkoSheetHeader(title = { Text(stringResource(com.usesenko.app.R.string.images_new_image)) },
                leading = { com.usesenko.app.ui.components.SenkoCloseButton(onClick = { setCreating(false) },
                    description = stringResource(com.usesenko.app.R.string.images_cancel)) },
                trailing = {
                    val wholePixels = stringResource(R.string.images_enter_whole_pixels)
                    SenkoActionButton(stringResource(R.string.images_create), Icons.Outlined.Add, {
                        val size = preset ?: newWidth.toIntOrNull()?.let { w -> newHeight.toIntOrNull()?.let { h -> w to h } }
                        if (size == null) model.error(wholePixels)
                        else { model.create(newName, size.first, size.second); setCreating(false) }
                    }, SenkoActionKind.Primary, SenkoActionSize.Compact, enabled = !state.busy, modifier = Modifier.testTag("images.create.confirm"))
                })
            Column(Modifier.fillMaxWidth().verticalScroll(rememberScrollState()).padding(horizontal = 20.dp).padding(bottom = 24.dp).imePadding(), verticalArrangement = Arrangement.spacedBy(4.dp)) {
                SenkoField(stringResource(R.string.images_image_name), newName, { newName = it }, modifier = Modifier.fillMaxWidth())
                SenkoSectionLabel(stringResource(R.string.images_format))
                listOf(Triple("landscape", R.string.images_format_landscape, Icons.Outlined.Crop169), Triple("portrait", R.string.images_format_portrait, Icons.Outlined.CropPortrait),
                    Triple("square", R.string.images_format_square, Icons.Outlined.CropSquare), Triple("custom", R.string.images_format_custom, Icons.Outlined.Tune)).forEach { (id, label, icon) ->
                    Row(Modifier.fillMaxWidth().heightIn(min = 52.dp).selectable(newFormat == id, onClick = { newFormat = id }, role = Role.RadioButton)
                        .testTag("images.create.format.$id"), verticalAlignment = Alignment.CenterVertically) {
                        Icon(icon, null, tint = MaterialTheme.colorScheme.onSurfaceVariant); Spacer(Modifier.width(16.dp))
                        Text(stringResource(label), Modifier.weight(1f)); RadioButton(newFormat == id, onClick = null)
                    }
                }
                if (preset != null) SenkoFootnote("${preset.first} × ${preset.second}")
                else Row(horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                    SenkoField(stringResource(R.string.images_width), newWidth, { newWidth = it }, textStyle = SenkoType.body.leftToRight(),
                        keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Number), trailing = imagesUnit("px"), modifier = Modifier.weight(1f))
                    SenkoField(stringResource(R.string.images_height), newHeight, { newHeight = it }, textStyle = SenkoType.body.leftToRight(),
                        keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Number), trailing = imagesUnit("px"), modifier = Modifier.weight(1f))
                }
            }
        }
        LazyColumn(Modifier.align(Alignment.CenterHorizontally).widthIn(max = 720.dp).fillMaxWidth(), contentPadding = PaddingValues(vertical = 8.dp)) {
            items(state.projects, key = { it.id.toString() }) { item ->
                // Office's row: a rounded card, tap to open, hold for Rename and Delete.
                var rowMenu by remember { mutableStateOf(false) }
                val moreActions = stringResource(R.string.images_more_actions)
                Column(Modifier.senkoItemMotion(this, moves = rowsMove).fillMaxWidth().padding(horizontal = 18.dp)) {
                    Box {
                        Row(Modifier.fillMaxWidth().heightIn(min = 88.dp)
                            .combinedClickable(enabled = !state.busy, onClick = { model.open(item) }, onLongClickLabel = moreActions, onLongClick = { rowMenu = true })
                            .testTag("images.project.${item.title}")
                            .padding(vertical = 12.dp),
                            verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(16.dp)) {
                            val thumbnail = state.thumbnails[item.id]
                            // A light backing and hairline keep a white canvas visible on the card.
                            if (thumbnail != null) Image(thumbnail.asImageBitmap(), null, Modifier.size(width = 64.dp, height = 60.dp).clip(RoundedCornerShape(SenkoRadius.sm))
                                .background(MaterialTheme.colorScheme.surfaceContainerHigh).border(SenkoBorder.regular, MaterialTheme.colorScheme.outlineVariant, RoundedCornerShape(SenkoRadius.sm)))
                            else Box(Modifier.size(width = 64.dp, height = 60.dp), contentAlignment = Alignment.Center) {
                                Icon(Icons.Outlined.Image, null, Modifier.size(SenkoIconSize.display), tint = MaterialTheme.colorScheme.onSurface)
                            }
                            Column(Modifier.weight(1f)) {
                                Text(item.title, style = MaterialTheme.typography.titleMedium, maxLines = 2, overflow = TextOverflow.Ellipsis)
                                Text(android.text.format.DateUtils.getRelativeTimeSpanString(item.modified).toString(),
                                    style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
                            }
                            com.usesenko.app.ui.components.SenkoCircleButton(Icons.Outlined.MoreHoriz, moreActions, { rowMenu = true }, enabled = !state.busy)
                        }
                        HorizontalDivider(Modifier.align(Alignment.BottomCenter), color = MaterialTheme.colorScheme.outlineVariant)
                        SenkoMenu(rowMenu, { rowMenu = false }) {
                            SenkoMenuItem(
                                stringResource(R.string.images_rename),
                                onClick = { rowMenu = false; actionId = item.id.toString(); title = item.title; action = "Rename" },
                                icon = Icons.Outlined.Edit,
                            )
                            SenkoMenuItem(
                                stringResource(R.string.images_delete_action),
                                onClick = { rowMenu = false; actionId = item.id.toString(); action = "Delete" },
                                icon = Icons.Outlined.Delete,
                                tone = SenkoMenuTone.Destructive,
                            )
                        }
                    }
                    // Inline confirmation stays inside the safe pane, including with a hinge/IME.
                    if (project?.id == item.id) Column(Modifier.padding(horizontal = 16.dp).padding(bottom = 8.dp)) {
                        if (action == "Rename") SenkoField(stringResource(R.string.images_project_title), title, { title = it.take(80) }, modifier = Modifier.fillMaxWidth())
                        else Text(stringResource(R.string.images_delete_confirm_message, item.title))
                        Row(Modifier.padding(top = SenkoSpace.s8), horizontalArrangement = Arrangement.spacedBy(SenkoSpace.s8)) {
                            SenkoActionButton(stringResource(if (action == "Rename") R.string.images_confirm_rename else R.string.images_confirm_delete),
                                if (action == "Rename") Icons.Outlined.Check else Icons.Outlined.Delete, {
                                    if (action == "Rename") model.rename(item, title) else model.delete(item)
                                    actionId = null
                                }, if (action == "Rename") SenkoActionKind.Primary else SenkoActionKind.Destructive, SenkoActionSize.Compact,
                                enabled = !state.busy && (action != "Rename" || runCatching { ImagesStore.title(title) }.isSuccess))
                            SenkoActionButton(stringResource(R.string.images_cancel), Icons.Outlined.Close, { actionId = null }, SenkoActionKind.Secondary, SenkoActionSize.Compact)
                        }
                    }
                }
            }
        }
    }
}

/** The glyph for a layer row, from what the layer data exposes. */
internal fun layerKindIcon(layer: JSONObject): ImageVector {
    val kind = layer.optString("kind").lowercase()
    return when {
        layer.has("text") || "text" in kind -> Icons.Outlined.TextFields
        layer.has("children") || "group" in kind -> Icons.Outlined.Folder
        "shape" in kind || "path" in kind || "vector" in kind -> Icons.Outlined.Polyline
        "smart" in kind -> Icons.Outlined.Transform
        "adjust" in kind -> Icons.Outlined.Tune
        else -> Icons.Outlined.Image
    }
}

/** Icon names mirror the `android` column of src/shared/images/ui/tools.json. */
fun toolIconName(id: String): String = when (id) {
    "move" -> "OpenWith"
    "selection" -> "HighlightAlt"
    "crop" -> "Crop"
    "paint" -> "Brush"
    "erase" -> "AutoFixOff"
    "text" -> "TextFields"
    "paths" -> "Polyline"
    "adjustments" -> "Tune"
    "effects" -> "FilterVintage"
    "layers" -> "Layers"
    "channels" -> "ViewWeek"
    "commands" -> "Apps"
    else -> "Image"
}

fun toolIcon(id: String): ImageVector = when (toolIconName(id)) {
    "OpenWith" -> Icons.Outlined.OpenWith
    "HighlightAlt" -> Icons.Outlined.HighlightAlt
    "Crop" -> Icons.Outlined.Crop
    "AutoFixOff" -> Icons.Outlined.AutoFixOff
    "Brush" -> Icons.Outlined.Brush
    "TextFields" -> Icons.Outlined.TextFields
    "Polyline" -> Icons.Outlined.Polyline
    "Tune" -> Icons.Outlined.Tune
    "FilterVintage" -> Icons.Outlined.FilterVintage
    "Layers" -> Icons.Outlined.Layers
    "ViewWeek" -> Icons.Outlined.ViewWeek
    "Apps" -> Icons.Outlined.Apps
    else -> Icons.Outlined.Image
}

/** Width, height and revision captured when Image Size is opened. */
internal data class ImageSizeRequest(val width: Int, val height: Int, val identity: ImageIdentity?) {
    companion object {
        /** Saved as plain values, so an open Image Size dialog survives the Activity being recreated. */
        val Saver: androidx.compose.runtime.saveable.Saver<ImageSizeRequest?, Any> = androidx.compose.runtime.saveable.listSaver<ImageSizeRequest?, Any>(
            save = { request -> if (request == null) emptyList() else listOf(request.width, request.height,
                request.identity?.project?.toString() ?: "", request.identity?.session ?: 0L, request.identity?.revision ?: 0L) },
            restore = { values ->
                if (values.isEmpty()) null else ImageSizeRequest(values[0] as Int, values[1] as Int,
                    (values[2] as String).takeIf { it.isNotEmpty() }?.let { ImageIdentity(java.util.UUID.fromString(it), values[3] as Long, values[4] as Long) })
            })
    }
}

/** Image Size. Seeds its own draft each time it opens and owns the typed values until Apply. */
@Composable
// style: exception (Style composition: composes SenkoDialog and SenkoFields; its lock is a local selectable Row around the system Switch, as Style has no switch row yet; draws no control look of its own)
internal fun ImageSizeDialog(request: ImageSizeRequest, busy: Boolean, onDismiss: () -> Unit, onApply: (Int, Int) -> Unit) {
    var draft by rememberSaveable(stateSaver = ImagesImageSizeDraft.Saver) { mutableStateOf(ImagesImageSizeDraft.of(request.width, request.height)) }
    val number = KeyboardOptions(keyboardType = KeyboardType.Number)
    SenkoDialog(stringResource(R.string.images_image_size_title), null,
        listOf(
            SenkoDialogAction(stringResource(R.string.images_cancel), Icons.Outlined.Close, SenkoActionKind.Secondary, onClick = onDismiss),
            SenkoDialogAction(stringResource(R.string.images_apply), Icons.Outlined.Check, SenkoActionKind.Primary, enabled = draft.size != null && !busy,
                tag = "images.imageSize.apply") { draft.size?.let { (w, h) -> onApply(w, h) } },
        ),
        onDismiss = onDismiss,
    ) {
        Column(verticalArrangement = Arrangement.spacedBy(SenkoSpace.s8)) {
            SenkoField(stringResource(R.string.images_width), draft.width, { draft = draft.setWidth(it.take(5)) }, textStyle = SenkoType.body.leftToRight(),
                keyboardOptions = number, trailing = imagesUnit("px"), modifier = Modifier.fillMaxWidth().testTag("images.imageSize.width"))
            SenkoField(stringResource(R.string.images_height), draft.height, { draft = draft.setHeight(it.take(5)) }, textStyle = SenkoType.body.leftToRight(),
                keyboardOptions = number, trailing = imagesUnit("px"), modifier = Modifier.fillMaxWidth().testTag("images.imageSize.height"))
            Row(Modifier.fillMaxWidth().heightIn(min = SenkoControl.hitArea).selectable(draft.locked, role = Role.Switch, onClick = { draft = draft.withLocked(!draft.locked) })
                .testTag("images.imageSize.lock"), verticalAlignment = Alignment.CenterVertically) {
                Icon(if (draft.locked) Icons.Outlined.Lock else Icons.Outlined.LockOpen, null, tint = MaterialTheme.colorScheme.onSurfaceVariant)
                Spacer(Modifier.width(SenkoSpace.s12))
                Text(stringResource(R.string.images_keep_proportions), Modifier.weight(1f))
                Switch(draft.locked, null)
            }
            draft.message?.let { Text(stringResource(it), color = MaterialTheme.colorScheme.error, style = SenkoType.footnote, modifier = Modifier.testTag("images.imageSize.message")) }
        }
    }
}

/** Per-canvas input memory that outlives a gesture: the last tap (double tap) and stroke ids. */
private class ImagesCanvasMemory {
    var lastTap: Pair<Long, Offset>? = null
}

/** Where the blank slot is on the canvas (px; null: not shown), and its single tap waiting out the double-tap time. */
private class ImagesSlotBounds {
    var rect: Rect? = null
    var pending: kotlinx.coroutines.Job? = null
}

/**
 * What a canvas stroke was drawn against, captured when it begins (iOS twin: ImagesEditorView's gesturePath/version at
 * the stroke's start): the tool, the path and its hit, Move's grab, the hit radius and the scale (dp per document pixel);
 * its points once it ends, and Move's box as the drag left it.
 */
private class ImagesCanvasStroke(val inspector: ImagesTools.Inspector, val path: ImageVectorPath, val hit: VectorHit?,
    val move: ImagesMoveGrab?, val radius: Double, val scale: Double, val ink: Boolean, val crop: ImagesCropGrab? = null) {
    var points: List<VectorPoint> = emptyList()
    var frame: ImagesMoveFrame? = null
}

/**
 * A Move drag as it landed (iOS twin: ImagesEditorView.MoveDrag): the target and its box, which handle it holds (null moves
 * the box). [picks]: it landed outside the selected layer with Auto-Select on, so the layer under it ([layer], [rect]: the
 * canvas's guess from `layerBounds`) is picked on release, then moved.
 */
private class ImagesMoveGrab(val target: ImageTransformTarget?, val layer: Long?, val handle: ImagesHandle?, val rect: ImagesRect?, val angle: Double, val picks: Boolean)

/** A Crop drag as it landed (iOS twin: ImagesEditorView.CropDrag): which handle it holds (null moves the frame) and the frame then. */
private class ImagesCropGrab(val handle: ImagesHandle?, val rect: ImagesRect, val draft: ImagesCropDraft)

/** Where a Crop touch at [p] grabs: a handle resizes the frame, inside it moves it; outside grabs nothing (Crop has no rotate knob). */
private fun cropGrab(state: ImagesState, p: VectorPoint, scale: Double): ImagesCropGrab? {
    val draft = state.crop?.takeIf { state.inspector == ImagesTools.Inspector.CROP } ?: return null
    val point = ImagesPoint(p.x, p.y)
    val hit = ImagesCanvasGeometry.hit(point, draft.rect, draft.angle, scale)
    if (hit != null && hit != ImagesHandle.Rotate) return ImagesCropGrab(hit, draft.rect, draft)
    return if (ImagesCanvasGeometry.contains(draft.rect, draft.angle, point)) ImagesCropGrab(null, draft.rect, draft) else null
}

/** Where a Move touch at [p] grabs: a handle or the box of the selected layer, or (Auto-Select) the layer under it; null: nothing moves. */
private fun moveGrab(state: ImagesState, autoSelect: Boolean, p: VectorPoint, scale: Double): ImagesMoveGrab? {
    val point = ImagesPoint(p.x, p.y)
    val locked = state.moveLocked()
    // A locked layer never moves: its drag does nothing, though with Auto-Select a tap or drag still picks another layer.
    if (locked && !autoSelect) return null
    if (!locked && state.activeLayer() != null) state.transformTarget()?.let { target ->
        val (rect, angle) = state.moveBox(target)
        val handle = if (state.moveHandlesHidden) null else ImagesCanvasGeometry.hit(point, rect, angle, scale)
        if (handle != null || ImagesCanvasGeometry.contains(rect, angle, point) || !autoSelect) return ImagesMoveGrab(target, target.layer, handle, rect, angle, false)
    }
    val under = state.pickableAt(p.x, p.y)
    return ImagesMoveGrab(null, under?.id, null, under?.rect, 0.0, true)
}

/** One step of a pinch from the pointers that pan: (zoom ratio, centroid movement, current centroid), as calculateZoom/Pan. */
private fun pinchStep(changes: List<androidx.compose.ui.input.pointer.PointerInputChange>): Triple<Float, Offset, Offset>? {
    val live = changes.filter { it.pressed && it.previousPressed }
    if (live.isEmpty()) return null
    val n = live.size.toFloat()
    val now = live.fold(Offset.Zero) { a, c -> a + c.position } / n
    val before = live.fold(Offset.Zero) { a, c -> a + c.previousPosition } / n
    val spread = live.sumOf { (it.position - now).getDistance().toDouble() } / n
    val previous = live.sumOf { (it.previousPosition - before).getDistance().toDouble() } / n
    val ratio = if (live.size > 1 && previous > 0.0) (spread / previous).toFloat() else 1f
    return Triple(ratio, now - before, now)
}

@Composable
internal fun ImageCanvas(state: ImagesState, model: ImagesModel, modifier: Modifier, onAddImage: (Boolean) -> Unit = {},
                        onTouch: () -> Unit = {}) {
    // Zoom and pan live on the model (the bar under the canvas and the zoom keys set them too); another image or canvas
    // starts at Fit (ImagesModel.canvasShown).
    var zoom by model::canvasZoom
    var panX by model::canvasPanX
    var panY by model::canvasPanY
    val pasteboard = ImagesCanvasStyle.palette().pasteboard
    val backing = rememberCanvasBacking()
    // The blank slot's Add menu, and where the slot is on the canvas (px; null: not shown) for the gesture's tap.
    var slotMenu by remember { mutableStateOf(false) }
    val slotBounds = remember { ImagesSlotBounds() }
    // A Move drag or pending transform shows its staged render until the committed image replaces it.
    val stagedImage by model.staged.image.collectAsState()
    val bitmap = (stagedImage ?: state.preview)?.asImageBitmap()
    val accent = MaterialTheme.colorScheme.primary
    val canvasDescription = stringResource(R.string.images_canvas_description)
    val density = LocalDensity.current
    val touchRadius = with(density) {24.dp.toPx()}
    // The toolbar's band, plus what an open command form's sheet covers of the canvas: the image fits above both and
    // the toolbar rides on the sheet's top edge, so the live preview stays in view. A State, so gesture handlers read it live.
    var canvasBottom by remember { mutableFloatStateOf(Float.NaN) }
    val covered = model.formSheetTop?.takeIf { model.commandFormOpen && !canvasBottom.isNaN() }?.let { (canvasBottom - it).coerceAtLeast(0f) } ?: 0f
    // The band is the toolbar's only while it shows (a tool with options): with none the image fits the whole canvas.
    val optionsShown = hasOptions(state, model)
    // Ask Senko's sheet covers the bottom of the canvas: the image fits above it too (window px, as the panel reports).
    var canvasWindow by remember { mutableStateOf(0f to 0f) }
    val askCovered = model.askSheetTop?.let { (canvasWindow.first + canvasWindow.second - it).coerceAtLeast(0f) } ?: 0f
    val bandState = rememberUpdatedState(ImagesCanvasZoom.band(
        with(density) { ImagesCanvasZoom.bandDp(optionsShown).dp.toPx() } + covered, askCovered, canvasWindow.second,
        with(density) { ImagesCanvasZoom.LEAST_SHOWN_DP.dp.toPx() }))
    // The band's last state as the Fit was published with it: when it comes or goes, a chosen zoom keeps its real scale.
    val bandMemory = remember { booleanArrayOf(optionsShown) }
    val tapSlop = with(density) { 48.dp.toPx() }
    // Move's box during a drag, and released ones drawn (by stroke id) until the engine answers each.
    var moveDrag by remember {mutableStateOf<ImagesMoveFrame?>(null)}
    // A drag holds Crop's frame (the rule-of-thirds lines show meanwhile).
    var cropDragging by remember {mutableStateOf(false)}
    val moveHeld = remember(state.project?.id) { mutableStateMapOf<Int, ImagesMoveFrame>() }
    // The stroke or marquee in flight, and the finished ones held (drawn, by stroke id) until the engine answers each.
    val live = remember { mutableStateListOf<VectorPoint>() }
    val held = remember(state.project?.id) { mutableStateMapOf<Int, List<VectorPoint>>() }
    val strokes = remember(state.project?.id) { ImagesStrokes<ImagesCanvasStroke>() }
    // Any touch on the canvas (a stroke, a drag, a pinch): the ants hold still meanwhile.
    var touching by remember { mutableStateOf(false) }
    val memory = remember { ImagesCanvasMemory() }
    val scope = rememberCoroutineScope()
    val sampling = model.sampling != null
    // The canvas menu: where it was pressed (canvas pixels) once the model prepared it, and this canvas's presses.
    var menuAt by remember { mutableStateOf<Offset?>(null) }
    val presses = remember { ImagesMenuPresses() }
    // A command form's live preview is on the canvas: the selection and handle overlays step aside for it.
    val formPreview = model.commandFormOpen && stagedImage != null
    // Not while Ask Senko holds the image: nothing in the menu could run, and its preparation would wait out the request.
    val menuOk by rememberUpdatedState(!model.commandFormOpen && !state.askHolding)
    LaunchedEffect(state.project?.id, state.inspector, model.commandFormOpen) { menuAt = null; presses.invalidate() }
    // The gesture handler lives across commits (keyed on the project and tool only), so it reads the latest state here:
    // restarting it on every busy/revision change would drop a resting palm or cut a quick second stroke.
    val latest by rememberUpdatedState(state)
    val armed by rememberUpdatedState(sampling)
    val image = state.preview
    val latestImage by rememberUpdatedState(image)
    /** A Move drag that ends uncommitted (a pinch, the image changed, busy): the staged render goes back to the open transform's, or away. */
    fun abandonMove() {
        moveDrag = null
        val open = model.state.value.pending
        if (open != null) model.previewMove(open.target, open.rect, open.angle, final = true) else model.staged.cancel()
    }
    /**
     * Move's release (iOS twin: ImagesEditorView.finishMove): a tap picks (or, on no layer at all, puts the handles away);
     * a drag commits a move, opens or updates the pending transform, or — started on another layer — picks that layer
     * and moves it. Each runs with the identity the drag began on ([draft]).
     */
    fun releaseMove(c: ImagesCanvasStroke, draft: ImageIdentity, id: Int) {
        val grab = c.move ?: return
        val from = c.points.first(); val to = c.points.last()
        moveDrag = null
        if (from.distance(to) * c.scale < 4) {
            val open = model.state.value.pending
            if (open != null) {
                // Back to the open transform's frame (a jitter of the finger may have staged another).
                model.previewMove(open.target, open.rect, open.angle, final = true)
                // A tap inside the open transform keeps it; outside commits it (and may pick another layer).
                if (ImagesCanvasGeometry.contains(open.rect, open.angle, ImagesPoint(from.x, from.y))) return
            } else model.staged.cancel()
            model.tapMove(from.x, from.y)
            return
        }
        val frame = c.frame ?: return
        moveHeld[id] = frame
        val done: (ImageIdentity?) -> Unit = { scope.launch { moveHeld.remove(id) } }
        val start = grab.rect
        when {
            grab.target != null -> model.finishMove(grab.target, frame.rect, frame.angle, draft, done)
            grab.picks && start != null -> model.pickAndMove(from.x, from.y, frame.rect.x - start.x, frame.rect.y - start.y, draft, done)
            else -> moveHeld.remove(id)
        }
    }
    /** Carries out what [ImagesStrokes] decided for a stroke: commit it with its own draft, keep it queued, or drop it. */
    fun execute(end: ImagesStrokes.End<ImagesCanvasStroke>?) {
        when (end) {
            null, is ImagesStrokes.End.Queued -> Unit
            is ImagesStrokes.End.Cancelled -> { held.remove(end.stroke.id); if (end.stroke.context.inspector == ImagesTools.Inspector.MOVE) abandonMove() }
            is ImagesStrokes.End.Run -> {
                val c = end.stroke.context; val id = end.stroke.id
                val from = c.points.first(); val to = c.points.last()
                // Runs on the worker once the model has published this commit (with the identity it produced) or failed or
                // dropped it (null: nothing to follow, so a stroke queued behind it on the old revision is dropped); then
                // releases its ink and starts a queued stroke.
                val done: (ImageIdentity?) -> Unit = { result ->
                    strokes.committed(end.draft, result)
                    scope.launch { held.remove(id); val now = model.state.value; execute(strokes.next(now.identity, now.busy)) }
                }
                when (c.inspector) {
                    ImagesTools.Inspector.PAINT -> model.stroke(c.points.map { it.x.toFloat() to it.y.toFloat() }, model.brushSize, model.brushColor, model.erasing, draft = end.draft, done = done)
                    ImagesTools.Inspector.SELECTION -> model.select(from.x.toFloat() to from.y.toFloat(), to.x.toFloat() to to.y.toFloat(), draft = end.draft, done = done)
                    ImagesTools.Inspector.PATHS -> model.pathGesture(from, to, c.path, c.hit, end.draft)
                    ImagesTools.Inspector.MOVE -> releaseMove(c, end.draft, id)
                    else -> Unit
                }
            }
        }
    }
    // Other work finished: a stroke queued behind it can go.
    LaunchedEffect(state.busy) { if (!state.busy) { val now = model.state.value; execute(strokes.next(now.identity, now.busy)) } }
    /**
     * A long press or secondary click at [at] (canvas pixels; [doc]: document pixels, null off the image): once the model has
     * prepared it (an open transform committed unless the press is inside it, Move's Auto-Select pick, fresh enabled states),
     * the menu opens there. A newer press, the menu going away or 10 s of waiting for the worker makes it stale: nothing runs.
     */
    fun openMenu(at: Offset, doc: VectorPoint?) {
        val press = presses.press()
        menuAt = null
        model.prepareMenu(doc?.x, doc?.y, live = { press.live }) { ready ->
            scope.launch { if (ready && press.live) menuAt = at }
        }
    }
    fun frame(size: Size): ImagesCanvasFrame? = latestImage?.let { ImagesCanvasZoom.frame(size.width, size.height, it.width, it.height, bandState.value, zoom, panX, panY) }
    BackHandler(enabled = sampling) { model.sampling = null }
    val focus = remember { FocusRequester() }
    val touchKeys = rememberUpdatedState(onTouch)
    // Esc on a hardware keyboard cancels the eyedropper too (the canvas takes focus while it is armed); with Move's
    // transform open, Enter applies it and Esc cancels it.
    val transforming = state.inspector == ImagesTools.Inspector.MOVE && state.pending != null
    val cropping = state.inspector == ImagesTools.Inspector.CROP && state.crop != null
    LaunchedEffect(sampling, transforming, cropping) { if (sampling || transforming || cropping) runCatching { focus.requestFocus() } }
    BoxWithConstraints(modifier.onGloballyPositioned {
        canvasBottom = it.positionOnScreen().y + it.size.height
        canvasWindow = it.positionInWindow().y to it.size.height.toFloat()
    }.clipToBounds()
        // Any touch on the canvas ends an open layer rename (commits it), before the touch does anything else.
        .pointerInput(model) {
            awaitEachGesture {
                awaitFirstDown(requireUnconsumed = false, pass = androidx.compose.ui.input.pointer.PointerEventPass.Initial)
                if (model.layerRename.current != null) model.commitLayerRename()
                // The hardware keys come back to the editor (a field elsewhere had them).
                touchKeys.value()
            }
        }
        .focusRequester(focus).focusable(enabled = sampling || transforming || cropping)
        .onPreviewKeyEvent {
            if (it.type != KeyEventType.KeyDown) false
            else if (armed && it.key == Key.Escape) { model.sampling = null; true }
            else if (latest.pending != null && it.key == Key.Escape) { model.cancelPending(); true }
            else if (latest.pending != null && (it.key == Key.Enter || it.key == Key.NumPadEnter)) { model.commitPending(); true }
            else if (latest.inspector == ImagesTools.Inspector.CROP && latest.crop != null && it.key == Key.Escape) { model.cancelCrop(); true }
            else if (latest.cropCanApply() && (it.key == Key.Enter || it.key == Key.NumPadEnter)) { model.applyCrop(latest.identity); true }
            else false
        }) {
        val fitDp = image?.let { ImagesCanvasZoom.fitScale(constraints.maxWidth.toFloat(), constraints.maxHeight.toFloat(), it.width, it.height, bandState.value) / density.density } ?: 1f
        // The wide header shows the real scale too.
        val shown = if (image != null) fitDp * ImagesCanvasZoom.clamp(zoom) else Float.NaN
        SideEffect {
            if (model.canvasScale != shown && !(shown.isNaN() && model.canvasScale.isNaN())) model.canvasScale = shown
            if (image != null && model.canvasFitScale != fitDp) {
                // The band came or went: Fit refits; any other zoom keeps what it shows.
                if (bandMemory[0] != optionsShown) model.canvasZoom = ImagesCanvasZoom.keepScale(model.canvasZoom, model.canvasFitted, model.canvasFitScale, fitDp)
                model.canvasFitScale = fitDp
            }
            bandMemory[0] = optionsShown
        }
        // The pasteboard: the canvas area around the document.
        Canvas(Modifier.fillMaxSize().background(pasteboard).semantics { contentDescription = canvasDescription }.testTag("images.canvas")
            .pointerInput(state.project?.id,state.inspector) {
                fun box() = Size(size.width.toFloat(), size.height.toFloat())
                fun point(position:Offset):VectorPoint {
                    val f=frame(box())?:return VectorPoint(0.0,0.0)
                    return VectorPoint(((position.x-f.left)/f.scale).toDouble(),((position.y-f.top)/f.scale).toDouble())
                }
                val tool=latest.inspector in setOf(ImagesTools.Inspector.PAINT,ImagesTools.Inspector.SELECTION,ImagesTools.Inspector.PATHS,ImagesTools.Inspector.MOVE,ImagesTools.Inspector.CROP)
                /** The press's point in document pixels, null off the image. */
                fun documentPoint(position:Offset):VectorPoint? {
                    val doc=latestImage?:return null
                    val p=point(position)
                    return p.takeIf {frame(box())!=null&&it.x in 0.0..doc.width.toDouble()&&it.y in 0.0..doc.height.toDouble()}
                }
                awaitEachGesture {
                    val down=awaitFirstDown(requireUnconsumed=false)
                    // A new touch overtakes a slot tap still waiting to see whether it is a double tap.
                    slotBounds.pending?.cancel();slotBounds.pending=null
                    // This gesture's view of the tool, taken as it lands; each stroke captures the model itself (begin).
                    val inspector=latest.inspector
                    val sample=armed
                    // A new press closes the menu and overtakes a menu press still being prepared.
                    presses.invalidate();menuAt=null
                    // Long press and secondary click open the canvas menu, except where a press draws (Brush, Select, Paths,
                    // Text, Crop), with the eyedropper armed, or behind a command form.
                    val menus=menuOk&&ImagesMenu.allowed(inspector,sample)
                    if(currentEvent.buttons.isSecondaryPressed) {
                        if(menus)openMenu(down.position,documentPoint(down.position))
                        drainGesture()
                        return@awaitEachGesture
                    }
                    // While the eyedropper is armed every tool's tap samples (a drag pans instead).
                    // Crop only edits where the touch lands on its frame (elsewhere it pans and pinches like any other canvas).
                    val grabsCrop=inspector!=ImagesTools.Inspector.CROP||cropGrab(latest,point(down.position),frame(box())?.let {(it.scale/density.density).toDouble()}?:1.0)!=null
                    val edits=sample||tool&&grabsCrop
                    val fits=ImagesCanvasZoom.doubleTapFits(inspector,sample)
                    val radius=frame(box())?.let {touchRadius.toDouble()/it.scale.coerceAtLeast(0.0001f)}?:24.0
                    // Dp per document pixel: the shared geometry's handle sizes and slop are in points (dp).
                    val scale=frame(box())?.let {(it.scale/density.density).toDouble()}?:1.0
                    val types=mutableMapOf(down.id to ImagesCanvasInput.pointer(down.type))
                    val palms=mutableSetOf<PointerId>()
                    var tracker:PointerId?=null
                    var editing=false;var multi=false;var moved=false;var up=down.uptimeMillis
                    val points=mutableListOf<VectorPoint>()
                    var stroke:ImagesStrokes.Stroke<ImagesCanvasStroke>?=null
                    touching=true
                    // Adjust's look tiles wait while a finger is on the canvas.
                    model.gestureBegan()
                    fun ink()=stroke?.context?.ink==true
                    fun begin(id:PointerId,at:Offset) {
                        tracker=id;editing=true;val p=point(at)
                        points.clear();points+=p
                        stroke=null
                        if(sample)return
                        // The stroke's own capture: the identity it is drawn on, and the path/target/hit it edits.
                        val now=model.state.value
                        val ink=inspector in setOf(ImagesTools.Inspector.PAINT,ImagesTools.Inspector.SELECTION)
                        val path=now.path()
                        val grab=if(inspector==ImagesTools.Inspector.MOVE)moveGrab(now,model.autoSelect,p,scale)else null
                        val crop=if(inspector==ImagesTools.Inspector.CROP)cropGrab(now,p,scale)else null
                        stroke=strokes.begin(now.identity,ImagesCanvasStroke(inspector,path,path.hit(p,radius,now.pathAnchor),grab,radius,scale,ink,crop),rebasable=ink)
                        if(crop!=null)cropDragging=true
                        grab?.rect?.let {moveDrag=ImagesMoveFrame(it,grab.angle)}
                        // The previous strokes' held ink stays until their own answers arrive.
                        if(ink) {live.clear();live.add(p)}
                    }
                    /** The drag ends uncommitted. [restore]: a pinch or palm took over, so Crop's frame goes back to where the drag found it (not when the image changed under it: that reset the frame already). */
                    fun cancel(restore:Boolean=true) {
                        editing=false;tracker=null;if(ink())live.clear()
                        stroke?.let {st->st.context.crop?.let {g->if(restore)model.restoreCrop(g.draft,st.identity)}}
                        if(stroke?.context?.inspector==ImagesTools.Inspector.MOVE)abandonMove()
                        // A crop drag keeps the frame where the finger left it; only the lines go.
                        cropDragging=false
                        stroke=null
                    }
                    /** Move's box follows the finger (handles via the shared geometry, corners aspect-locked; a move snaps). */
                    fun updateMove(c:ImagesCanvasStroke,from:VectorPoint,to:VectorPoint) {
                        val grab=c.move?:return;val start=grab.rect?:return
                        var (rect,angle)=ImagesCanvasGeometry.drag(grab.handle,ImagesPoint(from.x,from.y),ImagesPoint(to.x,to.y),start,grab.angle,lockAspect=true)
                        var guides=emptyList<ImagesGuide>()
                        val doc=latestImage
                        if(grab.handle==null&&angle==0.0&&model.snapEnabled&&doc!=null) {
                            val others=model.state.value.layerBounds().filter {it.id!=grab.layer}.map {it.rect}
                            val snap=ImagesCanvasGeometry.snap(rect,doc.width.toDouble(),doc.height.toDouble(),others,c.scale)
                            rect=rect.offset(snap.dx,snap.dy);guides=snap.guides
                        }
                        c.frame=ImagesMoveFrame(rect,angle,guides);moveDrag=c.frame
                        grab.target?.let {model.previewMove(it,rect,angle,final=false)}
                    }
                    /** Crop's frame follows the finger: every handle drag or move goes through the shared geometry (aspect-locked when set). */
                    fun updateCrop(c:ImagesCanvasStroke,from:VectorPoint,to:VectorPoint) {
                        val grab=c.crop?:return;val draft=model.state.value.crop?:return
                        val moved=ImagesCanvasGeometry.drag(grab.handle,ImagesPoint(from.x,from.y),ImagesPoint(to.x,to.y),grab.rect,draft.angle,lockAspect=draft.aspect!=null)
                        model.setCropRect(moved.rect,slide=grab.handle==null)
                    }
                    fun commit() {
                        editing=false;tracker=null
                        val from=points.first();val to=points.last()
                        if(sample) {scope.launch {model.pickSample(to.x.toFloat(),to.y.toFloat())};return}
                        val current=stroke?:return
                        stroke=null
                        val c=current.context
                        // A crop drag was applied to the draft as it went: nothing to send (✓ does that).
                        if(c.inspector==ImagesTools.Inspector.CROP) {cropDragging=false;return}
                        if(c.inspector==ImagesTools.Inspector.SELECTION&&from.distance(to)<=0.01) {if(c.ink)live.clear();return}
                        // Nothing to grab (a locked layer without Auto-Select): the drag did nothing.
                        if(c.inspector==ImagesTools.Inspector.MOVE&&c.move==null)return
                        c.points=points.toList()
                        if(c.ink) {held[current.id]=c.points;live.clear()}
                        val now=model.state.value
                        execute(strokes.end(current,now.identity,now.busy))
                    }
                    /** A pointer landing: the palm policy decides (ImagesCanvasInput.start). */
                    fun land(id:PointerId,at:Offset,pressed:List<PointerId>) {
                        val type=types.getValue(id)
                        if(!edits||multi)return
                        val sameType=pressed.count {it !in palms&&types[it]==type}
                        when(ImagesCanvasInput.start(tracker?.let {types[it]},type,sameType)) {
                            SlideCanvas.Start.TRACK-> {
                                // A stylus starting a stroke makes every other touch already down a palm.
                                if(type==SlideCanvas.Pointer.STYLUS)palms+=pressed.filter {it!=id}
                                begin(id,at)
                            }
                            SlideCanvas.Start.IGNORE->palms+=id
                            SlideCanvas.Start.REPLACE-> {cancel();palms+=pressed.filter {it!=id};begin(id,at)}
                            SlideCanvas.Start.CANCEL-> {cancel();multi=true}
                        }
                    }
                    var last=down.uptimeMillis
                    try {
                        land(down.id,down.position,listOf(down.id))
                        do {
                            // A press that hasn't moved past the touch slop by the long-press time opens the menu: the stroke
                            // or Move drag under it is cancelled uncommitted (Move's frame goes back), and the rest of the
                            // gesture does nothing.
                            val waiting=menus&&!multi&&!moved&&palms.isEmpty()&&types.size==1
                            val event=if(!waiting)awaitPointerEvent()
                                else withTimeoutOrNull((viewConfiguration.longPressTimeoutMillis-(last-down.uptimeMillis)).coerceAtLeast(1L)) {awaitPointerEvent()}
                            if(event==null) {
                                if(editing)cancel()
                                openMenu(down.position,documentPoint(down.position))
                                drainGesture()
                                return@awaitEachGesture
                            }
                            last=event.changes.firstOrNull()?.uptimeMillis?:last
                            val pressed=event.changes.filter {it.pressed}.map {it.id}
                            for(change in event.changes) if(change.changedToDownIgnoreConsumed()&&change.id!=down.id) {
                                types[change.id]=ImagesCanvasInput.pointer(change.type)
                                land(change.id,change.position,pressed)
                            }
                            val trackerChange=tracker?.let {t->event.changes.firstOrNull {it.id==t}}
                            // The image changed under the stroke (Senko, undo): it stops, uncommitted.
                            if(editing&&stroke?.let {!strokes.valid(it,model.state.value.identity)}==true) {cancel(restore=false);multi=true}
                            if(editing&&trackerChange!=null) {
                                trackerChange.historical.forEach {points+=point(it.position);if(ink())live.add(points.last())}
                                points+=point(trackerChange.position);if(ink())live.add(points.last())
                                stroke?.context?.let {if(it.inspector==ImagesTools.Inspector.MOVE&&trackerChange.pressed)updateMove(it,points.first(),points.last())}
                                stroke?.context?.let {if(it.inspector==ImagesTools.Inspector.CROP&&trackerChange.pressed&&!model.state.value.busy)updateCrop(it,points.first(),points.last())}
                                // The armed eyedropper samples on a tap only: a drag pans instead.
                                if(sample&&(trackerChange.position-down.position).getDistance()>viewConfiguration.touchSlop) {cancel();multi=true}
                                else if(!trackerChange.pressed)commit()
                            }
                            // A finger or stylus edit pans nothing; otherwise the non-palm pointers pan and pinch.
                            if(!editing) {
                                val panning=ImagesCanvasInput.panPointers(event.changes.filter {it.pressed}.map {it.id.value to (types[it.id]?:SlideCanvas.Pointer.FINGER)},
                                    palms.map {it.value}.toSet(),stylusDrawing=false).toSet()
                                pinchStep(event.changes.filter {it.id.value in panning})?.let {(ratio,pan,centroid)->
                                    val to=ImagesCanvasZoom.clamp(zoom*ratio)
                                    val cx=size.width/2f+panX;val cy=ImagesCanvasZoom.room(size.height.toFloat(),bandState.value)/2f+panY
                                    val (sx,sy)=ImagesCanvasZoom.focalShift(centroid.x-cx,centroid.y-cy,zoom,to)
                                    zoom=to
                                    panX=(panX+sx+pan.x).coerceIn(-size.width*zoom,size.width*zoom)
                                    panY=(panY+sy+pan.y).coerceIn(-size.height*zoom,size.height*zoom)
                                }
                            }
                            event.changes.firstOrNull {it.id==down.id}?.let {if((it.position-down.position).getDistance()>viewConfiguration.touchSlop)moved=true;up=it.uptimeMillis}
                            event.changes.forEach {it.consume()}
                        } while(event.changes.any {it.pressed})
                        // A plain tap where a tap doesn't edit: a second one soon after, near it, fits the image.
                        val tap=!multi&&!moved&&palms.isEmpty()&&types.size==1&&up-down.uptimeMillis<viewConfiguration.longPressTimeoutMillis
                        val last=memory.lastTap
                        var second=false
                        memory.lastTap=if(tap&&fits) {
                            if(last!=null&&down.uptimeMillis-last.first<viewConfiguration.doubleTapTimeoutMillis&&(down.position-last.second).getDistance()<tapSlop) {
                                second=true;model.zoom(ImagesCanvasZoom.Step.FIT);null
                            } else up to down.position
                        } else null
                        // The blank slot takes only a single tap, with no canvas tool open (iOS: its tap waits for the double
                        // tap to fail): once no second tap came, the Add menu opens. Every other gesture on it is the canvas's.
                        if(tap&&!second&&!sample&&ImagesBlankRule.slotTakesTouches(inspector)&&slotBounds.rect?.contains(down.position)==true) {
                            slotBounds.pending=scope.launch {
                                kotlinx.coroutines.delay(viewConfiguration.doubleTapTimeoutMillis)
                                slotBounds.pending=null
                                if(!latest.busy)slotMenu=true
                            }
                        }
                    } finally {touching=false;model.gestureEnded();live.clear();if(stroke!=null&&stroke?.context?.inspector==ImagesTools.Inspector.MOVE)abandonMove();moveDrag=null;cropDragging=false}
                }
            }) {
            bitmap?.let { image ->
                val f=frame(size)?:return@let
                val w = image.width * f.scale; val h = image.height * f.scale
                val left = f.left
                val top = f.top
                // Edge and shadow just outside the pixels, the checkerboard (8 dp on screen at any zoom) under them; only
                // the part in view is drawn.
                drawDocumentBacking(left, top, w, h, backing)
                withTransform({ translate(left, top) }) {
                    drawImage(image, dstSize = IntSize(w.roundToInt().coerceAtLeast(1), h.roundToInt().coerceAtLeast(1)))
                }
                if(!formPreview)drawEditingOverlay(state,f.scale,left,top,accent)
            }
        }
        // Move's box: the drag, a released one waiting for its answer, else the selected layer's (not on a locked layer).
        val moveFrame = if (state.inspector != ImagesTools.Inspector.MOVE || sampling || formPreview) null
            else moveDrag ?: moveHeld.values.lastOrNull() ?: state.transformTarget()?.takeIf { state.moveHandlesShown() }?.let { t ->
                state.moveBox(t).let { (rect, angle) -> ImagesMoveFrame(rect, angle) } }
        val cropFrame = state.crop?.takeIf { state.inspector == ImagesTools.Inspector.CROP && !sampling }?.let { ImagesCropOverlay(it.rect, it.angle, cropDragging) }
        if (!formPreview) ImagesCanvasOverlay(state, model, live, held.values, touching || held.isNotEmpty(), ::frame, cropFrame, Modifier.fillMaxSize())
        if (moveFrame != null && image != null) ImagesMoveBox(moveFrame, ImagesCanvasZoom.frame(constraints.maxWidth.toFloat(), constraints.maxHeight.toFloat(),
            image.width, image.height, bandState.value, zoom, panX, panY))
        // The blank image's Add slot, centred on the document (it follows pan and zoom), drawn only: the gesture above owns
        // its touches. Not while a command form's preview is shown, nor on a document too small on screen to hold it.
        val slotDoc = if (state.blank && image != null && !formPreview) ImagesCanvasZoom.frame(constraints.maxWidth.toFloat(),
            constraints.maxHeight.toFloat(), image.width, image.height, bandState.value, zoom, panX, panY) else null
        val slotWidth = slotDoc?.let { ImagesBlankRule.slotWidth(image!!.width * it.scale / density.density, image.height * it.scale / density.density) }
        if (slotDoc != null && slotWidth != null) {
            val docW = image!!.width * slotDoc.scale; val docH = image.height * slotDoc.scale
            val cx = slotDoc.left + docW / 2; val cy = slotDoc.top + docH / 2
            Box(Modifier.physicalPosition { size ->
                val at = IntOffset((cx - size.width / 2f).roundToInt(), (cy - size.height / 2f).roundToInt())
                slotBounds.rect = Rect(at.x.toFloat(), at.y.toFloat(), (at.x + size.width).toFloat(), (at.y + size.height).toFloat())
                at
            }.width(slotWidth.dp)) {
                ImagesBlankSlot(ImagesBlankRule.slotCompact(docW / density.density, docH / density.density), { if (!state.busy) slotMenu = true },
                    Modifier.fillMaxWidth())
                ImagesAddMenus(state, model, onAddImage, slotMenu) { slotMenu = false }
            }
        } else slotBounds.rect = null
        val slotShown = slotDoc != null && slotWidth != null
        LaunchedEffect(slotShown) { if (!slotShown) { slotMenu = false; slotBounds.pending?.cancel(); slotBounds.pending = null } }
        menuAt?.let { at ->
            // The press point is physical canvas coordinates.
            Box(Modifier.physicalPosition { IntOffset(at.x.roundToInt(), at.y.roundToInt()) }) {
                ImagesCanvasMenu(state, model) { menuAt = null; presses.invalidate() }
            }
        }
        ImagesCanvasTools(state, model, compact = maxWidth < 440.dp,
            modifier = Modifier.align(Alignment.BottomCenter).padding(start = 12.dp, end = 12.dp, top = 12.dp,
                bottom = 12.dp + with(density) { covered.toDp() }))
    }
}


/** Consumes the rest of a gesture (after its menu opened): nothing under it draws, pans or picks. */
private suspend fun AwaitPointerEventScope.drainGesture() {
    do {
        val event = awaitPointerEvent()
        event.changes.forEach { it.consume() }
    } while (event.changes.any { it.pressed })
}

/**
 * Move's box through the shared [EditorTransformBox]: Slides-style handles (2-dp ember outline, eight 12-dp paper handles
 * ringed in 2-dp ember, edge ones dropping on a tiny box per the shared geometry, the 12-dp ember rotate knob on its stem),
 * dashed ember snap guides, and the `W × H px` chip under its lowest corner. [f] maps document pixels to this canvas.
 */
@Composable
private fun ImagesMoveBox(move: ImagesMoveFrame, f: ImagesCanvasFrame) {
    fun at(x: Double, y: Double) = Offset(f.left + x.toFloat() * f.scale, f.top + y.toFloat() * f.scale)
    val density = LocalDensity.current.density
    // The shared geometry measures in points (dp here): screen dp per document pixel.
    val handles = ImagesCanvasGeometry.handles(move.rect, move.angle, (f.scale / density).toDouble())
        .mapNotNull { (handle, p) -> EditorBoxHandle.byWire(handle.wire)?.let { it to at(p.x, p.y) } }.toMap()
    val guides = move.guides.map { g ->
        val lo = minOf(g.from, g.to); val hi = maxOf(g.from, g.to)
        if (g.vertical) EditorBoxGuide.Vertical(at(g.position, 0.0).x, at(0.0, lo).y..at(0.0, hi).y)
        else EditorBoxGuide.Horizontal(at(0.0, g.position).y, at(lo, 0.0).x..at(hi, 0.0).x)
    }
    EditorTransformBox(moveCorners(move.rect, move.angle).map { at(it.x, it.y) }, handles, guides,
        stringResource(R.string.editor_dimensions, move.rect.w.roundToInt(), move.rect.h.roundToInt()), "images.move.chip")
}

/** An engine colour-channel name ("Red") as people read it; other names (CMYK, Lab) stay as the engine gives them. */
@Composable
internal fun channelDisplayName(name: String): String = when (name) {
    "Red" -> stringResource(R.string.images_channel_red)
    "Green" -> stringResource(R.string.images_channel_green)
    "Blue" -> stringResource(R.string.images_channel_blue)
    else -> name
}

private fun exportMime(format: String): String = when (format) {
    "jpg" -> "image/jpeg"; "webp" -> "image/webp"; "tiff" -> "image/tiff"; "psd" -> "image/vnd.adobe.photoshop"; else -> "image/png"
}
