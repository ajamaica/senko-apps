package com.usesenko.app.ui.chat

import android.content.Context
import android.content.Intent
import android.graphics.Bitmap
import android.media.MediaMetadataRetriever
import android.media.MediaPlayer
import android.net.Uri
import android.util.Log
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Audiotrack
import androidx.compose.material.icons.filled.Pause
import androidx.compose.material.icons.filled.PlayArrow
import androidx.compose.material.icons.filled.PlayCircleFilled
import androidx.compose.material.icons.filled.Videocam
import androidx.compose.material3.Icon
import androidx.compose.material3.LinearProgressIndicator
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.produceState
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.AnnotatedString
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.usesenko.app.R
import com.usesenko.app.data.LegacyStorageMigration
import com.usesenko.app.sandbox.SandboxKernel
import com.usesenko.app.ui.chat.text.MarkdownMedia
import com.usesenko.app.ui.chat.text.MdBlock
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.delay
import kotlinx.coroutines.withContext
import java.io.File
import com.usesenko.app.ui.theme.SenkoIconSize

private const val TAG = "MdStream"

/** A path as a log line may carry it: relative to its label when it is under shared storage or a connected folder. */
private fun shownPath(file: File?): String = com.usesenko.app.logging.LogPathRoots.shown(file?.absolutePath.toString())

/** A media address as a log line may carry it: no user-info, no query value, and its path labelled like any other. */
private fun shownUrl(url: String): String =
    com.usesenko.app.logging.LogPathRoots.shown(com.usesenko.app.util.SecretRedaction.address(url))


/**
 * The host file behind a markdown media url (`senko://attachments/x.mp4`, `file://…` or an absolute
 * path). A `senko://` url goes through the owning session's sandbox when [sessionId] is known (the
 * global mount table answers for whichever session booted last). When that misses (a draft session
 * renamed since, or another session's mounts) every session's bucket and then the global bucket are
 * searched for the same file name, like iOS walking its session cache.
 */
internal fun resolveMdMediaFile(context: Context, url: String, sessionId: String? = null): File? {
    if (url.isBlank()) return null
    // Only a `?` query is stripped: `#` is a legitimate file-name character here.
    val stripped = url.substringBefore('?')
    val senkoPath = MarkdownMedia.senkoPath(stripped)
    val primary: File? = when {
        senkoPath != null -> MarkdownMedia.sandboxPath(senkoPath).let {
            if (sessionId != null) SandboxKernel.resolveSessionHostPath(sessionId, it, context) else SandboxKernel.resolveHostPath(it)
        }
        // Host paths saved before the storage rename still name the old folders.
        stripped.startsWith("file://") -> File(LegacyStorageMigration.normalizeHostPath(Uri.parse(stripped).path ?: return null))
        stripped.startsWith("/") -> File(LegacyStorageMigration.normalizeHostPath(stripped))
        else -> null
    }
    if (primary != null && primary.exists() && primary.isFile) {
        Log.d(TAG, "resolveMdMediaFile url=${shownUrl(url)} sid=$sessionId -> primary=${shownPath(primary)}")
        return primary
    }
    if (senkoPath == null) {
        Log.d(TAG, "resolveMdMediaFile primary miss url=${shownUrl(url)} (non-senko scheme, no fallback)")
        return null
    }
    val (bucket, name) = MarkdownMedia.fallbackParts(senkoPath)
    File(context.filesDir, "senko-sessions").takeIf { it.isDirectory }?.listFiles()?.forEach { session ->
        val candidate = File(session, "$bucket/$name")
        if (candidate.exists() && candidate.isFile) {
            Log.d(TAG, "resolveMdMediaFile url=${shownUrl(url)} -> fallback=${shownPath(candidate)}")
            return candidate
        }
    }
    val global = File(context.filesDir, "senko-global/$bucket/$name")
    if (global.exists() && global.isFile) {
        Log.d(TAG, "resolveMdMediaFile url=${shownUrl(url)} -> global=${shownPath(global)}")
        return global
    }
    Log.w(TAG, "resolveMdMediaFile url=${shownUrl(url)} -> NOT FOUND (primary=${shownPath(primary)})")
    return null
}

