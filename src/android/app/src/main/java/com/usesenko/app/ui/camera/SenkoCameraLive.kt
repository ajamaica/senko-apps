package com.usesenko.app.ui.camera

import android.content.ActivityNotFoundException
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import androidx.annotation.OptIn
import androidx.camera.core.ExperimentalGetImage
import androidx.camera.core.ImageAnalysis
import androidx.camera.core.ImageProxy
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.gestures.detectHorizontalDragGestures
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.interaction.collectIsPressedAsState
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicText
import androidx.compose.foundation.text.TextAutoSize
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Add
import androidx.compose.material.icons.outlined.*
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.shadow
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.Shape
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.layout.onPlaced
import androidx.compose.ui.layout.positionInParent
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.IntOffset
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.google.android.gms.tasks.Tasks
import com.google.mlkit.vision.barcode.BarcodeScannerOptions
import com.google.mlkit.vision.barcode.BarcodeScanning
import com.google.mlkit.vision.barcode.common.Barcode
import com.google.mlkit.vision.common.InputImage
import com.google.mlkit.vision.label.ImageLabeling
import com.google.mlkit.vision.label.defaults.ImageLabelerOptions
import com.google.mlkit.vision.text.Text as RecognizedText
import com.usesenko.app.R
import com.usesenko.app.ui.components.SenkoCircleButton
import com.usesenko.app.ui.components.SenkoCircleColors
import com.usesenko.app.ui.components.SenkoControlMetrics
import com.usesenko.app.ui.theme.SenkoIconSize
import java.util.Locale
import java.util.concurrent.Executor
import kotlin.math.abs
import kotlin.math.roundToInt
import androidx.compose.ui.platform.LocalLayoutDirection
import com.usesenko.app.ui.direction.physicalPosition
import com.usesenko.app.ui.direction.readingDelta
import androidx.compose.ui.AbsoluteAlignment
import androidx.compose.ui.platform.testTag
import com.usesenko.app.ui.theme.SenkoMotion
import com.usesenko.app.ui.theme.senkoSpec
import com.usesenko.app.ui.theme.rememberSenkoHaptics

/** Translucent round control over the camera. Android has no Liquid Glass, so this is a dimmed, outlined surface. */
internal fun Modifier.cameraGlass(shape: Shape = CircleShape) =
    // style: exception (Camera and media overlays: the camera glass: dimmed black with a fine white edge over the viewfinder)
    clip(shape).background(Color.Black.copy(alpha = 0.4f)).border(0.5.dp, Color.White.copy(alpha = 0.2f), shape)

@Composable
// style: exception (Camera and media overlays: the round glass control over the viewfinder and the photo)
internal fun GlassIconButton(icon: ImageVector, description: String, onClick: () -> Unit, modifier: Modifier = Modifier, enabled: Boolean = true, size: Int? = null, shape: Shape = CircleShape, tint: Color = Color.White) {
    if (size == null) {
        SenkoCircleButton(icon, description, onClick, modifier, enabled,
            // style: exception (Camera and media overlays: glass circle colours and edge over the viewfinder)
            colors = SenkoCircleColors(Color.Black.copy(alpha = 0.4f), tint, Color.White.copy(alpha = 0.2f)))
        return
    }
    Box(modifier.size(size.dp).cameraGlass(shape).clickable(enabled = enabled, role = Role.Button, onClick = onClick).semantics { contentDescription = description }, contentAlignment = Alignment.Center) {
        Icon(icon, null, tint = if (enabled) tint else tint.copy(alpha = 0.4f))
    }
}

@Composable
internal fun GlassPill(text: String, onClick: () -> Unit, modifier: Modifier = Modifier, enabled: Boolean = true, icon: ImageVector? = null, filled: Boolean = false, trailing: ImageVector? = null, senkoMark: Boolean = false) {
    val scheme = MaterialTheme.colorScheme
    // style: exception (Camera and media overlays: white text and icons on camera glass)
    val content = (if (filled) scheme.onPrimary else Color.White).copy(alpha = if (enabled) 1f else 0.45f)
    val surface = if (filled) Modifier.clip(CircleShape).background(scheme.primary) else Modifier.cameraGlass()
    // Visible geometry is separate from the 48dp touch target, as on the circular controls.
    Box(modifier.heightIn(min = SenkoControlMetrics.HitArea).clip(CircleShape).clickable(enabled = enabled, role = Role.Button, onClick = onClick), contentAlignment = Alignment.Center) {
        Row(surface.heightIn(min = SenkoControlMetrics.Diameter).padding(horizontal = 14.dp), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
            if (senkoMark) Icon(painterResource(R.drawable.senko_mark), null, Modifier.size(SenkoControlMetrics.Glyph), tint = scheme.primary.copy(alpha = if (enabled) 1f else 0.45f))
            icon?.let { Icon(it, null, Modifier.size(SenkoControlMetrics.Glyph), tint = content) }
            Text(text, color = content, style = MaterialTheme.typography.labelLarge, fontWeight = FontWeight.Medium, maxLines = 1, overflow = TextOverflow.Ellipsis)
            trailing?.let { Icon(it, null, Modifier.size(SenkoIconSize.inline), tint = content) }
        }
    }
}

