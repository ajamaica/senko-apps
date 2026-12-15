package com.usesenko.app.ui.components

import com.usesenko.app.ui.report.ContentReportSheet
import com.usesenko.app.ui.report.ContentReportDraft
import androidx.compose.ui.platform.testTag
import androidx.compose.material.icons.outlined.MoreHoriz
import androidx.compose.material.icons.outlined.Flag
import android.content.Context
import androidx.compose.animation.AnimatedVisibility
import androidx.compose.foundation.background
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.foundation.gestures.rememberTransformableState
import androidx.compose.foundation.gestures.transformable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.foundation.pager.HorizontalPager
import androidx.compose.foundation.pager.rememberPagerState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.Close
import androidx.compose.material.icons.outlined.ContentCopy
import androidx.compose.material.icons.outlined.Download
import androidx.compose.material.icons.outlined.Share
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.MutableState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clipToBounds
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.layout.onSizeChanged
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalView
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.stateDescription
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.IntSize
import androidx.compose.ui.unit.dp
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import androidx.compose.ui.window.DialogWindowProvider
import androidx.core.view.WindowCompat
import androidx.core.view.WindowInsetsCompat
import androidx.core.view.WindowInsetsControllerCompat
import coil.compose.AsyncImage
import com.usesenko.app.R
import kotlinx.coroutines.launch
import kotlin.math.min
import kotlin.math.roundToInt
import com.usesenko.app.ui.theme.SenkoMotion
import com.usesenko.app.ui.theme.SenkoControl
import com.usesenko.app.ui.theme.SenkoRadius
import com.usesenko.app.ui.theme.SenkoSpace
import androidx.compose.material.icons.outlined.CheckCircle
import androidx.compose.material.icons.outlined.ErrorOutline

data class ImageGalleryItem(val model: Any, val caption: String? = null)

@Composable
fun ImageGalleryViewer(
    items: List<ImageGalleryItem>,
    startIndex: Int = 0,
    onDismiss: () -> Unit,
    /** Non-null in chats: the "⋯" menu offers Report image (Play AI-Generated Content policy). */
    reportModel: String? = null,
) {
    val context = LocalContext.current
    val pager = rememberPagerState(initialPage = startIndex.coerceIn(0, (items.size - 1).coerceAtLeast(0))) { items.size }
    var chrome by remember { mutableStateOf(true) }
    var pageScale by remember { mutableFloatStateOf(1f) }
    val saving = remember { mutableStateOf(false) }
    val sharing = remember { mutableStateOf(false) }
    val scope = rememberCoroutineScope()
    var reporting by remember { mutableStateOf<ImageGalleryItem?>(null) }
    val notes = rememberSenkoPassingNoteState()
    LaunchedEffect(pager.currentPage) { pageScale = 1f }
    Dialog(onDismissRequest = onDismiss,
        properties = DialogProperties(usePlatformDefaultWidth = false, decorFitsSystemWindows = false)) {
        val view = LocalView.current
        DisposableEffect(view) {
            // Only this dialog's window owns the immersive flags; the activity is untouched.
            val window = generateSequence(view.parent) { it.parent }.filterIsInstance<DialogWindowProvider>().firstOrNull()?.window
            if (window != null) {
                WindowCompat.setDecorFitsSystemWindows(window, false)
                WindowInsetsControllerCompat(window, window.decorView).apply {
                    systemBarsBehavior = WindowInsetsControllerCompat.BEHAVIOR_SHOW_TRANSIENT_BARS_BY_SWIPE
                    hide(WindowInsetsCompat.Type.systemBars())
                }
            }
            onDispose { }
        }
        // style: exception (Camera and media overlays: the gallery's black backdrop)
        Box(Modifier.fillMaxSize().background(Color.Black).clipToBounds()) {
            if (items.isNotEmpty()) HorizontalPager(state = pager, userScrollEnabled = pageScale <= 1.001f,
                modifier = Modifier.fillMaxSize()) { index ->
                GalleryZoomPage(item = items[index], active = index == pager.currentPage,
                    chrome = { chrome = !chrome }, scaleChanged = { if (index == pager.currentPage) pageScale = it })
            }
            AnimatedVisibility(chrome, enter = SenkoMotion.fadeIn(), exit = SenkoMotion.fadeOut(), modifier = Modifier.align(Alignment.TopCenter)) {
                GalleryControls(context, items.getOrNull(pager.currentPage), onDismiss, scope, saving, sharing, notes,
                    onReport = if (reportModel != null) ({ reporting = it }) else null)
            }
            AnimatedVisibility(chrome, enter = SenkoMotion.fadeIn(), exit = SenkoMotion.fadeOut(), modifier = Modifier.align(Alignment.BottomCenter)) {
                items.getOrNull(pager.currentPage)?.caption?.let { caption ->
                    // style: exception (Camera and media overlays: the caption drawn white over the gallery)
                    Text(caption, color = Color.White, maxLines = 1, overflow = TextOverflow.Ellipsis,
                        modifier = Modifier.navigationBarsPadding().padding(24.dp)
                            // style: exception (Camera and media overlays: the caption's black backing over the image)
                            .background(Color.Black.copy(alpha = 0.65f), RoundedCornerShape(SenkoRadius.xl)).padding(horizontal = 16.dp, vertical = 8.dp))
                }
            }
            // Results of the image actions, above the caption.
            SenkoPassingNoteHost(notes, Modifier.align(Alignment.BottomCenter).navigationBarsPadding()
                .padding(bottom = SenkoControl.hitArea + SenkoSpace.s32))
        }
        // Inside the dialog, so the sheet draws over the viewer.
        reporting?.let { item ->
            ContentReportSheet(
                ContentReportDraft(ContentReportDraft.Kind.IMAGE, content = item.caption.orEmpty(), image = item.model, model = reportModel.orEmpty()),
                onDismiss = { reporting = null },
            )
        }
    }
}

