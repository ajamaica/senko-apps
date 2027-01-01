package com.usesenko.app.images.ui

import androidx.annotation.StringRes
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.Image
import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.stringResource
import com.usesenko.app.images.ImagesModel
import com.usesenko.app.images.ImagesState
import com.usesenko.app.ui.editor.EditorHistoryList
import com.usesenko.app.ui.editor.EditorHistoryRow
import com.usesenko.app.ui.editor.EditorHistorySheet
import com.usesenko.app.ui.editor.EditorHistoryState

/**
 * The History panel's step labels: the engine's label (Photoshop's words, "Brightness/Contrast") to the title the row shows
 * ("Brightness and contrast", a string resource) and whether the step is Senko's (an agent batch, "Senko Edit"). The table is
 * [ImagesHistoryLabelTable], which mirrors src/shared/images/ui/history-labels.json. iOS twin: ImagesHistoryLabels.
 */
object ImagesHistoryLabels {
    data class Entry(val title: String, @StringRes val titleRes: Int, val senko: Boolean = false)

    val all: Map<String, Entry> get() = ImagesHistoryLabelTable.all

    /** The rows for a document's `history` (oldest first, the current step last) and `redoHistory` (next redo first). */
    fun rows(history: List<String>, redo: List<String>): List<ImagesHistoryRow> {
        val current = history.size - 1
        return history.mapIndexed { index, label -> ImagesHistoryRow(index, label, if (index == current) ImagesHistoryState.CURRENT else ImagesHistoryState.PAST) } +
            redo.mapIndexed { offset, label -> ImagesHistoryRow(history.size + offset, label, ImagesHistoryState.REDO) }
    }
}

enum class ImagesHistoryState { PAST, CURRENT, REDO }

/** One History row: [index] is what `senko.history.jump` takes (0 is the oldest step still kept). */
data class ImagesHistoryRow(val index: Int, val label: String, val state: ImagesHistoryState) {
    val tag get() = "images.history.row.$index"
    private val entry get() = ImagesHistoryLabels.all[label]
    /** The English title; null for a label the table does not know (shown verbatim). */
    val title get() = entry?.title
    @get:StringRes val titleRes get() = entry?.titleRes
    val senko get() = entry?.senko ?: false
    /** The step that opened the image. Bounded history trims old steps, so row 0 is not always this. */
    val opened get() = label == "Open"
}

private fun org.json.JSONArray?.strings(): List<String> = if (this == null) emptyList() else (0 until length()).map { optString(it) }

/** The document's History rows: every step oldest first, the current one last of the past, then the redo steps. */
fun ImagesState.historyRows(): List<ImagesHistoryRow> =
    document?.let { ImagesHistoryLabels.rows(it.optJSONArray("history").strings(), it.optJSONArray("redoHistory").strings()) }.orEmpty()

/** The kit's row: the title localised in the composition (a label the table does not know shows verbatim); the step that opened the image is the base. */
@Composable
private fun List<ImagesHistoryRow>.editorRows(): List<EditorHistoryRow> = map { row ->
    val state = when (row.state) {
        ImagesHistoryState.PAST -> EditorHistoryState.PAST
        ImagesHistoryState.CURRENT -> EditorHistoryState.CURRENT
        ImagesHistoryState.REDO -> EditorHistoryState.REDO
    }
    EditorHistoryRow(row.index, row.titleRes?.let { stringResource(it) } ?: row.label, state, row.senko, row.opened)
}

/**
 * History: every step of the image, newest at the bottom: the shared EditorHistoryList over Photos' rows (tags `images.history`,
 * `images.history.row.<n>`). The phone shows it as a sheet (⋯ › History…); wide layouts as a tab. iOS twin: ImagesHistoryPanel.
 */
@Composable
fun ImagesHistoryPanel(state: ImagesState, model: ImagesModel, modifier: Modifier = Modifier) {
    EditorHistoryList(state.historyRows().editorRows(), "images.history", Icons.Outlined.Image, { model.jumpHistory(it) }, modifier, enabled = !state.busy && model.commandSettings == null)
}

/** The phone's History sheet (⋯ › History…): the panel over a sheet, the canvas live behind it. */
@Composable
fun ImagesHistorySheet(state: ImagesState, model: ImagesModel, onDismiss: () -> Unit) {
    EditorHistorySheet(state.historyRows().editorRows(), "images.history", Icons.Outlined.Image, { model.jumpHistory(it) }, onDismiss, enabled = !state.busy && model.commandSettings == null)
}
