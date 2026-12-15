package com.usesenko.app.videos

import com.usesenko.app.ui.theme.SenkoOpacity
import com.usesenko.app.ui.theme.SenkoElevation
import com.usesenko.app.ui.components.SenkoIconTone
import com.usesenko.app.ui.theme.SenkoIconSize
import androidx.compose.foundation.BorderStroke
import androidx.annotation.StringRes
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.outlined.Redo
import androidx.compose.material.icons.automirrored.outlined.Undo
import androidx.compose.material.icons.outlined.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.layout.boundsInRoot
import androidx.compose.ui.layout.onGloballyPositioned
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.onClick
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.rememberTextMeasurer
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import com.usesenko.app.R
import com.usesenko.app.ui.components.SenkoCloseButton
import com.usesenko.app.ui.components.SenkoAskButton
import com.usesenko.app.ui.components.SenkoIconButton
import com.usesenko.app.ui.components.SenkoMenu
import com.usesenko.app.ui.components.SenkoMenuDivider
import com.usesenko.app.ui.theme.SenkoBorder
import com.usesenko.app.ui.theme.SenkoRadius
import com.usesenko.app.ui.theme.SenkoSpace
import com.usesenko.app.ui.components.SenkoBanner
import com.usesenko.app.ui.editor.EditorBannerProgress
import com.usesenko.app.ui.components.SenkoBannerAction
import com.usesenko.app.ui.editor.EditorHeaderItem
import com.usesenko.app.ui.editor.EditorHeaderCapsule
import com.usesenko.app.ui.editor.EditorHeaderRules
import com.usesenko.app.ui.editor.EditorTip
import com.usesenko.app.ui.editor.panel.askSenkoWorking
import com.usesenko.app.ui.editor.panel.askSenkoWorkingState
import com.usesenko.app.ui.components.SenkoMenuItem
import com.usesenko.app.ui.components.SenkoMenuTone

/** What the editor's Share menu offers: the six export formats, then the project bundle with its media. iOS twin: `VideoShareFormat`. */
enum class VideoShareFormat(val id: String, @StringRes val label: Int, val icon: ImageVector, val mime: String) {
    H264("h264", R.string.videos_share_h264, Icons.Outlined.Movie, "video/mp4"),
    PRORES("prores", R.string.videos_share_prores, Icons.Outlined.VideoLibrary, "video/quicktime"),
    MJPEG("mjpeg", R.string.videos_share_mjpeg, Icons.Outlined.Collections, "video/quicktime"),
    DNXHR("dnxhr", R.string.videos_share_dnxhr, Icons.Outlined.Layers, "video/quicktime"),
    GIF("gif", R.string.videos_share_gif, Icons.Outlined.Gif, "image/gif"),
    WAV("wav", R.string.videos_share_wav, Icons.Outlined.GraphicEq, "audio/wav"),
    PROJECT("project", R.string.videos_share_project, Icons.Outlined.Inventory2, "application/zip");

    /** A rendered file: unavailable while the sequence is empty. The project bundle always is. */
    val isVideo: Boolean get() = this != PROJECT
    /** `videos.share.<format>`; the bundle is `videos.share.project`. */
    val tag: String get() = "videos.share.$id"
}

/** Share's second step: hand the file to another app, or save it with the system's file picker. */
enum class VideoShareKind { SHARE, SAVE }

/** The Videos editor's chrome rules, pure so they are unit-tested (the header itself is `EditorHeaderRules`). iOS twin: `VideosChrome`. */
object VideosChrome {
    /** Whether a project changed under a minute ago: the library says "just now" rather than "0 minutes ago" (tour 13). */
    fun isJustNow(modifiedMillis: Long, nowMillis: Long): Boolean = nowMillis - modifiedMillis < 60_000L

    /** The header's items, in order (Ask Senko joined in V5). Redo folds into ⋯ below `EditorHeaderRules.redoMinWidthDp(5)`;
     *  Share never folds. */
    val headerItems = listOf(EditorHeaderItem.UNDO, EditorHeaderItem.REDO, EditorHeaderItem.ASK, EditorHeaderItem.SHARE, EditorHeaderItem.MORE)

    /** Wide shows Ask Senko as an "Ask Senko" pill from this bar width up; narrower, the Senko mark. iOS twin `askPillMinWidth`. */
    const val ASK_PILL_MIN_WIDTH = 600f
    fun showsAskPill(wide: Boolean, barWidthDp: Float): Boolean = wide && barWidthDp >= ASK_PILL_MIN_WIDTH

