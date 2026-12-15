package com.usesenko.app.ui.settings

import com.usesenko.app.ui.components.SenkoIconButton
import androidx.activity.compose.BackHandler
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.outlined.AltRoute
import androidx.compose.material.icons.automirrored.outlined.Login
import androidx.compose.material.icons.outlined.Check
import androidx.compose.material.icons.outlined.CheckCircle
import androidx.compose.material.icons.outlined.Cloud
import androidx.compose.material.icons.outlined.Diamond
import androidx.compose.material.icons.outlined.Done
import androidx.compose.material.icons.outlined.FlashOn
import androidx.compose.material.icons.outlined.GraphicEq
import androidx.compose.material.icons.outlined.Hub
import androidx.compose.material.icons.outlined.Key
import androidx.compose.material.icons.outlined.KeyboardArrowDown
import androidx.compose.material.icons.outlined.KeyboardArrowUp
import androidx.compose.material.icons.outlined.Person
import androidx.compose.material.icons.outlined.Psychology
import androidx.compose.material.icons.outlined.Refresh
import androidx.compose.material.icons.outlined.Terminal
import androidx.compose.material.icons.outlined.Tune
import androidx.compose.material.icons.outlined.Visibility
import androidx.compose.material.icons.outlined.VisibilityOff
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.saveable.listSaver
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.input.PasswordVisualTransformation
import androidx.compose.ui.text.input.VisualTransformation
import androidx.compose.ui.unit.dp
import com.usesenko.app.R
import com.usesenko.app.data.model.ProviderCredential
import com.usesenko.app.data.model.ProviderInstance
import com.usesenko.app.data.model.ProviderType
import com.usesenko.app.data.model.VoiceProviderTemplate
import com.usesenko.app.data.repository.ProviderRepository
import com.usesenko.app.ui.components.ModelChoiceRow
import com.usesenko.app.ui.components.modelCapabilitySummary
import com.usesenko.app.ui.settings.kit.NavigationRow
import com.usesenko.app.ui.settings.kit.SettingsBlock
import com.usesenko.app.ui.settings.kit.SettingsGroup
import com.usesenko.app.ui.settings.kit.SettingsItem
import com.usesenko.app.ui.settings.kit.SettingsPage
import com.usesenko.app.ui.settings.kit.SwitchRow
import com.usesenko.app.ui.settings.kit.TextFieldRow
import com.usesenko.app.ui.settings.kit.settingsGutter
import kotlinx.coroutines.launch
import com.usesenko.app.ui.components.SenkoSpinner
import com.usesenko.app.ui.components.SenkoActionButton
import com.usesenko.app.ui.components.SenkoSegmented
import com.usesenko.app.ui.theme.SenkoSpace
import com.usesenko.app.ui.theme.SenkoIconSize

/*
 * Add provider: a three-step flow (service → connection method → configure),
 * then a model choice for the new instance. A voice template skips the
 * connection-method step; a service with one method skips it too.
 */

/** Unsaved form values, kept across a theme, font or size change like a text field's own state. */
private val providerSetupDraftSaver = listSaver<ProviderSetupDraft, Any>(
    save = { listOf(it.type.name, it.credential.name, it.name, it.key, it.endpoint, it.appendVersion, it.responses, it.bearer) },
    restore = { values ->
        ProviderSetupDraft(ProviderType.valueOf(values[0] as String), ProviderCredential.valueOf(values[1] as String),
            values[2] as String, values[3] as String, values[4] as String, values[5] as Boolean, values[6] as Boolean,
            values[7] as String)
    },
)

private data class ProviderSetupRoute(
    val type: ProviderType? = null,
    val credential: ProviderCredential? = null,
    val voice: VoiceProviderTemplate? = null,
) {
    fun back(): ProviderSetupRoute = when {
        type == null || credential == null || voice != null -> ProviderSetupRoute()
        availableCredentials(type).size == 1 -> ProviderSetupRoute()
        else -> copy(credential = null)
    }

    companion object {
        /** Keeps the step across a theme, font or size change; a voice template is saved by id. */
        val saver = listSaver<ProviderSetupRoute, String?>(
            save = { listOf(it.type?.name, it.credential?.name, it.voice?.id) },
            restore = { (type, credential, voice) ->
                ProviderSetupRoute(type?.let(ProviderType::valueOf), credential?.let(ProviderCredential::valueOf),
                    voice?.let { id -> VoiceProviderTemplate.all.firstOrNull { it.id == id } })
            },
        )
    }
}

