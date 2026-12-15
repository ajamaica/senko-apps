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
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.outlined.FormatIndentDecrease
import androidx.compose.material.icons.automirrored.outlined.FormatIndentIncrease
import androidx.compose.material.icons.automirrored.outlined.NavigateBefore
import androidx.compose.material.icons.automirrored.outlined.NavigateNext
import androidx.compose.material.icons.automirrored.outlined.Redo
import androidx.compose.material.icons.automirrored.outlined.Undo
import androidx.compose.material.icons.outlined.Close
import androidx.compose.material.icons.automirrored.outlined.ArrowBack
import androidx.compose.material.icons.automirrored.outlined.ArrowForward
import androidx.compose.material.icons.automirrored.outlined.Sort
import androidx.compose.material.icons.outlined.DriveFileRenameOutline
import androidx.compose.material.icons.outlined.FormatAlignLeft
import androidx.compose.material.icons.outlined.ManageSearch
import androidx.compose.material.icons.outlined.Dns
import androidx.compose.material.icons.outlined.Info
import androidx.compose.material.icons.outlined.WarningAmber
import androidx.compose.material.icons.automirrored.outlined.FormatListBulleted
import androidx.compose.material.icons.outlined.ContentCopy
import androidx.compose.material.icons.outlined.FindInPage
import androidx.compose.material.icons.outlined.FindReplace
import androidx.compose.material.icons.outlined.FormatQuote
import androidx.compose.material.icons.outlined.Keyboard
import androidx.compose.material.icons.outlined.KeyboardDoubleArrowDown
import androidx.compose.material.icons.outlined.KeyboardDoubleArrowUp
import androidx.compose.material.icons.outlined.Lightbulb
import androidx.compose.material.icons.outlined.Save
import androidx.compose.material.icons.outlined.Search
import androidx.compose.material.icons.outlined.SearchOff
import androidx.compose.material.icons.outlined.SelectAll
import androidx.compose.material.icons.outlined.SubdirectoryArrowRight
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
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.graphics.painter.Painter
import androidx.compose.ui.graphics.vector.rememberVectorPainter
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.disabled
import androidx.compose.ui.semantics.stateDescription
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import com.usesenko.app.R
import com.usesenko.app.code.core.CodeBarKey
import com.usesenko.app.code.core.CodeCommandID
import com.usesenko.app.code.core.CodePaletteFilter
import com.usesenko.app.code.core.CodeShortcuts
import com.usesenko.app.ui.components.SenkoCloseButton
import com.usesenko.app.ui.components.SenkoEmptyState
import com.usesenko.app.ui.theme.SenkoIconSize

