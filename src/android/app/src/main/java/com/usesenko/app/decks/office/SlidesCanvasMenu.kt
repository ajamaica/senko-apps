package com.usesenko.app.decks.office

import com.usesenko.app.office.editor.MENU_MIN_WIDTH
import com.usesenko.app.ui.components.SenkoMenu
import com.usesenko.app.ui.components.SenkoMenuPlacement

import androidx.annotation.StringRes
import androidx.compose.foundation.layout.Box
import com.usesenko.app.ui.theme.SenkoSpace
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.heightIn
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.outlined.KeyboardArrowRight
import androidx.compose.material.icons.outlined.Delete
import androidx.compose.material.icons.outlined.FileCopy
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.layout.onSizeChanged
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.collapse
import androidx.compose.ui.semantics.expand
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.stateDescription
import androidx.compose.ui.unit.IntSize
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.unit.DpOffset
import com.usesenko.app.R
import com.usesenko.app.decks.DeckModel
import com.usesenko.app.decks.SlidesPopupTags
import com.usesenko.app.decks.office.SlideContextMenu.Action
import com.usesenko.app.office.editor.hand
import kotlinx.coroutines.Job
import kotlinx.coroutines.delay
import org.json.JSONArray
import org.json.JSONObject
import com.usesenko.app.ui.components.SenkoMenuItem
import com.usesenko.app.ui.components.SenkoMenuTrailing
import com.usesenko.app.ui.components.SenkoMenuTone

/**
 * One canvas's menu presses (DeckCanvas owns one): the latest press. A new press on that canvas, or its menu going away,
 * makes every earlier one stale: its wait stops without selecting anything. Another canvas's presses never touch these.
 * Main thread only. iOS twin: SlidesCanvasMenu.Presses.
 */
internal class SlideMenuPresses {
    var generation = 0
        private set

    /** The press's selection work, cancelled when the press goes stale. */
    var pending: Job? = null

    /** A new press: earlier ones are stale. */
    fun press(): Press {
        invalidate()
        return Press(this, generation)
    }

    /** The menu went away (or a newer press came): whatever an earlier press still waits for never runs. */
    fun invalidate() {
        generation++
        pending?.cancel()
        pending = null
    }

    /** One press's token. */
    class Press(private val presses: SlideMenuPresses, private val generation: Int) {
        val isCurrent: Boolean get() = generation == presses.generation
    }
}

/** What a menu press selects before its menu opens (ruling 25). iOS twin: SlidesCanvasMenu.select. */
internal object SlideMenuSelection {
    /**
     * Selects what a menu press at ([x], [y]) in slide points is on and returns the selection's kind once the model is idle.
     * The engine decides (`DeckModel.selectAt`, the Select tool's own tap); a press inside a multi-selection keeps it. A text
     * box the engine's tap puts under a caret is selected as a box instead (Task 3 carry), so the menu's Cut, Copy and Delete
     * act on the box, not its text.
     *
     * null: the press went stale while it waited ([live] false because a newer press came or the menu went away, or another
     * deck opened); then it never runs `selectAt` or `edit.select`. A cancelled press (SlideMenuPresses cancels the pending
     * job) throws CancellationException out of its wait, so it never selects either. NONE without selecting: the model stayed
     * busy for [timeoutMillis], so the menu offers Paste only rather than items for a selection it couldn't make. Main thread.
     */
    suspend fun select(
        model: DeckModel, x: Double, y: Double, tolerance: Double, timeoutMillis: Long = 10_000,
        live: () -> Boolean = { true },
    ): SlideSelectionFormat.Kind? {
        val project = model.project?.id ?: return null
        fun current() = live() && model.project?.id == project
        if (!waitIdle(model, timeoutMillis)) return if (current()) SlideSelectionFormat.Kind.NONE else null
        if (!current()) return null
        val ids = SlideContextMenu.selected(model.state).toSet()
        val shapes = model.state.optJSONObject("slide")?.optJSONArray("shapes")
        val selection = JSONArray()
        if (shapes != null) for (i in 0 until shapes.length()) shapes.optJSONObject(i)?.takeIf { it.optLong("id") in ids }?.let(selection::put)
        if (!SlideContextMenu.keepsSelection(x, y, selection)) {
            if (!model.selectAt(x, y, tolerance)) return SlideSelectionFormat.Kind.NONE
            if (!waitIdle(model, timeoutMillis)) return if (current()) SlideSelectionFormat.Kind.NONE else null
            if (!current()) return null
            val chosen = model.state.optJSONObject("document")?.optJSONObject("selection")
            if (chosen?.optJSONObject("text") != null) {
                val boxes = chosen.optJSONArray("shapes") ?: JSONArray()
                model.command("edit.select", JSONObject().put("ids", boxes).put("toggle", false))
                if (!waitIdle(model, timeoutMillis)) return if (current()) SlideSelectionFormat.Kind.NONE else null
                if (!current()) return null
            }
        }
        return model.selectionFormat.kind
    }

