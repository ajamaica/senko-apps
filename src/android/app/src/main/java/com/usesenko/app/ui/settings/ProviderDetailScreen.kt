package com.usesenko.app.ui.settings

import com.usesenko.app.ui.components.SenkoIconTone
import com.usesenko.app.ui.components.SenkoIconButton
import android.content.Context
import android.content.Intent
import androidx.compose.foundation.ExperimentalFoundationApi
import androidx.compose.foundation.background
import androidx.compose.foundation.combinedClickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.selection.selectableGroup
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.outlined.InsertDriveFile
import androidx.compose.material.icons.automirrored.outlined.Login
import androidx.compose.material.icons.automirrored.outlined.Logout
import androidx.compose.material.icons.automirrored.outlined.VolumeUp
import androidx.compose.material.icons.outlined.Add
import androidx.compose.material.icons.outlined.AddPhotoAlternate
import androidx.compose.material.icons.outlined.Check
import androidx.compose.material.icons.outlined.Close
import androidx.compose.material.icons.outlined.Delete
import androidx.compose.material.icons.outlined.Edit
import androidx.compose.material.icons.outlined.GraphicEq
import androidx.compose.material.icons.outlined.Image
import androidx.compose.material.icons.outlined.IosShare
import androidx.compose.material.icons.outlined.Key
import androidx.compose.material.icons.outlined.Mic
import androidx.compose.material.icons.outlined.MovieCreation
import androidx.compose.material.icons.outlined.Refresh
import androidx.compose.material.icons.outlined.Save
import androidx.compose.material.icons.outlined.Token
import androidx.compose.material.icons.outlined.Tune
import androidx.compose.material.icons.outlined.Videocam
import androidx.compose.material.icons.outlined.Visibility
import androidx.compose.material.icons.outlined.VisibilityOff
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import com.usesenko.app.ui.components.SenkoCircleButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.lifecycle.ViewModel
import androidx.lifecycle.viewmodel.compose.viewModel
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.input.PasswordVisualTransformation
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.input.VisualTransformation
import androidx.compose.ui.unit.dp
import androidx.core.content.FileProvider
import com.usesenko.app.R
import com.usesenko.app.auth.ClaudeOAuthManager
import com.usesenko.app.auth.KimiOAuthManager
import com.usesenko.app.auth.OAuthManager
import com.usesenko.app.auth.OpenAIOAuthManager
import com.usesenko.app.auth.OpenRouterOAuthManager
import com.usesenko.app.auth.XAIOAuthManager
import com.usesenko.app.data.model.ImageEndpointMode
import com.usesenko.app.data.model.ModelEntry
import com.usesenko.app.data.model.ProviderCredential
import com.usesenko.app.data.model.ProviderInstance
import com.usesenko.app.data.model.ProviderType
import com.usesenko.app.data.repository.ProviderRepository
import com.usesenko.app.logging.AppLogger
import com.usesenko.app.ui.settings.kit.ChoiceRow
import com.usesenko.app.ui.settings.kit.DestructiveRow
import com.usesenko.app.ui.settings.kit.NavigationRow
import com.usesenko.app.ui.settings.kit.SecretFieldRow
import com.usesenko.app.ui.settings.kit.SettingsBlock
import com.usesenko.app.ui.settings.kit.SettingsGroup
import com.usesenko.app.ui.settings.kit.SettingsItem
import com.usesenko.app.ui.settings.kit.SettingsPage
import com.usesenko.app.ui.settings.kit.SwitchRow
import com.usesenko.app.ui.settings.kit.TextFieldRow
import com.usesenko.app.ui.util.bringIntoViewOnFocus
import kotlinx.coroutines.launch
import java.io.File
import com.usesenko.app.ui.components.SenkoDialog
import com.usesenko.app.ui.components.SenkoDialogAction
import com.usesenko.app.ui.components.SenkoActionKind
import com.usesenko.app.ui.components.SenkoSpinner
import com.usesenko.app.ui.components.SenkoMenu
import com.usesenko.app.ui.settings.kit.LocalSettingsNotes
import com.usesenko.app.ui.components.SenkoActionButton
import com.usesenko.app.ui.components.SenkoActionSize
import com.usesenko.app.ui.components.SenkoMenuItem
import com.usesenko.app.ui.components.SenkoMenuTone

private const val TAG = "ProviderDetail"

/**
 * One provider instance: label, credential (API key or OAuth plus an optional
 * manual bearer token), endpoint settings, API format, Azure and image-endpoint
 * modes, the enabled switch, its Voice Service link, thinking rules and the
 * model list (tap opens a model, long-press hides/shows or deletes it).
 */
@Composable
fun ProviderDetailScreen(
    instanceId: String,
    providerRepository: ProviderRepository,
    onBack: () -> Unit,
    onModelEntryClick: (String) -> Unit = {},
    onAddCustomModel: () -> Unit = {},
    onVoiceServiceClick: (String) -> Unit = {},
) {
    androidx.compose.runtime.key(instanceId) {
        ProviderDetailContent(instanceId, providerRepository, onBack, onModelEntryClick, onAddCustomModel, onVoiceServiceClick)
    }
}