@Composable
fun AddProviderScreen(
    providerRepository: ProviderRepository,
    onBack: () -> Unit,
    onSaved: () -> Unit,
    connectOpenAI: Boolean = false,
) {
    var route by rememberSaveable(stateSaver = ProviderSetupRoute.saver) { mutableStateOf(if (connectOpenAI)
        ProviderSetupRoute(ProviderType.openAI, ProviderCredential.oauth) else ProviderSetupRoute()) }
    var addedID by rememberSaveable { mutableStateOf<String?>(null) }
    addedID?.let { ProviderAddedModelsScreen(providerRepository, it, onSaved); return }
    val back = { if (route.type == null) onBack() else route = route.back() }
    BackHandler(enabled = route.type != null, onBack = back)
    val type = route.type
    val method = route.credential
    when {
        type == null -> ChooseProviderScreen(onBack = back,
            onSelect = { selected ->
                val methods = availableCredentials(selected)
                route = ProviderSetupRoute(selected, methods.singleOrNull())
            },
            onSelectVoiceTemplate = { route = ProviderSetupRoute(it.providerType, ProviderCredential.apiKey, it) })
        method == null -> ChooseCredentialScreen(type, back) { route = route.copy(credential = it) }
        else -> ConfigureProviderScreen(type, method, providerRepository, route.voice, back) { addedID = it.id }
    }
}

// ─── Provider catalogue ────────────────────────────────────────────────────────

/** Step 1's services, in display order. */
private val providerDisplayOrder: List<ProviderType> = listOf(
    ProviderType.openAI,
    ProviderType.anthropic,
    ProviderType.gemini,
    ProviderType.xAI,
    ProviderType.kimiCode,
    ProviderType.openRouter,
)

/** Row icon per provider type, drawn in ember by the kit. */
private fun providerIcon(type: ProviderType): ImageVector = when (type) {
    ProviderType.openAI, ProviderType.openAIResponses -> Icons.Outlined.Hub
    ProviderType.anthropic -> Icons.Outlined.Psychology
    ProviderType.gemini -> Icons.Outlined.Diamond
    ProviderType.openRouter -> Icons.AutoMirrored.Outlined.AltRoute
    ProviderType.xAI -> Icons.Outlined.FlashOn
    ProviderType.kimiCode -> Icons.Outlined.Terminal
    // [T-android-provider-type-parity] Types that only arrive from an iOS
    // package or a newer build; never offered for creation.
    ProviderType.antigravity,
    ProviderType.unsupported,
    ProviderType.onDevice -> Icons.Outlined.Cloud
}

/** Row title per provider type. Brand names, so they are not translated. */
@Composable
private fun providerTitle(type: ProviderType): String = when (type) {
    ProviderType.openAI -> "OpenAI"
    ProviderType.anthropic -> "Anthropic"
    ProviderType.gemini -> "Google Gemini"
    ProviderType.openRouter -> "OpenRouter"
    ProviderType.xAI -> "xAI (Grok)"
    ProviderType.kimiCode -> "Kimi Code"
    ProviderType.openAIResponses,
    ProviderType.antigravity,
    ProviderType.unsupported,
    ProviderType.onDevice -> type.displayName
}

@Composable
private fun providerSubtitle(type: ProviderType): String = when (type) {
    ProviderType.openAI -> stringResource(R.string.add_provider_row_subtitle_openai)
    ProviderType.anthropic -> stringResource(R.string.add_provider_row_subtitle_anthropic)
    ProviderType.gemini -> "Google Gemini"
    ProviderType.openRouter -> stringResource(R.string.add_provider_row_subtitle_openrouter)
    ProviderType.xAI -> "Grok"
    else -> "Kimi Coding Plan"
}

