package com.usesenko.app.videos

import androidx.annotation.StringRes
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.outlined.VolumeUp
import androidx.compose.material.icons.outlined.*
import androidx.compose.ui.graphics.vector.ImageVector
import com.usesenko.app.R
import com.usesenko.app.videos.VideoParamControl.*

// Mirrors src/shared/videos/ui/command-labels.json (VideoCommandLabelsTest.tableMatchesSharedJson keeps them equal).
// Titles, labels and choices are string resources (values/strings_videos.xml, `videos_label_*`). iOS twin:
// src/ios/Videos/UI/VideoCommandLabels.swift.

/** How a curated command's parameter is edited. */
enum class VideoParamControl {
    /** A slider row: label, ember track, the value and its unit (tap the value to type one). */
    SLIDER,
    /** Office swatches, the eyedropper (samples the paused preview) and Custom…. */
    SWATCH,
    TOGGLE,
    /** One menu style for every choice. */
    MENU,
    /** An exact frame or time: a timecode field with frame steppers. */
    TIMECODE,
    TEXT,
    /** Filled by the form (the selection, the playhead, a default) or left out. */
    HIDDEN,
}

/**
 * One parameter's label and control. [choices]: engine value to label, in the table's order. [choicesFrom]: where the
 * rest of a menu's choices come from (`mixer.strips`, `mixer.submixes`, `effects`, `fonts`, `fonts.styles`). [bound]:
 * `frame` / `source`, a slider whose maximum is the sequence frame's or the clip source's width (x, w) or height (y, h).
 */
data class VideoParamLabel(
    @StringRes val label: Int, val control: VideoParamControl, val min: Float?, val max: Float?, val step: Float?, val unit: String?,
    val choices: Map<String, Int>, val choicesFrom: String? = null, val bound: String? = null,
)

/** One curated command: its title, panel icon and parameters (in the table's order). */
data class VideoCommandLabel(@StringRes val title: Int, val icon: ImageVector, val params: Map<String, VideoParamLabel>)

object VideoCommandLabels {
    private fun c(id: String, @StringRes title: Int, icon: ImageVector, vararg params: Pair<String, VideoParamLabel>) =
        id to VideoCommandLabel(title, icon, linkedMapOf(*params))
    private fun p(name: String, @StringRes label: Int, control: VideoParamControl, min: Float? = null, max: Float? = null, step: Float? = null,
                  unit: String? = null, choices: Map<String, Int> = emptyMap(), choicesFrom: String? = null, bound: String? = null) =
        name to VideoParamLabel(label, control, min, max, step, unit, choices, choicesFrom, bound)