@Composable
private fun ProviderDetailContent(
    instanceId: String,
    providerRepository: ProviderRepository,
    onBack: () -> Unit,
    onModelEntryClick: (String) -> Unit,
    onAddCustomModel: () -> Unit,
    onVoiceServiceClick: (String) -> Unit,
) {
    val config by providerRepository.config.collectAsState()
    val instance = config.instances.find { it.id == instanceId }
    var showModelChoice by remember { mutableStateOf(false) }
    if (showModelChoice) {
        ProviderAddedModelsScreen(providerRepository, instanceId, { showModelChoice = false }, justAdded = false)
        return
    }
    var showDeleteDialog by remember { mutableStateOf(false) }
    // T143: confirm before deleting a custom model entry. Built-in entries
    // can't be deleted (the repo re-creates them from ProviderType.builtInModels
    // on the next refresh); they can only be hidden.
    var entryToDelete by remember { mutableStateOf<ModelEntry?>(null) }
    var deleted by remember { mutableStateOf(false) }
    val context = LocalContext.current
    if (instance == null) {
        if (!deleted) androidx.compose.runtime.LaunchedEffect(instanceId) { onBack() }
        return
    }
    val isOAuthProvider = instance.credentialType == ProviderCredential.oauth

    SettingsPage(
        title = instance.label,
        onBack = onBack,
        actions = {
            SenkoCircleButton(Icons.Outlined.IosShare, stringResource(R.string.provider_detail_export), onClick = {
                AppLogger.info(TAG, "Exporting ${instance.id}")
                exportProviderInstance(context, providerRepository, instance)
            })
        },
    ) {
        SettingsGroup {
            NavigationRow(
                title = stringResource(R.string.provider_use_in_new_chats),
                subtitle = stringResource(R.string.provider_detail_use_in_new_chats_subtitle),
                icon = Icons.Outlined.Tune,
                onClick = { showModelChoice = true },
            )
        }

        LabelGroup(instance, providerRepository)

        if (isOAuthProvider) {
            SettingsGroup(
                header = stringResource(R.string.add_provider_credential),
                footer = stringResource(R.string.provider_detail_oauth_storage_footer),
            ) {
                OAuthCredentialRows(
                    instance = instance,
                    storedKey = providerRepository.loadApiKey(instanceId) ?: "",
                    providerRepository = providerRepository,
                )
            }
            // A provider type with no credential manager cannot store a token: no rows that would do nothing.
            if (OAuthManager.hasCredentialManager(instance.providerType)) {
                SettingsGroup(
                    header = stringResource(R.string.provider_detail_manual_bearer_token),
                    footer = stringResource(R.string.provider_detail_use_a_static_bearer_token_instead_of_the) + " " +
                        stringResource(R.string.provider_detail_bearer_proxy_hint),
                ) {
                    ManualBearerTokenRows(instance = instance, context = context)
                }
            }
        } else {
            SettingsGroup(header = stringResource(R.string.provider_list_api_key)) {
                ApiKeyRows(instanceId = instanceId, providerRepository = providerRepository)
            }
        }

        if (instance.providerType != ProviderType.openRouter) {
            EndpointGroup(instance, providerRepository)
        }

        // API format: OpenAI with an API key only.
        if (instance.providerType == ProviderType.openAI && !isOAuthProvider) {
            ApiFormatGroup(instance, providerRepository)
        }

        // [T-android-azure-openai] Orthogonal to the API format: Azure changes
        // only the auth header (api-key:) and the URL style (the full Azure
        // endpoint, incl. ?api-version, goes into the custom API base).
        if (instance.supportsAzureMode) {
            SettingsGroup(
                header = stringResource(R.string.provider_detail_azure_openai),
                footer = stringResource(R.string.provider_detail_azure_openai_footer),
            ) {
                SwitchRow(
                    title = stringResource(R.string.provider_detail_azure_openai),
                    checked = instance.azureMode,
                    onCheckedChange = { on ->
                        providerRepository.commitDetail(instance.id, ProviderDetailSetting.Azure(on))
                        AppLogger.info(TAG, "Set Azure mode=$on for ${instance.id}")
                    },
                )
            }
        }

        // [T-android-image-endpoint-mode] How senko-model-use routes
        // image-output models on OpenAI-compatible providers.
        if (instance.supportsImageEndpointSetting) {
            ImageEndpointGroup(instance, providerRepository)
        }

        StatusGroup(instance, providerRepository)

        // [T-android-provider-voice] The only way back to "Show in Voice
        // Services" once the shadow Voice Service row is hidden.
        if (providerRepository.hasVoiceModels(instance.id)) {
            SettingsGroup {
                NavigationRow(
                    title = stringResource(R.string.voice_services_section),
                    icon = Icons.Outlined.GraphicEq,
                    value = if (providerRepository.isVoiceShadowDisabled(instance.id)) {
                        stringResource(R.string.voice_service_hidden_badge)
                    } else {
                        null
                    },
                    onClick = { onVoiceServiceClick(instance.id) },
                )
            }
        }

        // [T-android-thinking-rules-phase2 §3]
        ThinkingRulesSection(instance = instance, providerRepository = providerRepository)

        ModelsGroup(
            instance = instance,
            providerRepository = providerRepository,
            onModelEntryClick = onModelEntryClick,
            onAddCustomModel = onAddCustomModel,
            onDeleteEntry = { entryToDelete = it },
        )

        SettingsGroup {
            DestructiveRow(
                title = stringResource(R.string.provider_detail_delete_provider),
                icon = Icons.Outlined.Delete,
                onClick = { showDeleteDialog = true },
            )
        }
    }

    if (showDeleteDialog) {
        SenkoDialog(
            title = stringResource(R.string.provider_detail_delete_provider),
            text = stringResource(R.string.provider_detail_delete_provider_confirm, instance.label),
            actions = listOf(
                SenkoDialogAction(stringResource(R.string.common_cancel), Icons.Outlined.Close, onClick = { showDeleteDialog = false }),
                SenkoDialogAction(stringResource(R.string.common_delete), Icons.Outlined.Check, SenkoActionKind.Destructive, onClick = {
                    deleted = true
                    providerRepository.removeInstance(instance.id)
                    AppLogger.info(TAG, "Deleted provider ${instance.id}")
                    showDeleteDialog = false
                    onBack()
                }),
            ),
            onDismiss = { showDeleteDialog = false },
        )
    }

    // T143: removeEntry also strips the entry from every model group, so the
    // StateFlow update removes the row everywhere.
    entryToDelete?.let { e ->
        SenkoDialog(
            title = stringResource(R.string.provider_detail_delete_model),
            text = stringResource(R.string.provider_detail_delete_model_confirm, e.model.displayName),
            actions = listOf(
                SenkoDialogAction(stringResource(R.string.common_cancel), Icons.Outlined.Close, onClick = { entryToDelete = null }),
                SenkoDialogAction(stringResource(R.string.common_delete), Icons.Outlined.Check, SenkoActionKind.Destructive, onClick = {
                    providerRepository.removeEntry(e.id)
                    AppLogger.info(TAG, "Deleted model ${e.id} from ${instance.id}")
                    entryToDelete = null
                }),
            ),
            onDismiss = { entryToDelete = null },
        )
    }
}

