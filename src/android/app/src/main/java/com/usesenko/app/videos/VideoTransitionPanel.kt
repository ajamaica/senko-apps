package com.usesenko.app.videos

import com.usesenko.app.ui.theme.SenkoIconSize
import com.usesenko.app.ui.theme.SenkoOpacity
import com.usesenko.app.ui.theme.SenkoBorder
import com.usesenko.app.ui.theme.SenkoSpace
import com.usesenko.app.ui.theme.SenkoRadius
import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.clickable
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.outlined.RotateLeft
import androidx.compose.material.icons.automirrored.outlined.RotateRight
import androidx.compose.material.icons.filled.Circle
import androidx.compose.material.icons.outlined.*
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableDoubleStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.style.Hyphens
import androidx.compose.ui.text.style.LineBreak
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import com.usesenko.app.R
import org.json.JSONObject
import kotlin.math.roundToLong

/**
 * A transition type's icon: one per FilmCraft catalog id (`Video Transitions` folders), different from every other id in
 * its folder; the folder's for an id FilmCraft adds later, then the fallback. The table is
 * src/shared/videos/ui/transition-icons.json (iOS reads the same), listed in docs/design/videos-ios/icons.md; the JVM test
 * VideoTimelineTest checks this mirror against it. Shared by the timeline chips and the panel's type grid.
 * iOS twin: `VideoTransitionStyle` (VideoTransitionPanel.swift).
 */
