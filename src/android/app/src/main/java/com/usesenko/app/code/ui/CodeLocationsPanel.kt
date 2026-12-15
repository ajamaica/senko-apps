package com.usesenko.app.code.ui

import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.SubdirectoryArrowRight
import androidx.compose.material.icons.outlined.Description
import androidx.compose.material.icons.outlined.Lock
import androidx.compose.material.icons.outlined.MoreHoriz
import androidx.compose.material.icons.outlined.VisibilityOff
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.ModalBottomSheet
import androidx.compose.material3.Text
import androidx.compose.material3.rememberModalBottomSheetState
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.pluralStringResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.testTagsAsResourceId
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.style.TextDirection
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import com.usesenko.app.R
import com.usesenko.app.code.core.CodeLocation
import com.usesenko.app.code.core.CodeLocationsAnswer
import com.usesenko.app.code.core.CodeLocationsShown
import com.usesenko.app.code.core.CodeUntrustedText
import com.usesenko.app.code.senko.cards.CodeVisibleText
import com.usesenko.app.ui.theme.SenkoIconSize

/**
 * Several definitions, or references: grouped by file (project files first, files outside the project after, with a lock
 * and their file name only), a preview line each (the engine's, plain, hidden characters shown), the cap line when the
 * server sent more than 2,000, and a quiet count of locations Code doesn't follow. A row opens its place (a project file in
 * a tab with the range selected; a file outside the project in the read-only peek, by the person's tap). A sheet with ✕.
 * `code.locations`. iOS twin: Code/UI/CodeLocationsPanel.swift.
 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun CodeLocationsSheet(shown: CodeLocationsShown, onOpen: (CodeLocation) -> Unit, onDismiss: () -> Unit) {
    ModalBottomSheet(onDismissRequest = onDismiss, sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true),
        containerColor = MaterialTheme.colorScheme.background) {
        Column(Modifier.fillMaxWidth().semantics { testTagsAsResourceId = true }) {
            CodeSheetHeader(stringResource(if (shown.kind == CodeLocationsShown.Kind.DEFINITIONS) R.string.code_locations_definitions
                else R.string.code_locations_references), "code.locations.close", onDismiss)
            LazyColumn(Modifier.fillMaxWidth().navigationBarsPadding().testTag("code.locations")) {
                shown.groups.forEachIndexed { groupIndex, group ->
                    item(key = "g${group.key}") { Header(group, groupIndex) }
                    for ((number, location) in group.rows) item(key = "r$number") { LocationRow(location, number) { onOpen(location) } }
                }
                if (shown.answer.truncated) item {
                    Note(stringResource(R.string.code_locations_truncated, CodeLocationsAnswer.MAX_LISTED), "code.locations.truncated", dropped = false)
                }
                if (shown.answer.dropped > 0) item {
                    Note(pluralStringResource(R.plurals.code_locations_dropped, shown.answer.dropped, shown.answer.dropped), "code.locations.dropped",
                        dropped = true)
                }
            }
        }
    }
}

@Composable
private fun Header(group: CodeLocationsShown.Group, index: Int) {
    val secondary = MaterialTheme.colorScheme.onSurfaceVariant
    Row(Modifier.fillMaxWidth().padding(start = 20.dp, end = 20.dp, top = 12.dp, bottom = 4.dp).semantics(mergeDescendants = true) {}
        .testTag("code.locations.file.$index"), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
        Icon(if (group.path == null) Icons.Outlined.Lock else Icons.Outlined.Description, null, Modifier.size(SenkoIconSize.inline), tint = secondary)
        // The file's path (or, outside the project, its name only): plain, left to right.
        Text(CodeVisibleText.isolatingRightToLeft(CodeVisibleText.plain(group.name)), Modifier.weight(1f, fill = false),
            style = MaterialTheme.typography.bodySmall.copy(fontFamily = FontFamily.Monospace, textDirection = TextDirection.Ltr), color = secondary,
            maxLines = 1, overflow = TextOverflow.MiddleEllipsis)
        if (group.path == null) Text(stringResource(R.string.code_locations_outside), style = MaterialTheme.typography.labelSmall, color = secondary)
        Text(group.rows.size.toString(), Modifier.padding(start = 4.dp), style = MaterialTheme.typography.labelSmall, color = secondary)
    }
}

@Composable
private fun LocationRow(location: CodeLocation, number: Int, onOpen: () -> Unit) {
    val start = location.range.start
    val place = stringResource(R.string.code_editor_caret, start.line + 1, start.col + 1)
    val preview = (location as? CodeLocation.Project)?.preview?.takeIf { it.isNotEmpty() }?.let { CodeUntrustedText.shown(it, 1_024) }
    val label = listOfNotNull(preview, place).joinToString(", ")
    Row(Modifier.fillMaxWidth().heightIn(min = 48.dp).clickable(role = Role.Button, onClick = onOpen).padding(horizontal = 20.dp, vertical = 6.dp)
        .semantics(mergeDescendants = true) { contentDescription = label }.testTag("code.locations.row.$number"),
        horizontalArrangement = Arrangement.spacedBy(10.dp), verticalAlignment = Alignment.CenterVertically) {
        Icon(if (location is CodeLocation.External) Icons.Outlined.Lock else Icons.Outlined.SubdirectoryArrowRight, null,
            Modifier.size(SenkoIconSize.control), tint = MaterialTheme.colorScheme.onSurfaceVariant)
        Column(Modifier.weight(1f)) {
            if (preview != null) Text(preview, style = MaterialTheme.typography.bodyMedium.copy(fontFamily = FontFamily.Monospace,
                textDirection = TextDirection.Ltr), maxLines = 2, overflow = TextOverflow.Ellipsis)
            Text(place, style = MaterialTheme.typography.labelSmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
        }
    }
}

@Composable
private fun Note(text: String, tag: String, dropped: Boolean) {
    CodeEditNote(text, if (dropped) Icons.Outlined.VisibilityOff else Icons.Outlined.MoreHoriz, tag, quiet = true)
}
