package com.usesenko.app.videos

import com.usesenko.app.ui.components.SenkoActionButton
import com.usesenko.app.ui.components.SenkoActionKind
import com.usesenko.app.ui.components.SenkoActionSize
import com.usesenko.app.ui.components.SenkoFootnote
import com.usesenko.app.ui.components.SenkoIconButton
import com.usesenko.app.ui.components.SenkoSectionEmpty
import com.usesenko.app.ui.components.SenkoSheetHeader
import com.usesenko.app.ui.theme.SenkoSpace
import com.usesenko.app.ui.editor.EditorGlyphs
import androidx.compose.foundation.clickable
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.outlined.ArrowBack
import androidx.compose.material.icons.automirrored.outlined.KeyboardArrowRight
import androidx.compose.material.icons.automirrored.outlined.ListAlt
import androidx.compose.material.icons.outlined.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.unit.dp
import com.usesenko.app.BuildConfig
import com.usesenko.app.R
import com.usesenko.app.ui.components.SenkoMenuButton
import com.usesenko.app.ui.editor.EditorTextAction
import com.usesenko.app.ui.editor.EditorTip
import org.json.JSONObject
import com.usesenko.app.ui.components.SenkoMenuItem

// Editing tools: playback, color and delivery, missing media, the inspect-and-edit pages and timeline interchange, in
// the forms' control language (menus, toggles, sliders, timecode fields; every button with its icon). iOS twin:
// src/ios/Videos/UI/VideoAdvancedTools.swift.

/**
 * Editing tools: the list, or one of its pages in place ([VideosModel.toolsPage], kept on the model so a layout change keeps
 * it): a sheet on phones, the inspector's Properties in wide. Pages: `videos.tools.page.<scopes|keyframes|multicam|tracking|
 * speech|allCommands>`; a page's header has Back (`videos.tools.back`); Done (`videos.tools.done`) closes the tools.
 * [allCommands]: All editing commands' page (search and list).
 */
