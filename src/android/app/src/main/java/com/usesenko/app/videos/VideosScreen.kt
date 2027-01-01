package com.usesenko.app.videos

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
import androidx.compose.foundation.selection.toggleable
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.outlined.Backspace
import androidx.compose.material.icons.automirrored.outlined.Undo
import androidx.compose.material.icons.filled.Stop
import androidx.compose.material.icons.outlined.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.layout.boundsInRoot
import androidx.compose.ui.layout.onGloballyPositioned
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.LiveRegionMode
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.disabled
import androidx.compose.ui.semantics.liveRegion
import androidx.compose.ui.semantics.role
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.stateDescription
import androidx.compose.ui.semantics.testTagsAsResourceId
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.core.content.FileProvider
import androidx.lifecycle.viewmodel.compose.viewModel
import com.usesenko.app.R
import com.usesenko.app.ui.components.SenkoActionButton
import com.usesenko.app.ui.components.SenkoActionKind
import com.usesenko.app.ui.components.SenkoCircleButton
import com.usesenko.app.ui.components.SenkoDialog
import com.usesenko.app.ui.components.SenkoDialogAction
import com.usesenko.app.ui.components.SenkoEmptyState
import com.usesenko.app.ui.components.SenkoIconButton
import com.usesenko.app.ui.components.SenkoMenu
import com.usesenko.app.ui.components.SenkoMenuDivider
import com.usesenko.app.ui.components.SenkoMenuItem
import com.usesenko.app.ui.components.SenkoMenuTone
import com.usesenko.app.ui.components.SenkoNavigationBar
import com.usesenko.app.ui.components.SenkoSearchField
import com.usesenko.app.ui.components.SenkoSegmented
import com.usesenko.app.ui.direction.KeepLtr
import com.usesenko.app.ui.theme.SenkoIconSize
import com.usesenko.app.ui.theme.SenkoRadius
import com.usesenko.app.ui.theme.SenkoSpace
import com.usesenko.app.ui.theme.senkoItemMotion
import org.json.JSONObject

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
    var projectMenu by remember { mutableStateOf(false) }
    var relinkItem by rememberSaveable { mutableStateOf<Long?>(null) }
    var forceReplacement by rememberSaveable { mutableStateOf(false) }
    var importingTimeline by rememberSaveable { mutableStateOf(false) }
    var deleting by remember { mutableStateOf<VideoProject?>(null) }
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
    // A closed project leaves no form (or armed eyedropper) to come back with the next one (VideosModel.close).
    LaunchedEffect(model.open) { if (!model.open) model.endSampling() }
    // The clip menus wait while a form or Editing tools are open (the timeline's own gating is `editsLocked`).
    LaunchedEffect(model.formOpen) {
        model.timeline.formOpen = model.formOpen
        if (model.timeline.formOpen) model.timeline.menu = null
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
        // The library shows the notices at the bottom; the editor shows them over its picture.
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
        } else VideosEditor(model, folds, VideosPickers(photos = addPhotos, files = addFiles, audio = addAudio, record = recordVoiceOver,
            timeline = importTimeline, relink = relinkMedia))
    }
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
    model.error?.let { message ->
        SenkoDialog(stringResource(R.string.videos_error_title), message,
            listOf(SenkoDialogAction(stringResource(R.string.videos_ok), Icons.Outlined.Check, SenkoActionKind.Primary) { model.error = null }),
            onDismiss = { model.error = null })
    }
    deleting?.let { project -> VideoDeleteDialog(project.name.ifBlank { stringResource(R.string.videos_untitled) }, "videos.delete.confirm", model.busy, { deleting = null }) { deleting = null; model.delete(project) } }
}

/** "Delete Video?": the project and its imported media go, with no undo. */
/** Delete Video?: Delete waits while the model works ([busy]); a delete then would close the dialog and do nothing (M7). */
@Composable
// style: exception (Style composition: composes SenkoDialog with its Cancel and destructive Delete actions; draws no control look of its own)
internal fun VideoDeleteDialog(title: String, confirmTag: String, busy: Boolean, onDismiss: () -> Unit, onDelete: () -> Unit) {
    SenkoDialog(stringResource(R.string.videos_delete_title), stringResource(R.string.videos_delete_message, title),
        listOf(
            SenkoDialogAction(stringResource(R.string.editor_cancel), Icons.Outlined.Close, SenkoActionKind.Secondary, onClick = onDismiss),
            SenkoDialogAction(stringResource(R.string.videos_delete), Icons.Outlined.Delete, SenkoActionKind.Destructive, enabled = !busy, tag = confirmTag, onClick = onDelete),
        ),
        onDismiss = onDismiss)
}

/** All editing commands (a page of Editing tools): the search (`videos.tools.search`) over every supported command; a pick
 *  opens its raw form ([pick]). */
@Composable internal fun VideoAllCommands(model: VideosModel, modifier: Modifier, pick: (JSONObject) -> Unit) {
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

/** The timeline in the shell's workspace: its toolbar stays at the top, only the tracks scroll up and down under it. */
@Composable internal fun TimelinePanel(model: VideosModel, editsLocked: Boolean, wide: Boolean, clipActions: Boolean,
                                       chooseClipAction: (VideoContextAction) -> Unit, addMedia: () -> Unit) {
    Box(Modifier.fillMaxSize().background(MaterialTheme.colorScheme.surfaceContainerHigh.copy(alpha = 0.45f)).padding(horizontal = SenkoSpace.s8).testTag("videos.timeline.panel")) {
        Timeline(model, wide = wide, clipActions = clipActions, editsLocked = editsLocked, scrollsTracks = true, addMedia = addMedia, chooseClipAction = chooseClipAction)
    }
}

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
@Composable internal fun MediaPanel(model: VideosModel, addFiles: () -> Unit, addPhotos: () -> Unit, addAudio: () -> Unit, record: () -> Unit, choose: (JSONObject) -> Unit, relink: () -> Unit,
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
    Text(text, style = MaterialTheme.typography.labelLarge, color = MaterialTheme.colorScheme.onSurfaceVariant)

/** The selected clip's list (the Clip panel, wide's Properties): its header, its Sound, Timing and Effects
 *  (VideoClipHeader.kt), then Ask Senko, Move, Split at playhead and Fit to frame, its title, the nudges, the masks and
 *  Delete. Every row waits while the editor refuses an edit (VideosModel.editsRefused). iOS twin: VideosScreen.inspector. */
@Composable internal fun ClipPanel(model: VideosModel, choose: (JSONObject) -> Unit) {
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
                VideoActionRow(stringResource(R.string.videos_label_title), Icons.Outlined.Title, idle, Modifier.testTag("videos.clip.title")) { model.titles.openPanel(title) }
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

