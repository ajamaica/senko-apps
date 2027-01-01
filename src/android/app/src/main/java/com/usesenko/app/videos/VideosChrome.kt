package com.usesenko.app.videos

import androidx.annotation.StringRes
import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.outlined.Undo
import androidx.compose.material.icons.outlined.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.selected
import com.usesenko.app.R
import com.usesenko.app.ui.components.SenkoBanner
import com.usesenko.app.ui.components.SenkoBannerAction
import com.usesenko.app.ui.components.SenkoIconButton
import com.usesenko.app.ui.editor.EditorBannerProgress
import com.usesenko.app.ui.editor.EditorHeaderRules
import com.usesenko.app.ui.editor.EditorTip
import com.usesenko.app.ui.theme.SenkoBorder
import com.usesenko.app.ui.theme.SenkoElevation
import com.usesenko.app.ui.theme.SenkoIconSize
import com.usesenko.app.ui.theme.SenkoOpacity
import com.usesenko.app.ui.theme.SenkoRadius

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

    /** The Project menu's History: the phone layouts (compact, landscape, tabletop); a wide window shows History in its inspector. */
    fun showsHistoryMenu(mode: VideosLayoutMode): Boolean = mode != VideosLayoutMode.WIDE

    /** How long "Updated by Senko" stays before it dismisses itself. */
    const val SENKO_BANNER_MILLIS = 6_000L

    /** `30 fps`, `29.97 fps`: whole rates without decimals, others to at most three (the Project menu's and the
     *  project summary's). [fps] puts the number in the translated `videos_fps`. */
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

    /** The name of a copy of the project called [title], cut as a rename is so that the ending stays. */
    fun copyTitle(title: String): String {
        val ending = " copy" // l10n-ok: the ending every editor's Copy gives, saved in the project
        var parts = EditorHeaderRules.graphemes(title.trim())
        while (parts.sumOf { it.codePointCount(0, it.length) } > EditorHeaderRules.TITLE_LIMIT - ending.length) parts = parts.dropLast(1)
        return parts.joinToString("").trim() + ending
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
        // Undo waits for a form's change, as the bar's does.
        val locked = model.editsRefused || model.formChangeWaits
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
