package com.usesenko.app.ui.editor.panel

import androidx.compose.ui.graphics.vector.ImageVector
import kotlinx.coroutines.flow.MutableStateFlow

/** The chip above the panel's composer: what the next message is about ("Slide 3", "Cells B2:D9"). */
data class EditorPanelChip(val label: String)

/**
 * One empty-state row of the panel (an icon and a label): a tap sends [prompt] as the user's message, or, when [sends] is
 * false (it needs more from the user, as Find's search term), puts it in the composer to finish. Both are in the app's
 * language; the editor offers only the ones that fit what is on screen (iOS twin: EditorPanelSuggestion).
 */
data class EditorPanelSuggestion(
    val id: String,
    val label: String,
    val icon: ImageVector,
    val prompt: String,
    val sends: Boolean = true,
)

/** The "Updated by Senko" row's Undo. */
sealed interface EditorPanelUndo {
    /** No Senko change to show: the row is hidden. */
    data object None : EditorPanelUndo

    /** The latest Senko change can be undone. */
    data object Available : EditorPanelUndo

    /** The row shows, Undo is off, and this is why. */
    data class Unavailable(val reason: String) : EditorPanelUndo
}

/**
 * What the editor tells the Ask Senko chat panel. The editor owns it and the panel reads it; the scripted host and the
 * debug playground drive it too. iOS twin: EditorPanelState.swift.
 */
class EditorPanelState(
    contextLine: String = "",
    chip: EditorPanelChip? = null,
    senkoEditing: Boolean = false,
    undo: EditorPanelUndo = EditorPanelUndo.None,
    /** The chip's X was tapped. */
    var onRemoveChip: () -> Unit = {},
    /** "Undo" was tapped. */
    var onUndo: () -> Unit = {},
) {
    /** "Editing Slide 3 of Q3 review": the line under the panel's title. */
    val contextLine = MutableStateFlow(contextLine)
    val chip = MutableStateFlow(chip)

    /** Senko is changing the document now: the panel collapses (once per message). */
    val senkoEditing = MutableStateFlow(senkoEditing)
    val undo = MutableStateFlow(undo)

    /** A line under "Updated by Senko" while it shows (Code: "Changes made by commands stay"). Null, the default: none. */
    val updatedNote = MutableStateFlow<String?>(null)

    /** Shown while the chat has no messages yet (spec 2026-11-25 §4.5). */
    val suggestions = MutableStateFlow<List<EditorPanelSuggestion>>(emptyList())
}
