package com.usesenko.app.videos

import androidx.annotation.VisibleForTesting
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableDoubleStateOf
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableLongStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import com.usesenko.app.BuildConfig
import com.usesenko.app.images.ImagesEditorLayout
import com.usesenko.app.images.ImagesFold
import com.usesenko.app.images.ImagesLayout
import com.usesenko.app.ui.components.SenkoToolStripMetrics

/**
 * The Videos editor's arrangements (spec §4.3; the rule both platforms pin in src/shared/videos/ui/layout-cases.json).
 * [WIDE]: tool column, monitor and transport beside the inspector, a full-width timeline below (tablets, an unfolded Fold).
 * [LANDSCAPE]: a short window (phone landscape): monitor column, timeline, rail. [COMPACT]: the phone's column with the
 * tool strip below. [TABLETOP]: a half-open fold, the preview above the crease and the timeline on the flat half
 * ([VideosLayout.tabletopSplit]). iOS twin:
 * src/ios/Videos/UI/VideosLayout.swift.
 */
enum class VideosLayoutMode { COMPACT, WIDE, LANDSCAPE, TABLETOP }

/** The wide inspector's tabs (V4): the media list, the open form or the selected clip, and History. iOS twin VideoInspectorTab. */
enum class VideoInspectorTab { MEDIA, PROPERTIES, HISTORY }

object VideosLayout {
    /** Same breakpoints as the Photos editor (ImagesEditorLayout): wide from 700 × 480 dp of editor area. */
    const val WIDE_MIN_WIDTH = 700f
    const val WIDE_MIN_HEIGHT = 480f
    /** From this font scale the text is an accessibility size: no wide arrangement (its side columns would squeeze it). */
    const val LARGE_FONT_SCALE = 1.5f
    /** A crease must leave this much above it (the preview) and below it (transport, timeline and tools): the Photos rule. */
    const val TABLETOP_MIN_ABOVE = ImagesEditorLayout.TABLETOP_ABOVE
    const val TABLETOP_MIN_BELOW = ImagesEditorLayout.TABLETOP_BELOW
    /** Tabletop: the room the flat half keeps above the soft keyboard (Photos' rule; iOS twin `tabletopTypingRoom`). */
    const val TABLETOP_TYPING_ROOM = ImagesEditorLayout.TABLETOP_TYPING_ROOM
    /** Tabletop: each half stays this far from the crease, so nothing (a title's handles, the transport) sits on the hinge. */
    const val TABLETOP_CREASE_GAP = 8f
    /** The viewer panel's bar under the picture: the playhead's timecode, the transport and the sequence's length
     *  (VideoViewerBar). Every formula below keeps this much for it (they kept 72 for the old transport row). iOS twin
     *  `viewerBarHeight`. */
    const val VIEWER_BAR_HEIGHT = 48f
    /** Tabletop: the least flat half (at rest) that holds the viewer bar (48), its spacing (12), the context bar (48), the
     *  tool strip (64) and the timeline's header row (64). A shorter one scrolls, as large text does. */
    const val TABLETOP_FLAT_MIN = VIEWER_BAR_HEIGHT + 12f + 48f + 64f + 64f
    /**
     * Tabletop's halves around [creaseDp], from the editor area's top, for an area [visibleDp] tall above the soft keyboard
     * ([keyboardDp]: its height, 0 when none). The upright half ends at `upper` (the monitor fits above it, the title line
     * sits in the bar), the flat half starts at `flatTop` (transport, timeline panel, context bar, tool strip). With the
     * keyboard up the flat half keeps [TABLETOP_TYPING_ROOM] above it, the upright half giving way, but the line never goes
     * under [TABLETOP_MIN_ABOVE], so a title typed on the preview stays in view. Pinned in layout-cases.json
     * (`tabletopSplit`); iOS twin `VideosLayout.tabletopSplit`.
     */
    fun tabletopSplit(creaseDp: Float, visibleDp: Float, keyboardDp: Float): VideosTabletopSplit {
        val line = if (keyboardDp > 0f) minOf(creaseDp, maxOf(TABLETOP_MIN_ABOVE, visibleDp - TABLETOP_TYPING_ROOM - TABLETOP_CREASE_GAP)) else creaseDp
        return VideosTabletopSplit(line - TABLETOP_CREASE_GAP, line + TABLETOP_CREASE_GAP)
    }

    /** Whether tabletop's flat half scrolls (transport and timeline; the context bar and the tool strip stay pinned) for an
     *  area [heightDp] tall (keyboard counted in, so typing never switches it): at large text, or when the flat half at rest
     *  is under [TABLETOP_FLAT_MIN]. iOS twin `tabletopFlatScrolls`. */
    fun tabletopFlatScrolls(heightDp: Float, creaseDp: Float, fontScale: Float): Boolean =
        fontScale >= LARGE_FONT_SCALE || heightDp - (creaseDp + TABLETOP_CREASE_GAP) < TABLETOP_FLAT_MIN