/** Credential types each provider offers, in display order. */
private fun availableCredentials(type: ProviderType): List<ProviderCredential> = when (type) {
    ProviderType.openRouter,
    ProviderType.anthropic,
    ProviderType.openAI -> listOf(ProviderCredential.apiKey, ProviderCredential.oauth)
    ProviderType.gemini -> listOf(ProviderCredential.apiKey)
    // xAI targets SuperGrok / X Premium+ OAuth first, with a plain api.x.ai key
    // for tiers without OAuth API access.
    ProviderType.xAI -> listOf(ProviderCredential.oauth, ProviderCredential.apiKey)
    // [T-kimi-oauth] Coding Plan device-code sign-in first; a manual Moonshot
    // key remains available.
    ProviderType.kimiCode -> listOf(ProviderCredential.oauth, ProviderCredential.apiKey)
    // [T-android-provider-type-parity] Responses API instances authenticate
    // like OpenAI ones (API key, or a Codex OAuth login).
    ProviderType.openAIResponses -> listOf(ProviderCredential.apiKey, ProviderCredential.oauth)
    // Undrivable types are never offered; an API key is all worth showing.
    ProviderType.antigravity,
    ProviderType.unsupported,
    ProviderType.onDevice -> listOf(ProviderCredential.apiKey)
}

@Composable
private fun apiKeyDescription(type: ProviderType): String = when (type) {
    ProviderType.openAI -> stringResource(R.string.add_provider_api_key_desc_openai)
    ProviderType.anthropic -> stringResource(R.string.add_provider_api_key_desc_account, "Anthropic")
    ProviderType.gemini -> stringResource(R.string.add_provider_api_key_desc_account, "Google Gemini")
    ProviderType.openRouter -> stringResource(R.string.add_provider_api_key_desc_account, "OpenRouter")
    ProviderType.xAI -> stringResource(R.string.add_provider_api_key_desc_xai)
    ProviderType.kimiCode -> stringResource(R.string.add_provider_api_key_desc_account, "Moonshot")
    ProviderType.openAIResponses -> stringResource(R.string.add_provider_api_key_desc_openai_responses)
    ProviderType.antigravity,
    ProviderType.unsupported,
    ProviderType.onDevice -> stringResource(R.string.add_provider_type_unsupported)
}

@Composable
private fun oauthDescription(type: ProviderType): String = when (type) {
    ProviderType.anthropic -> stringResource(R.string.add_provider_oauth_desc_account, "Claude")
    ProviderType.gemini -> stringResource(R.string.add_provider_oauth_desc_gemini)
    ProviderType.openAI -> stringResource(R.string.add_provider_sign_in_with, "OpenAI Codex")
    ProviderType.xAI -> stringResource(R.string.add_provider_oauth_desc_xai)
    ProviderType.openRouter -> stringResource(R.string.add_provider_sign_in_with, "OpenRouter")
    ProviderType.kimiCode -> stringResource(R.string.add_provider_oauth_desc_kimi)
    ProviderType.openAIResponses -> stringResource(R.string.add_provider_sign_in_with, "OpenAI Codex")
    ProviderType.antigravity,
    ProviderType.unsupported,
    ProviderType.onDevice -> stringResource(R.string.add_provider_type_unsupported)
}

@Composable
private fun signInLabel(type: ProviderType): String = when (type) {
    ProviderType.anthropic -> stringResource(R.string.add_provider_sign_in_with, "Claude")
    ProviderType.gemini -> stringResource(R.string.add_provider_sign_in_with, "Google")
    ProviderType.openAI -> stringResource(R.string.add_provider_sign_in_with, "OpenAI")
    ProviderType.openRouter -> stringResource(R.string.add_provider_sign_in_with, "OpenRouter")
    ProviderType.xAI -> stringResource(R.string.add_provider_sign_in_with, "xAI")
    ProviderType.kimiCode -> stringResource(R.string.add_provider_sign_in_with, "Kimi Code")
    ProviderType.openAIResponses -> stringResource(R.string.add_provider_sign_in_with, "OpenAI")
    ProviderType.antigravity,
    ProviderType.unsupported,
    ProviderType.onDevice -> stringResource(R.string.add_provider_sign_in)
}

/** What an API key of this provider usually starts with, shown in the empty key field. */
@Composable
private fun keyPlaceholder(type: ProviderType): String = when (type) {
    ProviderType.anthropic -> "sk-ant-..."
    ProviderType.openAI -> "sk-..."
    ProviderType.openRouter -> "sk-or-..."
    ProviderType.xAI -> "xai-..."
    ProviderType.kimiCode -> "sk-..."
    ProviderType.openAIResponses -> "sk-..."
    ProviderType.gemini -> stringResource(R.string.add_provider_key_placeholder_gemini)
    ProviderType.antigravity,
    ProviderType.unsupported,
    ProviderType.onDevice -> stringResource(R.string.add_provider_key_placeholder_generic)
}

