package com.usesenko.app.images

import androidx.annotation.VisibleForTesting
import androidx.compose.runtime.getValue
import com.usesenko.app.BuildConfig
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue

/** The editor's arrangement: the phone's (canvas over a panel and the tool strip), the wide one (mockup 5), or tabletop. */
enum class ImagesLayoutMode { COMPACT, WIDE, TABLETOP }

/**
 * Which arrangement the editor's area takes, and what a switch between them leaves alone. Pure, so the shared case file
 * pins it (src/shared/images/ui/layout-cases.json). iOS twin: ImagesLayout. [ImagesLayout.safePane] picks the area.
 */
object ImagesEditorLayout {
    const val WIDE_MIN_WIDTH = 700f
    const val WIDE_MIN_HEIGHT = 480f
    const val TABLETOP_ABOVE = 160f
    const val TABLETOP_BELOW = 140f

    /**
     * A lower width rule for device tests, so a phone shows the wide layout (the layout-switch test flips it while a rename
     * and Position & size are open). Read only in debug builds; null: the real rule. iOS twin: debugWideMinWidth.
     */
    @VisibleForTesting internal var wideMinWidthOverride by mutableStateOf<Float?>(null)

    /** The width rule the editor uses: [WIDE_MIN_WIDTH]; a debug build honours [wideMinWidthOverride]. */
    val wideMinWidth: Float get() = if (BuildConfig.DEBUG) wideMinWidthOverride ?: WIDE_MIN_WIDTH else WIDE_MIN_WIDTH

    /** The room a typing panel keeps above the soft keyboard on tabletop (iOS twin: the 220pt squeeze). */
    const val TABLETOP_TYPING_ROOM = 220f

    /**
     * Debug builds only: the crease across the middle of any window, so device tests (and a phone) show tabletop without a
     * half-open fold. Release builds ignore it. iOS twin: -imagesDebugTabletopAnyWindow.
     */
    @VisibleForTesting internal var debugTabletopAnyWindow by mutableStateOf(false)

    /** Whether the debug seam is on: [debugTabletopAnyWindow], honoured only in debug builds. */
    val tabletopAnyWindow: Boolean get() = BuildConfig.DEBUG && debugTabletopAnyWindow

    /**
     * The tabletop crease in dp from the top of [area] (window pixels), or null: a HALF_OPENED, HORIZONTAL fold across the
     * area gives its midline. [layoutHeightPx] is the area's height with the soft keyboard's share added back, so the
     * keyboard neither moves the crease nor drops it. [anyWindow]: the debug seam, the area's middle. The 160 / 140 room
     * rule is [mode]'s. iOS twin: ImagesLayout.crease.
     */
    fun crease(folds: List<ImagesFold>, area: ImagesLayout.Rect, layoutHeightPx: Int, density: Float, anyWindow: Boolean = false): Float? {
        if (anyWindow) return layoutHeightPx / 2f / density
        val bottom = area.top + layoutHeightPx
        val fold = folds.firstOrNull { it.halfOpened && it.horizontal && it.bounds.left < area.right && it.bounds.right > area.left &&
            (it.bounds.top + it.bounds.bottom) / 2f in (area.top.toFloat()..bottom.toFloat()) } ?: return null
        return ((fold.bounds.top + fold.bounds.bottom) / 2f - area.top) / density
    }

    /**
     * Tabletop's flat half: what lies below the crease of the [visibleDp] the area shows (the keyboard shrinks it). With
     * the soft [keyboard] up, the strip steps aside and the panel keeps [TABLETOP_TYPING_ROOM] above the keyboard, the
     * upright half giving way, so the field being typed in stays in view.
     */
    fun tabletopSplit(visibleDp: Float, creaseDp: Float, keyboard: Boolean): ImagesTabletopSplit {
        val below = (visibleDp - creaseDp).coerceAtLeast(0f)
        return if (!keyboard) ImagesTabletopSplit(below, strip = true)
        else ImagesTabletopSplit(maxOf(below, minOf(visibleDp, TABLETOP_TYPING_ROOM)), strip = false)
    }

    /** Android's accessibility text sizes: a font scale of 1.5 or more. */
    fun largeFont(fontScale: Float) = fontScale >= 1.5f

    /**
     * tabletop: a [crease] (dp from the area's top; given only in the tabletop posture) leaves ≥ 160 above and ≥ 140 below;
     * else wide: no accessibility text size and at least [wideMinWidth] × 480; else compact.
     */
    fun mode(widthDp: Float, heightDp: Float, largeFont: Boolean, crease: Float?, wideMinWidth: Float = WIDE_MIN_WIDTH): ImagesLayoutMode = when {
        crease != null && crease >= TABLETOP_ABOVE && heightDp - crease >= TABLETOP_BELOW -> ImagesLayoutMode.TABLETOP
        !largeFont && widthDp >= wideMinWidth && heightDp >= WIDE_MIN_HEIGHT -> ImagesLayoutMode.WIDE
        else -> ImagesLayoutMode.COMPACT
    }

    /**
     * The height Videos' rule sees: the pane plus what the soft keyboard takes beyond the navigation bar (the editor pads
     * for both), so typing never flips wide to compact.
     */
    fun layoutHeight(paneHeightDp: Float, imeDp: Float, navigationDp: Float) = paneHeightDp + (imeDp - navigationDp).coerceAtLeast(0f)

