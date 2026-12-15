package com.usesenko.app.code.senko.cards

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Cancel
import androidx.compose.material.icons.filled.CheckCircle
import androidx.compose.material.icons.outlined.Checklist
import androidx.compose.material.icons.outlined.Schedule
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.pluralStringResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.dp
import com.usesenko.app.R
import com.usesenko.app.code.git.ChecksSummary
import com.usesenko.app.code.git.CodeChecksModel
import com.usesenko.app.code.git.GitHubCheckRun
import com.usesenko.app.code.git.GitHubFailure
import com.usesenko.app.code.git.gitHubMessage
import com.usesenko.app.ui.theme.SenkoIconSize
import kotlinx.coroutines.launch

/** One drawn check: its name, "passed", "failed", "running" or "pending", and the run it is (live only). */
data class CodeCheckRow(val name: String, val status: String, val run: GitHubCheckRun? = null)

/** The rows GitHub's runs draw as. */
fun codeCheckRows(runs: List<GitHubCheckRun>): List<CodeCheckRow> = runs.map { run ->
    val status = when {
        run.isFailure -> "failed"
        run.isCompleted -> "passed"
        run.status == "in_progress" -> "running"
        else -> "pending"
    }
    CodeCheckRow(run.name, status, run)
}

/**
 * A branch's checks, each with its status symbol. With a GitHub repository on the card and the project open, the checks
 * are live ([live], polled while the card shows) and each failed one has Fix this (the ember Senko mark), which puts the
 * check on the panel's chip and asks Senko to fix it (CodeEditorHost.fixCheck). Otherwise the checks the card was made
 * with, and Fix this off. Check names are GitHub's: plain text, hidden characters escaped. iOS twin: CodeChecksCardView.swift.
 */
@Composable
fun CodeChecksCardView(card: CodeChecksCard, live: CodeChecksModel? = null, fix: (suspend (GitHubCheckRun) -> Unit)? = null) {
    val target = card.ownerAndRepo
    if (live == null || target == null) {
        ChecksBody(card.branch, card.checks.map { CodeCheckRow(it.name, it.status) }, summary = null, fix = null, fixing = false) {}
        return
    }
    val runs by live.runs.collectAsState()
    val summary by live.summary.collectAsState()
    val failure by live.failure.collectAsState()
    var fixing by remember { mutableStateOf(false) }
    val scope = rememberCoroutineScope()
    DisposableEffect(live, card.branch) {
        if (!live.isPolling.value) live.start(target.first, target.second, card.branch)
        onDispose { live.stop() }
    }
    ChecksBody(card.branch, codeCheckRows(runs), summaryLine(summary, failure, runs.isEmpty()),
        fix = fix?.let { action -> { run: GitHubCheckRun ->
            if (!fixing) {
                fixing = true
                scope.launch { try { action(run) } finally { fixing = false } }
            }
        } }, fixing = fixing) {}
}

/** The line under the checks: how they stand, or why they stopped updating. */
@Composable
private fun summaryLine(summary: ChecksSummary, failure: GitHubFailure?, empty: Boolean): String = when {
    failure != null -> stringResource(R.string.code_card_checks_stopped, gitHubMessage(failure))
    summary is ChecksSummary.Failed -> pluralStringResource(R.plurals.code_card_checks_failed, summary.count, summary.count)
    summary == ChecksSummary.Passed -> stringResource(R.string.code_card_checks_passed)
    empty -> stringResource(R.string.code_card_checks_waiting)
    else -> stringResource(R.string.code_card_checks_running)
}

@Composable
private fun ChecksBody(branch: String, rows: List<CodeCheckRow>, summary: String?, fix: ((GitHubCheckRun) -> Unit)?, fixing: Boolean,
                       footer: @Composable () -> Unit) {
    Column(Modifier.codeCardSurface().testTag("code.card.checks"), verticalArrangement = Arrangement.spacedBy(10.dp)) {
        Row(verticalAlignment = Alignment.CenterVertically) {
            Icon(Icons.Outlined.Checklist, null, Modifier.size(SenkoIconSize.inline), tint = MaterialTheme.colorScheme.onSurfaceVariant)
            Spacer(Modifier.width(8.dp))
            Text(stringResource(R.string.code_card_checks_on, CodeVisibleText.plain(branch)), style = MaterialTheme.typography.titleSmall,
                color = MaterialTheme.colorScheme.onSurface)
        }
        for (row in rows) {
            Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
                Row(Modifier.semantics(mergeDescendants = true) {}, verticalAlignment = Alignment.CenterVertically) {
                    val (icon, tint) = when (row.status) {
                        "passed" -> Icons.Filled.CheckCircle to CodeDiffColors.addedText()
                        "failed" -> Icons.Filled.Cancel to CodeDiffColors.removedText()
                        else -> Icons.Outlined.Schedule to MaterialTheme.colorScheme.onSurfaceVariant
                    }
                    Icon(icon, null, Modifier.size(SenkoIconSize.inline), tint = tint)
                    Spacer(Modifier.width(8.dp))
                    Text(CodeVisibleText.plain(row.name), Modifier.weight(1f), style = MaterialTheme.typography.bodyMedium,
                        color = MaterialTheme.colorScheme.onSurface)
                    Text(stringResource(when (row.status) {
                        "passed" -> R.string.code_card_check_passed
                        "failed" -> R.string.code_card_check_failed
                        "running" -> R.string.code_card_check_running
                        else -> R.string.code_card_check_waiting
                    }), style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
                }
                val run = row.run
                if (fix != null && run != null && row.status == "failed") {
                    CodeCardButtonRow { CodeCardButton(CodeCardAction.CHECKS_FIX, primary = true, enabled = !fixing) { fix(run) } }
                }
            }
        }
        if (fix == null && summary == null) CodeCardButtonRow { CodeCardButton(CodeCardAction.CHECKS_FIX, enabled = false) {} }
        if (summary != null) Text(summary, Modifier.testTag("code.card.checks.summary"), style = MaterialTheme.typography.labelSmall,
            color = MaterialTheme.colorScheme.onSurfaceVariant)
        footer()
    }
}
