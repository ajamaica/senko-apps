package com.usesenko.app.ui.camera

import android.Manifest
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.graphics.drawable.ColorDrawable
import android.net.Uri
import android.os.Build
import android.provider.Settings
import android.util.Size
import android.view.ViewGroup
import android.view.WindowManager
import androidx.activity.compose.BackHandler
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.PickVisualMediaRequest
import androidx.activity.result.contract.ActivityResultContracts
import androidx.camera.core.CameraSelector
import androidx.camera.core.FocusMeteringAction
import androidx.camera.core.ImageAnalysis
import androidx.camera.core.ImageCapture
import androidx.camera.core.ImageCaptureException
import androidx.camera.core.ZoomState
import androidx.camera.core.resolutionselector.ResolutionSelector
import androidx.camera.core.resolutionselector.ResolutionStrategy
import androidx.camera.mlkit.vision.MlKitAnalyzer
import androidx.camera.view.CameraController
import androidx.camera.view.LifecycleCameraController
import androidx.camera.view.PreviewView
import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.foundation.gestures.detectTransformGestures
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.outlined.Undo
import androidx.compose.material.icons.outlined.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.focus.onFocusChanged
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.PathEffect
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.*
import androidx.compose.ui.res.pluralStringResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.AnnotatedString
import androidx.compose.ui.text.drawText
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.viewinterop.AndroidView
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import androidx.compose.ui.window.DialogWindowProvider
import androidx.core.content.ContextCompat
import androidx.core.view.WindowCompat
import androidx.core.view.WindowInsetsCompat
import androidx.core.view.WindowInsetsControllerCompat
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.LifecycleEventObserver
import androidx.lifecycle.Observer
import androidx.lifecycle.compose.LocalLifecycleOwner
import com.google.mlkit.vision.common.InputImage
import com.google.mlkit.vision.text.TextRecognition
import com.google.mlkit.vision.text.latin.TextRecognizerOptions
import com.usesenko.app.R
import com.usesenko.app.ui.chat.InputAttachment
import com.usesenko.app.ui.components.SenkoMenu
import com.usesenko.app.ui.theme.NightScheme
import com.usesenko.app.ui.theme.SenkoMotion
import com.usesenko.app.ui.theme.senkoSpec
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import java.io.File
import java.util.Locale
import java.util.concurrent.Executors
import java.util.concurrent.TimeUnit
import com.usesenko.app.ui.direction.leftToRight
import com.usesenko.app.ui.theme.rememberSenkoHaptics
import androidx.compose.animation.core.snap
import com.usesenko.app.ui.components.SenkoMenuItem
import com.usesenko.app.ui.components.SenkoMenuCheck
import com.usesenko.app.ui.theme.SenkoIconSize

/**
 * Full-screen live camera. Each mode works in real time, then a photo is reviewed
 * locally and handed to the existing task composer through [onUse].
 */