// ─── Label, endpoint, format, status ───────────────────────────────────────────
@Composable
private fun LabelGroup(instance: ProviderInstance, providerRepository: ProviderRepository) {
    var label by remember { mutableStateOf(instance.label) }
    val labelChanged = label != instance.label
    SettingsGroup {
        TextFieldRow(
            value = label,
            onValueChange = { label = it },
            label = stringResource(R.string.provider_detail_label),
            modifier = Modifier.bringIntoViewOnFocus(),
        )
        if (labelChanged) {
            ActionButtons {
                SenkoActionButton(stringResource(R.string.common_save), Icons.Outlined.Check, onClick = {
                        providerRepository.commitDetail(instance.id, ProviderDetailSetting.Label(label))
                        AppLogger.info(TAG, "Updated label for ${instance.id}: '$label'")
                    })
            }
        }
    }
}

/** Custom API base, auto-append /v1 and (OpenAI/Anthropic protocols) a custom User-Agent, saved together. */
@Composable
private fun EndpointGroup(instance: ProviderInstance, providerRepository: ProviderRepository) {
    val notes = LocalSettingsNotes.current
    var customBaseURL by remember { mutableStateOf(instance.customBaseURL ?: "") }
    var appendV1Suffix by remember { mutableStateOf(instance.appendV1Suffix) }
    // [T-provider-custom-user-agent] Some gateways only accept official
    // clients' User-Agents. Blank means Senko's default.
    var customUserAgent by remember { mutableStateOf(instance.customUserAgent ?: "") }
    val showUserAgentField = instance.providerType == ProviderType.openAI ||
        instance.providerType == ProviderType.anthropic
    // Shown after a Save that the address refused, until the address changes.
    var urlProblem by remember { mutableStateOf<Int?>(null) }
    val context = LocalContext.current

    SettingsGroup {
        TextFieldRow(
            value = customBaseURL,
            onValueChange = { customBaseURL = it; urlProblem = null },
            label = stringResource(R.string.provider_detail_custom_api_base),
            placeholder = stringResource(R.string.provider_detail_https_api_example_placeholder),
            supportingText = urlProblem?.let { stringResource(it) },
            isError = urlProblem != null,
            keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Uri),
            modifier = Modifier.bringIntoViewOnFocus(),
        )
        SwitchRow(
            title = stringResource(R.string.provider_detail_auto_append_v1),
            checked = appendV1Suffix,
            onCheckedChange = { appendV1Suffix = it },
        )
        if (showUserAgentField) {
            TextFieldRow(
                value = customUserAgent,
                onValueChange = { customUserAgent = it },
                label = stringResource(R.string.provider_detail_custom_user_agent),
                placeholder = stringResource(R.string.provider_detail_custom_user_agent_placeholder),
                modifier = Modifier.bringIntoViewOnFocus(),
            )
        }
        SettingsItem(
            title = stringResource(R.string.provider_detail_save_url_settings),
            icon = Icons.Outlined.Save,
            titleColor = MaterialTheme.colorScheme.primary,
            onClick = {
                urlProblem = endpointUrlProblem(customBaseURL)
                if (urlProblem != null) return@SettingsItem
                val written = providerRepository.commitDetail(
                    instance.id,
                    ProviderDetailSetting.Endpoint(customBaseURL, appendV1Suffix, customUserAgent),
                )
                // Only a save that changed something is logged.
                if (written) {
                    // Addresses stay out of the log: a URL can carry a key, and a User-Agent can be a shared secret.
                    val agent = if (customUserAgent.isBlank()) "default" else "custom"
                    AppLogger.info(
                        TAG,
                        "Saved URL settings for ${instance.id}: base=${loggableBaseUrl(customBaseURL)} appendV1=$appendV1Suffix userAgent=$agent",
                    )
                }
                // The fields show what is stored now, without the white space at the ends.
                customBaseURL = customBaseURL.trim()
                customUserAgent = customUserAgent.trim()
                notes.show(context.getString(R.string.provider_detail_url_settings_saved), Icons.Outlined.Check)
            },
        )
    }
}

