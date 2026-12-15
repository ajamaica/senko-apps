package com.usesenko.app.code.senko.cards

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.outlined.Undo
import androidx.compose.material.icons.outlined.CheckCircle
import androidx.compose.material.icons.outlined.Description
import androidx.compose.material.icons.outlined.HighlightOff
import androidx.compose.material.icons.outlined.Info
import androidx.compose.material.icons.outlined.WarningAmber
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.res.vectorResource
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.AnnotatedString
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.usesenko.app.R
import androidx.compose.ui.text.TextStyle
import com.usesenko.app.ui.theme.SenkoType
import com.usesenko.app.ui.theme.SenkoSpace
import com.usesenko.app.ui.theme.SenkoRadius
import com.usesenko.app.ui.theme.SenkoIconSize
import com.usesenko.app.ui.theme.SenkoBorder
import com.usesenko.app.code.core.CodeHunk

/**
 * A file Senko changed: its path, `+added −removed`, the changes (the first 3 open, the rest folded) and Open in Code,
 * Keep, Undo and Edit; a suggestion waiting for the person shows "Waiting for you" with Accept and Reject instead. Every
 * line is plain text: file names and code are never read as markup or links. iOS twin: CodeDiffCardView.swift.
 */
@Composable
fun CodeDiffCardView(
    card: CodeDiffCard,
    enabled: Boolean,
    undoOffered: Boolean,
    onOpen: (edit: Boolean) -> Unit,
    onKeep: () -> Unit,
    onUndo: () -> Unit,
    onAccept: () -> Unit,
    onReject: () -> Unit,
) {
    var showsAll by rememberSaveable { mutableStateOf(false) }
    Column(Modifier.codeCardSurface().testTag("code.card.diff"), verticalArrangement = Arrangement.spacedBy(10.dp)) {
        Header(card)
        Status(card)
        if (card.hunks.isNotEmpty() && card.state != CodeDiffCard.State.UNDONE && card.state != CodeDiffCard.State.REJECTED) {
            val shown = if (showsAll) card.hunks else card.hunks.take(OPEN_HUNKS)
            Column(verticalArrangement = Arrangement.spacedBy(6.dp)) { shown.forEach { CodeHunkView(it) } }
            if (card.hunks.size > OPEN_HUNKS && !showsAll) CodeCardButton(CodeCardAction.DIFF_MORE) { showsAll = true }
        }
        CodeCardButtonRow {
            when (card.state) {
                CodeDiffCard.State.PENDING -> {
                    CodeCardButton(CodeCardAction.DIFF_ACCEPT, primary = true, enabled = enabled, onClick = onAccept)
                    CodeCardButton(CodeCardAction.DIFF_REJECT, enabled = enabled, onClick = onReject)
                    CodeCardButton(CodeCardAction.DIFF_OPEN) { onOpen(false) }
                }
                CodeDiffCard.State.APPLIED, CodeDiffCard.State.KEPT, CodeDiffCard.State.ACCEPTED -> {
                    CodeCardButton(CodeCardAction.DIFF_OPEN) { onOpen(false) }
                    if (card.state == CodeDiffCard.State.APPLIED) CodeCardButton(CodeCardAction.DIFF_KEEP, enabled = enabled, onClick = onKeep)
                    if (undoOffered) CodeCardButton(CodeCardAction.DIFF_UNDO, enabled = enabled, onClick = onUndo)
                    CodeCardButton(CodeCardAction.DIFF_EDIT) { onOpen(true) }
                }
                else -> CodeCardButton(CodeCardAction.DIFF_OPEN) { onOpen(false) }
            }
        }
    }
}

private const val OPEN_HUNKS = 3
/** Lines drawn per change; the rest are counted. */
private const val LINES_PER_HUNK = 12

@Composable
private fun Header(card: CodeDiffCard) {
    Row(verticalAlignment = Alignment.CenterVertically) {
        Icon(Icons.Outlined.Description, null, Modifier.size(SenkoIconSize.inline), tint = MaterialTheme.colorScheme.onSurfaceVariant)
        Spacer(Modifier.width(8.dp))
        CodeLeftToRight {
            Text(CodeVisibleText.annotated(card.path, MaterialTheme.colorScheme.primary), Modifier.weight(1f).testTag("code.card.diff.path"),
                style = MaterialTheme.typography.titleSmall, color = MaterialTheme.colorScheme.onSurface, maxLines = 2,
                overflow = TextOverflow.MiddleEllipsis)
        }
        if (!card.truncated || card.added + card.removed > 0) {
            val spoken = stringResource(R.string.code_card_counts, card.added, card.removed)
            // Left to right in every language: `+2 −0`, never `0− 2+` (the signs and digits have no direction of their own).
            CodeLeftToRight {
                Row(Modifier.padding(start = SenkoSpace.s8).testTag("code.card.diff.counts").clearAndSetSemantics { contentDescription = spoken }) {
                    val counts = SenkoType.emphasis(SenkoType.footnote).copy(fontFamily = FontFamily.Monospace)
                    Text("+${card.added}", color = CodeDiffColors.addedText(), style = counts)
                    Spacer(Modifier.width(SenkoSpace.s6))
                    Text("−${card.removed}", color = CodeDiffColors.removedText(), style = counts)
                }
            }
        }
    }
}

