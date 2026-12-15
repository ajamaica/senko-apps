package com.usesenko.app.videos

import androidx.compose.foundation.shape.CircleShape
import com.usesenko.app.ui.components.SenkoIconButton
import com.usesenko.app.ui.theme.SenkoIconSize
import com.usesenko.app.ui.theme.SenkoSpace
import com.usesenko.app.ui.theme.SenkoBorder
import com.usesenko.app.ui.theme.SenkoRadius
import android.graphics.BitmapFactory
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.foundation.border
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.Close
import androidx.compose.material.icons.outlined.Colorize
import androidx.compose.material.icons.outlined.Movie
import androidx.compose.ui.graphics.Shape
import androidx.compose.ui.draw.clip
import com.usesenko.app.BuildConfig
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.foundation.gestures.awaitEachGesture
import androidx.compose.foundation.gestures.awaitFirstDown
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.input.pointer.PointerInputScope
import androidx.compose.ui.input.pointer.positionChanged
import androidx.compose.ui.layout.onSizeChanged
import androidx.compose.ui.platform.LocalDensity
import kotlinx.coroutines.CancellationException
import androidx.compose.ui.layout.boundsInRoot
import androidx.compose.ui.layout.onGloballyPositioned
import androidx.compose.ui.res.stringResource
import com.usesenko.app.R
import com.usesenko.app.ui.editor.EditorTip
import com.usesenko.app.ui.direction.KeepLtr

/** Ties playback to the screen showing it: the activity pausing pauses playback, and so does the
 *  editor leaving composition (the Production dialog dropped by navigation) once no other layout
 *  re-attaches by the next frame. Nothing resumes by itself. */
@Composable internal fun VideoPlaybackHost(playback: VideoPlayback) {
    val lifecycle = androidx.lifecycle.compose.LocalLifecycleOwner.current.lifecycle
    DisposableEffect(playback, lifecycle) {
        val observer = playback.lifecycleObserver()
        playback.attach()
        lifecycle.addObserver(observer)
        onDispose { lifecycle.removeObserver(observer); playback.detach() }
    }
}

/** One finger on the monitor, in dp, fed to the preview tool: down, moves (consumed once a drag runs, so nothing under
 *  scrolls), release; a stream that ends without a release (the system took the touch) drops the gesture. */
private suspend fun PointerInputScope.previewTouches(tool: VideoPreviewModel) = awaitEachGesture {
    fun dp(p: Offset) = Offset(p.x / density, p.y / density)
    val view = Size(size.width / density, size.height / density)
    val down = awaitFirstDown(requireUnconsumed = false)
    tool.touchBegan(dp(down.position), view)
    try {
        while (true) {
            val change = awaitPointerEvent().changes.firstOrNull { it.id == down.id }
            if (change == null) { tool.touchCancelled(); return@awaitEachGesture }
            if (!change.pressed) { tool.touchEnded(dp(change.position), view); return@awaitEachGesture }
            if (change.positionChanged()) {
                tool.touchMoved(dp(change.position), view)
                if (tool.dragging) change.consume()
            }
        }
    } catch (e: CancellationException) {
        tool.touchCancelled()
        throw e
    }
}

/**
 * The preview: the viewer panel's picture, [shape] its corners (rounded at the top, joined to the
 * bar under it; all round on tabletop). Senko's own surface (no system player view), so the frame
 * stays ours for direct manipulation. The neutral black surround stays in both themes so the warm
 * chrome cannot bias colour judgement. The picture is a leaf ([MonitorPicture]), so a playhead
 * tick or a new frame recomposes it, not the monitor. iOS twin: src/ios/Videos/UI/VideoMonitor.swift.
 */