/** Placeholder base URL on the API-key path's Connection options. */
private fun apiKeyDefaultBaseUrl(type: ProviderType): String = when (type) {
    ProviderType.gemini -> "https://generativelanguage.googleapis.com/v1beta"
    ProviderType.anthropic -> "https://api.anthropic.com"
    ProviderType.openAI -> "https://api.openai.com"
    else -> "https://api.example.com"
}

/** Placeholder base URL on the OAuth path's manual-token fallback. */
private fun manualTokenDefaultBaseUrl(type: ProviderType): String = when (type) {
    ProviderType.gemini -> "https://generativelanguage.googleapis.com/v1beta"
    ProviderType.anthropic -> "https://api.anthropic.com"
    ProviderType.openAI,
    ProviderType.openAIResponses -> "https://api.openai.com"
    ProviderType.openRouter -> "https://openrouter.ai/api/v1"
    ProviderType.xAI -> "https://api.x.ai/v1"
    // The user would have to type the /v1 here, so the hint shows it.
    ProviderType.kimiCode -> "https://api.kimi.com/coding/v1"
    ProviderType.antigravity,
    ProviderType.unsupported,
    ProviderType.onDevice -> ""
}

// ─── Step 1: choose a service ──────────────────────────────────────────────────

@Composable
private fun ChooseProviderScreen(
    onBack: () -> Unit,
    onSelect: (ProviderType) -> Unit,
    onSelectVoiceTemplate: (VoiceProviderTemplate) -> Unit = {},
) {
    var showVoice by remember { mutableStateOf(false) }
    SettingsPage(title = stringResource(R.string.provider_list_add_provider), onBack = onBack) {
        SettingsGroup(
            header = stringResource(R.string.add_provider_choose_service),
            footer = stringResource(R.string.add_provider_choose_service_footer),
        ) {
            providerDisplayOrder.forEach { type ->
                NavigationRow(
                    title = providerTitle(type),
                    subtitle = providerSubtitle(type),
                    icon = providerIcon(type),
                    onClick = { onSelect(type) },
                )
            }
        }

        // [T-android-provider-voice] Voice chat providers: one row per voice
        // vendor template. Tapping prefills the protocol and base URL and jumps
        // to configure (mirrors iOS voiceProviderSection).
        SettingsGroup {
            DisclosureRow(
                title = stringResource(R.string.add_provider_voice_services),
                subtitle = stringResource(R.string.add_provider_voice_services_subtitle),
                icon = Icons.Outlined.GraphicEq,
                expanded = showVoice,
                onToggle = { showVoice = !showVoice },
            )
        }
        if (showVoice) {
            val templates = VoiceProviderTemplate.all
            SettingsGroup(
                header = stringResource(R.string.add_provider_voice_chat_providers),
                footer = (listOf(stringResource(R.string.add_provider_voice_templates_footer)) + templates.mapNotNull { it.note })
                    .joinToString("\n"),
            ) {
                templates.forEach { template ->
                    val capability = when (template.capability) {
                        VoiceProviderTemplate.Capability.TTS -> R.string.add_provider_voice_capability_tts
                        VoiceProviderTemplate.Capability.ASR -> R.string.add_provider_voice_capability_asr
                        VoiceProviderTemplate.Capability.BOTH -> R.string.add_provider_voice_capability_both
                    }
                    NavigationRow(
                        userContent = true,
                        title = template.name,
                        subtitle = stringResource(capability),
                        icon = Icons.Outlined.GraphicEq,
                        onClick = { onSelectVoiceTemplate(template) },
                    )
                }
            }
        }
    }
}

// ─── Step 2: choose a connection method ────────────────────────────────────────

@Composable
private fun ChooseCredentialScreen(providerType: ProviderType, onBack: () -> Unit, onSelect: (ProviderCredential) -> Unit) {
    SettingsPage(title = stringResource(R.string.add_provider_connection_method), onBack = onBack) {
        SettingsGroup(
            header = providerType.displayName,
            footer = stringResource(R.string.add_provider_pick_the_auth_method_that_matches_your_a),
        ) {
            availableCredentials(providerType).forEach { credential ->
                when (credential) {
                    ProviderCredential.apiKey -> NavigationRow(
                        title = stringResource(R.string.add_provider_use_api_key),
                        subtitle = apiKeyDescription(providerType),
                        icon = Icons.Outlined.Key,
                        onClick = { onSelect(credential) },
                    )
                    ProviderCredential.oauth -> NavigationRow(
                        title = stringResource(R.string.add_provider_sign_in),
                        subtitle = oauthDescription(providerType),
                        icon = Icons.Outlined.Person,
                        onClick = { onSelect(credential) },
                    )
                }
            }
        }
    }
}

