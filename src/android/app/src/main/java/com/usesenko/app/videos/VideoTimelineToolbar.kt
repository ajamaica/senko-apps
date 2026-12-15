package com.usesenko.app.videos

import com.usesenko.app.ui.components.SenkoIconTone
import com.usesenko.app.ui.components.SenkoSliderRow
import com.usesenko.app.ui.components.SenkoIconButton
import com.usesenko.app.ui.components.SenkoActionSize
import com.usesenko.app.ui.components.SenkoActionKind
import com.usesenko.app.ui.components.SenkoActionButton
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.rememberScrollState
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.Add
import androidx.compose.material.icons.outlined.FitScreen
import androidx.compose.material.icons.outlined.SwapHoriz
import androidx.compose.material.icons.outlined.ZoomIn
import androidx.compose.material.icons.outlined.ZoomOut
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.MaterialTheme
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.Density
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import com.usesenko.app.BuildConfig
import com.usesenko.app.R
import com.usesenko.app.ui.editor.EditorTip
import org.json.JSONObject
import kotlin.math.ln
import kotlin.math.max
import kotlin.math.min
import kotlin.math.pow

/**
 * The timeline toolbar's pure rules: where the clip actions go and when they are live, "+ Media"'s look, when adding media
 * waits, and the zoom slider's scale. iOS twin: `VideoTimelineToolbarRules` (VideoTimelineToolbar.swift).
 */
internal object VideoTimelineToolbarRules {
    /** The toolbar row's height (dp); a hairline sits under it. */
    const val HEIGHT_DP = 48f
    /** Text in the toolbar stops growing here, so the row keeps its 48 dp and its targets (as the viewer bar). */
    const val TEXT_SCALE_CAP = 1.3f
    /**
     * Landscape shows the clip actions on the toolbar and drops its context bar: its Clip list (the rail's Clip) has Speed,
     * the context bar's last action no other landscape place had, besides Trim, Volume and Ask Senko; Effects is on the
     * rail. Phones and tabletop keep the context bar above the tool strip.
     */
    const val LANDSCAPE_CLIP_ACTIONS = true

    /** The selected clip's actions on the toolbar, in this order (where no context bar shows them). */
    val clipActions: List<VideoContextAction> = listOf(VideoContextAction.Split, VideoContextAction.Duplicate, VideoContextAction.Delete)
    /** The toolbar carries [clipActions] in [mode]: wide always (its context bar is gone), landscape behind its flag. */
    fun clipActions(mode: VideosLayoutMode): Boolean = mode == VideosLayoutMode.WIDE || (mode == VideosLayoutMode.LANDSCAPE && LANDSCAPE_CLIP_ACTIONS)
    /** The context bar sits at the timeline panel's top: landscape while its toolbar does not take the clip actions (never,
     *  since [LANDSCAPE_CLIP_ACTIONS]). Phones and tabletop keep it above the tool strip; wide has none. */
    fun contextBarInPanel(mode: VideosLayoutMode): Boolean = mode == VideosLayoutMode.LANDSCAPE && !LANDSCAPE_CLIP_ACTIONS
    /** The clip actions are live with a clip selected, nothing locking the clips (a form, Ask Senko holding the editor) and
     *  no work running; each still asks the model whether it applies now (Split needs the playhead inside the clip). */
    fun clipActionsEnabled(selected: Boolean, locked: Boolean, busy: Boolean): Boolean = selected && !locked && !busy

    enum class PillStyle { FILLED, QUIET }
    /** "+ Media": filled ember on an empty timeline, quiet (raised, ember text) once it has a clip. */
    fun pillStyle(empty: Boolean): PillStyle = if (empty) PillStyle.FILLED else PillStyle.QUIET
    /** No track holds a clip. */
    fun empty(tracks: List<JSONObject>): Boolean = tracks.all { it.optJSONArray("items").objects().isEmpty() }
    /** Clip selection, trim, move, the chips and adding media wait: a form is open, or Ask Senko holds the editor. */
    fun clipsLocked(editsLocked: Boolean, askHolding: Boolean): Boolean = editsLocked || askHolding
    /** "+ Media", the empty slot and the "+" tile: not while the clips are locked, nor while work runs or records. */
    fun addEnabled(idle: Boolean, locked: Boolean): Boolean = idle && !locked

