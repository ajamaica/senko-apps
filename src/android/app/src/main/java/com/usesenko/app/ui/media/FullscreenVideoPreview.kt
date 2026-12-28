package com.usesenko.app.ui.media

import android.content.ClipData
import android.content.Context
import android.content.Intent
import android.view.View
import androidx.compose.animation.core.Animatable
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.gestures.Orientation
import androidx.compose.foundation.layout.*
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Close
import androidx.compose.material.icons.filled.Share
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalView
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.unit.IntOffset
import androidx.compose.ui.unit.dp
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import androidx.compose.ui.window.DialogWindowProvider
import androidx.core.content.FileProvider
import androidx.core.view.WindowCompat
import androidx.core.view.WindowInsetsCompat
import androidx.core.view.WindowInsetsControllerCompat
import com.usesenko.app.R
import com.usesenko.app.ui.components.detectSettleDrags
import com.usesenko.app.ui.theme.LocalReduceMotion
import com.usesenko.app.ui.theme.SenkoSettle
import com.usesenko.app.ui.theme.senkoSettleTo
import kotlinx.coroutines.CoroutineStart
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import java.io.File
import java.util.UUID
import kotlin.math.roundToInt

@Composable
fun SenkoFullscreenVideoPlayer(file: File, onDismiss: () -> Unit) {
    key(file.absolutePath) {
        val playback = rememberMediaPlayback(file.absolutePath, video = true)
        Dialog(onDismissRequest = { playback.pause(); onDismiss() },
            properties = DialogProperties(usePlatformDefaultWidth = false, decorFitsSystemWindows = false)) {
            FullscreenMedia(file, playback, onDismiss)
        }
    }
}

@Composable
private fun FullscreenMedia(file: File, playback: NativeMediaPlayback, dismiss: () -> Unit) {
    val context = LocalContext.current
    val latestDismiss by rememberUpdatedState(dismiss)
    var controls by remember { mutableStateOf(true) }
    var scrubbing by remember { mutableStateOf(false) }
    val offset = remember { Animatable(0f) }
    val reduceMotion by rememberUpdatedState(LocalReduceMotion.current)
    var sharingError by remember { mutableStateOf<String?>(null) }
    var sharing by remember { mutableStateOf(false) }
    val scope = rememberCoroutineScope()
    val threshold = with(LocalDensity.current) { 60.dp.toPx() }
    val close = { playback.pause(); latestDismiss() }
    ImmersiveMediaWindow()
    LaunchedEffect(playback.phase) { if (!playback.playing) controls = true }
    LaunchedEffect(controls, playback.playing, scrubbing) {
        if (controls && playback.playing && !scrubbing) { delay(3000); controls = false }
    }
    // style: exception (Camera and media overlays: the full-screen player is white on black)
    Surface(color = Color.Black, contentColor = Color.White, modifier = Modifier.fillMaxSize().testTag("media.fullscreen")) {
        Box(Modifier.fillMaxSize().pointerInput(playback, threshold) {
            // The finger's own travel: the video follows it down and resists on the way up.
            var finger = 0f
            fun comeBack(velocity: Float = 0f) {
                scope.launch {
                    // A speed that leads away from its place would first carry the video further off.
                    offset.senkoSettleTo(0f, if (offset.value * velocity > 0f) 0f else velocity, reduceMotion)
                }
            }
            detectSettleDrags(
                Orientation.Vertical,
                // Caught on its way back, the video goes on from where it is drawn; the first move stops the settle.
                onStart = { finger = SenkoSettle.unresisted(offset.value, 0f, Float.POSITIVE_INFINITY) },
                onCancel = { comeBack() },
                onRelease = { velocity -> if (finger > threshold) close() else comeBack(velocity) },
            ) { delta ->
                finger += delta
                scope.launch(start = CoroutineStart.UNDISPATCHED) {
                    offset.snapTo(SenkoSettle.resisted(finger, 0f, Float.POSITIVE_INFINITY))
                }
            }
        }) {
            Box(Modifier.fillMaxSize().offset { IntOffset(0, offset.value.roundToInt()) }
                .clickable { controls = !controls }.testTag("media.toggle-controls"), contentAlignment = Alignment.Center) {
                MediaSurface(playback)
            }
            if (controls || playback.error != null) {
                Row(Modifier.align(Alignment.TopCenter).fillMaxWidth().windowInsetsPadding(WindowInsets.safeDrawing)
                    // style: exception (Camera and media overlays: the player's top bar over the video)
                    .background(Color.Black.copy(alpha = 0.6f)), verticalAlignment = Alignment.CenterVertically) {
                    // style: exception (Camera and media overlays: the player's close, white over the video)
                    IconButton(onClick = close, modifier = Modifier.testTag("media.close")) { Icon(Icons.Default.Close, stringResource(R.string.common_close)) }
                    Text(file.name, modifier = Modifier.weight(1f), maxLines = 1)
                    // style: exception (Camera and media overlays: the player's share, white over the video)
                    IconButton(enabled = !sharing, onClick = {
                        sharing = true
                        scope.launch {
                            try {
                                val intent = withContext(Dispatchers.IO) { mediaShareIntent(context, file) }
                                context.startActivity(Intent.createChooser(intent, file.name))
                            } catch (cancelled: kotlinx.coroutines.CancellationException) { throw cancelled }
                            catch (failure: Exception) { sharingError = failure.message }
                            finally { sharing = false }
                        }
                    }, modifier = Modifier.testTag("media.share")) { Icon(Icons.Default.Share, stringResource(R.string.common_share)) }
                }
                // style: exception (Camera and media overlays: the player's controls over the video)
                Column(Modifier.align(Alignment.BottomCenter).fillMaxWidth().navigationBarsPadding().background(Color.Black.copy(alpha = 0.7f))) {
                    PlaybackStatus(playback)
                    sharingError?.let { Text(it, modifier = Modifier.padding(12.dp).testTag("media.share-error")) }
                    MediaTransport(playback, seekable = true, onScrub = { scrubbing = it })
                }
            }
        }
    }
}

