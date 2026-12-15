package com.usesenko.app.ui.settings.backup

import com.usesenko.app.ui.components.SenkoIconTone
import com.usesenko.app.ui.components.SenkoIconButton
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.KeyboardArrowRight
import androidx.compose.material.icons.outlined.CheckCircle
import androidx.compose.material.icons.outlined.Delete
import androidx.compose.material.icons.outlined.ErrorOutline
import androidx.compose.material.icons.outlined.Sync
import androidx.compose.material.icons.outlined.Warning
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
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import com.usesenko.app.R
import com.usesenko.app.backup.BackupCategory
import com.usesenko.app.backup.BackupHistory
import com.usesenko.app.ui.settings.kit.SettingsBlock
import com.usesenko.app.ui.components.SenkoSectionEmpty
import com.usesenko.app.ui.settings.kit.SettingsGroup
import com.usesenko.app.ui.settings.kit.SettingsMetrics
import com.usesenko.app.ui.settings.kit.SettingsPage
import com.usesenko.app.ui.settings.kit.settingsDividerInset
import java.text.DateFormat
import java.util.Date
import com.usesenko.app.ui.components.SenkoDialog
import com.usesenko.app.ui.components.SenkoDialogAction
import com.usesenko.app.ui.components.SenkoActionKind
import androidx.compose.material.icons.outlined.Close
import androidx.compose.material.icons.outlined.Check
import com.usesenko.app.ui.components.SenkoSpinner
import com.usesenko.app.ui.theme.SenkoControl
import com.usesenko.app.ui.theme.SenkoIconSize

/**
 * Mirrors iOS `BackupHistoryDetailView`: Summary (status, started, duration,
 * size, encrypted, file, files excluded; the included categories are the
 * footer), then Destinations, then the log, newest first.
 */
@Composable
fun BackupHistoryDetailScreen(
    record: BackupHistory.Record,
    onBack: () -> Unit,
    onRemove: () -> Unit,
    onOpenSkipped: () -> Unit = {},
) {
    var askingToRemove by remember { mutableStateOf(false) }

    SettingsPage(
        title = formatTimestamp(record.startedAt),
        onBack = onBack,
        actions = {
            SenkoIconButton(Icons.Outlined.Delete, stringResource(R.string.backup_history_remove), onClick = { askingToRemove = true }, selected = null, tone = SenkoIconTone.Error)
        },
    ) {
        SummaryGroup(record, onOpenSkipped)
        if (record.destinations.isNotEmpty()) {
            SettingsGroup(header = stringResource(R.string.backup_history_destinations)) {
                for (outcome in record.destinations) DestinationOutcomeRow(outcome)
            }
        }
        LogGroup(record.log)
    }

    if (askingToRemove) {
        SenkoDialog(
            title = stringResource(R.string.backup_history_remove_title),
            text = stringResource(R.string.backup_history_remove_note),
            actions = listOf(
                SenkoDialogAction(stringResource(R.string.backup_dest_cancel), Icons.Outlined.Close, onClick = { askingToRemove = false }),
                SenkoDialogAction(stringResource(R.string.backup_history_remove), Icons.Outlined.Check, SenkoActionKind.Destructive, onClick = {
                    // Close first, then tell the caller; the caller leaves the page.
                    askingToRemove = false
                    onRemove()
                }),
            ),
            onDismiss = { askingToRemove = false },
        )
    }
}