    /** ⋯ › History: the phone layouts (compact, landscape, tabletop); a wide window shows History in its inspector. */
    fun showsHistoryMenu(mode: VideosLayoutMode): Boolean = mode != VideosLayoutMode.WIDE

    /** How long "Updated by Senko" stays before it dismisses itself. */
    const val SENKO_BANNER_MILLIS = 6_000L

    /** The title row's detail: `0:12 · 1920 × 1080 · 30 fps` (hours from an hour up; 29.97 keeps its decimals). [fps]: the localized "%s fps". */
    fun titleDetail(frames: Long, rateNum: Long, rateDen: Long, width: Long, height: Long, fps: (String) -> String = { "$it fps" }): String = // l10n-ok: a JVM-test default
        "${durationText(frames, rateNum, rateDen)} · $width × $height · ${frameRateText(rateNum, rateDen, fps)}"

    /** `30 fps`, `29.97 fps`: whole rates without decimals, others to at most three (the title row's and the project
     *  summary's Frame rate). [fps] puts the number in the translated `videos_fps`. */
    fun frameRateText(rateNum: Long, rateDen: Long, fps: (String) -> String = { "$it fps" }): String { // l10n-ok: a JVM-test default
        val num = maxOf(1, rateNum); val den = maxOf(1, rateDen)
        val rate = if (num % den == 0L) "${num / den}"
            else String.format(java.util.Locale.ROOT, "%.3f", num.toDouble() / den).trimEnd('0').trimEnd('.')
        return fps(rate)
    }

    /** The sequence's length, `0:12` (`1:02:05` from an hour up). */
    fun durationText(frames: Long, rateNum: Long, rateDen: Long): String {
        val seconds = maxOf(0, frames) * maxOf(1, rateDen) / maxOf(1, rateNum)
        return if (seconds >= 3_600) String.format(java.util.Locale.ROOT, "%d:%02d:%02d", seconds / 3_600, seconds / 60 % 60, seconds % 60)
            else String.format(java.util.Locale.ROOT, "%d:%02d", seconds / 60, seconds % 60)
    }

    /**
     * A rename's title: `EditorHeaderRules.validTitle` (trimmed, cut to 80 characters by grapheme), then whole characters
     * dropped from the end until it is within 80 code points too — the adapter cuts by code point (Rust `char`), so a
     * title it would cut never splits an emoji or a flag. Null when nothing is left.
     */
    fun validTitle(raw: String): String? {
        var parts = EditorHeaderRules.graphemes(EditorHeaderRules.validTitle(raw) ?: return null)
        while (parts.sumOf { it.codePointCount(0, it.length) } > EditorHeaderRules.TITLE_LIMIT) parts = parts.dropLast(1)
        return parts.joinToString("").trim().takeIf { it.isNotEmpty() }
    }

    /** Commands that never change the picture or the project: the playhead and the selection. */
    val pictureNeutral = setOf("playhead.set", "playhead.step", "timeline.select", "project.select")

    /** Whether command [id] changes the project (the title row says "Editing…" while it runs): not a playhead move or a selection. */
    fun commandEdits(id: String): Boolean = id !in pictureNeutral

    /** Whether Share offers [format]: nothing while work runs ([canShare] false); rendered formats need a non-empty sequence. */
    fun isShareAvailable(format: VideoShareFormat, canShare: Boolean, durationFrames: Long): Boolean =
        canShare && (!format.isVideo || durationFrames > 0)

    /** Senko's 23 interface languages (English included) as speech locales (Speech's own list is not available synchronously). */
    val SPEECH_LANGUAGES = listOf("en-US", "ar-SA", "de-DE", "es-ES", "fil-PH", "fr-FR", "hi-IN", "id-ID", "it-IT", "ja-JP", "ko-KR", "ms-MY", "nl-NL", "pl-PL", "pt-BR", "ro-RO", "ru-RU", "th-TH",
        "tr-TR", "uk-UA", "vi-VN", "zh-CN", "zh-TW")

    /** The speech language menu: Senko's languages, the device's and the current choice, each once. */
    fun speechLanguages(device: String, current: String): List<String> = (SPEECH_LANGUAGES + device + current).filter { it.isNotBlank() }.distinct()