@Composable
internal fun GlassCaption(text: String, modifier: Modifier = Modifier) {
    Text(text, modifier.padding(horizontal = 24.dp).cameraGlass(RoundedCornerShape(50)).padding(horizontal = 14.dp, vertical = 8.dp),
        // style: exception (Camera and media overlays: caption on camera glass)
        color = Color.White, style = MaterialTheme.typography.bodySmall, fontWeight = FontWeight.Medium, textAlign = TextAlign.Center)
}

internal fun CameraMode.title() = when (this) { CameraMode.ASK -> R.string.camera_ask; CameraMode.READ -> R.string.camera_read; CameraMode.TRANSLATE -> R.string.camera_translate; CameraMode.MEASURE -> R.string.camera_measure }
internal fun CameraMode.liveHint() = when (this) { CameraMode.ASK -> R.string.camera_live_ask_hint; CameraMode.READ -> R.string.camera_live_read_hint; CameraMode.TRANSLATE -> R.string.camera_live_translate_hint; CameraMode.MEASURE -> R.string.camera_live_measure_hint }

/** A sideways drag this long over the switcher moves to the next mode. */
private val MODE_SWIPE_DISTANCE = 30.dp

/**
 * Mode switcher with a sliding selected indicator. Live uses ember text on a dark
 * capsule like the system camera; review fills the capsule with ember instead.
 */
@Composable
internal fun CameraModeSwitcher(mode: CameraMode, onSelect: (CameraMode) -> Unit, modifier: Modifier = Modifier, review: Boolean = false) {
    val haptics = rememberSenkoHaptics()
    val density = LocalDensity.current
    val scheme = MaterialTheme.colorScheme
    val bounds = remember { mutableStateMapOf<CameraMode, Pair<Float, Float>>() }
    val selected = bounds[mode]
    val motion = senkoSpec<Float>(SenkoMotion.EMPHASIZED)
    val x by animateFloatAsState(selected?.first ?: 0f, motion, label = "modeX")
    val width by animateFloatAsState(selected?.second ?: 0f, motion, label = "modeWidth")
    val swipe = with(density) { MODE_SWIPE_DISTANCE.toPx() }
    fun choose(next: CameraMode) {
        if (next == mode) return
        haptics.selection()
        onSelect(next)
    }
    val container = if (review) modifier.cameraGlass(RoundedCornerShape(50)).padding(4.dp) else modifier
    val direction = LocalLayoutDirection.current
    Box(container.testTag("camera.mode.switcher").pointerInput(mode, direction) {
        var total = 0f
        detectHorizontalDragGestures(onDragStart = { total = 0f }, onDragEnd = {
            val index = CameraMode.entries.indexOf(mode)
            if (abs(total) > swipe) choose(CameraMode.entries[(if (total < 0) index + 1 else index - 1).coerceIn(0, CameraMode.entries.lastIndex)])
        // Drag amounts are physical and the modes run in reading order: swiping toward the start picks the next one.
        }) { change, amount -> change.consume(); total += readingDelta(amount, direction) }
    }) {
        // The indicator follows the chosen mode's physical position (positionInParent in the Row, which shares this Box's
        // origin), so it is placed physically: absolute alignment and offset, which keep the Box's wrap-content size.
        if (selected != null) Box(Modifier.align(AbsoluteAlignment.CenterLeft).absoluteOffset { IntOffset(x.roundToInt(), 0) }.testTag("camera.mode.indicator").width(with(density) { width.toDp() }).height(36.dp)
            // style: exception (Camera and media overlays: the mode switcher's indicator over the viewfinder)
            .clip(CircleShape).background(if (review) scheme.primary else Color.Black.copy(alpha = 0.4f)))
        Row(horizontalArrangement = Arrangement.spacedBy(if (review) 2.dp else 4.dp), verticalAlignment = Alignment.CenterVertically) {
            CameraMode.entries.forEach { item ->
                val chosen = item == mode
                val title = stringResource(item.title())
                Box(Modifier.heightIn(min = if (review) 36.dp else 44.dp)
                    .onPlaced { bounds[item] = it.positionInParent().x to it.size.width.toFloat() }
                    .clip(CircleShape).selectable(chosen, role = Role.Tab) { choose(item) }
                    .padding(horizontal = if (review) 14.dp else 12.dp), contentAlignment = Alignment.Center) {
                    Text(if (review) title else title.uppercase(Locale.getDefault()), maxLines = 1,
                        // style: exception (Camera and media overlays: mode titles on the viewfinder, ember when chosen)
                        color = when { review && chosen -> scheme.onPrimary; chosen -> scheme.primary; else -> Color.White },
                        style = if (review) MaterialTheme.typography.labelLarge else MaterialTheme.typography.labelMedium,
                        // style: exception (Camera and media overlays: the system-camera mode titles: uppercase with letter spacing)
                        fontWeight = FontWeight.Medium, letterSpacing = if (review) 0.sp else 1.sp)
                }
            }
        }
    }
}

