package com.usesenko.app.ui.settings

import androidx.compose.foundation.background
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.ArrowForward
import androidx.compose.material.icons.outlined.Check
import androidx.compose.material.icons.outlined.Close
import androidx.compose.material.icons.outlined.EditNote
import androidx.compose.material.icons.outlined.History
import androidx.compose.material.icons.automirrored.outlined.Undo
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableLongStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.unit.dp
import com.usesenko.app.R
import com.usesenko.app.config.ConfigBridge
import com.usesenko.app.config.audit.ConfigAuditActor
import com.usesenko.app.config.audit.ConfigAuditEntry
import com.usesenko.app.config.audit.ConfigAuditLog
import com.usesenko.app.config.audit.ConfigAuditStatus
import com.usesenko.app.ui.components.SenkoSectionEmpty
import com.usesenko.app.ui.settings.kit.SettingsMetrics
import androidx.lifecycle.ViewModel
import androidx.lifecycle.viewModelScope
import com.usesenko.app.ui.theme.SenkoIconSize
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonPrimitive
import com.usesenko.app.ui.components.SenkoDialog
import com.usesenko.app.ui.components.SenkoDialogAction
import com.usesenko.app.ui.components.SenkoActionKind
import com.usesenko.app.ui.components.SenkoActionSize
import com.usesenko.app.ui.components.SenkoActionButton
import com.usesenko.app.ui.theme.SenkoSpace