@Composable
private fun SummaryGroup(record: BackupHistory.Record, onOpenSkipped: () -> Unit) {
    // The category list is a sentence, not a value, so it is the footer (iOS).
    // Records store wire keys ("chats"); unknown keys fall back to the key.
    val included = record.categories
        .takeIf { it.isNotEmpty() }
        ?.map { key -> BackupCategory.fromKey(key)?.let { stringResource(categoryNameRes(it)) } ?: key }
        ?.joinToString(", ")
        ?.let { stringResource(R.string.backup_history_included, it) }

    SettingsGroup(header = stringResource(R.string.backup_history_summary), footer = included) {
        BackupValueRow(label = stringResource(R.string.backup_history_status)) {
            StatusValue(record.status)
        }
        BackupValueRow(
            label = stringResource(R.string.backup_history_started),
            value = formatTimestamp(record.startedAt),
        )
        record.durationMillis?.let { elapsed ->
            BackupValueRow(label = stringResource(R.string.backup_history_duration), value = durationText(elapsed))
        }
        if (record.totalBytes > 0) {
            BackupValueRow(label = stringResource(R.string.backup_history_size), value = humanBytes(record.totalBytes))
        }
        BackupValueRow(
            label = stringResource(R.string.backup_history_encrypted),
            value = stringResource(if (record.encrypted) R.string.common_yes else R.string.common_no),
        )
        record.packageName?.let {
            BackupValueRow(label = stringResource(R.string.backup_history_file), value = it)
        }
        if (record.skippedFiles > 0) {
            // Opens the list of excluded files when the record has one; older
            // records only carry the count.
            BackupValueRow(
                label = stringResource(R.string.backup_history_excluded),
                value = stringResource(R.string.backup_history_file_count, record.skippedFiles),
                onClick = if (record.skippedEntries.isNotEmpty()) onOpenSkipped else null,
            )
        }
        // Why it failed, in the summary rather than only in the log.
        record.errorMessage
            ?.takeIf { it != BackupHistory.INTERRUPTED_MARKER }
            ?.let {
                SettingsBlock {
                    Text(it, style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.error)
                }
            }
    }
}

@Composable
private fun LogGroup(log: List<BackupHistory.LogEntry>) {
    SettingsGroup(header = stringResource(R.string.backup_history_log)) {
        if (log.isEmpty()) {
            SenkoSectionEmpty(title = stringResource(R.string.backup_history_no_log))
        } else {
            // Newest first: the last thing that happened is what the user
            // opened this screen to read.
            log.asReversed().forEach { LogRow(it) }
        }
    }
}

/**
 * Label on the leading edge, value on the trailing edge (iOS `LabeledContent`).
 * Unlike the kit's ValueRow the value wraps, so a long package name or device
 * line stays readable. Shows a chevron when [onClick] is set.
 */
@Composable
internal fun BackupValueRow(
    label: String,
    value: String? = null,
    onClick: (() -> Unit)? = null,
    content: (@Composable () -> Unit)? = null,
) {
    // The click sits before the padding so the touch covers the row edge to edge.
    val tappable = if (onClick != null) Modifier.clickable(onClick = onClick) else Modifier
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .then(tappable)
            .heightIn(min = SettingsMetrics.RowMinHeight)
            .padding(horizontal = SettingsMetrics.RowHorizontalPadding, vertical = SettingsMetrics.RowVerticalPadding),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Text(label, style = MaterialTheme.typography.bodyLarge, color = MaterialTheme.colorScheme.onSurface)
        Spacer(Modifier.width(12.dp))
        Box(modifier = Modifier.weight(1f), contentAlignment = Alignment.CenterEnd) {
            when {
                content != null -> content()
                value != null -> Text(
                    value,
                    style = MaterialTheme.typography.bodyMedium,
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                    textAlign = TextAlign.End,
                )
            }
        }
        if (onClick != null) {
            Spacer(Modifier.width(4.dp))
            Icon(
                imageVector = Icons.AutoMirrored.Filled.KeyboardArrowRight,
                contentDescription = null,
                tint = MaterialTheme.colorScheme.onSurfaceVariant.copy(alpha = 0.5f),
                modifier = Modifier.size(SenkoIconSize.control),
            )
        }
    }
}

/** Icon and tint for a run's outcome: ember for success, error for problems. */
@Composable
internal fun statusIcon(status: BackupHistory.Status): Pair<ImageVector, Color> = when (status) {
    BackupHistory.Status.RUNNING -> Icons.Outlined.Sync to MaterialTheme.colorScheme.onSurfaceVariant
    BackupHistory.Status.SUCCEEDED -> Icons.Outlined.CheckCircle to MaterialTheme.colorScheme.primary
    BackupHistory.Status.COMPLETED_WITH_ISSUES -> Icons.Outlined.Warning to MaterialTheme.colorScheme.error
    BackupHistory.Status.FAILED -> Icons.Outlined.ErrorOutline to MaterialTheme.colorScheme.error
}