@OptIn(ExperimentalMaterial3Api::class, ExperimentalLayoutApi::class)
@Composable
fun SenkoCameraScreen(canUseDraft: Boolean, onClose: () -> Unit, onUse: (String, InputAttachment) -> Unit) {
    val context = LocalContext.current
    val lifecycle = LocalLifecycleOwner.current
    val scope = rememberCoroutineScope()
    val focus = LocalFocusManager.current
    val clipboard = LocalClipboardManager.current
    val haptics = rememberSenkoHaptics()
    val density = LocalDensity.current.density
    val prefs = remember { context.getSharedPreferences("senko_camera", Context.MODE_PRIVATE) }
    var mode by rememberSaveable { mutableStateOf(CameraMode.ASK) }
    var photo by remember { mutableStateOf<CameraPhoto?>(null) }
    var question by rememberSaveable { mutableStateOf("") }
    var target by remember { mutableStateOf(prefs.getString("translationTarget", null) ?: CameraLiveTranslator.defaultTarget()) }
    var language by rememberSaveable { mutableStateOf(CameraLiveTranslator.displayName(target)) }
    var metric by remember { mutableStateOf(prefs.getBoolean("measureMetric", Locale.getDefault().country !in setOf("US", "LR", "MM"))) }
    var text by remember { mutableStateOf("") }
    var copied by remember { mutableStateOf<String?>(null) }
    var points by remember { mutableStateOf(emptyList<PhotoPoint>()) }
    var reference by rememberSaveable { mutableStateOf("") }
    var unit by rememberSaveable { mutableStateOf("cm") }
    var loading by remember { mutableStateOf(false) }
    var capturing by remember { mutableStateOf(false) }
    var active by remember { mutableStateOf(true) }
    var handedOff by remember { mutableStateOf(false) }
    val latestPhoto by rememberUpdatedState(photo)
    DisposableEffect(Unit) {
        onDispose {
            active = false
            if (!handedOff) latestPhoto?.file?.delete()
        }
    }
    var reading by remember { mutableStateOf(false) }
    var error by remember { mutableStateOf<Int?>(null) }
    var ocrMessage by remember { mutableStateOf<Int?>(null) }
    var permission by remember { mutableStateOf(ContextCompat.checkSelfPermission(context, Manifest.permission.CAMERA) == PackageManager.PERMISSION_GRANTED) }
    var requested by rememberSaveable { mutableStateOf(false) }
    var resumed by remember { mutableStateOf(lifecycle.lifecycle.currentState.isAtLeast(Lifecycle.State.RESUMED)) }
    var front by rememberSaveable { mutableStateOf(false) }
    var flash by rememberSaveable { mutableStateOf(false) }
    var ready by remember { mutableStateOf(false) }
    var retry by remember { mutableIntStateOf(0) }
    var zoom by remember { mutableFloatStateOf(1f) }
    var zoomRange by remember { mutableStateOf(1f..1f) }
    var focusPoint by remember { mutableStateOf<Offset?>(null) }
    var focusCount by remember { mutableIntStateOf(0) }
    var blink by remember { mutableStateOf(false) }
    // Live results carried into the review so the draft can include them.
    var insightLabel by remember { mutableStateOf<String?>(null) }
    var insightLink by remember { mutableStateOf<String?>(null) }
    var lines by remember { mutableStateOf(emptyList<CameraTextLine>()) }
    var selected by remember { mutableStateOf<CameraTextLine?>(null) }
    var liveTranslation by remember { mutableStateOf<String?>(null) }
    var arSummary by remember { mutableStateOf<String?>(null) }
    var typing by remember { mutableStateOf(false) }
    var previewView by remember { mutableStateOf<PreviewView?>(null) }
    val translator = remember { CameraLiveTranslator(context) }
    val languages = remember { CameraLiveTranslator.languages() }
    val arModel = remember { ArMeasureModel() }
    val arSupport = rememberArSupport()
    val analysisExecutor = remember { Executors.newSingleThreadExecutor() }
    DisposableEffect(Unit) { onDispose { translator.close(); analysisExecutor.shutdown() } }
    val controller = remember {
        LifecycleCameraController(context).apply {
            setEnabledUseCases(CameraController.IMAGE_CAPTURE or CameraController.IMAGE_ANALYSIS)
            // Text needs more pixels than the default 640x480 analysis stream.
            imageAnalysisResolutionSelector = ResolutionSelector.Builder()
                .setResolutionStrategy(ResolutionStrategy(Size(1280, 720), ResolutionStrategy.FALLBACK_RULE_CLOSEST_HIGHER_THEN_LOWER)).build()
            isPinchToZoomEnabled = false
            isTapToFocusEnabled = false
        }
    }
    val permissionLauncher = rememberLauncherForActivityResult(ActivityResultContracts.RequestPermission()) { permission = it; requested = true }
    LaunchedEffect(Unit) { if (!permission && !requested) permissionLauncher.launch(Manifest.permission.CAMERA) }
    DisposableEffect(lifecycle) {
        val observer = LifecycleEventObserver { _, event ->
            when (event) {
                Lifecycle.Event.ON_RESUME -> {
                    resumed = true
                    permission = ContextCompat.checkSelfPermission(context, Manifest.permission.CAMERA) == PackageManager.PERMISSION_GRANTED
                }
                Lifecycle.Event.ON_PAUSE -> resumed = false
                else -> Unit
            }
        }
        lifecycle.lifecycle.addObserver(observer)
        onDispose { lifecycle.lifecycle.removeObserver(observer) }
    }

    val current = photo
    val liveActive = current == null && permission && resumed
    val textMode = mode == CameraMode.READ || mode == CameraMode.TRANSLATE
    // AR owns the camera in Measure; while support is unknown neither engine starts.
    val arMode = mode == CameraMode.MEASURE && arSupport != ArSupport.UNSUPPORTED && !arModel.failed
    val arLive = liveActive && arMode && arSupport == ArSupport.SUPPORTED
    val cameraLive = liveActive && !arMode
    val useFront = front && mode == CameraMode.ASK

    DisposableEffect(cameraLive, useFront, retry, lifecycle) {
        var disposed = false
        ready = false
        if (cameraLive) {
            controller.initializationFuture.addListener({
                if (!disposed) {
                    try {
                        controller.initializationFuture.get()
                        controller.cameraSelector = if (useFront) CameraSelector.DEFAULT_FRONT_CAMERA else CameraSelector.DEFAULT_BACK_CAMERA
                        controller.bindToLifecycle(lifecycle)
                        ready = true
                        error = null
                    } catch (_: Exception) { error = R.string.camera_unavailable }
                }
            }, ContextCompat.getMainExecutor(context))
        }
        onDispose { disposed = true; controller.unbind() }
    }
    DisposableEffect(ready) {
        val state = controller.zoomState
        val observer = Observer<ZoomState> { zoom = it.zoomRatio; zoomRange = it.minZoomRatio..it.maxZoomRatio }
        state.observe(lifecycle, observer)
        onDispose { state.removeObserver(observer) }
    }
    // One analyzer at a time: subject and QR hints for Ask, text lines for Read and Translate.
    DisposableEffect(cameraLive, ready, mode) {
        lines = emptyList(); selected = null
        if (!cameraLive || !ready) return@DisposableEffect onDispose { }
        // The last subject stays available to the review's suggestions; a new live session starts fresh.
        insightLabel = null; insightLink = null
        val main = ContextCompat.getMainExecutor(context)
        val release: () -> Unit = when {
            mode == CameraMode.ASK -> {
                val analyzer = CameraInsightAnalyzer(analysisExecutor) { label, link -> insightLabel = label; insightLink = link }
                controller.setImageAnalysisAnalyzer(analysisExecutor, analyzer)
                analyzer::close
            }
            textMode -> {
                val recognizer = TextRecognition.getClient(TextRecognizerOptions.DEFAULT_OPTIONS)
                controller.setImageAnalysisAnalyzer(analysisExecutor, MlKitAnalyzer(listOf(recognizer), ImageAnalysis.COORDINATE_SYSTEM_VIEW_REFERENCED, main) { result ->
                    val recognized = result.getValue(recognizer) ?: return@MlKitAnalyzer
                    lines = recognized.cameraLines()
                    selected = selected?.let { chosen -> lines.firstOrNull { it.text == chosen.text } ?: chosen }
                })
                recognizer::close
            }
            else -> ({})
        }
        onDispose { controller.clearImageAnalysisAnalyzer(); release() }
    }
    LaunchedEffect(liveActive && mode == CameraMode.TRANSLATE, target) {
        if (!(liveActive && mode == CameraMode.TRANSLATE)) return@LaunchedEffect
        // Cached translations survive mode switches; a new target language starts over.
        if (translator.target != target) translator.reset(target)
        translator.run()
    }
    LaunchedEffect(lines, mode) { if (mode == CameraMode.TRANSLATE) translator.submit(lines) }
    LaunchedEffect(flash, useFront) { controller.imageCaptureFlashMode = if (flash && !useFront) ImageCapture.FLASH_MODE_ON else ImageCapture.FLASH_MODE_OFF }
    LaunchedEffect(copied) {
        // "Copied" confirms briefly, then the control returns to its resting state.
        if (copied != null) { delay(1600); copied = null }
    }

    fun accept(next: CameraPhoto) {
        photo?.file?.delete()
        photo = next; points = emptyList(); text = ""; copied = null; ocrMessage = null
        arSummary = null; liveTranslation = null; error = null; selected = null
    }
    fun load(uri: Uri, temporary: File? = null, then: () -> Unit = {}) {
        if (!active) { temporary?.delete(); return }
        loading = true; error = null
        scope.launch {
            try {
                accept(prepareCameraPhoto(context, uri))
                then()
            } catch (cancelled: CancellationException) { throw cancelled
            } catch (_: Exception) { error = R.string.camera_photo_error
            } finally { loading = false; temporary?.delete() }
        }
    }
    fun copy(value: String) { clipboard.setText(AnnotatedString(value)); copied = value; haptics.confirm() }
    fun transcript() = CameraLiveText.transcript(lines, if (mode == CameraMode.TRANSLATE) translator.translations else emptyMap())
    fun takePhoto() {
        haptics.press()
        if (!com.usesenko.app.ui.theme.reduceMotionEnabled(context)) { blink = true; scope.launch { delay(60); blink = false } }
        capturing = true; error = null
        val translated = if (mode == CameraMode.TRANSLATE) transcript().takeIf { it.isNotBlank() } else null
        val file = File.createTempFile("capture-", ".jpg", context.cacheDir)
        try {
            controller.takePicture(ImageCapture.OutputFileOptions.Builder(file).build(), ContextCompat.getMainExecutor(context), object : ImageCapture.OnImageSavedCallback {
                override fun onImageSaved(output: ImageCapture.OutputFileResults) { capturing = false; load(Uri.fromFile(file), file) { liveTranslation = translated } }
                override fun onError(exception: ImageCaptureException) { capturing = false; file.delete(); error = R.string.camera_capture_error }
            })
        } catch (_: Exception) { capturing = false; file.delete(); error = R.string.camera_capture_error }
    }
    fun captureMeasurement() {
        val summary = arModel.ruler.summary(metric) ?: return
        capturing = true; error = null
        scope.launch {
            try {
                val frame = arModel.snapshot(metric, density) ?: throw IllegalStateException("No AR frame")
                accept(persistCameraPhoto(context, frame))
                arSummary = summary
            } catch (cancelled: CancellationException) { throw cancelled
            } catch (_: Exception) { error = R.string.camera_ar_capture_error
            } finally { capturing = false }
        }
    }
    fun retake() {
        photo?.file?.delete()
        photo = null; points = emptyList(); error = null; text = ""; ocrMessage = null
        arSummary = null; liveTranslation = null; selected = null; typing = false
        focus.clearFocus()
    }
    val picker = rememberLauncherForActivityResult(ActivityResultContracts.PickVisualMedia()) { uri -> if (uri != null) load(uri) }
    fun pick() = picker.launch(PickVisualMediaRequest(ActivityResultContracts.PickVisualMedia.ImageOnly))
    LaunchedEffect(photo) {
        val shot = photo ?: return@LaunchedEffect
        reading = true
        val recognizer = TextRecognition.getClient(TextRecognizerOptions.DEFAULT_OPTIONS)
        try {
            text = recognizer.process(InputImage.fromBitmap(shot.bitmap, 0)).await().text
            if (text.isBlank()) ocrMessage = R.string.camera_no_text
        } catch (cancelled: CancellationException) { throw cancelled
        } catch (_: Exception) { ocrMessage = R.string.camera_ocr_error
        } finally { reading = false; recognizer.close() }
    }
    val estimate = current?.let { photoEstimate(points, it.bitmap.width, it.bitmap.height, reference.trim().replace(',', '.').toDoubleOrNull() ?: 0.0) }
    val measurement = estimate?.let { String.format(Locale.getDefault(), "%.1f", it) }
    val canUse = canUseDraft && current != null && !loading && !(reading && textMode) &&
        (mode != CameraMode.TRANSLATE || language.isNotBlank()) && (mode != CameraMode.MEASURE || estimate != null || arSummary != null)
    fun send() {
        val shot = current ?: return
        if (!canUse) return
        focus.clearFocus()
        handedOff = true
        val measured = arSummary?.let { "AR measurements:\n$it" }
            ?: measurement?.let { "User-marked reference: ${reference.trim()} $unit. Estimated object length: $it $unit." }
        onUse(cameraDraft(mode, question, text, language, measured, liveTranslation,
            if (arSummary == null) CameraMeasureMethod.PHOTO_REFERENCE else CameraMeasureMethod.AUGMENTED_REALITY), shot.attachment())
    }

    val trackFocus = Modifier.onFocusChanged { typing = it.isFocused }

    @Composable fun LanguagePill() {
        var open by remember { mutableStateOf(false) }
        val source = translator.sourceLanguage?.takeIf { it != target }
        val targetName = CameraLiveTranslator.displayName(target)
        val description = stringResource(R.string.camera_translate_into_value, targetName)
        Box {
            GlassPill(listOfNotNull(source?.let { CameraLiveTranslator.displayName(it) + " →" }, targetName).joinToString(" "), { open = true },
                Modifier.semantics { contentDescription = description }, icon = if (source == null) Icons.Outlined.Translate else null, trailing = Icons.Outlined.ExpandMore)
            // The camera window is dark (NightScheme) in both appearances, so the Style menu reads as the dark menu there.
            // 112 dp is the old Material menu's minimum: the language names set the width, as before (126 dp in English).
            SenkoMenu(open, { open = false }, Modifier.heightIn(max = 420.dp), minWidth = 112.dp, alignEnd = true) {
                languages.forEach { tag ->
                    SenkoMenuItem(CameraLiveTranslator.displayName(tag), onClick = {
                        open = false
                        target = tag
                        language = CameraLiveTranslator.displayName(tag)
                        prefs.edit().putString("translationTarget", tag).apply()
                    }, selected = tag == target, check = SenkoMenuCheck.Trailing)
                }
            }
        }
    }

    @Composable fun LiveStatus() {
        val downloading = translator.downloading.takeIf { cameraLive && mode == CameraMode.TRANSLATE }
        val consent = translator.awaitingConsent.takeIf { cameraLive && mode == CameraMode.TRANSLATE }
        val message = when {
            error != null -> stringResource(error!!)
            arLive -> arModel.frame.hint?.let { stringResource(it) }
            consent != null -> stringResource(R.string.camera_translation_download_prompt, CameraLiveTranslator.displayName(consent))
            downloading != null -> stringResource(R.string.camera_translation_downloading, CameraLiveTranslator.displayName(downloading))
            cameraLive && mode == CameraMode.TRANSLATE -> translator.problem?.let { stringResource(it) }
            else -> null
        } ?: return
        Column(Modifier.fillMaxWidth(), horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(8.dp)) {
            Row(Modifier.padding(horizontal = 24.dp).cameraGlass(RoundedCornerShape(50)).padding(horizontal = 14.dp, vertical = 8.dp), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                // style: exception (Camera and media overlays: the translation download spinner on the glass status pill)
                if (downloading != null && error == null) CircularProgressIndicator(Modifier.size(16.dp), color = Color.White, strokeWidth = 2.dp)
                Text(message, style = MaterialTheme.typography.bodyMedium, textAlign = androidx.compose.ui.text.style.TextAlign.Center)
            }
            when {
                error != null && permission && !capturing && !loading -> GlassPill(stringResource(R.string.camera_retry), { error = null; retry++ }, icon = Icons.Outlined.Refresh)
                consent != null -> GlassPill(stringResource(R.string.camera_translation_download), translator::allowDownload, filled = true, icon = Icons.Outlined.Download)
                translator.problem != null && downloading == null -> GlassPill(stringResource(R.string.retry), translator::retry, icon = Icons.Outlined.Refresh)
            }
        }
    }

    @Composable fun LiveCard() {
        when {
            mode == CameraMode.ASK && cameraLive && (insightLink != null || insightLabel != null) -> Row(Modifier.fillMaxWidth().horizontalScroll(rememberScrollState()).padding(horizontal = 16.dp), horizontalArrangement = Arrangement.spacedBy(8.dp, Alignment.CenterHorizontally)) {
                insightLink?.let { payload ->
                    val url = CameraLiveText.webLink(payload)
                    GlassPill(url?.let(CameraLiveText::host) ?: stringResource(if (copied == payload) R.string.camera_copied else R.string.camera_copy_code), {
                        if (url != null) context.openSafely(Intent(Intent.ACTION_VIEW, Uri.parse(url))) else copy(payload)
                    }, icon = if (url == null) Icons.Outlined.QrCode2 else Icons.Outlined.OpenInBrowser, filled = true)
                }
                insightLabel?.let { label ->
                    val prompt = stringResource(R.string.camera_ask_label_question, label)
                    GlassPill(stringResource(R.string.camera_ask_about, label), { question = prompt; takePhoto() }, enabled = ready && !capturing, senkoMark = true)
                }
            }
            textMode && cameraLive -> selected?.let { line ->
                SelectedTextCard(line, if (mode == CameraMode.TRANSLATE) translator.translation(line.text) else null, copied, ::copy, { selected = null }) { context.openSafely(it) }
            } ?: GlassCaption(if (lines.isEmpty()) stringResource(mode.liveHint()) else pluralStringResource(R.plurals.camera_live_lines, lines.size, lines.size))
            // style: exception (Camera and media overlays: the AR readout card on camera glass)
            arLive -> Box(Modifier.fillMaxWidth(), contentAlignment = Alignment.Center) { Column(Modifier.padding(horizontal = 16.dp).cameraGlass(RoundedCornerShape(24.dp)).padding(horizontal = 16.dp, vertical = 10.dp),
                horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(6.dp)) {
                // style: exception (Camera and media overlays: the AR readout's large live measurement over the viewfinder)
                arModel.liveReadout(metric)?.let { Text(it, style = MaterialTheme.typography.displaySmall, fontSize = 40.sp, fontWeight = FontWeight.Medium) }
                Text(stringResource(when {
                    !arModel.surfaceFound -> R.string.camera_ar_find_surface
                    arModel.ruler.isDrawing -> R.string.camera_ar_next_point
                    else -> mode.liveHint()
                }), style = MaterialTheme.typography.bodySmall, textAlign = androidx.compose.ui.text.style.TextAlign.Center)
                if (arModel.ruler.segmentCount > 0) GlassPill(stringResource(R.string.camera_ar_ask), ::captureMeasurement, enabled = !capturing, icon = Icons.Outlined.ArrowUpward, filled = true)
            } }
            mode == CameraMode.MEASURE && !arMode -> GlassCaption(stringResource(R.string.camera_ar_unsupported))
            else -> GlassCaption(stringResource(mode.liveHint()))
        }
    }

    @Composable fun LiveControls() {
        Column(Modifier.fillMaxSize().windowInsetsPadding(WindowInsets.safeDrawing), verticalArrangement = Arrangement.spacedBy(12.dp)) {
            Row(Modifier.fillMaxWidth().padding(horizontal = 16.dp).padding(top = 8.dp), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                GlassIconButton(Icons.Outlined.Close, stringResource(R.string.camera_close), onClose)
                Spacer(Modifier.weight(1f))
                when {
                    arLive -> {
                        val units = stringResource(if (metric) R.string.camera_units_metric else R.string.camera_units_imperial)
                        GlassPill(if (metric) "cm" else "in", { metric = !metric; prefs.edit().putBoolean("measureMetric", metric).apply() }, Modifier.semantics { contentDescription = units }, icon = Icons.Outlined.Straighten)
                        GlassPill(stringResource(R.string.camera_clear), arModel::reset, enabled = !arModel.ruler.isEmpty, icon = Icons.Outlined.Close)
                    }
                    cameraLive && mode == CameraMode.TRANSLATE -> LanguagePill()
                    cameraLive && mode == CameraMode.ASK && !useFront && ready && controller.cameraInfo?.hasFlashUnit() == true ->
                        GlassIconButton(if (flash) Icons.Outlined.FlashOn else Icons.Outlined.FlashOff, stringResource(if (flash) R.string.camera_flash_off else R.string.camera_flash_on),
                            // style: exception (Camera and media overlays: the flash glyph: system-camera yellow when on, white when off)
                            { flash = !flash }, enabled = !capturing, tint = if (flash) Color(0xFFFFD60A) else Color.White)
                }
            }
            LiveStatus()
            Spacer(Modifier.weight(1f))
            LiveCard()
            // style: exception (Camera and media overlays: the dark gradient behind the shutter row over the viewfinder)
            Column(Modifier.fillMaxWidth().background(Brush.verticalGradient(listOf(Color.Transparent, Color.Black.copy(alpha = 0.55f)))).padding(top = 12.dp, bottom = 8.dp),
                horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(14.dp)) {
                val presets = cameraZoomPresets(zoomRange.start, zoomRange.endInclusive)
                if (cameraLive && ready && !useFront && presets.size > 1) ZoomChips(presets, zoom) { controller.setZoomRatio(it) }
                Row(Modifier.fillMaxWidth().padding(horizontal = 32.dp), verticalAlignment = Alignment.CenterVertically) {
                    Box(Modifier.size(64.dp), contentAlignment = Alignment.Center) {
                        if (arLive) GlassIconButton(Icons.AutoMirrored.Outlined.Undo, stringResource(R.string.camera_undo), arModel::undo, enabled = !arModel.ruler.isEmpty, size = 52)
                        // style: exception (Camera and media overlays: the photo library tile over the viewfinder)
                        else GlassIconButton(Icons.Outlined.PhotoLibrary, stringResource(R.string.camera_choose), ::pick, enabled = !capturing && !loading, size = 52, shape = RoundedCornerShape(16.dp))
                    }
                    Spacer(Modifier.weight(1f))
                    CameraShutter(
                        enabled = if (arLive) arModel.surfaceFound && !capturing else cameraLive && ready && !capturing && !loading,
                        busy = capturing || loading, plus = arLive,
                        description = stringResource(if (arLive) R.string.camera_add_point else R.string.camera_capture),
                    ) { if (arLive) { if (arModel.addPoint()) haptics.press() } else takePhoto() }
                    Spacer(Modifier.weight(1f))
                    Box(Modifier.size(64.dp), contentAlignment = Alignment.Center) {
                        when {
                            arLive -> GlassIconButton(Icons.Outlined.Check, stringResource(R.string.camera_finish_line), arModel::finishLine, enabled = arModel.ruler.isDrawing, size = 52)
                            mode == CameraMode.ASK -> {
                                val hasFront = ready && runCatching { controller.hasCamera(CameraSelector.DEFAULT_FRONT_CAMERA) }.getOrDefault(false)
                                GlassIconButton(Icons.Outlined.Cameraswitch, stringResource(R.string.camera_switch), { front = !front; flash = false }, enabled = (hasFront || front) && !capturing && !loading, size = 52)
                            }
                            textMode -> {
                                val all = transcript()
                                GlassIconButton(if (copied != null && copied == all) Icons.Outlined.Check else Icons.Outlined.ContentCopy,
                                    stringResource(if (mode == CameraMode.TRANSLATE) R.string.camera_copy_all_translated else R.string.camera_copy_all),
                                    { copy(all) }, enabled = lines.isNotEmpty(), size = 52)
                            }
                        }
                    }
                }
                CameraModeSwitcher(mode, { mode = it; selected = null; error = null })
            }
        }
    }

    @Composable fun ReviewScreen(shot: CameraPhoto) {
        val scheme = MaterialTheme.colorScheme
        val imageAlpha by animateFloatAsState(if (typing) 0.55f else 1f, senkoSpec(SenkoMotion.STANDARD), label = "reviewPhoto")
        // Stacked, not overlaid: the photo takes what the controls leave, so nothing covers it.
        ReviewLayout(Modifier.fillMaxSize().windowInsetsPadding(WindowInsets.safeDrawing).padding(bottom = 8.dp),
            top = {
                Column(Modifier.fillMaxWidth().padding(bottom = 12.dp), horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(12.dp)) {
                    Row(Modifier.fillMaxWidth().padding(horizontal = 16.dp).padding(top = 8.dp), verticalAlignment = Alignment.CenterVertically) {
                        GlassPill(stringResource(R.string.camera_retake), ::retake, icon = Icons.Outlined.Refresh)
                        Spacer(Modifier.weight(1f))
                        GlassIconButton(Icons.Outlined.PhotoLibrary, stringResource(R.string.camera_choose), ::pick, enabled = !loading)
                    }
                    CameraModeSwitcher(mode, { focus.clearFocus(); mode = it }, review = true)
                }
            },
            photo = {
                val photoModifier = Modifier.graphicsLayer { alpha = imageAlpha }
                if (mode == CameraMode.MEASURE && arSummary == null) PhotoRuler(shot, points, { if (points.size < 4) points = points + it }, photoModifier)
                else Image(shot.bitmap.asImageBitmap(), stringResource(R.string.camera_photo_description), photoModifier.fillMaxSize(), contentScale = ContentScale.Fit)
            },
            panel = {
                if (mode == CameraMode.ASK) {
                    // Ask keeps the photo clear and offers quick questions instead of a panel.
                    val suggestions = listOfNotNull(insightLabel?.let { stringResource(R.string.camera_suggest_label, it) }) + listOf(
                        stringResource(R.string.camera_suggest_what), stringResource(R.string.camera_suggest_use),
                        stringResource(R.string.camera_suggest_wrong), stringResource(R.string.camera_suggest_where))
                    Row(Modifier.fillMaxWidth().horizontalScroll(rememberScrollState()).padding(horizontal = 16.dp), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                        suggestions.forEach { suggestion ->
                            val chosen = question == suggestion
                            Box(Modifier.heightIn(min = 40.dp).then(if (chosen) Modifier.clip(CircleShape).background(scheme.primary.copy(alpha = 0.55f)) else Modifier.cameraGlass(CircleShape))
                                .clickable { haptics.selection(); question = if (chosen) "" else suggestion }
                                .padding(horizontal = 16.dp), contentAlignment = Alignment.Center) {
                                Text(suggestion, style = MaterialTheme.typography.bodyMedium, fontWeight = FontWeight.Medium, maxLines = 1)
                            }
                        }
                    }
                } else {
                    // style: exception (Camera and media overlays: the review tools panel on camera glass over the black camera window)
                    Column(Modifier.padding(horizontal = 12.dp).fillMaxWidth().cameraGlass(RoundedCornerShape(28.dp))
                        .verticalScroll(rememberScrollState()).padding(18.dp), verticalArrangement = Arrangement.spacedBy(16.dp)) {
                        if (mode == CameraMode.TRANSLATE) {
                            Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                                Text(stringResource(R.string.camera_language), style = MaterialTheme.typography.titleSmall)
                                // style: exception (Camera and media overlays: the language field on the review's camera glass)
                                OutlinedTextField(language, { language = it }, trackFocus.fillMaxWidth(), singleLine = true, placeholder = { Text(stringResource(R.string.camera_language_placeholder)) })
                            }
                            liveTranslation?.takeIf { it.isNotBlank() }?.let { translated ->
                                Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
                                    Text(stringResource(R.string.camera_live_translation), style = MaterialTheme.typography.titleSmall)
                                    Text(translated, style = MaterialTheme.typography.bodyMedium)
                                    // style: exception (Camera and media overlays: a note on the review's camera glass)
                                    Text(stringResource(R.string.camera_live_translation_note), style = MaterialTheme.typography.bodySmall, color = Color.White.copy(alpha = 0.65f))
                                }
                            }
                        }
                        if (textMode) Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
                            Row(verticalAlignment = Alignment.CenterVertically) {
                                Text(stringResource(R.string.camera_text), Modifier.weight(1f), style = MaterialTheme.typography.titleSmall)
                                // style: exception (Camera and media overlays: the text-reading spinner on the review's camera glass)
                                if (reading) CircularProgressIndicator(Modifier.size(20.dp), strokeWidth = 2.dp)
                                else GlassPill(stringResource(if (copied == text && text.isNotBlank()) R.string.camera_copied else R.string.camera_copy), { copy(text) },
                                    enabled = text.isNotBlank(), icon = if (copied == text && text.isNotBlank()) Icons.Outlined.Check else Icons.Outlined.ContentCopy)
                            }
                            // style: exception (Camera and media overlays: a message on the review's camera glass)
                            ocrMessage?.let { Text(stringResource(it), style = MaterialTheme.typography.bodyMedium, color = Color.White.copy(alpha = 0.7f)) }
                            // style: exception (Camera and media overlays: the recognised-text field on the review's camera glass)
                            OutlinedTextField(text, { text = it }, trackFocus.fillMaxWidth(), enabled = !reading, minLines = 3, maxLines = 8,
                                placeholder = { Text(stringResource(R.string.camera_text_placeholder)) })
                            // style: exception (Camera and media overlays: a note on the review's camera glass)
                            Text(stringResource(R.string.camera_text_note), style = MaterialTheme.typography.bodySmall, color = Color.White.copy(alpha = 0.65f))
                        }
                        if (mode == CameraMode.MEASURE) {
                            val summary = arSummary
                            if (summary != null) Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                                Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                                    Icon(Icons.Outlined.Straighten, null)
                                    Text(stringResource(R.string.camera_ar_measurements), style = MaterialTheme.typography.titleSmall)
                                }
                                Text(summary, style = MaterialTheme.typography.titleMedium, fontWeight = FontWeight.Medium, color = scheme.primary)
                                // style: exception (Camera and media overlays: a note on the review's camera glass)
                                Text(stringResource(R.string.camera_ar_note), style = MaterialTheme.typography.bodySmall, color = Color.White.copy(alpha = 0.65f))
                            } else Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
                                Text(stringResource(when { points.size < 2 -> R.string.camera_ruler_reference; points.size < 4 -> R.string.camera_ruler_object; else -> R.string.camera_ruler_ready }),
                                    style = MaterialTheme.typography.titleSmall)
                                // style: exception (Camera and media overlays: a note on the review's camera glass)
                                Text(stringResource(R.string.camera_ruler_note), style = MaterialTheme.typography.bodyMedium, color = Color.White.copy(alpha = 0.7f))
                                // style: exception (Camera and media overlays: the reference-length field on the review's camera glass)
                                OutlinedTextField(reference, { reference = it }, trackFocus.fillMaxWidth(), label = { Text(stringResource(R.string.camera_reference)) },
                                    placeholder = { Text("10") }, textStyle = LocalTextStyle.current.leftToRight(), keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Decimal), singleLine = true)
                                // style: exception (Camera and media overlays: the unit picker on the review's camera glass)
                                FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp)) { listOf("mm", "cm", "in").forEach { value -> FilterChip(unit == value, { unit = value }, label = { Text(value) },
                                    colors = FilterChipDefaults.filterChipColors(selectedContainerColor = scheme.primary, selectedLabelColor = scheme.onPrimary)) } }
                                if (measurement != null) Text(stringResource(R.string.camera_estimate, measurement, unit), style = MaterialTheme.typography.titleMedium, fontWeight = FontWeight.Medium, color = scheme.primary)
                                // style: exception (Camera and media overlays: a message on the review's camera glass)
                                else if (points.size == 4) Text(stringResource(R.string.camera_ruler_invalid), style = MaterialTheme.typography.bodyMedium, color = Color.White.copy(alpha = 0.7f))
                                Row {
                                    GlassPill(stringResource(R.string.camera_undo), { points = points.dropLast(1) }, enabled = points.isNotEmpty(), icon = Icons.AutoMirrored.Outlined.Undo)
                                    Spacer(Modifier.weight(1f))
                                    GlassPill(stringResource(R.string.camera_reset), { points = emptyList() }, enabled = points.isNotEmpty(), icon = Icons.Outlined.Refresh)
                                }
                            }
                        }
                    }
                }
            },
            bottom = {
                Column(Modifier.fillMaxWidth().padding(top = 12.dp), horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(12.dp)) {
                    error?.let {
                        Row(Modifier.padding(horizontal = 16.dp).clip(RoundedCornerShape(50)).background(scheme.error.copy(alpha = 0.35f)).padding(horizontal = 14.dp, vertical = 8.dp),
                            verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                            Icon(Icons.Outlined.ErrorOutline, null, Modifier.size(SenkoIconSize.control))
                            Text(stringResource(it), style = MaterialTheme.typography.bodyMedium)
                        }
                    }
                    Column(Modifier.padding(horizontal = 16.dp), horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(6.dp)) {
                        Row(verticalAlignment = Alignment.Bottom, horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                            // style: exception (Camera and media overlays: the review's question field on the black camera window)
                            TextField(question, { question = it }, trackFocus.weight(1f).heightIn(min = 50.dp), maxLines = 5, shape = RoundedCornerShape(25.dp),
                                placeholder = { Text(stringResource(if (mode == CameraMode.ASK) R.string.camera_ask_placeholder else R.string.camera_question)) },
                                keyboardOptions = KeyboardOptions(imeAction = ImeAction.Send), keyboardActions = KeyboardActions(onSend = { send() }),
                                // style: exception (Camera and media overlays: the question field's glass container colours)
                                colors = TextFieldDefaults.colors(focusedContainerColor = Color.White.copy(alpha = 0.16f), unfocusedContainerColor = Color.White.copy(alpha = 0.12f),
                                    // style: exception (Camera and media overlays: the question field's white text and clear indicator colours)
                                    focusedIndicatorColor = Color.Transparent, unfocusedIndicatorColor = Color.Transparent, focusedTextColor = Color.White, unfocusedTextColor = Color.White,
                                    // style: exception (Camera and media overlays: the question field's cursor and white placeholder colours)
                                    cursorColor = scheme.primary, focusedPlaceholderColor = Color.White.copy(alpha = 0.6f), unfocusedPlaceholderColor = Color.White.copy(alpha = 0.6f)))
                            val sendDescription = stringResource(R.string.camera_use)
                            // style: exception (Camera and media overlays: the send circle's glass fill while it is not ready)
                            val sendBackground by androidx.compose.animation.animateColorAsState(if (canUse) scheme.primary else Color.White.copy(alpha = 0.14f), senkoSpec(SenkoMotion.QUICK), label = "send")
                            Box(Modifier.size(50.dp).clip(CircleShape).background(sendBackground).clickable(enabled = canUse, onClick = ::send)
                                .semantics { contentDescription = sendDescription }, contentAlignment = Alignment.Center) {
                                // style: exception (Camera and media overlays: the send glyph on glass)
                                Icon(Icons.Outlined.ArrowUpward, null, tint = if (canUse) scheme.onPrimary else Color.White.copy(alpha = 0.4f))
                            }
                        }
                        // Shown only when something blocks sending or is in progress.
                        val hint = when {
                            loading -> R.string.camera_processing
                            textMode && reading -> R.string.camera_reading
                            mode == CameraMode.TRANSLATE && language.isBlank() -> R.string.camera_choose_language
                            mode == CameraMode.MEASURE && estimate == null && arSummary == null -> R.string.camera_ruler_hint
                            !canUseDraft -> R.string.camera_setup_required
                            else -> null
                        }
                        // style: exception (Camera and media overlays: a hint on the black camera window)
                        hint?.let { Text(stringResource(it), style = MaterialTheme.typography.bodySmall, color = Color.White.copy(alpha = 0.7f), textAlign = androidx.compose.ui.text.style.TextAlign.Center) }
                    }
                }
            },
        )
    }

    Dialog(onDismissRequest = onClose, properties = DialogProperties(usePlatformDefaultWidth = false, decorFitsSystemWindows = false)) {
        ImmersiveWindow(keepScreenOn = current == null)
        BackHandler(enabled = current != null) { retake() }
        MaterialTheme(colorScheme = NightScheme) {
            // style: exception (Camera and media overlays: white content on the black camera window)
            CompositionLocalProvider(LocalContentColor provides Color.White) {
                // style: exception (Camera and media overlays: the black camera window)
                Box(Modifier.fillMaxSize().background(Color.Black)) {
                    if (current == null) {
                        // Live camera
                        when {
                            arLive -> ArMeasureView(arModel, metric, Modifier.fillMaxSize())
                            cameraLive -> {
                                AndroidView(factory = {
                                    PreviewView(it).apply {
                                        layoutParams = ViewGroup.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.MATCH_PARENT)
                                        implementationMode = PreviewView.ImplementationMode.COMPATIBLE
                                        scaleType = PreviewView.ScaleType.FILL_CENTER
                                        this.controller = controller
                                        previewView = this
                                    }
                                }, modifier = Modifier.fillMaxSize())
                                if (textMode) LiveTextOverlay(lines, selected, if (mode == CameraMode.TRANSLATE) translator else null, Modifier.fillMaxSize())
                                Box(Modifier.fillMaxSize()
                                    .pointerInput(ready) {
                                        detectTransformGestures { _, _, scale, _ ->
                                            if (ready && scale != 1f) controller.setZoomRatio((zoom * scale).coerceIn(zoomRange.start, zoomRange.endInclusive))
                                        }
                                    }
                                    .pointerInput(ready, mode, lines) {
                                        detectTapGestures { offset ->
                                            val hit = if (textMode) lines.firstOrNull { it.quad.contains(CameraPoint(offset.x, offset.y)) } else null
                                            if (hit != null) { selected = hit; haptics.selection(); return@detectTapGestures }
                                            selected = null
                                            val point = previewView?.meteringPointFactory?.createPoint(offset.x, offset.y) ?: return@detectTapGestures
                                            controller.cameraControl?.startFocusAndMetering(FocusMeteringAction.Builder(point).setAutoCancelDuration(3, TimeUnit.SECONDS).build())
                                            focusPoint = offset; focusCount++
                                        }
                                    })
                                focusPoint?.let { FocusRing(it, focusCount) }
                                // Fade in once the camera delivers frames, instead of flashing a stale preview.
                                val cover by animateFloatAsState(if (ready || error != null) 0f else 1f, senkoSpec(SenkoMotion.EMPHASIZED), label = "cover")
                                // style: exception (Camera and media overlays: the black cover until the camera delivers frames)
                                Box(Modifier.fillMaxSize().graphicsLayer { alpha = cover }.background(Color.Black))
                            }
                            !permission -> PermissionPrompt(requested, { permissionLauncher.launch(Manifest.permission.CAMERA) }) {
                                context.openSafely(Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, Uri.parse("package:${context.packageName}")))
                            }
                            // style: exception (Camera and media overlays: the camera's starting spinner on the black window)
                            else -> Box(Modifier.fillMaxSize(), contentAlignment = Alignment.Center) { CircularProgressIndicator(color = Color.White) }
                        }
                        // The system camera blinks the viewfinder when the shutter fires.
                        val blinkAlpha by animateFloatAsState(if (blink) 1f else 0f, if (blink) snap() else senkoSpec(SenkoMotion.STANDARD), label = "blink")
                        // style: exception (Camera and media overlays: the shutter blink over the viewfinder)
                        Box(Modifier.fillMaxSize().graphicsLayer { alpha = blinkAlpha }.background(Color.Black))
                        LiveControls()
                    } else {
                        ReviewScreen(current)
                    }
                }
            }
        }
    }
}

