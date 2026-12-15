package com.usesenko.app.code.ui

import androidx.compose.ui.res.vectorResource
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.Check
import androidx.compose.material.icons.outlined.ExpandMore
import androidx.compose.material.icons.outlined.FilterAlt
import androidx.compose.material.icons.outlined.FindReplace
import androidx.compose.material.icons.outlined.Search
import androidx.compose.material.icons.outlined.WarningAmber
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.runtime.snapshotFlow
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.rotate
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.pluralStringResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.stateDescription
import androidx.compose.ui.text.AnnotatedString
import androidx.compose.ui.text.SpanStyle
import androidx.compose.ui.text.buildAnnotatedString
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextDecoration
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.ui.platform.LocalLayoutDirection
import androidx.compose.ui.unit.LayoutDirection
import androidx.compose.ui.text.style.TextDirection
import com.usesenko.app.R
import com.usesenko.app.ui.theme.SenkoSpace
import com.usesenko.app.ui.theme.SenkoIconSize
import com.usesenko.app.ui.theme.SenkoControl
import com.usesenko.app.ui.components.SenkoSpinner
import com.usesenko.app.ui.components.SenkoBanner
import com.usesenko.app.code.core.CodeFileMatches
import com.usesenko.app.code.core.CodeReplaceReport
import com.usesenko.app.code.core.CodeSkipReason
import com.usesenko.app.code.core.CodeSearchMatch
import com.usesenko.app.code.core.CodeSearchModel
import com.usesenko.app.ui.editor.SuiteFileIcon
import com.usesenko.app.ui.terminal.JetBrainsMonoFontFamily
import kotlinx.coroutines.flow.drop

/**
 * Project search (Ctrl+Shift+F, Search in the Files tab): the query and replacement fields, the options as icon toggles
 * with labels (Regex, Match case, Whole word, Files for the include and exclude globs), the summary ("4 results in 3
 * files", or the notice for a capped search), and the results grouped by file with their counts, each match's line with
 * the match in ember. Tapping a match opens it ([onOpen]). Preview replace opens [CodeReplacePreview]. A self-contained
 * pane: the phone shows it full screen in place of the workspace's tabs; Task 11 places it beside the editor on wide
 * layouts. iOS twin: Code/UI/CodeSearchPane.swift.
 */
