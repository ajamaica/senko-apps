package com.usesenko.app.code.ui

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Lock
import androidx.compose.material.icons.outlined.Lock
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.style.TextDirection
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import com.usesenko.app.R
import com.usesenko.app.ui.components.SenkoSpinner
import com.usesenko.app.code.core.CodeLineCache
import com.usesenko.app.code.core.CodePeekTab
import com.usesenko.app.code.core.CodeSel
import com.usesenko.app.code.core.CodeStyledLine
import com.usesenko.app.code.senko.cards.CodeVisibleText
import com.usesenko.app.ui.theme.SenkoIconSize

/**
 * A file outside the project, shown in its own tab ([CodePeekTab]): a lock, its file name, a plain line saying what it is,
 * and its text in the editor's read-only drawing: plain text with no highlighting, every hidden, bidi or control character
 * drawn as a visible escape, the location's range selected. The text view is not the workspace's editor: its own state over
 * the peek's own lines, no engine buffer, no keyboard bar, no Ask Senko, no link, and typing in it changes nothing. Nothing
 * of it is saved, added to the project, searchable by Senko's tools or put in any context sent to Senko; it goes when its
 * tab closes. `code.peek`. iOS twin: Code/UI/CodeExternalPeek.swift.
 */
@Composable
fun CodePeekView(peek: CodePeekTab, modifier: Modifier = Modifier) {
    Column(modifier.fillMaxSize().background(MaterialTheme.colorScheme.background).testTag("code.peek")) {
        Row(Modifier.fillMaxWidth().background(MaterialTheme.colorScheme.surfaceContainer).padding(horizontal = 14.dp, vertical = 10.dp)
            .semantics(mergeDescendants = true) {}.testTag("code.peek.header"), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            Icon(Icons.Filled.Lock, null, Modifier.size(SenkoIconSize.control), tint = MaterialTheme.colorScheme.primary)
            Column(Modifier.weight(1f)) {
                Text(CodeVisibleText.plain(peek.name), style = MaterialTheme.typography.titleSmall.copy(fontFamily = FontFamily.Monospace,
                    textDirection = TextDirection.Ltr), maxLines = 1, overflow = TextOverflow.MiddleEllipsis)
                Text(stringResource(R.string.code_peek_header), style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
            }
        }
        HorizontalDivider(color = MaterialTheme.colorScheme.outlineVariant)
        when (val state = peek.state) {
            CodePeekTab.State.Loading -> Column(Modifier.fillMaxSize().testTag("code.peek.loading"), verticalArrangement = Arrangement.Center,
                horizontalAlignment = Alignment.CenterHorizontally) {
                SenkoSpinner()
                Text(stringResource(R.string.code_peek_reading, CodeVisibleText.plain(peek.name)), Modifier.padding(top = 10.dp),
                    style = MaterialTheme.typography.bodyMedium, color = MaterialTheme.colorScheme.onSurfaceVariant)
            }
            is CodePeekTab.State.Failed -> Column(Modifier.fillMaxSize().padding(24.dp).semantics(mergeDescendants = true) {}.testTag("code.peek.failed"),
                verticalArrangement = Arrangement.spacedBy(10.dp)) {
                Icon(Icons.Outlined.Lock, null, Modifier.size(SenkoIconSize.display), tint = MaterialTheme.colorScheme.onSurfaceVariant)
                Text(stringResource(R.string.code_peek_cant_show), Modifier.semantics { heading() }, style = MaterialTheme.typography.titleLarge)
                Text(stringResource(peekProblem(state.code)), style = MaterialTheme.typography.bodyMedium, color = MaterialTheme.colorScheme.onSurfaceVariant)
            }
            is CodePeekTab.State.Ready -> Box(Modifier.fillMaxSize()) {
                val editor = remember(peek.id) { peekEditor(state.lines, state.selection, label = "") }
                val label = stringResource(R.string.code_peek_label)
                editor.label = label
                // Connected to nothing: a command typed here goes nowhere.
                CodeEditor(editor, onCommand = {}, modifier = Modifier.testTag("code.peek.text"))
            }
        }
    }
}

/** A read-only editor state over [lines] (already escaped), [selection] selected, scrolled to it. Tests read it. */
internal fun peekEditor(lines: List<String>, selection: CodeSel, label: String): CodeEditorState {
    val styled = lines.map { CodeStyledLine(it, emptyList(), styled = true) }
    val cache = CodeLineCache(maxOf(1, styled.size)) { first, count -> styled.subList(first.coerceAtMost(styled.size), minOf(styled.size, first + count)) }
    return CodeEditorState().apply {
        bind(cache, readOnly = true, selections = listOf(selection), label = label, scrollLine = maxOf(0, selection.head.line - 3))
    }
}