/** Hides the system bars and keeps the display awake while the camera is live. */
@Composable
private fun ImmersiveWindow(keepScreenOn: Boolean) {
    val view = LocalView.current
    val window = (view.parent as? DialogWindowProvider)?.window
    DisposableEffect(window) {
        if (window != null) {
            window.setLayout(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.MATCH_PARENT)
            window.setBackgroundDrawable(ColorDrawable(android.graphics.Color.BLACK))
            @Suppress("DEPRECATION") window.setSoftInputMode(WindowManager.LayoutParams.SOFT_INPUT_ADJUST_RESIZE)
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
                window.attributes = window.attributes.apply { layoutInDisplayCutoutMode = WindowManager.LayoutParams.LAYOUT_IN_DISPLAY_CUTOUT_MODE_SHORT_EDGES }
            }
            WindowCompat.getInsetsController(window, view).apply {
                systemBarsBehavior = WindowInsetsControllerCompat.BEHAVIOR_SHOW_TRANSIENT_BARS_BY_SWIPE
                hide(WindowInsetsCompat.Type.systemBars())
            }
        }
        onDispose { }
    }
    DisposableEffect(keepScreenOn) {
        view.keepScreenOn = keepScreenOn
        onDispose { view.keepScreenOn = false }
    }
}

@Composable
private fun PermissionPrompt(requested: Boolean, onAllow: () -> Unit, onSettings: () -> Unit) {
    Column(Modifier.fillMaxSize().padding(24.dp), horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(12.dp, Alignment.CenterVertically)) {
        Icon(Icons.Outlined.CameraAlt, null, Modifier.size(SenkoIconSize.hero))
        Text(stringResource(R.string.camera_permission), style = MaterialTheme.typography.bodyLarge, textAlign = androidx.compose.ui.text.style.TextAlign.Center)
        GlassPill(stringResource(R.string.camera_allow), onAllow, filled = true, icon = Icons.Outlined.CameraAlt)
        if (requested) GlassPill(stringResource(R.string.camera_settings), onSettings, icon = Icons.Outlined.Settings)
    }
}

