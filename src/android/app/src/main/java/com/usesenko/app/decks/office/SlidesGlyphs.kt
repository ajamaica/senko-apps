package com.usesenko.app.decks.office

import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.outlined.ArrowForward
import androidx.compose.material.icons.automirrored.outlined.ExitToApp
import androidx.compose.material.icons.automirrored.outlined.Login
import androidx.compose.material.icons.outlined.ChangeHistory
import androidx.compose.material.icons.automirrored.outlined.TrendingDown
import androidx.compose.material.icons.outlined.Air
import androidx.compose.material.icons.outlined.Attractions
import androidx.compose.material.icons.outlined.AutoStories
import androidx.compose.material.icons.outlined.Blinds
import androidx.compose.material.icons.outlined.Block
import androidx.compose.material.icons.outlined.BlurOn
import androidx.compose.material.icons.outlined.BrokenImage
import androidx.compose.material.icons.outlined.CenterFocusStrong
import androidx.compose.material.icons.outlined.Collections
import androidx.compose.material.icons.outlined.Compress
import androidx.compose.material.icons.outlined.ContentCut
import androidx.compose.material.icons.outlined.Contrast
import androidx.compose.material.icons.outlined.Cyclone
import androidx.compose.material.icons.outlined.DoorFront
import androidx.compose.material.icons.outlined.EmojiEvents
import androidx.compose.material.icons.outlined.FilterNone
import androidx.compose.material.icons.outlined.Flag
import androidx.compose.material.icons.outlined.FlashOn
import androidx.compose.material.icons.outlined.Flight
import androidx.compose.material.icons.outlined.FlightTakeoff
import androidx.compose.material.icons.outlined.Flip
import androidx.compose.material.icons.outlined.Gesture
import androidx.compose.material.icons.outlined.Gradient
import androidx.compose.material.icons.outlined.Grain
import androidx.compose.material.icons.outlined.GridOn
import androidx.compose.material.icons.outlined.Hive
import androidx.compose.material.icons.outlined.Interests
import androidx.compose.material.icons.outlined.Inventory2
import androidx.compose.material.icons.outlined.LayersClear
import androidx.compose.material.icons.outlined.LinearScale
import androidx.compose.material.icons.outlined.LineWeight
import androidx.compose.material.icons.outlined.PanTool
import androidx.compose.material.icons.outlined.RotateRight
import androidx.compose.material.icons.outlined.Schedule
import androidx.compose.material.icons.outlined.Shuffle
// direction: absolute (Peel Off glyph: the deck's own effect, the same in either app direction)
import androidx.compose.material.icons.outlined.StickyNote2
import androidx.compose.material.icons.outlined.SwapHoriz
import androidx.compose.material.icons.outlined.TheaterComedy
import androidx.compose.material.icons.outlined.TrackChanges
import androidx.compose.material.icons.outlined.Transform
import androidx.compose.material.icons.outlined.VerticalSplit
import androidx.compose.material.icons.outlined.ViewColumn
import androidx.compose.material.icons.outlined.ViewInAr
import androidx.compose.material.icons.outlined.ViewWeek
import androidx.compose.material.icons.outlined.Visibility
import androidx.compose.material.icons.outlined.Waves
import androidx.compose.material.icons.outlined.Window
import androidx.compose.material.icons.outlined.ZoomIn
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.StrokeJoin
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.graphics.vector.path
import androidx.compose.ui.unit.dp

/**
 * Slides' own glyphs where Material has none that matches iOS (S4 critique #2, #14, #18). iOS twins: the SF Symbols in
 * SlidesControls.swift (`SlidesTileArt.transitionSymbol`, `animationClassSymbol`) and SlidesCanvasTools.swift (`cursorarrow`).
 */
object SlidesGlyphs {
    /** The Select tool's pointer, iOS `cursorarrow` (not a location or send arrow). Outlined, 24 dp, tinted by the caller. */
    val Pointer: ImageVector by lazy {
        ImageVector.Builder("SlidesPointer", 24.dp, 24.dp, 24f, 24f).path(
            // The stroke is the caller's tint (Icon draws it tinted); the theme's light ink when drawn untinted.
            fill = null, stroke = SolidColor(com.usesenko.app.ui.theme.DayScheme.onSurface), strokeLineWidth = 1.8f,
            strokeLineCap = StrokeCap.Round, strokeLineJoin = StrokeJoin.Round,
        ) {
            moveTo(6f, 3.5f)
            lineTo(6f, 18.5f)
            lineTo(9.8f, 14.9f)
            lineTo(12.4f, 20.6f)
            lineTo(14.9f, 19.5f)
            lineTo(12.3f, 13.9f)
            lineTo(17.5f, 13.6f)
            close()
        }.build()
    }

