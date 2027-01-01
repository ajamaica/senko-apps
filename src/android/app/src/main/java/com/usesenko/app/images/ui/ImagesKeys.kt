package com.usesenko.app.images.ui

import android.content.Context
import android.view.KeyEvent
import android.view.KeyboardShortcutGroup
import android.view.KeyboardShortcutInfo
import androidx.annotation.StringRes
import com.usesenko.app.R
import com.usesenko.app.images.canRedoNow
import com.usesenko.app.images.canUndoNow
import com.usesenko.app.images.ImagesLayoutMode
import com.usesenko.app.images.ImagesMenu
import com.usesenko.app.images.ImagesMenuAction
import com.usesenko.app.images.ImagesModel
import com.usesenko.app.images.ImagesState
import com.usesenko.app.images.ImagesTools
import com.usesenko.app.office.core.OfficeShortcuts.Modifier
import com.usesenko.app.office.editor.OfficeKeys

/**
 * The Photos editor's hardware keyboard (P3 Task 11). [ALL] mirrors src/shared/images/shortcuts/cases.json (ImagesKeysTest
 * keeps them equal; docs/design/images-ios/shortcuts.md lists it); Primary is Ctrl here. iOS twin: ImagesKeyCommands.swift,
 * whose outcomes these rules follow. Return and Esc are not in the table: the open bar's own handlers keep them (P2).
 * Pure but for [handle] and [perform]; modelled on Slides' SlideKeys.
 */
object ImagesKeys {
    /** What a key does. [id] is the JSON's `action`; [editing]: an edit of the document, swallowed while busy. */
    enum class Action(val id: String, val editing: Boolean = false, val repeats: Boolean = false) {
        TOOL_MOVE("tool.move"), TOOL_SELECTION("tool.selection"), TOOL_CROP("tool.crop"), TOOL_PAINT("tool.paint"),
        TOOL_ERASE("tool.erase"), TOOL_TEXT("tool.text"), TOOL_PATHS("tool.paths"),
        SWAP_COLORS("colors.swap"),
        UNDO("edit.undo", editing = true, repeats = true), REDO("edit.redo", editing = true, repeats = true),
        ZOOM_FIT("zoom.fit"), ZOOM_ACTUAL("zoom.actual"), ZOOM_IN("zoom.in", repeats = true), ZOOM_OUT("zoom.out", repeats = true),
        DELETE_LAYER("layer.delete", editing = true), DUPLICATE_LAYER("layer.duplicate", editing = true),
        DESELECT("select.deselect", editing = true), SELECT_ALL("select.all", editing = true);

        val tool: Boolean get() = id.startsWith("tool.")
        val group: Group get() = when (this) {
            TOOL_MOVE, TOOL_SELECTION, TOOL_CROP, TOOL_PAINT, TOOL_ERASE, TOOL_TEXT, TOOL_PATHS, SWAP_COLORS -> Group.TOOLS
            ZOOM_FIT, ZOOM_ACTUAL, ZOOM_IN, ZOOM_OUT -> Group.ZOOM
            else -> Group.EDIT
        }
    }

    /** The Ctrl+/ helper's groups: [title] is the English of [titleRes] (ImagesKeysTest checks it). */
    enum class Group(val title: String, @StringRes val titleRes: Int) {
        TOOLS("Tools", R.string.images_shortcuts_tools), EDIT("Edit", R.string.images_shortcuts_edit), ZOOM("Zoom", R.string.images_zoom)
    }

    /**
     * One key of the table: [key] the key's character, lowercase, or a name ("backspace", "delete" = forward delete).
     * [title] is the JSON's English title, [titleRes] the string the helper shows (its English is [title]).
     */
    data class Shortcut(val id: String, val key: String, val modifiers: Set<Modifier>, val action: Action, val title: String,
                        @StringRes val titleRes: Int, val hidden: Boolean = false, val scope: String = "canvas")

    private val NONE = emptySet<Modifier>()
    private val PRIMARY = setOf(Modifier.PRIMARY)
    private val PRIMARY_SHIFT = setOf(Modifier.PRIMARY, Modifier.SHIFT)

