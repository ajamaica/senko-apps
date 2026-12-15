package com.usesenko.app.ui.editor

import com.usesenko.app.ui.components.SenkoActionButton
import com.usesenko.app.ui.components.SenkoActionKind
import com.usesenko.app.ui.components.SenkoActionSize
import com.usesenko.app.ui.theme.SenkoBorder
import com.usesenko.app.ui.theme.SenkoRadius
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.asPaddingValues
import androidx.compose.foundation.layout.navigationBars
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.Check
import androidx.compose.material3.BottomSheetDefaults
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.ModalBottomSheet
import androidx.compose.material3.Text
import androidx.compose.material3.rememberModalBottomSheetState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.stateDescription
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import com.usesenko.app.R
import com.usesenko.app.ui.theme.SenkoIconSize

enum class EditorHistoryState { PAST, CURRENT, REDO }

/**
 * One History row. [index] is what the editor's jump takes: 0 is the base (the opened image or project), k is the state after
 * `past[k - 1]`, and `past.size + j` the state after redo step j. [label] is the shown text, already localised. iOS twin: EditorHistoryRow.
 */
data class EditorHistoryRow(val index: Int, val label: String, val state: EditorHistoryState, val senko: Boolean, val isBase: Boolean) {
    companion object {
        /** The rows for a history: [past] oldest first (its last is the current step), [redo] next-redo first. [label] maps an engine label to the shown text, [senko] marks Senko's own steps; the base row shows [base] as is. */
        fun rows(past: List<String>, redo: List<String>, base: String, label: (String) -> String, senko: (String) -> Boolean = { false }): List<EditorHistoryRow> {
            val current = past.size
            return listOf(EditorHistoryRow(0, base, if (current == 0) EditorHistoryState.CURRENT else EditorHistoryState.PAST, senko = false, isBase = true)) +
                past.mapIndexed { offset, step ->
                    val index = offset + 1
                    EditorHistoryRow(index, label(step), if (index == current) EditorHistoryState.CURRENT else EditorHistoryState.PAST, senko(step), false)
                } +
                redo.mapIndexed { offset, step -> EditorHistoryRow(current + 1 + offset, label(step), EditorHistoryState.REDO, senko(step), false) }
        }
    }
}

/**
 * History: every step, newest at the bottom. The current step takes the primary fill and outline (and is selected, not a button:
 * the document is already there), the undone steps below it are greyed (a tap redoes up to one), and a tap on an earlier step
 * undoes back to it. A busy list ([enabled] false) blocks taps without dimming. Tags: the list is [tagPrefix], a row
 * `tagPrefix.row.<n>`. iOS twin: EditorHistoryList.
 */
@Composable
fun EditorHistoryList(rows: List<EditorHistoryRow>, tagPrefix: String, baseIcon: ImageVector, onJump: (Int) -> Unit,
                      modifier: Modifier = Modifier, enabled: Boolean = true, contentPadding: PaddingValues = PaddingValues()) {
    val list = rememberLazyListState()
    val current = rows.indexOfFirst { it.state == EditorHistoryState.CURRENT }
    // Scroll to the current step when the list opens and whenever the rows change (a jump, an edit, an undo).
    LaunchedEffect(current, rows) { if (current >= 0) list.scrollToItem((current - 2).coerceAtLeast(0)) }
    LazyColumn(modifier.testTag(tagPrefix), state = list, contentPadding = contentPadding, verticalArrangement = Arrangement.spacedBy(2.dp)) {
        items(rows, key = { it.index }) { row -> EditorHistoryRowView(row, "$tagPrefix.row.${row.index}", baseIcon, enabled) { onJump(row.index) } }
    }
}

