package com.usesenko.app.ui.settings

import androidx.compose.animation.core.animateDpAsState
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Add
import androidx.compose.material.icons.filled.Delete
import androidx.compose.material.icons.filled.Edit
import androidx.compose.material.icons.outlined.GraphicEq
import androidx.compose.material.icons.outlined.Memory
import androidx.compose.material.icons.outlined.VpnKey
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import com.usesenko.app.ui.components.SenkoCircleButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.key
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import com.usesenko.app.R
import com.usesenko.app.auth.OAuthManager
import com.usesenko.app.data.model.ProviderCredential
import com.usesenko.app.data.model.ProviderInstance
import com.usesenko.app.data.model.ProviderType
import com.usesenko.app.data.repository.ProviderRepository
import com.usesenko.app.logging.AppLogger
import com.usesenko.app.managed.SenkoApiClient
import com.usesenko.app.ui.components.SwipeRowAction
import com.usesenko.app.ui.components.SwipeRowActions
import com.usesenko.app.ui.settings.kit.NavigationRow
import com.usesenko.app.ui.components.SenkoSectionEmpty
import com.usesenko.app.ui.settings.kit.SettingsGroup
import com.usesenko.app.ui.settings.kit.SettingsListDivider
import com.usesenko.app.ui.settings.kit.SettingsItem
import com.usesenko.app.ui.settings.kit.SettingsPage
import sh.calvin.reorderable.ReorderableColumn
import com.usesenko.app.ui.theme.SenkoMotion
import com.usesenko.app.ui.theme.senkoSpec
import com.usesenko.app.ui.components.SenkoDialog
import com.usesenko.app.ui.components.SenkoDialogAction
import com.usesenko.app.ui.components.SenkoActionKind
import androidx.compose.material.icons.outlined.Close
import androidx.compose.material.icons.outlined.Check

/**
 * Custom providers: the user's provider instances grouped by provider type
 * (long-press to reorder within a type, swipe for Edit / Delete), then the
 * Voice services each enabled instance contributes. The Senko-managed instance
 * is never listed.
 */
@Composable
fun ProviderListScreen(
    providerRepository: ProviderRepository,
    onBack: () -> Unit,
    onAddProvider: () -> Unit,
    onProviderClick: (String) -> Unit,
    onVoiceServiceClick: (String) -> Unit = {},
    onLocalModels: () -> Unit = {},
) {
    val config by providerRepository.config.collectAsState()
    val instances = config.instances.filter { it.id != SenkoApiClient.INSTANCE_ID }
    var instanceToDelete by remember { mutableStateOf<ProviderInstance?>(null) }

    SettingsPage(
        title = stringResource(R.string.custom_providers),
        onBack = onBack,
        actions = {
            SenkoCircleButton(Icons.Default.Add, stringResource(R.string.provider_list_add_provider), onAddProvider)
        },
    ) {
        if (instances.isEmpty()) {
            SettingsGroup {
                SenkoSectionEmpty(
                    icon = Icons.Outlined.VpnKey,
                    title = stringResource(R.string.provider_list_empty_title),
                    message = stringResource(R.string.provider_list_empty_subtitle),
                )
            }
        } else {
            instances.groupBy { it.providerType }.forEach { (providerType, typeInstances) ->
                SettingsGroup(header = providerType.displayName) {
                    ReorderableProviderSection(
                        instances = typeInstances,
                        providerRepository = providerRepository,
                        onProviderClick = onProviderClick,
                        onDelete = { instanceToDelete = it },
                    )
                }
            }
        }

        // Once a model is installed, the on-device instance above opens the
        // same screen, so the entry row would only repeat it.
        if (instances.none { it.providerType == ProviderType.onDevice }) SettingsGroup(
            header = stringResource(R.string.local_models_provider_label),
        ) {
            NavigationRow(
                title = stringResource(R.string.local_models_title),
                subtitle = stringResource(R.string.local_models_entry_subtitle),
                icon = Icons.Outlined.Memory,
                onClick = onLocalModels,
            )
        }

        val voiceProjection = remember(config) { providerRepository.voiceShadowProjection() }
        val shadows = voiceProjection.providers
        if (shadows.isNotEmpty()) {
            SettingsGroup(
                header = stringResource(R.string.voice_services_section),
                footer = if (voiceProjection.hasFoldedDuplicates) {
                    stringResource(R.string.voice_services_duplicate_hint)
                } else {
                    null
                },
            ) {
                shadows.forEach { shadow ->
                    val counts = listOfNotNull(
                        shadow.inputModels.size.takeIf { it > 0 }
                            ?.let { stringResource(R.string.voice_services_stt_count, it) },
                        shadow.outputModels.size.takeIf { it > 0 }
                            ?.let { stringResource(R.string.voice_services_tts_count, it) },
                    )
                    NavigationRow(
                        userContent = true,
                        title = shadow.displayName,
                        subtitle = counts.takeIf { it.isNotEmpty() }?.joinToString(" · "),
                        icon = Icons.Outlined.GraphicEq,
                        onClick = { onVoiceServiceClick(shadow.instanceId) },
                    )
                }
            }
        }
    }

    instanceToDelete?.let { target ->
        SenkoDialog(
            title = stringResource(R.string.provider_detail_delete_provider),
            text = stringResource(R.string.provider_detail_delete_provider_confirm, target.label),
            actions = listOf(
                SenkoDialogAction(stringResource(R.string.cancel), Icons.Outlined.Close, onClick = { instanceToDelete = null }),
                SenkoDialogAction(stringResource(R.string.common_delete), Icons.Outlined.Check, SenkoActionKind.Destructive, onClick = {
                    providerRepository.removeInstance(target.id)
                    AppLogger.info("ProviderList", "Deleted provider ${target.id}")
                    instanceToDelete = null
                }),
            ),
            onDismiss = { instanceToDelete = null },
        )
    }
}

