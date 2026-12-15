package com.usesenko.app.decks.office

import android.content.Context
import android.view.KeyEvent
import android.view.KeyboardShortcutGroup
import android.view.KeyboardShortcutInfo
import androidx.annotation.StringRes
import com.usesenko.app.R
import com.usesenko.app.decks.DeckModel
import com.usesenko.app.office.core.OfficeShortcuts
import com.usesenko.app.office.core.OfficeShortcuts.SlideCommand
import com.usesenko.app.office.core.OfficeShortcuts.SlideGroup
import com.usesenko.app.office.editor.OfficeKeys
import org.json.JSONObject

/**
 * What each Slides shortcut does (spec §5.3; S3 plan rulings 3–7, 21, 22): the catalog command and its params for the
 * selection; swallowed while a task runs; or not taken when the key does nothing now (an arrow keeps moving the focus).
 * [enabled] is the engine's enabled command ids in the last snapshot (`DeckModel.enabledCommands`), `busy` whether a task
 * runs. Pure; pinned by src/shared/decks/ui/shortcuts.json `perform` and `deliveries`. iOS twin: SlideKeys.swift. [handle]
 * reads the editor root's key events through these rules; [helperGroups] lists the table in Android's Meta+/ helper.
 */
object SlideKeys {
    sealed interface Action {
        /** `DeckModel.command(id, JSONObject(params))`; numbers are Double. */
        data class Run(val id: String, val params: Map<String, Any> = emptyMap()) : Action
        /** Play from Start (`DeckModel.show("start")`). */
        data object Play : Action
    }

    /** What a key does now. */
    sealed interface Outcome {
        data class Run(val action: Action) : Outcome
        /** Taken and dropped: it would run something, but a task is running (ruling 22); it never reaches the focus or the system. */
        data object Swallow : Outcome
        /** Not taken: the key does nothing now, so it keeps its system meaning. */
        data object Pass : Outcome
    }

    /** Points per nudge: an arrow 1, with Shift 10 (ruling 3). */
    const val NUDGE = 1.0
    const val FAR_NUDGE = 10.0

    /** Seconds within which a second, non-repeat delivery of the same command is the same press (ruling 21). */
    const val DUPLICATE_WINDOW = 0.05

    private val FORMATS = setOf(SlideSelectionFormat.Kind.TEXT, SlideSelectionFormat.Kind.SHAPE, SlideSelectionFormat.Kind.TABLE)

    /** What [command] would run for the selection, whatever the engine has enabled (the catalog test reads this). */
    fun intent(command: SlideCommand, format: SlideSelectionFormat, slide: Int): Action? {
        val selected = format.kind != SlideSelectionFormat.Kind.NONE
        return when (command) {
            SlideCommand.BOLD -> if (format.kind in FORMATS) Action.Run("format.bold", mapOf("on" to !format.bold)) else null
            SlideCommand.ITALIC -> if (format.kind in FORMATS) Action.Run("format.italic", mapOf("on" to !format.italic)) else null
            SlideCommand.UNDERLINE -> if (format.kind in FORMATS) Action.Run("format.underline", mapOf("on" to !format.underline)) else null
            SlideCommand.CUT -> Action.Run("edit.cut")
            SlideCommand.COPY -> Action.Run("edit.copy")
            SlideCommand.PASTE -> Action.Run("edit.paste")
            SlideCommand.DUPLICATE -> Action.Run(if (selected) "edit.duplicate" else "slide.duplicate")
            SlideCommand.UNDO -> Action.Run("edit.undo")
            SlideCommand.REDO -> Action.Run("edit.redo")
            SlideCommand.SELECT_ALL -> Action.Run("edit.selectAll")
            SlideCommand.DELETE -> if (selected) Action.Run("edit.delete") else null
            SlideCommand.NUDGE_LEFT, SlideCommand.NUDGE_RIGHT, SlideCommand.NUDGE_UP, SlideCommand.NUDGE_DOWN,
            SlideCommand.NUDGE_LEFT_FAR, SlideCommand.NUDGE_RIGHT_FAR, SlideCommand.NUDGE_UP_FAR, SlideCommand.NUDGE_DOWN_FAR -> {
                val step = offset(command)
                if (!selected || format.kind == SlideSelectionFormat.Kind.TEXT || step == null) null
                else Action.Run("arrange.nudge", mapOf("dx" to step.first, "dy" to step.second))
            }
            SlideCommand.GROUP -> Action.Run("arrange.group")
            SlideCommand.UNGROUP -> Action.Run("arrange.ungroup")
            SlideCommand.NEW_SLIDE -> Action.Run("slide.new", mapOf("at" to (slide + 1).toDouble()))
            SlideCommand.PLAY -> Action.Play
        }
    }

