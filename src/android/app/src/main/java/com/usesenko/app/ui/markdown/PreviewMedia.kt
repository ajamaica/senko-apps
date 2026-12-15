package com.usesenko.app.ui.markdown

import android.content.Context
import android.content.Intent
import android.graphics.Bitmap
import android.media.MediaMetadataRetriever
import androidx.compose.foundation.Image
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.unit.dp
import androidx.core.content.FileProvider
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.LifecycleEventObserver
import androidx.lifecycle.compose.LocalLifecycleOwner
import coil.compose.AsyncImage
import com.usesenko.app.R
import com.usesenko.app.ui.chat.resolveMdMediaFile
import com.usesenko.app.ui.chat.text.MarkdownMedia
import com.usesenko.app.ui.media.NativeMediaPlayback
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.delay
import kotlinx.coroutines.withContext
import java.io.File
import com.usesenko.app.ui.theme.SenkoIconSize

@Composable
internal fun PreviewImage(url: String, alt: String) {
    // style: exception (Markdown and code: an image inside Markdown)
    Surface(shape = RoundedCornerShape(8.dp), color = MaterialTheme.colorScheme.surfaceVariant) {
        AsyncImage(url, alt.ifEmpty { MarkdownMedia.fileName(url) }, contentScale = ContentScale.Fit,
            modifier = Modifier.fillMaxWidth().heightIn(max = 360.dp).padding(vertical = 4.dp))
    }
}

@Composable
internal fun PreviewMedia(url: String, alt: String, video: Boolean) = key(url, video) {
    val context = LocalContext.current
    val file by produceState<File?>(null, url, context) {
        value = withContext(Dispatchers.IO) { runCatching { resolveMdMediaFile(context, url) }.getOrNull() }
    }
    val name = remember(url) { MarkdownMedia.fileName(url) }
    // style: exception (Markdown and code: a media card inside Markdown)
    Surface(shape = RoundedCornerShape(10.dp), color = MaterialTheme.colorScheme.surfaceVariant,
        modifier = Modifier.fillMaxWidth().padding(vertical = 4.dp)) {
        if (video) PreviewVideo(file, alt.ifEmpty { name }, name)
        else PreviewAudio(file, alt.ifEmpty { name })
    }
}

private fun openPreviewMedia(context: Context, file: File, type: String) {
    runCatching {
        val uri = FileProvider.getUriForFile(context, context.packageName + ".fileprovider", file)
        val view = Intent(Intent.ACTION_VIEW).setDataAndType(uri, type).addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
        context.startActivity(Intent.createChooser(view, file.name).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
    }
}

@Composable
private fun PreviewVideo(file: File?, alt: String, name: String) {
    val context = LocalContext.current
    val thumbnail by produceState<Bitmap?>(null, file) {
        value = withContext(Dispatchers.IO) {
            file?.let {
                val reader = MediaMetadataRetriever()
                try { reader.setDataSource(it.path); reader.getFrameAtTime(0, MediaMetadataRetriever.OPTION_CLOSEST_SYNC) }
                catch (_: Exception) { null }
                finally { reader.release() }
            }
        }
    }
    Column(Modifier.testTag("preview.video").clickable(enabled = file != null) { file?.let { openPreviewMedia(context, it, "video/*") } }) {
        Box(Modifier.fillMaxWidth().heightIn(min = 180.dp, max = 280.dp), contentAlignment = Alignment.Center) {
            thumbnail?.let { Image(it.asImageBitmap(), alt, Modifier.fillMaxWidth(), contentScale = ContentScale.Fit) }
            // style: exception (Camera and media overlays: the play glyph over a video thumbnail)
            Icon(Icons.Default.PlayCircleFilled, stringResource(R.string.markdown_play_video), Modifier.size(56.dp), tint = Color.White)
        }
        Row(Modifier.padding(10.dp, 6.dp), verticalAlignment = Alignment.CenterVertically) {
            Icon(Icons.Default.Videocam, null, Modifier.size(SenkoIconSize.inline))
            Text(name, Modifier.padding(start = 4.dp), style = MaterialTheme.typography.bodySmall, maxLines = 1)
        }
    }
}

@Composable
private fun PreviewAudio(file: File?, title: String) {
    val context = LocalContext.current
    val owner = LocalLifecycleOwner.current
    val playback = remember(file, context) { file?.let { NativeMediaPlayback(context, it.path, video = false) } }
    DisposableEffect(playback, owner) {
        val observer = LifecycleEventObserver { _, event ->
            when (event) {
                Lifecycle.Event.ON_STOP -> playback?.setForeground(false)
                Lifecycle.Event.ON_START -> playback?.setForeground(true)
                else -> Unit
            }
        }
        playback?.setForeground(owner.lifecycle.currentState.isAtLeast(Lifecycle.State.STARTED))
        owner.lifecycle.addObserver(observer)
        onDispose { owner.lifecycle.removeObserver(observer); playback?.close() }
    }
    LaunchedEffect(playback, playback?.playing) {
        while (playback?.playing == true) { playback.refresh(); delay(200) }
    }
    val canTap = playback?.ready == true || playback?.phase == NativeMediaPlayback.Phase.Failed
    Row(Modifier.fillMaxWidth().testTag("preview.audio").clickable(enabled = canTap) {
        when {
            playback?.phase == NativeMediaPlayback.Phase.Failed -> file?.let { openPreviewMedia(context, it, "audio/*") }
            playback?.playing == true -> playback.pause()
            else -> playback?.play()
        }
    }.padding(10.dp), verticalAlignment = Alignment.CenterVertically) {
        Icon(Icons.Default.Audiotrack, null, Modifier.size(SenkoIconSize.control))
        Column(Modifier.weight(1f).padding(horizontal = 10.dp)) {
            Text(title, style = MaterialTheme.typography.bodySmall, maxLines = 1)
            val duration = playback?.duration ?: 0
            val position = playback?.position ?: 0
            // style: exception (Camera and media overlays: the audio card's playback position bar)
            LinearProgressIndicator(progress = { if (duration > 0) (position.toFloat() / duration).coerceIn(0f, 1f) else 0f },
                modifier = Modifier.fillMaxWidth().padding(top = 4.dp).height(3.dp))
            if (duration > 0) Text("${MarkdownMedia.duration(position)} / ${MarkdownMedia.duration(duration)}",
                style = MaterialTheme.typography.labelSmall)
        }
        Icon(if (playback?.playing == true) Icons.Default.Pause else Icons.Default.PlayArrow,
            stringResource(if (playback?.playing == true) R.string.media_pause else R.string.quicktest_audio_play), Modifier.size(SenkoIconSize.large))
    }
}