@Composable
internal fun CameraShutter(enabled: Boolean, busy: Boolean, plus: Boolean, description: String, onClick: () -> Unit) {
    val interaction = remember { MutableInteractionSource() }
    val pressed by interaction.collectIsPressedAsState()
    val scale by animateFloatAsState(if (pressed) 0.9f else 1f, senkoSpec(SenkoMotion.QUICK), label = "shutter")
    Box(Modifier.size(78.dp).graphicsLayer { scaleX = scale; scaleY = scale; alpha = if (enabled) 1f else 0.45f }
        .clip(CircleShape).clickable(interaction, indication = null, enabled = enabled, role = Role.Button, onClick = onClick)
        .semantics { contentDescription = description }, contentAlignment = Alignment.Center) {
        // style: exception (Camera and media overlays: the shutter ring)
        Box(Modifier.matchParentSize().border(4.dp, Color.White, CircleShape))
        // style: exception (Camera and media overlays: the shutter)
        Box(Modifier.size(64.dp).background(Color.White, CircleShape))
        // style: exception (Camera and media overlays: the add-point glyph on the white shutter)
        if (plus) Icon(Icons.Filled.Add, null, Modifier.size(34.dp), tint = Color.Black)
        // style: exception (Camera and media overlays: the shutter's busy ring, black on the white shutter)
        if (busy) CircularProgressIndicator(Modifier.size(28.dp), color = Color.Black, strokeWidth = 3.dp)
    }
}

@Composable
internal fun ZoomChips(presets: List<Float>, zoom: Float, onZoom: (Float) -> Unit) {
    val active = presets.lastOrNull { it <= zoom + 0.05f } ?: presets.first()
    // style: exception (Camera and media overlays: the zoom chips' dark backing over the viewfinder)
    Row(Modifier.clip(CircleShape).background(Color.Black.copy(alpha = 0.25f)).padding(4.dp), horizontalArrangement = Arrangement.spacedBy(6.dp), verticalAlignment = Alignment.CenterVertically) {
        presets.forEach { preset ->
            val selected = preset == active
            val description = stringResource(R.string.camera_zoom_level, cameraZoomLabel(preset))
            // style: exception (Camera and media overlays: a zoom chip's dark backing over the viewfinder)
            Box(Modifier.size(if (selected) 44.dp else 36.dp).clip(CircleShape).background(Color.Black.copy(alpha = 0.5f))
                .selectable(selected, role = Role.Button) { onZoom(preset) }.semantics { contentDescription = description }, contentAlignment = Alignment.Center) {
                // style: exception (Camera and media overlays: zoom labels over the viewfinder)
                Text(if (selected) "${cameraZoomLabel(zoom)}×" else cameraZoomLabel(preset), color = if (selected) MaterialTheme.colorScheme.primary else Color.White,
                    style = MaterialTheme.typography.labelSmall, fontWeight = FontWeight.Bold)
            }
        }
    }
}

/** Brief focus ring where the user tapped, like the system camera. */
@Composable
internal fun FocusRing(point: Offset, key: Int) {
    val scale = remember(key) { androidx.compose.animation.core.Animatable(1.4f) }
    val alpha = remember(key) { androidx.compose.animation.core.Animatable(1f) }
    val settle = senkoSpec<Float>(SenkoMotion.STANDARD)
    val fade = senkoSpec<Float>(SenkoMotion.EMPHASIZED)
    LaunchedEffect(key) {
        scale.animateTo(1f, settle)
        kotlinx.coroutines.delay(700)
        alpha.animateTo(0f, fade)
    }
    val density = LocalDensity.current
    val size = 72.dp
    val half = with(density) { size.toPx() / 2 }
    // The tap point is physical (camera preview coordinates).
    Box(Modifier.physicalPosition { IntOffset((point.x - half).roundToInt(), (point.y - half).roundToInt()) }.size(size)
        .graphicsLayer { scaleX = scale.value; scaleY = scale.value; this.alpha = alpha.value }
        // style: exception (Camera and media overlays: the focus ring where the user tapped)
        .border(1.5.dp, MaterialTheme.colorScheme.primary, RoundedCornerShape(8.dp)))
}