    /** [intent] when the engine has its command enabled (Play needs nothing); null otherwise. */
    fun action(command: SlideCommand, format: SlideSelectionFormat, slide: Int, enabled: Set<String>): Action? =
        when (val planned = intent(command, format, slide)) {
            is Action.Run -> planned.takeIf { it.id in enabled }
            Action.Play -> Action.Play
            null -> null
        }

    /** Run it; swallow it while a task runs (it would run when idle); or pass it on (ruling 22). */
    fun outcome(command: SlideCommand, format: SlideSelectionFormat, slide: Int, enabled: Set<String>, busy: Boolean): Outcome {
        val action = action(command, format, slide, enabled) ?: return Outcome.Pass
        return if (busy) Outcome.Swallow else Outcome.Run(action)
    }

    /** A nudge's step in points (dx to dy); null for every other command. */
    fun offset(command: SlideCommand): Pair<Double, Double>? = when (command) {
        SlideCommand.NUDGE_LEFT -> -NUDGE to 0.0
        SlideCommand.NUDGE_RIGHT -> NUDGE to 0.0
        SlideCommand.NUDGE_UP -> 0.0 to -NUDGE
        SlideCommand.NUDGE_DOWN -> 0.0 to NUDGE
        SlideCommand.NUDGE_LEFT_FAR -> -FAR_NUDGE to 0.0
        SlideCommand.NUDGE_RIGHT_FAR -> FAR_NUDGE to 0.0
        SlideCommand.NUDGE_UP_FAR -> 0.0 to -FAR_NUDGE
        SlideCommand.NUDGE_DOWN_FAR -> 0.0 to FAR_NUDGE
        else -> null
    }

    /** A held key repeats only for the nudges, Undo and Redo (Sheets' rule). */
    fun repeats(command: SlideCommand): Boolean = offset(command) != null || command == SlideCommand.UNDO || command == SlideCommand.REDO

    /**
     * Whether one delivery of [command] runs (ruling 21): a held key's repeat runs only for a repeating command and is never
     * taken for a duplicate; a delivery that isn't a repeat, within [DUPLICATE_WINDOW] seconds of the last run of the same
     * command, is the same press arriving twice and is dropped. [sinceLast]: seconds since [command] last ran; null if it hasn't.
     * A negative gap (an event older than that run: synthetic, eventTime 0) is not the same press, so it runs.
     */
    fun runs(command: SlideCommand, repeat: Boolean, sinceLast: Double?): Boolean = when {
        repeat -> repeats(command)
        sinceLast == null -> true
        else -> sinceLast < 0 || sinceLast >= DUPLICATE_WINDOW
    }

    private const val PLATFORM = "android"

    /** The last command a key ran and its event time (ms), for [runs]. */
    private var lastRun: Pair<SlideCommand, Long>? = null

    /**
     * The editor root's hardware keys (spec §5.3): a key in [OfficeShortcuts.SLIDES] runs its command on [model]. True when
     * taken — also a held one-shot key's repeat and a second delivery of one press (ruling 21), and any key the editor would
     * take while a task runs (ruling 22), all of which then do nothing. False for anything else: Meta chords are the system's
     * (ruling 23), a key that does nothing now keeps its meaning, and the arrows nudge only while the editor root itself has
     * the focus ([ownsFocus]; ruling 5, pre-flight D13), so with a control focused they move the focus. While a text input is
     * being edited ([typing]: the speaker notes, a field in a panel) every key is the field's and the system's, Backspace,
     * Delete, the edit chords, F5 and Ctrl+Enter included (ruling 14; iOS: the key host's text-input guard).
     */
    fun handle(event: KeyEvent, model: DeckModel, ownsFocus: Boolean = true, typing: Boolean = false): Boolean {
        if (event.action != KeyEvent.ACTION_DOWN || event.isMetaPressed || typing || !model.opened) return false
        val key = namedKey(event) ?: return false
        val command = OfficeShortcuts.matchSlide(key, OfficeKeys.modifiers(event), PLATFORM) ?: return false
        if (offset(command) != null && !ownsFocus) return false
        return when (val outcome = outcome(command, model.selectionFormat, model.currentSlide, model.enabledCommands, model.busy)) {
            Outcome.Pass -> false
            Outcome.Swallow -> true
            is Outcome.Run -> {
                val sinceLast = lastRun?.takeIf { it.first == command }?.let { (event.eventTime - it.second) / 1000.0 }
                if (runs(command, event.repeatCount > 0, sinceLast)) {
                    lastRun = command to event.eventTime
                    when (val action = outcome.action) {
                        is Action.Run -> model.command(action.id, JSONObject(action.params))
                        Action.Play -> model.show("start")
                    }
                }
                true
            }
        }
    }

