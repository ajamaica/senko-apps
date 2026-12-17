package com.usesenko.app.ui.camera

import androidx.activity.compose.BackHandler
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.gestures.detectVerticalDragGestures
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.outlined.ArrowForward
import androidx.compose.material.icons.automirrored.outlined.Undo
import androidx.compose.material.icons.outlined.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalFocusManager
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.input.KeyboardType
import com.usesenko.app.R
import com.usesenko.app.ui.components.*
import com.usesenko.app.ui.direction.leftToRight
import com.usesenko.app.ui.theme.SenkoControl
import com.usesenko.app.ui.theme.SenkoRadius
import com.usesenko.app.ui.theme.SenkoSpace

/** The viewfinder and review share the same mode order. All four modes reuse the same capture. */
@OptIn(ExperimentalLayoutApi::class)
@Composable
internal fun CameraReview(
    shot: CameraPhoto, mode: CameraMode, select: (CameraMode) -> Unit,
    points: List<PhotoPoint>, mark: (PhotoPoint) -> Unit, annotated: Boolean,
    question: String, ask: (String) -> Unit, enabled: Boolean, loading: Boolean, error: Int?, hint: Int?,
    retake: () -> Unit, pick: () -> Unit, use: () -> Unit,
    panel: @Composable (Boolean, () -> Unit) -> Unit,
) {
    var full by remember(shot) { mutableStateOf(false) }
    var expanded by remember(shot, mode) { mutableStateOf(false) }
    var editing by remember(shot) { mutableStateOf(false) }
    val focus = LocalFocusManager.current
    val keyboard = WindowInsets.ime.getBottom(LocalDensity.current) > 0
    val ruler = mode == CameraMode.MEASURE && !annotated
    val scheme = MaterialTheme.colorScheme
    val panelScroll = key(mode) { rememberScrollState() }
    val expand = { focus.clearFocus(); expanded = !expanded }
    val photoDescription = stringResource(R.string.camera_photo_description)
    BackHandler(full || expanded) { if (full) full = false else expanded = false }

    if (full) {
        Box(Modifier.fillMaxSize().windowInsetsPadding(WindowInsets.safeDrawing)) {
            Image(shot.bitmap.asImageBitmap(), photoDescription, Modifier.fillMaxSize(), contentScale = ContentScale.Fit)
            GlassIconButton(Icons.Outlined.Close, stringResource(R.string.camera_back_review), { full = false },
                Modifier.align(Alignment.TopEnd).padding(SenkoSpace.s12))
        }
        return
    }

    @Composable fun Preview(modifier: Modifier, underPanel: Boolean = false) {
        val separated = ruler || annotated
        Box(modifier) {
            val belowBar = if (separated) Modifier.padding(top = SenkoControl.hitArea + SenkoSpace.s16) else Modifier
            if (ruler) PhotoRuler(shot, points, mark, belowBar)
            else {
                val label = stringResource(R.string.camera_full_photo)
                Image(shot.bitmap.asImageBitmap(), photoDescription, belowBar.fillMaxSize()
                    .clickable(onClickLabel = label) { focus.clearFocus(); full = true },
                    contentScale = if (annotated || shot.bitmap.width >= shot.bitmap.height) ContentScale.Fit else ContentScale.Crop)
                if (!annotated) GlassIconButton(Icons.Outlined.OpenInFull, label, { focus.clearFocus(); full = true },
                    Modifier.align(Alignment.BottomEnd).padding(SenkoSpace.s12)
                        .padding(bottom = if (underPanel) SenkoRadius.sheet else SenkoSpace.s0))
            }
            Row(Modifier.fillMaxWidth().padding(horizontal = SenkoSpace.s16, vertical = SenkoSpace.s8),
                verticalAlignment = Alignment.CenterVertically) {
                GlassPill(stringResource(R.string.camera_retake), retake, icon = Icons.Outlined.Refresh, enabled = !loading)
                Spacer(Modifier.weight(1f))
                if (annotated) GlassIconButton(Icons.Outlined.OpenInFull, stringResource(R.string.camera_full_photo), { full = true })
                GlassIconButton(Icons.Outlined.PhotoLibrary, stringResource(R.string.camera_choose), pick, enabled = !loading)
            }
        }
    }

    @Composable fun Tray(modifier: Modifier, stacked: Boolean) {
        val shape = if (stacked) RoundedCornerShape(topStart = SenkoRadius.sheet, topEnd = SenkoRadius.sheet)
            else RoundedCornerShape(topStart = SenkoRadius.sheet, bottomStart = SenkoRadius.sheet)
        Column(modifier.clip(shape).background(scheme.background).navigationBarsPadding(),
            horizontalAlignment = Alignment.CenterHorizontally) {
            if (stacked && !keyboard) {
                val label = stringResource(if (expanded) R.string.camera_collapse else R.string.camera_expand)
                Box(Modifier.fillMaxWidth().height(SenkoControl.hitArea).testTag("camera.expand").semantics { contentDescription = label }
                    .clickable(role = Role.Button, onClickLabel = label, onClick = expand)
                    .pointerInput(expanded) {
                        var total = 0f
                        detectVerticalDragGestures(onDragStart = { total = 0f }, onDragEnd = {
                            if (kotlin.math.abs(total) > viewConfiguration.touchSlop) expanded = total < 0
                        }) { change, amount -> total += amount; change.consume() }
                    }, contentAlignment = Alignment.Center) {
                    Box(Modifier.size(SenkoControl.Circle.diameter, SenkoSpace.s4)
                        .background(scheme.outlineVariant, RoundedCornerShape(SenkoRadius.xs)))
                }
            }
            Column(Modifier.fillMaxWidth().weight(1f, fill = expanded || !stacked)
                .verticalScroll(panelScroll).padding(horizontal = SenkoSpace.s20)
                .padding(top = if (!stacked || keyboard) SenkoSpace.s12 else SenkoSpace.s0),
                verticalArrangement = Arrangement.spacedBy(SenkoSpace.s8)) {
                key(mode) { panel(expanded, expand) }
                if (error != null) Text(stringResource(error), color = scheme.error, style = MaterialTheme.typography.bodyMedium)
                if (hint != null) Note(stringResource(hint))
                if (mode != CameraMode.ASK && question.isNotBlank()) {
                    SenkoChip(question, Icons.Outlined.Edit, null, { editing = true })
                }
            }
            Row(Modifier.fillMaxWidth().padding(horizontal = SenkoSpace.s20, vertical = SenkoSpace.s12),
                horizontalArrangement = Arrangement.spacedBy(SenkoSpace.s12), verticalAlignment = Alignment.CenterVertically) {
                if (mode != CameraMode.ASK) SenkoCircleButton(Icons.Outlined.QuestionAnswer, stringResource(R.string.camera_add_question),
                    { focus.clearFocus(); editing = true }, Modifier.testTag("camera.addQuestion"))
                SenkoActionButton(stringResource(R.string.camera_continue), Icons.AutoMirrored.Outlined.ArrowForward, use,
                    enabled = enabled, loading = loading, fillWidth = true, modifier = Modifier.weight(1f).testTag("camera.usePhoto"),
                    arrangement = SenkoActionArrangement.Forward)
            }
            if (!keyboard) CameraModeSwitcher(mode, { focus.clearFocus(); select(it) }, Modifier.padding(bottom = SenkoSpace.s8))
        }
    }

    BoxWithConstraints(Modifier.fillMaxSize().windowInsetsPadding(WindowInsets.safeDrawing.only(
        WindowInsetsSides.Horizontal + WindowInsetsSides.Top)).imePadding()) {
        if (maxWidth > maxHeight && maxWidth > SenkoControl.hitArea * 11) {
            Row(Modifier.fillMaxSize()) {
                Preview(Modifier.weight(1f).fillMaxHeight())
                Tray(Modifier.weight(1f).fillMaxHeight(), false)
            }
        } else {
            val fraction = when { keyboard -> .82f; expanded -> .78f; else -> .58f }
            // Let the portrait photo show through the rounded corners. Fitted images and ruler points stay clear.
            val bleed = !ruler && !annotated && shot.bitmap.height > shot.bitmap.width
            val spacing = if (bleed) -SenkoRadius.sheet else SenkoSpace.s0
            Column(Modifier.fillMaxSize(), verticalArrangement = Arrangement.spacedBy(spacing)) {
                Preview(Modifier.weight(1f).fillMaxWidth(), underPanel = bleed)
                Tray(Modifier.fillMaxWidth().heightIn(max = this@BoxWithConstraints.maxHeight * fraction), true)
            }
        }
    }
    if (editing) CameraEditSheet(stringResource(R.string.camera_question), question, "camera.question",
        dismiss = { editing = false }, save = { ask(it); editing = false })
}