    /**
     * A lower (or higher) width rule for device tests, so a phone shows the wide arrangement and a test can change the mode
     * without a relaunch. Read only in debug builds; null: the real rule. iOS twin: `-videosDebugWideMinWidth`.
     */
    @VisibleForTesting internal var wideMinWidthOverride by mutableStateOf<Float?>(null)

    /** The width rule the editor uses: [WIDE_MIN_WIDTH]; a debug build honours [wideMinWidthOverride]. */
    val wideMinWidth: Float get() = if (BuildConfig.DEBUG) wideMinWidthOverride ?: WIDE_MIN_WIDTH else WIDE_MIN_WIDTH

    /**
     * Debug builds only: the crease across the middle of any editor area, so device tests (and a phone) lay out tabletop
     * without a half-open fold. Release builds ignore it. iOS twin: `-videosDebugTabletopAnyWindow`.
     */
    @VisibleForTesting internal var debugTabletopAnyWindow by mutableStateOf(false)

    /** Whether the debug seam is on: [debugTabletopAnyWindow], honoured only in debug builds. */
    val tabletopAnyWindow: Boolean get() = BuildConfig.DEBUG && debugTabletopAnyWindow

    /**
     * The arrangement for an editor area of [widthDp] × [heightDp] ([heightDp] counts the soft keyboard in, so typing
     * never changes it). [creaseDp]: the y of a half-open fold's crease from the area's top ([crease]), null when the device
     * lies flat; tabletop comes first and keeps its split at any text size. Accessibility text sizes never get the wide
     * arrangement (its side columns would squeeze the text); a short landscape window keeps its rail either way.
     * [wideMinWidth]: the wide threshold, [VideosLayout.wideMinWidth] in the editor (the device tests' seam).
     */
    fun mode(widthDp: Float, heightDp: Float, fontScale: Float, creaseDp: Float?, wideMinWidth: Float = WIDE_MIN_WIDTH): VideosLayoutMode = when {
        creaseDp != null && creaseDp >= TABLETOP_MIN_ABOVE && heightDp - creaseDp >= TABLETOP_MIN_BELOW -> VideosLayoutMode.TABLETOP
        fontScale < LARGE_FONT_SCALE && widthDp >= wideMinWidth && heightDp >= WIDE_MIN_HEIGHT -> VideosLayoutMode.WIDE
        widthDp > heightDp && heightDp < WIDE_MIN_HEIGHT -> VideosLayoutMode.LANDSCAPE
        else -> VideosLayoutMode.COMPACT
    }

    /**
     * The tabletop crease in dp from the top of [area] (window pixels), or null: a half-open, horizontal fold across the area
     * gives its midline. [layoutHeightPx] is the area's height with the soft keyboard's share added back, so the keyboard
     * neither moves the crease nor drops it. [anyWindow]: the debug seam ([tabletopAnyWindow]), the area's middle. The
     * Photos editor's rule (ImagesEditorLayout.crease); the 160 / 140 room rule is [mode]'s.
     */
    fun crease(folds: List<ImagesFold>, area: ImagesLayout.Rect, layoutHeightPx: Int, density: Float, anyWindow: Boolean): Float? =
        ImagesEditorLayout.crease(folds, area, layoutHeightPx, density, anyWindow)

    /** The phone column's monitor, edge to edge: 40 % of the height, a 16:9 frame of the column, and never so tall that the
     *  timeline loses its header, ruler and two tracks (the viewer bar, [compactTimelineMin]), at least 120. */
    fun compactMonitorHeight(widthDp: Float, heightDp: Float, fontScale: Float = 1f): Float =
        maxOf(120f, minOf(heightDp * 0.4f, widthDp * 9f / 16f, heightDp - VIEWER_BAR_HEIGHT - compactTimelineMin(fontScale)))

    /** The compact timeline's least room at font scale 1: header row 48, ruler 32 under the head's 6, two track rows 2 × 58,
     *  paddings 16. */
    const val COMPACT_TIMELINE_MIN = 218f

    /**
     * The compact timeline's least room at [fontScale] (the Timeline's own metrics): the header row (48; from 1.3 the zoom
     * control wrapped under the timecode and status; the timecode moved to the viewer bar, so from 1.3 this over-reserves
     * until the header's own task replaces it, as iOS), the ruler (20 + 12·f) under the playhead head's 6 of room, two track
     * rows (max(52, 32 + 20·f) + 6 each) and 16 of paddings.
     */
    fun compactTimelineMin(fontScale: Float): Float {
        val f = fontScale.coerceIn(1f, 2f)
        val header = if (f >= 1.3f) 36f * f + 4f + 48f else 48f
        val row = maxOf(52f, 32f + 20f * f) + 6f
        return header + 6f + (20f + 12f * f) + 2 * row + 16f
    }

    /** What the wide arrangement's monitor column leaves beside it: the shell's tool column and inspector (Media | Properties |
     *  History). iOS twin `wideToolColumn`. */
    const val WIDE_TOOL_COLUMN = SenkoToolStripMetrics.COLUMN
    const val WIDE_INSPECTOR_WIDTH = 320f