// ─── Step 3: configure and save ────────────────────────────────────────────────

/** Binds the form to the live provider list and to the real sign-in and save effects. */
@Composable
private fun ConfigureProviderScreen(
    type: ProviderType,
    method: ProviderCredential,
    repository: ProviderRepository,
    voice: VoiceProviderTemplate?,
    onBack: () -> Unit,
    onSaved: (ProviderInstance) -> Unit,
) {
    val context = LocalContext.current
    val config by repository.config.collectAsState()
    val effects = remember(type, repository) { providerSetupEffects(context, type, repository) }
    ProviderSetupForm(
        type = type,
        method = method,
        existing = config.instances,
        effects = effects,
        voice = voice,
        onBack = onBack,
        onSaved = onSaved,
    )
}

/** The production native form; injected effects also permit credential-free UI checks. */
@Composable
internal fun ProviderSetupForm(
    type: ProviderType,
    method: ProviderCredential,
    existing: List<ProviderInstance>,
    effects: ProviderSetupSession.Effects,
    voice: VoiceProviderTemplate? = null,
    onBack: () -> Unit,
    onSaved: (ProviderInstance) -> Unit,
) {
    val scope = rememberCoroutineScope()
    val session = remember(type, method, voice?.id, effects) { ProviderSetupSession(scope, effects) }
    androidx.compose.runtime.DisposableEffect(session) { onDispose { session.dispose() } }
    val auth by session.credentials.state.collectAsState()
    val defaultName = ProviderSetupDraft.suggestedName(voice?.name ?: type.displayName, existing)
    // Saveable, so typed values outlive a theme, font or size change; keyed by the choice, not the session.
    var editedName by rememberSaveable(type, method, voice?.id) { mutableStateOf(false) }
    var draft by rememberSaveable(type, method, voice?.id, stateSaver = providerSetupDraftSaver) {
        mutableStateOf(ProviderSetupDraft(type, method, defaultName,
            endpoint = voice?.baseURL ?: "", appendVersion = voice?.appendV1 ?: (type != ProviderType.gemini)))
    }
    LaunchedEffect(defaultName, session) { if (!editedName) draft = draft.copy(name = defaultName) }
    var reveal by rememberSaveable(type, method, voice?.id) { mutableStateOf(false) }
    var expanded by rememberSaveable(type, method, voice?.id) { mutableStateOf(false) }
    val save = { session.save(draft)?.let(onSaved); Unit }
    auth.deviceCode?.let { KimiDeviceLogin(it.code, it.url, session::cancelSignIn) }

    SettingsPage(title = voice?.name ?: type.displayName, onBack = onBack) {
        SettingsGroup(footer = stringResource(R.string.add_provider_name_footer)) {
            TextFieldRow(value = draft.name, onValueChange = { editedName = true; draft = draft.copy(name = it) },
                label = stringResource(R.string.add_provider_name_header), placeholder = type.displayName)
        }
        if (method == ProviderCredential.apiKey) {
            SettingsGroup(footer = stringResource(R.string.add_provider_api_key_footer)) {
                TextFieldRow(value = draft.key, onValueChange = { draft = draft.copy(key = it) },
                    label = stringResource(R.string.add_provider_api_key_header), placeholder = keyPlaceholder(type), monospace = true,
                    visualTransformation = if (reveal) VisualTransformation.None else PasswordVisualTransformation(),
                    trailingIcon = {
                        SenkoIconButton(if (reveal) Icons.Outlined.VisibilityOff else Icons.Outlined.Visibility, stringResource(if (reveal) R.string.hide else R.string.show), onClick = { reveal = !reveal }, selected = null)
                    })
            }
            SettingsGroup {
                DisclosureRow(stringResource(R.string.add_provider_connection_options),
                    subtitle = stringResource(R.string.add_provider_connection_options_subtitle),
                    icon = Icons.Outlined.Tune, expanded = expanded, onToggle = { expanded = !expanded })
            }
            if (expanded) {
                if (type != ProviderType.openRouter) SetupEndpoint(draft, manual = false) { draft = it }
                if (type == ProviderType.openAI) {
                    SettingsGroup(header = stringResource(R.string.provider_detail_api_format),
                        footer = stringResource(if (draft.responses) R.string.provider_detail_api_format_footer_responses else R.string.provider_detail_api_format_footer_chat)) {
                        SettingsBlock {
                            SenkoSegmented(
                                options = listOf(
                                    false to stringResource(R.string.provider_detail_chat_completions),
                                    true to stringResource(R.string.provider_detail_responses_api),
                                ),
                                selection = draft.responses,
                                onSelect = { draft = draft.copy(responses = it) },
                            )
                        }
                    }
                }
            }
            PrimaryAction(stringResource(R.string.provider_list_add_provider), session.canSave(draft), save)
        } else if (auth.token.isNotEmpty()) {
            SettingsGroup(header = stringResource(R.string.add_provider_authentication),
                footer = stringResource(R.string.add_provider_sign_in_succeeded_the_token_is_stored_in)) {
                SettingsItem(stringResource(R.string.add_provider_authenticated), icon = Icons.Outlined.CheckCircle)
                SettingsBlock {
                    Text(stringResource(R.string.add_provider_token), style = MaterialTheme.typography.labelSmall)
                    Text(maskOAuthToken(auth.token), fontFamily = FontFamily.Monospace)
                }
            }
            PrimaryAction(stringResource(R.string.add_provider_save_provider), session.canSave(draft), save)
        } else {
            SettingsGroup(header = stringResource(R.string.provider_detail_sign_in),
                footer = stringResource(R.string.add_provider_opens_the_provider_s_web_sign_in_flow_af)) {
                SettingsBlock {
                    SenkoActionButton(
                        if (auth.busy) stringResource(R.string.add_provider_signing_in) else signInLabel(type),
                        Icons.AutoMirrored.Outlined.Login, session::signIn, loading = auth.busy, fillWidth = true, modifier = Modifier.fillMaxWidth(),
                    )
                    auth.error?.let { Text(it, color = MaterialTheme.colorScheme.error, style = MaterialTheme.typography.bodySmall) }
                }
            }
            SettingsGroup {
                DisclosureRow(stringResource(R.string.add_provider_use_token_instead), icon = Icons.Outlined.Key,
                    expanded = expanded, onToggle = { expanded = !expanded })
            }
            if (expanded) {
                SetupEndpoint(draft, manual = true) { draft = it }
                SettingsGroup(header = stringResource(R.string.add_provider_or_configure_manually),
                    footer = stringResource(R.string.add_provider_for_third_party_coding_plans_e_g_minimax)) {
                    TextFieldRow(value = draft.bearer, onValueChange = { draft = draft.copy(bearer = it) },
                        label = stringResource(R.string.add_provider_bearer_token), monospace = true,
                        visualTransformation = PasswordVisualTransformation())
                }
                PrimaryAction(stringResource(R.string.provider_list_add_provider), session.canSave(draft), save)
            }
        }
    }
}

