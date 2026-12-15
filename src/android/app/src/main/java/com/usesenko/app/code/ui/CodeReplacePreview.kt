package com.usesenko.app.code.ui

import com.usesenko.app.ui.components.SenkoCheckbox
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.selection.toggleable
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.Close
import androidx.compose.material.icons.outlined.FindReplace
import androidx.compose.material.icons.outlined.WarningAmber
import androidx.compose.material3.Checkbox
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.pluralStringResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.AnnotatedString
import androidx.compose.ui.text.SpanStyle
import androidx.compose.ui.text.buildAnnotatedString
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.ui.platform.LocalLayoutDirection
import androidx.compose.ui.unit.LayoutDirection
import androidx.compose.ui.text.style.TextDirection
import androidx.compose.ui.platform.LocalDensity
import com.usesenko.app.code.core.CodeLayout
import com.usesenko.app.R
import com.usesenko.app.ui.theme.SenkoSpace
import com.usesenko.app.ui.theme.SenkoRadius
import com.usesenko.app.ui.theme.SenkoOpacity
import com.usesenko.app.ui.components.senkoCard
import com.usesenko.app.code.core.CodeFileMatches
import com.usesenko.app.code.core.CodeReplacePlan
import com.usesenko.app.code.core.CodeSearchModel
import com.usesenko.app.ui.terminal.JetBrainsMonoFontFamily
import com.usesenko.app.ui.theme.LocalSenkoIdentity

/**
 * The replace preview: each file's lines before and after, each file with its own checkbox, then Cancel or Replace in N
 * files. Replace re-checks every checked file against the stamp it had when the results were read and changes only those
 * still the same ([CodeSearchModel.apply]); the search pane then lists what was skipped. A self-contained view for the
 * phone's Search screen and Task 11's middle column. iOS twin: Code/UI/CodeReplacePreview.swift.
 */
@Composable
fun CodeReplacePreview(search: CodeSearchModel, plan: CodeReplacePlan, modifier: Modifier = Modifier) {
    val colors = MaterialTheme.colorScheme
    val files = search.results.filter { it.path in plan.files }
    val checked = files.filter { it.path !in search.excluded }
    Column(modifier.fillMaxWidth().background(colors.background)) {
        Text(summary(plan, checked.sumOf { it.matches.size }, files.sumOf { it.matches.size }, checked.size),
            Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 8.dp).testTag("code.replace.summary"),
            style = MaterialTheme.typography.bodyMedium, color = colors.onSurfaceVariant)
        if (plan.truncated) {
            Row(Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 4.dp).heightIn(min = 44.dp)
                .background(colors.primary.copy(alpha = SenkoOpacity.bannerTint), RoundedCornerShape(SenkoRadius.md)).padding(horizontal = SenkoSpace.s12)
                .testTag("code.replace.truncated"), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                androidx.compose.material3.Icon(androidx.compose.material.icons.Icons.Outlined.WarningAmber, null, tint = colors.primary)
                Text(stringResource(R.string.code_replace_truncated), style = MaterialTheme.typography.bodySmall, color = colors.onSurface)
            }
        }
        LazyColumn(Modifier.weight(1f).fillMaxWidth().padding(horizontal = 16.dp).testTag("code.replace.preview"),
            verticalArrangement = Arrangement.spacedBy(12.dp)) {
            items(files, key = { it.path }) { file -> FileSection(search, file, plan.replacement, file.path !in search.excluded) }
        }
        HorizontalDivider(color = colors.outlineVariant)
        val cancel = @Composable {
            CodeSecondaryAction(stringResource(R.string.code_cancel), Icons.Outlined.Close, { search.cancelPreview() }, "code.replace.cancel",
                enabled = !search.applying)
        }
        // The replace runs in the model's scope: leaving this screen never cuts it short, and nothing closes the preview
        // until it reports.
        val apply = @Composable {
            CodePrimaryAction(pluralStringResource(R.plurals.code_replace_in_files, checked.size, checked.size), Icons.Outlined.FindReplace,
                { search.applyPreview() }, "code.replace.apply", enabled = checked.isNotEmpty() && !search.applying && !plan.truncated)
        }
        // Side by side; stacked at accessibility font sizes, where two long labels ("In 3 Dateien ersetzen") can't share a row.
        if (LocalDensity.current.fontScale >= CodeLayout.ACCESSIBILITY_FONT_SCALE) {
            Column(Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 10.dp), verticalArrangement = Arrangement.spacedBy(10.dp)) {
                cancel()
                apply()
            }
        } else {
            // Cancel at its own width and the replace taking the rest, so "Replace in 2 files" stays on one line.
            Row(Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 10.dp), horizontalArrangement = Arrangement.spacedBy(12.dp),
                verticalAlignment = androidx.compose.ui.Alignment.CenterVertically) {
                CodeOutlinedAction(stringResource(R.string.code_cancel), Icons.Outlined.Close, { search.cancelPreview() }, "code.replace.cancel",
                    enabled = !search.applying)
                androidx.compose.foundation.layout.Box(Modifier.weight(1f)) { apply() }
            }
        }
    }
}