/** Opens [file] in another app through the file provider and a chooser. */
private fun openExternally(context: Context, file: File, mime: String) {
    Log.d(TAG, "openMdMediaExternally file=${shownPath(file)} mime=$mime")
    val uri = try {
        androidx.core.content.FileProvider.getUriForFile(context, context.packageName + ".fileprovider", file)
    } catch (t: Throwable) {
        Log.w(TAG, "FileProvider failed: ${t.message}")
        Uri.fromFile(file)
    }
    val view = Intent(Intent.ACTION_VIEW).apply {
        setDataAndType(uri, mime)
        addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_ACTIVITY_NEW_TASK)
    }
    val chooser = Intent.createChooser(view, file.name).apply { addFlags(Intent.FLAG_ACTIVITY_NEW_TASK) }
    try {
        context.startActivity(chooser)
    } catch (t: Throwable) {
        Log.w(TAG, "startActivity failed: ${t.message}")
    }
}

/** The first frame of a video, decoded off-main; null without a file or on failure. */
@Composable
private fun videoThumbnail(file: File?): Bitmap? {
    val thumbnail by produceState<Bitmap?>(initialValue = null, key1 = file?.absolutePath) {
        val f = file ?: run {
            value = null
            return@produceState
        }
        value = withContext(Dispatchers.IO) {
            val retriever = MediaMetadataRetriever()
            try {
                retriever.setDataSource(f.absolutePath)
                retriever.getFrameAtTime(0, MediaMetadataRetriever.OPTION_CLOSEST_SYNC).also { frame ->
                    Log.d(TAG, "video thumbnail ${f.name} -> ${frame?.width}x${frame?.height}")
                }
            } catch (t: Throwable) {
                Log.w(TAG, "video thumbnail failed: ${t.message}")
                null
            } finally {
                runCatching { retriever.release() }
            }
        }
    }
    return thumbnail
}

/** A video card: thumbnail with a play button and the file name; a tap plays it full screen. */
@Composable
internal fun RenderMdVideo(block: MdBlock.Video) {
    val context = LocalContext.current
    val colors = currentMdColors()
    val sessionId = LocalMarkdownSessionId.current
    val file = remember(block.url, sessionId) { resolveMdMediaFile(context, block.url, sessionId) }
    val name = remember(block.url) { MarkdownMedia.fileName(block.url) }
    var playing by remember { mutableStateOf(false) }
    val thumbnail = videoThumbnail(file)
    if (playing && file != null) {
        com.usesenko.app.ui.media.SenkoFullscreenVideoPlayer(file = file, onDismiss = { playing = false })
    }
    Column(
        modifier = Modifier
            .fillMaxWidth()
            .padding(bottom = 8.dp)
            // style: exception (Markdown and code: a video card inside a Markdown reply)
            .clip(RoundedCornerShape(8.dp))
            .background(colors.inlineCodeBg)
            // style: exception (Markdown and code: a video card inside a Markdown reply)
            .border(0.5.dp, colors.tableBorder, RoundedCornerShape(8.dp))
            .clickable(enabled = file != null) {
                Log.d(TAG, "open fullscreen video for ${shownPath(file)}")
                playing = true
            },
    ) {
        Box(modifier = Modifier.fillMaxWidth().heightIn(min = 180.dp, max = 280.dp), contentAlignment = Alignment.Center) {
            thumbnail?.let {
                Image(bitmap = it.asImageBitmap(), contentDescription = block.alt.ifEmpty { name }, contentScale = ContentScale.Fit, modifier = Modifier.fillMaxWidth())
            }
            Icon(
                imageVector = Icons.Filled.PlayCircleFilled,
                contentDescription = stringResource(R.string.markdown_play_video),
                // style: exception (Camera and media overlays: the play glyph is white over any video thumbnail)
                tint = Color.White.copy(alpha = 0.9f),
                // style: exception (Camera and media overlays: the play glyph over a video thumbnail)
                modifier = Modifier.size(56.dp),
            )
        }
        Row(modifier = Modifier.fillMaxWidth().padding(horizontal = 10.dp, vertical = 6.dp), verticalAlignment = Alignment.CenterVertically) {
            Icon(imageVector = Icons.Filled.Videocam, contentDescription = null, tint = colors.blockquote, modifier = Modifier.size(SenkoIconSize.inline))
            Spacer(modifier = Modifier.width(4.dp))
            // style: exception (Markdown and code: a video card's file name)
            MdText(text = AnnotatedString(name), fontSize = 12.sp, color = colors.blockquote, maxLines = 1)
        }
    }
}

