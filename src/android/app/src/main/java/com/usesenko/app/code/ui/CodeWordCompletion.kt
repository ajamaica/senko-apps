package com.usesenko.app.code.ui

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.outlined.FormatListBulleted
import androidx.compose.material.icons.outlined.Abc
import androidx.compose.material.icons.outlined.Category
import androidx.compose.material.icons.outlined.Code
import androidx.compose.material.icons.outlined.Functions
import androidx.compose.material.icons.outlined.Inventory2
import androidx.compose.material.icons.outlined.Numbers
import androidx.compose.material.icons.outlined.Tune
import androidx.compose.material.icons.outlined.ViewModule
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
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.layout.onSizeChanged
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.testTagsAsResourceId
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.IntOffset
import androidx.compose.ui.unit.IntSize
import androidx.compose.ui.unit.dp
import com.usesenko.app.R
import com.usesenko.app.ui.components.SenkoEmptyState
import com.usesenko.app.ui.components.SenkoSpinner
import com.usesenko.app.ui.components.senkoCard
import com.usesenko.app.code.core.CodeCommand
import com.usesenko.app.code.core.CodeEditorCommand
import com.usesenko.app.code.core.CodeFileKind
import com.usesenko.app.code.core.CodeOutline
import com.usesenko.app.code.core.CodeOutlineSymbol
import com.usesenko.app.code.core.CodePhoneTab
import com.usesenko.app.code.core.CodePos
import com.usesenko.app.code.core.CodeSel
import com.usesenko.app.code.senko.cards.CodeVisibleText
import com.usesenko.app.ui.components.SenkoCloseButton
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import com.usesenko.app.ui.theme.SenkoIconSize

/**
 * The device's own completion (no language server needed): after the person types identifier characters, the words of
 * the open buffers that start with what is before the caret (`SE_WORD_COMPLETE`), asked 150 ms after the last keystroke,
 * off the main thread, and shown only while the tab is still at the revision and caret they were asked for. A tap on a
 * word replaces the typed prefix with it as one typing step; anything else typed, a caret move or another tab closes the
 * list. iOS twin: Code/UI/CodeWordCompletion.swift.
 */
data class CodeWordSuggestions(val tab: Long, val buffer: Long, val revision: Long, val start: CodePos, val end: CodePos, val words: List<String>,
                               /** The row Return or Tab accepts (↑ / ↓ move it). */ val selected: Int = 0) {
    override fun toString(): String = "CodeWordSuggestions(${words.size})"

    companion object {
        /** The rows shown at most. */
        const val MAX_ROWS = 8
        /** Typed identifier characters before the list is asked for. */
        const val MIN_PREFIX = 2
        const val DEBOUNCE_MS = 150L

        /** Whether [text] (one typed insert) is made only of identifier characters (letters, digits, `_`). */
        fun isIdentifier(text: String): Boolean = com.usesenko.app.code.core.CodeCompletionModel.isIdentifier(text)
    }
}

/** A typed command ran: identifier characters ask for words (debounced); anything else closes the list. */
internal fun CodeWorkspaceModel.wordCompletionAfter(command: CodeEditorCommand) {
    wordJob?.cancel()
    wordJob = null
    val service = language
    val tab = active
    val caret = editor.selections.singleOrNull()
    val text = (command as? CodeCommand.Insert)?.text
    if (acceptingWord || text == null || !CodeWordSuggestions.isIdentifier(text) || service == null || tab == null ||
        tab.kind != CodeFileKind.TEXT || caret == null || caret.anchor != caret.head) {
        if (words != null) words = null
        return
    }
    val id = tab.id
    val buffer = tab.buffer
    val revision = tab.revision
    val pos = caret.head
    wordJob = scope.launch {
        delay(CodeWordSuggestions.DEBOUNCE_MS)
        val answer = service.wordComplete(buffer, revision, pos)
        val now = active
        if (answer == null || now == null || now.id != id || now.revision != revision || editor.selections.singleOrNull()?.head != pos ||
            answer.end != pos || answer.prefix.length < CodeWordSuggestions.MIN_PREFIX || answer.items.isEmpty()) {
            if (words != null) words = null
            return@launch
        }
        words = CodeWordSuggestions(id, buffer, revision, answer.start, answer.end, answer.items.take(CodeWordSuggestions.MAX_ROWS))
    }
}