@Composable private fun Note(value: String) {
    Text(value, style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
}

@Composable
private fun CameraEditSheet(label: String, value: String, tag: String, dismiss: () -> Unit, save: (String) -> Unit) {
    var draft by remember { mutableStateOf(value) }
    SenkoSheetScaffold(label, "$tag.close", dismiss, footer = {
        SenkoActionButton(stringResource(R.string.camera_save_edit), Icons.Outlined.Check, { save(draft) },
            fillWidth = true, modifier = Modifier.testTag("$tag.save"))
    }) {
        SenkoField(label, draft, { draft = it }, singleLine = false, showsLabel = false,
            minLines = 3, maxLines = 9, testTag = tag)
        if (tag == "camera.recognizedText") Note(stringResource(R.string.camera_text_note))
    }
}

@OptIn(ExperimentalLayoutApi::class)
@Composable
internal fun CameraAskReview(label: String?, question: String, setQuestion: (String) -> Unit, expanded: Boolean) {
    if (WindowInsets.ime.getBottom(LocalDensity.current) == 0) Text(stringResource(R.string.camera_ask_senko), style = MaterialTheme.typography.titleLarge)
    val prompt = stringResource(R.string.camera_ask_placeholder)
    SenkoField(prompt, question, setQuestion, placeholder = prompt, showsLabel = false, singleLine = false,
        maxLines = 4, testTag = "camera.question", trailing = {
            if (question.isNotEmpty()) SenkoCircleButton(Icons.Outlined.Close, stringResource(R.string.camera_clear), { setQuestion("") })
            else SenkoMark(modifier = Modifier.padding(horizontal = SenkoControl.Field.paddingHorizontal))
        })
    val suggestions = listOfNotNull(label?.let { stringResource(R.string.camera_suggest_label, it) }) + listOf(
        stringResource(R.string.camera_suggest_what), stringResource(R.string.camera_suggest_use),
        stringResource(R.string.camera_suggest_wrong), stringResource(R.string.camera_suggest_where))
    val chips: @Composable () -> Unit = {
        suggestions.forEach { text ->
            SenkoChip(text, null, question == text, { setQuestion(if (question == text) "" else text) }, value = true)
        }
    }
    if (expanded) Column { chips() }
    else Row(Modifier.horizontalScroll(rememberScrollState()), horizontalArrangement = Arrangement.spacedBy(SenkoSpace.s8)) { chips() }
}

@Composable
internal fun CameraTextReview(
    translating: Boolean, reading: Boolean, message: Int?, text: String,
    translation: String?, source: String?, language: String, targets: List<String>,
    selectLanguage: (String) -> Unit, onCustomLanguage: (String) -> Unit,
    original: Boolean, toggle: () -> Unit, copied: String?, copy: (String) -> Unit,
    expanded: Boolean, expand: () -> Unit, edit: (String) -> Unit,
) {
    var menu by remember { mutableStateOf(false) }
    var editing by remember { mutableStateOf(false) }
    var custom by remember { mutableStateOf(false) }
    val translated = translation?.takeIf { translating && it.isNotBlank() }
    val shown = if (original || translated == null) text else translated
    val showingText = original || translated == null
    val title = stringResource(R.string.camera_text)
    Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
        if (translating) {
            Box(Modifier.weight(1f)) {
                val from = source?.takeIf { translated != null }?.let { CameraLiveTranslator.displayName(it) }
                val target = language.ifBlank { stringResource(R.string.camera_language) }
                Row(Modifier.heightIn(min = SenkoControl.hitArea).testTag("camera.translationLanguage")
                    .clickable(role = Role.Button) { menu = true }, verticalAlignment = Alignment.CenterVertically) {
                    Text(listOfNotNull(from, target).joinToString(" → "), Modifier.weight(1f, fill = false),
                        style = MaterialTheme.typography.titleMedium)
                    Icon(Icons.Outlined.ExpandMore, stringResource(R.string.camera_language), tint = MaterialTheme.colorScheme.primary)
                }
                SenkoMenu(menu, { menu = false }) {
                    SenkoMenuItem(stringResource(R.string.camera_other_language), { menu = false; custom = true }, icon = Icons.Outlined.Edit)
                    targets.forEach { tag ->
                        val name = CameraLiveTranslator.displayName(tag)
                        SenkoMenuItem(name, { menu = false; selectLanguage(tag) },
                            selected = language == name, check = SenkoMenuCheck.Trailing)
                    }
                }
            }
        } else Text(title, Modifier.weight(1f), style = MaterialTheme.typography.titleLarge)
        if (showingText) SenkoCircleButton(Icons.Outlined.Edit, stringResource(R.string.camera_edit_text),
            { editing = true }, Modifier.testTag("camera.editText"), enabled = !reading)
        SenkoCircleButton(if (shown == copied) Icons.Outlined.Check else Icons.Outlined.ContentCopy,
            stringResource(if (shown == copied) R.string.camera_copied else if (showingText) R.string.camera_copy_all
                else R.string.camera_copy_all_translated), { copy(shown) }, enabled = !reading && shown.isNotBlank())
    }
    if (reading) {
        SenkoProgressBar()
        Note(stringResource(R.string.camera_reading))
    } else {
        if (shown.isBlank()) Note(stringResource(message ?: R.string.camera_no_text))
        else Text(shown, Modifier.testTag(if (showingText) "camera.source" else "camera.liveTranslation")
            .clickable(role = Role.Button, onClickLabel = stringResource(if (expanded) R.string.camera_collapse else R.string.camera_expand),
                onClick = expand), style = MaterialTheme.typography.bodyLarge, maxLines = if (expanded) Int.MAX_VALUE else 4,
            overflow = androidx.compose.ui.text.style.TextOverflow.Ellipsis)
        if (translated != null) {
            SenkoChip(stringResource(if (original) R.string.camera_show_translation else R.string.camera_show_original),
                if (original) Icons.Outlined.Translate else Icons.Outlined.Visibility, null, toggle)
            if (expanded) {
                Note(if (original) language else stringResource(R.string.camera_original))
                Text(if (original) translated else text, style = MaterialTheme.typography.bodyLarge)
                Note(stringResource(R.string.camera_live_translation_note))
            }
        } else if (translating) Note(stringResource(R.string.camera_translation_in_chat))
        else if (expanded) Note(stringResource(R.string.camera_text_note))
    }
    if (editing) CameraEditSheet(stringResource(R.string.camera_edit_text), text, "camera.recognizedText",
        { editing = false }, { edit(it); editing = false })
    if (custom) CameraEditSheet(stringResource(R.string.camera_language), language, "camera.customLanguage",
        { custom = false }, { onCustomLanguage(it.trim()); custom = false })
}