/** The line under the path for every state but a plain applied edit. */
@Composable
private fun Status(card: CodeDiffCard) {
    val dropped = card.detailsDropped && card.state in setOf(CodeDiffCard.State.APPLIED, CodeDiffCard.State.KEPT, CodeDiffCard.State.ACCEPTED)
    val (icon, text) = if (dropped) Icons.Outlined.Info to R.string.code_card_details_dropped else when (card.state) {
        CodeDiffCard.State.APPLIED -> if (card.truncated) Icons.Outlined.WarningAmber to R.string.code_card_too_many else return
        CodeDiffCard.State.KEPT -> Icons.Outlined.CheckCircle to R.string.code_card_reviewed
        CodeDiffCard.State.UNDONE -> Icons.AutoMirrored.Outlined.Undo to R.string.code_card_undone
        CodeDiffCard.State.UNDO_REFUSED -> Icons.Outlined.WarningAmber to when (card.refusal) {
            CodeUndoRefusal.UNAVAILABLE -> R.string.code_card_refused_unavailable
            CodeUndoRefusal.FAILED -> R.string.code_card_refused_failed
            else -> R.string.code_card_refused_changed
        }
        CodeDiffCard.State.PENDING -> null to R.string.code_card_waiting_for_you
        CodeDiffCard.State.ACCEPTED -> Icons.Outlined.CheckCircle to R.string.code_card_accepted
        CodeDiffCard.State.REJECTED -> Icons.Outlined.HighlightOff to R.string.code_card_rejected
        CodeDiffCard.State.OUT_OF_DATE -> Icons.Outlined.WarningAmber to R.string.code_card_out_of_date
    }
    val pending = card.state == CodeDiffCard.State.PENDING
    Row(Modifier.semantics(mergeDescendants = true) {}.testTag("code.card.diff.state"), verticalAlignment = Alignment.CenterVertically) {
        if (icon != null) Icon(icon, null, Modifier.size(SenkoIconSize.inline), tint = MaterialTheme.colorScheme.onSurfaceVariant)
        else Icon(ImageVector.vectorResource(R.drawable.senko_mark), null, Modifier.size(SenkoIconSize.inline), tint = MaterialTheme.colorScheme.primary)
        Spacer(Modifier.width(6.dp))
        Text(stringResource(text), style = MaterialTheme.typography.bodySmall,
            fontWeight = if (pending) FontWeight.Medium else FontWeight.Normal,
            color = if (pending) MaterialTheme.colorScheme.onSurface else MaterialTheme.colorScheme.onSurfaceVariant)
    }
}

/** One change: its context lines, the removed lines (−, warm) and the added ones (+, sage), each cut to one line. */
@Composable
fun CodeHunkView(hunk: CodeHunk) {
    val rows = remember(hunk) {
        hunk.before.map { 0 to it } + hunk.old.map { -1 to it } + hunk.new.map { 1 to it } + hunk.after.map { 0 to it }
    }
    val shown = rows.take(LINES_PER_HUNK)
    val shape = RoundedCornerShape(SenkoRadius.sm)
    // style: exception (Markdown and code: the hunk's lines in their own monospaced 12 on 17 face)
    val line = TextStyle(fontFamily = FontFamily.Monospace, fontSize = 12.sp, lineHeight = 17.sp)
    val removedLabel = R.string.code_card_removed_line
    val addedLabel = R.string.code_card_added_line
    Column(Modifier.fillMaxWidth().background(MaterialTheme.colorScheme.background, shape)
        .border(SenkoBorder.hairline, MaterialTheme.colorScheme.outlineVariant, shape).padding(bottom = 4.dp).testTag("code.card.diff.hunk")) {
        // The first row shown: the context above the change.
        Text(stringResource(R.string.code_card_line, maxOf(0, hunk.newStart - hunk.before.size) + 1), Modifier.padding(horizontal = 8.dp, vertical = 4.dp),
            style = MaterialTheme.typography.labelSmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
        CodeLeftToRight {
            for ((kind, text) in shown) {
                val spoken = when (kind) {
                    -1 -> stringResource(removedLabel, text)
                    1 -> stringResource(addedLabel, text)
                    else -> text
                }
                val background = when (kind) { -1 -> CodeDiffColors.removed(); 1 -> CodeDiffColors.added(); else -> androidx.compose.ui.graphics.Color.Transparent }
                Row(Modifier.fillMaxWidth().background(background).padding(horizontal = 8.dp, vertical = 1.dp).clearAndSetSemantics { contentDescription = spoken }) {
                    Text(when (kind) { -1 -> "−"; 1 -> "+"; else -> " " }, style = line,
                        color = when (kind) { -1 -> CodeDiffColors.removedText(); 1 -> CodeDiffColors.addedText(); else -> MaterialTheme.colorScheme.onSurfaceVariant })
                    Spacer(Modifier.width(6.dp))
                    // Hidden characters show as escapes, as in the approval card: the file's text is never rewritten.
                    Text(if (text.isEmpty()) AnnotatedString(" ") else CodeVisibleText.annotated(text, MaterialTheme.colorScheme.primary), style = line, maxLines = 1, softWrap = false, overflow = TextOverflow.Ellipsis,
                        color = if (kind == 0) MaterialTheme.colorScheme.onSurfaceVariant else MaterialTheme.colorScheme.onSurface)
                }
            }
        }
        if (rows.size > shown.size) {
            Text(stringResource(R.string.code_card_more_lines, rows.size - shown.size), Modifier.padding(horizontal = 8.dp, vertical = 4.dp),
                style = MaterialTheme.typography.labelSmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
        }
    }
}