/** The person tapped [word]: it replaces the typed prefix, as one typing step, if the tab is still where the list was asked for. */
fun CodeWorkspaceModel.acceptWord(word: String) {
    val shown = words
    val tab = active
    words = null
    if (shown == null || tab == null || tab.id != shown.tab || tab.revision != shown.revision || editor.selections.singleOrNull()?.head != shown.end) return
    editor.discardComposing()
    editor.select(listOf(CodeSel(shown.start, shown.end)))
    acceptingWord = true
    try {
        perform(CodeCommand.Insert(word))
    } finally {
        acceptingWord = false
    }
}

fun CodeWorkspaceModel.dismissWords() {
    wordJob?.cancel()
    wordJob = null
    if (words != null) words = null
}

/** Moves the caret to [pos] in the active tab and brings it into view (an outline row's tap). */
fun CodeWorkspaceModel.jump(pos: CodePos) {
    if (active == null) return
    editor.select(listOf(CodeSel.caret(pos)))
    editor.scrollCaretIntoView()
    keepEditorState()
    if (layout != com.usesenko.app.code.core.CodeLayoutMode.WIDE) phoneTab = CodePhoneTab.CODE
}

/**
 * The words, under the caret in the editor's own coordinates: up to eight 48 dp rows, each a button with an icon and the
 * word as the file has it (plain text). The list is `code.completion.words`; rows are `code.completion.word.<n>`.
 */
@Composable
fun CodeWordCompletionOverlay(model: CodeWorkspaceModel) {
    val shown = model.words ?: return
    if (shown.tab != model.activeTab) return
    val editor = model.editor
    val density = LocalDensity.current
    var size by remember { mutableStateOf(IntSize.Zero) }
    // Read on each draw of the editor (a scroll moves the list with the caret).
    editor.version
    val line = shown.end.line
    val x = (editor.textLeft + editor.xOf(line, editor.displayCol(shown.end)) - editor.scrollX).toInt()
    val below = ((line + 1) * editor.lineHeight - editor.scrollY).toInt()
    val rowPx = with(density) { 49.dp.roundToPx() }
    val height = rowPx * minOf(shown.words.size, CodeWordSuggestions.MAX_ROWS)
    val width = with(density) { 260.dp.roundToPx() }
    Box(Modifier.fillMaxSize().onSizeChanged { size = it }) {
        val left = x.coerceIn(0, maxOf(0, size.width - width))
        val top = if (below + height > size.height) maxOf(0, below - editor.lineHeight.toInt() - height) else below
        val title = stringResource(R.string.code_words_title)
        Column(Modifier.offset { IntOffset(left, top) }.width(260.dp)
            .senkoCard()
            .semantics { contentDescription = title }
            .testTag("code.completion.words")) {
            shown.words.forEachIndexed { index, word ->
                Row(Modifier.fillMaxWidth().heightIn(min = 48.dp).clickable { model.acceptWord(word) }
                    .padding(horizontal = 12.dp).testTag("code.completion.word.$index"), verticalAlignment = Alignment.CenterVertically) {
                    Icon(Icons.Outlined.Abc, null, Modifier.size(SenkoIconSize.control), tint = MaterialTheme.colorScheme.onSurfaceVariant)
                    Spacer(Modifier.width(8.dp))
                    Text(CodeVisibleText.plain(word), style = MaterialTheme.typography.bodyMedium.copy(fontFamily = FontFamily.Monospace),
                        maxLines = 1, overflow = TextOverflow.Ellipsis)
                }
                if (index < shown.words.size - 1) Box(Modifier.fillMaxWidth().height(1.dp).background(MaterialTheme.colorScheme.outlineVariant))
            }
        }
    }
}

