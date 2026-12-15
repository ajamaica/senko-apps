package com.usesenko.app.videos

import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.GraphicEq
import androidx.compose.material.icons.outlined.Movie
import androidx.compose.material.icons.outlined.TextFields
import androidx.compose.material3.MaterialTheme
import androidx.compose.runtime.Composable
import androidx.compose.runtime.ReadOnlyComposable
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.luminance
import androidx.compose.ui.graphics.vector.ImageVector
import org.json.JSONObject

/**
 * The timeline's clip content colours: the only colours the Videos editor adds to SenkoTheme's roles. Dark values are the
 * approved boards'; light values keep the clip-name chip (paper at 72 % over the fill, ink text) above 10:1 and the waveform
 * above 4.5:1 on the audio fill. iOS twin: `VideoClipColors` (VideoClipColors.swift), the same values.
 */
object VideoClipColors {
    /** A clip content colour in the light and the dark theme. */
    data class Tone(val light: Color, val dark: Color) { fun of(dark: Boolean) = if (dark) this.dark else light }

    /** A video clip before its filmstrip arrives (and when its frames can't be read). */
    val VIDEO = Tone(Color(0xFFB9CDD0), Color(0xFF3F5E63))
    /** Title and caption clips (graphic clips), plum. */
    val TITLE = Tone(Color(0xFFD9CCE2), Color(0xFF6B5876))
    /** Audio clips, olive. */
    val AUDIO = Tone(Color(0xFFCDD8B6), Color(0xFF4C5A3A))
    /** The waveform over an audio clip. */
    val WAVEFORM = Tone(Color(0xFF4E5E36), Color(0xFFC9D6A8))

    /** The theme in use is dark (SenkoTheme's paper is dark). */
    private val dark: Boolean @Composable @ReadOnlyComposable get() = MaterialTheme.colorScheme.surface.luminance() < 0.5f

    val video: Color @Composable @ReadOnlyComposable get() = VIDEO.of(dark)
    val title: Color @Composable @ReadOnlyComposable get() = TITLE.of(dark)
    val audio: Color @Composable @ReadOnlyComposable get() = AUDIO.of(dark)
    val waveform: Color @Composable @ReadOnlyComposable get() = WAVEFORM.of(dark)
    /** The name chip's scrim: paper at 72 %. */
    val scrim: Color @Composable @ReadOnlyComposable get() = MaterialTheme.colorScheme.surface.copy(alpha = 0.72f)

    @Composable @ReadOnlyComposable
    fun fill(content: VideoClipContent): Color = when (content) {
        VideoClipContent.VIDEO -> video
        VideoClipContent.TITLE -> title
        VideoClipContent.AUDIO -> audio
    }
}

/** What a clip tile shows: a filmstrip (video, stills and mattes), a flat title fill, or a waveform. */
enum class VideoClipContent {
    VIDEO, TITLE, AUDIO;

    /** The track header's glyph. */
    val icon: ImageVector get() = when (this) {
        VIDEO -> Icons.Outlined.Movie
        TITLE -> Icons.Outlined.TextFields
        AUDIO -> Icons.Outlined.GraphicEq
    }

    companion object {
        /** [itemType] is the clip's project item type (`type` in the project's bins: "Movie", "Audio", "Graphic"…), null when
         *  it isn't listed. A clip on an audio track, or of audio-only media, is audio; a graphic clip, or a clip with a text
         *  layer, is a title; the rest (movies, stills, mattes) draw a filmstrip. */
        fun of(clip: JSONObject, audioTrack: Boolean, itemType: String?): VideoClipContent = when {
            audioTrack || itemType == "Audio" -> AUDIO // l10n-ok: an engine type
            itemType == "Graphic" || clip.hasTextLayer() -> TITLE // l10n-ok: an engine type
            else -> VIDEO
        }
    }
}
