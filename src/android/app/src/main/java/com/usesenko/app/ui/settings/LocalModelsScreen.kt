package com.usesenko.app.ui.settings

import android.text.format.Formatter
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.Close
import androidx.compose.material.icons.outlined.Delete
import androidx.compose.material.icons.outlined.Download
import androidx.compose.material.icons.outlined.Memory
import androidx.compose.material.icons.outlined.Refresh
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.unit.dp
import com.usesenko.app.R
import com.usesenko.app.data.repository.ProviderRepository
import com.usesenko.app.provider.local.LocalModelCatalog
import com.usesenko.app.provider.local.LocalModelSpec
import com.usesenko.app.provider.local.LocalModelStore
import com.usesenko.app.provider.local.LocalModelStore.Status
import com.usesenko.app.ui.settings.kit.SettingsGroup
import com.usesenko.app.ui.settings.kit.SettingsItem
import com.usesenko.app.ui.settings.kit.SettingsPage
import com.usesenko.app.ui.settings.kit.SettingsPageText
import kotlinx.coroutines.launch
import com.usesenko.app.ui.components.SenkoDialog
import com.usesenko.app.ui.components.SenkoDialogAction
import com.usesenko.app.ui.components.SenkoActionKind
import androidx.compose.material.icons.outlined.Check
import com.usesenko.app.ui.components.SenkoActionButton
import com.usesenko.app.ui.components.SenkoActionSize
import com.usesenko.app.ui.components.SenkoProgressBar
import com.usesenko.app.ui.components.SenkoSpinner
import com.usesenko.app.ui.theme.SenkoSpace
import com.usesenko.app.ui.theme.SenkoControl

/**
 * Download, cancel and delete on-device LiteRT-LM models. Installed models
 * appear in the model picker under the on-device provider, which the first
 * download adds. Mirrors iOS `LocalModelsSettingsView`.
 */
@Composable
fun LocalModelsScreen(
    providerRepository: ProviderRepository,
    onBack: () -> Unit,
) {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    val statuses by LocalModelStore.statuses.collectAsState()
    var pendingDelete by remember { mutableStateOf<LocalModelSpec?>(null) }
    val memoryGB = remember { LocalModelCatalog.deviceMemoryGB(context) }

    LaunchedEffect(Unit) { LocalModelStore.reload(context) }

    SettingsPage(title = stringResource(R.string.local_models_title), onBack = onBack) {
        SettingsPageText(stringResource(R.string.local_models_intro))
        SettingsGroup(footer = stringResource(R.string.local_models_footer)) {
            LocalModelCatalog.all.forEach { spec ->
                val status = statuses[spec.id] ?: Status.NotInstalled
                val fits = memoryGB >= spec.minimumMemoryGB
                LocalModelRow(
                    spec = spec,
                    status = status,
                    fits = fits,
                    memoryGB = memoryGB,
                    onDownload = { LocalModelStore.download(context, spec, providerRepository) },
                    onCancel = { LocalModelStore.cancel(spec) },
                    onDelete = { pendingDelete = spec },
                )
            }
        }
    }

    pendingDelete?.let { spec ->
        val size = Formatter.formatShortFileSize(context, (statuses[spec.id] as? Status.Installed)?.bytes ?: spec.bytes)
        SenkoDialog(
            title = stringResource(R.string.local_models_delete_title, spec.displayName),
            text = stringResource(R.string.local_models_delete_message, size),
            actions = listOf(
                SenkoDialogAction(stringResource(R.string.cancel), Icons.Outlined.Close, onClick = { pendingDelete = null }),
                SenkoDialogAction(stringResource(R.string.common_delete), Icons.Outlined.Check, SenkoActionKind.Destructive, onClick = {
                    pendingDelete = null
                    scope.launch { LocalModelStore.delete(context, spec, providerRepository) }
                }),
            ),
            onDismiss = { pendingDelete = null },
        )
    }
}

@Composable
private fun LocalModelRow(
    spec: LocalModelSpec,
    status: Status,
    fits: Boolean,
    memoryGB: Int,
    onDownload: () -> Unit,
    onCancel: () -> Unit,
    onDelete: () -> Unit,
) {
    val context = LocalContext.current
    fun size(bytes: Long) = Formatter.formatShortFileSize(context, bytes)
    val state = when (status) {
        is Status.Installed -> stringResource(R.string.local_models_status_installed, size(status.bytes))
        is Status.Downloading -> stringResource(R.string.local_models_status_downloading, size(status.received), size(status.total))
        Status.Verifying -> stringResource(R.string.local_models_status_verifying)
        is Status.Failed -> status.message
        Status.NotInstalled -> if (fits) {
            stringResource(R.string.local_models_status_size, size(spec.bytes))
        } else {
            stringResource(R.string.local_models_status_too_big, spec.minimumMemoryGB, memoryGB)
        }
    }
    Column {
        SettingsItem(
            title = spec.displayName,
            userContent = true,
            subtitle = summary(spec) + "\n" + state,
            icon = Icons.Outlined.Memory,
            trailing = {
                when (status) {
                    is Status.Installed -> SenkoActionButton(stringResource(R.string.common_delete), Icons.Outlined.Delete, onDelete, kind = SenkoActionKind.Destructive, size = SenkoActionSize.Compact)
                    is Status.Downloading, Status.Verifying ->
                        SenkoActionButton(stringResource(R.string.cancel), Icons.Outlined.Close, onCancel, kind = SenkoActionKind.Secondary, size = SenkoActionSize.Compact)
                    is Status.Failed -> SenkoActionButton(stringResource(R.string.retry), Icons.Outlined.Refresh, onDownload, kind = SenkoActionKind.Secondary, size = SenkoActionSize.Compact, enabled = fits)
                    Status.NotInstalled ->
                        SenkoActionButton(stringResource(R.string.local_models_download), Icons.Outlined.Download, onDownload, kind = SenkoActionKind.Secondary, size = SenkoActionSize.Compact, enabled = fits)
                }
            },
        )
        when (status) {
            is Status.Downloading -> SenkoProgressBar(
                progress = { if (status.total > 0) status.received.toFloat() / status.total else 0f },
                modifier = Modifier.fillMaxWidth().padding(start = 56.dp, end = SenkoSpace.s20, bottom = SenkoSpace.s12),
            )
            // Checking the file has no amount to show: a small spinner where the bar was.
            Status.Verifying -> SenkoSpinner(
                size = SenkoControl.Spinner.small,
                modifier = Modifier.padding(start = 56.dp, end = SenkoSpace.s20, bottom = SenkoSpace.s12),
            )
            else -> {}
        }
    }
}


@Composable
private fun summary(spec: LocalModelSpec): String = stringResource(
    when (spec.repo) {
        "litert-community/Qwen3-0.6B" -> R.string.local_models_summary_qwen3_0_6b
        "litert-community/Qwen3-1.7B" -> R.string.local_models_summary_qwen3_1_7b
        "litert-community/gemma-4-E2B-it-litert-lm" -> R.string.local_models_summary_gemma4_e2b
        else -> R.string.local_models_summary_gemma4_e4b
    },
)
