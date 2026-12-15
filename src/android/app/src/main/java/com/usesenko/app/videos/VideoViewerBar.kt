package com.usesenko.app.videos

import com.usesenko.app.ui.components.SenkoFitText
import com.usesenko.app.ui.theme.SenkoType
import com.usesenko.app.ui.theme.SenkoRadius
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Shape
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.hideFromAccessibility
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.rememberTextMeasurer
import androidx.compose.ui.unit.Density
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.usesenko.app.BuildConfig
import com.usesenko.app.R
import com.usesenko.app.ui.direction.KeepLtr
import com.usesenko.app.ui.direction.leftToRight
import org.json.JSONObject

/** The viewer bar's pure rules (unit-tested). iOS twin: VideoViewerBar and `VideoTransport.stepsEnabled`. */
internal object VideoViewerBarRules {
    /** The bar's side paddings and the gap between its three groups. */
    const val PADDING = 12f
    const val GAP = 8f
    /** The transport: three 48 dp targets, 4 apart. */
    const val TRANSPORT_WIDTH = 3 * 48f + 2 * 4f
    /** The 48 dp bar's text stops growing here (iOS clamps at its largest non-accessibility size); past
     *  [VideosLayout.LARGE_FONT_SCALE] a bar whose column scrolls stacks instead ([stacked]). */
    const val TEXT_SCALE_CAP = 1.3f

    /** Whether the sequence's length shows in a bar [barWidthDp] wide (its paddings included) whose timecodes are
     *  [timecodeWidthDp] wide: each side of the centred transport must hold one. A narrower bar drops the length first; the
     *  playhead's timecode and the buttons always stay. */
    fun showsLength(barWidthDp: Float, timecodeWidthDp: Float): Boolean = centredSide(barWidthDp) >= timecodeWidthDp

    /** The room each side of the transport gets when it is centred in a bar [barWidthDp] wide (paddings included). */
    fun centredSide(barWidthDp: Float): Float = (barWidthDp - 2 * PADDING - TRANSPORT_WIDTH - 2 * GAP) / 2

    /** The playhead timecode's least size: the Style fit text's floor (`SenkoType.fitFloor`, which `SenkoFitTextDefaults.Floor` reads, about iOS's 0.7
     *  minimum scale of 13). */
    val MIN_TIMECODE_SP = SenkoType.fitFloor.value

    /**
     * The bar's two sides, (playhead, trailing), in dp, for a bar [barWidthDp] wide (paddings included) whose playhead
     * timecode is [minTimecodeWidthDp] wide at [MIN_TIMECODE_SP]. The transport stays centred (the length showing or not)
     * while the playhead fits at that size; in a narrower bar it moves toward the trailing edge only as far as the playhead
     * needs, so the timecode stays whole. Trailing 0 means no trailing room (and no gap before it).
     */
    fun sides(barWidthDp: Float, minTimecodeWidthDp: Float): Pair<Float, Float> {
        val side = centredSide(barWidthDp)
        if (side >= minTimecodeWidthDp) return side to side
        val free = barWidthDp - 2 * PADDING - TRANSPORT_WIDTH - 2 * GAP
        val trailing = maxOf(0f, free - minTimecodeWidthDp)
        return if (trailing > 0f) (free - trailing) to trailing else maxOf(0f, free + GAP) to 0f
    }

    /** Large text stacks the timecodes on a row above the buttons, where the bar's column scrolls ([scrolls]) and so can
     *  grow; elsewhere the bar keeps its 48 dp with its text capped at [TEXT_SCALE_CAP]. */
    fun stacked(fontScale: Float, scrolls: Boolean): Boolean = scrolls && fontScale >= VideosLayout.LARGE_FONT_SCALE

    /** The frame steps: an empty sequence has nothing to step through (dim, as Play); work running or a voice-over
     *  recording ([locked]) holds them too. */
    fun stepsEnabled(durationFrames: Long, locked: Boolean): Boolean = durationFrames > 0 && !locked