internal object VideoTransitionStyle {
    val byId: Map<String, ImageVector> = mapOf(
        "block_motion" to Icons.Outlined.GridView,
        "flip_motion" to Icons.Outlined.Flip,
        "fold_motion" to Icons.Outlined.AutoStories,
        "pop_motion" to Icons.Outlined.OpenInFull,
        // direction: absolute (video transition motion on the frame)
        "pull_motion" to Icons.Outlined.FirstPage,
        "spin_motion" to Icons.AutoMirrored.Outlined.RotateRight,
        "spring_motion" to Icons.Outlined.SwapVert,
        "travel_motion" to Icons.Outlined.Flight,
        "additive_dissolve" to Icons.Outlined.AddCircleOutline,
        "blur_dissolve" to Icons.Outlined.BlurOn,
        "burn_alpha" to Icons.Outlined.LocalFireDepartment,
        "cross_dissolve" to Icons.Outlined.Contrast,
        "dip_to_black" to Icons.Filled.Circle,
        "dip_to_color" to Icons.Outlined.Palette,
        "dip_to_white" to Icons.Outlined.RadioButtonUnchecked,
        "film_dissolve" to Icons.Outlined.Movie,
        "luma_fade" to Icons.Outlined.Brightness6,
        "morph_cut" to Icons.Outlined.Face,
        "mosaic_transition" to Icons.Outlined.GridOn,
        "chaos" to Icons.Outlined.Tornado,
        "earthquake" to Icons.Outlined.Vibration,
        "flicker" to Icons.Outlined.Lightbulb,
        "glass" to Icons.Outlined.Diamond,
        "glitch" to Icons.Outlined.ElectricBolt,
        "grunge" to Icons.Outlined.Gesture,
        "kaleidoscope" to Icons.Outlined.Hexagon,
        "liquid_distortion" to Icons.Outlined.WaterDrop,
        "tv_power" to Icons.Outlined.Tv,
        "vhs_damage" to Icons.Outlined.Voicemail,
        "vr_chroma_leaks" to Icons.Outlined.InvertColors,
        "vr_gradient_wipe" to Icons.Outlined.Gradient,
        "vr_iris_wipe" to Icons.Outlined.Camera,
        "vr_light_leaks" to Icons.Outlined.WbTwilight,
        "vr_light_rays" to Icons.Outlined.WbSunny,
        "vr_mobius_zoom" to Icons.Outlined.AllInclusive,
        "vr_random_blocks" to Icons.Outlined.GridOn,
        "vr_spherical_blur" to Icons.Outlined.Public,
        "burn_chroma" to Icons.Outlined.Whatshot,
        "chroma_leak" to Icons.Outlined.Opacity,
        "cross_zoom" to Icons.Outlined.ZoomOutMap,
        "directional_blur_transition" to Icons.Outlined.Air,
        "flare" to Icons.Outlined.Flare,
        "flash" to Icons.Outlined.FlashOn,
        "glow" to Icons.Outlined.Highlight,
        "lens_blur" to Icons.Outlined.Camera,
        "light_leak" to Icons.Outlined.WbTwilight,
        "light_sweep" to Icons.Outlined.Fluorescent,
        "phosphor" to Icons.Outlined.Grain,
        "radial_blur" to Icons.Outlined.BlurCircular,
        "ray" to Icons.Outlined.FlashlightOn,
        "solarize" to Icons.Outlined.LightMode,
        "stripe" to Icons.Outlined.Reorder,
        "zoom_blur" to Icons.Outlined.ZoomIn,
        "roll_3d" to Icons.Outlined._3dRotation,
        "film_roll" to Icons.Outlined.Theaters,
        "push" to Icons.Outlined.Start,
        "roll" to Icons.Outlined.ViewDay,
        "slide" to Icons.Outlined.Slideshow,
        "split" to Icons.Outlined.VerticalSplit,
        "stretch" to Icons.Outlined.Expand,
        "whip" to Icons.Outlined.Air,
        "motion_camera" to Icons.Outlined.Videocam,
        "motion_tween" to Icons.Outlined.Timeline,
        "shape_dissolve" to Icons.Outlined.Category,
        "shape_flow" to Icons.Outlined.Waves,
        "text_animator" to Icons.Outlined.Abc,
        "typewriter" to Icons.Outlined.Keyboard,
        "spin_3d" to Icons.Outlined._3dRotation,
        "spinback_3d" to Icons.AutoMirrored.Outlined.RotateLeft,
        "frame" to Icons.Outlined.CropFree,
        "louver" to Icons.Outlined.Blinds,
        "mirror_transition" to Icons.Outlined.Flip,
        "page_peel" to Icons.Outlined.Description,
        "slice" to Icons.Outlined.ContentCut,
        "wave" to Icons.Outlined.Waves,
        "clock_wipe" to Icons.Outlined.Schedule,
        "linear_wipe" to Icons.Outlined.VerticalSplit,
        "neon_wipe" to Icons.Outlined.Lightbulb,
        "panel_wipe" to Icons.Outlined.ViewColumn,
        "plateau_wipe" to Icons.Outlined.BarChart,
        "radial_wipe" to Icons.Outlined.DataUsage,
        "soft_wipe" to Icons.Outlined.Cloud,
        "star_wipe" to Icons.Outlined.StarOutline,
        "stretch_wipe" to Icons.Outlined.SwapHoriz,
    )
    val byFolder: Map<String, ImageVector> = mapOf(
        "Animation" to Icons.Outlined.SwapHorizontalCircle, // l10n-ok: a FilmCraft folder id
        "Dissolve" to Icons.Outlined.Gradient, // l10n-ok: a FilmCraft folder id
        "Grunge & Distort" to Icons.Outlined.BrokenImage, // l10n-ok: a FilmCraft folder id
        "Immersive Video" to Icons.Outlined.Vrpano, // l10n-ok: a FilmCraft folder id
        "Lights & Blurs" to Icons.Outlined.BlurOn, // l10n-ok: a FilmCraft folder id
        "Slide" to Icons.Outlined.ViewCarousel, // l10n-ok: a FilmCraft folder id
        "Smart Tools" to Icons.Outlined.Psychology, // l10n-ok: a FilmCraft folder id
        "Text" to Icons.Outlined.TextFields, // l10n-ok: a FilmCraft folder id
        "Transformers" to Icons.Outlined.ViewInAr, // l10n-ok: a FilmCraft folder id
        "Wipe" to Icons.Outlined.VerticalSplit, // l10n-ok: a FilmCraft folder id
    )
    val fallback: ImageVector = Icons.Outlined.Layers

    fun icon(id: String, folder: String): ImageVector = byId[id] ?: byFolder[folder] ?: fallback
}

