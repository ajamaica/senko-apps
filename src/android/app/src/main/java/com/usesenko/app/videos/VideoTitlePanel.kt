package com.usesenko.app.videos

import com.usesenko.app.ui.theme.SenkoIconSize
import com.usesenko.app.ui.theme.SenkoOpacity
import com.usesenko.app.ui.theme.SenkoControl
import com.usesenko.app.ui.theme.SenkoSpace
import com.usesenko.app.ui.theme.SenkoRadius
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.FormatAlignCenter
import androidx.compose.material.icons.outlined.FormatAlignLeft
import androidx.compose.material.icons.outlined.FormatAlignRight
import androidx.compose.material.icons.outlined.Title
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.focus.focusRequester
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableDoubleStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.focus.onFocusChanged
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.LocalFocusManager
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.dp
import com.usesenko.app.R
import com.usesenko.app.ui.editor.EditorTip
import org.json.JSONArray
import org.json.JSONObject

/** The engine's defaults for a layer that never set them (font names, compared and sent, shown as the font menu shows any
 *  family). */
internal object VideoTitleDefaults {
    const val FONT = "Inter" // l10n-ok: a font family name
    const val STYLE = "Regular" // l10n-ok: a font style name, as the font lists it
    /** The engine's `align` choices (0, 1, 2) as `graphics.set` takes them. */
    val ALIGNMENTS = listOf("left", "center", "right")
}

/**
 * The Title panel (in the form host, beside or under the preview): the selected title layer's text, font and style, size,
 * color (swatches and the eyedropper), alignment, background and the clip's duration. Each control writes one command
 * when it is let go (one undo step): `graphics.set` with one property, or `timeline.trim` for the duration. The text types
 * like the field on the preview (one typing session, one undo step). Tags `videos.panel.title.*`. iOS twin:
 * VideoTitlePanel.swift.
 */
@Composable
internal fun VideoTitlePanel(model: VideosModel, dismiss: () -> Unit) {
    val titles = model.titles
    val target = titles.panelTarget
    val present = target != null && titles.effectIndex(target) != null
    var fonts by remember { mutableStateOf<List<JSONObject>>(emptyList()) }
    var size by remember { mutableDoubleStateOf(100.0) }
    var seconds by remember { mutableDoubleStateOf(5.0) }
    /** The color shown while a pick waits to be written. */
    var color by remember { mutableStateOf<Color?>(null) }
    var backgroundColor by remember { mutableStateOf<Color?>(null) }
    val revision = model.snapshot.opt("revision")?.toString()
    LaunchedEffect(Unit) { fonts = model.titleFonts() }
    // Reads the layer's size and its clip's duration after any edit, here or elsewhere; a layer that went away closes the
    // panel.
    LaunchedEffect(revision, target) {
        if (target == null || !present) {
            if (titles.panelOpen && model.snapshot.has("sequence")) dismiss()
            return@LaunchedEffect
        }
        if (titles.pendingWrite == null) { color = null; backgroundColor = null }
        size = (titles.param(target, "size") as? Number)?.toDouble() ?: 100.0
        seconds = (model.previewTool.snapshotClip(target.clip)?.optLong("durationFrames") ?: 0L).toDouble() / model.nominalFps.coerceAtLeast(1)
    }
    VideoFormScaffold(Icons.Outlined.Title, stringResource(R.string.videos_label_title), "", Icons.Outlined.Title, false, null, dismiss) {
        if (target == null || !present) return@VideoFormScaffold
        Column(Modifier.testTag("videos.panel.title"), verticalArrangement = Arrangement.spacedBy(12.dp)) {
            VideoFormSection {
                TitleTextRow(model, target)
                val font = (titles.param(target, "font") as? String)?.ifEmpty { null } ?: VideoTitleDefaults.FONT
                VideoMenuRow(stringResource(R.string.videos_label_font), fonts.map { it.optString("family") to it.optString("family") }, font, "videos.panel.title.font") {
                    if (it != font) titles.setProp(target, "font", it)
                }
                val style = (titles.param(target, "font_style") as? String)?.ifEmpty { null } ?: VideoTitleDefaults.STYLE
                val styles = fonts.firstOrNull { it.optString("family") == font }?.optJSONArray("styles").let { list ->
                    (0 until (list?.length() ?: 0)).map { i -> list!!.opt(i).let { (it as? JSONObject)?.optString("name") ?: it.toString() } }
                }
                VideoMenuRow(stringResource(R.string.videos_label_style), styles.map { it to it }, style, "videos.panel.title.style") {
                    if (it != style) titles.setProp(target, "font_style", it)
                }
                VideoSliderControl(stringResource(R.string.videos_label_size), size, 8.0..400.0, 1.0, "px", "videos.panel.title.size", limit = 1.0..2000.0,
                    onCommit = { titles.setProp(target, "size", it) }) { size = it }
                // style: exception (Document and canvas content: the title's own text colour, white when it has none)
                VideoColorRow(stringResource(R.string.videos_label_color), color ?: rgba(titles.param(target, "fill_color"), Color.White), model, "videos.panel.title.color") {
                    color = it
                    // Written once the picks stop; Done, Play, Undo and closing the panel write it at once.
                    titles.setPropLater(target, "fill_color", VideoColor.hex(it))
                }
                AlignRow(model, target)
            }
            VideoFormSection {
                val background = titles.param(target, "background") == true
                VideoToggleRow(stringResource(R.string.videos_label_background), background, "videos.panel.title.background") {
                    titles.setProp(target, "background", it)
                }
                if (background) VideoColorRow(stringResource(R.string.videos_label_background_color),
                    // style: exception (Document and canvas content: the title's own background colour, black when it has none)
                    backgroundColor ?: rgba(titles.param(target, "background_color"), Color.Black), model, "videos.panel.title.background.color") {
                    backgroundColor = it
                    titles.setPropLater(target, "background_color", VideoColor.hex(it))
                }
                VideoSliderControl(stringResource(R.string.videos_label_duration), seconds, 0.5..30.0, 0.5, "s", "videos.panel.title.duration", limit = 0.5..3600.0,
                    onCommit = { titles.setDuration(target, it) }) { seconds = it }
            }
        }
    }
    // Closing the panel ends its typing session and writes a change waiting for its debounce (VideosModel's open form,
    // VideoFormOwner); moving between the bottom panel and the inspector, or another inspector tab, ends nothing.
}

