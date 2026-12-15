package com.usesenko.app.code.ui

import androidx.compose.ui.res.vectorResource
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.foundation.background
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.rememberScrollState
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.outlined.PlaylistAddCheck
import androidx.compose.material.icons.outlined.Close
import androidx.compose.material.icons.outlined.FindReplace
import androidx.compose.material.icons.outlined.KeyboardArrowDown
import androidx.compose.material.icons.outlined.KeyboardArrowUp
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.unit.dp
import com.usesenko.app.R
import com.usesenko.app.ui.components.SenkoCircleButton
import kotlinx.coroutines.launch

/**
 * The find bar over the editor: the query with its count, ↑ ↓ ✕; the replace row (Replace, All); and the options as
 * icon toggles with labels. Every control is at least 48 dp. iOS twin: CodeFindBar.
 */
@Composable
fun CodeFindBar(find: CodeFindModel, modifier: Modifier = Modifier) {
    val colors = MaterialTheme.colorScheme
    Column(modifier.fillMaxWidth().background(colors.background).padding(start = 12.dp, end = 8.dp, top = 8.dp, bottom = 8.dp)
        .testTag("code.find"), verticalArrangement = Arrangement.spacedBy(6.dp)) {
        Row(verticalAlignment = Alignment.CenterVertically) {
            CodeSearchField(stringResource(R.string.code_cmd_find), find.query, { find.query = it }, "code.find.query", Modifier.weight(1f),
                focusRequest = find.focusRequest, onReturn = { shift -> if (shift) find.previous() else find.next() },
                onEscape = { find.close() }) {
                val count = when {
                    find.query.isEmpty() -> ""
                    find.matches.isEmpty() -> stringResource(R.string.code_find_no_results)
                    else -> stringResource(R.string.code_find_count, (find.current ?: 0) + 1, find.matches.size)
                }
                Text(count, Modifier.testTag("code.find.count"), style = MaterialTheme.typography.bodySmall, color = colors.onSurfaceVariant,
                    maxLines = 1)
            }
            SenkoCircleButton(Icons.Outlined.KeyboardArrowUp, stringResource(R.string.code_find_previous), { find.previous() },
                Modifier.testTag("code.find.previous"), enabled = find.matches.isNotEmpty())
            SenkoCircleButton(Icons.Outlined.KeyboardArrowDown, stringResource(R.string.code_find_next), { find.next() },
                Modifier.testTag("code.find.next"), enabled = find.matches.isNotEmpty())
            SenkoCircleButton(Icons.Outlined.Close, stringResource(R.string.code_find_close), { find.close() }, Modifier.testTag("code.find.close"))
        }
        if (find.showsReplace) {
            Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                CodeSearchField(stringResource(R.string.code_replace_with), find.replacement, { find.replacement = it }, "code.find.replace",
                    Modifier.weight(1f), onReturn = { find.launch { replaceOne() } }, onEscape = { find.close() })
                CodeCompactAction(stringResource(R.string.code_cmd_replace), Icons.Outlined.FindReplace, "code.find.replaceOne",
                    find.canReplace) { find.launch { replaceOne() } }
                CodeCompactAction(stringResource(R.string.code_replace_all_short), Icons.AutoMirrored.Outlined.PlaylistAddCheck,
                    "code.find.replaceAll", find.canReplace, description = stringResource(R.string.code_replace_all)) { find.launch { replaceAll() } }
            }
        }
        Row(Modifier.horizontalScroll(rememberScrollState()), horizontalArrangement = Arrangement.spacedBy(6.dp)) {
            CodeOptionToggle(stringResource(R.string.code_option_match_case), ImageVector.vectorResource(R.drawable.ic_code_match_case), find.caseSensitive,
                "code.find.case") { find.caseSensitive = it }
            CodeOptionToggle(stringResource(R.string.code_option_whole_word), ImageVector.vectorResource(R.drawable.ic_code_whole_word), find.wholeWord,
                "code.find.word") { find.wholeWord = it }
            CodeOptionToggle(stringResource(R.string.code_option_regex), ImageVector.vectorResource(R.drawable.ic_code_regex), find.regex,
                "code.find.regex") { find.regex = it }
            if (!find.showsReplace) {
                CodeOptionToggle(stringResource(R.string.code_cmd_replace), Icons.Outlined.FindReplace, false,
                    "code.find.showReplace") { find.showsReplace = it; find.refreshLater() }
            }
        }
        find.error?.let { CodeSearchErrorLine(it, "code.find.error") }
    }
}