    /**
     * The pixel under a tap at ([x], [y]) on a monitor [viewWidth] × [viewHeight] that shows an [imageWidth] × [imageHeight]
     * picture scaled to fit and centred; null outside the picture (the black surround). iOS twin: VideosChrome.imagePixel.
     */
    fun imagePixel(x: Float, y: Float, viewWidth: Float, viewHeight: Float, imageWidth: Int, imageHeight: Int): Pair<Int, Int>? {
        if (viewWidth <= 0 || viewHeight <= 0 || imageWidth <= 0 || imageHeight <= 0) return null
        val scale = minOf(viewWidth / imageWidth, viewHeight / imageHeight)
        val left = (viewWidth - imageWidth * scale) / 2; val top = (viewHeight - imageHeight * scale) / 2
        val px = (x - left) / scale; val py = (y - top) / scale
        if (px < 0 || py < 0 || px >= imageWidth || py >= imageHeight) return null
        return px.toInt() to py.toInt()
    }

    /** The file name Save to Files proposes: the project's title (or "Video") with the export's extension. */
    fun saveName(title: String, extension: String): String {
        val base = title.replace(Regex("[\\\\/:*?\"<>|\\u0000-\\u001f]"), "_").trim().ifEmpty { "Video" } // l10n-ok: a file name
        return if (extension.isEmpty()) base else "$base.$extension"
    }
}

// The chrome's composables: the suite header, the title row and the banners. iOS twin: VideosScreen's header, titleLine
// and banners.

/**
 * The editor header (Photos' rule): ember Done leading, then Undo · Redo · Ask Senko · Share · ⋯ as 48dp buttons in one capsule
 * ([EditorHeaderCapsule]). Narrower than
 * `EditorHeaderRules.redoMinWidthDp(5)` Redo moves into ⋯; Share never folds; Done shows its label only where it fits
 * beside the buttons ([inline] layouts always label it), else its checkmark described "Done". [inline]: wide and
 * landscape windows put the title row in the bar.
 */
@Composable
internal fun VideosEditorBar(model: VideosModel, widthDp: Int, inline: Boolean, onRename: () -> Unit, onSettings: () -> Unit, onMixer: () -> Unit,
                             onTools: () -> Unit, onDelete: () -> Unit, formOpen: Boolean = false, onDone: () -> Unit = { model.close() },
                             onHistory: () -> Unit = {}, onHeaderBounds: (List<androidx.compose.ui.geometry.Rect>) -> Unit = {}) {
    // Done and the capsule (root coordinates): what still takes presses under a form that shows a mask or points.
    var doneBounds by remember { mutableStateOf<androidx.compose.ui.geometry.Rect?>(null) }
    var capsuleBounds by remember { mutableStateOf<androidx.compose.ui.geometry.Rect?>(null) }
    LaunchedEffect(doneBounds, capsuleBounds) { onHeaderBounds(listOfNotNull(doneBounds, capsuleBounds)) }
    val trackDone = Modifier.onGloballyPositioned { doneBounds = it.boundsInRoot() }
    val locked = model.busy || model.recordingSince != null
    // Done stays usable while Ask Senko works: close() stops it, waits for its squash and the parked playhead, then closes.
    val doneOn = !locked || model.askHolding || model.askPanel.busy
    val items = EditorHeaderRules.items(VideosChrome.headerItems, widthDp)
    val closeText = stringResource(R.string.common_close)
    Row(Modifier.fillMaxWidth().padding(horizontal = EditorHeaderRules.MARGIN_DP.dp).heightIn(min = 56.dp).testTag("videos.editor.bar"),
        verticalAlignment = Alignment.CenterVertically) {
        // The suite's circle X (Docs, Sheets, Slides, Photos), in the 48dp slot the header rules reserve for it.
        EditorTip(closeText) { tip ->
            SenkoCloseButton(onClick = onDone, enabled = doneOn, description = closeText,
                modifier = Modifier.then(tip).then(trackDone).testTag("videos.editor.done"))
        }
        if (inline) Row(Modifier.weight(1f).padding(horizontal = 8.dp), verticalAlignment = Alignment.CenterVertically) { VideosTitleLine(model, inline = true, onRename) }
        else Spacer(Modifier.weight(1f).widthIn(min = EditorHeaderRules.GAP_DP.dp))
        EditorHeaderCapsule(Modifier.onGloballyPositioned { capsuleBounds = it.boundsInRoot() }.testTag("videos.editor.capsule")) {
            items.forEach { item ->
                when (item) {
                    EditorHeaderItem.UNDO -> {
                        val on = !locked && model.snapshot.optBoolean("canUndo")
                        EditorTip(stringResource(R.string.videos_undo)) { tip ->
                            SenkoIconButton(Icons.AutoMirrored.Outlined.Undo, stringResource(R.string.videos_undo), { model.dismissSenkoUpdate(); model.undo() },
                                selected = null, enabled = on, modifier = tip.testTag("videos.undo"), tone = SenkoIconTone.Ember)
                        }
                    }
                    EditorHeaderItem.REDO -> {
                        val on = !locked && model.snapshot.optBoolean("canRedo")
                        EditorTip(stringResource(R.string.videos_redo)) { tip ->
                            SenkoIconButton(Icons.AutoMirrored.Outlined.Redo, stringResource(R.string.videos_redo), { model.redo() },
                                selected = null, enabled = on, modifier = tip.testTag("videos.redo"), tone = SenkoIconTone.Ember)
                        }
                    }
                    // Share and More wait for an open form (Done closes it with the project).
                    EditorHeaderItem.SHARE -> VideosShareButton(model, enabled = !formOpen)
                    EditorHeaderItem.MORE -> VideosMoreButton(model, foldedRedo = EditorHeaderItem.REDO !in items, onRename, onSettings, onMixer, onTools, onDelete, onHistory, enabled = !formOpen)
                    EditorHeaderItem.ASK -> VideosAskButton(model, pill = VideosChrome.showsAskPill(model.layoutMode == VideosLayoutMode.WIDE, widthDp.toFloat()))
                }
            }
        }
    }
}