    /** Waits up to [timeoutMillis] for the task in flight; false when the model is still busy. Cancellation propagates. */
    private suspend fun waitIdle(model: DeckModel, timeoutMillis: Long): Boolean {
        val end = System.nanoTime() + timeoutMillis * 1_000_000
        while (model.busy) {
            if (System.nanoTime() >= end) return false
            delay(30)
        }
        return true
    }
}

/**
 * The canvas's object menu at the press (spec §5.2; rulings 8, 25): SlideContextMenu's items for the selection the press
 * left (Paste only when [onObject] is false), enabled from the engine, tags `slides.menu.<action>`. Arrange ▸ opens its items
 * in a second popup beside its row while the menu stays open; Back or a tap outside closes only that popup and returns to the
 * menu (pre-flight D15). The words are the ribbon's. iOS twin: SlidesCanvasMenu.swift.
 */
// style: exception (Style composition: composes SenkoMenu, its rows and the Arrange SenkoMenu beside its row; draws no control look of its own)
@Composable internal fun SlidesCanvasMenu(model: DeckModel, onObject: Boolean, dismiss: () -> Unit) {
    val router = LocalSlidesRouter.current
    var arranging by remember { mutableStateOf(false) }
    var row by remember { mutableStateOf(IntSize.Zero) }
    val kind = if (onObject) model.selectionFormat.kind else SlideSelectionFormat.Kind.NONE
    SenkoMenu(expanded = true, onDismissRequest = dismiss, modifier = SlidesPopupTags.testTag("slides.menu"), minWidth = MENU_MIN_WIDTH,
        placement = SenkoMenuPlacement.InsideMargin) {
        // Material's 8 above and below the rows, as before 1.0: the menu keeps its old height, so Material's order places
        // it where it did (centred on a press in the middle of a phone canvas, clear of the bar and title).
        Spacer(Modifier.height(SenkoSpace.s8))
        SlideContextMenu.items(kind, onObject).forEach { item ->
            if (item.children.isEmpty()) Entry(item.action, model, router, dismiss)
            else Box(Modifier.onSizeChanged { row = it }) {
                val state = stringResource(if (arranging) R.string.office_expanded else R.string.office_collapsed)
                SenkoMenuItem(
                    stringResource(label(item.action)),
                    onClick = { arranging = true },
                    modifier = Modifier.hand().testTag(item.action.tag).semantics {
                        stateDescription = state
                        if (arranging) collapse { arranging = false; true } else expand { arranging = true; true }
                    },
                    icon = icon(item.action),
                    trailing = SenkoMenuTrailing.Submenu,
                    alignsWithIcons = true,
                )
                // Arrange ▸: beside its row (its measured width; the Style menu mirrors the side offset in RTL), top-aligned with
                // it; dismissing it (Back, a tap outside) returns to the menu, which never closed.
                val offset = with(LocalDensity.current) { DpOffset(row.width.toDp(), -row.height.toDp()) }
                SenkoMenu(expanded = arranging, onDismissRequest = { arranging = false }, offset = offset,
                    modifier = SlidesPopupTags, minWidth = MENU_MIN_WIDTH, placement = SenkoMenuPlacement.InsideMargin) {
                    item.children.forEach { action -> Entry(action, model, router, dismiss) }
                }
            }
        }
        Spacer(Modifier.height(SenkoSpace.s8))
    }
}