@Composable
fun CodeSearchPane(search: CodeSearchModel, onOpen: (CodeSearchMatch) -> Unit, onClose: () -> Unit, modifier: Modifier = Modifier) {
    val colors = MaterialTheme.colorScheme
    var collapsed by remember { mutableStateOf(emptySet<String>()) }
    // The query and the options search again a moment after the last change; the replacement only in regex mode. Only
    // changes count: showing the pane again (back from the preview) keeps its results.
    LaunchedEffect(search) {
        snapshotFlow { listOf(search.query.pattern, search.query.regex, search.query.caseSensitive, search.query.wholeWord, search.include, search.exclude) }
            .drop(1).collect { search.changed() }
    }
    LaunchedEffect(search) { snapshotFlow { search.replacement }.drop(1).collect { search.replacementChanged() } }
    Column(modifier.fillMaxWidth().background(colors.background)) {
        // One scroll: the fields, options and summary scroll with the results, so a short screen with the keyboard up
        // still reaches every result.
        LazyColumn(Modifier.weight(1f).fillMaxWidth().testTag("code.search.results")) {
            item(key = "header") {
                Column {
                    Column(Modifier.padding(horizontal = 16.dp, vertical = 8.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                        CodeSearchField(stringResource(R.string.code_cmd_project_search), search.query.pattern, { search.query = search.query.copy(pattern = it) },
                            "code.search.query", Modifier.fillMaxWidth(), focusRequest = search.focusRequest, icon = Icons.Outlined.Search,
                            onReturn = { search.run() }, onEscape = onClose, dismissOnReturn = true)
                        CodeSearchField(stringResource(R.string.code_replace_with), search.replacement, { search.replacement = it }, "code.search.replace",
                            Modifier.fillMaxWidth(), icon = Icons.Outlined.FindReplace, onReturn = { search.run() }, onEscape = onClose, dismissOnReturn = true)
                        Row(Modifier.horizontalScroll(rememberScrollState()), horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                            CodeOptionToggle(stringResource(R.string.code_option_regex), ImageVector.vectorResource(R.drawable.ic_code_regex), search.query.regex,
                                "code.search.regex") { search.query = search.query.copy(regex = it) }
                            CodeOptionToggle(stringResource(R.string.code_option_match_case), ImageVector.vectorResource(R.drawable.ic_code_match_case),
                                search.query.caseSensitive, "code.search.case") { search.query = search.query.copy(caseSensitive = it) }
                            CodeOptionToggle(stringResource(R.string.code_option_whole_word), ImageVector.vectorResource(R.drawable.ic_code_whole_word),
                                search.query.wholeWord, "code.search.word") { search.query = search.query.copy(wholeWord = it) }
                            CodeOptionToggle(stringResource(R.string.code_option_files), Icons.Outlined.FilterAlt, search.showsGlobs,
                                "code.search.globs") { search.showsGlobs = it }
                        }
                        if (search.showsGlobs) {
                            CodeSearchField(stringResource(R.string.code_search_include), search.include, { search.include = it }, "code.search.include",
                                Modifier.fillMaxWidth(), onReturn = { search.run() }, onEscape = onClose, dismissOnReturn = true)
                            CodeSearchField(stringResource(R.string.code_search_exclude), search.exclude, { search.exclude = it }, "code.search.exclude",
                                Modifier.fillMaxWidth(), onReturn = { search.run() }, onEscape = onClose, dismissOnReturn = true)
                        }
                        search.error?.let { CodeSearchErrorLine(it, "code.search.error") }
                    }
                    search.report?.let { ReportBanner(it) }
                    Row(Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 6.dp), verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                        if (search.running) SenkoSpinner(size = SenkoControl.Spinner.small)
                        val summary = when {
                            search.truncated -> stringResource(R.string.code_search_truncated)
                            search.results.isNotEmpty() -> stringResource(R.string.code_search_summary,
                                pluralStringResource(R.plurals.code_search_results, search.matchCount, search.matchCount),
                                pluralStringResource(R.plurals.code_search_files, search.results.size, search.results.size))
                            else -> null
                        }
                        when {
                            summary != null -> Text(summary, Modifier.testTag("code.search.summary"), style = MaterialTheme.typography.titleSmall,
                                color = if (search.truncated) colors.primary else colors.onSurfaceVariant)
                            !search.running && search.query.pattern.isNotEmpty() && search.error == null ->
                                Text(stringResource(R.string.code_find_no_results), Modifier.testTag("code.search.empty"),
                                    style = MaterialTheme.typography.titleSmall, color = colors.onSurfaceVariant)
                        }
                    }
                    if (search.skipped > 0) {
                        // Quiet: files reached through a link are never read.
                        Text(stringResource(R.string.code_search_skipped, search.skipped),
                            Modifier.padding(horizontal = 16.dp).testTag("code.search.skipped"),
                            style = MaterialTheme.typography.bodySmall, color = colors.onSurfaceVariant)
                    }
                }
            }
            for (file in search.results) {
                item(key = "f:${file.path}") {
                    FileRow(file, file.path in collapsed) {
                        collapsed = if (file.path in collapsed) collapsed - file.path else collapsed + file.path
                    }
                }
                if (file.path !in collapsed) {
                    itemsIndexed(file.matches, key = { index, _ -> "m:${file.path}:$index" }) { _, match -> MatchRow(match) { onOpen(match) } }
                }
            }
        }
        if (search.results.isNotEmpty()) {
            Box(Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 8.dp), contentAlignment = Alignment.CenterEnd) {
                CodePrimaryAction(stringResource(R.string.code_search_preview_replace), Icons.Outlined.FindReplace, { search.openPreview() },
                    "code.search.previewReplace", enabled = search.canPreview(search.replacement))
            }
        }
    }
}

@Composable
private fun FileRow(file: CodeFileMatches, collapsed: Boolean, onToggle: () -> Unit) {
    val colors = MaterialTheme.colorScheme
    val count = pluralStringResource(R.plurals.code_search_results, file.matches.size, file.matches.size)
    Row(Modifier.fillMaxWidth().heightIn(min = 48.dp).clickable(onClick = onToggle).testTag("code.search.file.${file.path}")
        .clearAndSetSemantics { contentDescription = file.name; stateDescription = "$count · ${file.folder}" }
        .padding(start = 12.dp, end = 16.dp), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
        Icon(Icons.Outlined.ExpandMore, null, Modifier.size(SenkoIconSize.control).rotate(if (collapsed) -90f else 0f), tint = colors.onSurfaceVariant)
        Icon(SuiteFileIcon.icon(file.name, directory = false), null, Modifier.size(SenkoIconSize.control), tint = colors.onSurfaceVariant)
        Text(file.name, style = MaterialTheme.typography.bodyLarge, fontWeight = FontWeight.Medium, maxLines = 1)
        Text(file.folder, Modifier.weight(1f), style = MaterialTheme.typography.bodySmall, color = colors.onSurfaceVariant, maxLines = 1,
            overflow = TextOverflow.StartEllipsis)
        Text(file.matches.size.toString(), Modifier.background(colors.surfaceContainerHigh, CircleShape).padding(horizontal = 8.dp, vertical = 2.dp)
            .widthIn(min = 10.dp), style = MaterialTheme.typography.labelMedium, color = colors.onSurfaceVariant)
    }
}