@Composable internal fun Monitor(model: VideosModel, modifier: Modifier, height: Dp, shape: Shape = RoundedCornerShape(SenkoRadius.md)) {
    if (BuildConfig.DEBUG) VideoViewerProbe.monitorBuilds++
    VideoPlaybackHost(model.playback)
    val sampling = model.samplingId != null
    val ember = MaterialTheme.colorScheme.primary
    // The eyedropper's tap guard reads these bounds: a monitor that left the screen holds none.
    DisposableEffect(model) { onDispose { model.monitorBounds = null } }
    val density = LocalDensity.current.density
    /** The monitor's size in dp (the preview tool's view space). */
    var view by remember { mutableStateOf(Size.Zero) }
    // style: exception (Camera and media overlays: the picture's neutral black surround, the same in both themes)
    Box(modifier.height(height).background(Color.Black, shape).onGloballyPositioned { model.monitorBounds = it.boundsInRoot() }
        .onSizeChanged { view = Size(it.width / density, it.height / density) }
        .testTag("videos.monitor"), contentAlignment = Alignment.Center) {
        MonitorPicture(model, shape)
        // The preview tool (paused): tap selects, drag moves / scales / rotates, a quick second tap plays or pauses.
        if (!sampling) Box(Modifier.matchParentSize().pointerInput(model.previewTool) { previewTouches(model.previewTool) })
        // Handles and boxes over the picture are placed in physical picture coordinates (like the touches beside it).
        if (!sampling) KeepLtr { Box(Modifier.matchParentSize()) { VideoPreviewOverlay(model, view) } }
        // The eyedropper: an ember frame and a prompt; a tap on the picture picks its color, a tap on the surround
        // keeps it armed. iOS twin: VideoMonitor's sampling state.
        if (sampling) Box(Modifier.matchParentSize().border(SenkoBorder.strong, ember, shape)
            .pointerInput(model) { detectTapGestures { model.sample(it.x, it.y, size.width.toFloat(), size.height.toFloat()) } }
            .testTag("videos.preview.sampling"))
        // Above the tap area (a sibling), so Cancel never also picks.
        if (sampling) Box(Modifier.matchParentSize()) {
            Row(Modifier.align(Alignment.TopCenter).padding(SenkoSpace.s8).background(MaterialTheme.colorScheme.surface, CircleShape).padding(start = SenkoSpace.s12),
                verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(SenkoSpace.s6)) {
                Icon(Icons.Outlined.Colorize, null, Modifier.size(SenkoIconSize.control), tint = ember)
                // A narrow monitor (landscape, a form beside it) shortens the prompt, never Cancel.
                Text(stringResource(R.string.videos_form_sampling), Modifier.weight(1f, fill = false), style = MaterialTheme.typography.labelLarge,
                    color = MaterialTheme.colorScheme.onSurface, maxLines = 1, overflow = androidx.compose.ui.text.style.TextOverflow.Ellipsis)
                val cancel = stringResource(R.string.editor_cancel)
                EditorTip(cancel) { tip ->
                    SenkoIconButton(Icons.Outlined.Close, cancel, { model.endSampling() }, selected = null,
                        modifier = tip.testTag("videos.preview.sampling.cancel"))
                }
            }
        }
    }
}

/**
 * The picture: in order, the small scrub frame while the ruler is dragged, the playback frame (kept
 * after a stop until the full still replaces it), the full paused still (decoded once per still, not
 * per recomposition), clipped to the panel's corners (the handles over it are not). A sequence
 * with no frames (VideoViewerBarRules.emptyPicture) shows only a quiet film glyph and TalkBack hears "Preview is empty";
 * one with frames whose first picture is still loading is the plain black picture area, no text ([VideoViewerBarRules.picture]).
 * The leaf that reads the frame (B8).
 */
@Composable private fun MonitorPicture(model: VideosModel, shape: Shape) {
    val played by model.playback.frame.collectAsState()
    val preview = model.preview
    val still = remember(preview) { BitmapFactory.decodeByteArray(preview, 0, preview.size)?.asImageBitmap() }
    val scrub = model.scrubImage
    val scrubbed = remember(scrub) { scrub?.asImageBitmap() }
    val image = scrubbed ?: played?.asImageBitmap() ?: still
    val state = VideoViewerBarRules.picture(model.sequence, image != null)
    val label = VideoViewerBarRules.pictureLabel(state)
    when (state) {
        MonitorPictureState.IMAGE -> Image(image!!, stringResource(label!!, model.frame), Modifier.fillMaxSize().clip(shape),
            contentScale = ContentScale.Fit)
        MonitorPictureState.EMPTY -> Icon(Icons.Outlined.Movie, stringResource(label!!),
            Modifier.size(SenkoIconSize.display).testTag("videos.monitor.empty"),
            // style: exception (Camera and media overlays: a quiet glyph on the black picture area)
            tint = Color.White.copy(alpha = 0.45f))
        // The first picture of a sequence with frames is on its way: the black picture area alone (the monitor paints it).
        MonitorPictureState.LOADING -> {}
    }
}