@Composable
private fun summary(plan: CodeReplacePlan, count: Int, total: Int, files: Int): AnnotatedString {
    val text = stringResource(R.string.code_replace_summary, plan.query.pattern, plan.replacement)
    val counts = pluralStringResource(R.plurals.code_replace_counts, files, count, total, files)
    return buildAnnotatedString {
        append(text)
        // The query and the replacement in code type, wherever the translation puts them.
        val code = SpanStyle(fontFamily = JetBrainsMonoFontFamily, fontWeight = FontWeight.SemiBold)
        text.indexOf(plan.query.pattern).takeIf { it >= 0 && plan.query.pattern.isNotEmpty() }?.let { addStyle(code, it, it + plan.query.pattern.length) }
        text.lastIndexOf(plan.replacement).takeIf { it >= 0 && plan.replacement.isNotEmpty() }?.let { addStyle(code, it, it + plan.replacement.length) }
        append(" · ")
        append(counts)
    }
}

@Composable
private fun FileSection(search: CodeSearchModel, file: CodeFileMatches, replacement: String, included: Boolean) {
    val colors = MaterialTheme.colorScheme
    val include = stringResource(R.string.code_replace_include, file.name)
    Column(Modifier.fillMaxWidth().alpha(if (included) 1f else .55f).senkoCard()) {
        Row(Modifier.fillMaxWidth().heightIn(min = 48.dp)
            .toggleable(included, role = Role.Checkbox) { search.excluded = if (it) search.excluded - file.path else search.excluded + file.path }
            .semantics { contentDescription = include }
            .testTag("code.replace.include.${file.path}")
            .padding(horizontal = 4.dp), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            SenkoCheckbox(included, onCheckedChange = null)
            Text(file.name, style = MaterialTheme.typography.bodyLarge, fontWeight = FontWeight.Medium, maxLines = 1)
            Text(file.folder, Modifier.weight(1f), style = MaterialTheme.typography.bodySmall, color = colors.onSurfaceVariant, maxLines = 1,
                overflow = TextOverflow.StartEllipsis)
        }
        HorizontalDivider(color = colors.outlineVariant)
        for (line in search.previewLines(file.path, replacement)) {
            DiffRow(line.line, "−", codeSnippet(line.before, line.beforeRanges, CodeMark.REMOVED, colors.primary), colors.error.copy(alpha = .1f))
            DiffRow(line.line, "+", codeSnippet(line.after, line.afterRanges, CodeMark.ADDED, colors.primary),
                LocalSenkoIdentity.current.sage.copy(alpha = .55f))
        }
    }
}

@Composable
private fun DiffRow(line: Int, sign: String, text: AnnotatedString, tint: Color) {
    val colors = MaterialTheme.colorScheme
    val style = MaterialTheme.typography.bodySmall.copy(fontFamily = JetBrainsMonoFontFamily, textDirection = TextDirection.Ltr)
    // A line of code reads left to right, number first, in a right-to-left interface too.
    CompositionLocalProvider(LocalLayoutDirection provides LayoutDirection.Ltr) {
        Row(Modifier.fillMaxWidth().background(tint).padding(horizontal = 12.dp, vertical = 6.dp), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            Text((line + 1).toString(), Modifier.widthIn(min = 26.dp), style = style, color = colors.onSurfaceVariant)
            Text(sign, Modifier.clearAndSetSemantics {}, style = style, color = colors.onSurfaceVariant)
            Text(text, style = style, color = colors.onSurface, maxLines = 1, overflow = TextOverflow.Ellipsis)
        }
    }
}
