package com.usesenko.app.code.ui

import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.ModalBottomSheet
import androidx.compose.material3.Text
import androidx.compose.material3.rememberModalBottomSheetState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.stateDescription
import androidx.compose.ui.text.AnnotatedString
import androidx.compose.ui.text.SpanStyle
import androidx.compose.ui.text.buildAnnotatedString
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.style.TextDecoration
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import com.usesenko.app.R
import com.usesenko.app.code.core.CodeFileHit
import com.usesenko.app.ui.components.SenkoCloseButton
import com.usesenko.app.ui.editor.SuiteFileIcon
import kotlinx.coroutines.delay
import com.usesenko.app.ui.theme.SenkoIconSize

/**
 * Go to file: a field and the files whose path holds its letters in order (SE_FIND_FILES, best first), the matched
 * letters in ember. An empty field lists recently opened files first. 100 ms after the last keystroke it asks again off
 * the main thread, and only the newest answer is shown. Choosing a row (or the keyboard's Go for the first) opens it in a preview tab. iOS
 * twin: Code/UI/CodeQuickOpen.swift.
 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun CodeQuickOpen(model: CodeWorkspaceModel, onChoose: (String) -> Unit, onDismiss: () -> Unit) {
    var query by rememberSaveable { mutableStateOf("") }
    var results by remember { mutableStateOf(emptyList<CodeFileHit>()) }
    val focus = remember { FocusRequester() }
    LaunchedEffect(query) {
        // A short pause after each keystroke; a newer keystroke cancels this one.
        delay(100)
        model.quickOpen(query)?.let { results = it }
    }
    LaunchedEffect(Unit) { runCatching { focus.requestFocus() } }
    ModalBottomSheet(onDismissRequest = onDismiss, sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true),
        containerColor = MaterialTheme.colorScheme.background) {
        Column(Modifier.fillMaxSize().imePadding()) {
            Row(Modifier.fillMaxWidth().padding(start = 20.dp, end = 8.dp), verticalAlignment = Alignment.CenterVertically) {
                Text(stringResource(R.string.code_go_to_file), Modifier.weight(1f), style = MaterialTheme.typography.titleLarge)
                SenkoCloseButton(onDismiss, Modifier.testTag("code.quickOpen.close"))
            }
            Column(Modifier.padding(horizontal = 20.dp, vertical = 8.dp)) {
                CodeSheetField(stringResource(R.string.code_quick_open_field), query, { query = it }, "code.quickOpen.field",
                    Modifier.focusRequester(focus), imeAction = ImeAction.Go,
                    onImeAction = { results.firstOrNull()?.let { onChoose(it.path) } })
            }
            LazyColumn(Modifier.fillMaxSize().testTag("code.quickOpen.results")) {
                items(results, key = { it.path }) { hit -> ResultRow(hit) { onChoose(hit.path) } }
            }
        }
    }
}

@Composable
private fun ResultRow(hit: CodeFileHit, onClick: () -> Unit) {
    val name = hit.path.substringAfterLast('/')
    val folder = hit.path.substringBeforeLast('/', "")
    val marked = hit.hits.toSet()
    val ember = MaterialTheme.colorScheme.primary
    Row(Modifier.fillMaxWidth().heightIn(min = 56.dp).testTag("code.quickOpen.result").clickable(onClick = onClick)
        .clearAndSetSemantics { contentDescription = name; stateDescription = folder }
        .padding(horizontal = 20.dp, vertical = 6.dp),
        verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
        Icon(SuiteFileIcon.icon(name, directory = false), null, Modifier.size(SenkoIconSize.large), tint = MaterialTheme.colorScheme.onSurfaceVariant)
        Column(Modifier.weight(1f)) {
            Text(highlighted(name, hit.path.length - name.length, marked, ember), style = MaterialTheme.typography.bodyLarge,
                fontWeight = FontWeight.Medium, maxLines = 1, overflow = TextOverflow.MiddleEllipsis)
            if (folder.isNotEmpty()) {
                Text(highlighted(folder, 0, marked, ember), style = MaterialTheme.typography.bodySmall,
                    color = MaterialTheme.colorScheme.onSurfaceVariant, maxLines = 1, overflow = TextOverflow.StartEllipsis)
            }
        }
    }
}

/**
 * [text] with the UTF-16 units whose offsets (counted from [start] in the whole path) are in [marked] in [ember] and
 * underlined. Kotlin strings are UTF-16, so the engine's offsets index them directly.
 */
internal fun highlighted(text: String, start: Int, marked: Set<Int>, ember: Color): AnnotatedString = buildAnnotatedString {
    append(text)
    for (offset in text.indices) {
        if (start + offset in marked) {
            addStyle(SpanStyle(color = ember, textDecoration = TextDecoration.Underline), offset, offset + 1)
        }
    }
}
