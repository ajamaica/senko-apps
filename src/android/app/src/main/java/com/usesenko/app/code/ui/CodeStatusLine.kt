package com.usesenko.app.code.ui

import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.Folder
import androidx.compose.material.icons.outlined.Lock
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import com.usesenko.app.R
import com.usesenko.app.code.core.CodeCommandID
import com.usesenko.app.code.core.CodeFileKind
import com.usesenko.app.code.core.CodePos
import com.usesenko.app.code.core.CodeServerStatus
import com.usesenko.app.code.senko.cards.CodeLeftToRight
import com.usesenko.app.code.senko.cards.CodeVisibleText
import com.usesenko.app.ui.components.SenkoStageBar
import com.usesenko.app.ui.components.SenkoStageBarForm
import com.usesenko.app.ui.theme.SenkoIconSize
import com.usesenko.app.ui.theme.SenkoSpace
import com.usesenko.app.ui.theme.SenkoType

/** The status line of the file in the editor; nothing with no file open, and for a file outside the project. */
@Composable
internal fun CodeStatusLine(commands: CodeCommands) {
    val model = commands.model
    val tab = model.active
    if (tab == null || model.peekShown) return
    val binary = tab.kind == CodeFileKind.BINARY
    CodeStatusLine(
        language = if (binary) stringResource(R.string.code_editor_binary) else languageName(tab.language) ?: stringResource(R.string.code_editor_plain_text),
        caret = if (binary) null else tab.selections.firstOrNull()?.head,
        readOnly = tab.kind == CodeFileKind.READ_ONLY,
        path = tab.path, onShowInFiles = { commands.showInFiles(tab.path) },
        server = if (binary) null else model.language?.status(tab.language), onServer = { commands.run(CodeCommandID.LANGUAGE_SERVER) },
        problems = if (model.language != null) model.diagnostics.counts else null, onProblems = { commands.run(CodeCommandID.PROBLEMS) },
    )
}

/** What a status line shows in the room it has. */
private data class StatusForm(val path: Boolean, val fullCounts: Boolean, val fullChip: Boolean)

/** Widest first: the path's text goes, then the counts become one number, then the server chip its icon (each keeps its full words for TalkBack). */
private val statusForms = listOf(StatusForm(path = true, fullCounts = true, fullChip = true), StatusForm(path = false, fullCounts = true, fullChip = true),
    StatusForm(path = false, fullCounts = false, fullChip = true), StatusForm(path = false, fullCounts = false, fullChip = false))

/** The least room the path's text is shown in. */
private val LEAST_PATH = 80.dp

/**
 * The status line: the file's path, the problem count and the language-server chip, the caret's line and column, the language
 * ([languageName]), and a lock while read-only. The path takes the room the rest leaves, is cut at its start, and shows the
 * file in Files on a tap; where less than [LEAST_PATH] remains its folder icon stays as the button. Whether the edits are
 * saved is under the project's name. On phones it is in the shell's context bar, on wide under the editor. iOS twin:
 * Code/UI/CodeStatusLine.swift.
 */
@OptIn(ExperimentalLayoutApi::class)
@Composable
fun CodeStatusLine(language: String, caret: CodePos?, readOnly: Boolean, modifier: Modifier = Modifier, path: String? = null, onShowInFiles: () -> Unit = {},
                   server: CodeServerStatus? = null, onServer: () -> Unit = {}, problems: CodeDiagnosticsModel.Counts? = null, onProblems: () -> Unit = {}) {
    val colors = MaterialTheme.colorScheme
    val style = SenkoType.caption.copy(fontFeatureSettings = "tnum")
    val items: @Composable (StatusForm, Modifier) -> Unit = { form, rest ->
        if (path != null) PathButton(path, form.path, style, onShowInFiles, rest) else Spacer(rest)
        // The open files' problems (a running server's), then the active file's language-server chip (Phase 5).
        if (problems != null && !problems.isEmpty) CodeProblemCounts(problems, !form.fullCounts, onProblems)
        if (server != null) CodeServerStatusChip(server, onServer, compact = !form.fullChip)
        if (caret != null) Text(stringResource(R.string.code_editor_caret, caret.line + 1, caret.col + 1), style = style, color = colors.onSurfaceVariant, maxLines = 1)
        Text(language, style = style, color = colors.onSurfaceVariant, maxLines = 1)
        if (readOnly) Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(SenkoSpace.s4)) {
            Icon(Icons.Outlined.Lock, null, Modifier.size(SenkoIconSize.inline), tint = colors.onSurface)
            Text(stringResource(R.string.code_editor_read_only), style = style.copy(fontWeight = FontWeight.Medium), color = colors.onSurface, maxLines = 1)
        }
    }
    SenkoStageBar(modifier.testTag("code.editor.status"), SenkoStageBarForm.Status) {
        CodeFitting(statusForms.filter { !it.path || path != null }, Modifier.fillMaxWidth(), last = {
            // Large text in a narrow pane: the line wraps, so nothing is cut short.
            FlowRow(Modifier.fillMaxWidth().padding(horizontal = SenkoSpace.s14), Arrangement.spacedBy(SenkoSpace.s12),
                itemVerticalAlignment = Alignment.CenterVertically) { items(statusForms.last(), Modifier) }
        }) { form, measuring ->
            Row((if (measuring) Modifier else Modifier.fillMaxWidth()).padding(horizontal = SenkoSpace.s14), Arrangement.spacedBy(SenkoSpace.s12),
                Alignment.CenterVertically) {
                items(form, when {
                    !measuring -> Modifier.weight(1f)
                    form.path -> Modifier.width(LEAST_PATH)
                    else -> Modifier
                })
            }
        }
    }
}

/** The file's path, cut at its start, or its folder icon alone: a tap shows the file in Files. */
@Composable
private fun PathButton(path: String, showsPath: Boolean, style: TextStyle, onClick: () -> Unit, modifier: Modifier) {
    val shown = CodeVisibleText.plain(path)
    Box(modifier) {
        Row(Modifier.heightIn(min = STATUS_TARGET).widthIn(min = STATUS_TARGET)
            .clickable(onClickLabel = stringResource(R.string.code_show_in_files), role = Role.Button, onClick = onClick)
            .semantics { contentDescription = shown }.testTag("code.status.path"),
            horizontalArrangement = Arrangement.spacedBy(SenkoSpace.s4), verticalAlignment = Alignment.CenterVertically) {
            Icon(Icons.Outlined.Folder, null, Modifier.size(SenkoIconSize.inline), tint = MaterialTheme.colorScheme.onSurfaceVariant)
            if (showsPath) CodeLeftToRight {
                Text(shown, style = style, color = MaterialTheme.colorScheme.onSurfaceVariant, maxLines = 1, overflow = TextOverflow.StartEllipsis)
            }
        }
    }
}

/** The status line's height, which its buttons take whole. */
private val STATUS_TARGET = 30.dp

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
