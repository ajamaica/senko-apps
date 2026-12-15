package com.usesenko.app.privacy

import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.outlined.OpenInNew
import androidx.compose.material.icons.outlined.Check
import androidx.compose.material.icons.outlined.Key
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.platform.LocalUriHandler
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.unit.dp
import com.usesenko.app.R
import com.usesenko.app.ui.components.SenkoActionButton
import com.usesenko.app.ui.components.SenkoActionKind
import com.usesenko.app.ui.components.SenkoActionSize
import com.usesenko.app.ui.theme.SenkoIconSize
import com.usesenko.app.ui.theme.SenkoSpace

/** Informational only: there is no acceptance state and this never gates AI requests. */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun AIDataSharingSheet(onDismiss: () -> Unit) {
    val uriHandler = LocalUriHandler.current
    val maxHeight = (LocalConfiguration.current.screenHeightDp * 0.85f).dp
    ModalBottomSheet(
        onDismissRequest = onDismiss,
        sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true),
        modifier = Modifier.testTag("aiDataSharing.sheet"),
    ) {
        Column(Modifier.fillMaxWidth().heightIn(max = maxHeight)) {
            Column(
                modifier = Modifier.weight(1f, fill = false).verticalScroll(rememberScrollState())
                    .padding(horizontal = 24.dp),
                verticalArrangement = Arrangement.spacedBy(20.dp),
            ) {
                Icon(Icons.Outlined.Key, contentDescription = null, tint = MaterialTheme.colorScheme.primary,
                    modifier = Modifier.size(SenkoIconSize.display))
                Text(stringResource(R.string.ai_data_title), style = MaterialTheme.typography.headlineMedium)
                Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
                    Text(stringResource(R.string.ai_data_what), style = MaterialTheme.typography.titleMedium)
                    Text(stringResource(R.string.ai_data_messages))
                    Text(stringResource(R.string.ai_data_files))
                    Text(stringResource(R.string.ai_data_tools))
                    Text(stringResource(R.string.ai_data_voice))
                }
                Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    Text(stringResource(R.string.ai_data_who), style = MaterialTheme.typography.titleMedium)
                    Text(stringResource(R.string.ai_data_managed))
                    Text(stringResource(R.string.ai_data_custom))
                }
                Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    Text(stringResource(R.string.ai_data_why), style = MaterialTheme.typography.titleMedium)
                    Text(stringResource(R.string.ai_data_purpose))
                }
                SenkoActionButton(stringResource(R.string.ai_data_policy), Icons.AutoMirrored.Outlined.OpenInNew,
                    { uriHandler.openUri("https://senko.computer/policy") }, kind = SenkoActionKind.Secondary, size = SenkoActionSize.Compact)
            }
            SenkoActionButton(stringResource(R.string.ai_data_done), Icons.Outlined.Check, onDismiss,
                kind = SenkoActionKind.Secondary, size = SenkoActionSize.Compact,
                modifier = Modifier.align(Alignment.End).padding(SenkoSpace.s16))
        }
    }
}