/** Draws highlights (Read) or in-place translations (Translate) over recognized lines. */
@Composable
internal fun LiveTextOverlay(lines: List<CameraTextLine>, selected: CameraTextLine?, translator: CameraLiveTranslator?, modifier: Modifier = Modifier) {
    val ember = MaterialTheme.colorScheme.primary
    Box(modifier) {
        Canvas(Modifier.fillMaxSize()) {
            for (line in lines) {
                if (translator?.translation(line.text) != null) continue
                val chosen = selected?.text == line.text
                val path = Path().apply {
                    val corners = line.quad.corners
                    moveTo(corners[0].x, corners[0].y)
                    corners.drop(1).forEach { lineTo(it.x, it.y) }
                    close()
                }
                // style: exception (Camera and media overlays: recognised-text highlights drawn over the viewfinder)
                drawPath(path, if (chosen) ember.copy(alpha = 0.35f) else Color.White.copy(alpha = 0.14f))
                // style: exception (Camera and media overlays: recognised-text outlines drawn over the viewfinder)
                drawPath(path, if (chosen) ember else Color.White.copy(alpha = 0.85f), style = Stroke((if (chosen) 2.5f else 1.5f) * density))
            }
        }
        if (translator != null) lines.forEach { line -> translator.translation(line.text)?.let { TranslatedLabel(it, line.quad) } }
    }
}

@Composable
private fun TranslatedLabel(text: String, quad: CameraQuad) {
    val density = LocalDensity.current
    val heightDp = with(density) { quad.height.toDp() }
    val width = with(density) { quad.width.toDp() } + 8.dp
    val height = heightDp + 4.dp
    val boxWidth = maxOf(24.dp, width)
    val boxHeight = maxOf(14.dp, height)
    val center = quad.center
    // style: exception (Camera and media overlays: an in-place translation label drawn over the recognised line)
    val shape = RoundedCornerShape(4.dp)
    // Recognised-text quads are physical preview coordinates.
    Box(Modifier.physicalPosition { IntOffset((center.x - boxWidth.toPx() / 2).roundToInt(), (center.y - boxHeight.toPx() / 2).roundToInt()) }
        .size(boxWidth, boxHeight)
        .graphicsLayer { rotationZ = Math.toDegrees(quad.angle).toFloat() }
        // style: exception (Camera and media overlays: the translation label's white backing over the viewfinder)
        .shadow(2.dp, shape).background(Color.White.copy(alpha = 0.92f), shape).padding(horizontal = 3.dp),
        contentAlignment = Alignment.Center) {
        BasicText(text, maxLines = maxOf(1, (heightDp.value / 28).toInt() + 1),
            // style: exception (Camera and media overlays: the translation label's black text, as on the system camera)
            style = TextStyle(color = Color.Black, fontWeight = FontWeight.SemiBold, textAlign = TextAlign.Center),
            // style: exception (Camera and media overlays: the translation label's text shrinks to fit the recognised line)
            autoSize = TextAutoSize.StepBased(minFontSize = 6.sp, maxFontSize = maxOf(9f, heightDp.value * 0.72f).sp))
    }
}

