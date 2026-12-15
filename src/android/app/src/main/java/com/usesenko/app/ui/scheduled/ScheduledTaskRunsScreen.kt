package com.usesenko.app.ui.scheduled

import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.ArrowBack
import androidx.compose.material.icons.automirrored.filled.KeyboardArrowRight
import androidx.compose.material.icons.filled.CheckCircle
import androidx.compose.material.icons.filled.Error
import androidx.compose.material.icons.outlined.History
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Scaffold
import androidx.compose.material3.Text
import androidx.compose.material3.TopAppBar
import androidx.compose.material3.TopAppBarDefaults
import androidx.compose.runtime.Composable
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.lifecycle.viewmodel.compose.viewModel
import com.usesenko.app.R
import com.usesenko.app.scheduled.ScheduledRun
import com.usesenko.app.ui.components.SenkoCircleButton
import com.usesenko.app.ui.settings.kit.RowFrame
import com.usesenko.app.ui.settings.kit.SettingsListDivider
import com.usesenko.app.ui.settings.kit.SettingsMetrics
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale
import com.usesenko.app.ui.theme.SenkoIconSize

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun ScheduledTaskRunsScreen(taskId: String, onBack: () -> Unit, onOpenSession: (sessionId: String) -> Unit) {
    val context = LocalContext.current
    val model: ScheduledTasksViewModel = viewModel(factory = ScheduledTasksViewModel.factory(context))
    val tasks by model.tasks.collectAsState()
    val task = tasks.firstOrNull { it.id == taskId }
    val history = task?.runHistory.orEmpty()
    val colors = MaterialTheme.colorScheme

    Scaffold(
        containerColor = colors.background,
        topBar = {
            TopAppBar(
                title = { RunsTitle(task?.label) },
                navigationIcon = {
                    Box(Modifier.padding(start = 12.dp, end = 8.dp)) {
                        SenkoCircleButton(Icons.AutoMirrored.Filled.ArrowBack, stringResource(R.string.back), onBack)
                    }
                },
                colors = TopAppBarDefaults.topAppBarColors(containerColor = colors.background),
            )
        },
    ) { insets ->
        if (history.isEmpty()) {
            EmptyRuns(Modifier.padding(insets))
        } else {
            LazyColumn(Modifier.fillMaxSize().padding(insets), contentPadding = PaddingValues(vertical = 8.dp)) {
                itemsIndexed(history, key = { index, run -> runKey(index, run) }) { index, run ->
                    if (index > 0) SettingsListDivider()
                    RunRow(run, onOpenSession)
                }
            }
        }
    }
}

/** Two runs can share a timestamp, and a list crashes on a repeated key. */
internal fun runKey(index: Int, run: ScheduledRun): String = "$index:${run.firedAt}"

@Composable
private fun RunsTitle(label: String?) {
    Column {
        Text(stringResource(R.string.scheduled_task_runs_title), style = MaterialTheme.typography.titleMedium)
        label?.takeIf { it.isNotBlank() }?.let {
            Text(
                it,
                style = MaterialTheme.typography.bodySmall,
                color = MaterialTheme.colorScheme.onSurfaceVariant,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
            )
        }
    }
}

@Composable
private fun EmptyRuns(modifier: Modifier) {
    Box(modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
        Column(Modifier.padding(32.dp), horizontalAlignment = Alignment.CenterHorizontally) {
            Icon(Icons.Outlined.History, null, Modifier.size(SenkoIconSize.hero), tint = MaterialTheme.colorScheme.onSurfaceVariant)
            Spacer(Modifier.height(16.dp))
            Text(
                stringResource(R.string.scheduled_task_runs_empty),
                color = MaterialTheme.colorScheme.onSurfaceVariant,
                textAlign = TextAlign.Center,
            )
        }
    }
}

/** Opens the run's chat. A run that never reached a session has nothing to open. */
@Composable
private fun RunRow(run: ScheduledRun, onOpenSession: (String) -> Unit) {
    val colors = MaterialTheme.colorScheme
    val session = run.sessionId
    RowFrame(
        modifier = if (session != null) Modifier.clickable { onOpenSession(session) } else Modifier,
        hasLeading = true,
        leading = {
            Icon(
                if (run.ok) Icons.Default.CheckCircle else Icons.Default.Error,
                null,
                Modifier.size(SettingsMetrics.IconSize),
                tint = if (run.ok) colors.primary else colors.error,
            )
        },
        label = { RunRowContent(run) },
        trailing = {
            if (session != null) {
                Spacer(Modifier.width(8.dp))
                Icon(
                    Icons.AutoMirrored.Filled.KeyboardArrowRight,
                    stringResource(R.string.scheduled_task_runs_open_session),
                    Modifier.size(SenkoIconSize.control),
                    tint = colors.onSurfaceVariant,
                )
            }
        },
    )
}

@Composable
private fun RunRowContent(run: ScheduledRun) {
    Column {
        Text(
            SimpleDateFormat("MMM d, HH:mm:ss", Locale.getDefault()).format(Date(run.firedAt)),
            style = MaterialTheme.typography.bodyLarge,
        )
        run.preview?.takeIf { it.isNotEmpty() }?.let { preview ->
            Spacer(Modifier.height(2.dp))
            Text(
                preview,
                style = MaterialTheme.typography.bodySmall,
                color = MaterialTheme.colorScheme.onSurfaceVariant,
                maxLines = 2,
                overflow = TextOverflow.Ellipsis,
            )
        }
    }
}