@Composable
private fun EditorHistoryRowView(row: EditorHistoryRow, tag: String, baseIcon: ImageVector, enabled: Boolean, onJump: () -> Unit) {
    val current = row.state == EditorHistoryState.CURRENT
    val primary = MaterialTheme.colorScheme.primary
    val ink = when (row.state) {
        EditorHistoryState.REDO -> MaterialTheme.colorScheme.onSurfaceVariant.copy(alpha = .6f)
        EditorHistoryState.CURRENT -> primary
        EditorHistoryState.PAST -> MaterialTheme.colorScheme.onSurface
    }
    val shape = RoundedCornerShape(SenkoRadius.md)
    val undone = stringResource(R.string.editor_history_undone)
    val currentStep = stringResource(R.string.editor_history_current)
    // The current row is where the document already is: a tap would only cost a revision, so it is a selected row, not a
    // button. A busy list is not `enabled = false` on the rows: that would dim them (and read "disabled").
    val tap = if (current) Modifier else Modifier.clickable(role = Role.Button, onClick = { if (enabled) onJump() })
    Row(Modifier.fillMaxWidth().heightIn(min = 48.dp).clip(shape)
        .background(if (current) primary.copy(alpha = .12f) else Color.Transparent, shape)
        .then(if (current) Modifier.border(SenkoBorder.regular, primary, shape) else Modifier)
        .then(tap)
        .semantics(mergeDescendants = true) {
            selected = current
            if (current) stateDescription = currentStep else if (row.state == EditorHistoryState.REDO) stateDescription = undone
        }
        .testTag(tag).padding(horizontal = 12.dp),
        verticalAlignment = Alignment.CenterVertically) {
        Box(Modifier.size(24.dp), contentAlignment = Alignment.Center) {
            when {
                row.senko -> Icon(painterResource(R.drawable.senko_mark), null, Modifier.size(SenkoIconSize.control).alpha(if (row.state == EditorHistoryState.REDO) .45f else 1f)
                    .testTag("$tag.senko"), tint = Color.Unspecified)
                row.isBase -> Icon(baseIcon, null, Modifier.size(SenkoIconSize.control), tint = ink)
                else -> Box(Modifier.size(6.dp).background(ink, CircleShape))
            }
        }
        Spacer(Modifier.width(12.dp))
        Text(row.label, Modifier.weight(1f), color = ink, style = MaterialTheme.typography.bodyLarge,
            fontWeight = if (current) FontWeight.SemiBold else FontWeight.Normal, maxLines = 2, overflow = TextOverflow.Ellipsis)
    }
}

/**
 * The phone's History sheet: the list over a sheet, the canvas live behind it. The list's foot clears the navigation bar (its
 * last row scrolls above it). [cap]: the sheet's most height (an editor's tabletop flat half); null lets it grow to the
 * window. Tags: the sheet is `tagPrefix.sheet`, its drag handle (the sheet's top) `tagPrefix.handle`, Done `tagPrefix.done`. iOS twin:
 * EditorHistorySheet.
 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun EditorHistorySheet(rows: List<EditorHistoryRow>, tagPrefix: String, baseIcon: ImageVector, onJump: (Int) -> Unit, onDismiss: () -> Unit,
                       enabled: Boolean = true, cap: Dp? = null) {
    val navigation = WindowInsets.navigationBars.asPaddingValues().calculateBottomPadding()
    // No partial step: a half-open sheet cut the list (and its inset) at the window's foot, the current row under the
    // navigation bar. A short list still opens at its own height; a long one opens taller (at most [cap]) and scrolls.
    ModalBottomSheet(onDismissRequest = onDismiss, sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true),
        modifier = Modifier.testTag("$tagPrefix.sheet"), dragHandle = { BottomSheetDefaults.DragHandle(Modifier.testTag("$tagPrefix.handle")) }) {
        // The cap is on the content, less the drag handle and the navigation bar the sheet's window keeps under it: a cap on
        // the sheet itself would be the height its anchors are measured in, and would lift it.
        Column(if (cap != null) Modifier.heightIn(max = (cap - HISTORY_SHEET_HANDLE - navigation).coerceAtLeast(HISTORY_SHEET_MIN)) else Modifier) {
            Row(Modifier.fillMaxWidth().padding(start = 20.dp, end = 8.dp), verticalAlignment = Alignment.CenterVertically) {
                Text(stringResource(R.string.editor_history_title), Modifier.weight(1f), style = MaterialTheme.typography.titleLarge, fontWeight = FontWeight.SemiBold)
                SenkoActionButton(stringResource(R.string.editor_done), Icons.Outlined.Check, onDismiss, SenkoActionKind.Secondary,
                    SenkoActionSize.Compact, modifier = Modifier.testTag("$tagPrefix.done"))
            }
            EditorHistoryList(rows, tagPrefix, baseIcon, onJump, Modifier.weight(1f, fill = false).padding(horizontal = 16.dp), enabled,
                contentPadding = PaddingValues(bottom = 16.dp + navigation))
        }
    }
}

/** The sheet's drag handle (Material's: 22 + 4 + 22). */
private val HISTORY_SHEET_HANDLE = 48.dp
/** A capped sheet keeps at least its header and a row. */
private val HISTORY_SHEET_MIN = 60.dp