/** Card for a tapped line: Copy plus actions for links, emails, phone numbers, and addresses. */
@Composable
internal fun SelectedTextCard(line: CameraTextLine, translated: String?, copied: String?, onCopy: (String) -> Unit, onDismiss: () -> Unit, onOpen: (Intent) -> Unit) {
    val shown = translated ?: line.text
    // style: exception (Camera and media overlays: the tapped line's card on camera glass)
    Column(Modifier.padding(horizontal = 16.dp).fillMaxWidth().cameraGlass(RoundedCornerShape(24.dp)).padding(16.dp), verticalArrangement = Arrangement.spacedBy(10.dp)) {
        Row(verticalAlignment = Alignment.Top) {
            Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(4.dp)) {
                // style: exception (Camera and media overlays: original text on camera glass)
                if (translated != null) Text(line.text, color = Color.White.copy(alpha = 0.7f), style = MaterialTheme.typography.bodySmall, maxLines = 2)
                // style: exception (Camera and media overlays: recognised text on camera glass)
                Text(shown, color = Color.White, style = MaterialTheme.typography.bodyLarge, fontWeight = FontWeight.Medium, maxLines = 5, overflow = TextOverflow.Ellipsis)
            }
            GlassIconButton(Icons.Outlined.Close, stringResource(R.string.camera_dismiss), onDismiss)
        }
        Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            GlassPill(stringResource(if (copied == shown) R.string.camera_copied else R.string.camera_copy), { onCopy(shown) },
                icon = if (copied == shown) Icons.Outlined.Check else Icons.Outlined.ContentCopy)
            cameraTextActions(line.text).forEach { action ->
                val (title, icon, intent) = when (action.kind) {
                    CameraTextActionKind.LINK -> Triple(R.string.camera_action_open, Icons.Outlined.OpenInBrowser, Intent(Intent.ACTION_VIEW, Uri.parse(action.value)))
                    CameraTextActionKind.EMAIL -> Triple(R.string.camera_action_email, Icons.Outlined.Email, Intent(Intent.ACTION_SENDTO, Uri.parse("mailto:${action.value}")))
                    CameraTextActionKind.PHONE -> Triple(R.string.camera_action_call, Icons.Outlined.Call, Intent(Intent.ACTION_DIAL, Uri.parse("tel:${action.value}")))
                    CameraTextActionKind.ADDRESS -> Triple(R.string.camera_action_map, Icons.Outlined.Map, Intent(Intent.ACTION_VIEW, Uri.parse("geo:0,0?q=${Uri.encode(action.value)}")))
                }
                GlassPill(stringResource(title), { onOpen(intent) }, icon = icon)
            }
        }
    }
}

internal fun Context.openSafely(intent: Intent): Boolean = try {
    startActivity(intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)); true
} catch (_: ActivityNotFoundException) { false }

/** Text lines from an ML Kit result, whose corners are already in preview coordinates. */
internal fun RecognizedText.cameraLines(): List<CameraTextLine> = textBlocks.flatMap { it.lines }.mapNotNull { line ->
    val c = line.cornerPoints?.takeIf { it.size == 4 } ?: return@mapNotNull null
    fun p(i: Int) = CameraPoint(c[i].x.toFloat(), c[i].y.toFloat())
    CameraTextLine(CameraQuad(p(0), p(1), p(2), p(3)), line.text)
}

/**
 * Ask mode's live hints: a confident subject label about once a second and QR
 * payloads a few times a second. Frames are skipped between runs to save power.
 */
internal class CameraInsightAnalyzer(private val executor: Executor, private val onInsight: (label: String?, link: String?) -> Unit) : ImageAnalysis.Analyzer {
    private val labeler = ImageLabeling.getClient(ImageLabelerOptions.DEFAULT_OPTIONS)
    private val scanner = BarcodeScanning.getClient(BarcodeScannerOptions.Builder().setBarcodeFormats(Barcode.FORMAT_QR_CODE).build())
    private val main = Handler(Looper.getMainLooper())
    private var lastLabel = 0L
    private var lastScan = 0L
    private var lastLinkSeen = 0L
    private var label: String? = null
    private var link: String? = null
    @Volatile private var closed = false

    @OptIn(ExperimentalGetImage::class)
    override fun analyze(proxy: ImageProxy) {
        val now = SystemClock.elapsedRealtime()
        val media = proxy.image
        val labelDue = now - lastLabel >= 1000
        val scanDue = now - lastScan >= 300
        if (media == null || closed || (!labelDue && !scanDue)) { proxy.close(); return }
        val input = InputImage.fromMediaImage(media, proxy.imageInfo.rotationDegrees)
        val labels = if (labelDue) { lastLabel = now; labeler.process(input) } else null
        val codes = if (scanDue) { lastScan = now; scanner.process(input) } else null
        Tasks.whenAllComplete(listOfNotNull(labels, codes)).addOnCompleteListener(executor) {
            proxy.close()
            var nextLabel = label
            var nextLink = link
            if (labels?.isSuccessful == true) nextLabel = CameraLiveText.subjectLabel(labels.result.map { it.text to it.confidence })
            codes?.takeIf { it.isSuccessful }?.result?.firstNotNullOfOrNull { it.rawValue }?.let { nextLink = it; lastLinkSeen = now }
            if (now - lastLinkSeen > 2000) nextLink = null
            if (nextLabel != label || nextLink != link) {
                label = nextLabel; link = nextLink
                if (!closed) main.post { onInsight(nextLabel, nextLink) }
            }
        }
    }

    fun close() { closed = true; labeler.close(); scanner.close() }
}