/** An RGBA array (0…1) as the snapshot holds a color, else [fallback]. */
private fun rgba(value: Any?, fallback: Color): Color = (value as? JSONArray)?.takeIf { it.length() >= 3 }?.let { VideoColor.color(it) } ?: fallback

/** The layer's text, typed as one session (one undo step) like the field on the preview. */
@Composable
private fun TitleTextRow(model: VideosModel, target: VideoTitleTarget) {
    val titles = model.titles
    val editing = titles.editing
    val text = if (editing != null && editing.target == target) editing.text else titles.text(target)
    val focus = LocalFocusManager.current
    var focused by remember { mutableStateOf(false) }
    // A layout change moves the panel between the bottom panel and the inspector (another tab hides it): the field may lose
    // the keyboard on the way, which keeps the session (and takes the keyboard back); a real leave ends it.
    val moves = rememberVideoFieldFocus(model.editorView)
    val label = stringResource(R.string.videos_label_text)
    Column(Modifier.fillMaxWidth().padding(vertical = 4.dp), verticalArrangement = Arrangement.spacedBy(6.dp)) {
        Text(label, style = MaterialTheme.typography.bodyMedium, color = MaterialTheme.colorScheme.onSurface)
        VideoTextWell(text, { next ->
            if (titles.editing?.target != target) titles.begin(target, titles.text(target), inline = false)
            titles.type(next)
        }, "videos.panel.title.text", Modifier.fillMaxWidth().focusRequester(moves.requester).onFocusChanged { state ->
            // The inline session on this title carries on here; else a new one starts from the text last sent (the same
            // session when it is this title's: a field shown again after a move keeps typing in it).
            if (state.isFocused && !focused) titles.begin(target, titles.text(target), inline = false)
            else if (!state.isFocused && focused) moves.lost {
                if (titles.editing?.inline == false && titles.editing?.target == target) titles.end()
            }
            focused = state.isFocused
        }, label = label, onDone = { titles.end(); focus.clearFocus() })
    }
}

/** Left, centre, right as one segmented row of glyphs (the engine's `align` choice 0, 1, 2). */
@Composable
private fun AlignRow(model: VideosModel, target: VideoTitleTarget) {
    val titles = model.titles
    val choice = (titles.param(target, "align") as? Number)?.toInt() ?: 0
    val current = VideoTitleDefaults.ALIGNMENTS.getOrElse(choice) { "left" }
    val options: List<Triple<String, ImageVector, Int>> = listOf(
        // direction: absolute ("Align left" is the text's physical alignment; slides and titles keep their own direction)
        Triple("left", Icons.Outlined.FormatAlignLeft, R.string.videos_fx_left),
        Triple("center", Icons.Outlined.FormatAlignCenter, R.string.videos_fx_center_alignment),
        Triple("right", Icons.Outlined.FormatAlignRight, R.string.videos_fx_right))
    val ember = MaterialTheme.colorScheme.primary
    Row(Modifier.fillMaxWidth().heightIn(min = SenkoControl.hitArea).testTag("videos.panel.title.align"), verticalAlignment = Alignment.CenterVertically) {
        Text(stringResource(R.string.videos_fx_alignment), Modifier.weight(1f), style = MaterialTheme.typography.bodyMedium, color = MaterialTheme.colorScheme.onSurface)
        Row(Modifier.background(MaterialTheme.colorScheme.surfaceContainerHigh, RoundedCornerShape(SenkoRadius.md)).padding(SenkoSpace.s2), horizontalArrangement = Arrangement.spacedBy(SenkoSpace.s2)) {
            for ((value, icon, label) in options) {
                val name = stringResource(label)
                val on = value == current
                EditorTip(name) { tip ->
                    Row(tip.size(SenkoControl.hitArea).background(if (on) ember.copy(alpha = SenkoOpacity.toneFill) else Color.Transparent, RoundedCornerShape(SenkoRadius.sm))
                        .selectable(on, role = Role.RadioButton) { if (!on) titles.setProp(target, "align", value) }
                        .semantics { contentDescription = name }.testTag("videos.panel.title.align.$value"),
                        horizontalArrangement = Arrangement.Center, verticalAlignment = Alignment.CenterVertically) {
                        Icon(icon, null, Modifier.size(SenkoIconSize.control), tint = if (on) ember else MaterialTheme.colorScheme.onSurfaceVariant)
                    }
                }
            }
        }
    }
}