    /**
     * A transition tile's glyph, one per effect of the engine's `transition.list` (deckcraft 99f845c), so None, Morph,
     * Fade and Push no longer look alike. An id the table doesn't know gets the generic forward arrow.
     */
    fun transition(id: String): ImageVector = when (id) {
        "none" -> Icons.Outlined.Block
        "morph" -> Icons.Outlined.Transform
        "fade" -> Icons.Outlined.Gradient
        "push" -> Icons.AutoMirrored.Outlined.Login
        "wipe" -> Icons.Outlined.Contrast
        "split" -> Icons.Outlined.VerticalSplit
        "reveal" -> Icons.Outlined.Visibility
        "cut" -> Icons.Outlined.ContentCut
        "randomBar" -> Icons.Outlined.LineWeight
        "shape" -> Icons.Outlined.Interests
        "uncover" -> Icons.Outlined.LayersClear
        "cover" -> Icons.Outlined.FilterNone
        "flash" -> Icons.Outlined.FlashOn
        "fallOver" -> Icons.AutoMirrored.Outlined.TrendingDown
        "drape" -> Icons.Outlined.Flag
        "curtains" -> Icons.Outlined.TheaterComedy
        "wind" -> Icons.Outlined.Air
        "prestige" -> Icons.Outlined.EmojiEvents
        "fracture" -> Icons.Outlined.BrokenImage
        "crush" -> Icons.Outlined.Compress
        // direction: absolute (Peel Off glyph: the deck's own effect, the same in either app direction)
        "peelOff" -> Icons.Outlined.StickyNote2
        "pageCurlDouble" -> Icons.Outlined.AutoStories
        "airplane" -> Icons.Outlined.Flight
        "origami" -> Icons.Outlined.ChangeHistory
        "dissolve" -> Icons.Outlined.BlurOn
        "checker" -> Icons.Outlined.GridOn
        "blinds" -> Icons.Outlined.Blinds
        "clock" -> Icons.Outlined.Schedule
        "ripple" -> Icons.Outlined.Waves
        "honeycomb" -> Icons.Outlined.Hive
        "glitter" -> Icons.Outlined.Grain
        "vortex" -> Icons.Outlined.Cyclone
        "shred" -> Icons.Outlined.ViewColumn
        "switch" -> Icons.Outlined.SwapHoriz
        "flip" -> Icons.Outlined.Flip
        "gallery" -> Icons.Outlined.Collections
        "cube" -> Icons.Outlined.ViewInAr
        "doors" -> Icons.Outlined.DoorFront
        "box" -> Icons.Outlined.Inventory2
        "comb" -> Icons.Outlined.ViewWeek
        "zoom" -> Icons.Outlined.ZoomIn
        "random" -> Icons.Outlined.Shuffle
        "pan" -> Icons.Outlined.PanTool
        "ferris" -> Icons.Outlined.Attractions
        "conveyor" -> Icons.Outlined.LinearScale
        "rotate" -> Icons.Outlined.RotateRight
        "window" -> Icons.Outlined.Window
        "orbit" -> Icons.Outlined.TrackChanges
        "flythrough" -> Icons.Outlined.FlightTakeoff
        else -> Icons.AutoMirrored.Outlined.ArrowForward
    }

    /** An animation tile's glyph by class; no sparkle (the Senko-mark rule keeps sparkles off Slides' tools). */
    fun animationClass(cls: String?): ImageVector = when (cls) {
        "entrance" -> Icons.AutoMirrored.Outlined.Login
        "emphasis" -> Icons.Outlined.CenterFocusStrong
        "exit" -> Icons.AutoMirrored.Outlined.ExitToApp
        "motionPath" -> Icons.Outlined.Gesture
        else -> Icons.AutoMirrored.Outlined.ArrowForward
    }
}