    val ALL = listOf(
        Shortcut("tool.move", "v", NONE, Action.TOOL_MOVE, "Move", R.string.images_tool_move),
        Shortcut("tool.selection", "m", NONE, Action.TOOL_SELECTION, "Select", R.string.images_tool_select),
        Shortcut("tool.crop", "c", NONE, Action.TOOL_CROP, "Crop", R.string.images_tool_crop),
        Shortcut("tool.paint", "b", NONE, Action.TOOL_PAINT, "Brush", R.string.images_tool_brush),
        Shortcut("tool.erase", "e", NONE, Action.TOOL_ERASE, "Erase", R.string.images_tool_erase),
        Shortcut("tool.text", "t", NONE, Action.TOOL_TEXT, "Text", R.string.images_tool_text),
        Shortcut("tool.paths", "p", NONE, Action.TOOL_PATHS, "Paths", R.string.images_tool_paths),
        Shortcut("colors.swap", "x", NONE, Action.SWAP_COLORS, "Swap colors", R.string.images_swap_colors),
        Shortcut("edit.undo", "z", PRIMARY, Action.UNDO, "Undo", R.string.images_undo),
        Shortcut("edit.redo", "z", PRIMARY_SHIFT, Action.REDO, "Redo", R.string.images_redo),
        Shortcut("zoom.fit", "0", PRIMARY, Action.ZOOM_FIT, "Fit to screen", R.string.images_fit_to_screen),
        Shortcut("zoom.actual", "1", PRIMARY, Action.ZOOM_ACTUAL, "Actual size", R.string.images_key_actual_size),
        Shortcut("zoom.in", "=", PRIMARY, Action.ZOOM_IN, "Zoom in", R.string.images_zoom_in),
        Shortcut("zoom.in.plus", "=", PRIMARY_SHIFT, Action.ZOOM_IN, "Zoom in", R.string.images_zoom_in, hidden = true),
        Shortcut("zoom.out", "-", PRIMARY, Action.ZOOM_OUT, "Zoom out", R.string.images_zoom_out),
        Shortcut("layer.delete", "backspace", NONE, Action.DELETE_LAYER, "Delete layer", R.string.images_history_delete_layer),
        Shortcut("layer.delete.forward", "delete", NONE, Action.DELETE_LAYER, "Delete layer", R.string.images_history_delete_layer, hidden = true),
        Shortcut("layer.duplicate", "j", PRIMARY, Action.DUPLICATE_LAYER, "Duplicate layer", R.string.images_history_duplicate_layer),
        Shortcut("select.deselect", "d", PRIMARY, Action.DESELECT, "Deselect", R.string.images_key_deselect),
        Shortcut("select.all", "a", PRIMARY, Action.SELECT_ALL, "Select all", R.string.images_history_select_all),
    )

    /** The action a press names, if any (the key as the table spells it, after [normalize]). */
    fun match(key: String, modifiers: Set<Modifier>): Action? = ALL.firstOrNull { it.key == key && it.modifiers == modifiers }?.action

    /** Ctrl and the + key (a keypad's, or a layout's own) is the table's Ctrl+Shift+= (iOS: the host's ⌘+ rule). */
    fun normalize(key: String, modifiers: Set<Modifier>): Pair<String, Set<Modifier>> =
        if (key == "+") "=" to modifiers + Modifier.SHIFT else key to modifiers

    /** What a key does now. */
    sealed interface Outcome {
        data class Run(val action: Action) : Outcome
        /** Taken and dropped: it never reaches a field or the system. */
        data object Swallow : Outcome
        /** Not taken: the key keeps its system (or field's) meaning. */
        data object Pass : Outcome
    }

    /** A command's settings: none open, open as they were, or holding a change that isn't in the image. */
    enum class Settings { NONE, OPEN, CHANGED }

    private fun settings(model: ImagesModel) = when {
        model.commandSettings == null -> Settings.NONE
        model.formChangeWaits -> Settings.CHANGED
        else -> Settings.OPEN
    }

    /** What Delete acts on: a selection's pixels, or the active layer. */
    enum class DeleteTarget { PIXELS, LAYER }