    /**
     * The Layers panel is on screen: always on wide (under Properties | History), on the phone while its tool is open. A
     * layer rename in progress ends (commits) only when this turns false, never on a layout switch that keeps it true.
     */
    fun layersShown(mode: ImagesLayoutMode, inspector: ImagesTools.Inspector) = mode == ImagesLayoutMode.WIDE || inspector == ImagesTools.Inspector.LAYERS

    /** What the wide Properties tab shows: the open tool, except Layers (chosen on the phone), which the panel below already is. */
    fun properties(mode: ImagesLayoutMode, inspector: ImagesTools.Inspector) =
        if (mode == ImagesLayoutMode.WIDE && inspector == ImagesTools.Inspector.LAYERS) ImagesTools.Inspector.NONE else inspector

    /** The phone Layers panel's share of the editor's height (P3's 55% left the canvas about 15%). iOS twin: phoneShare. */
    const val PHONE_LAYERS_SHARE = 0.45f
    /** A Layers row and the gap under it (52dp + 2dp). */
    const val LAYER_ROW = 54f
    /** The shell's tool panel above its content: the hairline, and the header's row with 4dp above and below it. */
    const val PANEL_HEADER = 1f + 4f + 48f + 4f
    /**
     * The phone Layers panel around its rows: the header, Blend + Opacity (48), the hairline and toolbar (1 + 48), the three
     * 4dp gaps between them and the 8dp margin under the toolbar.
     */
    const val PHONE_LAYERS_CHROME = PANEL_HEADER + 48f + 1f + 48f + 3 * 4f + 8f

    /** The phone tool strip and the hairline over it. */
    const val PHONE_STRIP = 64f + 1f

    /** The least share of the editor the canvas keeps beside a phone panel. */
    const val PHONE_MIN_CANVAS_SHARE = 0.3f

    /**
     * The phone Layers panel's height cap (its header included) for an editor [heightDp] tall over a tool strip [stripDp]
     * tall: 45% of the editor, or enough for three rows if that is more, but never so much that the canvas keeps less
     * than [PHONE_MIN_CANVAS_SHARE] (a landscape phone, the keyboard up): there the rows give way. iOS twin:
     * ImagesLayersPanel.phoneMaxHeight.
     */
    fun phoneLayersMaxHeight(heightDp: Float, stripDp: Float): Float {
        val wanted = maxOf(heightDp * PHONE_LAYERS_SHARE, PHONE_LAYERS_CHROME + LAYER_ROW * 3)
        return minOf(wanted, heightDp * (1 - PHONE_MIN_CANVAS_SHARE) - stripDp).coerceAtLeast(0f)
    }

    /** The most the phone panel's rows take, the rest of [phoneLayersMaxHeight] being its chrome; one row at least. */
    fun phoneLayersRowsMaxHeight(heightDp: Float, stripDp: Float): Float =
        maxOf(LAYER_ROW, phoneLayersMaxHeight(heightDp, stripDp) - PHONE_LAYERS_CHROME)

    /** How many whole rows a phone panel [panelDp] tall shows. */
    fun phoneLayersRowsShown(panelDp: Float): Int = ((panelDp - PHONE_LAYERS_CHROME + 2f) / LAYER_ROW).toInt()

    /** The wide layout's tool column and its tiles (dp). iOS twin: columnWidth / columnTile. */
    const val TOOL_COLUMN = 60f
    const val TOOL_TILE = 52f
    /** The colour pair's diagonal: the background chip sits this far right of (and one chip below) the foreground one. */
    const val COLOR_PAIR_STEP = 12f

    /** The colour pair swapped: (new foreground, new background). */
    fun swapped(foreground: String, background: String) = background to foreground
}

/**
 * A fold of the window (androidx.window FoldingFeature): its bounds in window pixels, whether it is HALF_OPENED and
 * whether it lies HORIZONTAL (across the window). Half-open and horizontal is tabletop.
 */
data class ImagesFold(val bounds: ImagesLayout.Rect, val halfOpened: Boolean, val horizontal: Boolean)

/** Tabletop's flat half: its height (dp) and whether the tool strip shows in it. */
data class ImagesTabletopSplit(val flatDp: Float, val strip: Boolean)

/** A layer's inline rename in progress: which layer and the name typed so far. */
data class ImagesRenameDraft(val id: Long, val text: String)

/**
 * The inline layer rename, held by the model rather than a panel, so the compact and wide Layers panels hand it over
 * across a layout switch with nothing committed (iOS twin: ImagesEditorModel.layerRename). Observable.
 */
class ImagesLayerRenameState {
    var current by mutableStateOf<ImagesRenameDraft?>(null)
        private set
    /** Starts renaming [id]; hands back a rename open on another layer, to commit (null: none, or the same layer). */
    fun begin(id: Long, name: String): ImagesRenameDraft? {
        val previous = current?.takeIf { it.id != id }
        current = ImagesRenameDraft(id, name)
        return previous
    }
    fun edit(text: String) { current = current?.copy(text = text) }
    fun cancel() { current = null }
    /** Ends the rename and hands back what to commit (null: none open). */
    fun take(): ImagesRenameDraft? = current.also { current = null }
    /**
     * A new document came in: a rename whose layer is no longer in it ([layers]: every layer id, nested ones too), or on
     * another canvas (a Smart Object's contents, another image), has nothing left to name and ends uncommitted. True
     * when it ended.
     */
    fun reconcile(layers: Set<Long>, canvasChanged: Boolean): Boolean {
        val open = current ?: return false
        if (!canvasChanged && open.id in layers) return false
        current = null
        return true
    }
}
