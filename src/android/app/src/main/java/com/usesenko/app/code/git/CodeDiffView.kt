package com.usesenko.app.code.git

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.AddCircleOutline
import androidx.compose.material.icons.outlined.RemoveCircleOutline
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.text.AnnotatedString
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.usesenko.app.R
import com.usesenko.app.ui.components.SenkoSpinner
import com.usesenko.app.ui.theme.SenkoBorder
import com.usesenko.app.ui.theme.SenkoRadius
import androidx.compose.ui.text.TextStyle
import androidx.compose.material3.LocalTextStyle
import com.usesenko.app.code.core.CodeSyntaxPalette
import com.usesenko.app.code.senko.cards.CodeDiffColors
import com.usesenko.app.code.senko.cards.CodeLeftToRight
import com.usesenko.app.code.senko.cards.CodeVisibleText
import com.usesenko.app.code.ui.CodeOutlinedAction
import com.usesenko.app.code.ui.CodePrimaryAction
import com.usesenko.app.ui.components.SenkoSheetScaffold
import com.usesenko.app.ui.direction.leftToRight
import kotlinx.coroutines.launch

/**
 * One file's diff (unstaged: the folder against the index; staged: the index against HEAD), hunk by hunk, each with
 * Stage or Unstage by the id it was shown with (a hunk that changed meanwhile is refused and the diff read again). Diff
 * text is the repository's: plain (hidden characters as escapes), in the Code monospaced face and the editor's palette,
 * left to right; long lines wrap. When nothing is left to show the sheet closes. iOS twin: Code/Git/CodeDiffView.swift.
 */
@Composable
internal fun CodeDiffView(git: CodeGitModel) {
    val target = git.diffTarget ?: return
    val scope = rememberCoroutineScope()
    val staged = target.staged
    SenkoSheetScaffold(stringResource(if (staged) R.string.code_git_staged else R.string.code_git_changes), "code.git.diff.close",
        { git.diffTarget = null }, footer = {
            CodePrimaryAction(stringResource(if (staged) R.string.code_git_unstage_file else R.string.code_git_stage_file),
                if (staged) Icons.Outlined.RemoveCircleOutline else Icons.Outlined.AddCircleOutline, {
                    scope.launch {
                        if (staged) git.unstage(target.path) else git.stage(target.path)
                        git.diffTarget = null
                    }
                }, "code.git.diff.file", enabled = !git.busy)
        }) {
        Column(Modifier.fillMaxWidth().testTag("code.git.diff"), verticalArrangement = Arrangement.spacedBy(14.dp)) {
            CodeLeftToRight {
                Text(CodeVisibleText.plain(target.path), style = MaterialTheme.typography.titleSmall.copy(fontFamily = FontFamily.Monospace).leftToRight(),
                    color = MaterialTheme.colorScheme.onSurface, maxLines = 2, overflow = TextOverflow.Ellipsis)
            }
            val diff = git.diff
            if (diff == null) {
                SenkoSpinner(modifier = Modifier.align(Alignment.CenterHorizontally))
            } else {
                if (diff.binary) Text(stringResource(R.string.code_git_not_text), style = MaterialTheme.typography.bodyMedium,
                    color = MaterialTheme.colorScheme.onSurfaceVariant)
                diff.hunks.forEachIndexed { index, hunk -> HunkView(git, hunk, index, staged) }
                if (diff.truncated) Text(stringResource(R.string.code_git_diff_rest), style = MaterialTheme.typography.bodySmall,
                    color = MaterialTheme.colorScheme.onSurfaceVariant)
            }
        }
    }
}

@Composable
private fun HunkView(git: CodeGitModel, hunk: GitHunk, index: Int, staged: Boolean) {
    val scope = rememberCoroutineScope()
    val dark = CodeDiffColors.dark()
    val palette = CodeSyntaxPalette.shared(LocalContext.current)
    val shape = RoundedCornerShape(SenkoRadius.md)
    // style: exception (Markdown and code: the diff's lines in their own monospaced 12 on 18 face)
    val header = LocalTextStyle.current.merge(TextStyle(fontFamily = FontFamily.Monospace, fontSize = 12.sp))
    // style: exception (Markdown and code: the diff lines' own 18 line height)
    val code = header.merge(TextStyle(lineHeight = 18.sp))
    Column(Modifier.fillMaxWidth().clip(shape).background(palette.background.of(dark)).border(SenkoBorder.regular, MaterialTheme.colorScheme.outlineVariant, shape)
        .testTag("code.git.hunk.$index")) {
        Row(Modifier.fillMaxWidth().padding(horizontal = 10.dp, vertical = 6.dp), verticalAlignment = Alignment.CenterVertically) {
            CodeLeftToRight {
                Text(CodeVisibleText.plain(hunk.header), Modifier.weight(1f), style = header,
                    color = palette.gutter.of(dark), maxLines = 1, overflow = TextOverflow.Ellipsis)
            }
            Spacer(Modifier.width(8.dp))
            CodeOutlinedAction(stringResource(if (staged) R.string.code_git_unstage else R.string.code_git_stage),
                if (staged) Icons.Outlined.RemoveCircleOutline else Icons.Outlined.AddCircleOutline,
                { scope.launch { git.toggle(hunk) } }, "code.git.hunk.$index.${if (staged) "unstage" else "stage"}", enabled = !git.busy)
        }
        CodeLeftToRight {
            Column(Modifier.fillMaxWidth().padding(bottom = 4.dp)) {
                for (line in hunk.lines) {
                    val number = if (line.kind == "-") line.old else line.new
                    val spoken = when (line.kind) {
                        // What TalkBack says is what is shown: hidden and bidi characters as their visible escapes.
                        "-" -> stringResource(R.string.code_card_removed_line, CodeVisibleText.plain(line.text))
                        "+" -> stringResource(R.string.code_card_added_line, CodeVisibleText.plain(line.text))
                        else -> CodeVisibleText.plain(line.text)
                    }
                    val background = when (line.kind) { "-" -> CodeDiffColors.removed(); "+" -> CodeDiffColors.added(); else -> Color.Transparent }
                    Row(Modifier.fillMaxWidth().background(background).padding(end = 10.dp, top = 1.dp, bottom = 1.dp)
                        .clearAndSetSemantics { contentDescription = spoken }) {
                        Text(number?.toString().orEmpty(), Modifier.width(40.dp), style = code,
                            textAlign = TextAlign.End, color = palette.gutter.of(dark))
                        Spacer(Modifier.width(6.dp))
                        Text(when (line.kind) { "-" -> "−"; "+" -> "+"; else -> " " }, style = code,
                            fontWeight = FontWeight.SemiBold, color = when (line.kind) {
                                "-" -> CodeDiffColors.removedText(); "+" -> CodeDiffColors.addedText(); else -> palette.gutter.of(dark)
                            })
                        Spacer(Modifier.width(6.dp))
                        Text(if (line.text.isEmpty()) AnnotatedString(" ") else CodeVisibleText.annotated(line.text, MaterialTheme.colorScheme.primary),
                            Modifier.weight(1f), style = code, color = palette.text.of(dark))
                    }
                }
            }
        }
    }
    Spacer(Modifier.heightIn(min = 0.dp))
}