/** [ids] with the row at [from] dropped at [to], or null when it was let go where it began (or either is out of range). */
internal fun settledOrder(ids: List<String>, from: Int, to: Int): List<String>? =
    if (from == to || from !in ids.indices || to !in ids.indices) null else ids.toMutableList().apply { add(to, removeAt(from)) }

/**
 * The instances of one provider type. A long press lifts a row to move it
 * within the type, and the new order is saved when the row is dropped. A swipe
 * reveals Edit and Delete; Delete only asks the page, which confirms.
 */
@Composable
private fun ReorderableProviderSection(
    instances: List<ProviderInstance>,
    providerRepository: ProviderRepository,
    onProviderClick: (String) -> Unit,
    onDelete: (ProviderInstance) -> Unit,
) {
    val context = LocalContext.current
    // The shown order. It starts over from the saved list only when the set or order of ids changes.
    val savedIds = instances.map { it.id }
    var shown by remember(savedIds) { mutableStateOf(instances) }

    ReorderableColumn(
        list = shown,
        onSettle = { from, to ->
            // A row let go where it began writes nothing.
            settledOrder(shown.map { it.id }, from, to)?.let { ids ->
                shown = ids.mapNotNull { id -> shown.firstOrNull { it.id == id } }
                providerRepository.reorderInstances(ids)
            }
        },
    ) { index, instance, isDragging ->
        key(instance.id) {
            val lift by animateDpAsState(if (isDragging) 4.dp else 0.dp, senkoSpec(SenkoMotion.QUICK), label = "providerRowLift")
            Column {
                if (index > 0) SettingsListDivider()
                Surface(
                    color = MaterialTheme.colorScheme.surfaceContainer,
                    shadowElevation = lift,
                    modifier = Modifier.longPressDraggableHandle(),
                ) {
                    SwipeRowActions(
                        rowColor = MaterialTheme.colorScheme.surfaceContainer,
                        actions = listOf(
                            SwipeRowAction(
                                label = stringResource(R.string.common_edit),
                                icon = Icons.Filled.Edit,
                                containerColor = MaterialTheme.colorScheme.secondaryContainer,
                                contentColor = MaterialTheme.colorScheme.onSecondaryContainer,
                                onClick = { onProviderClick(instance.id) },
                            ),
                            SwipeRowAction(
                                label = stringResource(R.string.common_delete),
                                icon = Icons.Filled.Delete,
                                containerColor = MaterialTheme.colorScheme.errorContainer,
                                contentColor = MaterialTheme.colorScheme.onErrorContainer,
                                onClick = { onDelete(instance) },
                            ),
                        ),
                    ) {
                        val storedKey = providerRepository.loadApiKey(instance.id)
                        val configured = if (instance.credentialType == ProviderCredential.oauth) {
                            OAuthManager.forInstance(context, instance)?.isAuthenticated() == true
                        } else {
                            !storedKey.isNullOrBlank() || instance.allowsEmptyAPIKey
                        }
                        ProviderInstanceRow(
                            instance = instance,
                            modelCount = providerRepository.visibleEntries(instance.id).size,
                            apiKey = storedKey,
                            isActive = configured && instance.isEnabled,
                            onClick = { onProviderClick(instance.id) },
                        )
                    }
                }
            }
        }
    }
}

/**
 * Status dot (ember when configured and enabled), the label, the masked key
 * and the model count, with a Disabled tag for switched-off instances.
 */
@Composable
private fun ProviderInstanceRow(
    instance: ProviderInstance,
    modelCount: Int,
    apiKey: String?,
    isActive: Boolean,
    onClick: () -> Unit,
) {
    // [T-empty-key-compat-endpoints] A keyless compatible endpoint says so
    // instead of the alarming "No API key".
    val keyText = when {
        !apiKey.isNullOrBlank() -> maskKey(apiKey)
        instance.allowsEmptyAPIKey -> stringResource(R.string.provider_no_key_required)
        else -> stringResource(R.string.provider_list_no_api_key)
    }
    val subtitle = listOfNotNull(
        "${stringResource(R.string.provider_list_api_key)} · $keyText",
        if (modelCount > 0) stringResource(R.string.provider_list_models_count, modelCount) else null,
    ).joinToString("\n")
    val dotColor = if (isActive) {
        MaterialTheme.colorScheme.primary
    } else {
        MaterialTheme.colorScheme.onSurfaceVariant.copy(alpha = 0.25f)
    }

    SettingsItem(
        userContent = true,
        title = instance.label,
        subtitle = subtitle,
        showChevron = true,
        onClick = onClick,
        leading = { Box(Modifier.size(8.dp).background(dotColor, CircleShape)) },
        trailing = if (instance.isEnabled) {
            null
        } else {
            {
                Text(
                    text = stringResource(R.string.provider_list_disabled),
                    style = MaterialTheme.typography.labelSmall,
                    fontWeight = FontWeight.Medium,
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                    modifier = Modifier
                        .background(MaterialTheme.colorScheme.surfaceContainerHigh, RoundedCornerShape(50))
                        .padding(horizontal = 6.dp, vertical = 2.dp),
                )
            }
        },
    )
}

/** A key's first 6 and last 4 characters. Keys of 10 or fewer get a fixed mask, so no part of them shows. */
internal fun maskKey(key: String): String =
    if (key.length <= 10) "****" else key.take(6) + "..." + key.takeLast(4)
