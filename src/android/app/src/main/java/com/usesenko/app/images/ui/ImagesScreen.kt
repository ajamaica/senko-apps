package com.usesenko.app.images.ui

import com.usesenko.app.ui.theme.senkoItemMotion
import com.usesenko.app.ui.components.SenkoNavigationBar
import com.usesenko.app.ui.components.SenkoIconTone
import com.usesenko.app.ui.theme.SenkoType
import com.usesenko.app.ui.theme.SenkoIconSize
import com.usesenko.app.ui.theme.SenkoSpace
import com.usesenko.app.ui.theme.SenkoRadius
import com.usesenko.app.ui.theme.SenkoControl
import com.usesenko.app.ui.theme.SenkoBorder
import com.usesenko.app.ui.components.SenkoIconButton
import com.usesenko.app.ui.components.SenkoChoiceRow
import com.usesenko.app.ui.components.SenkoStackedToolButton
import com.usesenko.app.ui.components.SenkoAskButton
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
import androidx.compose.ui.input.key.onKeyEvent
import androidx.compose.ui.focus.focusTarget
import androidx.compose.ui.focus.onFocusChanged
import androidx.compose.ui.platform.LocalView
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.platform.LocalLayoutDirection
import androidx.compose.ui.input.key.type
import androidx.compose.ui.graphics.Color
import org.json.JSONObject
import org.json.JSONArray
import com.usesenko.app.images.canRedoNow
import com.usesenko.app.images.canUndoNow
import com.usesenko.app.images.*
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material3.*
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.outlined.Redo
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
import androidx.compose.ui.layout.onSizeChanged
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.testTagsAsResourceId
import com.usesenko.app.decks.slidesStripVisibility
import com.usesenko.app.ui.editor.panel.EditorChatPanelPlacement
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.material.icons.automirrored.outlined.ArrowBack
import androidx.compose.material.icons.automirrored.outlined.ArrowRight
import androidx.compose.material.icons.automirrored.outlined.RotateLeft
import androidx.compose.material.icons.automirrored.outlined.RotateRight
import com.usesenko.app.R
import com.usesenko.app.ui.components.SenkoBanner
import com.usesenko.app.ui.components.SenkoBannerAction
import com.usesenko.app.ui.editor.EditorHeaderCapsule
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
import com.usesenko.app.ui.editor.panel.askSenkoWorking
import com.usesenko.app.ui.editor.panel.askSenkoWorkingState
import com.usesenko.app.ui.components.SenkoMenuItem
import com.usesenko.app.ui.components.SenkoMenuTrailing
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
                exporter.launch("Image.${state.exportFormat}")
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
        // Insets and hinge bounds share Activity-window coordinates. All controls, including errors
        // and inspectors, stay inside the chosen safe pane; folding never replaces the ViewModel.
        // While Ask Senko's panel is open only the panel avoids the keyboard (Sheets' rule; iOS: the editor ignores the
        // keyboard while the panel is open): its field raising the keyboard would shrink the panel's container, and a sheet
        // that short would take the short-window rule (one-row header, a short half) only while typing.
        val askShown = state.project != null && model.askOpen
        BoxWithConstraints(Modifier.fillMaxSize().systemBarsPadding().displayCutoutPadding().then(if (askShown) Modifier else Modifier.imePadding())) {
            val density = LocalDensity.current
            var origin by remember { mutableStateOf(Offset.Zero) }
            val width = with(density) { maxWidth.roundToPx() }
            val height = with(density) { maxHeight.roundToPx() }
            val bounds = ImagesLayout.Rect(origin.x.roundToInt(), origin.y.roundToInt(), origin.x.roundToInt() + width, origin.y.roundToInt() + height)
            // The layout rule sees the soft keyboard's share of the height added back, so typing never flips the layout. With
            // the panel open the area isn't IME-padded, so there is nothing to add back.
            val imePx = if (askShown) 0 else WindowInsets.ime.getBottom(density)
            val navigationPx = WindowInsets.navigationBars.getBottom(density)
            val largeFont = ImagesEditorLayout.largeFont(density.fontScale)
            // Tabletop (the editor only): a half-open fold across the window splits the whole area at its crease, so the
            // area is not cut to one side of that fold as safePane would. Derived from the fold state (it changes only with
            // the window's layout info) and the area; anything else keeps the safe pane.
            val anyWindow = ImagesEditorLayout.tabletopAnyWindow
            val tabletopCrease = remember(state.project != null, folds, bounds, height + (imePx - navigationPx).coerceAtLeast(0), density.density, anyWindow, largeFont) {
                val layoutPx = height + (imePx - navigationPx).coerceAtLeast(0)
                ImagesEditorLayout.crease(folds, bounds, layoutPx, density.density, anyWindow)?.takeIf { crease ->
                    state.project != null && ImagesEditorLayout.mode(width / density.density, layoutPx / density.density, largeFont, crease) == ImagesLayoutMode.TABLETOP
                }
            }
            // Ask Senko's panel (phase 4) takes the shared placement: beyond a vertical hinge it takes the pane the editor
            // leaves (the editor keeps the reading-start pane, open or not, so the canvas never moves); a tablet-sized
            // window gets the side column, with the editor moved over; a phone the sheet over the editor, below its bar.
            // Tabletop uses the shared placement too (the plan's decision: it has no horizontal-hinge input).
            val rtl = LocalLayoutDirection.current.startsOnRight
            val configuration = LocalConfiguration.current
            val verticalHinge = if (tabletopCrease != null || state.project == null) null
                else ImagesLayout.verticalHinge(bounds, hinges)?.let { it.left until it.right }
            val askPlacement = EditorChatPanelPlacement.resolve(configuration.screenWidthDp.toFloat(), configuration.screenHeightDp.toFloat(),
                verticalHinge, LocalView.current.rootView.width, rtl)
            val askSidePx = (askPlacement as? EditorChatPanelPlacement.Side)?.takeIf { askShown }?.let { with(density) { it.widthDp.dp.roundToPx() } } ?: 0
            val editorPane = if (tabletopCrease != null) bounds else if (state.project == null) ImagesLayout.safePane(bounds, hinges)
                else ImagesLayout.editorPane(bounds, hinges, rtl)
            // The side column's room comes off the editor's trailing edge (the right in LTR): the layout fits what is left.
            val pane = if (askSidePx == 0) editorPane else if (rtl) editorPane.copy(left = minOf(editorPane.right, editorPane.left + askSidePx))
                else editorPane.copy(right = maxOf(editorPane.left, editorPane.right - askSidePx))
            Box(Modifier.fillMaxSize().onGloballyPositioned { origin = it.positionInWindow() }) {
                // The pane is a physical window rect (hinges); offset would mirror it in RTL.
                Column(Modifier.physicalPosition { IntOffset(pane.left - bounds.left, pane.top - bounds.top) }
                    .size(with(density) { pane.width.toDp() }, with(density) { pane.height.toDp() }).testTag("images.editor.area")
                    // The list lines up with Videos, Terminal and Office (16dp cards, 20dp title); the editor keeps its 12dp margin.
                    .then(if (state.project == null) Modifier else Modifier.padding(horizontal = 12.dp))) {
                    if (state.project == null) {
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
                    }
                    if (state.busy) SenkoProgressBar(Modifier.fillMaxWidth())
                    state.error?.let { error ->
                        Column(Modifier.fillMaxWidth().heightIn(max = 160.dp).verticalScroll(rememberScrollState())
                            .then(if (state.project == null) Modifier.padding(horizontal = 16.dp) else Modifier)) {
                            Text(error, color = MaterialTheme.colorScheme.error)
                            SenkoActionButton(stringResource(R.string.images_dismiss), Icons.Outlined.Close, { model.error(null) }, SenkoActionKind.Secondary,
                                SenkoActionSize.Compact, modifier = Modifier.testTag("images.error.dismiss"))
                        }
                    }
                    if (state.project == null) { if (!singleImage) Library(state, model, creatingImage, { creatingImage = it }) { photos -> chooseImage(false, photos) } }
                    else {
                        // The layout is a pure function of the pane (ImagesEditorLayout); the soft keyboard's share of the
                        // height is added back, so typing never flips wide to compact.
                        val widthDp = with(density) { pane.width.toDp() }.value
                        val heightDp = with(density) { pane.height.toDp() }.value
                        val imeDp = with(density) { imePx.toDp() }.value
                        val navigationDp = with(density) { navigationPx.toDp() }.value
                        val mode = if (tabletopCrease != null) ImagesLayoutMode.TABLETOP
                            else ImagesEditorLayout.mode(widthDp, ImagesEditorLayout.layoutHeight(heightDp, imeDp, navigationDp), largeFont, crease = null,
                                wideMinWidth = ImagesEditorLayout.wideMinWidth)
                        // Tabletop's flat half: below the crease; with the soft keyboard up the strip steps aside and the
                        // panel keeps room above the keyboard (a hardware keyboard has no IME inset: the strip stays).
                        val split = tabletopCrease?.let { ImagesEditorLayout.tabletopSplit(heightDp, it, keyboard = imeDp > navigationDp + 1f) }
                        Editor(state, model, mode, widthDp.toInt(), heightDp.toInt(), split,
                            askSheet = askShown && askPlacement == EditorChatPanelPlacement.Sheet) { photos -> chooseImage(true, photos) }
                    }
                }
                // Beside the editor or beyond the hinge: over the whole window area (the sheet hangs in the editor, below).
                if (askShown && askPlacement != EditorChatPanelPlacement.Sheet) ImagesAskPanelView(model, verticalHinge)
            }
        }
    }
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

