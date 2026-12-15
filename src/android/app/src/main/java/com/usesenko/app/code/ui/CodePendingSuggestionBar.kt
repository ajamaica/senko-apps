package com.usesenko.app.code.ui

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.res.vectorResource
import androidx.compose.ui.unit.dp
import com.usesenko.app.R
import com.usesenko.app.code.core.CodePos
import com.usesenko.app.code.core.CodeSel
import com.usesenko.app.code.senko.CodeEditorHost
import com.usesenko.app.code.senko.cards.CodeCardAction
import com.usesenko.app.code.senko.cards.CodeCardButton
import com.usesenko.app.code.senko.cards.CodeCardButtonRow
import com.usesenko.app.ui.theme.SenkoIconSize
import kotlinx.coroutines.launch

/**
 * Above the editor while Senko's change to this file waits (the person was typing in it): what waits, with Show (scrolls
 * to the outlined lines), Reject and Accept, the same choice as the diff card. It also keeps the ember outline of the
 * lines the suggestions apply to up to date as the person types. iOS twin: Code/UI/CodePendingSuggestionBar.swift.
 */
@Composable
fun CodePendingSuggestionBar(host: CodeEditorHost, model: CodeWorkspaceModel, path: String, revision: Long) {
    val waiting = host.pending.pending(path)
    // The outline follows the file, its revision and what waits for it.
    val key = if (waiting.isEmpty()) "" else "$path|$revision|" + waiting.joinToString(",") { it.id }
    LaunchedEffect(key) { model.refreshPendingOutline() }
    val first = waiting.firstOrNull() ?: return
    val busy = first.cardId in host.cards.busy
    Column(Modifier.fillMaxWidth().background(MaterialTheme.colorScheme.surfaceContainer).testTag("code.pending")) {
        Column(Modifier.padding(horizontal = 14.dp, vertical = 10.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
            Row(verticalAlignment = Alignment.CenterVertically) {
                Icon(ImageVector.vectorResource(R.drawable.senko_mark), null, Modifier.size(SenkoIconSize.inline), tint = MaterialTheme.colorScheme.primary)
                Spacer(Modifier.width(8.dp))
                Text(
                    if (waiting.size == 1) stringResource(R.string.code_pending_one) else stringResource(R.string.code_pending_many, waiting.size),
                    Modifier.testTag("code.pending.title"), style = MaterialTheme.typography.titleSmall, color = MaterialTheme.colorScheme.onSurface,
                )
            }
            CodeCardButtonRow {
                CodeCardButton(CodeCardAction.PENDING_SHOW) {
                    val line = model.editor.pendingLines.firstOrNull()?.first ?: return@CodeCardButton
                    model.scope.launch { model.show(path, CodeSel.caret(CodePos(line, 0))) }
                }
                CodeCardButton(CodeCardAction.PENDING_REJECT, enabled = !busy) { host.pending.reject(first.id) }
                CodeCardButton(CodeCardAction.PENDING_ACCEPT, primary = true, enabled = !busy) { model.scope.launch { host.pending.accept(first.id) } }
            }
        }
        HorizontalDivider(thickness = 0.5.dp, color = MaterialTheme.colorScheme.outlineVariant)
    }
}