@Composable
internal fun CameraMeasureReview(
    ruler: CameraARRuler?, metric: Boolean, setMetric: (Boolean) -> Unit,
    count: Int, undo: () -> Unit, reset: () -> Unit, reference: String, setReference: (String) -> Unit,
    unit: String, setUnit: (String) -> Unit, measurement: String?, expanded: Boolean, expand: () -> Unit,
) {
    val value = ruler?.let { CameraARRuler.format(it.lines.sumOf(CameraARRuler::length), metric) }
        ?: measurement?.let { "$it $unit" }
    if (ruler == null) {
        Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
            Text(stringResource(when {
                count < 2 -> R.string.camera_ruler_reference
                count < 4 -> R.string.camera_ruler_object
                else -> R.string.camera_ruler_ready
            }), Modifier.weight(1f), style = MaterialTheme.typography.titleMedium)
            SenkoCircleButton(Icons.AutoMirrored.Outlined.Undo, stringResource(R.string.camera_undo), undo, enabled = count > 0)
            SenkoCircleButton(Icons.Outlined.Refresh, stringResource(R.string.camera_reset), reset, enabled = count > 0)
        }
        Row(horizontalArrangement = Arrangement.spacedBy(SenkoSpace.s8), verticalAlignment = Alignment.CenterVertically) {
            SenkoField(stringResource(R.string.camera_reference), reference, setReference,
                placeholder = stringResource(R.string.camera_reference), showsLabel = false, testTag = "camera.referenceLength",
                modifier = Modifier.weight(1f), textStyle = MaterialTheme.typography.bodyLarge.leftToRight(),
                keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Decimal))
            SenkoSegmented(listOf("mm", "cm", "in").map { it to it }, unit, setUnit, Modifier.weight(1f))
        }
        if (count == 4 && value == null) Note(stringResource(R.string.camera_ruler_invalid))
        if (expanded || count < 4) Note(stringResource(R.string.camera_ruler_note))
    } else {
        Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
            Text(stringResource(R.string.camera_live_ar), Modifier.weight(1f), style = MaterialTheme.typography.titleMedium)
            SenkoSegmented(listOf(true to "cm", false to "in"), metric, setMetric, Modifier.weight(1f))
        }
    }
    if (value != null) {
        Text(value, Modifier.testTag("camera.measurementResult"), style = MaterialTheme.typography.headlineLarge)
        Row(verticalAlignment = Alignment.CenterVertically) {
            Box(Modifier.weight(1f)) {
                Note(stringResource(if ((ruler?.lines?.count { it.size > 1 } ?: 0) > 1)
                    R.string.camera_estimated_total else R.string.camera_estimated_length))
            }
            if (ruler != null) SenkoChip(stringResource(R.string.camera_details), Icons.Outlined.Info, expanded, expand)
        }
    }
    if (expanded && ruler != null) {
        Text(ruler.summary(metric).orEmpty(), style = MaterialTheme.typography.bodyLarge)
        Note(stringResource(R.string.camera_ar_note))
    }
}