    /** Every curated command by id, in the table's order. */
    val table: Map<String, VideoCommandLabel> = linkedMapOf(
        c("file.newColorMatte", R.string.videos_label_color_clip, Icons.Outlined.Palette,
            p("color", R.string.videos_label_color, SWATCH),
            p("seconds", R.string.videos_label_duration, SLIDER, min = 0.5f, max = 60.0f, step = 0.5f, unit = "s"),
        ),
        c("clip.audioGain", R.string.videos_label_audio_gain, Icons.AutoMirrored.Outlined.VolumeUp,
            p("clips", R.string.videos_label_clips, HIDDEN),
            p("mode", R.string.videos_label_mode, MENU, choices = linkedMapOf("set" to R.string.videos_label_set, "adjust" to R.string.videos_label_adjust, "normalizeMax" to R.string.videos_label_normalize_peak, "normalizeAll" to R.string.videos_label_normalize_all)),
            p("db", R.string.videos_label_gain, SLIDER, min = -96.0f, max = 15.0f, step = 0.5f, unit = "dB"),
            p("relative", R.string.videos_label_relative, HIDDEN),
        ),
        c("effects.apply", R.string.videos_label_add_effect, Icons.Outlined.Filter,
            p("clips", R.string.videos_label_clips, HIDDEN),
            p("effect", R.string.videos_label_effect, MENU, choicesFrom = "effects"),
        ),
        c("clip.scaleToFrameSize", R.string.videos_label_fit_to_frame, Icons.Outlined.FitScreen,
        ),
        c("sequence.addEdit", R.string.videos_label_split_at_playhead, Icons.Outlined.ContentCut,
            p("time", R.string.videos_label_time, HIDDEN),
        ),
        c("edit.clear", R.string.videos_label_delete_clip, Icons.Outlined.Delete,
            p("clips", R.string.videos_label_clips, HIDDEN),
        ),
        c("masks.add", R.string.videos_label_create_mask, Icons.Outlined.PanoramaFishEye,
            p("clip", R.string.videos_label_clip, HIDDEN),
            p("effect", R.string.videos_label_effect, HIDDEN),
            p("shape", R.string.videos_label_shape, MENU, choices = linkedMapOf("ellipse" to R.string.videos_label_ellipse, "polygon" to R.string.videos_label_polygon, "rectangle" to R.string.videos_label_rectangle, "bezier" to R.string.videos_label_bezier)),
            p("path", R.string.videos_label_path, HIDDEN),
            p("center", R.string.videos_label_center, SLIDER, min = 0.0f, step = 1.0f, unit = "px", bound = "source"),
            p("size", R.string.videos_label_size, SLIDER, min = 0.0f, step = 1.0f, unit = "px", bound = "source"),
            p("cornerRadius", R.string.videos_label_corner_radius, HIDDEN),
        ),
        c("masks.set", R.string.videos_label_mask_controls, Icons.Outlined.Tonality,
            p("clip", R.string.videos_label_clip, HIDDEN),
            p("effect", R.string.videos_label_effect, HIDDEN),
            p("mask", R.string.videos_label_mask, HIDDEN),
            p("name", R.string.videos_label_name, TEXT),
            p("inverted", R.string.videos_label_inverted, TOGGLE),
            p("mode", R.string.videos_label_mode, MENU, choices = linkedMapOf("none" to R.string.videos_label_none, "add" to R.string.videos_label_add, "subtract" to R.string.videos_label_subtract, "intersect" to R.string.videos_label_intersect, "lighten" to R.string.videos_label_lighten, "darken" to R.string.videos_label_darken, "difference" to R.string.videos_label_difference)),
            p("trackMethod", R.string.videos_label_tracking, MENU, choices = linkedMapOf("position" to R.string.videos_label_position, "positionRotation" to R.string.videos_label_position_and_rotation, "positionScaleRotation" to R.string.videos_label_position_scale_and_rotation)),
            p("feather", R.string.videos_label_feather, SLIDER, min = 0.0f, max = 500.0f, step = 1.0f, unit = "px"),
            p("opacity", R.string.videos_label_opacity, SLIDER, min = 0.0f, max = 100.0f, step = 1.0f, unit = "%"),
            p("expansion", R.string.videos_label_expansion, SLIDER, min = -500.0f, max = 500.0f, step = 1.0f, unit = "px"),
            p("path", R.string.videos_label_path, HIDDEN),
            p("time", R.string.videos_label_time, HIDDEN),
            p("merge", R.string.videos_label_merge, HIDDEN),
        ),
        c("mixer.setStrip", R.string.videos_label_audio_mixer, Icons.Outlined.GraphicEq,
            p("strip", R.string.videos_label_track, MENU, choicesFrom = "mixer.strips"),
            p("name", R.string.videos_label_name, HIDDEN),
            p("volumeDb", R.string.videos_label_volume, SLIDER, min = -96.0f, max = 15.0f, step = 0.5f, unit = "dB"),
            p("pan", R.string.videos_label_pan, SLIDER, min = -100.0f, max = 100.0f, step = 1.0f),
            p("muted", R.string.videos_label_mute, TOGGLE),
            p("solo", R.string.videos_label_solo, TOGGLE),
            p("recordArm", R.string.videos_label_record, HIDDEN),
            p("soloSafe", R.string.videos_label_solo_safe, HIDDEN),
            p("mode", R.string.videos_label_automation, MENU, choices = linkedMapOf("Off" to R.string.videos_label_off, "Read" to R.string.videos_label_read, "Latch" to R.string.videos_label_latch, "Touch" to R.string.videos_label_touch, "Write" to R.string.videos_label_write)), // l10n-ok: engine values
            p("output", R.string.videos_label_output, MENU, choices = linkedMapOf("Mix" to R.string.videos_label_mix), choicesFrom = "mixer.submixes"), // l10n-ok: engine values
            p("inputMap", R.string.videos_label_input, HIDDEN),
            p("channels", R.string.videos_label_channels, HIDDEN),
        ),
        c("timeline.trim", R.string.videos_label_trim, Icons.Outlined.Straighten,
            p("clip", R.string.videos_label_clip, HIDDEN),
            p("edge", R.string.videos_label_edge, MENU, choices = linkedMapOf("in" to R.string.videos_label_start, "out" to R.string.videos_label_end)),
            p("mode", R.string.videos_label_mode, MENU, choices = linkedMapOf("regular" to R.string.videos_label_trim, "ripple" to R.string.videos_label_ripple_trim)),
            p("delta", R.string.videos_label_trim_by, TIMECODE),
        ),
        c("timeline.move", R.string.videos_label_move, Icons.Outlined.SwapHoriz,
            p("moves", R.string.videos_label_start, TIMECODE),
            p("insert", R.string.videos_label_insert_and_shift_clips, TOGGLE),
            p("linked", R.string.videos_label_move_linked_clips, TOGGLE),
            p("copy", R.string.videos_label_copy, HIDDEN),
        ),
        c("sequence.settings", R.string.videos_label_project_settings, Icons.Outlined.Settings,
            p("width", R.string.videos_label_width, HIDDEN),
            p("height", R.string.videos_label_height, HIDDEN),
            p("fps", R.string.videos_label_frame_rate, HIDDEN),
            p("name", R.string.videos_label_name, HIDDEN),
            p("sampleRate", R.string.videos_label_sample_rate, HIDDEN),
            p("mix", R.string.videos_label_audio_channels, HIDDEN),
            p("dropFrame", R.string.videos_label_drop_frame, HIDDEN),
            p("maxRenderQuality", R.string.videos_label_maximum_render_quality, HIDDEN),
            p("workingSpace", R.string.videos_label_working_space, MENU, choices = linkedMapOf("rec709" to R.string.videos_label_rec_709_sdr, "rec2100-pq" to R.string.videos_label_rec_2100_pq_hdr, "rec2100-hlg" to R.string.videos_label_rec_2100_hlg_hdr)),
            p("wideGamut", R.string.videos_label_wide_gamut, HIDDEN),
            p("autoToneMap", R.string.videos_label_auto_tone_map, HIDDEN),
            p("scaleMotion", R.string.videos_label_scale_motion, HIDDEN),
        ),
    )

    fun param(command: String, name: String): VideoParamLabel? = table[command]?.params?.get(name)
}