/**
 * Ask Senko in the header (tag `videos.ask`): the Senko mark in ember on phones (a 48 dp button), an "Ask Senko" pill (ember
 * on a 12 % ember capsule) on wide windows. It opens the panel about the selection (a title, a clip, the in/out range);
 * while a message runs it only shows the panel. iOS twin: VideosScreen.askButton.
 */
@Composable
// style: exception (Style composition: composes SenkoAskButton with Videos' tag, tooltip, selection and working state; draws no control look of its own)
private fun VideosAskButton(model: VideosModel, pill: Boolean) {
    val label = stringResource(R.string.editor_ask)
    // The panel minimized while Senko works: a ring turns around the mark.
    val working = askSenkoWorking(model.askPanel)
    EditorTip(label) { tip ->
        SenkoAskButton(label, { model.openAsk() }, tip.semantics { selected = model.askOpen }.askSenkoWorkingState(working).testTag("videos.ask"),
            label = if (pill) label else null, enabled = model.askEntryEnabled, working = working, promoted = pill)
    }
}

/** Share: the six formats with icons, then "Project with media" (tags `videos.share.<format>`); a format then offers
 *  Share or Save to Files (`videos.share.send`, `videos.share.save`). Opening the menus changes nothing: playback keeps
 *  going until an action is chosen. */
@Composable
// style: exception (Style composition: composes SenkoIconButton and two SenkoMenus with their rows; draws no control look of its own)
private fun VideosShareButton(model: VideosModel, enabled: Boolean = true) {
    val on = model.canShare && enabled
    var formats by remember { mutableStateOf(false) }
    var chosen by remember { mutableStateOf<VideoShareFormat?>(null) }
    Box {
        EditorTip(stringResource(R.string.videos_share)) { tip ->
            SenkoIconButton(Icons.Outlined.IosShare, stringResource(R.string.videos_share), { formats = true }, selected = null, enabled = on,
                modifier = tip.testTag("videos.share"), tone = SenkoIconTone.Ember)
        }
        SenkoMenu(formats, { formats = false }, alignEnd = true) {
            if (model.sequence.optLong("durationFrames") <= 0) Text(stringResource(R.string.videos_share_empty), Modifier.padding(horizontal = SenkoSpace.s12, vertical = SenkoSpace.s8),
                style = MaterialTheme.typography.labelMedium, color = MaterialTheme.colorScheme.onSurfaceVariant)
            VideoShareFormat.entries.forEach { format ->
                if (format == VideoShareFormat.PROJECT) SenkoMenuDivider()
                SenkoMenuItem(
                    stringResource(format.label),
                    onClick = { formats = false; chosen = format },
                    modifier = Modifier.testTag(format.tag),
                    icon = format.icon,
                    enabled = model.isShareAvailable(format),
                )
            }
        }
        SenkoMenu(chosen != null, { chosen = null }, alignEnd = true) {
            SenkoMenuItem(
                stringResource(R.string.videos_share_send),
                onClick = { chosen?.let { model.share(it, VideoShareKind.SHARE) }; chosen = null },
                modifier = Modifier.testTag("videos.share.send"),
                icon = Icons.Outlined.IosShare,
            )
            SenkoMenuItem(
                stringResource(R.string.videos_save_to_files),
                onClick = { chosen?.let { model.share(it, VideoShareKind.SAVE) }; chosen = null },
                modifier = Modifier.testTag("videos.share.save"),
                icon = Icons.Outlined.SaveAlt,
            )
        }
    }
}