    /** The key as the table names it: F5 here (ruling 16), every other key as [OfficeKeys.namedKey] reads it. */
    fun namedKey(event: KeyEvent): String? = if (event.keyCode == KeyEvent.KEYCODE_F5) "f5" else OfficeKeys.namedKey(event)

    /** The key code the Meta+/ helper shows for a table key. */
    fun keyCode(key: String): Int? = if (key == "f5") KeyEvent.KEYCODE_F5 else OfficeKeys.keyCode(key)

    /** One group per SlideGroup, localized; hidden keys left out (Docs' and Sheets' helper rule). */
    fun helperGroups(context: Context): List<KeyboardShortcutGroup> = SlideGroup.entries.map { group ->
        val items = OfficeShortcuts.SLIDES.filter { it.group == group }.flatMap { shortcut ->
            shortcut.keys.filter { !it.hidden && PLATFORM in it.platforms }.mapNotNull { key ->
                val code = keyCode(key.key) ?: return@mapNotNull null
                KeyboardShortcutInfo(context.getString(title(shortcut.command)), code, OfficeKeys.meta(key.modifiers))
            }
        }
        KeyboardShortcutGroup(context.getString(groupTitle(group)), items)
    }

    @StringRes fun groupTitle(group: SlideGroup): Int = when (group) {
        SlideGroup.FORMAT -> R.string.deck_format
        SlideGroup.CLIPBOARD -> R.string.deck_shortcuts_clipboard
        SlideGroup.EDIT -> R.string.deck_shortcuts_edit
        SlideGroup.ARRANGE -> R.string.deck_tool_arrange
        SlideGroup.SLIDES -> R.string.deck_shortcuts_slides
    }

    /** The command's label: its button's or menu item's own string. */
    @StringRes fun title(command: SlideCommand): Int = when (command) {
        SlideCommand.BOLD -> R.string.office_bold
        SlideCommand.ITALIC -> R.string.office_italic
        SlideCommand.UNDERLINE -> R.string.office_underline
        SlideCommand.CUT -> R.string.deck_tool_cut
        SlideCommand.COPY -> R.string.deck_tool_copy
        SlideCommand.PASTE -> R.string.deck_tool_paste
        SlideCommand.DUPLICATE -> R.string.deck_duplicate
        SlideCommand.UNDO -> R.string.office_undo
        SlideCommand.REDO -> R.string.office_redo
        SlideCommand.SELECT_ALL -> android.R.string.selectAll
        SlideCommand.DELETE -> R.string.office_delete
        SlideCommand.NUDGE_LEFT -> R.string.deck_key_nudge_left
        SlideCommand.NUDGE_RIGHT -> R.string.deck_key_nudge_right
        SlideCommand.NUDGE_UP -> R.string.deck_key_nudge_up
        SlideCommand.NUDGE_DOWN -> R.string.deck_key_nudge_down
        SlideCommand.NUDGE_LEFT_FAR -> R.string.deck_key_nudge_left_far
        SlideCommand.NUDGE_RIGHT_FAR -> R.string.deck_key_nudge_right_far
        SlideCommand.NUDGE_UP_FAR -> R.string.deck_key_nudge_up_far
        SlideCommand.NUDGE_DOWN_FAR -> R.string.deck_key_nudge_down_far
        SlideCommand.GROUP -> R.string.deck_arrange_group
        SlideCommand.UNGROUP -> R.string.deck_arrange_ungroup
        SlideCommand.NEW_SLIDE -> R.string.deck_new_slide_menu
        SlideCommand.PLAY -> R.string.deck_play_start
    }
}