    /** Whether the engine's registry offers [id] and enables it now. */
    fun registryEnabled(state: ImagesState, id: String): Boolean =
        state.commands.firstOrNull { it.optString("id") == id }?.optBoolean("enabled") == true

    /**
     * With a selection, its pixels (`edit.clear`, only when the registry has it: else nothing); without one, in Move or the
     * Layers panel, the active layer as the canvas menu's Delete allows it (never the last layer).
     */
    fun deleteTarget(state: ImagesState): DeleteTarget? {
        if (state.document?.optBoolean("hasSelection") == true) return if (registryEnabled(state, "edit.clear")) DeleteTarget.PIXELS else null
        if (state.inspector != ImagesTools.Inspector.MOVE && state.inspector != ImagesTools.Inspector.LAYERS) return null
        return if (ImagesMenu.enabled(state, ImagesMenuAction.DELETE)) DeleteTarget.LAYER else null
    }

    /**
     * What [action] does now (iOS: shortcutOutcome). [typing]: a text field has the keys (a layer rename, or any focused field),
     * so every key is its own and Ctrl+Z undoes the text. A busy editor swallows the editing keys; tools, zoom and the colour
     * swap are view state and still run. Undo, Redo, Duplicate and Select All pass when their button or menu item would be off.
     * Ctrl+D with nothing to deselect is taken and does nothing, as cases.json says for both platforms (Android has no menu
     * Duplicate on Ctrl+D, but one rule keeps the table's word true and Ctrl+D from reaching a control behind the canvas).
     * An open command's [settings] swallow the editing keys too (they would leave them behind), and the tool keys once they
     * hold a change.
     */
    fun outcome(action: Action, state: ImagesState, typing: Boolean, settings: Settings = Settings.NONE): Outcome {
        if (typing) return Outcome.Pass
        if (action.editing && (state.busy || settings != Settings.NONE)) return Outcome.Swallow
        if (settings == Settings.CHANGED && action.tool) return Outcome.Swallow
        val run = when (action) {
            // Undo also clears Adjust's pending values; Redo waits while any are pending.
            Action.UNDO -> state.canUndoNow
            Action.REDO -> state.canRedoNow
            Action.DELETE_LAYER -> deleteTarget(state) != null
            Action.DUPLICATE_LAYER -> ImagesMenu.enabled(state, ImagesMenuAction.DUPLICATE)
            Action.SELECT_ALL -> registryEnabled(state, action.id)
            Action.DESELECT -> return if (registryEnabled(state, action.id)) Outcome.Run(action) else Outcome.Swallow
            else -> true
        }
        return if (run) Outcome.Run(action) else Outcome.Pass
    }

    /**
     * The panel and brush mode a tool key leads to; null for other keys. A tool key never closes its panel (a tile press does).
     * E: on wide the Erase tool (Paint erasing); on compact and tabletop (no Erase tile) Brush erasing, or Brush's Paint/Erase
     * toggled while Brush is open. B always paints.
     */
    fun pick(action: Action, inspector: ImagesTools.Inspector, erasing: Boolean, mode: ImagesLayoutMode): ImagesTools.Pick? = when (action) {
        Action.TOOL_ERASE -> ImagesTools.Pick(ImagesTools.Inspector.PAINT,
            if (mode != ImagesLayoutMode.WIDE && inspector == ImagesTools.Inspector.PAINT) !erasing else true)
        Action.TOOL_PAINT -> ImagesTools.Pick(ImagesTools.Inspector.PAINT, false)
        Action.TOOL_MOVE -> ImagesTools.Pick(ImagesTools.Inspector.MOVE, erasing)
        Action.TOOL_SELECTION -> ImagesTools.Pick(ImagesTools.Inspector.SELECTION, erasing)
        Action.TOOL_CROP -> ImagesTools.Pick(ImagesTools.Inspector.CROP, erasing)
        Action.TOOL_TEXT -> ImagesTools.Pick(ImagesTools.Inspector.TEXT, erasing)
        Action.TOOL_PATHS -> ImagesTools.Pick(ImagesTools.Inspector.PATHS, erasing)
        else -> null
    }