@Composable
private fun MatchRow(match: CodeSearchMatch, onClick: () -> Unit) {
    val colors = MaterialTheme.colorScheme
    // A line of code reads left to right, number first, in a right-to-left interface too.
    CompositionLocalProvider(LocalLayoutDirection provides LayoutDirection.Ltr) {
        Row(Modifier.fillMaxWidth().heightIn(min = 48.dp).clickable(onClick = onClick).testTag("code.search.match")
            .padding(start = 36.dp, end = 16.dp), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(10.dp)) {
            Text((match.line + 1).toString(), Modifier.widthIn(min = 26.dp),
                style = MaterialTheme.typography.labelSmall.copy(fontFamily = JetBrainsMonoFontFamily, textDirection = TextDirection.Ltr),
                color = colors.onSurfaceVariant)
            Text(codeSnippet(match.preview, listOf(match.start until match.end), CodeMark.FIND, colors.primary),
                style = MaterialTheme.typography.bodySmall.copy(fontFamily = JetBrainsMonoFontFamily, textDirection = TextDirection.Ltr),
                color = colors.onSurface, maxLines = 1, overflow = TextOverflow.Ellipsis)
        }
    }
}

/** What a replace did: a Style banner for the files replaced, then one for each reason files were skipped. */
@Composable
// style: exception (Style composition: a column of SenkoBanners; draws no control look of its own)
private fun ReportBanner(report: CodeReplaceReport) {
    Column(Modifier.fillMaxWidth().padding(horizontal = SenkoSpace.s12).testTag("code.replace.report")) {
        SenkoBanner(pluralStringResource(R.plurals.code_replace_done, report.replaced.size, report.replaced.size),
            { Icon(Icons.Outlined.Check, null, Modifier.size(SenkoIconSize.control)) }, "code.replace.done", wrapLines = 4) {}
        for (reason in CodeSkipReason.entries) {
            val paths = report.skipped(reason)
            if (paths.isEmpty()) continue
            SenkoBanner(pluralStringResource(skippedSentence(reason), paths.size, paths.size, paths.joinToString(", ") { it.substringAfterLast('/') }),
                { Icon(Icons.Outlined.WarningAmber, null, Modifier.size(SenkoIconSize.control)) }, "code.replace.skipped.${skippedTag(reason)}", wrapLines = 4) {}
        }
    }
}

/** The report's line for the files skipped for [reason] (count, why, names). */
internal fun skippedSentence(reason: CodeSkipReason): Int = when (reason) {
    CodeSkipReason.CHANGED -> R.plurals.code_replace_skipped
    CodeSkipReason.READ_ONLY -> R.plurals.code_replace_skipped_read_only
    CodeSkipReason.GONE -> R.plurals.code_replace_skipped_gone
    CodeSkipReason.FAILED -> R.plurals.code_replace_skipped_failed
}

/** The id suffix iOS uses for the same line (`CodeSkipReason.rawValue`). */
internal fun skippedTag(reason: CodeSkipReason): String = when (reason) {
    CodeSkipReason.CHANGED -> "changed"
    CodeSkipReason.READ_ONLY -> "readOnly"
    CodeSkipReason.GONE -> "gone"
    CodeSkipReason.FAILED -> "failed"
}

internal enum class CodeMark { FIND, REMOVED, ADDED }

/**
 * [line] with [ranges] (UTF-16) marked: a find match in an ember wash, a preview's removed and added text in bold and
 * underlined. A long line starts a little before its first mark, so the mark is on screen.
 */
internal fun codeSnippet(line: String, ranges: List<IntRange>, mark: CodeMark, ember: Color): AnnotatedString = buildAnnotatedString {
    var start = 0
    ranges.firstOrNull()?.let { first ->
        if (first.first > 40) {
            start = first.first - 24
            if (start > 0 && Character.isLowSurrogate(line[start])) start -= 1
            append("…")
        }
    }
    var at = start
    for (range in ranges) {
        if (range.first < at || range.last + 1 > line.length) continue
        append(line.substring(at, range.first))
        val style = when (mark) {
            CodeMark.FIND -> SpanStyle(color = ember, background = ember.copy(alpha = .18f))
            CodeMark.REMOVED, CodeMark.ADDED -> SpanStyle(fontWeight = FontWeight.Bold, textDecoration = TextDecoration.Underline)
        }
        pushStyle(style)
        append(line.substring(range.first, range.last + 1))
        pop()
        at = range.last + 1
    }
    if (at < line.length) append(line.substring(at))
}