@Composable
private fun ApiFormatGroup(instance: ProviderInstance, providerRepository: ProviderRepository) {
    SettingsGroup(
        modifier = Modifier.selectableGroup(),
        header = stringResource(R.string.provider_detail_api_format),
        footer = stringResource(
            if (instance.useResponsesAPI) {
                R.string.provider_detail_api_format_footer_responses
            } else {
                R.string.provider_detail_api_format_footer_chat
            },
        ),
    ) {
        listOf(
            false to R.string.provider_detail_chat_completions,
            true to R.string.provider_detail_responses_api,
        ).forEach { (responses, labelRes) ->
            ChoiceRow(
                title = stringResource(labelRes),
                selected = instance.useResponsesAPI == responses,
                onSelect = {
                    if (instance.useResponsesAPI != responses) {
                        providerRepository.commitDetail(instance.id, ProviderDetailSetting.Responses(responses))
                    }
                },
            )
        }
    }
}

@Composable
private fun ImageEndpointGroup(instance: ProviderInstance, providerRepository: ProviderRepository) {
    val mode = instance.imageEndpointMode
    val footer = when (mode) {
        ImageEndpointMode.auto -> instance.imageEndpointResolved?.let { resolved ->
            val path = if (resolved == ImageEndpointMode.imagesGenerations) {
                "/v1/images/generations"
            } else {
                "/v1/chat/completions"
            }
            stringResource(R.string.provider_detail_image_auto_resolved, path)
        } ?: stringResource(R.string.provider_detail_image_auto)
        ImageEndpointMode.imagesGenerations -> stringResource(R.string.provider_detail_image_images_only)
        ImageEndpointMode.chatCompletions -> stringResource(R.string.provider_detail_image_chat_only)
    }
    SettingsGroup(
        modifier = Modifier.selectableGroup(),
        header = stringResource(R.string.provider_detail_image_generation),
        footer = footer,
    ) {
        listOf(
            ImageEndpointMode.auto to R.string.provider_detail_image_mode_auto,
            ImageEndpointMode.imagesGenerations to R.string.provider_detail_image_mode_images,
            ImageEndpointMode.chatCompletions to R.string.provider_detail_image_mode_chat,
        ).forEach { (option, labelRes) ->
            ChoiceRow(
                title = stringResource(labelRes),
                selected = mode == option,
                onSelect = {
                    if (mode != option) {
                        providerRepository.commitDetail(instance.id, ProviderDetailSetting.ImageEndpoint(option))
                    }
                },
            )
        }
    }
}

@Composable
private fun StatusGroup(instance: ProviderInstance, providerRepository: ProviderRepository) {
    SettingsGroup(header = stringResource(R.string.provider_detail_status)) {
        SwitchRow(
            title = stringResource(R.string.provider_detail_enabled),
            checked = instance.isEnabled,
            onCheckedChange = {
                providerRepository.commitDetail(instance.id, ProviderDetailSetting.Enabled(it))
                AppLogger.info(TAG, "Set enabled=$it for ${instance.id}")
            },
        )
    }
}

// ─── Models ────────────────────────────────────────────────────────────────────