@Composable
private fun SetupEndpoint(draft: ProviderSetupDraft, manual: Boolean, edit: (ProviderSetupDraft) -> Unit) {
    val hint = when {
        draft.type == ProviderType.gemini -> R.string.add_provider_endpoint_gemini_hint
        draft.type == ProviderType.anthropic -> R.string.add_provider_endpoint_anthropic_hint
        draft.appendVersion -> R.string.add_provider_endpoint_append_v1_hint
        else -> R.string.add_provider_endpoint_verbatim_hint
    }
    SettingsGroup(header = stringResource(R.string.add_provider_endpoint), footer = stringResource(hint)) {
        TextFieldRow(value = draft.endpoint, onValueChange = { edit(draft.copy(endpoint = it)) },
            label = stringResource(R.string.add_provider_custom_api_base_optional),
            placeholder = if (manual) manualTokenDefaultBaseUrl(draft.type) else apiKeyDefaultBaseUrl(draft.type), monospace = true)
        if (draft.type != ProviderType.gemini) {
            SwitchRow(stringResource(R.string.add_provider_auto_append_v1_quoted), checked = draft.appendVersion,
                onCheckedChange = { edit(draft.copy(appendVersion = it)) })
        }
    }
}

/** A token's ends around ten stars. Up to 4 characters show as stars only. */
internal fun maskOAuthToken(token: String): String {
    if (token.length <= 4) return "*".repeat(token.length)
    val shown = minOf(token.length / 3, 10)
    return token.take(shown) + "*".repeat(10) + token.takeLast(shown)
}