    /** The picture's empty state (a quiet film glyph, "Preview is empty"): the sequence has no frames, whatever media the
     *  project holds. */
    fun emptyPicture(sequence: JSONObject): Boolean = sequence.optLong("durationFrames") <= 0

    /** What the monitor draws: a sequence with no frames shows the film glyph (keyed on length alone, even if a stale
     *  picture is still around); one with frames shows its picture, or, while its first picture loads ([hasImage] false),
     *  the plain black picture area with no text. */
    fun picture(sequence: JSONObject, hasImage: Boolean): MonitorPictureState = when {
        emptyPicture(sequence) -> MonitorPictureState.EMPTY
        hasImage -> MonitorPictureState.IMAGE
        else -> MonitorPictureState.LOADING
    }

    /** What TalkBack hears for the picture in [state]: the frame, "Preview is empty", or nothing while the first picture
     *  loads (nothing is drawn then either). */
    @androidx.annotation.StringRes fun pictureLabel(state: MonitorPictureState): Int? = when (state) {
        MonitorPictureState.IMAGE -> com.usesenko.app.R.string.videos_monitor_preview
        MonitorPictureState.EMPTY -> com.usesenko.app.R.string.videos_monitor_preview_empty
        MonitorPictureState.LOADING -> null
    }
}

/** The monitor's three states ([VideoViewerBarRules.picture]). */
internal enum class MonitorPictureState { IMAGE, EMPTY, LOADING }

/** Debug-only counts for the device tests: a playhead tick recomposes the timecode leaf, never the bar or the monitor. */
internal object VideoViewerProbe {
    var barBuilds = 0
    var monitorBuilds = 0
    var timecodeBuilds = 0
}

/** The viewer panel's picture shape: rounded at the top, joined to its bar ([split]: tabletop, rounded all round). */
internal fun videoPictureShape(split: Boolean): Shape =
    if (split) RoundedCornerShape(SenkoRadius.md) else RoundedCornerShape(topStart = SenkoRadius.md, topEnd = SenkoRadius.md)

/** The viewer panel's bar shape: rounded at the foot, joined to the picture ([split]: tabletop, rounded all round). */
internal fun videoViewerBarShape(split: Boolean): Shape =
    if (split) RoundedCornerShape(SenkoRadius.md) else RoundedCornerShape(bottomStart = SenkoRadius.md, bottomEnd = SenkoRadius.md)

/**
 * The viewer panel's bar under the picture ([VideosLayout.VIEWER_BAR_HEIGHT]): the playhead's timecode leading (ember,
 * with the playback status under it while the preview prepares), the transport centred and the sequence's length trailing
 * (secondary). A bar too narrow for both timecodes drops the length ([VideoViewerBarRules.showsLength]). [stacked] (large
 * text, a scrolling column): both timecodes on one row above the buttons, the bar growing as it needs. Time and transport
 * read left to right in every language. The playhead is read in a leaf ([ViewerTimecode]), so a frame tick recomposes the
 * timecode's text, not the bar (B8). iOS twin: src/ios/Videos/UI/VideoViewerBar.swift.
 */