@Composable
private fun ModelsGroup(
    instance: ProviderInstance,
    providerRepository: ProviderRepository,
    onModelEntryClick: (String) -> Unit,
    onAddCustomModel: () -> Unit,
    onDeleteEntry: (ModelEntry) -> Unit,
) {
    val scope = rememberCoroutineScope()
    val entries = providerRepository.entriesFor(instance.id)
    var isRefreshing by remember { mutableStateOf(false) }
    // [T-android-model-row-hide-action] Keyed by id, not the entry, so the menu
    // re-reads the current entry after a hide toggle.
    var menuEntryId by remember { mutableStateOf<String?>(null) }

    SettingsGroup(header = stringResource(R.string.provider_detail_models_count_header, entries.size)) {
        SettingsItem(
            title = stringResource(
                if (isRefreshing) R.string.provider_detail_refreshing else R.string.provider_detail_refresh_model_list,
            ),
            icon = Icons.Outlined.Refresh,
            onClickLabel = stringResource(R.string.provider_detail_refresh_models),
            // No click action while a refresh runs, so a second tap starts nothing.
            onClick = if (isRefreshing) {
                null
            } else {
                {
                    isRefreshing = true
                    scope.launch {
                        try {
                            providerRepository.refreshModels(instance)
                            AppLogger.info(TAG, "Refreshed models for ${instance.id}")
                        } finally {
                            isRefreshing = false
                        }
                    }
                }
            },
            trailing = if (isRefreshing) {
                { SenkoSpinner() }
            } else {
                null
            },
        )

        entries.forEach { entry ->
            ModelEntryRow(
                entry = entry,
                enabled = !isRefreshing,
                menuOpen = menuEntryId == entry.id,
                onClick = { onModelEntryClick(entry.id) },
                onOpenMenu = { menuEntryId = entry.id },
                onDismissMenu = { menuEntryId = null },
                onToggleHidden = {
                    menuEntryId = null
                    // Written straight through, as iOS's eye button does.
                    providerRepository.config.value.modelEntries.firstOrNull { it.id == entry.id }?.let { current ->
                        providerRepository.updateEntry(current.copy(isHidden = !current.isHidden))
                    }
                },
                onDelete = {
                    menuEntryId = null
                    onDeleteEntry(entry)
                },
            )
        }

        SettingsItem(
            title = stringResource(R.string.provider_detail_add_custom_model),
            icon = Icons.Outlined.Add,
            titleColor = MaterialTheme.colorScheme.primary,
            onClick = onAddCustomModel,
        )
    }
}

/**
 * One model: name, id (plus "Hidden"), capability badges and a chevron. Tap
 * opens it; long-press opens Hide/Show and, for custom entries, Delete.
 * Hidden entries are dimmed but stay tappable so they can be shown again.
 */
@OptIn(ExperimentalFoundationApi::class)
@Composable
private fun ModelEntryRow(
    entry: ModelEntry,
    enabled: Boolean,
    menuOpen: Boolean,
    onClick: () -> Unit,
    onOpenMenu: () -> Unit,
    onDismissMenu: () -> Unit,
    onToggleHidden: () -> Unit,
    onDelete: () -> Unit,
) {
    val hiddenLabel = stringResource(R.string.model_entry_hidden)
    val inputModalities = entry.model.inputModalities.orEmpty()
    val outputModalities = entry.model.outputModalities.orEmpty()
    SettingsItem(
        userContent = true,
        title = entry.model.displayName,
        subtitle = buildString {
            append(entry.model.id)
            if (entry.isHidden) append(" • ").append(hiddenLabel)
        },
        enabled = enabled,
        modifier = Modifier
            .combinedClickable(enabled = enabled, onClick = onClick, onLongClick = onOpenMenu)
            .then(if (entry.isHidden) Modifier.alpha(0.45f) else Modifier),
        showChevron = true,
        trailing = {
            // Fixed width so the chevron lines up whatever the badge count.
            Box(Modifier.width(72.dp), contentAlignment = Alignment.CenterEnd) {
                ModalityIconsRow(inputModalities, outputModalities)
                SenkoMenu(expanded = menuOpen, onDismissRequest = onDismissMenu, alignEnd = true) {
                    SenkoMenuItem(
                        stringResource(if (entry.isHidden) R.string.provider_detail_show_model else R.string.provider_detail_hide_model),
                        onClick = onToggleHidden,
                        icon = if (entry.isHidden) Icons.Outlined.Visibility else Icons.Outlined.VisibilityOff,
                    )
                    // Built-in entries come back on the next refresh, so only
                    // custom ones can be deleted.
                    if (entry.isCustom) {
                        SenkoMenuItem(
                            stringResource(R.string.common_delete),
                            onClick = onDelete,
                            icon = Icons.Outlined.Delete,
                            tone = SenkoMenuTone.Destructive,
                        )
                    }
                }
            }
        },
    )
}

/** Input modalities that get a muted capability badge. */
private val modalityIconKeys = setOf("image", "pdf", "audio", "video")

/** Output modalities that get an ember "generates" badge. */
private val modalityOutputIconKeys = setOf("image", "audio", "video")

/**
 * [T-android-model-capability-output-tags] Capability badges: inputs muted,
 * outputs in ember with "generate" glyphs, so a generator reads differently
 * from a model that only accepts that modality.
 */
