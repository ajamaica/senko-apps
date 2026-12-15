package com.usesenko.app.ui.media

import android.view.SurfaceHolder
import android.view.SurfaceView
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Pause
import androidx.compose.material.icons.filled.PlayArrow
import androidx.compose.material.icons.filled.Stop
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.unit.dp
import androidx.compose.ui.viewinterop.AndroidView
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.LifecycleEventObserver
import androidx.lifecycle.compose.LocalLifecycleOwner
import com.usesenko.app.R
import com.usesenko.app.ui.components.SenkoSpinner
import com.usesenko.app.ui.theme.SenkoControl
import com.usesenko.app.ui.theme.SenkoRadius
import com.usesenko.app.ui.theme.SenkoSpace
import kotlinx.coroutines.delay
import kotlinx.coroutines.isActive
import java.util.Locale

@Composable
fun InlineAudioPlayer(filePath: String, modifier: Modifier = Modifier) = key(filePath) {
    val playback = rememberMediaPlayback(filePath, video = false)
    Surface(modifier.fillMaxWidth(), shape = RoundedCornerShape(SenkoRadius.md), color = MaterialTheme.colorScheme.surfaceContainerHigh) {
        Column(Modifier.padding(12.dp).testTag("media.audio")) {
            PlaybackStatus(playback, audio = true)
            if (playback.error == null) {
                MediaTransport(playback, seekable = false)
                Text(filePath.substringAfterLast('/'), style = MaterialTheme.typography.labelSmall, maxLines = 1)
            }
        }
    }
}

@Composable
fun InlineVideoPlayer(filePath: String, modifier: Modifier = Modifier) = key(filePath) {
    val playback = rememberMediaPlayback(filePath, video = true)
    Surface(modifier.fillMaxWidth(), shape = RoundedCornerShape(SenkoRadius.md), color = MaterialTheme.colorScheme.surfaceContainerHigh) {
        Column(Modifier.testTag("media.video")) {
            // style: exception (Camera and media overlays: the video's black frame)
            Box(Modifier.fillMaxWidth().height(240.dp).background(Color.Black), contentAlignment = Alignment.Center) {
                MediaSurface(playback)
            }
            PlaybackStatus(playback)
            MediaTransport(playback, seekable = true)
        }
    }
}

@Composable
internal fun rememberMediaPlayback(source: String, video: Boolean): NativeMediaPlayback {
    val context = LocalContext.current
    val lifecycle = LocalLifecycleOwner.current.lifecycle
    val playback = remember(context, source, video) { NativeMediaPlayback(context, source, video) }
    DisposableEffect(playback, lifecycle) {
        val observer = LifecycleEventObserver { _, event ->
            if (event == Lifecycle.Event.ON_STOP) playback.setForeground(false)
            if (event == Lifecycle.Event.ON_START) playback.setForeground(true)
        }
        lifecycle.addObserver(observer)
        playback.setForeground(lifecycle.currentState.isAtLeast(Lifecycle.State.STARTED))
        onDispose { lifecycle.removeObserver(observer); playback.close() }
    }
    LaunchedEffect(playback) {
        while (isActive) { playback.refresh(); delay(200) }
    }
    return playback
}

@Composable
internal fun MediaSurface(playback: NativeMediaPlayback, modifier: Modifier = Modifier) {
    AndroidView(
        modifier = modifier.aspectRatio(playback.aspect).testTag("media.surface"),
        factory = { context -> SurfaceView(context).apply {
            holder.addCallback(object : SurfaceHolder.Callback {
                override fun surfaceCreated(holder: SurfaceHolder) { playback.attach(holder) }
                override fun surfaceChanged(holder: SurfaceHolder, format: Int, width: Int, height: Int) = Unit
                override fun surfaceDestroyed(holder: SurfaceHolder) { playback.attach(null) }
            })
        } },
        onRelease = { playback.attach(null) },
    )
}

@Composable
internal fun PlaybackStatus(playback: NativeMediaPlayback, audio: Boolean = false) {
    if (playback.phase == NativeMediaPlayback.Phase.Loading) {
        // The audio card is a plain card: the Style spinner, centred.
        if (audio) Box(Modifier.fillMaxWidth().padding(vertical = SenkoSpace.s8), contentAlignment = Alignment.Center) {
            SenkoSpinner(size = SenkoControl.Spinner.small, modifier = Modifier.testTag("media.loading"))
        }
        // style: exception (Camera and media overlays: the video player's loading bar)
        else LinearProgressIndicator(Modifier.fillMaxWidth().testTag("media.loading"))
    }
    playback.error?.let { message ->
        Text(if (audio) stringResource(R.string.media_audio_error, message) else stringResource(R.string.filebrowser_error_title) + ": " + message,
            modifier = Modifier.padding(12.dp).testTag("media.error"), color = MaterialTheme.colorScheme.error)
    }
}

@Composable
internal fun MediaTransport(playback: NativeMediaPlayback, seekable: Boolean, onScrub: (Boolean) -> Unit = {}) {
    var pending by remember(playback) { mutableStateOf<Float?>(null) }
    Row(Modifier.fillMaxWidth().padding(horizontal = 8.dp).testTag("media.transport"), verticalAlignment = Alignment.CenterVertically) {
        // style: exception (Camera and media overlays: the player's play and pause)
        IconButton(onClick = { if (playback.playing) playback.pause() else playback.play() },
            enabled = playback.ready, modifier = Modifier.testTag("media.play")) {
            Icon(if (playback.playing) Icons.Default.Pause else Icons.Default.PlayArrow,
                stringResource(if (playback.playing) R.string.media_pause else R.string.quicktest_audio_play))
        }
        Text(mediaTime(pending?.toInt() ?: playback.position), style = MaterialTheme.typography.labelSmall, modifier = Modifier.testTag("media.position"))
        // style: exception (Camera and media overlays: the player's position bar)
        if (seekable) Slider(value = pending ?: playback.position.toFloat(),
            onValueChange = { pending = it; onScrub(true) },
            onValueChangeFinished = { pending?.let { playback.seek(it.toInt()) }; pending = null; onScrub(false) },
            valueRange = 0f..playback.duration.coerceAtLeast(1).toFloat(), enabled = playback.ready,
            modifier = Modifier.weight(1f).testTag("media.seek"))
        // style: exception (Camera and media overlays: the audio player's position bar)
        else LinearProgressIndicator(progress = { playback.position.toFloat() / playback.duration.coerceAtLeast(1) },
            modifier = Modifier.weight(1f).padding(horizontal = 12.dp))
        Text(mediaTime(playback.duration), style = MaterialTheme.typography.labelSmall, modifier = Modifier.testTag("media.duration"))
        // style: exception (Camera and media overlays: the audio player's stop)
        if (!seekable && playback.playing) IconButton(onClick = playback::stop, modifier = Modifier.testTag("media.stop")) {
            Icon(Icons.Default.Stop, stringResource(R.string.voice_stop))
        }
    }
}

internal fun mediaTime(milliseconds: Int): String {
    val seconds = milliseconds.coerceAtLeast(0) / 1000
    return String.format(Locale.ROOT, "%d:%02d", seconds / 60, seconds % 60)
}