    /** The wide top row (the viewer panel beside the inspector): at least half the workspace, so the inspector has room
     *  for a form beside a narrow monitor column; a large monitor and its bar set it. Pinned in
     *  layout-cases.json (`wideTopRow`); iOS twin `VideosLayout.wideTopHeight`. */
    fun wideTopRowHeight(monitor: Float, height: Float): Float = maxOf(monitor + VIEWER_BAR_HEIGHT, height * 0.5f)

    /** The wide top row of a workspace [widthDp] × [heightDp] (its monitor from [wideMonitorHeight]). */
    fun wideTopRow(widthDp: Float, heightDp: Float): Float = wideTopRowHeight(wideMonitorHeight(wideMonitorColumn(widthDp), heightDp), heightDp)

    /** The wide arrangement's monitor column: the width less the tool column and the inspector. */
    fun wideMonitorColumn(widthDp: Float): Float = maxOf(0f, widthDp - WIDE_TOOL_COLUMN - WIDE_INSPECTOR_WIDTH)

    /** The wide arrangement's monitor: 55 % of the height less the viewer bar, never taller than a 16:9 frame of its
     *  column, so the timeline below takes the rest of the height. */
    fun wideMonitorHeight(columnDp: Float, heightDp: Float): Float = maxOf(120f, minOf(heightDp * 0.55f - VIEWER_BAR_HEIGHT, columnDp * 9f / 16f))
}

/** Tabletop's halves from the editor area's top ([VideosLayout.tabletopSplit]): the upright half ends at [upper], the flat
 *  half starts at [flatTop]. */
data class VideosTabletopSplit(val upper: Float, val flatTop: Float)

/**
 * What the editor's view keeps across arrangements (the model holds it: VideosModel.editorView): the mode last laid out,
 * the wide inspector's tab, and the timeline's zoom and the frame at its leading edge. A fold, unfold, rotation or any
 * layout-mode change keeps them; a newly opened project resets the timeline's ([resetTimeline]). Observable. iOS twin: the
 * same properties on VideosModel.
 */
class VideoEditorViewState {
    private val mode = mutableStateOf(VideosLayoutMode.COMPACT)
    private val tab = mutableStateOf(VideoInspectorTab.PROPERTIES)
    /** The arrangement the editor last laid out (VideosLayout.mode): mode-dependent menus and shortcuts read it. */
    var layoutMode: VideosLayoutMode
        get() = mode.value
        set(value) { if (value != mode.value) { mode.value = value; hostChanges += 1 } }
    /** The wide inspector's tab; kept while the layout switches. */
    var inspectorTab: VideoInspectorTab
        get() = tab.value
        set(value) { if (value != tab.value) { tab.value = value; hostChanges += 1 } }
    /** Counts the times an open form may have moved host or hidden (a layout mode or inspector tab change): a field that
     *  loses the keyboard across one of them was moved, not left (VideoInspector.kt, `keepsTypingAcrossMoves`). Not
     *  observable. */
    var hostChanges = 0
        private set
    /** The timeline's zoom factor (1: the whole sequence fits the width; [VideoTimelineMath.ZOOM_RANGE]). The zoom buttons
     *  and the pinch go through [setTimelineZoom]; a viewport rescale keeps it (the factor is relative to the width). */
    var timelineZoom by mutableDoubleStateOf(1.0)
        private set
    /** The frame at the timeline viewport's leading edge (0 while the lead before frame 0 shows): written by a user's scroll
     *  and by the timeline's own scrolls, never by the restore after a width change. */
    var timelineLeadingFrame by mutableLongStateOf(0L)

    /**
     * Sets the zoom, clamped to [VideoTimelineMath.ZOOM_RANGE], keeping frame [keepingFrameAt] the same distance in dp from
     * the leading edge: in frames that distance scales by old / new. The leading frame never goes before 0.
     */
    fun setTimelineZoom(zoom: Double, keepingFrameAt: Long) {
        val next = zoom.coerceIn(VideoTimelineMath.ZOOM_RANGE)
        val leading = keepingFrameAt - (keepingFrameAt - timelineLeadingFrame) * timelineZoom / next
        timelineZoom = next
        val frame = maxOf(0L, Math.round(leading))
        if (frame != timelineLeadingFrame) timelineLeadingFrame = frame
    }

    /** Counts the zoom keys' changes (Ctrl+=, Ctrl+-, Ctrl+0; VideoKeys): the timeline scrolls to [timelineLeadingFrame]
     *  at the new scale on each. */
    var timelineScrollRequest by mutableIntStateOf(0)
        private set

    /** The zoom keys: [setTimelineZoom] around the playhead [playhead] (it keeps its distance from the leading edge, also off
     *  screen; the buttons use the viewport's middle then), and the timeline scrolls there ([timelineScrollRequest]). */
    fun zoomTimelineFromKeys(zoom: Double, playhead: Long) {
        setTimelineZoom(zoom, keepingFrameAt = playhead)
        timelineScrollRequest += 1
    }

    /** A newly opened project's timeline fits the width from its start. */
    fun resetTimeline() { timelineZoom = 1.0; timelineLeadingFrame = 0 }
}