@Composable
private fun ModalityIconsRow(inputModalities: List<String>, outputModalities: List<String>) {
    if (inputModalities.none { it in modalityIconKeys } && outputModalities.none { it in modalityOutputIconKeys }) return
    val inputTint = MaterialTheme.colorScheme.onSurfaceVariant
    val outputTint = MaterialTheme.colorScheme.primary
    val size = Modifier.size(14.dp)
    Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(4.dp)) {
        if ("image" in inputModalities) Icon(Icons.Outlined.Image, stringResource(R.string.modeldetail_image_input), size, inputTint)
        if ("pdf" in inputModalities) Icon(Icons.AutoMirrored.Outlined.InsertDriveFile, stringResource(R.string.modeldetail_pdf_input), size, inputTint)
        if ("audio" in inputModalities) Icon(Icons.Outlined.Mic, stringResource(R.string.modeldetail_audio_input), size, inputTint)
        if ("video" in inputModalities) Icon(Icons.Outlined.Videocam, stringResource(R.string.modeldetail_video_input), size, inputTint)
        if ("image" in outputModalities) Icon(Icons.Outlined.AddPhotoAlternate, stringResource(R.string.modeldetail_image_output), size, outputTint)
        if ("audio" in outputModalities) Icon(Icons.AutoMirrored.Outlined.VolumeUp, stringResource(R.string.modeldetail_audio_output), size, outputTint)
        if ("video" in outputModalities) Icon(Icons.Outlined.MovieCreation, stringResource(R.string.modeldetail_video_output), size, outputTint)
    }
}

// ─── Credentials ───────────────────────────────────────────────────────────────

/** API key: masked (or revealed) with Edit, or a password field with Cancel / Save key. */
@Composable
private fun ApiKeyRows(instanceId: String, providerRepository: ProviderRepository) {
    // [T-android-provider-apikey-save-stale] The stored key lives in Compose
    // state, updated synchronously on Save: saveApiKey() writes with apply(),
    // so re-reading prefs on the next recomposition could show the old key.
    var storedKey by remember(instanceId) { mutableStateOf(providerRepository.loadApiKey(instanceId) ?: "") }
    var isEditing by remember { mutableStateOf(false) }
    var editValue by remember { mutableStateOf("") }
    var keyVisible by remember { mutableStateOf(false) }
    val visibilityToggle: @Composable () -> Unit = {
        SenkoIconButton(if (keyVisible) Icons.Outlined.VisibilityOff else Icons.Outlined.Visibility, stringResource(if (keyVisible) R.string.hide else R.string.show), onClick = { keyVisible = !keyVisible }, selected = null, tone = SenkoIconTone.Muted)
    }
    fun closeEditor() {
        isEditing = false
        editValue = ""
        keyVisible = false
    }

    if (isEditing) {
        TextFieldRow(
            value = editValue,
            onValueChange = { editValue = it },
            label = stringResource(R.string.provider_list_api_key),
            monospace = true,
            keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Password),
            visualTransformation = if (keyVisible) VisualTransformation.None else PasswordVisualTransformation(),
            trailingIcon = visibilityToggle,
            modifier = Modifier.bringIntoViewOnFocus(),
        )
        ActionButtons {
            SenkoActionButton(stringResource(R.string.common_cancel), Icons.Outlined.Close, onClick = ::closeEditor, kind = SenkoActionKind.Secondary)
            SenkoActionButton(stringResource(R.string.provider_detail_save_key), Icons.Outlined.Check, onClick = {
                    providerRepository.saveApiKey(instanceId, editValue)
                    storedKey = editValue
                    AppLogger.info(TAG, "Saved API key for $instanceId")
                    closeEditor()
                }, enabled = editValue.isNotBlank())
        }
    } else {
        SettingsItem(
            userContent = true,
            title = if (keyVisible) storedKey else maskedKey(storedKey),
            icon = Icons.Outlined.Key,
            trailing = {
                Row(verticalAlignment = Alignment.CenterVertically) {
                    visibilityToggle()
                    SenkoActionButton(stringResource(R.string.common_edit), Icons.Outlined.Edit, onClick = {
                            isEditing = true
                            editValue = storedKey
                        }, kind = SenkoActionKind.Secondary, size = SenkoActionSize.Compact)
                }
            },
        )
    }
}