/** The outcome of a run as the Status row shows it: a spinner or an icon, then the word. */
@Composable
private fun StatusValue(status: BackupHistory.Status) {
    val (symbol, tint) = statusIcon(status)
    val word = when (status) {
        BackupHistory.Status.RUNNING -> R.string.backup_history_running
        BackupHistory.Status.SUCCEEDED -> R.string.backup_status_succeeded
        BackupHistory.Status.COMPLETED_WITH_ISSUES -> R.string.backup_status_issues
        BackupHistory.Status.FAILED -> R.string.backup_status_failed
    }
    Row(verticalAlignment = Alignment.CenterVertically) {
        if (status == BackupHistory.Status.RUNNING) {
            SenkoSpinner(size = SenkoControl.Spinner.small)
        } else {
            Icon(symbol, contentDescription = null, tint = tint, modifier = Modifier.size(SenkoIconSize.control))
        }
        Spacer(Modifier.width(6.dp))
        Text(stringResource(word), style = MaterialTheme.typography.bodyMedium, color = tint)
    }
}

/** One destination's outcome: a tick or a cross, the name, where it went and why. */
@Composable
private fun DestinationOutcomeRow(outcome: BackupHistory.DestinationOutcome) {
    Row(
        modifier = Modifier
            .settingsDividerInset(SettingsMetrics.LabelInsetWithIcon)
            .fillMaxWidth()
            .heightIn(min = SettingsMetrics.RowMinHeight)
            .padding(horizontal = SettingsMetrics.RowHorizontalPadding, vertical = SettingsMetrics.RowVerticalPadding),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Box(Modifier.size(SettingsMetrics.IconFrame), contentAlignment = Alignment.Center) {
            Icon(
                if (outcome.succeeded) Icons.Outlined.CheckCircle else Icons.Outlined.ErrorOutline,
                contentDescription = null,
                tint = if (outcome.succeeded) MaterialTheme.colorScheme.primary else MaterialTheme.colorScheme.error,
                modifier = Modifier.size(SettingsMetrics.IconSize),
            )
        }
        Spacer(Modifier.width(SettingsMetrics.IconGap))
        Column(modifier = Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
            Text(outcome.name, style = MaterialTheme.typography.bodyLarge, color = MaterialTheme.colorScheme.onSurface)
            destinationSubtitle(outcome)?.let { place ->
                // Cut in the middle: the kind and the end of a long path both stay readable.
                Text(
                    place,
                    style = MaterialTheme.typography.bodySmall,
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                    maxLines = 1,
                    overflow = TextOverflow.MiddleEllipsis,
                )
            }
            outcome.detail?.let { reason ->
                Text(
                    reason,
                    style = MaterialTheme.typography.bodySmall,
                    color = if (outcome.succeeded) MaterialTheme.colorScheme.onSurfaceVariant else MaterialTheme.colorScheme.error,
                )
            }
        }
    }
}

/** One log line: time on the leading edge, message beside it. */
@Composable
private fun LogRow(entry: BackupHistory.LogEntry) {
    // Top-aligned, so a message that wraps keeps its time on the first line.
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .padding(horizontal = SettingsMetrics.RowHorizontalPadding, vertical = 10.dp),
        horizontalArrangement = Arrangement.spacedBy(10.dp),
    ) {
        Text(
            formatTimeOnly(entry.at),
            style = MaterialTheme.typography.bodySmall,
            color = MaterialTheme.colorScheme.onSurfaceVariant,
        )
        Text(
            entry.message,
            style = MaterialTheme.typography.bodySmall,
            color = if (entry.isProblem) MaterialTheme.colorScheme.error else MaterialTheme.colorScheme.onSurface,
            modifier = Modifier.weight(1f),
        )
    }
}

/**
 * "SMB · /backups": backend tag and folder, uppercased because the stored kind
 * is a lower-case rclone type. Null for records without these fields.
 *
 * A stored path may be a `content://` URI, which takes no leading slash.
 */
internal fun destinationSubtitle(d: BackupHistory.DestinationOutcome): String? {
    val kind = d.kind?.trim()?.uppercase()?.takeIf { it.isNotEmpty() }
    val path = d.path?.trim()?.takeIf { it.isNotEmpty() }
    return when {
        kind != null && path != null -> {
            val slash = if ("://" in path || path.startsWith("/")) "" else "/"
            "$kind · $slash$path"
        }
        else -> kind ?: path
    }
}

/** "3m 53s" / "45s", matching iOS's durationText. */
internal fun durationText(millis: Long): String {
    // A clock change can put the finish before the start.
    val seconds = millis.coerceAtLeast(0) / 1_000
    return if (seconds < 60) "${seconds}s" else "${seconds / 60}m ${seconds % 60}s"
}

internal fun formatTimeOnly(millis: Long): String = DateFormat.getTimeInstance(DateFormat.MEDIUM).format(Date(millis))
