package com.usesenko.app.decks

import com.usesenko.app.office.core.OfficeLayout

/**
 * The Slides shell for a window size in dp, with Office's breakpoints (spec §3.3): the ribbon from 600×480, a thumbnail
 * rail when wide or in a short window that is at least 600 wide, and a strip otherwise, the side panel (Aa as a 320 panel,
 * [Chrome.formatBeside]) beside the canvas from 700 wide, Play in the bar from 480 wide, and no title row below Office's
 * compact space. Pure; iOS twin: SlidesLayout.swift.
 */
object SlidesLayout {
    const val RAIL_WIDTH = 168.0
    const val STRIP_HEIGHT = 76.0
    /** Narrower than this (every phone in portrait), Play leaves the bar for ⋯ so Done · Undo · + · Aa · Share · ⋯ fit 360 dp (spec §10). */
    const val PLAY_IN_BAR_MIN_WIDTH = 480.0

    data class Chrome(
        val wide: Boolean,
        val rail: Boolean,
        val strip: Boolean,
        val inspectorBeside: Boolean,
        val inspectorWidth: Double,
        val showsTitleRow: Boolean,
        val redoInBar: Boolean,
        val playInBar: Boolean,
    ) {
        /** Aa opens as the 320 side panel beside the canvas (phone landscape); never with the ribbon. */
        val formatBeside: Boolean get() = inspectorBeside && !wide
    }

    /** Where the engine's "pane" request (open the format pane) goes. */
    enum class PaneTarget { RIBBON_HOME, HINGE_PANEL, AA }

    /**
     * The ribbon's Home tab when wide; on a hinge's two panes the second pane's format panel, which is always shown
     * (so no hidden Aa flag pops the sheet after unfolding); otherwise Aa (sheet or side panel).
     */
    fun paneTarget(chrome: Chrome, hinged: Boolean): PaneTarget = when {
        chrome.wide -> PaneTarget.RIBBON_HOME
        hinged -> PaneTarget.HINGE_PANEL
        else -> PaneTarget.AA
    }

    fun chrome(width: Double, height: Double): Chrome {
        val wide = width >= OfficeLayout.WIDE_MIN_WIDTH && height >= OfficeLayout.WIDE_MIN_HEIGHT
        val roomy = height >= OfficeLayout.COMPACT_MAX_SPACE
        return Chrome(
            wide = wide, rail = wide || (!roomy && width >= OfficeLayout.WIDE_MIN_WIDTH), strip = !wide && roomy,
            inspectorBeside = width >= OfficeLayout.SIDE_PANEL_MIN_WIDTH && (wide || !roomy),
            inspectorWidth = OfficeLayout.SIDE_PANEL_WIDTH, showsTitleRow = roomy, redoInBar = wide,
            playInBar = width >= PLAY_IN_BAR_MIN_WIDTH,
        )
    }

    /**
     * A vertical hinge's two panes (physical, left first) in reading order: the editor (bar and canvas) keeps the
     * reading-start pane (the right one in right-to-left) whether or not Ask Senko's panel is open, so opening the panel
     * never moves or rebuilds the canvas; the other pane holds the strip and the format panel, or the panel while
     * [panelBeyondHinge] (it sits beyond the hinge in reading order, as EditorChatPanel places it). Returns (editor pane,
     * panel pane), the panel's -1 when it isn't beyond the hinge.
     */
    fun hingePanes(rtl: Boolean, panelBeyondHinge: Boolean): Pair<Int, Int> {
        val editor = if (rtl) 1 else 0
        return editor to if (panelBeyondHinge) 1 - editor else -1
    }

    /**
     * The slide strip under the canvas shows, except on a phone while Ask Senko's panel is up: the panel sits over the
     * strip, and a thumbnail's ember edge peeked out beside it (S4 critique #16). iOS twin: SlidesLayout.showsStrip.
     */
    fun showsStrip(chrome: Chrome, askOpen: Boolean): Boolean = chrome.strip && (chrome.wide || !askOpen)
}