/** OAuth status (masked token or "Not connected") and Sign in / Sign out. */
@Composable
private fun OAuthCredentialRows(
    instance: ProviderInstance,
    storedKey: String,
    providerRepository: ProviderRepository,
) {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    val owner = remember(instance.id) {
        ProviderCredentialSession(scope, storedKey, login = { showDeviceCode ->
            val token = when (instance.providerType) {
                ProviderType.anthropic -> ClaudeOAuthManager.login(context, instance.id, providerRepository)
                ProviderType.openAI -> OpenAIOAuthManager.login(context, instance.id, providerRepository)
                ProviderType.openRouter -> OpenRouterOAuthManager.login(context, instance.id, providerRepository)
                ProviderType.xAI -> XAIOAuthManager.login(context, instance.id, providerRepository)
                ProviderType.kimiCode -> KimiOAuthManager.login(context, instance.id, providerRepository,
                    onDeviceCode = { showDeviceCode(it.userCode, it.openUrl) })
                else -> null
            }
            token?.let { providerRepository.loadApiKey(instance.id) ?: it }
        }, logout = {
            OAuthManager.forInstance(context, instance)?.logout()
            providerRepository.deleteApiKey(instance.id)
        })
    }
    val credential by owner.state.collectAsState()
    androidx.compose.runtime.DisposableEffect(owner) { onDispose { owner.cancel() } }
    credential.deviceCode?.let { code ->
        KimiDeviceLogin(code.code, code.url, onCancel = owner::cancel)
    }

    SettingsItem(
        userContent = true,
        title = "OAuth",
        subtitle = credential.token.takeIf { it.isNotEmpty() }?.let(::maskedKey),
        icon = Icons.Outlined.Key,
        trailing = {
            if (credential.token.isNotEmpty()) StatusDot()
            else Text(stringResource(R.string.provider_detail_not_connected),
                style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.error)
        },
    )
    if (credential.token.isNotEmpty()) {
        DestructiveRow(
            title = stringResource(R.string.provider_detail_sign_out),
            icon = Icons.AutoMirrored.Outlined.Logout,
            onClick = owner::signOut,
        )
    } else {
        SettingsItem(
            title = stringResource(R.string.provider_detail_sign_in),
            icon = Icons.AutoMirrored.Outlined.Login,
            titleColor = MaterialTheme.colorScheme.primary,
            onClick = if (credential.busy) null else owner::signIn,
            trailing = if (credential.busy) {
                { SenkoSpinner() }
            } else null,
        )
    }
}

/**
 * Manual bearer token for OAuth providers (iOS `manualOAuthTokenSection`):
 * when set, it bypasses the OAuth refresh flow and is sent verbatim as
 * `Authorization: Bearer …`.
 */
@Composable
private fun ManualBearerTokenRows(instance: ProviderInstance, context: Context) {
    val manager = remember(instance.id) { OAuthManager.forInstance(context, instance) }
    // Bumped after a save or a removal, so the stored token is read again.
    var reloads by remember(instance.id) { mutableIntStateOf(0) }
    val stored = remember(instance.id, reloads) { manager?.loadManualBearerToken() }
    // Held by a view model, so a rotation keeps an open editor and its draft; never saved state, the draft is a token.
    val editor = viewModel<ManualTokenEditors>().of(instance.id)
    var draft by editor::draft
    var confirmingRemoval by rememberSaveable(instance.id) { mutableStateOf(false) }
    val beginEditing = { editor.begin() }

    when {
        editor.editing -> {
            // Masked while typed or pasted, like the key on the setup form; the eye shows it.
            SecretFieldRow(
                value = draft,
                onValueChange = { draft = it },
                label = stringResource(R.string.provider_detail_paste_bearer_token),
                singleLine = false,
                maxLines = 6,
                identity = instance.id,
                modifier = Modifier.bringIntoViewOnFocus(),
            )
            ActionButtons {
                SenkoActionButton(stringResource(R.string.common_cancel), Icons.Outlined.Close, onClick = { editor.close() }, kind = SenkoActionKind.Secondary)
                SenkoActionButton(stringResource(R.string.provider_detail_save_token), Icons.Outlined.Check, onClick = {
                        val cleaned = ProviderDetailSetting.manualToken(draft)
                        if (cleaned.isNotEmpty() && manager != null) {
                            manager.saveManualBearerToken(cleaned)
                            AppLogger.info(TAG, "Saved manual bearer token for ${instance.id}")
                            editor.close()
                            reloads++
                        }
                    }, enabled = draft.isNotBlank())
            }
        }
        !stored.isNullOrEmpty() -> {
            SettingsItem(
                title = stringResource(R.string.provider_detail_token_configured),
                icon = Icons.Outlined.Token,
                trailing = { StatusDot() },
            )
            SettingsItem(
                title = stringResource(R.string.common_change),
                icon = Icons.Outlined.Edit,
                onClick = beginEditing,
            )
            DestructiveRow(
                title = stringResource(R.string.common_remove),
                icon = Icons.Outlined.Delete,
                onClick = { confirmingRemoval = true },
            )
            // Remove asks first; Cancel, a tap outside and Back leave the token where it is.
            if (confirmingRemoval) {
                SenkoDialog(
                    title = stringResource(R.string.provider_detail_remove_bearer_token_title),
                    text = stringResource(R.string.provider_detail_remove_bearer_token_message),
                    actions = listOf(
                        SenkoDialogAction(stringResource(android.R.string.cancel), Icons.Outlined.Close, onClick = { confirmingRemoval = false }),
                        SenkoDialogAction(stringResource(R.string.common_remove), Icons.Outlined.Check, SenkoActionKind.Destructive, onClick = {
                            confirmingRemoval = false
                            manager?.deleteManualBearerToken()
                            AppLogger.info(TAG, "Removed manual bearer token for ${instance.id}")
                            reloads++
                        }),
                    ),
                    onDismiss = { confirmingRemoval = false },
                )
            }
        }
        else -> SettingsItem(
            title = stringResource(R.string.provider_detail_set_manual_bearer_token),
            icon = Icons.Outlined.Token,
            titleColor = MaterialTheme.colorScheme.primary,
            onClick = beginEditing,
        )
    }
}