@Composable
internal fun VideoAdvancedTools(model: VideosModel, done: () -> Unit, importTimeline: () -> Unit, relink: (Long, Boolean) -> Unit,
                                modifier: Modifier = Modifier, allCommands: @Composable (Modifier) -> Unit) {
    val page = model.toolsPage
    val locked = model.busy || model.recordingSince != null
    // Same header as every other Videos sheet; pushed pages get a back arrow.
    val pages = linkedMapOf(
        "scopes" to Triple(R.string.videos_tools_scopes, R.string.videos_tools_scopes_detail, Icons.Outlined.BarChart),
        "keyframes" to Triple(R.string.videos_tools_keyframes, R.string.videos_tools_keyframes_detail, EditorGlyphs.Keyframe),
        "multicam" to Triple(R.string.videos_tools_multicam, R.string.videos_tools_multicam_detail, Icons.Outlined.VideoCameraBack),
        "tracking" to Triple(R.string.videos_tools_tracking, R.string.videos_tools_tracking_detail, Icons.Outlined.CenterFocusStrong),
        "speech" to Triple(R.string.videos_tools_speech, R.string.videos_tools_speech_detail, Icons.Outlined.Mic),
        "all" to Triple(R.string.videos_all_commands, R.string.videos_tools_all_detail, Icons.AutoMirrored.Outlined.ListAlt))
    Column(modifier) {
        SenkoSheetHeader(title = { Text(stringResource(pages[page]?.first ?: R.string.videos_menu_tools)) },
            leading = {
                val back = stringResource(R.string.videos_tools_back)
                if (page.isNotEmpty()) EditorTip(back) { tip ->
                    SenkoIconButton(Icons.AutoMirrored.Outlined.ArrowBack, back, { model.toolsPage = "" }, selected = null, modifier = tip.testTag("videos.tools.back"))
                }
            },
            trailing = {
                SenkoActionButton(stringResource(R.string.editor_done), Icons.Outlined.Check, done, SenkoActionKind.Primary, SenkoActionSize.Compact,
                    // The capsule's edge on the sheet's 16 dp content inset (the header itself pads 8).
                    modifier = Modifier.padding(end = SenkoSpace.s8).testTag("videos.tools.done"))
            })
        if (page == "all") { allCommands(Modifier.weight(1f, fill = false)); return@Column }
        Column(Modifier.weight(1f, fill = false).fillMaxWidth().verticalScroll(rememberScrollState()).padding(horizontal = 16.dp).padding(bottom = 24.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
            when (page) {
                "scopes" -> ScopePanel(model)
                "keyframes" -> KeyframePanel(model)
                "multicam" -> MulticamPanel(model)
                "tracking" -> TrackingPanel(model)
                "speech" -> SpeechPanel(model)
                else -> {
                    VideoFormSection(header = stringResource(R.string.videos_tools_playback), footer = stringResource(R.string.videos_playback_caption)) {
                        VideoToggleRow(stringResource(R.string.videos_tools_gpu), model.useGPU, "videos.tools.gpu", !locked) { model.setGPU(it) }
                        VideoToggleRow(stringResource(R.string.videos_hw_decoding), model.hardwareDecoding, "videos.tools.hwDecoding", !locked) { model.setHardwareDecodingEnabled(it) }
                        if (BuildConfig.DEBUG) {
                            // Refreshes with the playback clock while a preview runs.
                            model.playback.clockFrame.collectAsState().value
                            // Label above the value, as on iOS: the stats line is long.
                            Column(Modifier.fillMaxWidth().padding(vertical = 6.dp)) {
                                Text(stringResource(R.string.videos_playback_stats))
                                Text(model.playback.stats, style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
                            }
                        }
                    }
                    VideoFormSection(header = stringResource(R.string.videos_tools_color_delivery), footer = stringResource(R.string.videos_tools_hdr_footer_android)) {
                        val space = VideoCommandLabels.param("sequence.settings", "workingSpace")
                        VideoMenuRow(stringResource(space?.label ?: R.string.videos_label_working_space), space?.choices.orEmpty().map { (value, res) -> value to stringResource(res) },
                            model.workingSpace, "videos.form.sequence.settings.workingSpace", enabled = !locked) { model.runEdit("sequence.settings", JSONObject().put("workingSpace", it)) }
                        if (model.isHDR) EditorTextAction(stringResource(R.string.videos_tools_export_hdr), Icons.Outlined.IosShare, { model.exportHDR() }, enabled = !locked)
                    }
                    val force = model.toolsForceReplacement
                    if (model.missingMedia.isNotEmpty()) VideoFormSection(header = stringResource(R.string.videos_tools_missing_media),
                        footer = stringResource(R.string.videos_tools_missing_footer)) {
                        VideoToggleRow(stringResource(R.string.videos_tools_allow_take), force, "videos.tools.forceReplacement") { model.toolsForceReplacement = it }
                        model.missingMedia.forEach { media -> EditorTextAction(stringResource(R.string.videos_tools_relink, media.optString("name")), Icons.Outlined.Link, { relink(media.getLong("item"), force) }, enabled = !locked) }
                    }
                    VideoFormSection(header = stringResource(R.string.videos_tools_inspect)) {
                        pages.forEach { (name, row) -> val (title, detail, icon) = row
                            ListItem(headlineContent = { Text(stringResource(title)) }, supportingContent = { Text(stringResource(detail)) },
                                leadingContent = { Icon(icon, null, tint = MaterialTheme.colorScheme.onSurface) },
                                trailingContent = { Icon(Icons.AutoMirrored.Outlined.KeyboardArrowRight, null) },
                                colors = ListItemDefaults.colors(containerColor = Color.Transparent),
                                modifier = Modifier.fillMaxWidth().clickable { model.toolsPage = name }.testTag("videos.tools.page.${if (name == "all") "allCommands" else name}"))
                        }
                    }
                    VideoFormSection(header = stringResource(R.string.videos_tools_interchange), footer = stringResource(R.string.videos_tools_interchange_footer)) {
                        model.conversionNotes.forEach { Text(it, style = MaterialTheme.typography.bodySmall) }
                        EditorTextAction(stringResource(R.string.videos_tools_import_timeline), Icons.Outlined.FileDownload, importTimeline, enabled = !locked)
                        SenkoMenuButton(stringResource(R.string.videos_tools_export_timeline), Icons.Outlined.IosShare, enabled = !locked) { close ->
                            listOf("edl", "xml", "fcpxml", "otio", "aaf", "omf").forEach { format ->
                                SenkoMenuItem(
                                    format.uppercase(),
                                    onClick = { close(); model.exportInterchange(format) },
                                    icon = Icons.Outlined.Description,
                                )
                            }
                        }
                    }
                }
            }
        }
    }
}

/**
 * Editing tools' page drafts ([VideosModel.toolsDrafts]): what a page shows that is not yet applied. On the model, not in
 * the page's `remember`, because a layout change or an inspector tab shows the page in another host (Greptile on #702).
 * A new page gets a fresh set. iOS twin: the pages' `VideoFormDraft`s.
 */
@Stable
class VideoToolsDrafts {
    // Record and transcribe (null: the device's language).
    var speechLanguage by mutableStateOf<String?>(null)
    var speechCaptions by mutableStateOf(true)
    // Color scopes.
    var scopeKind by mutableStateOf("histogram")
    // Keyframe graph: the effect and parameter, then the keyframe being edited (its time, null: none) and its unapplied
    // frame, value and interpolation.
    var keyEffect by mutableIntStateOf(0)
        private set
    /** Null: the effect's first parameter. */
    var keyParameter by mutableStateOf<String?>(null)
        private set
    var keyComponent by mutableIntStateOf(0)
    var keySelected by mutableStateOf<Long?>(null)
    var keyFrame by mutableLongStateOf(0L)
    var keyValue by mutableStateOf<Any?>(0.0)
    var keyInterpolation by mutableStateOf("linear")
    // Multi-camera.
    var cameras by mutableStateOf(setOf<Long>())
    var syncMethod by mutableStateOf("in")
    var cameraAudio by mutableStateOf("camera1")
    // Mask tracking.
    var trackDirection by mutableStateOf("forward")
    var trackMethod by mutableStateOf("position")
    var trackFrames by mutableDoubleStateOf(24.0)

    /** Another effect: its first parameter, no keyframe chosen. */
    fun chooseEffect(index: Int) {
        if (index == keyEffect) return
        keyEffect = index; keyParameter = null; keyComponent = 0; keySelected = null
    }
    /** Another parameter: no keyframe chosen, the first component. */
    fun chooseParameter(id: String) {
        if (id == keyParameter) return
        keyParameter = id; keyComponent = 0; keySelected = null
    }
}

@Composable private fun SpeechPanel(model: VideosModel) {
    val drafts = model.toolsDrafts
    val language = drafts.speechLanguage ?: java.util.Locale.getDefault().toLanguageTag()
    val captions = drafts.speechCaptions
    var action by remember { mutableStateOf("") }
    val context = androidx.compose.ui.platform.LocalContext.current
    val locked = model.busy || model.recordingSince != null
    val permission = androidx.activity.compose.rememberLauncherForActivityResult(androidx.activity.result.contract.ActivityResultContracts.RequestPermission()) { granted ->
        if (granted) { if (action == "record") model.startRecording() else model.transcribeSelected(language, captions) }
        else model.error = context.getString(R.string.videos_speech_allow_mic_android)
    }
    fun start(name: String) {
        action = name
        if (androidx.core.content.ContextCompat.checkSelfPermission(context, android.Manifest.permission.RECORD_AUDIO) == android.content.pm.PackageManager.PERMISSION_GRANTED) {
            if (name == "record") model.startRecording() else model.transcribeSelected(language, captions)
        } else permission.launch(android.Manifest.permission.RECORD_AUDIO)
    }
    VideoFormSection(header = stringResource(R.string.videos_speech_voice_over)) {
        val began = model.recordingSince
        if (began != null) {
            var elapsed by remember { mutableLongStateOf(0) }
            LaunchedEffect(began) { while (true) { elapsed = (System.currentTimeMillis() - began) / 1000; kotlinx.coroutines.delay(1000) } }
            Text(androidx.compose.ui.res.pluralStringResource(R.plurals.videos_speech_recording, elapsed.toInt(), elapsed), Modifier.padding(vertical = 8.dp))
            EditorTextAction(stringResource(R.string.videos_speech_stop_place), Icons.Outlined.StopCircle, { model.stopRecording() })
            EditorTextAction(stringResource(R.string.videos_speech_discard), Icons.Outlined.Delete, { model.discardRecording() }, destructive = true)
        } else {
            Text(stringResource(R.string.videos_speech_recording_frame, model.frame), Modifier.padding(vertical = 8.dp))
            EditorTextAction(stringResource(R.string.videos_speech_record), Icons.Outlined.Mic, { start("record") }, enabled = !locked)
        }
    }
    // The languages on-device speech recognition may offer, by name; the current choice stays listed.
    val languages = remember(language) {
        VideosChrome.speechLanguages(java.util.Locale.getDefault().toLanguageTag(), language)
            .map { it to java.util.Locale.forLanguageTag(it).getDisplayName(java.util.Locale.getDefault()).ifEmpty { it } }.sortedBy { it.second.lowercase() }
    }
    VideoFormSection(header = stringResource(R.string.videos_speech_transcription),
        footer = stringResource(R.string.videos_speech_footer_android)) {
        VideoMenuRow(stringResource(R.string.videos_speech_language), languages, language, "videos.tools.speech.language") { drafts.speechLanguage = it }
        VideoToggleRow(stringResource(R.string.videos_speech_captions), captions, "videos.tools.speech.captions") { drafts.speechCaptions = it }
        EditorTextAction(stringResource(R.string.videos_speech_transcribe), Icons.Outlined.ClosedCaption, { start("transcribe") }, enabled = !locked && model.selected != null)
    }
    model.transcript.optJSONArray("words").objects().forEach { word -> Text(word.optString("text")) }
}

@Composable private fun ScopePanel(model: VideosModel) {
    val drafts = model.toolsDrafts
    val kind = drafts.scopeKind
    LaunchedEffect(Unit) { model.readScopes() }
    VideoFormSection {
        VideoMenuRow(stringResource(R.string.videos_scopes_scope), listOf("histogram", "waveform", "parade", "vectorscopeYuv", "vectorscopeHls").map { it to videoChoiceLabel(it) }, kind, "videos.tools.scopes.kind") { drafts.scopeKind = it }
    }
    val value = model.scopes.optJSONObject(kind) ?: JSONObject()
    val accent = MaterialTheme.colorScheme.primary
    val ring = MaterialTheme.colorScheme.onSurfaceVariant
    Canvas(Modifier.fillMaxWidth().height(200.dp)) {
        if (kind.startsWith("vectorscope")) {
            val radius = minOf(size.width, size.height) / 2
            drawCircle(ring.copy(alpha = 0.5f), radius, style = Stroke(1.dp.toPx()))
            value.optJSONArray("peaks").objects().forEach { peak -> drawCircle(accent, 3.dp.toPx(), Offset(size.width / 2 + peak.optDouble("cb").toFloat() / 60 * radius, size.height / 2 - peak.optDouble("cr").toFloat() / 60 * radius)) }
        } else {
            val keys = if (kind == "histogram") listOf("r", "g", "b") else value.optJSONObject("traces")?.keys()?.asSequence()?.sortedBy { name -> when (name.lowercase().firstOrNull()) { 'r' -> 0; 'g' -> 1; 'b' -> 2; else -> 3 } }?.toList().orEmpty()
            // Data colors: the channels themselves.
            // style: exception (Markdown and code: chart data colours, the scope's red, green and blue channels)
            val colors = listOf(Color.Red, Color.Green, Color.Blue)
            keys.forEachIndexed { channel, name ->
                val bins = if (kind == "histogram") value.optJSONArray(name) else value.optJSONObject("traces")?.optJSONArray(name)
                val values = (0 until (bins?.length() ?: 0)).map { if (kind == "histogram") bins!!.optDouble(it).toFloat() else bins!!.optJSONObject(it)?.optDouble("mean")?.toFloat() ?: 0f }
                val maximum = if (kind == "histogram") listOf("r", "g", "b").maxOf { channel -> val bins = value.optJSONArray(channel); (0 until (bins?.length() ?: 0)).maxOfOrNull { bins!!.optDouble(it).toFloat() } ?: 0f }.coerceAtLeast(1f) else 100f
                val path = Path()
                values.forEachIndexed { index, point -> val x = index.toFloat() / (values.size - 1).coerceAtLeast(1) * size.width; val y = size.height * (1 - (point / maximum).coerceIn(0f, 1f)); if (index == 0) path.moveTo(x, y) else path.lineTo(x, y) }
                drawPath(path, colors[channel % colors.size], style = Stroke(2.dp.toPx()))
            }
        }
    }
    VideoFormSection {
        VideoValueRow(stringResource(R.string.videos_scopes_frame), "${model.scopes.optLong("frame")}")
        VideoValueRow(stringResource(R.string.videos_scopes_color_space), model.scopes.optString("colorSpace"))
        EditorTextAction(stringResource(R.string.videos_scopes_read), Icons.Outlined.Refresh, { model.readScopes() }, enabled = !model.busy && model.recordingSince == null)
    }
}

@Composable private fun KeyframePanel(model: VideosModel) {
    val clip = model.selected
    if (clip == null) { SenkoSectionEmpty(stringResource(R.string.videos_clip_none), message = stringResource(R.string.videos_keyframes_none_detail)); return }
    val effects = clip.optJSONArray("effects").objects()
    if (effects.isEmpty()) { SenkoSectionEmpty(stringResource(R.string.videos_form_no_effects), message = stringResource(R.string.videos_keyframes_no_effects_detail)); return }
    val locked = model.busy || model.recordingSince != null
    // The choices and the keyframe being edited are the model's drafts: a layout change or another inspector tab shows this
    // page in a new host, and an unapplied value goes with it. The curve is read again.
    val drafts = model.toolsDrafts
    val effectIndex = drafts.keyEffect.coerceIn(0, effects.lastIndex)
    val effect = effects[effectIndex]
    val names = effect.optJSONObject("params")?.keys()?.asSequence()?.sorted()?.toList().orEmpty()
    val parameter = drafts.keyParameter?.takeIf { it in names } ?: names.firstOrNull().orEmpty()
    val points = effect.optJSONObject("params")?.optJSONObject(parameter)?.optJSONArray("points").objects()
    val selectedTime = drafts.keySelected
    val frame = drafts.keyFrame
    val value = drafts.keyValue
    val interpolation = drafts.keyInterpolation
    var curve by remember(effectIndex, parameter) { mutableStateOf(JSONObject()) }
    val component = drafts.keyComponent
    LaunchedEffect(clip.getLong("clip"), effectIndex, parameter, model.snapshot.optLong("revision")) { curve = runCatching { model.keyframeCurve(JSONObject().put("clip", clip.getLong("clip")).put("effect", effectIndex).put("param", parameter)) }.getOrDefault(JSONObject()) }
    // The parameter's engine description (type, range, unit), so its value is edited with the effect form's control.
    val infos = model.effectDefinition(effect.optString("effect")).optJSONArray("paramInfo").objects()
    // A parameter's name: the engine's label (translated), else its id in sentence case.
    @Composable fun parameterName(id: String) = infos.firstOrNull { it.optString("id") == id }?.let { videoEffectText(it.optString("label"), VideoEffectRole.LABEL) } ?: videoTitle(id.replace('_', ' '))
    @Composable fun effectName(id: String) = videoEffectText(model.effectDefinition(id).optString("name").ifEmpty { id.replace('_', ' ') }, VideoEffectRole.NAME)
    val info = infos.firstOrNull { it.optString("id") == parameter }
        ?: JSONObject().put("id", parameter).put("label", videoTitle(parameter.replace('_', ' '))).put("type", if ((value as? org.json.JSONArray)?.length() == 2) "point" else "float")
    VideoFormSection {
        VideoMenuRow(stringResource(R.string.videos_label_effect), effects.mapIndexed { index, e -> index.toString() to effectName(e.optString("effect")) }, effectIndex.toString(), "videos.tools.keyframes.effect") { drafts.chooseEffect(it.toIntOrNull() ?: 0) }
        VideoMenuRow(stringResource(R.string.videos_keyframes_parameter), names.map { it to parameterName(it) }, parameter, "videos.tools.keyframes.parameter") { drafts.chooseParameter(it) }
        val labels = curve.optJSONArray("labels")
        if (labels != null && labels.length() > 1) {
            VideoMenuRow(stringResource(R.string.videos_keyframes_component), (0 until labels.length()).map { it.toString() to labels.getString(it) }, component.toString(), "videos.tools.keyframes.component") { drafts.keyComponent = it.toIntOrNull() ?: 0 }
        }
    }
    val accent = MaterialTheme.colorScheme.primary
    Box(Modifier.fillMaxWidth().height(160.dp), contentAlignment = androidx.compose.ui.Alignment.Center) {
        if (points.isEmpty()) Text(stringResource(R.string.videos_keyframes_empty), color = MaterialTheme.colorScheme.onSurfaceVariant)
        Canvas(Modifier.fillMaxSize()) {
            val series = curve.optJSONArray("series")?.optJSONArray(component)
            val numbers = (0 until (series?.length() ?: 0)).map { series!!.optDouble(it) }
            val low = numbers.minOrNull() ?: 0.0
            val high = maxOf(low + 1, numbers.maxOrNull() ?: 1.0)
            val path = Path()
            numbers.forEachIndexed { index, point ->
                val x = (index.toDouble() / (numbers.size - 1).coerceAtLeast(1) * size.width).toFloat(); val y = (size.height * (1 - (point - low) / (high - low))).toFloat()
                if (index == 0) path.moveTo(x, y) else path.lineTo(x, y)
            }
            drawPath(path, accent, style = Stroke(2.dp.toPx()))
        }
    }
    SenkoFootnote(stringResource(R.string.videos_keyframes_footer))
    val base = JSONObject().put("clip", clip.getLong("clip")).put("effect", effectIndex).put("param", parameter)
    VideoFormSection {
        points.forEach { point ->
            EditorTextAction(stringResource(R.string.videos_keyframes_source_frame_n, point.getLong("time") / model.ticksPerFrame), EditorGlyphs.Keyframe, {
                drafts.keySelected = point.getLong("time"); drafts.keyFrame = point.getLong("time") / model.ticksPerFrame; drafts.keyValue = point.opt("value"); drafts.keyInterpolation = point.optString("interpolation", "linear")
            })
        }
        val time = selectedTime
        if (time != null) {
            VideoTimecodeField(stringResource(R.string.videos_keyframes_source_frame), frame, 0L..Long.MAX_VALUE / model.ticksPerFrame.coerceAtLeast(1), model.nominalFps, "videos.tools.keyframes.frame") { drafts.keyFrame = it }
            VideoEffectParamRow(info, value, model.frameSize, model.sourceSize, model, "videos.tools.keyframes.value", effect = effect.optString("effect")) { drafts.keyValue = it }
            VideoMenuRow(stringResource(R.string.videos_keyframes_interpolation), listOf("linear", "bezier", "autoBezier", "continuousBezier", "hold", "easeIn", "easeOut").map { it to videoChoiceLabel(it) }, interpolation,
                "videos.tools.keyframes.interpolation") { drafts.keyInterpolation = it }
            EditorTextAction(stringResource(R.string.videos_keyframes_apply), Icons.Outlined.Check, {
                var next = value
                if (info.optString("type") == "color") next = VideoColor.hex(VideoColor.color(value as? org.json.JSONArray))
                model.editKeyframe(base, time, frame, next, interpolation); drafts.keySelected = null
            }, enabled = !locked)
            EditorTextAction(stringResource(R.string.videos_keyframes_delete), Icons.Outlined.Delete, { model.runEdit("effects.deleteKeyframe", JSONObject(base.toString()).put("mediaTime", time)); drafts.keySelected = null },
                enabled = !locked, destructive = true)
        }
        EditorTextAction(stringResource(R.string.videos_keyframes_toggle), EditorGlyphs.Keyframe, { model.runEdit("effects.addKeyframe", base) }, enabled = !locked && parameter.isNotEmpty())
    }
}

@Composable private fun MulticamPanel(model: VideosModel) {
    val drafts = model.toolsDrafts
    val selected = drafts.cameras
    val method = drafts.syncMethod
    val audio = drafts.cameraAudio
    val locked = model.busy || model.recordingSince != null
    LaunchedEffect(Unit) { model.readMulticam() }
    VideoFormSection(header = stringResource(R.string.videos_multicam_create_section)) {
        model.media.forEach { media -> val item = media.getLong("item"); VideoSwitchRow(media.mediaName(), item in selected) { drafts.cameras = if (it) drafts.cameras + item else drafts.cameras - item } }
        VideoMenuRow(stringResource(R.string.videos_multicam_sync), listOf("in", "out", "timecode", "audio").map { it to videoChoiceLabel(it) }, method, "videos.tools.multicam.method") { drafts.syncMethod = it }
        VideoMenuRow(stringResource(R.string.videos_tool_audio), listOf("camera1", "all", "switch").map { it to videoChoiceLabel(it) }, audio, "videos.tools.multicam.audio") { drafts.cameraAudio = it }
        EditorTextAction(stringResource(R.string.videos_multicam_create), Icons.Outlined.AddToQueue, { model.createMulticam(selected.sorted(), method, audio) }, enabled = !locked && selected.size >= 2)
    }
    VideoFormSection(header = stringResource(R.string.videos_multicam_at_playhead)) {
        if (model.multicam.optJSONArray("cameras").objects().isEmpty()) Text(stringResource(R.string.videos_multicam_empty), color = MaterialTheme.colorScheme.onSurfaceVariant, modifier = Modifier.padding(vertical = 8.dp))
        model.multicam.optJSONArray("cameras").objects().chunked(2).forEach { row -> Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(12.dp)) { row.forEach { camera -> Column(Modifier.weight(1f)) {
            if (camera.optBoolean("video") && camera.optBoolean("enabled")) {
                var picture by remember(camera.optLong("angle")) { mutableStateOf<android.graphics.Bitmap?>(null) }
                LaunchedEffect(camera.optLong("angle"), model.frame / 12, model.snapshot.optString("version")) { picture = runCatching { val bytes = model.cameraPreview(camera.getLong("angle"), model.frame); android.graphics.BitmapFactory.decodeByteArray(bytes, 0, bytes.size) }.getOrNull() }
                if (picture != null) androidx.compose.foundation.Image(picture!!.asImageBitmap(), camera.optString("name"), Modifier.fillMaxWidth().height(90.dp))
            }
            EditorTextAction(camera.optString("name"), Icons.Outlined.Videocam, { model.runEdit("multicam.switchAngle", JSONObject().put("angle", camera.getLong("angle"))) }, enabled = !locked && camera.optBoolean("enabled"))
            EditorTextAction(stringResource(R.string.videos_multicam_cut_to, camera.optString("name")), Icons.Outlined.ContentCut, { model.runEdit("multicam.cutToCamera", JSONObject().put("angle", camera.getLong("angle"))) }, enabled = !locked && camera.optBoolean("enabled"))
        } } } }
        EditorTextAction(stringResource(R.string.videos_multicam_refresh), Icons.Outlined.Refresh, { model.readMulticam() }, enabled = !locked)
    }
}

@Composable private fun TrackingPanel(model: VideosModel) {
    val drafts = model.toolsDrafts
    val direction = drafts.trackDirection
    val method = drafts.trackMethod
    val frames = drafts.trackFrames
    val locked = model.busy || model.recordingSince != null
    val follow = VideoCommandLabels.param("masks.set", "trackMethod")?.choices.orEmpty().map { (value, res) -> value to stringResource(res) }
    VideoFormSection(footer = stringResource(R.string.videos_tracking_footer)) {
        VideoMenuRow(stringResource(R.string.videos_tracking_direction), listOf("forward" to stringResource(R.string.videos_tracking_forward), "backward" to stringResource(R.string.videos_tracking_backward)), direction, "videos.tools.tracking.direction") { drafts.trackDirection = it }
        VideoMenuRow(stringResource(R.string.videos_tracking_follow), follow, method, "videos.tools.tracking.method") { drafts.trackMethod = it }
        VideoSliderControl(stringResource(R.string.videos_tracking_frames), frames, 1.0..600.0, 1.0, null, "videos.tools.tracking.frames") { drafts.trackFrames = it }
        val masks = model.snapshot.optJSONObject("masks")?.optJSONArray("masks").objects()
        if (masks.isEmpty()) Text(stringResource(R.string.videos_tracking_no_masks), color = MaterialTheme.colorScheme.onSurfaceVariant, modifier = Modifier.padding(vertical = 8.dp))
        masks.forEach { mask ->
            EditorTextAction(stringResource(R.string.videos_tracking_track, mask.optString("name")), Icons.Outlined.CenterFocusStrong, {
                model.trackMask(JSONObject().put("clip", mask.getLong("clip")).put("effect", mask.getLong("effect")).put("mask", mask.getLong("mask")).put("direction", direction).put("method", method).put("frames", Math.round(frames)))
            }, enabled = !locked && frames >= 1)
        }
    }
}

/** The tools' fixed menu choices (engine value → label), as iOS's. */
@Composable private fun videoChoiceLabel(value: String): String = when (value) {
    "rec709" -> R.string.videos_choice_sdr
    "rec2100-pq" -> R.string.videos_choice_hdr_pq
    "rec2100-hlg" -> R.string.videos_choice_hdr_hlg
    "vectorscopeYuv" -> R.string.videos_choice_vectorscope_yuv
    "vectorscopeHls" -> R.string.videos_choice_vectorscope_hls
    "histogram" -> R.string.videos_choice_histogram
    "waveform" -> R.string.videos_choice_waveform
    "parade" -> R.string.videos_choice_parade
    "in" -> R.string.videos_choice_in_point
    "out" -> R.string.videos_choice_out_point
    "timecode" -> R.string.videos_choice_timecode
    "audio" -> R.string.videos_tool_audio
    "camera1" -> R.string.videos_choice_camera_1
    "all" -> R.string.videos_choice_all_cameras
    "switch" -> R.string.videos_choice_follow_camera
    "linear" -> R.string.videos_choice_linear
    "bezier" -> R.string.videos_choice_bezier
    "autoBezier" -> R.string.videos_choice_auto_bezier
    "continuousBezier" -> R.string.videos_choice_continuous_bezier
    "hold" -> R.string.videos_choice_hold
    "easeIn" -> R.string.videos_choice_ease_in
    "easeOut" -> R.string.videos_choice_ease_out
    else -> null
}?.let { stringResource(it) } ?: videoTitle(value.replace('_', ' '))
