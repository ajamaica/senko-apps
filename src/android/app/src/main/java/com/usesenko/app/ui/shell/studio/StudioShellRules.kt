package com.usesenko.app.ui.shell.studio

import androidx.compose.ui.unit.dp
import com.usesenko.app.ui.shell.ShellTopForm

/**
 * The window form a studio app lays out for: a phone's stack, a wide window, a phone on its side, or a half-open fold
 * across the window, whose upright half ends at [Tabletop.upper] and whose flat half starts at [Tabletop.flatTop], in dp
 * from the shell's top edge.
 */
sealed interface StudioForm {
    data object Compact : StudioForm
    data object Wide : StudioForm
    data object Landscape : StudioForm
    data class Tabletop(val upper: Float, val flatTop: Float) : StudioForm
}

/** The studio shell's sizes (docs/design/senko-style.md, "Studio app shell"). */
object StudioShellMetrics {
    /** The inspector beside the stage on wide: its width. */
    val inspector = 320.dp
    /** The least height a panel keeps, in dp, while the software keyboard is up, so typing has room. */
    const val TYPING_PANEL_MIN = 120f
}

enum class StudioToolsPlace { Strip, Column, Rail }

/** Where an open panel's content goes: over the strip, in the app's inspector, or in a sheet of the app's. */
enum class StudioPanelPlace { InPlace, Inspector, Sheet }

/** The room a panel in place takes: height from the stage, [FromStage.limit] dp at most, or the workspace's place. */
sealed interface StudioPanelRoom {
    data class FromStage(val limit: Float) : StudioPanelRoom
    data object ReplacesWorkspace : StudioPanelRoom
}

/**
 * The studio shell's layout and visibility rules, shared by the Photos, Videos and Code editors. Pure, so each rule is
 * tested without a window. Heights may be in any one unit. iOS twin: SenkoShell/Studio/StudioShellRules.swift.
 */
object StudioShellRules {
    fun top(form: StudioForm): ShellTopForm = when (form) {
        StudioForm.Wide, StudioForm.Landscape -> ShellTopForm.Wide
        StudioForm.Compact, is StudioForm.Tabletop -> ShellTopForm.Phone
    }

    fun tools(form: StudioForm): StudioToolsPlace = when (form) {
        StudioForm.Compact, is StudioForm.Tabletop -> StudioToolsPlace.Strip
        StudioForm.Wide -> StudioToolsPlace.Column
        StudioForm.Landscape -> StudioToolsPlace.Rail
    }

    fun panel(form: StudioForm): StudioPanelPlace = when (form) {
        StudioForm.Compact, is StudioForm.Tabletop -> StudioPanelPlace.InPlace
        StudioForm.Wide -> StudioPanelPlace.Inspector
        StudioForm.Landscape -> StudioPanelPlace.Sheet
    }

    /** The strip: only where the tools are one, and not while the software keyboard is up. */
    fun showsStrip(form: StudioForm, keyboardUp: Boolean): Boolean = tools(form) == StudioToolsPlace.Strip && !keyboardUp

    /** A panel in place that takes the workspace's place hides it, and the context bar with it. */
    fun showsWorkspace(form: StudioForm, panel: StudioPanelRoom?): Boolean =
        !(panel == StudioPanelRoom.ReplacesWorkspace && panel(form) == StudioPanelPlace.InPlace)

    fun showsContextBar(form: StudioForm, panel: StudioPanelRoom?): Boolean =
        tools(form) == StudioToolsPlace.Strip && panel != StudioPanelRoom.ReplacesWorkspace

    /**
     * The most height a panel in place may have: the [room] it is left, [limit] at most, and with the software keyboard up
     * never less than [typing] ([StudioShellMetrics.TYPING_PANEL_MIN]).
     */
    fun panelMost(room: Float, limit: Float?, keyboardUp: Boolean, typing: Float): Float {
        val height = minOf(room, limit ?: Float.POSITIVE_INFINITY).coerceAtLeast(0f)
        return if (keyboardUp) maxOf(height, typing) else height
    }

    /**
     * The workspace's height under a stage that has a greatest one ([stageMost]): the stage gets that while the workspace
     * keeps [workspaceLeast], and never less than [stageLeast]; the workspace has the rest of [area].
     */
    fun workspace(area: Float, stageMost: Float, stageLeast: Float, workspaceLeast: Float): Float =
        (area - minOf(stageMost, maxOf(area - workspaceLeast, stageLeast))).coerceIn(0f, area.coerceAtLeast(0f))
}