/** ⋯: Redo (when folded), History (compact, landscape and tabletop: a wide window shows it in the inspector), Rename…,
 *  Project settings…, Audio mixer, Editing tools, Relink media (n) when media is missing, then Delete Video… (asks first). */
@Composable
// style: exception (Style composition: composes SenkoIconButton and a SenkoMenu with its rows; draws no control look of its own)
private fun VideosMoreButton(model: VideosModel, foldedRedo: Boolean, onRename: () -> Unit, onSettings: () -> Unit, onMixer: () -> Unit,
                             onTools: () -> Unit, onDelete: () -> Unit, onHistory: () -> Unit, enabled: Boolean = true) {
    val locked = model.busy || model.recordingSince != null || !enabled
    var menu by remember { mutableStateOf(false) }
    Box {
        EditorTip(stringResource(R.string.videos_video_actions)) { tip ->
            SenkoIconButton(Icons.Outlined.MoreHoriz, stringResource(R.string.videos_video_actions), { menu = true }, selected = null, enabled = !locked,
                modifier = tip.testTag("videos.more"), tone = SenkoIconTone.Ember)
        }
        SenkoMenu(menu, { menu = false }, alignEnd = true) {
            // The narrowest bars keep Redo here (EditorHeaderRules.redoMinWidthDp), as Photos does.
            if (foldedRedo) SenkoMenuItem(
                stringResource(R.string.videos_redo),
                onClick = { menu = false; model.redo() },
                modifier = Modifier.testTag("videos.menu.redo"),
                icon = Icons.AutoMirrored.Outlined.Redo,
                enabled = model.snapshot.optBoolean("canRedo"),
            )
            if (VideosChrome.showsHistoryMenu(model.layoutMode)) SenkoMenuItem(
                stringResource(R.string.editor_history_title),
                onClick = { menu = false; onHistory() },
                modifier = Modifier.testTag("videos.menu.history"),
                icon = Icons.Outlined.History,
            )
            SenkoMenuItem(
                stringResource(R.string.editor_rename_menu),
                onClick = { menu = false; onRename() },
                modifier = Modifier.testTag("videos.menu.rename"),
                icon = Icons.Outlined.Edit,
            )
            SenkoMenuItem(
                stringResource(R.string.videos_menu_settings),
                onClick = { menu = false; onSettings() },
                modifier = Modifier.testTag("videos.menu.settings"),
                icon = Icons.Outlined.Settings,
                enabled = model.commands.objects().any { it.optString("id") == "sequence.settings" },
            )
            SenkoMenuItem(
                stringResource(R.string.videos_menu_mixer),
                onClick = { menu = false; onMixer() },
                modifier = Modifier.testTag("videos.menu.mixer"),
                icon = Icons.Outlined.Tune,
            )
            SenkoMenuItem(
                stringResource(R.string.videos_menu_tools),
                onClick = { menu = false; onTools() },
                modifier = Modifier.testTag("videos.menu.tools"),
                icon = Icons.Outlined.Build,
            )
            if (model.missingMedia.isNotEmpty()) SenkoMenuItem(
                stringResource(R.string.videos_menu_relink, model.missingMedia.size),
                onClick = { menu = false; onTools() },
                modifier = Modifier.testTag("videos.menu.relink"),
                icon = Icons.Outlined.Warning,
            )
            SenkoMenuDivider()
            SenkoMenuItem(
                stringResource(R.string.videos_menu_delete),
                onClick = { menu = false; onDelete() },
                modifier = Modifier.testTag("videos.menu.deleteVideo"),
                icon = Icons.Outlined.Delete,
                tone = SenkoMenuTone.Destructive,
            )
        }
    }
}