// ─── Model choice after adding ─────────────────────────────────────────────────

/**
 * Pick the model new chats use from [instanceId]'s chat models, refreshed on
 * entry. Back and Keep current model leave the default unchanged.
 */
@Composable
fun ProviderAddedModelsScreen(repository: ProviderRepository, instanceId: String, onDone: () -> Unit, justAdded: Boolean = true) {
    val config by repository.config.collectAsState()
    val instance = config.instances.firstOrNull { it.id == instanceId }
    var loading by remember { mutableStateOf(true) }
    val scope = rememberCoroutineScope()
    LaunchedEffect(instanceId) {
        try {
            if (instance != null) repository.refreshModels(instance)
        } finally {
            loading = false
        }
    }
    BackHandler { onDone() }

    val entries = config.modelEntries.filter {
        it.providerInstanceId == instanceId && !it.isHidden &&
            (it.model.outputModalities == null || "text" in it.model.outputModalities.orEmpty())
    }
    SettingsPage(title = stringResource(R.string.choose_model), onBack = onDone) {
        SettingsGroup(
            header = stringResource(if (justAdded) R.string.add_provider_provider_added else R.string.provider_use_in_new_chats),
            footer = stringResource(R.string.add_provider_choose_model_footer),
        ) {
            entries.forEach { entry ->
                ModelChoiceRow(
                    title = entry.model.displayName,
                    subtitle = modelCapabilitySummary(entry.model),
                    selected = false,
                    // A refresh can replace this list, so a row can't be chosen until it settles.
                    enabled = !loading,
                    onClick = {
                        repository.useAsDefault(entry)
                        onDone()
                    },
                )
            }
            if (loading) {
                Box(Modifier.fillMaxWidth().padding(vertical = 18.dp), contentAlignment = Alignment.Center) {
                    SenkoSpinner()
                }
            } else if (entries.isEmpty()) {
                SettingsBlock {
                    Text(
                        stringResource(R.string.add_provider_no_chat_models),
                        style = MaterialTheme.typography.bodyMedium,
                        color = MaterialTheme.colorScheme.onSurfaceVariant,
                    )
                }
            }
        }
        SettingsGroup {
            SettingsItem(
                title = stringResource(R.string.add_provider_refresh_models),
                icon = Icons.Outlined.Refresh,
                enabled = !loading,
                onClick = {
                    scope.launch {
                        loading = true
                        try {
                            if (instance != null) repository.refreshModels(instance)
                        } finally {
                            loading = false
                        }
                    }
                },
            )
            SettingsItem(
                title = stringResource(R.string.add_provider_keep_current_model),
                icon = Icons.Outlined.Done,
                onClick = onDone,
            )
        }
    }
}

// ─── Local pieces ──────────────────────────────────────────────────────────────

/** A row that shows or hides the groups below it. */
@Composable
private fun DisclosureRow(
    title: String,
    icon: ImageVector,
    expanded: Boolean,
    onToggle: () -> Unit,
    subtitle: String? = null,
) {
    SettingsItem(
        title = title,
        subtitle = subtitle,
        icon = icon,
        onClick = onToggle,
        trailing = {
            Icon(
                imageVector = if (expanded) Icons.Outlined.KeyboardArrowUp else Icons.Outlined.KeyboardArrowDown,
                contentDescription = null,
                tint = MaterialTheme.colorScheme.onSurfaceVariant,
                modifier = Modifier.size(SenkoIconSize.control),
            )
        },
    )
}

/** The page's terminal action: a full-width primary action under the groups. */
@Composable
private fun PrimaryAction(text: String, enabled: Boolean = true, onClick: () -> Unit) {
    Row(Modifier.settingsGutter().padding(top = SenkoSpace.s20)) {
        SenkoActionButton(text, Icons.Outlined.Check, onClick, enabled = enabled, fillWidth = true, modifier = Modifier.fillMaxWidth())
    }
}