/**
 * Whether the library's rows slide to their new places: they do when the images change, and not when the inline
 * confirmation opens or closes, which would leave a row drawn over its buttons.
 */
private class LibraryRowMotion {
    private var images: List<Any> = emptyList()
    private var confirming: Any? = null
    private var moves = true

    fun rowsMove(images: List<Any>, confirming: Any?): Boolean {
        if (images != this.images) moves = true else if (confirming != this.confirming) moves = false
        this.images = images
        this.confirming = confirming
        return moves
    }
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
    val rowMotion = remember { LibraryRowMotion() }
    val rowsMove = rowMotion.rowsMove(state.projects.map { it.id }, project?.let { it.id to action })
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

@Composable
private fun ColumnScope.Editor(state: ImagesState, model: ImagesModel, mode: ImagesLayoutMode, widthDp: Int, heightDp: Int, split: ImagesTabletopSplit?,
                               askSheet: Boolean, onAddImage: (Boolean) -> Unit) {
    val wide = mode == ImagesLayoutMode.WIDE
    // Move's Position & size lives here, above the layouts, so it stays open (with its typed values) across rotation,
    // folding and the switch between the compact bar and the wide panel.
    var positioning by rememberSaveable(stateSaver = ImagesMovePositionRequest.Saver) { mutableStateOf<ImagesMovePositionRequest?>(null) }
    val position = { positioning = ImagesMovePositionRequest.of(model.state.value) }
    positioning?.let { request -> ImagesMovePositionDialog(state, model, request) { positioning = null } }
    LaunchedEffect(state.inspector) { if (state.inspector != ImagesTools.Inspector.MOVE) positioning = null }
    // So do the image's Rename (the title is in the bar on wide, in its own row on the phone), the colour sheet and the tab.
    var renamingImage by rememberSaveable { mutableStateOf(false) }
    // Photos' rename: the kit's dialog with Photos' heading, field label and tags.
    // A name field (at most the header's title limit, counted by grapheme); Rename is off until the name is valid.
    if (renamingImage) {
        var name by rememberSaveable { mutableStateOf(state.project?.title.orEmpty()) }
        val valid = ImagesChrome.validTitle(name)
        SenkoDialog(
            title = stringResource(R.string.images_rename_title),
            text = null,
            actions = listOf(
                SenkoDialogAction(stringResource(R.string.editor_cancel), Icons.Outlined.Close, onClick = { renamingImage = false }),
                SenkoDialogAction(stringResource(R.string.editor_rename), Icons.Outlined.Check, SenkoActionKind.Primary,
                    enabled = valid != null && !state.busy, tag = "images.rename.confirm") { valid?.let { model.rename(it); renamingImage = false } },
            ),
            onDismiss = { renamingImage = false },
        ) {
            SenkoField(stringResource(R.string.images_rename_field), name,
                { name = com.usesenko.app.ui.editor.EditorHeaderRules.cut(it, com.usesenko.app.ui.editor.EditorHeaderRules.TITLE_LIMIT) },
                testTag = "images.rename.field")
        }
    }
    var colorSlot by rememberSaveable { mutableStateOf<ImagesColorSlot?>(null) }
    colorSlot?.let { slot -> ImagesColorSheet(model, slot) { colorSlot = null } }
    var tab by rememberSaveable { mutableStateOf(ImagesPanelTab.PROPERTIES) }
    // Image Size (⋯ and the no-tool Properties' row) with the size and revision it opened on; an open one survives rotation.
    var sizing by rememberSaveable(stateSaver = ImageSizeRequest.Saver) { mutableStateOf<ImageSizeRequest?>(null) }
    val imageSize = { model.state.value.let { now -> now.preview?.let { sizing = ImageSizeRequest(it.width, it.height, now.identity) } }; Unit }
    sizing?.let { request ->
        ImageSizeDialog(request, state.busy, onDismiss = { sizing = null }) { w, h -> model.resize(w, h, request.identity); sizing = null }
    }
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
    val holding = canvasKeys || model.layerRename.current != null || model.textEditing || positioning != null || renamingImage ||
        colorSlot != null || model.commandFormOpen || model.askOpen
    // A canvas touch leaves a field that has the keys alone (iOS: a text input on screen keeps them).
    val reclaim = { if (!canvasKeys && !view.onCheckIsTextEditor()) runCatching { keys.requestFocus() } }
    LaunchedEffect(state.project?.id, holding, state.inspector) { if (!holding) runCatching { keys.requestFocus() } }
    Column(Modifier.weight(1f).fillMaxWidth().onKeyEvent { event ->
        event.type == KeyEventType.KeyDown && ImagesKeys.handle(event.nativeKeyEvent, model, mode,
            ownsFocus = ownsKeys, typing = !ownsKeys && view.onCheckIsTextEditor()) != ImagesKeys.Outcome.Pass
    }.focusRequester(keys).onFocusChanged { ownsKeys = it.isFocused }.focusTarget().testTag("images.editor.keys")) {
        EditorBar(state, model, widthDp, wide, { renamingImage = true }, onAddImage, imageSize)
        if (!wide) EditorTitleRow(state) { renamingImage = true }
        EditorBanners(state, model)
        state.exportWarnings.forEach { warning -> Text(warning, Modifier.padding(horizontal = 8.dp), style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant) }
        // Ask Senko's sheet (phone windows) over the tool strip and panel: the strip under it steps aside, keeping its room,
        // so the canvas doesn't resize (Slides' S4 #16). Its chat lives on the model, so a layout switch keeps it.
        val askCovers = !wide && askSheet
        // One Row in both layouts, the canvas in the same place in it: a switch keeps the canvas (its zoom, pan and any
        // stroke in flight) rather than building a new one.
        Box(Modifier.weight(1f).fillMaxWidth()) {
        Row(Modifier.fillMaxSize()) {
            if (wide) Column(Modifier.width(ImagesEditorLayout.TOOL_COLUMN.dp).fillMaxHeight().testTag("images.tools")) {
                Column(Modifier.weight(1f).fillMaxWidth().verticalScroll(rememberScrollState()), horizontalAlignment = Alignment.CenterHorizontally) {
                    Tools(state, model, compact = false)
                }
                ImagesColorPair(model) { colorSlot = it }
            }
            Column(Modifier.weight(1f).fillMaxHeight()) {
                // The canvas and the bar under it are one rounded panel, a hairline between them.
                val panel = RoundedCornerShape(SenkoRadius.md)
                Column(Modifier.weight(1f).fillMaxWidth().padding(start = if (wide) 4.dp else 0.dp, top = 4.dp, bottom = 8.dp).clip(panel)
                    .testTag("images.canvas.panel")) {
                    ImageCanvas(state, model, Modifier.weight(1f).fillMaxWidth(), onAddImage, onTouch = reclaim)
                    // A phone with Layers open: the bar steps aside (the panel has its own +), the canvas takes its room.
                    if (ImagesCanvasBarRules.shows(mode, state.inspector)) {
                        HorizontalDivider()
                        ImagesCanvasBar(state, model, wide, onAddImage)
                    }
                }
                // The phone's panel, or on tabletop the flat half (below the crease, a hairline at it): the same slot, so a
                // posture change keeps the panel, its scroll and a rename being typed in it.
                if (!wide) Column(Modifier.fillMaxWidth().then(if (split == null) Modifier
                    else Modifier.height(split.flatDp.dp).background(MaterialTheme.colorScheme.surface).testTag("images.tabletop.flat"))) {
                    CompactPanel(state, model, heightDp, position, onAddImage, imageSize, split, stripShown = !askCovers)
                }
            }
            if (wide) WidePanel(state, model, mode, heightDp, tab, { tab = it }, position, onAddImage, imageSize)
        }
        // The phone's sheet, hung from the bottom of the editor below its bar (the bar's Done and Undo stay reachable).
        if (askSheet) ImagesAskPanelView(model, verticalHinge = null)
        }
    }
}

/** The phone's panel under the canvas (Move's and Crop's bars, or the open tool's inspector), then the tool strip. */
@Composable
private fun ColumnScope.CompactPanel(state: ImagesState, model: ImagesModel, heightDp: Int, position: () -> Unit, onAddImage: (Boolean) -> Unit,
                                     onImageSize: () -> Unit, split: ImagesTabletopSplit? = null, stripShown: Boolean = true) {
    val tabletop = split != null
    val density = LocalDensity.current
    // The tool strip as laid out (hairline included), for the Layers panel's cap; an estimate until it is measured.
    var stripDp by remember { mutableFloatStateOf(ImagesEditorLayout.PHONE_STRIP) }
    val panel = state.inspector != ImagesTools.Inspector.NONE && state.inspector != ImagesTools.Inspector.MOVE && state.inspector != ImagesTools.Inspector.CROP
    // Tabletop: a hairline at the crease; with no tool open the flat half's room above the strip holds Properties' no-tool
    // pane (Add and Image), scrolling and fading at the bottom when it doesn't fit.
    if (tabletop) {
        HorizontalDivider()
        if (!panel) Box(Modifier.weight(1f).fillMaxWidth()) {
            if (ImagesNoToolPane.shows(ImagesLayoutMode.TABLETOP, state.inspector)) {
                val scroll = rememberScrollState()
                ImagesNoToolPane(state, model, onAddImage, onImageSize,
                    Modifier.fillMaxSize().verticalScroll(scroll).padding(horizontal = 16.dp, vertical = 12.dp))
                ImagesScrollFade(scroll.canScrollForward)
            }
        }
    }
    // Move keeps the canvas: its context bar stands in for the panel.
    if (state.inspector == ImagesTools.Inspector.MOVE) { HorizontalDivider(); ImagesMoveBar(state, model, compact = true, onPosition = position) }
    else if (state.inspector == ImagesTools.Inspector.CROP) { HorizontalDivider(); ImagesCropBar(state, model, compact = true) }
    else if (state.inspector != ImagesTools.Inspector.NONE) {
        // The header (and its close button) stays put above the controls, which scroll under it (spec §4.4).
        // The scrolling part is tall enough for a control row and a full slider, and ends in a margin so its
        // last control never sits cut against the tool strip.
        val inspectorScroll = key(state.inspector) { rememberScrollState() }
        // Layers: P3's wide arrangement (Blend + Opacity, the rows in their own scroller, the icon toolbar), header
        // included at most 45% of the editor yet three rows in view while the canvas keeps 30%; the layer's extras scroll
        // in under it. Others: 232dp.
        val layers = state.inspector == ImagesTools.Inspector.LAYERS
        val cap = if (layers) (ImagesEditorLayout.phoneLayersMaxHeight(heightDp.toFloat(), stripDp) - 48f).coerceAtLeast(48f).dp else 232.dp
        // Always a bound: the rows scroll inside the inspector's scroll. On tabletop, what the flat half leaves over the
        // strip (none while it steps aside for typing).
        val rowsMax = (if (split != null) maxOf(ImagesEditorLayout.LAYER_ROW * 3,
                split.flatDp - ImagesEditorLayout.PHONE_LAYERS_CHROME - (if (split.strip) stripDp else 0f))
            else ImagesEditorLayout.phoneLayersRowsMaxHeight(heightDp.toFloat(), stripDp)).dp
        // Tabletop's Adjust: the flat half's room under the header, over the strip (its looks row joins the dials when it fits).
        val adjustRoom = split?.let { it.flatDp - 48f - (if (it.strip) stripDp else 0f) - 24f } ?: Float.POSITIVE_INFINITY
        Column(Modifier.fillMaxWidth().then(if (tabletop) Modifier.weight(1f) else Modifier)) {
        InspectorHeader(state, state.inspector, model, wide = false, tabletop = tabletop, available = adjustRoom)
        // On tabletop the panel takes the flat half above the strip.
        Box(Modifier.fillMaxWidth().then(if (tabletop) Modifier.weight(1f) else Modifier)) {
            Column(Modifier.fillMaxWidth().then(if (tabletop) Modifier.fillMaxHeight() else Modifier.heightIn(max = cap))
                .verticalScroll(inspectorScroll).padding(bottom = 12.dp).testTag("images.inspector")) { Inspector(state, model, state.inspector, position, onAddImage, onImageSize, rowsMax, wide = false, tabletop = tabletop, available = adjustRoom) }
            // More below: the last visible control fades out rather than ending in a hard cut.
            if (inspectorScroll.canScrollForward) Box(Modifier.align(Alignment.BottomCenter).fillMaxWidth().height(28.dp)
                .background(androidx.compose.ui.graphics.Brush.verticalGradient(listOf(Color.Transparent, MaterialTheme.colorScheme.surface))))
        }
        }
    }
    // Typing on tabletop with the soft keyboard up: the strip steps aside so the field stays above the keyboard. Its scroll
    // position is kept for when it comes back.
    val strip = rememberScrollState()
    if (split?.strip != false) {
        HorizontalDivider()
        // Under Ask Senko's card the strip steps aside but keeps its room, so the canvas doesn't resize (Slides' S4 #16).
        Row(Modifier.fillMaxWidth().onSizeChanged { stripDp = it.height / density.density + 1f }.slidesStripVisibility(stripShown).background(MaterialTheme.colorScheme.surface).horizontalScroll(strip)
            .padding(vertical = 4.dp).testTag("images.tools.strip")) { Tools(state, model, compact = true) }
    }
}

/**
 * The wide layout's right panel (mockup 5), 300dp: Properties | History over the Layers panel, which is always open. The
 * Layers part is as tall as its content up to 40% of the editor (at least 200dp); Properties gets the rest. Both scroll
 * and fade at the bottom when there is more. iOS twin: the wide body's panel in ImagesEditorView.
 */
@Composable
private fun WidePanel(state: ImagesState, model: ImagesModel, mode: ImagesLayoutMode, heightDp: Int, tab: ImagesPanelTab, onTab: (ImagesPanelTab) -> Unit,
                      position: () -> Unit, onAddImage: (Boolean) -> Unit, onImageSize: () -> Unit) {
    BoxWithConstraints(Modifier.width(300.dp).fillMaxHeight().padding(start = 12.dp)) {
    val panelHeight = maxHeight
    Column(Modifier.fillMaxSize().testTag("images.panel")) {
        ImagesPanelTabs(tab, onTab)
        Box(Modifier.weight(1f).fillMaxWidth()) {
            when (tab) {
                ImagesPanelTab.PROPERTIES -> {
                    // Layers chosen on the phone shows no tool here: the panel below is Layers (the choice is kept).
                    val tool = ImagesEditorLayout.properties(mode, state.inspector)
                    val scroll = key(tool) { rememberScrollState() }
                    Column(Modifier.fillMaxSize()) {
                        InspectorHeader(state, tool, model, wide = true)
                        Box(Modifier.weight(1f).fillMaxWidth()) {
                            Column(Modifier.fillMaxSize().verticalScroll(scroll).padding(bottom = 16.dp).testTag("images.inspector")) {
                                Inspector(state, model, tool, position, onAddImage, onImageSize, wide = true)
                                // The selected layer's extras (adjustment settings, mask view, Smart Object) are its properties,
                                // under their own header.
                                if (state.activeLayer() != null) Text(stringResource(R.string.images_param_layer),
                                    Modifier.padding(top = 12.dp).semantics { heading() }, style = MaterialTheme.typography.labelMedium,
                                    color = MaterialTheme.colorScheme.onSurfaceVariant)
                                LayerProperties(state, model)
                            }
                            ImagesScrollFade(scroll.canScrollForward)
                        }
                    }
                }
                ImagesPanelTab.HISTORY -> Box(Modifier.fillMaxSize().padding(top = 8.dp).testTag("images.panel.history")) { ImagesHistoryPanel(state, model, Modifier.fillMaxSize()) }
            }
        }
        HorizontalDivider()
        Row(Modifier.fillMaxWidth().heightIn(min = 48.dp), verticalAlignment = Alignment.CenterVertically) {
            Icon(toolIcon("layers"), null, Modifier.size(SenkoIconSize.control), tint = MaterialTheme.colorScheme.primary); Spacer(Modifier.width(SenkoSpace.s8))
            Text(stringResource(R.string.images_tool_layers), Modifier.semantics { heading() }, style = MaterialTheme.typography.titleMedium, maxLines = 1)
        }
        // Blend and Opacity, the rows (at least three when there are), the icon toolbar: about half the panel at most.
        ImagesLayersPanel(state, model, onAddImage,
            modifier = Modifier.heightIn(max = maxOf(panelHeight * 0.5f - 48.dp, 48.dp + LAYER_ROW_HEIGHT * 3 + 80.dp)).padding(bottom = 8.dp))
    }
    }
}

@Composable
private fun Tools(state: ImagesState, model: ImagesModel, compact: Boolean) {
    // The phone strip leaves out the wide-only tools (Erase: Brush has its own erase mode there).
    ImagesTools.visible(compact).forEach { tool ->
        // Brush and Erase share the Paint panel: only the one in use is chosen (wide layouts show both).
        val selected = ImagesTools.selected(tool, state.inspector, model.erasing, compact)
        // The phone strip's tiles are at least 64 × 56, each label on one line: at a large text size the strip scrolls
        // rather than squeeze its tools. The wide column's tiles are 52 wide and at least 52 tall: a long translation
        // (Verschieben, Zuschneiden) takes the tile's second line, and a larger text size grows the tile, never clips it.
        val tile = ImagesEditorLayout.TOOL_TILE.dp
        val label = stringResource(tool.labelRes)
        SenkoStackedToolButton(toolIcon(tool.id), label, label, enabled = !state.busy,
            modifier = (if (compact) Modifier.heightIn(min = 56.dp).widthIn(min = 64.dp) else Modifier.padding(vertical = SenkoSpace.s2).width(tile).heightIn(min = tile))
                .testTag("images.tool.${tool.id}"),
            // Unchosen tools in `secondary` (onSurfaceVariant), as before; the chosen one ember.
            tint = MaterialTheme.colorScheme.onSurfaceVariant, selected = selected, singleLine = compact,
            sidePadding = if (compact) SenkoSpace.s8 else SenkoSpace.s2) {
            val pick = ImagesTools.press(tool, state.inspector, model.erasing, compact)
            model.erasing = pick.erasing
            if (pick.inspector != state.inspector) model.inspector(pick.inspector)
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

/**
 * Ask Senko in the header: the Senko mark on phones (a 48dp button), a pill with its name on wide windows. It opens the panel
 * with the selection on its chip when there is one (P4 ruling; Slides' bar opens it empty). Tag `images.ask`.
 */
@Composable
// style: exception (Style composition: composes SenkoAskButton with Photos' tag, selection and working state; draws no control look of its own)
private fun AskButton(model: ImagesModel, wide: Boolean) {
    val label = stringResource(R.string.deck_ask)
    // The panel minimized while Senko works: a ring turns around the mark.
    val working = askSenkoWorking(model.askPanel)
    SenkoAskButton(label, { model.openAsk(withSelection = true) },
        Modifier.testTag("images.ask").semantics { selected = model.askOpen }.askSenkoWorkingState(working),
        label = if (wide) label else null, working = working, promoted = wide)
}

/**
 * Office's editor bar: Done on the left; Undo, Redo, Ask Senko, Share and one actions menu on the right, 48dp buttons side by
 * side in one capsule (the kit's EditorHeaderCapsule), as on iOS (ImagesChrome's header rule: narrower than REDO_MIN_WIDTH_DP Redo moves into ⋯; Done keeps its label only
 * where it fits, else its checkmark described "Done").
 */
@Composable
private fun EditorBar(state: ImagesState, model: ImagesModel, widthDp: Int, wide: Boolean, onRename: () -> Unit, onAddImage: (Boolean) -> Unit,
                      onImageSize: () -> Unit) {
    val items = ImagesChrome.headerItems(widthDp)
    var menu by remember { mutableStateOf(false) }
    var imageMenu by remember { mutableStateOf(false) }
    var adding by remember { mutableStateOf(false) }
    var formatMenu by remember { mutableStateOf(false) }
    var actionMenu by remember { mutableStateOf(false) }
    var format by remember { mutableStateOf("png") }
    // Open dialogs survive rotation and folding (the Activity is recreated on a configuration change). Image Size's lives in
    // the editor (Properties opens it too).
    var deleting by rememberSaveable { mutableStateOf(false) }
    var history by rememberSaveable { mutableStateOf(false) }
    val title = state.project?.title.orEmpty()

    @Composable fun shareMenus() {
        SenkoMenu(formatMenu, { formatMenu = false }) {
            ImagesChrome.shareFormats.forEach { extension ->
                SenkoMenuItem(
                    extension.uppercase(),
                    onClick = { formatMenu = false; format = extension; actionMenu = true },
                    modifier = Modifier.testTag("images.share.$extension"),
                    icon = Icons.Outlined.Image,
                )
            }
        }
        SenkoMenu(actionMenu, { actionMenu = false }) {
            SenkoMenuItem(
                stringResource(R.string.images_share),
                onClick = { actionMenu = false; model.export(ImagesExportKind.SHARE, format) },
                modifier = Modifier.testTag("images.share.send"),
                icon = Icons.Outlined.IosShare,
                enabled = !state.busy,
            )
            SenkoMenuItem(
                stringResource(R.string.images_save_to_files),
                onClick = { actionMenu = false; model.export(ImagesExportKind.SAVE, format) },
                modifier = Modifier.testTag("images.share.save"),
                icon = Icons.Outlined.SaveAlt,
                enabled = !state.busy,
            )
        }
    }

    // Usable while Ask Senko holds the image: close() stops it and waits for its squash first.
    val doneOn = !state.busy || state.askHolding
    Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
        // The suite's circle X (Docs, Sheets, Slides, Videos), in the 48dp slot the header rules reserve for it.
        SenkoCloseButton(onClick = model::close, enabled = doneOn, modifier = Modifier.testTag("images.editor.done"))
        // Wide: the title row joins the bar (title · save state · W × H px · zoom).
        if (wide) Row(Modifier.weight(1f).padding(horizontal = 8.dp), verticalAlignment = Alignment.CenterVertically) { EditorTitle(state, onRename, scale = model.canvasScale) }
        else Spacer(Modifier.weight(1f).widthIn(min = ImagesChrome.HEADER_GAP_DP.dp))
        EditorHeaderCapsule(Modifier.testTag("images.editor.capsule")) { items.forEach { item ->
            when (item) {
                ImagesHeaderItem.UNDO -> {
                    // Undo also clears Adjust's pending values (Reset); Redo waits while any are pending.
                    val on = !state.busy && state.canUndoNow
                    SenkoIconButton(Icons.AutoMirrored.Outlined.Undo, stringResource(R.string.images_undo), { model.apply("""{"op":"undo"}""") },
                        selected = null, enabled = on, modifier = Modifier.testTag("images.editor.undo"), tone = SenkoIconTone.Ember)
                }
                ImagesHeaderItem.REDO -> {
                    val on = !state.busy && state.canRedoNow
                    SenkoIconButton(Icons.AutoMirrored.Outlined.Redo, stringResource(R.string.images_redo), { model.apply("""{"op":"redo"}""") },
                        selected = null, enabled = on, modifier = Modifier.testTag("images.editor.redo"), tone = SenkoIconTone.Ember)
                }
                ImagesHeaderItem.ASK -> AskButton(model, wide)
                ImagesHeaderItem.SHARE -> Box {
                    SenkoIconButton(Icons.Outlined.IosShare, stringResource(R.string.images_share), { formatMenu = true }, selected = null,
                        enabled = !state.busy, modifier = Modifier.testTag("images.editor.share"), tone = SenkoIconTone.Ember)
                    shareMenus()
                }
                ImagesHeaderItem.MORE -> Box {
                    SenkoIconButton(Icons.Outlined.MoreHoriz, stringResource(R.string.images_more), { menu = true }, selected = null,
                        enabled = !state.busy, modifier = Modifier.testTag("images.editor.more"), tone = SenkoIconTone.Ember)
                    SenkoMenu(menu, { menu = false }) {
                        // The narrowest bars keep Redo here (ImagesChrome.REDO_MIN_WIDTH_DP), as Slides' phone bar does.
                        if (ImagesHeaderItem.REDO !in items) SenkoMenuItem(
                            stringResource(R.string.images_redo),
                            onClick = { menu = false; model.apply("""{"op":"redo"}""") },
                            modifier = Modifier.testTag("images.menu.redo"),
                            icon = Icons.AutoMirrored.Outlined.Redo,
                            enabled = !state.busy && state.canRedoNow,
                        )
                        SenkoMenuItem(
                            stringResource(R.string.editor_rename_menu),
                            onClick = { menu = false; onRename() },
                            modifier = Modifier.testTag("images.menu.rename"),
                            icon = Icons.Outlined.Edit,
                        )
                        SenkoMenuItem(
                            stringResource(R.string.images_image_size_menu),
                            onClick = { menu = false; onImageSize() },
                            modifier = Modifier.testTag("images.menu.imageSize"),
                            icon = Icons.Outlined.AspectRatio,
                            enabled = !state.busy && state.preview != null,
                        )
                        SenkoMenuItem(stringResource(R.string.images_image_menu), onClick = { menu = false; imageMenu = true },
                            modifier = Modifier.testTag("images.menu.image"), icon = Icons.Outlined.Image, trailing = SenkoMenuTrailing.Submenu)
                        SenkoMenuItem(stringResource(R.string.images_add_image), onClick = { menu = false; adding = true },
                            modifier = Modifier.testTag("images.menu.addImage"), icon = Icons.Outlined.AddPhotoAlternate, trailing = SenkoMenuTrailing.Submenu)
                        // Wide layouts have History as a panel tab.
                        if (!wide) SenkoMenuItem(
                            stringResource(R.string.images_history_menu),
                            onClick = { menu = false; history = true },
                            modifier = Modifier.testTag("images.menu.history"),
                            icon = Icons.Outlined.History,
                        )
                        if (state.dirty) SenkoMenuItem(
                            stringResource(R.string.images_save),
                            onClick = { menu = false; model.save() },
                            modifier = Modifier.testTag("images.menu.save"),
                            icon = Icons.Outlined.Save,
                        )
                        SenkoMenuDivider()
                        SenkoMenuItem(
                            stringResource(R.string.images_delete_menu),
                            onClick = { menu = false; deleting = true },
                            modifier = Modifier.testTag("images.menu.delete"),
                            icon = Icons.Outlined.Delete,
                            tone = SenkoMenuTone.Destructive,
                        )
                    }
                    SenkoMenu(imageMenu, { imageMenu = false }) {
                        data class ImageOp(val tag: String, val label: Int, val icon: ImageVector, val json: String)
                        listOf(
                            ImageOp("rotate90", R.string.images_rotate_cw, Icons.AutoMirrored.Outlined.RotateRight, """{"op":"rotate","degrees":90}"""),
                            ImageOp("rotate270", R.string.images_rotate_ccw, Icons.AutoMirrored.Outlined.RotateLeft, """{"op":"rotate","degrees":270}"""),
                            ImageOp("rotate180", R.string.images_rotate_180, Icons.Outlined.Replay, """{"op":"rotate","degrees":180}"""),
                            ImageOp("flipH", R.string.images_flip_horizontal, Icons.Outlined.Flip, """{"op":"flip_horizontal"}"""),
                            ImageOp("flipV", R.string.images_flip_vertical, Icons.Outlined.SwapVert, """{"op":"flip_vertical"}"""),
                        ).forEach { op ->
                            SenkoMenuItem(
                                stringResource(op.label),
                                onClick = { imageMenu = false; model.apply(op.json) },
                                modifier = Modifier.testTag("images.menu.${op.tag}"),
                                icon = op.icon,
                                enabled = !state.busy,
                            )
                        }
                    }
                    SenkoMenu(adding, { adding = false }) {
                        SenkoMenuItem(
                            stringResource(R.string.images_from_photos),
                            onClick = { adding = false; onAddImage(true) },
                            modifier = Modifier.testTag("images.menu.addImage.photos"),
                            icon = Icons.Outlined.PhotoLibrary,
                        )
                        SenkoMenuItem(
                            stringResource(R.string.images_from_files),
                            onClick = { adding = false; onAddImage(false) },
                            modifier = Modifier.testTag("images.menu.addImage.files"),
                            icon = Icons.Outlined.FileOpen,
                        )
                    }
                }
            }
        } }
    }

    if (history) ImagesHistorySheet(state, model, onDismiss = { history = false })
    if (deleting) SenkoDialog(stringResource(R.string.images_delete_title), stringResource(R.string.images_delete_message, title),
        listOf(
            SenkoDialogAction(stringResource(R.string.images_cancel), Icons.Outlined.Close, SenkoActionKind.Secondary) { deleting = false },
            SenkoDialogAction(stringResource(R.string.images_delete_action), Icons.Outlined.Delete, SenkoActionKind.Destructive, enabled = !state.busy,
                tag = "images.delete.confirm") { deleting = false; model.delete() },
        ),
        onDismiss = { deleting = false })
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

/** Title (tap to rename) and save state on the left, the canvas size trailing. */
@Composable
private fun EditorTitleRow(state: ImagesState, onRename: () -> Unit) {
    Row(Modifier.fillMaxWidth().padding(horizontal = 8.dp), verticalAlignment = Alignment.CenterVertically) { EditorTitle(state, onRename, scale = null) }
}

/** The title (tap to rename), its save state, then the canvas size (and on wide, [scale]: the canvas's real zoom after it). */
@Composable
private fun RowScope.EditorTitle(state: ImagesState, onRename: () -> Unit, scale: Float?) {
    val muted = MaterialTheme.colorScheme.onSurfaceVariant
    val title = state.project?.title.orEmpty()
    Row(Modifier.weight(1f), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
        Row(Modifier.weight(1f, fill = false).heightIn(min = SenkoControl.hitArea).clip(RoundedCornerShape(SenkoRadius.md)).clickable(enabled = !state.busy, onClick = onRename)
            .semantics { contentDescription = title }.testTag("images.editor.title"), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
            Text(title, style = if (scale != null) MaterialTheme.typography.titleMedium else MaterialTheme.typography.titleLarge, fontWeight = FontWeight.SemiBold, maxLines = 1,
                overflow = TextOverflow.Ellipsis, modifier = Modifier.weight(1f, fill = false))
            Icon(Icons.Outlined.Edit, null, Modifier.size(SenkoIconSize.inline), tint = muted)
        }
        Text(stringResource(ImagesChrome.saveState(state.busy, !state.dirty, state.saveFailed)), style = MaterialTheme.typography.labelMedium, color = muted, maxLines = 1,
            modifier = Modifier.testTag("images.editor.saveState"))
    }
    Spacer(Modifier.width(8.dp))
    state.preview?.let { Text(imagesSizeText(it.width, it.height), style = MaterialTheme.typography.labelMedium, color = muted, maxLines = 1,
        modifier = Modifier.testTag("images.editor.dimensions")) }
    if (scale != null && !scale.isNaN() && state.preview != null) {
        val locale = androidx.compose.ui.platform.LocalConfiguration.current.locales[0]
        Text("· " + ImagesCanvasZoom.percent(scale, locale), Modifier.padding(start = 4.dp).testTag("images.zoomPercent"),
            style = MaterialTheme.typography.labelMedium, color = muted, maxLines = 1)
    }
}

@Composable
private fun EditorBanners(state: ImagesState, model: ImagesModel) {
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
            SenkoBannerAction(stringResource(R.string.images_undo), Icons.AutoMirrored.Outlined.Undo, !state.busy, "images.agentNotice.undo") { model.apply("""{"op":"undo"}""") }
            SenkoIconButton(Icons.Outlined.Close, stringResource(R.string.images_dismiss_update), model::dismissUpdate, selected = null,
                modifier = Modifier.testTag("images.agentNotice.dismiss"))
        }
    }
}

@Composable
private fun InspectorHeader(state: ImagesState, inspector: ImagesTools.Inspector, model: ImagesModel, wide: Boolean, tabletop: Boolean = false,
                            available: Float = Float.POSITIVE_INFINITY) {
    // Adjust's header carries the Looks toggle, Reset and Done (phone) or Apply (wide).
    if (inspector == ImagesTools.Inspector.ADJUST) { ImagesAdjustHeader(state, model, wide, tabletop, available); return }
    ImagesTools.all.firstOrNull { it.inspector == inspector }?.let { tool ->
        ImagesPanelHeader(tool.id, stringResource(tool.labelRes)) { model.inspector(ImagesTools.Inspector.NONE) }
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
private fun ImageCanvas(state: ImagesState, model: ImagesModel, modifier: Modifier, onAddImage: (Boolean) -> Unit = {},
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
private fun channelDisplayName(name: String): String = when (name) {
    "Red" -> stringResource(R.string.images_channel_red)
    "Green" -> stringResource(R.string.images_channel_green)
    "Blue" -> stringResource(R.string.images_channel_blue)
    else -> name
}

private fun exportMime(format: String): String = when (format) {
    "jpg" -> "image/jpeg"; "webp" -> "image/webp"; "tiff" -> "image/tiff"; "psd" -> "image/vnd.adobe.photoshop"; else -> "image/png"
}