    private fun log2(value: Double) = ln(value) / ln(2.0)
    /** The zoom slider runs over [VideoTimelineMath.ZOOM_RANGE] on a log scale: each step of 1 doubles the zoom. */
    val SLIDER_RANGE: ClosedFloatingPointRange<Float> =
        log2(VideoTimelineMath.ZOOM_RANGE.start).toFloat()..log2(VideoTimelineMath.ZOOM_RANGE.endInclusive).toFloat()
    private fun clamp(value: Float) = value.coerceIn(SLIDER_RANGE)
    fun sliderValue(zoom: Double): Float = clamp(log2(max(zoom, 1e-9)).toFloat())
    /** The factor that takes the zoom from [from] to the slider's [slider]: it goes through the buttons' zoom path, so the
     *  slider keeps the same anchor (the playhead when in view). */
    fun zoomFactor(slider: Float, from: Double): Double = 2.0.pow(clamp(slider).toDouble()) / max(from, 1e-9)
}

/**
 * The timeline panel's top row, 48 dp with a hairline under it: "+ Media" leading (filled ember while the timeline is
 * empty, quiet once it has clips; it never scrolls away), then with [clipActions] the selected clip's Split, Duplicate and
 * Delete; trailing the ripple toggle, zoom out, the zoom slider ([wide]), zoom in and fit. A row too narrow for all of it
 * scrolls everything after "+ Media" sideways. It mirrors like other chrome; the tracks under it stay left to right.
 * [locked]: the clips wait (a form, Ask Senko); [viewIdle]: the zoom works (not while other work runs or records).
 * It never reads the playhead, so a frame tick does not recompose it (B8). iOS twin: `VideoTimelineToolbar`.
 */
@Composable internal fun VideoTimelineToolbar(model: VideosModel, wide: Boolean, clipActions: Boolean, locked: Boolean, viewIdle: Boolean,
                                              addMedia: () -> Unit, choose: (VideoContextAction) -> Unit, zoomBy: (Double) -> Unit,
                                              modifier: Modifier = Modifier) {
    if (BuildConfig.DEBUG) VideoTimelineProbe.toolbarBuilds++
    val rules = VideoTimelineToolbarRules
    val empty = rules.empty(model.tracks)
    val idle = !model.busy && model.recordingSince == null
    val outer = LocalDensity.current
    // Fixed 48 dp targets: past this size the text stops growing (the icons never do).
    CompositionLocalProvider(LocalDensity provides Density(outer.density, min(outer.fontScale, rules.TEXT_SCALE_CAP))) {
        Column(modifier.fillMaxWidth().testTag("videos.timeline.toolbar")) {
            Row(Modifier.fillMaxWidth().height(rules.HEIGHT_DP.dp).padding(start = 4.dp), verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                MediaPill(rules.pillStyle(empty), rules.addEnabled(idle, locked), addMedia)
                BoxWithConstraints(Modifier.weight(1f)) {
                    val room = maxWidth
                    // Spread over the row when it fits (the clip actions leading, the zoom group trailing); else it scrolls.
                    Row(Modifier.fillMaxWidth().horizontalScroll(rememberScrollState())) {
                        Row(Modifier.widthIn(min = room), verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = if (clipActions) Arrangement.SpaceBetween else Arrangement.End) {
                            if (clipActions) Row(verticalAlignment = Alignment.CenterVertically) {
                                ClipActionButtons(model, locked, choose)
                                Spacer(Modifier.width(8.dp))
                            }
                            ZoomGroup(model, wide, viewIdle, zoomBy)
                        }
                    }
                }
            }
            HorizontalDivider(thickness = Dp.Hairline, color = MaterialTheme.colorScheme.outlineVariant)
        }
    }
}

/**
 * "+ Media": a compact Style action (the plus and "Media", the label in body emphasis as before) in a 48 dp target,
 * primary while the timeline is empty, then secondary with an ember plus and label. TalkBack hears "Add media".
 */
@Composable private fun MediaPill(style: VideoTimelineToolbarRules.PillStyle, enabled: Boolean, onClick: () -> Unit) {
    val label = stringResource(R.string.videos_form_add_media)
    val filled = style == VideoTimelineToolbarRules.PillStyle.FILLED
    EditorTip(label) { tip ->
        SenkoActionButton(stringResource(R.string.videos_tool_media), Icons.Outlined.Add, onClick,
            kind = if (filled) SenkoActionKind.Primary else SenkoActionKind.Secondary, size = SenkoActionSize.Compact, enabled = enabled,
            emberIcon = !filled, emberLabel = !filled, bodyLabel = true, singleLine = true,
            modifier = tip.semantics { contentDescription = label }.testTag("videos.timeline.addMedia"))
    }
}