    /** The canvas toolbar's step a zoom key runs: Fit (zoom 1, pan reset), 100% (1 / fitScale), in ×1.5, out ÷1.5. */
    fun zoomStep(action: Action): ImagesCanvasZoom.Step? = when (action) {
        Action.ZOOM_FIT -> ImagesCanvasZoom.Step.FIT
        Action.ZOOM_ACTUAL -> ImagesCanvasZoom.Step.PERCENT_100
        Action.ZOOM_IN -> ImagesCanvasZoom.Step.IN
        Action.ZOOM_OUT -> ImagesCanvasZoom.Step.OUT
        else -> null
    }

    /**
     * The editor root's hardware keys. A key of the table runs (or is swallowed) as [outcome] says; anything else passes.
     * Meta chords are the system's. [typing]: the window's focused view is a text editor (a field in a panel); it counts only
     * while the root does not own the focus ([ownsFocus]). A layer rename ([ImagesModel.textEditing]) counts always. A held
     * key repeats only for Undo, Redo and the zoom steps; another's repeat is taken and does nothing. A zoom step runs on
     * the model's zoom (ImagesModel.zoom), as the bar under the canvas does.
     */
    fun handle(event: KeyEvent, model: ImagesModel, mode: ImagesLayoutMode,
               ownsFocus: Boolean = true, typing: Boolean = false): Outcome {
        if (event.action != KeyEvent.ACTION_DOWN || event.isMetaPressed || event.isFunctionPressed) return Outcome.Pass
        val state = model.state.value
        if (state.project == null) return Outcome.Pass
        val named = OfficeKeys.namedKey(event) ?: return Outcome.Pass
        val (key, modifiers) = normalize(named, OfficeKeys.modifiers(event))
        val action = match(key, modifiers) ?: return Outcome.Pass
        val outcome = outcome(action, state, typing = model.textEditing || (typing && !ownsFocus), settings(model))
        if (outcome is Outcome.Run) {
            if (event.repeatCount > 0 && !action.repeats) return Outcome.Swallow
            perform(action, model, mode)
        }
        return outcome
    }

    /** Runs [action] (its outcome already Run), as the tile, header button, toolbar or canvas menu item runs it. */
    fun perform(action: Action, model: ImagesModel, mode: ImagesLayoutMode) {
        val state = model.state.value
        pick(action, state.inspector, model.erasing, mode)?.let { pick ->
            model.erasing = pick.erasing
            if (pick.inspector != state.inspector || model.commandSettings != null) model.inspector(pick.inspector)
            return
        }
        zoomStep(action)?.let { model.zoom(it); return }
        when (action) {
            Action.SWAP_COLORS -> model.swapColors()
            Action.UNDO -> model.apply("""{"op":"undo"}""")
            Action.REDO -> model.apply("""{"op":"redo"}""")
            Action.DELETE_LAYER -> when (deleteTarget(state)) {
                DeleteTarget.PIXELS -> model.run("edit.clear")
                DeleteTarget.LAYER -> model.menuAction(ImagesMenuAction.DELETE)
                null -> Unit
            }
            Action.DUPLICATE_LAYER -> model.menuAction(ImagesMenuAction.DUPLICATE)
            Action.DESELECT, Action.SELECT_ALL -> model.run(action.id)
            else -> Unit
        }
    }

    /** The key code the Ctrl+/ helper shows for a table key. */
    fun keyCode(key: String): Int? = if (key == "-") KeyEvent.KEYCODE_MINUS else OfficeKeys.keyCode(key)

    /** One group per [Group], localized; hidden alternates left out (Slides' helper rule). */
    fun helperGroups(context: Context): List<KeyboardShortcutGroup> = Group.entries.map { group ->
        val items = ALL.filter { it.action.group == group && !it.hidden }.mapNotNull { item ->
            val code = keyCode(item.key) ?: return@mapNotNull null
            KeyboardShortcutInfo(context.getString(item.titleRes), code, OfficeKeys.meta(item.modifiers))
        }
        KeyboardShortcutGroup(context.getString(group.titleRes), items)
    }
}
