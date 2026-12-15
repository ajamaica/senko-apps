package com.usesenko.app.code.ui

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.Lock
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import com.usesenko.app.R
import com.usesenko.app.code.core.CodePos
import com.usesenko.app.ui.theme.SenkoIconSize

/** How the open file's edits stand, as the status line says it. */
enum class CodeSaveState { SAVED, EDITED, NOT_SAVED, NONE }

/**
 * The line under the editor: the file's language ([languageName]), the caret's line and column, a lock while read-only,
 * and whether the edits are saved. iOS twin: Code/UI/CodeStatusLine.swift.
 */
@OptIn(ExperimentalLayoutApi::class)
@Composable
fun CodeStatusLine(language: String, caret: CodePos?, readOnly: Boolean, state: CodeSaveState, modifier: Modifier = Modifier,
                   server: com.usesenko.app.code.core.CodeServerStatus? = null, onServer: () -> Unit = {},
                   problems: CodeDiagnosticsModel.Counts? = null, onProblems: () -> Unit = {}) {
    androidx.compose.foundation.layout.BoxWithConstraints(modifier.fillMaxWidth()) {
        // The counts and the server chip never cut a word: whole words where they fit, else the counts as the icon and one
        // number, else the chip as its icon too (each keeps its full words as its spoken label). Items wrap whole.
        val compactCounts = maxWidth < 380.dp
        val compactChip = maxWidth < 300.dp
        StatusLineRow(language, caret, readOnly, state, server, onServer, problems, onProblems, compactCounts, compactChip)
    }
}

@OptIn(ExperimentalLayoutApi::class)
@Composable
private fun StatusLineRow(language: String, caret: CodePos?, readOnly: Boolean, state: CodeSaveState,
                          server: com.usesenko.app.code.core.CodeServerStatus?, onServer: () -> Unit,
                          problems: CodeDiagnosticsModel.Counts?, onProblems: () -> Unit, compactCounts: Boolean, compactChip: Boolean) {
    val modifier = Modifier
    val colors = MaterialTheme.colorScheme
    val style = MaterialTheme.typography.labelSmall.copy(fontFeatureSettings = "tnum")
    Column(modifier.fillMaxWidth().background(colors.surface).testTag("code.editor.status").then(if (server == null) Modifier.semantics(mergeDescendants = true) {} else Modifier)) {
        Box(Modifier.fillMaxWidth().height(1.dp).background(colors.outlineVariant))
        // One line while everything fits; in a narrow editor column the items wrap, so nothing is cut short.
        FlowRow(Modifier.fillMaxWidth().heightIn(min = 30.dp).padding(horizontal = 14.dp, vertical = 4.dp),
            itemVerticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
            Text(language, style = style, color = colors.onSurfaceVariant, maxLines = 1)
            if (caret != null) {
                Text(stringResource(R.string.code_editor_caret, caret.line + 1, caret.col + 1), style = style,
                    color = colors.onSurfaceVariant, maxLines = 1)
            }
            if (readOnly) {
                Row(verticalAlignment = Alignment.CenterVertically) {
                    Icon(Icons.Outlined.Lock, null, Modifier.size(SenkoIconSize.inline), tint = colors.onSurface)
                    Spacer(Modifier.width(4.dp))
                    Text(stringResource(R.string.code_editor_read_only), style = style.copy(fontWeight = FontWeight.Medium),
                        color = colors.onSurface, maxLines = 1)
                }
            }
            Spacer(Modifier.weight(1f))
            // The open files' problems (a running server's), then the active file's language-server chip (Phase 5).
            if (problems != null && !problems.isEmpty) CodeProblemCounts(problems, compactCounts, onProblems)
            if (server != null) CodeServerStatusChip(server, onServer, compact = compactChip)
            val saved = when (state) {
                CodeSaveState.SAVED -> R.string.code_editor_saved
                CodeSaveState.EDITED -> R.string.code_editor_edited
                CodeSaveState.NOT_SAVED -> R.string.code_editor_not_saved
                CodeSaveState.NONE -> null
            }
            if (saved != null) Text(stringResource(saved), style = style, color = colors.onSurfaceVariant, maxLines = 1)
        }
    }
}

/** The engine's language id as shown, or null for plain text. Language names are proper nouns, the same in every locale. */
internal fun languageName(id: String): String? = when (id) {
    "swift" -> "Swift"
    "kotlin" -> "Kotlin"
    "rust" -> "Rust"
    "typescript" -> "TypeScript"
    "tsx" -> "TSX"
    "javascript" -> "JavaScript"
    "python" -> "Python"
    "json" -> "JSON"
    "yaml" -> "YAML"
    "toml" -> "TOML"
    "markdown" -> "Markdown"
    "html" -> "HTML"
    "css" -> "CSS"
    "bash" -> "Bash"
    "c" -> "C"
    "objc" -> "Objective-C"
    "java" -> "Java"
    "go" -> "Go"
    "sql" -> "SQL"
    else -> null
}