@Composable
private fun GalleryControls(context: Context, item: ImageGalleryItem?, close: () -> Unit,
                            scope: kotlinx.coroutines.CoroutineScope, saving: MutableState<Boolean>, sharing: MutableState<Boolean>,
                            notes: SenkoPassingNoteState, onReport: ((ImageGalleryItem) -> Unit)? = null) {
    val result: (String, Boolean) -> Unit = { text, done -> notes.show(text, if (done) Icons.Outlined.CheckCircle else Icons.Outlined.ErrorOutline) }
    Row(modifier = Modifier.fillMaxWidth().statusBarsPadding().padding(horizontal = 8.dp, vertical = 12.dp),
        horizontalArrangement = Arrangement.SpaceEvenly, verticalAlignment = Alignment.CenterVertically) {
        SenkoCircleButton(Icons.Outlined.Close, stringResource(R.string.common_close), close,
            // style: exception (Camera and media overlays: the close circle's fill, glyph and outline over the gallery)
            colors = SenkoCircleColors(Color.Black.copy(alpha = 0.4f), Color.White, Color.White.copy(alpha = 0.2f)))
        if (item != null) {
            ImageActionButton(Icons.Outlined.ContentCopy, stringResource(R.string.image_action_copy)) {
                copyBitmapToClipboard(context, scope, item.model, result)
            }
            ImageActionButton(Icons.Outlined.Download, stringResource(R.string.image_action_save)) {
                if (!saving.value) {
                    saving.value = true
                    scope.launch {
                        try {
                            val image = loadBitmap(context, item.model)
                            val saved = image != null && saveToGallery(context, image)
                            result(context.getString(if (saved) R.string.image_saved_to_album_toast else R.string.image_save_failed_toast), saved)
                        } finally { saving.value = false }
                    }
                }
            }
            ImageActionButton(Icons.Outlined.Share, stringResource(R.string.image_action_share)) {
                if (!sharing.value) {
                    sharing.value = true
                    scope.launch {
                        try { shareImage(context, item.model) { result(it, false) } }
                        finally { sharing.value = false }
                    }
                }
            }
            // A quiet "⋯" beside the image actions; Report image is its only row.
            if (onReport != null) {
                var open by remember { mutableStateOf(false) }
                Box {
                    // style: exception (Camera and media overlays: the gallery's more control over the image)
                    IconButton(onClick = { open = true }, modifier = Modifier.testTag("gallery.more")) {
                        // style: exception (Camera and media overlays: the more glyph drawn white over the gallery)
                        Icon(Icons.Outlined.MoreHoriz, contentDescription = stringResource(R.string.report_more_actions), tint = Color.White.copy(alpha = 0.7f))
                    }
                    SenkoMenu(expanded = open, onDismissRequest = { open = false }) {
                        SenkoMenuItem(
                            stringResource(R.string.report_image_menu),
                            onClick = { open = false; onReport(item) },
                            modifier = Modifier.testTag("gallery.report"),
                            icon = Icons.Outlined.Flag,
                        )
                    }
                }
            }
        }
    }
}

@Composable
private fun GalleryZoomPage(item: ImageGalleryItem, active: Boolean, chrome: () -> Unit, scaleChanged: (Float) -> Unit) {
    var scale by remember(item.model) { mutableFloatStateOf(1f) }
    var offset by remember(item.model) { mutableStateOf(Offset.Zero) }
    var viewport by remember { mutableStateOf(IntSize.Zero) }
    var imageSize by remember(item.model) { mutableStateOf(IntSize.Zero) }
    fun bounded(position: Offset, zoom: Float): Offset {
        if (imageSize.width <= 0 || imageSize.height <= 0) return Offset.Zero
        val fit = min(viewport.width.toFloat() / imageSize.width, viewport.height.toFloat() / imageSize.height)
        val x = ((imageSize.width * fit * zoom - viewport.width) / 2).coerceAtLeast(0f)
        val y = ((imageSize.height * fit * zoom - viewport.height) / 2).coerceAtLeast(0f)
        return Offset(position.x.coerceIn(-x, x), position.y.coerceIn(-y, y))
    }
    val transform = rememberTransformableState { zoom, pan, _ ->
        scale = (scale * zoom).coerceIn(1f, 5f)
        offset = bounded(offset + pan, scale)
        scaleChanged(scale)
    }
    LaunchedEffect(active, item.model) {
        if (!active) { scale = 1f; offset = Offset.Zero }
        else scaleChanged(scale)
    }
    AsyncImage(model = item.model, contentDescription = item.caption, contentScale = ContentScale.Fit,
        onSuccess = { imageSize = IntSize(it.result.drawable.intrinsicWidth, it.result.drawable.intrinsicHeight) },
        modifier = Modifier.fillMaxSize().semantics { stateDescription = "${(scale * 100).roundToInt()}%" }
            .onSizeChanged { viewport = it; offset = bounded(offset, scale) }
            .pointerInput(item.model) {
                detectTapGestures(onTap = { chrome() }, onDoubleTap = {
                    scale = if (scale > 1f) 1f else 2.5f
                    offset = Offset.Zero
                    scaleChanged(scale)
                })
            }
            .transformable(state = transform, canPan = { scale > 1.001f })
            .graphicsLayer { scaleX = scale; scaleY = scale; translationX = offset.x; translationY = offset.y })
}