@Composable internal fun VideoViewerBar(model: VideosModel, modifier: Modifier = Modifier, stacked: Boolean = false, shape: Shape = videoViewerBarShape(false)) {
    if (BuildConfig.DEBUG) VideoViewerProbe.barBuilds++
    val durationFrames = model.sequence.optLong("durationFrames")
    val duration = durationFrames.coerceAtLeast(1)
    val fps = model.nominalFps
    val style = SenkoType.footnote.copy(fontFamily = FontFamily.Monospace).leftToRight()
    val secondary = MaterialTheme.colorScheme.onSurfaceVariant
    /** The sequence's length (TalkBack hears it in the playhead's label). */
    val length: @Composable () -> Unit = {
        Text(timecode(durationFrames, fps, duration), Modifier.testTag("videos.timecode.length").semantics { hideFromAccessibility() }, style = style, color = secondary,
            maxLines = 1, softWrap = false)
    }
    KeepLtr {
        Box(modifier.fillMaxWidth().testTag("videos.viewer.bar").background(MaterialTheme.colorScheme.surfaceContainer, shape)
            .padding(horizontal = VideoViewerBarRules.PADDING.dp)) {
            if (stacked) Column(Modifier.fillMaxWidth().padding(vertical = 4.dp), verticalArrangement = Arrangement.spacedBy(4.dp)) {
                Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.Top) {
                    ViewerPlayhead(model, fps, duration, durationFrames, style, Modifier.weight(1f), shrink = false)
                    Spacer(Modifier.width(VideoViewerBarRules.GAP.dp))
                    length()
                }
                Transport(model, Modifier.align(Alignment.CenterHorizontally))
            } else {
                val outer = LocalDensity.current
                // The bar keeps its height: its text stops growing at the cap (past it, a scrolling column stacks).
                CompositionLocalProvider(LocalDensity provides Density(outer.density, minOf(outer.fontScale, VideoViewerBarRules.TEXT_SCALE_CAP))) {
                    BoxWithConstraints(Modifier.fillMaxWidth().height(VideosLayout.VIEWER_BAR_HEIGHT.dp)) {
                        val measurer = rememberTextMeasurer()
                        val density = LocalDensity.current
                        // Every timecode of this sequence is as long as its length's (monospaced), so the playhead isn't read here.
                        val whole = timecode(durationFrames, fps, duration)
                        val needed = remember(whole.length, style, density) { with(density) { measurer.measure(whole, style).size.width.toDp() } }
                        val least = remember(whole.length, style, density) {
                            with(density) { measurer.measure(whole, style.copy(fontSize = VideoViewerBarRules.MIN_TIMECODE_SP.sp)).size.width.toDp() }
                        }
                        val barWidth = maxWidth.value + 2 * VideoViewerBarRules.PADDING
                        val showsLength = VideoViewerBarRules.showsLength(barWidth, needed.value)
                        val (playhead, trailing) = VideoViewerBarRules.sides(barWidth, least.value)
                        Row(Modifier.fillMaxSize(), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(VideoViewerBarRules.GAP.dp)) {
                            ViewerPlayhead(model, fps, duration, durationFrames, style, Modifier.width(playhead.dp), shrink = true)
                            Transport(model)
                            // Centred: the trailing side matches the playhead's, empty when the length doesn't fit.
                            if (trailing > 0f) Box(Modifier.width(trailing.dp).testTag("videos.viewer.trailing"), contentAlignment = Alignment.CenterEnd) {
                                if (showsLength) length()
                            }
                        }
                    }
                }
            }
        }
    }
}

/** The playhead's timecode with the playback status under it (it takes room only while waiting, so the timecode centres
 *  in the bar otherwise; its live region stays laid out for the announcements). */
@Composable private fun ViewerPlayhead(model: VideosModel, fps: Long, duration: Long, durationFrames: Long, style: TextStyle, modifier: Modifier, shrink: Boolean) {
    Column(modifier) {
        ViewerTimecode(model, fps, duration, durationFrames, style, shrink)
        VideoPlaybackStatus(model.playback)
    }
}

/** The leaf that reads the frame (B8): a tick recomposes only this text. [shrink]: a narrow column shrinks it (never
 *  under 9 sp) rather than cut it. */
@Composable private fun ViewerTimecode(model: VideosModel, fps: Long, duration: Long, durationFrames: Long, style: TextStyle, shrink: Boolean) {
    if (BuildConfig.DEBUG) VideoViewerProbe.timecodeBuilds++
    val frame = model.frame
    val label = LocalContext.current.resources.getString(R.string.videos_timeline_frame_of, frame, durationFrames)
    val text = timecode(frame, fps, duration)
    val tagged = Modifier.semantics { contentDescription = label }.testTag("videos.timecode")
    val ember = MaterialTheme.colorScheme.primary
    if (shrink) SenkoFitText(text, style, ember, tagged)
    else Text(text, tagged, style = style, color = ember, maxLines = 1, softWrap = false)
}