/**
 * Ctrl+Shift+P: every [CodeCommandID] with its icon, its title and its shortcut, filtered as you type
 * ([CodePaletteFilter], the quick-open scorer's rules, best first, matched letters in ember). A command that can't run now
 * (a later phase, a read-only tab) is listed, disabled. Choosing a row (or the keyboard's Go for the first that runs)
 * closes the palette and runs it ([CodeCommands.choose]). iOS twin: Code/UI/CodeCommandPalette.swift.
 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun CodeCommandPalette(commands: CodeCommands, onDismiss: () -> Unit) {
    val context = LocalContext.current
    var query by rememberSaveable { mutableStateOf("") }
    val titles = remember(context) { CodeCommandID.entries.associateWith { context.getString(CodeKeys.title(it)) } }
    val rows = remember(query, titles) { CodePaletteFilter.filter(query, CodeCommandID.entries) { titles.getValue(it) } }
    val keyNames = CodeShortcuts.KeyNames(stringResource(R.string.code_key_name_ctrl), stringResource(R.string.code_key_name_alt),
        stringResource(R.string.code_key_name_shift))
    val focus = remember { FocusRequester() }
    LaunchedEffect(Unit) { runCatching { focus.requestFocus() } }
    ModalBottomSheet(onDismissRequest = onDismiss, sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true),
        containerColor = MaterialTheme.colorScheme.background) {
        Column(Modifier.fillMaxSize().imePadding()) {
            Row(Modifier.fillMaxWidth().padding(start = 20.dp, end = 8.dp), verticalAlignment = Alignment.CenterVertically) {
                Text(stringResource(R.string.code_cmd_command_palette), Modifier.weight(1f), style = MaterialTheme.typography.titleLarge)
                SenkoCloseButton(onDismiss, Modifier.testTag("code.palette.close"))
            }
            Column(Modifier.padding(horizontal = 20.dp, vertical = 8.dp)) {
                CodeSheetField(stringResource(R.string.code_palette_field), query, { query = it }, "code.palette.field",
                    Modifier.focusRequester(focus), imeAction = ImeAction.Go,
                    onImeAction = { rows.firstOrNull(commands::canRun)?.let(commands::choose) })
            }
            if (rows.isEmpty()) {
                SenkoEmptyState(stringResource(R.string.code_palette_empty_title), stringResource(R.string.code_palette_empty_message),
                    Icons.Outlined.SearchOff, Modifier.testTag("code.palette.empty")) {}
            } else {
                LazyColumn(Modifier.fillMaxSize().testTag("code.palette.rows")) {
                    items(rows, key = { it.raw }) { id ->
                        PaletteRow(id, commandIcon(id, commands.bar), titles.getValue(id), query,
                            commands.table.listed(id)?.let { CodeShortcuts.label(it, keyNames) }, enabled = commands.canRun(id)) { commands.choose(id) }
                    }
                }
            }
        }
    }
}

@Composable
private fun PaletteRow(id: CodeCommandID, icon: Painter, title: String, query: String, shortcut: String?, enabled: Boolean, onClick: () -> Unit) {
    val ember = MaterialTheme.colorScheme.primary
    val hits = CodePaletteFilter.score(query, title)?.hits.orEmpty().toSet()
    Row(Modifier.fillMaxWidth().heightIn(min = 52.dp).testTag("code.palette.row.${id.raw}").clickable(enabled = enabled, onClick = onClick)
        .clearAndSetSemantics {
            contentDescription = title
            shortcut?.let { stateDescription = it }
            if (!enabled) disabled()
        }
        .alpha(if (enabled) 1f else 0.45f)
        .padding(horizontal = 20.dp, vertical = 6.dp),
        verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
        Icon(icon, null, Modifier.size(SenkoIconSize.large),
            tint = if (id == CodeCommandID.ASK_SENKO) ember else MaterialTheme.colorScheme.onSurfaceVariant)
        Text(highlighted(title, 0, hits, ember), Modifier.weight(1f), style = MaterialTheme.typography.bodyLarge,
            fontWeight = FontWeight.Medium, maxLines = 1, overflow = TextOverflow.Ellipsis)
        if (shortcut != null) {
            Text(shortcut, style = MaterialTheme.typography.bodySmall, fontFamily = FontFamily.Monospace,
                color = MaterialTheme.colorScheme.onSurfaceVariant)
        }
    }
}

/** A row's glyph: the bar key's for the bar's own commands, the Senko mark for Ask Senko, else a Material icon. */
@Composable
private fun commandIcon(id: CodeCommandID, bar: List<CodeBarKey>): Painter {
    if (id == CodeCommandID.ASK_SENKO) return painterResource(R.drawable.senko_mark)
    bar.firstOrNull { it.command == id && it.id != "tab" }?.let { return barIcon(it) }
    return rememberVectorPainter(when (id) {
        CodeCommandID.QUICK_OPEN -> Icons.Outlined.FindInPage
        CodeCommandID.COMMAND_PALETTE -> Icons.Outlined.Keyboard
        CodeCommandID.PROJECT_SEARCH -> Icons.Outlined.Search
        CodeCommandID.FIND -> Icons.Outlined.Search
        CodeCommandID.REPLACE -> Icons.Outlined.FindReplace
        CodeCommandID.TOGGLE_COMMENT -> Icons.Outlined.FormatQuote
        CodeCommandID.MOVE_LINE_UP -> Icons.Outlined.KeyboardDoubleArrowUp
        CodeCommandID.MOVE_LINE_DOWN -> Icons.Outlined.KeyboardDoubleArrowDown
        CodeCommandID.DUPLICATE_LINE -> Icons.Outlined.ContentCopy
        CodeCommandID.SELECT_NEXT_MATCH -> Icons.Outlined.SelectAll
        CodeCommandID.INDENT -> Icons.AutoMirrored.Outlined.FormatIndentIncrease
        CodeCommandID.OUTDENT -> Icons.AutoMirrored.Outlined.FormatIndentDecrease
        CodeCommandID.SAVE -> Icons.Outlined.Save
        CodeCommandID.CLOSE_TAB -> Icons.Outlined.Close
        CodeCommandID.NEXT_TAB -> Icons.AutoMirrored.Outlined.NavigateNext
        CodeCommandID.PREVIOUS_TAB -> Icons.AutoMirrored.Outlined.NavigateBefore
        CodeCommandID.UNDO -> Icons.AutoMirrored.Outlined.Undo
        CodeCommandID.REDO -> Icons.AutoMirrored.Outlined.Redo
        CodeCommandID.GO_TO_DEFINITION -> Icons.Outlined.SubdirectoryArrowRight
        CodeCommandID.HOVER -> Icons.Outlined.Info
        CodeCommandID.PROBLEMS -> Icons.Outlined.WarningAmber
        CodeCommandID.CODE_ACTIONS -> Icons.Outlined.Lightbulb
        CodeCommandID.OUTLINE -> Icons.AutoMirrored.Outlined.FormatListBulleted
        CodeCommandID.LANGUAGE_SERVER -> Icons.Outlined.Dns
        CodeCommandID.FIND_REFERENCES -> Icons.Outlined.ManageSearch
        CodeCommandID.NAVIGATE_BACK -> Icons.AutoMirrored.Outlined.ArrowBack
        CodeCommandID.NAVIGATE_FORWARD -> Icons.AutoMirrored.Outlined.ArrowForward
        CodeCommandID.RENAME -> Icons.Outlined.DriveFileRenameOutline
        CodeCommandID.FORMAT_DOCUMENT -> Icons.Outlined.FormatAlignLeft
        CodeCommandID.ORGANIZE_IMPORTS -> Icons.AutoMirrored.Outlined.Sort
        else -> Icons.Outlined.Keyboard
    })
}