/** Split, Duplicate and Delete for the selected clip: icon buttons in 48 dp targets, named for TalkBack and in a tooltip;
 *  dimmed with nothing selected, while locked or busy, or when the action doesn't apply now. Delete in the error colour. */
@Composable private fun ClipActionButtons(model: VideosModel, locked: Boolean, choose: (VideoContextAction) -> Unit) {
    if (BuildConfig.DEBUG) VideoTimelineProbe.clipActionBuilds++
    val ref = model.selectedClipRef
    val hasCommand: (String) -> Boolean = { id -> model.commands.objects().any { it.optString("id") == id } }
    for (action in VideoTimelineToolbarRules.clipActions) {
        val enabled = VideoTimelineToolbarRules.clipActionsEnabled(ref != null, locked, model.busy) &&
            ref != null && model.timeline.actionEnabled(action, ref, hasCommand)
        val label = stringResource(action.label)
        // Colour roles as before: a destructive action (Delete) red, the others ink.
        EditorTip(label) { tip ->
            SenkoIconButton(action.icon, label, { choose(action) }, selected = null, enabled = enabled, modifier = tip.testTag("videos.timeline.${action.key}"),
                tone = if (action.isDestructive) SenkoIconTone.Error else SenkoIconTone.Ink)
        }
    }
}

/** Ripple, zoom out, the slider (wide), zoom in, fit: one group, each a 48 dp target. */
@Composable private fun ZoomGroup(model: VideosModel, wide: Boolean, idle: Boolean, zoomBy: (Double) -> Unit) {
    if (BuildConfig.DEBUG) VideoTimelineProbe.zoomGroupBuilds++
    val zoom = model.timelineZoom
    val range = VideoTimelineMath.ZOOM_RANGE
    val timeline = model.timeline
    Row(verticalAlignment = Alignment.CenterVertically) {
        val rippleLabel = stringResource(R.string.videos_label_ripple_trim)
        EditorTip(rippleLabel) { tip ->
            // The toggle form (a checkbox to TalkBack, on or off, as the Material icon toggle was); on draws ember.
            SenkoIconButton(Icons.Outlined.SwapHoriz, rippleLabel, { timeline.ripple = !timeline.ripple }, selected = timeline.ripple,
                modifier = tip.testTag("videos.timeline.ripple"), toggle = true, tone = if (timeline.ripple) SenkoIconTone.Ember else SenkoIconTone.Ink)
        }
        ZoomButton(Icons.Outlined.ZoomOut, stringResource(R.string.videos_form_zoom_out), zoom > range.start && idle, "videos.timeline.zoomOut") { zoomBy(0.5) }
        if (wide) {
            val label = stringResource(R.string.videos_timeline_zoom)
            val value = "${java.text.NumberFormat.getNumberInstance().apply { maximumFractionDigits = 2 }.format(zoom)}×" // l10n-ok: a number and the times sign
            // The bare Style slider, 96 dp wide beside the icon buttons (the bar's layout width), in its 48 dp target.
            EditorTip(label) { tip ->
                SenkoSliderRow(label, VideoTimelineToolbarRules.sliderValue(zoom), { zoomBy(VideoTimelineToolbarRules.zoomFactor(it, model.timelineZoom)) },
                    VideoTimelineToolbarRules.SLIDER_RANGE, value, enabled = idle, modifier = tip.width(96.dp), showsLabel = false,
                    sliderTag = "videos.timeline.zoomSlider")
            }
        }
        ZoomButton(Icons.Outlined.ZoomIn, stringResource(R.string.videos_form_zoom_in), zoom < range.endInclusive && idle, "videos.timeline.zoomIn") { zoomBy(2.0) }
        ZoomButton(Icons.Outlined.FitScreen, stringResource(R.string.videos_form_fit_timeline), zoom != 1.0 && idle, "videos.timeline.fit") { zoomBy(1 / model.timelineZoom) }
    }
}

/** One zoom step: icon only in a 48 dp target, its name spoken and shown as a tooltip. */
// style: exception (Style composition: composes EditorTip and SenkoIconButton; draws no control look of its own)
@Composable private fun ZoomButton(icon: ImageVector, label: String, enabled: Boolean, tag: String, onClick: () -> Unit) {
    EditorTip(label) { tip ->
        SenkoIconButton(icon, label, onClick, selected = null, enabled = enabled, modifier = tip.testTag(tag))
    }
}