/** Latest recorded changes. A local confirmation precedes the existing validated revert bridge. */
@Composable
internal fun ConfigAuditScreen(reverts: AuditRevertState, modifier: Modifier = Modifier) {
    val context = LocalContext.current
    val presentation = remember(context, LocalConfiguration.current) { AuditPresentation(context) }
    val log = remember { ConfigAuditLog.get() }
    val revision by log.revision.collectAsState()
    var entries by remember { mutableStateOf(emptyList<ConfigAuditEntry>()) }
    var usage by remember { mutableStateOf(ConfigAuditLog.Usage(0, 1000)) }

    LaunchedEffect(revision) {
        val loaded = withContext(Dispatchers.IO) { log.recent(limit = 200) to log.usage() }
        entries = loaded.first
        usage = loaded.second
        presentation.now = System.currentTimeMillis()
    }

    LazyColumn(
        modifier = modifier.fillMaxSize(),
        contentPadding = PaddingValues(bottom = 24.dp),
        verticalArrangement = Arrangement.spacedBy(12.dp),
        horizontalAlignment = Alignment.CenterHorizontally,
    ) {
        item {
            Column(Modifier.settingsContentWidth().padding(horizontal = 20.dp, vertical = 8.dp),
                verticalArrangement = Arrangement.spacedBy(8.dp)) {
                Text(stringResource(R.string.logs_config_explanation), style = MaterialTheme.typography.bodyMedium,
                    color = MaterialTheme.colorScheme.onSurfaceVariant)
                if (usage.count > entries.size) {
                    Text(stringResource(R.string.logs_config_latest), style = MaterialTheme.typography.bodySmall,
                        color = MaterialTheme.colorScheme.onSurfaceVariant)
                }
                Text(stringResource(R.string.logs_config_used_count, usage.count, usage.capacity),
                    style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
            }
        }
        if (entries.isEmpty()) {
            item {
                SenkoSectionEmpty(title = stringResource(R.string.logs_config_empty), icon = Icons.Outlined.History,
                    modifier = Modifier.settingsContentWidth().padding(top = 36.dp))
            }
        } else {
            items(entries, key = { it.id }) { entry ->
                AuditEntryCard(entry = entry, time = presentation.time(entry.at),
                    pending = entry.id in reverts.pending,
                    onRevert = { reverts.askRevert(entry) })
            }
        }
    }

    // Held by the page's view model: a rotation or a switch to another tab keeps the question open.
    reverts.revertCandidate?.let { entry ->
        SenkoDialog(
            title = stringResource(R.string.logs_config_revert_dialog_title),
            text = null,
            actions = listOf(
                SenkoDialogAction(stringResource(R.string.logs_config_dialog_cancel), Icons.Outlined.Close, onClick = { reverts.dismissRevert() }),
                SenkoDialogAction(stringResource(R.string.logs_config_revert), Icons.AutoMirrored.Outlined.Undo, SenkoActionKind.Destructive,
                    onClick = { reverts.confirmRevert() }),
            ),
            onDismiss = { reverts.dismissRevert() },
        ) {
                Column(
                    modifier = Modifier.verticalScroll(rememberScrollState()),
                    verticalArrangement = Arrangement.spacedBy(SenkoSpace.s4),
                ) {
                    Text(entry.key, style = monoStyle(MaterialTheme.typography.bodyMedium))
                    // A revert goes from the value that was written back to the one before it.
                    Text(
                        auditDisplayJSON(entry.newValueJSON) + " → " + auditDisplayJSON(entry.oldValueJSON),
                        style = monoStyle(MaterialTheme.typography.bodySmall),
                        color = MaterialTheme.colorScheme.onSurfaceVariant,
                    )
                }
        }
    }

    reverts.result?.let { result ->
        val outcome = result.outcome
        SenkoDialog(
            title = stringResource(if (outcome.ok) R.string.logs_config_revert_success_title else R.string.logs_config_revert_failed_title),
            text = if (outcome.ok) stringResource(R.string.logs_config_revert_success_body)
                else outcome.reason ?: stringResource(R.string.logs_config_revert_unknown_error),
            actions = listOf(
                SenkoDialogAction(stringResource(R.string.logs_config_dialog_ok), Icons.Outlined.Check, SenkoActionKind.Primary, onClick = { reverts.acknowledge() }),
            ),
            onDismiss = { reverts.acknowledge() },
        )
    }
}

private fun monoStyle(base: TextStyle): TextStyle = base.copy(fontFamily = FontFamily.Monospace)

/** One audit entry as a settings card: status, who and when, key, old → new, note, action. */
@Composable
private fun AuditEntryCard(entry: ConfigAuditEntry, time: String, pending: Boolean, onRevert: () -> Unit) {
    Column(
        modifier = Modifier
            .settingsContentWidth()
            .padding(horizontal = SettingsMetrics.PageGutter)
            .clip(RoundedCornerShape(SettingsMetrics.CardCorner))
            .background(MaterialTheme.colorScheme.surfaceContainer)
            .padding(horizontal = SettingsMetrics.RowHorizontalPadding, vertical = 14.dp),
        verticalArrangement = Arrangement.spacedBy(6.dp),
    ) {
        Row(verticalAlignment = Alignment.CenterVertically) {
            StatusBadge(entry.status)
            Spacer(Modifier.width(8.dp))
            Text(
                actorLabel(entry.actor),
                style = MaterialTheme.typography.bodySmall,
                color = MaterialTheme.colorScheme.onSurfaceVariant,
                modifier = Modifier.weight(1f),
            )
            Text(
                time,
                style = MaterialTheme.typography.bodySmall,
                color = MaterialTheme.colorScheme.onSurfaceVariant,
            )
        }
        Text(entry.key, style = monoStyle(MaterialTheme.typography.bodyMedium), color = MaterialTheme.colorScheme.onSurface)
        Row(verticalAlignment = Alignment.Top) {
            Text(
                auditDisplayJSON(entry.oldValueJSON),
                style = monoStyle(MaterialTheme.typography.bodySmall),
                color = MaterialTheme.colorScheme.onSurfaceVariant,
                modifier = Modifier.weight(1f),
            )
            Icon(
                Icons.AutoMirrored.Filled.ArrowForward,
                contentDescription = null,
                tint = MaterialTheme.colorScheme.onSurfaceVariant,
                modifier = Modifier.padding(horizontal = 6.dp).size(SenkoIconSize.inline),
            )
            Text(
                auditDisplayJSON(entry.newValueJSON),
                style = monoStyle(MaterialTheme.typography.bodySmall),
                // Only a change that is still in effect reads as current.
                color = if (entry.status == ConfigAuditStatus.APPLIED) {
                    MaterialTheme.colorScheme.onSurface
                } else {
                    MaterialTheme.colorScheme.onSurfaceVariant
                },
                modifier = Modifier.weight(1f),
            )
        }
        entry.caption?.takeIf { it.isNotEmpty() }?.let { caption ->
            Row(verticalAlignment = Alignment.Top) {
                Icon(
                    Icons.Outlined.EditNote,
                    contentDescription = null,
                    tint = MaterialTheme.colorScheme.primary,
                    modifier = Modifier.padding(end = 6.dp).size(SenkoIconSize.inline),
                )
                Text(caption, style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
            }
        }
        when (entry.status) {
            ConfigAuditStatus.APPLIED -> {
                // An earlier value recorded with a hidden part is not the value that was set: nothing to put back.
                val canRevert = remember(entry.id, entry.oldValueJSON) { ConfigBridge.canRevert(entry) }
                SenkoActionButton(stringResource(R.string.logs_config_revert_chip), Icons.AutoMirrored.Outlined.Undo, onRevert,
                    kind = SenkoActionKind.Secondary, size = SenkoActionSize.Compact, enabled = canRevert && !pending)
                if (!canRevert) {
                    Text(
                        stringResource(R.string.logs_config_revert_hidden_part),
                        style = MaterialTheme.typography.bodySmall,
                        color = MaterialTheme.colorScheme.onSurfaceVariant,
                    )
                }
            }
            ConfigAuditStatus.REVERTED -> Text(
                stringResource(R.string.logs_config_reverted_label),
                style = MaterialTheme.typography.bodySmall,
                color = MaterialTheme.colorScheme.secondary,
            )
            else -> Unit
        }
    }
}

@Composable
private fun actorLabel(actor: ConfigAuditActor): String = stringResource(
    when (actor) {
        ConfigAuditActor.AGENT -> R.string.logs_config_source_agent
        ConfigAuditActor.USER -> R.string.logs_config_source_user
        ConfigAuditActor.AGENT_REVERT -> R.string.logs_config_source_agent_revert
        ConfigAuditActor.USER_REVERT -> R.string.logs_config_source_user_revert
    },
)

@Composable
private fun StatusBadge(status: ConfigAuditStatus) {
    val label = stringResource(
        when (status) {
            ConfigAuditStatus.APPLIED -> R.string.logs_config_status_applied
            ConfigAuditStatus.REJECTED -> R.string.logs_config_status_rejected
            ConfigAuditStatus.TIMEOUT -> R.string.logs_config_status_timeout
            ConfigAuditStatus.REVERTED -> R.string.logs_config_status_reverted
        },
    )
    Text(
        text = label,
        style = MaterialTheme.typography.labelMedium,
        color = if (status == ConfigAuditStatus.APPLIED) {
            MaterialTheme.colorScheme.primary
        } else {
            MaterialTheme.colorScheme.onSurfaceVariant
        },
        modifier = Modifier
            .background(MaterialTheme.colorScheme.surfaceContainerHigh, RoundedCornerShape(50))
            .padding(horizontal = 10.dp, vertical = 4.dp),
    )
}

/**
 * A recorded value as the history shows it. Text is shown without its JSON quotes. An address is shown without
 * what it may hide, also when the entry was recorded before the history redacted addresses: the commands'
 * own [ConfigBridge.shownAuditValue] does that, and the file is not rewritten.
 */
internal fun auditDisplayJSON(raw: String): String {
    if (raw.isEmpty()) return "—"
    val shown = ConfigBridge.shownAuditValue(raw)
    val primitive = runCatching { Json.parseToJsonElement(shown) as? JsonPrimitive }.getOrNull()
    return if (primitive?.isString == true) primitive.content else shown
}

internal sealed interface AuditAge {
    data object Now : AuditAge
    data object Yesterday : AuditAge
    data object Date : AuditAge
    data class Minutes(val count: Int) : AuditAge
    data class Hours(val count: Int) : AuditAge
}

internal fun auditAge(epoch: Long, now: Long, calendar: java.util.Calendar): AuditAge {
    if (epoch > now) return AuditAge.Now
    val seconds = (now - epoch) / 1000
    if (seconds < 60) return AuditAge.Now
    fun day(value: Long): List<Int> = (calendar.clone() as java.util.Calendar).run {
        timeInMillis = value
        listOf(get(java.util.Calendar.ERA), get(java.util.Calendar.YEAR), get(java.util.Calendar.DAY_OF_YEAR))
    }
    val yesterday = (calendar.clone() as java.util.Calendar).apply {
        timeInMillis = now
        add(java.util.Calendar.DAY_OF_MONTH, -1)
    }.timeInMillis
    if (day(epoch) == day(yesterday)) return AuditAge.Yesterday
    if (day(epoch) != day(now)) return AuditAge.Date
    return if (seconds < 3600) AuditAge.Minutes((seconds / 60).toInt()) else AuditAge.Hours((seconds / 3600).toInt())
}

private class AuditPresentation(
    private val context: android.content.Context,
    private val calendar: java.util.Calendar = java.util.Calendar.getInstance(),
) {
    var now by mutableLongStateOf(System.currentTimeMillis())
    private val formatter = java.text.DateFormat.getDateInstance(java.text.DateFormat.SHORT).apply {
        timeZone = calendar.timeZone
    }
    fun time(epoch: Long): String = when (val age = auditAge(epoch, now, calendar)) {
        AuditAge.Now -> context.getString(R.string.logs_config_time_just_now)
        AuditAge.Yesterday -> context.getString(R.string.logs_config_time_yesterday)
        AuditAge.Date -> formatter.format(java.util.Date(epoch))
        is AuditAge.Minutes -> context.getString(R.string.logs_config_time_min_ago, age.count)
        is AuditAge.Hours -> context.getString(R.string.logs_config_time_hr_ago, age.count)
        }
    }

internal data class AuditRevertOutcome(val ok: Boolean, val reason: String? = null)
internal data class AuditRevertResult(val entryID: String, val outcome: AuditRevertOutcome)

/** Nav-entry lifetime: switching tabs cannot cancel an explicit confirmation or discard its result. */
internal class AuditRevertState(
    private val bridge: suspend (String) -> AuditRevertOutcome = { id ->
        withContext(Dispatchers.IO) {
            val result = ConfigBridge.auditRevert(id = id, actorRaw = "user-revert", sessionId = null, skipConfirmation = true)
            AuditRevertOutcome(result.optBoolean("ok", false), result.optString("reason").takeIf { result.has("reason") })
        }
    },
) : ViewModel() {
    var pending by mutableStateOf(emptySet<String>())
        private set
    private var results by mutableStateOf(emptyList<AuditRevertResult>())
    val result: AuditRevertResult? get() = results.firstOrNull()

    /** The entry whose revert question is open, or null. */
    var revertCandidate by mutableStateOf<ConfigAuditEntry?>(null)
        private set

    /** Opens the revert question on [entry], unless its revert is already running. */
    fun askRevert(entry: ConfigAuditEntry) {
        if (entry.id !in pending) revertCandidate = entry
    }

    /** Closes the question; nothing is reverted. */
    fun dismissRevert() {
        revertCandidate = null
    }

    /** Closes the question, then reverts its entry. */
    fun confirmRevert(): Job? {
        val entry = revertCandidate ?: return null
        revertCandidate = null
        return confirm(entry.id)
    }

    fun confirm(id: String): Job? {
        if (id in pending) return null
        pending = pending + id
        return viewModelScope.launch {
            try {
                val outcome = bridge(id)
                results = results + AuditRevertResult(id, outcome)
            } catch (cancelled: CancellationException) {
                throw cancelled
            } catch (error: Exception) {
                results = results + AuditRevertResult(id, AuditRevertOutcome(false, error.message))
            } finally {
                pending = pending - id
            }
        }
    }

    fun acknowledge() { results = results.drop(1) }
}