/**
 * The manual bearer token editor of each provider page, held by a view model so that a rotation or a theme switch
 * keeps an open editor and its draft. Nothing of it goes into saved instance state: the draft is a token.
 */
internal class ManualTokenEditors : ViewModel() {
    private val editors = mutableMapOf<String, ManualTokenEditor>()

    fun of(instanceId: String): ManualTokenEditor = editors.getOrPut(instanceId) { ManualTokenEditor() }

    override fun onCleared() {
        editors.values.forEach(ManualTokenEditor::close)
        editors.clear()
    }
}

/** One provider's editor: open or not, and the token typed so far. */
internal class ManualTokenEditor {
    var editing by mutableStateOf(false)
        private set
    var draft by mutableStateOf("")

    /** Opens the editor empty (never with the stored token). */
    fun begin() {
        draft = ""
        editing = true
    }

    /** Closes the editor and drops what was typed. */
    fun close() {
        draft = ""
        editing = false
    }
}

// ─── Helpers ───────────────────────────────────────────────────────────────────

/** Ember "connected" dot. */
@Composable
private fun StatusDot() {
    Box(
        Modifier
            .padding(horizontal = 8.dp)
            .size(8.dp)
            .background(MaterialTheme.colorScheme.primary, CircleShape),
    )
}

/** The buttons under an editor, packed to the end of a card row. */
@Composable
private fun ActionButtons(content: @Composable () -> Unit) {
    SettingsBlock {
        Row(
            modifier = Modifier.fillMaxWidth(),
            horizontalArrangement = Arrangement.spacedBy(8.dp, Alignment.End),
            verticalAlignment = Alignment.CenterVertically,
        ) { content() }
    }
}

/** A stored key or token for display: both ends of a long one, a dot per character of a short one. */
private fun maskedKey(key: String): String =
    if (key.length <= 10) key.replace(anyKeyCharacter, "•") else key.take(6) + "..." + key.takeLast(4)

private val anyKeyCharacter = Regex(".")

/**
 * What the log may say about a base URL: its scheme and host, "default" for a
 * blank field, or "unparseable" when no host can be read from the text. The
 * path, query, user-info and port never appear.
 */
private fun loggableBaseUrl(text: String): String {
    if (text.isBlank()) return "default"
    val address = try {
        java.net.URI(text.trim())
    } catch (_: java.net.URISyntaxException) {
        return "unparseable"
    }
    val scheme = address.scheme
    val host = address.host
    return if (scheme.isNullOrEmpty() || host.isNullOrEmpty()) "unparseable" else "$scheme://$host"
}

/**
 * Puts [text] at [name] in [dir] by writing a temporary file beside it and
 * renaming that over the target, so whoever still reads an earlier export never
 * sees half a file. Returns the file, or null when it could not be written; no
 * temporary file is left behind either way.
 */
internal fun replaceFile(dir: File, name: String, text: String): File? {
    var temp: File? = null
    return try {
        dir.mkdirs()
        temp = File.createTempFile("export", ".tmp", dir)
        temp.writeText(text)
        val target = File(dir, name)
        if (temp.renameTo(target)) target else null.also { temp.delete() }
    } catch (_: java.io.IOException) {
        temp?.delete()
        null
    }
}

private fun ProviderRepository.commitDetail(id: String, setting: ProviderDetailSetting): Boolean =
    setting.commit(id, ::instance, ::updateInstance)

/**
 * Stages the instance as `<label>.json` through [SharedSecretFiles] and opens the
 * share sheet with a FileProvider URI (iOS `ProviderShareSheet`).
 */
private fun exportProviderInstance(
    context: Context,
    providerRepository: ProviderRepository,
    instance: ProviderInstance,
) {
    val json = providerRepository.exportInstanceJSON(instance.id) ?: run {
        AppLogger.warning(TAG, "Export found no data for ${instance.id}")
        return
    }
    // The export holds the key and the tokens: staged where the next share and the start of the app remove it again.
    val fileName = SharedSecretFiles.providerFileName(instance.label)
    val file = SharedSecretFiles.stage(context.cacheDir, SharedSecretFiles.Kind.Provider, fileName, json) ?: run {
        AppLogger.warning(TAG, "Export could not write a file for ${instance.id}")
        return
    }

    val uri = try {
        FileProvider.getUriForFile(context, "${context.packageName}.fileprovider", file)
    } catch (_: Throwable) {
        AppLogger.warning(TAG, "Export could not share the file for ${instance.id}")
        return
    }
    val sendIntent = Intent(Intent.ACTION_SEND).apply {
        type = "application/json"
        putExtra(Intent.EXTRA_STREAM, uri)
        putExtra(Intent.EXTRA_SUBJECT, fileName)
        addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
    }
    val chooser = Intent.createChooser(sendIntent, context.getString(R.string.provider_detail_export_chooser)).apply {
        addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
    }
    context.startActivity(chooser)
}