/**
 * The active file's outline (`SE_OUTLINE`, from its grammar on this device; asked when the sheet opens, never per
 * keystroke): its definitions, nested; a tap moves the caret to one, only while the file is still at the tab and revision
 * the outline was read at. Names are the file's text, shown plain. iOS twin: CodeOutlineSheet in CodeWordCompletion.swift.
 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun CodeOutlineSheet(model: CodeWorkspaceModel, onDismiss: () -> Unit) {
    var outline by remember { mutableStateOf<CodeOutline?>(null) }
    var failed by remember { mutableStateOf(false) }
    var readAt by remember { mutableStateOf<Pair<Long, Long>?>(null) }
    LaunchedEffect(Unit) {
        val service = model.language
        val tab = model.active
        if (service == null || tab == null || tab.buffer == 0L) { failed = true; return@LaunchedEffect }
        val read = service.outline(tab.buffer, tab.revision)
        if (read == null) failed = true else { outline = read; readAt = tab.id to tab.revision }
    }
    ModalBottomSheet(onDismissRequest = onDismiss, sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true),
        containerColor = MaterialTheme.colorScheme.background) {
        Column(Modifier.fillMaxSize().semantics { testTagsAsResourceId = true }.testTag("code.outline.sheet")) {
            Row(Modifier.fillMaxWidth().padding(start = 20.dp, end = 8.dp), verticalAlignment = Alignment.CenterVertically) {
                Text(stringResource(R.string.code_outline_title), Modifier.weight(1f), style = MaterialTheme.typography.titleLarge)
                SenkoCloseButton(onDismiss, Modifier.testTag("code.outline.close"))
            }
            val current = outline
            when {
                current != null && (!current.available || current.symbols.isEmpty()) ->
                    SenkoEmptyState(stringResource(R.string.code_outline_none_title), stringResource(R.string.code_outline_none_message),
                        Icons.AutoMirrored.Outlined.FormatListBulleted, Modifier.testTag("code.outline.empty")) {}
                current != null -> LazyColumn(Modifier.fillMaxSize().testTag("code.outline.rows")) {
                    val rows = CodeOutlineSymbol.flatten(current.symbols)
                    itemsIndexed(rows) { index, (symbol, depth) ->
                        Row(Modifier.fillMaxWidth().heightIn(min = 48.dp).clickable {
                            val at = readAt
                            val now = model.active
                            if (at != null && now != null && now.id == at.first && now.revision == at.second) model.jump(symbol.selectionRange.first)
                            onDismiss()
                        }.padding(start = (20 + minOf(depth, 8) * 16).dp, end = 20.dp).testTag("code.outline.row.$index"),
                            verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                            Icon(symbolIcon(symbol.kind), null, Modifier.size(SenkoIconSize.control), tint = MaterialTheme.colorScheme.onSurfaceVariant)
                            Text(CodeVisibleText.plain(symbol.name), Modifier.weight(1f),
                                style = MaterialTheme.typography.bodyLarge.copy(fontFamily = FontFamily.Monospace), maxLines = 1, overflow = TextOverflow.Ellipsis)
                            Text((symbol.selectionRange.first.line + 1).toString(), style = MaterialTheme.typography.bodySmall.copy(fontFamily = FontFamily.Monospace),
                                color = MaterialTheme.colorScheme.onSurfaceVariant)
                        }
                    }
                    if (current.truncated) item {
                        Text(stringResource(R.string.code_outline_truncated), Modifier.padding(20.dp).testTag("code.outline.truncated"),
                            style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
                    }
                }
                failed -> SenkoEmptyState(stringResource(R.string.code_outline_none_title), stringResource(R.string.code_outline_failed),
                    Icons.AutoMirrored.Outlined.FormatListBulleted, Modifier.testTag("code.outline.failed")) {}
                else -> Box(Modifier.fillMaxSize().testTag("code.outline.loading"), contentAlignment = Alignment.Center) { SenkoSpinner() }
            }
        }
    }
}

/** The icon for an LSP SymbolKind (2 module, 5 class or type, 6 method, 7 property, 11 interface, 12 function, 14 constant). */
private fun symbolIcon(kind: Int): ImageVector = when (kind) {
    2 -> Icons.Outlined.Inventory2
    5 -> Icons.Outlined.Category
    6, 12 -> Icons.Outlined.Functions
    7 -> Icons.Outlined.Tune
    11 -> Icons.Outlined.ViewModule
    14 -> Icons.Outlined.Numbers
    else -> Icons.Outlined.Code
}
