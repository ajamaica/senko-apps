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
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.foundation.gestures.detectTransformGestures
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.outlined.Undo
import androidx.compose.material.icons.outlined.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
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
import androidx.compose.material.icons.automirrored.outlined.ArrowForward
import com.usesenko.app.SenkoApp
import com.usesenko.app.ui.voice.senkoComplete
import androidx.compose.material.icons.outlined.Visibility
import androidx.compose.material.icons.outlined.ViewInAr
import androidx.compose.material.icons.outlined.Photo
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
    /** The language the text is in, when the user chose it; null to detect it. */
    var source by remember { mutableStateOf(prefs.getString("translationSource", null)) }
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
    var capturedRuler by remember { mutableStateOf<CameraARRuler?>(null) }
    val arSummary = capturedRuler?.summary(metric)
    var sourceAtCapture by remember { mutableStateOf<String?>(null) }
    var original by remember { mutableStateOf(false) }
    var photoRuler by rememberSaveable { mutableStateOf(false) }
    var previewView by remember { mutableStateOf<PreviewView?>(null) }
    val translator = remember {
        val app = context.applicationContext as SenkoApp
        CameraLiveTranslator { batch, into ->
            CameraLiveText.parseNumbered(senkoComplete(app, CameraLiveText.numbered(batch), CameraLiveText.onlineInstruction(into)), batch.size)
        }
    }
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
    val arMode = mode == CameraMode.MEASURE && !photoRuler && arSupport != ArSupport.UNSUPPORTED && !arModel.failed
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
    DisposableEffect(cameraLive, ready, mode, source) {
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
                // Translate reads the chosen language's script, or every script: a sign abroad isn't in the phone's own.
                val readers = (if (mode == CameraMode.TRANSLATE) CameraScript.forTranslate(source) else listOf(CameraScript.LATIN)).map { it.reader() }
                controller.setImageAnalysisAnalyzer(analysisExecutor, MlKitAnalyzer(readers, ImageAnalysis.COORDINATE_SYSTEM_VIEW_REFERENCED, main) { result ->
                    lines = CameraLiveText.richest(readers.map { result.getValue(it)?.cameraLines() ?: emptyList() })
                    selected = selected?.let { chosen -> lines.firstOrNull { it.text == chosen.text } ?: chosen }
                })
                ({ readers.forEach { it.close() } })
            }
            else -> ({})
        }
        onDispose { controller.clearImageAnalysisAnalyzer(); release() }
    }
    LaunchedEffect(liveActive && mode == CameraMode.TRANSLATE, target, source) {
        if (!(liveActive && mode == CameraMode.TRANSLATE)) return@LaunchedEffect
        // Cached translations survive mode switches; a new target or source language starts over.
        if (translator.target != target || translator.chosenSource != source) translator.reset(target, source)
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
        photo = next; reading = true; points = emptyList(); text = ""; copied = null; ocrMessage = null
        capturedRuler = null; sourceAtCapture = null; original = false; liveTranslation = null; error = null; selected = null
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
        val source = translator.sourceLanguage
        val targetAtCapture = target
        val translated = if (mode == CameraMode.TRANSLATE && translator.target == target &&
            lines.any { translator.translation(it.text) != null })
            transcript().takeIf { it.isNotBlank() } else null
        val file = File.createTempFile("capture-", ".jpg", context.cacheDir)
        try {
            controller.takePicture(ImageCapture.OutputFileOptions.Builder(file).build(), ContextCompat.getMainExecutor(context), object : ImageCapture.OnImageSavedCallback {
                override fun onImageSaved(output: ImageCapture.OutputFileResults) {
                    capturing = false
                    load(Uri.fromFile(file), file) {
                        if (target == targetAtCapture) {
                            liveTranslation = translated
                            sourceAtCapture = source
                            if (translated != null) language = CameraLiveTranslator.displayName(target)
                        }
                    }
                }
                override fun onError(exception: ImageCaptureException) { capturing = false; file.delete(); error = R.string.camera_capture_error }
            })
        } catch (_: Exception) { capturing = false; file.delete(); error = R.string.camera_capture_error }
    }
    fun captureMeasurement() {
        val snapshot = arModel.ruler
        if (snapshot.segmentCount == 0) return
        capturing = true; error = null
        scope.launch {
            try {
                val frame = arModel.snapshot(metric, density) ?: throw IllegalStateException("No AR frame")
                accept(persistCameraPhoto(context, frame))
                capturedRuler = snapshot
            } catch (cancelled: CancellationException) { throw cancelled
            } catch (_: Exception) { error = R.string.camera_ar_capture_error
            } finally { capturing = false }
        }
    }
    fun retake() {
        photo?.file?.delete()
        photo = null; points = emptyList(); error = null; text = ""; ocrMessage = null
        capturedRuler = null; sourceAtCapture = null; original = false; liveTranslation = null; selected = null
        focus.clearFocus()
    }
    val picker = rememberLauncherForActivityResult(ActivityResultContracts.PickVisualMedia()) { uri ->
        if (uri != null) load(uri) {
            // Suggestions from the viewfinder do not describe a library photo.
            insightLabel = null
            insightLink = null
        }
    }
    fun pick() = picker.launch(PickVisualMediaRequest(ActivityResultContracts.PickVisualMedia.ImageOnly))
    LaunchedEffect(photo) {
        val shot = photo ?: return@LaunchedEffect
        reading = true
        try {
            text = readPhotoText(shot.bitmap, if (mode == CameraMode.TRANSLATE) CameraScript.forTranslate(source) else listOf(CameraScript.LATIN))
            if (text.isBlank()) ocrMessage = R.string.camera_no_text
        } catch (cancelled: CancellationException) { throw cancelled
        } catch (_: Exception) { ocrMessage = R.string.camera_ocr_error
        } finally { reading = false }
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

    fun selectLanguage(tag: String) {
        if (tag != target) {
            liveTranslation = null
            original = false
        }
        target = tag
        language = CameraLiveTranslator.displayName(tag)
        prefs.edit().putString("translationTarget", tag).apply()
    }

    fun selectSource(tag: String?) {
        if (tag != source) {
            liveTranslation = null
            original = false
        }
        source = tag
        prefs.edit().apply { if (tag == null) remove("translationSource") else putString("translationSource", tag) }.apply()
    }

    /** Both ends of the translation, each with its own menu: with only the target on screen it read as either end. */
    @Composable fun LanguagePill() {
        var fromOpen by remember { mutableStateOf(false) }
        var intoOpen by remember { mutableStateOf(false) }
        // The chosen language, or the detected one once a line has settled it.
        val sourceName = (source ?: translator.sourceLanguage)?.let { CameraLiveTranslator.displayName(it) } ?: stringResource(R.string.camera_detect_language)
        val targetName = CameraLiveTranslator.displayName(target)
        val fromDescription = stringResource(R.string.camera_translate_from_value, sourceName)
        val intoDescription = stringResource(R.string.camera_translate_into_value, targetName)
        val offer = translator.downloadable.takeIf { translator.downloading == null }
        Row(Modifier.padding(horizontal = 16.dp), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
            Box(Modifier.weight(1f, fill = false)) {
                GlassPill(sourceName, { fromOpen = true }, Modifier.semantics { contentDescription = fromDescription }, trailing = Icons.Outlined.ExpandMore)
                // The camera window is dark (NightScheme) in both appearances, so the Style menu reads as the dark menu there.
                // 112 dp is the old Material menu's minimum: the language names set the width, as before (126 dp in English).
                SenkoMenu(fromOpen, { fromOpen = false }, Modifier.heightIn(max = 420.dp), minWidth = 112.dp) {
                    // Never asked of the user: without it the lines go to Senko's model, which needs a connection.
                    if (offer != null) SenkoMenuItem(stringResource(R.string.camera_translation_offline_download), onClick = {
                        fromOpen = false
                        translator.download(offer)
                    }, icon = Icons.Outlined.Download)
                    SenkoMenuItem(stringResource(R.string.camera_detect_language), onClick = {
                        fromOpen = false
                        selectSource(null)
                    }, selected = source == null, check = SenkoMenuCheck.Trailing)
                    languages.forEach { tag ->
                        SenkoMenuItem(CameraLiveTranslator.displayName(tag), onClick = {
                            fromOpen = false
                            selectSource(tag)
                        }, selected = tag == source, check = SenkoMenuCheck.Trailing)
                    }
                }
            }
            // style: exception (Camera and media overlays: the arrow between the two language pills over the viewfinder)
            Icon(Icons.AutoMirrored.Outlined.ArrowForward, null, Modifier.size(SenkoIconSize.inline), tint = Color.White)
            Box(Modifier.weight(1f, fill = false)) {
                GlassPill(targetName, { intoOpen = true }, Modifier.semantics { contentDescription = intoDescription }, trailing = Icons.Outlined.ExpandMore)
                SenkoMenu(intoOpen, { intoOpen = false }, Modifier.heightIn(max = 420.dp), minWidth = 112.dp, alignEnd = true) {
                    languages.forEach { tag ->
                        SenkoMenuItem(CameraLiveTranslator.displayName(tag), onClick = {
                            intoOpen = false
                            selectLanguage(tag)
                        }, selected = tag == target, check = SenkoMenuCheck.Trailing)
                    }
                }
            }
        }
    }

    @Composable fun LiveStatus() {
        val downloading = translator.downloading.takeIf { cameraLive && mode == CameraMode.TRANSLATE }
        val message = when {
            error != null -> stringResource(error!!)
            arLive -> arModel.frame.hint?.let { stringResource(it) }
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
                SelectedTextCard(line, if (mode == CameraMode.TRANSLATE && !original) translator.translation(line.text) else null, copied, ::copy, { selected = null }) { context.openSafely(it) }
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
                        GlassIconButton(Icons.Outlined.Photo, stringResource(R.string.camera_photo_ruler), { photoRuler = true }, enabled = !capturing)
                        val units = stringResource(if (metric) R.string.camera_units_metric else R.string.camera_units_imperial)
                        GlassPill(if (metric) "cm" else "in", { metric = !metric; prefs.edit().putBoolean("measureMetric", metric).apply() }, Modifier.semantics { contentDescription = units }, icon = Icons.Outlined.Straighten)
                        GlassPill(stringResource(R.string.camera_clear), arModel::reset, enabled = !arModel.ruler.isEmpty, icon = Icons.Outlined.Close)
                    }
                    cameraLive && mode == CameraMode.TRANSLATE -> GlassPill(
                        stringResource(if (original) R.string.camera_show_translation else R.string.camera_show_original),
                        { original = !original }, icon = Icons.Outlined.Visibility, enabled = lines.any { translator.translation(it.text) != null })
                    cameraLive && mode == CameraMode.MEASURE && arSupport == ArSupport.SUPPORTED && !arModel.failed ->
                        GlassPill(stringResource(R.string.camera_live_ar), { photoRuler = false }, icon = Icons.Outlined.ViewInAr)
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
                if (cameraLive && mode == CameraMode.TRANSLATE) LanguagePill()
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
                                val all = if (original) CameraLiveText.transcript(lines) else transcript()
                                GlassIconButton(if (copied != null && copied == all) Icons.Outlined.Check else Icons.Outlined.ContentCopy,
                                    stringResource(if (mode == CameraMode.TRANSLATE && !original) R.string.camera_copy_all_translated else R.string.camera_copy_all),
                                    { copy(all) }, enabled = lines.isNotEmpty(), size = 52)
                            }
                        }
                    }
                }
                CameraModeSwitcher(mode, { mode = it; selected = null; original = false; error = null })
            }
        }
    }

    @Composable fun ReviewScreen(shot: CameraPhoto) {
        val hint = when {
            loading -> R.string.camera_processing
            mode == CameraMode.TRANSLATE && language.isBlank() -> R.string.camera_choose_language
            !canUseDraft -> R.string.camera_setup_required
            else -> null
        }
        CameraReview(shot, mode, { mode = it; original = false }, points,
            { if (points.size < 4) points = points + it }, capturedRuler != null,
            question, { question = it }, canUse, loading, error, hint, ::retake, ::pick, ::send,
        ) { expanded, expand ->
            when (mode) {
                CameraMode.ASK -> CameraAskReview(insightLabel, question, { question = it }, expanded)
                CameraMode.READ, CameraMode.TRANSLATE -> CameraTextReview(
                    translating = mode == CameraMode.TRANSLATE, reading = reading,
                    message = ocrMessage, text = text, translation = liveTranslation,
                    source = sourceAtCapture, language = language, targets = languages,
                    selectLanguage = ::selectLanguage, onCustomLanguage = {
                        if (language != it) liveTranslation = null
                        language = it
                    },
                    original = original, toggle = { original = !original },
                    copied = copied, copy = ::copy, expanded = expanded, expand = expand,
                    edit = { if (text != it) liveTranslation = null; text = it; original = false; ocrMessage = null },
                )
                CameraMode.MEASURE -> CameraMeasureReview(
                    capturedRuler, metric, { metric = it; prefs.edit().putBoolean("measureMetric", it).apply() },
                    points.size, { points = points.dropLast(1) }, { points = emptyList() },
                    reference, { reference = it }, unit, { unit = it }, measurement, expanded, expand,
                )
            }
        }
    }

    Dialog(onDismissRequest = onClose, properties = DialogProperties(usePlatformDefaultWidth = false, decorFitsSystemWindows = false)) {
        ImmersiveWindow(keepScreenOn = current == null)
        BackHandler(enabled = current != null) { retake() }
        MaterialTheme(colorScheme = if (current == null) NightScheme else MaterialTheme.colorScheme) {
            // style: exception (Camera and media overlays: white content on the black camera window)
            CompositionLocalProvider(LocalContentColor provides if (current == null) Color.White else MaterialTheme.colorScheme.onSurface) {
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
                                if (textMode) LiveTextOverlay(lines, selected, if (mode == CameraMode.TRANSLATE && !original) translator else null, Modifier.fillMaxSize())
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
                        // style: exception (Motion: the shutter blink covers the viewfinder at once and clears on the standard token)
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

/** Photo reference ruler: its bounds are exactly the fitted photo, so taps map straight onto the image. */
@Composable
internal fun PhotoRuler(photo: CameraPhoto, points: List<PhotoPoint>, onPoint: (PhotoPoint) -> Unit, modifier: Modifier) {
    val description = pluralStringResource(R.plurals.camera_ruler_accessibility, points.size, points.size)
    val measurer = androidx.compose.ui.text.rememberTextMeasurer()
    // style: exception (Camera and media overlays: the ruler's point labels drawn on the photo)
    val labelStyle = MaterialTheme.typography.labelMedium.copy(color = Color.White, fontWeight = FontWeight.Bold)
    val ember = MaterialTheme.colorScheme.primary
    Box(modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
        Box(Modifier.aspectRatio(photo.bitmap.width.toFloat() / photo.bitmap.height)) {
            Image(photo.bitmap.asImageBitmap(), null, Modifier.fillMaxSize(), contentScale = ContentScale.FillBounds)
            Canvas(Modifier.fillMaxSize().testTag("camera.ruler").semantics { contentDescription = description }.pointerInput(photo, points) {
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