/**
 * An audio row: name, progress and position, play/pause in place. Without a playable file the row opens
 * the file in another app.
 */
@Composable
internal fun RenderMdAudio(block: MdBlock.Audio) {
    val context = LocalContext.current
    val colors = currentMdColors()
    val sessionId = LocalMarkdownSessionId.current
    val file = remember(block.url, sessionId) { resolveMdMediaFile(context, block.url, sessionId) }
    val name = remember(block.url) { MarkdownMedia.fileName(block.url) }
    val player = remember(file?.absolutePath) {
        if (file == null) null else try {
            MediaPlayer().apply {
                setDataSource(file.absolutePath)
                prepare()
            }
        } catch (t: Throwable) {
            Log.w(TAG, "audio prepare failed: ${t.message}")
            null
        }
    }
    DisposableEffect(player) {
        onDispose { runCatching { player?.release() } }
    }
    var playing by remember { mutableStateOf(false) }
    var positionMs by remember { mutableIntStateOf(0) }
    val durationMs = player?.duration ?: 0
    LaunchedEffect(playing) {
        while (playing && player != null) {
            positionMs = runCatching { player.currentPosition }.getOrDefault(0)
            if (!player.isPlaying) {
                playing = false
                break
            }
            delay(200)
        }
    }
    DisposableEffect(player) {
        player?.setOnCompletionListener {
            playing = false
            positionMs = 0
            runCatching { player.seekTo(0) }
        }
        onDispose { runCatching { player?.setOnCompletionListener(null) } }
    }
    val tint = colors.link
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .padding(bottom = 8.dp)
            // style: exception (Markdown and code: an audio card inside a Markdown reply)
            .clip(RoundedCornerShape(10.dp))
            .background(colors.inlineCodeBg)
            // style: exception (Markdown and code: an audio card inside a Markdown reply)
            .border(0.5.dp, colors.tableBorder, RoundedCornerShape(10.dp))
            .clickable(enabled = file != null) {
                val target = file ?: return@clickable
                when {
                    player == null -> openExternally(context, target, "audio/*")
                    playing -> {
                        runCatching { player.pause() }
                        playing = false
                    }
                    else -> runCatching {
                        player.start()
                        playing = true
                    }
                }
            }
            .padding(10.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Icon(imageVector = Icons.Filled.Audiotrack, contentDescription = null, tint = colors.blockquote, modifier = Modifier.size(SenkoIconSize.control))
        Column(modifier = Modifier.weight(1f).padding(horizontal = 10.dp)) {
            // style: exception (Markdown and code: an audio card's title)
            MdText(text = AnnotatedString(block.alt.ifEmpty { name }), fontSize = 13.sp, color = colors.text, maxLines = 1)
            val progress = if (durationMs > 0) positionMs.toFloat() / durationMs else 0f
            // style: exception (Camera and media overlays: the audio card's playback position bar)
            LinearProgressIndicator(
                progress = { progress.coerceIn(0f, 1f) },
                modifier = Modifier.fillMaxWidth().padding(top = 4.dp).height(3.dp),
                color = tint,
                trackColor = tint.copy(alpha = 0.2f),
            )
            if (durationMs > 0) {
                MdText(
                    text = AnnotatedString("${MarkdownMedia.duration(positionMs)} / ${MarkdownMedia.duration(durationMs)}"),
                    // style: exception (Markdown and code: an audio card's time)
                    fontSize = 11.sp,
                    color = colors.blockquote,
                )
            }
        }
        Icon(
            imageVector = if (playing) Icons.Filled.Pause else Icons.Filled.PlayArrow,
            contentDescription = stringResource(if (playing) R.string.media_pause else R.string.quicktest_audio_play),
            tint = tint,
            modifier = Modifier.size(SenkoIconSize.large),
        )
    }
}
