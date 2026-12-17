@file:JvmName("OnboardingModelSelectionScreenKt")

package com.usesenko.app.ui.onboarding

import com.usesenko.app.ui.components.SenkoCircleButton
import com.usesenko.app.ui.components.SenkoNavigationBar
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.ArrowBack
import androidx.compose.material.icons.automirrored.outlined.ArrowForward
import androidx.compose.material.icons.outlined.Check
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.unit.dp
import com.usesenko.app.R
import com.usesenko.app.data.model.ModelEntry
import com.usesenko.app.data.model.ModelGroup
import com.usesenko.app.data.repository.ProviderRepository
import androidx.compose.ui.platform.LocalDensity
import com.usesenko.app.ui.components.SenkoActionButton
import com.usesenko.app.ui.components.SenkoActionKind
import com.usesenko.app.ui.components.SenkoActionSize
import com.usesenko.app.ui.components.SenkoField
import com.usesenko.app.ui.components.SenkoSpinner
import com.usesenko.app.ui.theme.LocalSenkoTextScale
import com.usesenko.app.ui.theme.SenkoSpace
import com.usesenko.app.ui.theme.SenkoType
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch

/** Selects an ordered, screen-local set and preserves an existing primary group. */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun OnboardingModelSelectionScreen(
    providerRepository: ProviderRepository,
    onBack: () -> Unit,
) {
    val configuration by providerRepository.config.collectAsState()
    val picks = remember { mutableStateListOf<String>() }
    var filter by remember { mutableStateOf("") }
    LaunchedEffect(providerRepository) {
        providerRepository.instances.filter { it.isEnabled }.forEach { provider ->
            launch(Dispatchers.IO) { providerRepository.refreshModels(provider) }
        }
    }
    val enabled = configuration.instances.filter { it.isEnabled }.associateBy { it.id }
    val available = configuration.modelEntries.filter { !it.isHidden && it.providerInstanceId in enabled }
    val visible = available.filter {
        filter.isBlank() || it.model.displayName.contains(filter, ignoreCase = true) ||
            it.model.id.contains(filter, ignoreCase = true)
    }.groupBy { it.providerInstanceId }

    val defaultGroupName = stringResource(R.string.onboarding_default_group_name)

    Scaffold(topBar = {
        SenkoNavigationBar(
            title = { Text(stringResource(R.string.onboarding_select_models_title)) },
            navigationIcon = {
                SenkoCircleButton(Icons.AutoMirrored.Filled.ArrowBack, stringResource(R.string.common_back), onBack)
            },
            actions = {
                SenkoActionButton(stringResource(R.string.common_skip), Icons.AutoMirrored.Outlined.ArrowForward, onBack,
                    kind = SenkoActionKind.Secondary, size = SenkoActionSize.Compact)
            },
        )
    }) { insets ->
        Column(Modifier.fillMaxSize().padding(insets).padding(horizontal = 16.dp)) {
            Text(
                stringResource(R.string.onboarding_select_models_subtitle),
                style = MaterialTheme.typography.bodyMedium,
                color = MaterialTheme.colorScheme.onSurfaceVariant,
            )
            Spacer(Modifier.height(12.dp))
            SenkoField(
                label = stringResource(R.string.onboarding_filter_models),
                value = filter,
                onValueChange = { filter = it },
            )
            Spacer(Modifier.height(8.dp))
            if (available.isEmpty()) {
                Box(Modifier.weight(1f).fillMaxWidth(), contentAlignment = Alignment.Center) {
                    Column(horizontalAlignment = Alignment.CenterHorizontally) {
                        SenkoSpinner()
                        Spacer(Modifier.height(8.dp))
                        Text(stringResource(R.string.onboarding_loading_models),
                            style = MaterialTheme.typography.bodySmall,
                            color = MaterialTheme.colorScheme.onSurfaceVariant)
                    }
                }
            } else {
                LazyColumn(
                    Modifier.weight(1f).fillMaxWidth(),
                    verticalArrangement = Arrangement.spacedBy(2.dp),
                ) {
                    visible.forEach { (providerId, entries) ->
                        item(key = "provider:$providerId") {
                            Text(enabled.getValue(providerId).label,
                                modifier = Modifier.padding(vertical = 8.dp),
                                style = MaterialTheme.typography.titleSmall,
                                color = MaterialTheme.colorScheme.primary)
                        }
                        items(entries, key = { "model:${it.id}" }) { entry ->
                            Column {
                                ModelChoice(entry, picks.indexOf(entry.id) + 1, picks.size < 3) {
                                    if (!picks.remove(entry.id) && picks.size < 3) picks.add(entry.id)
                                }
                                HorizontalDivider()
                            }
                        }
                    }
                }
            }
            Spacer(Modifier.height(8.dp))
            SenkoActionButton(
                stringResource(R.string.onboarding_done_count, picks.size), Icons.Outlined.Check,
                onClick = {
                    if (picks.isNotEmpty()) {
                        val group = ModelGroup(name = defaultGroupName, memberEntryIds = picks.toMutableList())
                        providerRepository.addGroup(group)
                        if (providerRepository.defaultPrimaryGroupId == null) {
                            providerRepository.defaultPrimaryGroupId = group.id
                        }
                        onBack()
                    }
                },
                enabled = picks.isNotEmpty(),
                fillWidth = true,
                modifier = Modifier.fillMaxWidth(),
            )
            Spacer(Modifier.height(16.dp))
        }
    }
}

@Composable
private fun ModelChoice(entry: ModelEntry, ordinal: Int, hasRoom: Boolean, toggle: () -> Unit) {
    Row(
        Modifier.fillMaxWidth().clickable(enabled = ordinal > 0 || hasRoom, onClick = toggle)
            .padding(horizontal = 4.dp, vertical = 10.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        // The ordinal follows the text size (system and in-app), so its circle grows with it.
        val circle = 26.dp * LocalDensity.current.fontScale * LocalSenkoTextScale.current
        Box(
            Modifier.size(circle).clip(CircleShape).background(
                if (ordinal > 0) MaterialTheme.colorScheme.primary else MaterialTheme.colorScheme.surfaceVariant),
            contentAlignment = Alignment.Center,
        ) {
            if (ordinal > 0) Text(ordinal.toString(), style = SenkoType.emphasis(SenkoType.caption),
                color = MaterialTheme.colorScheme.onPrimary)
        }
        Spacer(Modifier.width(SenkoSpace.s12))
        Column {
            Text(entry.model.displayName, style = MaterialTheme.typography.bodyMedium)
            Text(entry.model.id, style = MaterialTheme.typography.bodySmall,
                color = MaterialTheme.colorScheme.onSurfaceVariant)
        }
    }
}