@Composable
private fun Entry(action: Action, model: DeckModel, router: SlidesRouter, dismiss: () -> Unit) {
    val enabled = when (action) {
        Action.EDIT_TEXT, Action.ASK_SENKO -> !model.busy
        else -> action.command?.let(model::enabled) ?: false
    }
    SenkoMenuItem(
        stringResource(label(action)),
        onClick = { dismiss(); run(action, model, router) },
        modifier = Modifier.hand().testTag(action.tag),
        icon = icon(action),
        enabled = enabled,
        tone = if (action == Action.DELETE) SenkoMenuTone.Destructive else SenkoMenuTone.Default,
        // Ask Senko shows the Senko mark, never a sparkle (spec §2).
        senkoMark = action == Action.ASK_SENKO,
        alignsWithIcons = true,
    )
}

/**
 * Edit Text and Alt Text go through the router (one presentation at a time); Ask Senko opens the card with the selection
 * on its chip, once the menu has gone (task-7 carry); the rest run their catalog command.
 */
private fun run(action: Action, model: DeckModel, router: SlidesRouter) {
    when (action) {
        Action.EDIT_TEXT -> router.edit { model.beginText() }
        Action.ALT_TEXT -> SlideMoreTools.entriesFor("shape.altText", model.catalog).firstOrNull()
            ?.let { SlideMoreTools.control(it, model.catalog) }?.let(router.form)
        Action.ASK_SENKO -> model.openAsk(withSelection = true)
        else -> action.command?.let { model.command(it) }
    }
}

@StringRes private fun label(action: Action): Int = when (action) {
    Action.CUT -> SlidesWords.name(SlideRibbon.Tool.CUT)
    Action.COPY -> SlidesWords.name(SlideRibbon.Tool.COPY)
    Action.PASTE -> SlidesWords.name(SlideRibbon.Tool.PASTE)
    Action.DUPLICATE -> R.string.deck_duplicate
    Action.DELETE -> R.string.office_delete
    Action.ARRANGE -> SlidesWords.name(SlideRibbon.Tool.ARRANGE)
    Action.FRONT, Action.FORWARD, Action.BACKWARD, Action.BACK, Action.GROUP, Action.UNGROUP -> SlidesWords.arrange(action.value)
    Action.EDIT_TEXT -> SlidesWords.name(SlideRibbon.Tool.EDIT_TEXT)
    Action.ALT_TEXT -> SlidesWords.name(SlideRibbon.Tool.ALT_TEXT)
    Action.ASK_SENKO -> R.string.deck_ask
}

/** The menu's icon; null for Ask Senko, which shows the Senko mark (a drawable). */
private fun icon(action: Action): ImageVector? = when (action) {
    Action.CUT -> SlidesIcons.tool(SlideRibbon.Tool.CUT)
    Action.COPY -> SlidesIcons.tool(SlideRibbon.Tool.COPY)
    Action.PASTE -> SlidesIcons.tool(SlideRibbon.Tool.PASTE)
    Action.DUPLICATE -> Icons.Outlined.FileCopy
    Action.DELETE -> Icons.Outlined.Delete
    Action.ARRANGE -> SlidesIcons.tool(SlideRibbon.Tool.ARRANGE)
    Action.FRONT, Action.FORWARD, Action.BACKWARD, Action.BACK, Action.GROUP, Action.UNGROUP -> SlidesIcons.arrange(action.value)
    Action.EDIT_TEXT -> SlidesIcons.tool(SlideRibbon.Tool.EDIT_TEXT)
    Action.ALT_TEXT -> SlidesIcons.tool(SlideRibbon.Tool.ALT_TEXT)
    Action.ASK_SENKO -> null
}