/**
 * Review stack: top bar, then the photo, then the tools panel, then the composer.
 * Controls are measured first so the photo gives up space before the panel does,
 * and the panel scrolls inside itself when the keyboard leaves it less than 360dp.
 */
@Composable
private fun ReviewLayout(modifier: Modifier, top: @Composable () -> Unit, photo: @Composable () -> Unit, panel: @Composable () -> Unit, bottom: @Composable () -> Unit) {
    androidx.compose.ui.layout.Layout(contents = listOf(top, photo, panel, bottom), modifier = modifier) { (topSlot, photoSlot, panelSlot, bottomSlot), constraints ->
        val width = constraints.maxWidth
        val loose = androidx.compose.ui.unit.Constraints(maxWidth = width, maxHeight = constraints.maxHeight)
        val tops = topSlot.map { it.measure(loose) }
        val bottoms = bottomSlot.map { it.measure(loose) }
        var remaining = constraints.maxHeight - tops.sumOf { it.height } - bottoms.sumOf { it.height }
        val panels = panelSlot.map { it.measure(loose.copy(maxHeight = minOf(360.dp.roundToPx(), remaining).coerceAtLeast(0))) }
        remaining -= panels.sumOf { it.height }
        val photos = photoSlot.map { it.measure(androidx.compose.ui.unit.Constraints.fixed(width, remaining.coerceAtLeast(0))) }
        layout(width, constraints.maxHeight) {
            var y = 0
            for (placeable in tops + photos + panels + bottoms) {
                placeable.placeRelative((width - placeable.width) / 2, y)
                y += placeable.height
            }
        }
    }
}