/**
 * The Transition panel (in the form host, as [VideoTimelineModel.panelCommand]): the transition's length, Remove, and its
 * type. Each control writes one command (one undo step): the duration slider `sequence.setTransition {frames}` on release;
 * Remove `sequence.removeTransition`; a type re-applies the cut with that type at the same length
 * ([VideoTimelineModel.setTransitionType]). The panel follows its cut, so it stays on the transition a type change
 * replaced, and closes when the cut has none (Remove, an Undo). Tags `videos.panel.transition.*`.
 * iOS twin: VideoTransitionPanel.swift.
 */
@Composable
internal fun VideoTransitionPanel(model: VideosModel, dismiss: () -> Unit) {
    val timeline = model.timeline
    val target = timeline.panelTarget
    val current = target?.let { timeline.transition(it) }
    val tpf = model.ticksPerFrame.coerceAtLeast(1)
    // Seeded from the transition's length, so the first frame never shows a placeholder.
    var frames by remember(current?.optLong("id")) { mutableDoubleStateOf(((current?.optLong("duration") ?: (24 * tpf)) / tpf).toDouble()) }
    val revision = model.snapshot.opt("revision")?.toString()
    // Reads the length after any edit (here or elsewhere); a transition that went away closes the panel.
    LaunchedEffect(revision, target) {
        if (current == null) {
            if (timeline.panelOpen && model.snapshot.has("sequence")) dismiss()
            return@LaunchedEffect
        }
        frames = (current.optLong("duration") / tpf).toDouble()
    }
    VideoFormScaffold(VideoTransitionStyle.fallback, stringResource(R.string.videos_timeline_transition), "", VideoTransitionStyle.fallback, false, null, dismiss) {
        if (target == null || current == null) return@VideoFormScaffold
        val id = current.optLong("id")
        val top = timeline.maxFrames(target)
        val resources = LocalContext.current.resources
        Column(Modifier.testTag("videos.panel.transition"), verticalArrangement = Arrangement.spacedBy(12.dp)) {
            VideoFormSection {
                // Two frames or less of room: nothing to choose. The slider never goes past the shorter clip it joins.
                val range = 2.0..maxOf(3L, top).toDouble()
                VideoSliderControl(stringResource(R.string.videos_label_duration), frames, range, 1.0, tag = "videos.panel.transition.duration", limit = range,
                    format = { resources.getQuantityString(R.plurals.videos_frames_count, it.roundToLong().toInt(), it.roundToLong()) },
                    enabled = top >= 3, onCommit = { timeline.setTransitionFrames(id, minOf(top, it.roundToLong())) }) { frames = it }
                val error = MaterialTheme.colorScheme.error
                Row(Modifier.fillMaxWidth().heightIn(min = 48.dp).clickable(role = Role.Button) { timeline.removeTransition(id) }.testTag("videos.panel.transition.remove"),
                    verticalAlignment = Alignment.CenterVertically) {
                    Icon(Icons.Outlined.Delete, null, tint = error); Spacer(Modifier.width(16.dp))
                    Text(stringResource(R.string.videos_timeline_remove_transition), color = error)
                }
            }
            for ((folder, types) in transitionGroups(model)) {
                VideoFormSection(header = transitionFolderTitle(folder)) {
                    TypeGrid(types, current.optString("effect")) { effect -> timeline.setTransitionType(target, effect) }
                }
            }
        }
    }
}

/** The transition folders' headers (transition-icons.json `folders`), each its own string (iOS: the context key
 *  "Dissolve (transition folder)"), so a folder never takes an effect name's or a blend mode's word. Checked by
 *  office_strings.py (check_videos_folders). */
private val transitionFolderNames = mapOf(
    "Animation" to R.string.videos_folder_animation, // l10n-ok: a FilmCraft folder id
    "Dissolve" to R.string.videos_folder_dissolve, // l10n-ok: a FilmCraft folder id
    "Grunge & Distort" to R.string.videos_folder_grunge_distort, // l10n-ok: a FilmCraft folder id
    "Immersive Video" to R.string.videos_folder_immersive_video, // l10n-ok: a FilmCraft folder id
    "Lights & Blurs" to R.string.videos_folder_lights_blurs, // l10n-ok: a FilmCraft folder id
    "Slide" to R.string.videos_folder_slide, // l10n-ok: a FilmCraft folder id
    "Smart Tools" to R.string.videos_folder_smart_tools, // l10n-ok: a FilmCraft folder id
    "Text" to R.string.videos_folder_text, // l10n-ok: a FilmCraft folder id
    "Transformers" to R.string.videos_folder_transformers, // l10n-ok: a FilmCraft folder id
    "Wipe" to R.string.videos_folder_wipe, // l10n-ok: a FilmCraft folder id
)