/**
 * The title (tap to rename), the save state (Saved / Editing… / Not saved, muted as Photos shows every state) and
 * `duration · W × H · fps`. [inline] (in the bar): one line, the title stopping at 280dp. Under the bar: one line when
 * everything fits whole, else the detail moves to a second line.
 */
@Composable
internal fun VideosTitleLine(model: VideosModel, inline: Boolean, onRename: () -> Unit) {
    val muted = MaterialTheme.colorScheme.onSurfaceVariant
    val title = model.projectTitle.ifEmpty { stringResource(R.string.videos_untitled) }
    val state = model.saveState
    val saveText = stringResource(EditorHeaderRules.saveState(state.first, state.second, state.third))
    val fps = stringResource(R.string.videos_fps, "%s")
    val detail = model.titleDetail { fps.replace("%s", it) }
    val renameLabel = stringResource(R.string.videos_rename_title)
    val titleStyle = if (inline) MaterialTheme.typography.titleMedium.copy(fontWeight = FontWeight.SemiBold) else MaterialTheme.typography.titleLarge.copy(fontWeight = FontWeight.SemiBold)
    val small = MaterialTheme.typography.labelMedium
    val locked = model.busy || model.recordingSince != null
    @Composable fun TitleButton(modifier: Modifier) {
        Row(modifier.heightIn(min = 48.dp).clip(RoundedCornerShape(SenkoRadius.md)).clickable(enabled = !locked, onClickLabel = renameLabel, onClick = onRename)
            .semantics { contentDescription = title; heading() }.testTag("videos.editor.title"),
            verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
            Text(title, Modifier.weight(1f, fill = false), style = titleStyle, maxLines = 1, overflow = TextOverflow.Ellipsis)
            Icon(Icons.Outlined.Edit, null, Modifier.size(SenkoIconSize.inline), tint = muted)
        }
    }
    @Composable fun SaveState() = Text(saveText, style = small, color = muted, maxLines = 1, softWrap = false, modifier = Modifier.testTag("videos.editor.saveState"))
    @Composable fun Detail(modifier: Modifier = Modifier) = Text(detail, modifier.testTag("videos.editor.detail"), style = small, color = muted, maxLines = 1, overflow = TextOverflow.Ellipsis)
    if (inline) {
        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            TitleButton(Modifier.widthIn(max = 280.dp).weight(1f, fill = false)); SaveState(); Detail(Modifier.weight(1f, fill = false))
        }
        return
    }
    BoxWithConstraints(Modifier.fillMaxWidth()) {
        val measurer = rememberTextMeasurer()
        val density = LocalDensity.current
        // Title + pencil, save state and detail, each whole, with 8dp between: one line when they fit.
        val needed = remember(title, saveText, detail, titleStyle, small, density) {
            with(density) {
                measurer.measure(title, titleStyle).size.width.toDp() + 20.dp + 8.dp + measurer.measure(saveText, small).size.width.toDp() + 8.dp +
                    measurer.measure(detail, small).size.width.toDp()
            }
        }
        if (needed <= maxWidth) Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            TitleButton(Modifier); SaveState(); Spacer(Modifier.weight(1f)); Detail()
        } else Column(Modifier.fillMaxWidth()) {
            Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) { TitleButton(Modifier.weight(1f, fill = false)); SaveState() }
            Detail(Modifier.padding(bottom = 4.dp))
        }
    }
}

/** [fraction] (0–1) as the locale's whole percentage ("42 %" in German, "%42" in Turkish), rounded down. */
@Composable
private fun percent(fraction: Double): String {
    val locale = androidx.compose.ui.platform.LocalConfiguration.current.locales[0] ?: java.util.Locale.getDefault()
    return java.text.NumberFormat.getPercentInstance(locale).format(kotlin.math.floor(fraction.coerceIn(0.0, 1.0) * 100) / 100)
}

/**
 * The notices: a voice-over recording, a transfer, a running export, and "Updated by Senko" after the agent changed the
 * project (Undo takes the agent's change back). [recording]: the recording banner (it lasts, so the editor lets it push the
 * workspace down); [transient]: the passing ones, which the editor floats over the monitor ([floating]: on an opaque card)
 * so the layout never jumps. The library shows them all at the bottom.
 */