/** Photo reference ruler: its bounds are exactly the fitted photo, so taps map straight onto the image. */
@Composable
private fun PhotoRuler(photo: CameraPhoto, points: List<PhotoPoint>, onPoint: (PhotoPoint) -> Unit, modifier: Modifier) {
    val description = pluralStringResource(R.plurals.camera_ruler_accessibility, points.size, points.size)
    val measurer = androidx.compose.ui.text.rememberTextMeasurer()
    // style: exception (Camera and media overlays: the ruler's point labels drawn on the photo)
    val labelStyle = MaterialTheme.typography.labelMedium.copy(color = Color.White, fontWeight = FontWeight.Bold)
    val ember = MaterialTheme.colorScheme.primary
    Box(modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
        Box(Modifier.aspectRatio(photo.bitmap.width.toFloat() / photo.bitmap.height)) {
            Image(photo.bitmap.asImageBitmap(), null, Modifier.fillMaxSize(), contentScale = ContentScale.FillBounds)
            Canvas(Modifier.fillMaxSize().semantics { contentDescription = description }.pointerInput(photo, points) {
                detectTapGestures { point ->
                    val x = point.x / size.width
                    val y = point.y / size.height
                    if (x in 0f..1f && y in 0f..1f) onPoint(PhotoPoint(x, y))
                }
            }) {
                fun position(p: PhotoPoint) = Offset(p.x * size.width, p.y * size.height)
                points.chunked(2).filter { it.size == 2 }.forEach {
                    // style: exception (Camera and media overlays: the ruler's dashed line drawn on the photo)
                    drawLine(Color.White, position(it[0]), position(it[1]), 3.dp.toPx(), pathEffect = PathEffect.dashPathEffect(floatArrayOf(6.dp.toPx(), 3.dp.toPx())))
                }
                points.forEachIndexed { index, point ->
                    val center = position(point)
                    drawCircle(ember, 14.dp.toPx(), center)
                    // style: exception (Camera and media overlays: the ruler's point outline drawn on the photo)
                    drawCircle(Color.White, 14.dp.toPx(), center, style = Stroke(2.dp.toPx()))
                    val label = measurer.measure("${index + 1}", labelStyle)
                    drawText(label, topLeft = Offset(center.x - label.size.width / 2, center.y - label.size.height / 2))
                }
            }
        }
    }
}