/** A folder's header in the app's language; a folder FilmCraft adds later shows its English name, never another key. */
@Composable
internal fun transitionFolderTitle(folder: String): String = transitionFolderNames[folder]?.let { stringResource(it) } ?: folder

/** The types the Effects panel lists (the `Video Transitions` folders, not the legacy ones), grouped by folder in the
 *  engine's order, by localized name within each. */
@Composable
private fun transitionGroups(model: VideosModel): List<Pair<String, List<Pair<JSONObject, String>>>> {
    val order = mutableListOf<String>()
    val types = mutableMapOf<String, MutableList<Pair<JSONObject, String>>>()
    for (effect in model.snapshot.optJSONArray("effects").objects()) {
        if (effect.optString("kind") != "VideoTransition" || effect.optJSONArray("category")?.optString(0) != "Video Transitions") continue // l10n-ok: engine ids
        val folder = effect.optString("folder")
        if (folder !in types) order += folder
        types.getOrPut(folder) { mutableListOf() } += effect to videoEffectText(effect.optString("name").ifEmpty { effect.optString("id") }, VideoEffectRole.NAME)
    }
    val collator = java.text.Collator.getInstance()
    return order.map { folder -> folder to types.getValue(folder).sortedWith { a, b -> collator.compare(a.second, b.second) } }
}

/** The type tiles: the type's icon over its name, ember with a 12 % ember fill for the current one; at least 92 dp wide. */
@OptIn(ExperimentalLayoutApi::class)
@Composable
private fun TypeGrid(types: List<Pair<JSONObject, String>>, current: String, choose: (String) -> Unit) {
    BoxWithConstraints(Modifier.fillMaxWidth().padding(vertical = 6.dp)) {
        val columns = maxOf(1, ((maxWidth.value + 8f) / (92f + 8f)).toInt())
        // Half a dp under the share, so rounding never wraps the last tile of a row.
        val tile = (maxWidth - 8.dp * (columns - 1)) / columns - 0.5.dp
        FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalArrangement = Arrangement.spacedBy(8.dp), maxItemsInEachRow = columns) {
            for ((type, name) in types) {
                val id = type.optString("id")
                val on = id == current
                val ember = MaterialTheme.colorScheme.primary
                val tint = if (on) ember else MaterialTheme.colorScheme.onSurface
                Surface(onClick = { if (!on) choose(id) }, shape = RoundedCornerShape(SenkoRadius.md),
                    color = if (on) ember.copy(alpha = SenkoOpacity.toneFill) else MaterialTheme.colorScheme.surfaceContainerHigh,
                    border = BorderStroke(if (on) SenkoBorder.strong else SenkoBorder.hairline, if (on) ember else MaterialTheme.colorScheme.outlineVariant),
                    modifier = Modifier.width(tile).heightIn(min = 68.dp).semantics { selected = on }.testTag("videos.panel.transition.type.$id")) {
                    Column(Modifier.padding(4.dp), horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(4.dp, Alignment.CenterVertically)) {
                        Icon(VideoTransitionStyle.icon(id, type.optString("folder")), null, Modifier.size(SenkoIconSize.large).padding(top = SenkoSpace.s2), tint = tint)
                        // Long one-word names (German "Blockbewegung") break at a syllable with a hyphen, not mid-word.
                        Text(name, style = MaterialTheme.typography.labelMedium.copy(hyphens = Hyphens.Auto, lineBreak = LineBreak.Paragraph), color = tint, maxLines = 2, overflow = TextOverflow.Ellipsis, textAlign = TextAlign.Center)
                    }
                }
            }
        }
    }
}