@Composable
internal fun VideosBanners(model: VideosModel, recording: Boolean = true, transient: Boolean = true, floating: Boolean = false) {
    val since = model.recordingSince
    val transfer = model.transferLabel
    val progress = model.progress
    if (recording && since != null) {
        var seconds by remember(since) { mutableLongStateOf(0L) }
        LaunchedEffect(since) { while (true) { seconds = (System.currentTimeMillis() - since) / 1000; kotlinx.coroutines.delay(1000) } }
        SenkoBanner(stringResource(R.string.videos_voice_over, seconds.toInt()), { Icon(Icons.Outlined.Mic, null, Modifier.size(SenkoIconSize.control)) }, "videos.editor.recording") {
            SenkoBannerAction(stringResource(R.string.videos_stop_and_save), Icons.Outlined.RadioButtonChecked, true, "videos.editor.recording.stop") { model.stopRecording() }
            SenkoBannerAction(stringResource(R.string.videos_discard), Icons.Outlined.Delete, true, "videos.editor.recording.discard") { model.discardRecording() }
        }
    }
    if (!transient) return
    if (!(model.showsSenkoNotice || (since == null && (transfer != null || progress != null)))) return
    // A recording's banner covers transfers and exports (none runs while it records).
    val notices: @Composable () -> Unit = { Column {
    if (since == null && transfer != null) {
        val fraction = model.transferProgress
        SenkoBanner(if (model.cancellingTransfer) stringResource(R.string.videos_cancelling) else transfer, { Icon(Icons.Outlined.Downloading, null, Modifier.size(SenkoIconSize.control)) },
            "videos.editor.transfer", floating = floating, detail = fraction?.let { percent(it) },
            progress = fraction?.let { EditorBannerProgress.Fraction(it.toFloat()) } ?: EditorBannerProgress.Running) {
            EditorTip(stringResource(R.string.videos_cancel_transfer)) { tip ->
                SenkoIconButton(Icons.Outlined.Cancel, stringResource(R.string.videos_cancel_transfer), { model.cancelTransfer() }, selected = null,
                    enabled = !model.cancellingTransfer, modifier = tip.testTag("videos.editor.transfer.cancel"))
            }
        }
    } else if (since == null && progress != null) {
        // "Working" then its percentage, apart: only the word may ellipsize (a narrow monitor column, German).
        SenkoBanner(stringResource(R.string.videos_working), { Icon(Icons.Outlined.Settings, null, Modifier.size(SenkoIconSize.control)) },
            "videos.editor.progress", floating = floating, detail = percent(progress), progress = EditorBannerProgress.Fraction(progress.toFloat())) {
            SenkoBannerAction(stringResource(R.string.videos_stop), Icons.Outlined.StopCircle, true, "videos.editor.progress.stop") { model.cancelExport() }
        }
    }
    if (model.showsSenkoNotice) {
        val locked = model.busy || model.recordingSince != null
        SenkoBanner(stringResource(R.string.videos_updated_by_senko), { Icon(painterResource(R.drawable.senko_mark), null, Modifier.size(SenkoIconSize.control)) }, "videos.editor.senkoBanner", floating = floating) {
            EditorTip(stringResource(R.string.videos_undo)) { tip ->
                SenkoIconButton(Icons.AutoMirrored.Outlined.Undo, stringResource(R.string.videos_undo), { model.undoSenkoUpdate() }, selected = null,
                    enabled = !locked, modifier = tip.testTag("videos.editor.senkoBanner.undo"))
            }
            EditorTip(stringResource(R.string.videos_dismiss_update)) { tip ->
                SenkoIconButton(Icons.Outlined.Close, stringResource(R.string.videos_dismiss_update), { model.dismissSenkoUpdate() }, selected = null,
                    modifier = tip.testTag("videos.editor.senkoBanner.dismiss"))
            }
        }
    }
    } }
    if (floating) Surface(Modifier.fillMaxWidth(), shape = RoundedCornerShape(SenkoRadius.xl), color = MaterialTheme.colorScheme.surface, shadowElevation = SenkoElevation.raised,
        border = BorderStroke(SenkoBorder.regular, MaterialTheme.colorScheme.primary.copy(alpha = SenkoOpacity.toneFill))) { notices() }
    else notices()
}