@Composable
private fun ImmersiveMediaWindow() {
    val view = LocalView.current
    DisposableEffect(view) {
        val window = generateSequence(view.parent) { (it as? View)?.parent }
            .filterIsInstance<DialogWindowProvider>().firstOrNull()?.window
        val controller = window?.let { WindowCompat.getInsetsController(it, it.decorView) }
        val lightStatus = controller?.isAppearanceLightStatusBars
        val lightNavigation = controller?.isAppearanceLightNavigationBars
        val behavior = controller?.systemBarsBehavior
        window?.setLayout(android.view.WindowManager.LayoutParams.MATCH_PARENT, android.view.WindowManager.LayoutParams.MATCH_PARENT)
        if (android.os.Build.VERSION.SDK_INT >= 28 && window != null) {
            window.attributes = window.attributes.apply {
                layoutInDisplayCutoutMode = android.view.WindowManager.LayoutParams.LAYOUT_IN_DISPLAY_CUTOUT_MODE_SHORT_EDGES
            }
        }
        controller?.apply {
            isAppearanceLightStatusBars = false; isAppearanceLightNavigationBars = false
            systemBarsBehavior = WindowInsetsControllerCompat.BEHAVIOR_SHOW_TRANSIENT_BARS_BY_SWIPE
            hide(WindowInsetsCompat.Type.systemBars())
        }
        onDispose {
            controller?.apply {
                show(WindowInsetsCompat.Type.systemBars())
                lightStatus?.let { isAppearanceLightStatusBars = it }
                lightNavigation?.let { isAppearanceLightNavigationBars = it }
                behavior?.let { systemBarsBehavior = it }
            }
        }
    }
}

internal fun mediaShareIntent(context: Context, file: File): Intent {
    if (!file.isFile) throw java.io.FileNotFoundException(file.path)
    val authority = context.packageName + ".fileprovider"
    val uri = try { FileProvider.getUriForFile(context, authority, file) }
    catch (_: IllegalArgumentException) {
        val folder = File(context.cacheDir, "shared/media-${UUID.randomUUID()}").apply { mkdirs() }
        val copy = File(folder, file.name)
        try { file.copyTo(copy); FileProvider.getUriForFile(context, authority, copy) }
        catch (failure: Exception) { folder.deleteRecursively(); throw failure }
    }
    return Intent(Intent.ACTION_SEND).apply {
        type = "video/*"
        putExtra(Intent.EXTRA_STREAM, uri)
        clipData = ClipData.newRawUri(file.name, uri)
        addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
    }
}
