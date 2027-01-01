package com.usesenko.app.office.shell

import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.unit.dp
import com.usesenko.app.office.core.OfficeLayout
import com.usesenko.app.ui.shell.ShellTopForm
import com.usesenko.app.ui.theme.SenkoSettle
import kotlin.math.max
import kotlin.math.min

/** The Office shell's documented sizes (docs/design/senko-style.md, "Office app shell"). */
object OfficeShellMetrics {
    val strip = 44.dp
    val panelDetent = 320.dp
    val sidePanel = OfficeLayout.SIDE_PANEL_WIDTH.dp
}

/** One group of tools in the dock. One that is not [enabled] can't be opened from the dock. */
data class OfficeToolGroup(val id: String, val title: String, val icon: ImageVector, val tag: String, val enabled: Boolean = true)

/**
 * The Office app shell's layout and visibility rules, shared by the Docs, Sheets and Slides editors. Pure, so each rule is
 * tested without a window. iOS twin: Office/Shell/OfficeShellRules.swift.
 */
object OfficeShellRules {
    enum class PanelPlace { None, Sheet, Side }

    /** Wide is a window of at least 600 × 480 dp whose editor has a wide view ([supportsWide]: Docs only in page mode). */
    fun form(widthDp: Double, heightDp: Double, supportsWide: Boolean = true): ShellTopForm =
        if (supportsWide && widthDp >= OfficeLayout.WIDE_MIN_WIDTH && heightDp >= OfficeLayout.WIDE_MIN_HEIGHT) ShellTopForm.Wide
        else ShellTopForm.Phone

    /** The dock: never on wide, while text is edited (with or without a keyboard on screen) or while Ask Senko is open. */
    fun showsDock(form: ShellTopForm, isEditingText: Boolean, askOpen: Boolean): Boolean =
        form != ShellTopForm.Wide && !isEditingText && !askOpen

    /** Where the tool panel can be: beside the canvas in a window at least 700 wide that isn't on the wide layout. */
    fun panelPlace(form: ShellTopForm, widthDp: Double): PanelPlace = when {
        form == ShellTopForm.Wide -> PanelPlace.None
        widthDp >= OfficeLayout.SIDE_PANEL_MIN_WIDTH -> PanelPlace.Side
        else -> PanelPlace.Sheet
    }

    /** Whether an open panel gives way: to Ask Senko, to the ribbon, and, as a sheet, to text being edited. */
    fun closesPanel(place: PanelPlace, isEditingText: Boolean, askOpen: Boolean): Boolean =
        place == PanelPlace.None || askOpen || (isEditingText && place == PanelPlace.Sheet)

    /** The panel sheet's resting height, in px: its compact detent, or all the [room] when [large] or short of it. */
    fun panelHeight(large: Boolean, compact: Float, room: Float): Float = if (large) room else min(compact, room)

    /** What a sheet let go at [height] does, growing at [velocity] px a second. */
    fun release(height: Float, velocity: Float, compact: Float, room: Float): PanelRelease {
        val rest = panelHeight(false, compact, room)
        return when (SenkoSettle.target(height, velocity, listOf(0f, rest, max(rest, room)))) {
            0f -> PanelRelease.Close
            rest -> PanelRelease.Compact
            else -> PanelRelease.Large
        }
    }

    enum class PanelRelease { Close, Compact, Large }
}
