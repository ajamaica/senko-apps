package com.usesenko.app.code.senko.cards

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.pluralStringResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.res.vectorResource
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.dp
import com.usesenko.app.R
import com.usesenko.app.code.core.CodeDiagnostic
import com.usesenko.app.code.ui.CodeDiagnosticsModel
import com.usesenko.app.code.ui.CodeServerHostKeyCheck
import com.usesenko.app.code.ui.CodeServerKeyActions
import com.usesenko.app.code.ui.CodeServerStartCard
import com.usesenko.app.code.ui.CodeServerStartCardView
import com.usesenko.app.code.run.CodeHostKeyQuestion
import com.usesenko.app.ui.theme.SenkoIconSize

/**
 * One of Senko's language-server questions on its row (Phase 5 Task 10): the ember Senko mark, the tool's title and
 * Senko's own summary (counts). Nothing the server sent is drawn here (the answer went to Senko, fenced as data); the
 * person reads the code's problems in Problems and follows definitions in the editor. `code.card.lookup.<tool>`, its
 * lines `code.card.lookup.line.<n>`. iOS twin: Code/Senko/Cards/CodeLookupCardView.swift.
 */
@Composable
fun CodeLookupCardView(card: CodeLookupCard) {
    val title = stringResource(when (card.tool) {
        CodeLookupCard.Tool.DIAGNOSTICS -> R.string.tool_title_lsp_diagnostics
        CodeLookupCard.Tool.DEFINITION -> R.string.tool_title_lsp_definition
        CodeLookupCard.Tool.REFERENCES -> R.string.tool_title_lsp_references
    })
    val lines = summary(card)
    Row(Modifier.codeCardSurface().testTag("code.card.lookup.${card.tool.name.lowercase()}"), verticalAlignment = Alignment.Top) {
        SenkoMark()
        Spacer(Modifier.width(8.dp))
        Column(verticalArrangement = Arrangement.spacedBy(2.dp)) {
            Text(title, Modifier.semantics { heading() }, style = MaterialTheme.typography.titleSmall, color = MaterialTheme.colorScheme.onSurface)
            lines.forEachIndexed { index, line ->
                Text(line, Modifier.testTag("code.card.lookup.line.$index"), style = MaterialTheme.typography.bodySmall,
                    color = MaterialTheme.colorScheme.onSurfaceVariant)
            }
        }
    }
}

/** Senko's summary of the answer, one or two lines. */
@Composable
private fun summary(card: CodeLookupCard): List<String> = when (card.outcome) {
    CodeLookupCard.Outcome.FOUND -> listOf(pluralStringResource(R.plurals.code_search_results, card.count, card.count)) +
        if (card.more) listOf(stringResource(R.string.code_lookup_more)) else emptyList()
    CodeLookupCard.Outcome.NOTHING -> listOf(stringResource(R.string.code_lookup_nothing))
    CodeLookupCard.Outcome.PROBLEMS -> {
        val counts = CodeDiagnosticsModel.Counts(card.errors, card.warnings, card.others)
        val errors = pluralStringResource(R.plurals.code_problems_errors, card.errors, card.errors)
        val warnings = pluralStringResource(R.plurals.code_problems_warnings, card.warnings, card.warnings)
        val notes = pluralStringResource(R.plurals.code_problems_notes, card.others, card.others)
        val label = CodeDiagnosticsModel.label(counts) { severity, _ ->
            when (severity) {
                CodeDiagnostic.Severity.ERROR -> errors
                CodeDiagnostic.Severity.WARNING -> warnings
                else -> notes
            }
        } ?: stringResource(R.string.code_lookup_no_problems)
        listOf(label) + if (card.settled) emptyList() else listOf(stringResource(R.string.code_lookup_not_settled))
    }
    CodeLookupCard.Outcome.NEEDS_SERVER -> listOf(stringResource(R.string.code_lookup_needs_server))
    CodeLookupCard.Outcome.NO_SERVER -> listOf(stringResource(R.string.code_lookup_no_server))
    CodeLookupCard.Outcome.FAILED -> listOf(stringResource(R.string.code_nav_no_answer))
}

@Composable
private fun SenkoMark() {
    Icon(ImageVector.vectorResource(R.drawable.senko_mark), null, Modifier.size(SenkoIconSize.inline).padding(top = 2.dp), tint = MaterialTheme.colorScheme.primary)
}

/**
 * The start card a question of Senko's raised when its server wasn't running, on that call's row: Senko's line saying
 * why it is there, then the server's own start card ([CodeServerStartCardView] in transcript mode: nothing is asked of the
 * machine until the person taps Show how it would start; Start only after the whole command has been on screen and the
 * 1 s wait). A key refusal's Check the key opens Phase 4's host-key sheet here, as on the server sheet. With no build
 * machine chosen for the language it only says where to choose one. `code.card.serverStart`.
 */
@Composable
fun CodeServerCardRow(record: CodeServerStartRecord, card: CodeServerStartCard?, keys: CodeServerKeyActions? = null) {
    var hostKey by remember(card) { mutableStateOf<CodeHostKeyQuestion?>(null) }
    Column(Modifier.testTag("code.card.serverStart"), verticalArrangement = Arrangement.spacedBy(8.dp)) {
        if (record.machine != null && card != null) {
            Why(stringResource(R.string.code_server_card_senko_asked), Modifier)
            CodeServerStartCardView(card, transcript = true) { question -> hostKey = question }
        } else if (record.machine == null) {
            Why(stringResource(R.string.code_server_card_not_set_up, CodeVisibleText.plain(record.serverName)), Modifier.codeCardSurface())
        }
    }
    val question = hostKey
    if (question != null && card != null) {
        CodeServerHostKeyCheck(question, card, card.service, keys) { hostKey = null }
    }
}

@Composable
private fun Why(text: String, modifier: Modifier) {
    Row(modifier.semantics(mergeDescendants = true) {}.testTag("code.card.serverStart.why"), verticalAlignment = Alignment.Top) {
        SenkoMark()
        Spacer(Modifier.width(8.dp))
        Text(text, style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurface)
    }
}
