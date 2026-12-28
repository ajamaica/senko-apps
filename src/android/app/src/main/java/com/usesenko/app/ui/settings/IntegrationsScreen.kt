package com.usesenko.app.ui.settings

import com.usesenko.app.ui.components.senkoDisclosure
import com.usesenko.app.ui.components.SenkoReveal
import androidx.browser.customtabs.CustomTabsIntent
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.LifecycleEventObserver
import androidx.lifecycle.compose.LocalLifecycleOwner
import com.usesenko.app.managed.SenkoApiClient
import com.usesenko.app.managed.SenkoApiClient.ChatConnection
import com.usesenko.app.managed.SenkoApiClient.ChatDirectory
import com.usesenko.app.managed.SenkoSubscriptionSheet
import com.usesenko.app.ui.components.SenkoNavigationBar
import androidx.compose.material.icons.outlined.Close
import androidx.compose.material.icons.outlined.ExpandLess
import androidx.compose.material.icons.outlined.ExpandMore
import androidx.compose.material.icons.outlined.Link
import androidx.compose.material.icons.outlined.LinkOff
import androidx.compose.material.icons.outlined.Sync
import androidx.compose.material.icons.outlined.Terminal
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.stringResource
import com.usesenko.app.R
import androidx.activity.compose.BackHandler
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.shape.RoundedCornerShape
import com.usesenko.app.ui.components.SenkoChip
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.outlined.OpenInNew
import androidx.compose.material.icons.automirrored.filled.ArrowBack
import androidx.compose.material.icons.automirrored.filled.KeyboardArrowRight
import androidx.compose.material3.*
import com.usesenko.app.ui.components.SenkoCircleButton
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.input.PasswordVisualTransformation
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import com.usesenko.app.data.IntegrationConnectionClient
import com.usesenko.app.data.ServiceIntegration
import com.usesenko.app.data.repository.EnvVarRepository
import com.usesenko.app.data.repository.SkillRepository
import com.usesenko.app.ui.components.openExternalUrl
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.launch
import java.security.MessageDigest
import com.usesenko.app.ui.direction.leftToRight
import com.usesenko.app.ui.components.SenkoSearchField
import com.usesenko.app.ui.components.SenkoSpinner
import com.usesenko.app.ui.components.senkoCard
import com.usesenko.app.ui.components.SenkoDialog
import com.usesenko.app.ui.components.SenkoDialogAction
import com.usesenko.app.ui.components.SenkoActionKind
import com.usesenko.app.ui.components.SenkoActionButton
import com.usesenko.app.ui.components.SenkoField
import com.usesenko.app.ui.theme.SenkoIconSize
import com.usesenko.app.ui.theme.SenkoRadius
import com.usesenko.app.ui.theme.SenkoSpace
import com.usesenko.app.ui.theme.SenkoType

@Composable
private fun IntegrationIcon(id: String) {
    val size = Modifier.size(SenkoIconSize.large)
    val resource = integrationIconResource(id)
        ?: return Icon(Icons.Outlined.Link, contentDescription = null, modifier = size)
    val icon = painterResource(resource)
    if (id == "github") {
        Icon(icon, contentDescription = null, modifier = size, tint = MaterialTheme.colorScheme.onSurface)
    } else {
        Image(icon, contentDescription = null, modifier = size)
    }
}

/** The section's shape while the first list loads, so the rest of the screen does not jump when it arrives. */
@Composable
private fun LoadingConnections() {
    val fill = MaterialTheme.colorScheme.outlineVariant.copy(alpha = 0.6f)
    @Composable
    fun block(width: Dp, height: Dp, radius: Dp = SenkoRadius.xs) =
        Box(Modifier.size(width, height).background(fill, RoundedCornerShape(radius)))
    Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(SenkoSpace.s8)) {
        SenkoSpinner()
        Text(stringResource(R.string.filepreview_loading), style = MaterialTheme.typography.bodySmall)
    }
    repeat(4) {
        Column(Modifier.fillMaxWidth().senkoCard(large = true).padding(SenkoSpace.s16),
            verticalArrangement = Arrangement.spacedBy(SenkoSpace.s8)) {
            Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(SenkoSpace.s8)) {
                block(SenkoIconSize.large, SenkoIconSize.large, SenkoRadius.sm)
                block(112.dp, 16.dp)
            }
            block(240.dp, 12.dp)
            block(144.dp, 40.dp, 20.dp)
        }
    }
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun IntegrationsScreen(
    environment: EnvVarRepository,
    skills: SkillRepository,
    onBack: () -> Unit,
    onEnvironmentClick: () -> Unit,
) {
    val context = LocalContext.current
    val integrations = remember { runCatching { ServiceIntegration.catalog(context) }.getOrDefault(emptyList()) }
    val revision by environment.revision.collectAsState()
    var search by remember { mutableStateOf("") }
    var selected by remember { mutableStateOf<ServiceIntegration?>(null) }
    val api = remember(context) { SenkoApiClient.get(context) }
    val scope = rememberCoroutineScope()
    val state by api.chatDirectory.state.collectAsState()
    val directory = state.directory ?: ChatDirectory()
    // The first load, before there is anything to show. Later loads keep the list on screen.
    val loadingFirst = state.directory == null && !state.failed && api.signedIn
    val connections = directory.services
    var showPlans by remember { mutableStateOf(false) }
    var selectedFilter by remember { mutableStateOf("popular") }
    var displayLimit by remember(search, selectedFilter) { mutableIntStateOf(8) }
    var removal by remember { mutableStateOf<ChatConnection?>(null) }

    fun refresh() { if (api.signedIn) api.chatDirectory.refresh() }
    fun update(service: ChatConnection) {
        scope.launch {
            val page = api.chatDirectory.update(service) ?: return@launch
            runCatching { CustomTabsIntent.Builder().build().launchUrl(context, page) }
                .onFailure { api.chatDirectory.reportFailure() }
        }
    }

    val lifecycle = LocalLifecycleOwner.current.lifecycle
    DisposableEffect(lifecycle) {
        val observer = LifecycleEventObserver { _, event ->
            if (event == Lifecycle.Event.ON_RESUME) refresh()
        }
        lifecycle.addObserver(observer)
        onDispose { lifecycle.removeObserver(observer) }
    }
    if (showPlans) SenkoSubscriptionSheet(onDismiss = { showPlans = false; refresh() })
    removal?.let { service ->
        SenkoDialog(
            title = stringResource(R.string.integrations_disconnect_title, service.name),
            text = stringResource(R.string.integrations_chat_remove),
            actions = listOf(
                SenkoDialogAction(stringResource(R.string.common_cancel), Icons.Outlined.Close, onClick = { removal = null }),
                SenkoDialogAction(stringResource(R.string.integrations_disconnect_named, service.name), Icons.Outlined.LinkOff,
                    SenkoActionKind.Destructive, onClick = { removal = null; update(service) }),
            ),
            onDismiss = { removal = null },
        )
    }
    selected?.let { integration ->
        BackHandler { selected = null }
        IntegrationDetailScreen(integration, environment, skills, { selected = null }, onEnvironmentClick)
        return
    }
    Scaffold(topBar = {
        SenkoNavigationBar(title = { Text(stringResource(R.string.settings_integrations)) }, navigationIcon = {
            SenkoCircleButton(Icons.AutoMirrored.Filled.ArrowBack, stringResource(R.string.common_back), onBack)
        })
    }) { padding ->
        Column(Modifier.fillMaxSize().padding(padding).verticalScroll(rememberScrollState()), horizontalAlignment = Alignment.CenterHorizontally) {
            Column(Modifier.widthIn(max = 600.dp).fillMaxWidth().padding(20.dp), verticalArrangement = Arrangement.spacedBy(16.dp)) {
                SenkoSearchField(text = search, onChange = { search = it }, placeholder = stringResource(R.string.integrations_search_placeholder))
                val visible = integrations.filter { search.isBlank() || it.name.contains(search.trim(), true) || it.summary.contains(search.trim(), true) }
                val matches = remember(connections, search, selectedFilter) {
                    ChatConnection.matching(connections, search, selectedFilter)
                }
                val displayed = matches.take(displayLimit)
                val showConnections = loadingFirst || connections.isNotEmpty() || (api.signedIn && state.failed)
                if (showConnections) {
                    Text(stringResource(R.string.integrations_chat_title), style = MaterialTheme.typography.titleMedium)
                    if (loadingFirst) LoadingConnections()
                    directory.used?.let { used ->
                        val limit = directory.limit
                        Text(if (limit == null) stringResource(R.string.integrations_unlimited)
                            else stringResource(R.string.integrations_used, used, limit),
                            style = MaterialTheme.typography.titleMedium)
                        if (directory.atLimit) {
                            Text(stringResource(R.string.integrations_full), style = MaterialTheme.typography.bodySmall)
                            SenkoActionButton(stringResource(R.string.view_plans), Icons.Outlined.ExpandMore,
                                { showPlans = true }, kind = SenkoActionKind.Secondary)
                        }
                    }
                    if (connections.isNotEmpty() && search.isBlank()) {
                        val filters = listOf(
                            "popular" to stringResource(R.string.integrations_popular),
                            "all" to stringResource(R.string.integrations_chat_all, connections.size),
                            "linked" to stringResource(R.string.integrations_my_apps),
                        ) + connections.mapNotNull { it.category }.distinct().sorted().map { it to it }
                        Row(Modifier.horizontalScroll(rememberScrollState()),
                            horizontalArrangement = Arrangement.spacedBy(SenkoSpace.s8)) {
                            filters.forEach { (key, label) ->
                                SenkoChip(label, null, key == selectedFilter, { selectedFilter = key }, value = true)
                            }
                        }
                        if (selectedFilter == "linked" && matches.isEmpty()) {
                            Text(stringResource(R.string.integrations_no_linked), style = MaterialTheme.typography.bodySmall)
                        }
                    }
                    if (matches.isNotEmpty()) Text(stringResource(R.string.integrations_chat_privacy), style = MaterialTheme.typography.bodySmall)
                    displayed.forEach { service ->
                        Column(Modifier.fillMaxWidth().senkoCard(large = true).padding(SenkoSpace.s16),
                            verticalArrangement = Arrangement.spacedBy(SenkoSpace.s8)) {
                            Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(SenkoSpace.s8)) {
                                IntegrationIcon(service.id)
                                Text(service.name, style = MaterialTheme.typography.titleMedium)
                            }
                            Text(service.summary,
                                style = MaterialTheme.typography.bodyMedium)
                            if (service.status != "available" || !directory.atLimit) Text(stringResource(when (service.status) {
                                "connected" -> R.string.integrations_chat_connected
                                "pending" -> R.string.integrations_chat_pending
                                "paused" -> R.string.integrations_paused
                                "disabled" -> R.string.integrations_chat_disabled
                                "available" -> R.string.integrations_connect_account
                                else -> R.string.integrations_chat_repair
                            }), style = MaterialTheme.typography.labelMedium)
                            val enabled = state.working == null
                            val working = state.working == service.id
                            when (service.status) {
                                "available" -> if (!directory.atLimit) SenkoActionButton(
                                    stringResource(R.string.integrations_connect_named, service.name),
                                    Icons.Outlined.Link, { update(service) }, enabled = enabled, loading = working)
                                // Nothing is linked yet, so there is nothing to confirm.
                                "pending" -> SenkoActionButton(stringResource(R.string.common_cancel), Icons.Outlined.Close,
                                    { update(service) }, kind = SenkoActionKind.Secondary, enabled = enabled, loading = working)
                                else -> SenkoActionButton(stringResource(R.string.integrations_disconnect_named, service.name),
                                    Icons.Outlined.LinkOff, { removal = service }, kind = SenkoActionKind.Secondary,
                                    enabled = enabled, loading = working)
                            }
                        }
                    }
                    if (matches.size > displayLimit) {
                        SenkoActionButton(stringResource(R.string.integrations_more_apps), Icons.Outlined.ExpandMore,
                            { displayLimit += 8 }, kind = SenkoActionKind.Secondary)
                    }
                    if (state.failed) Text(stringResource(R.string.integrations_chat_failed), color = MaterialTheme.colorScheme.error)
                    if (!loadingFirst) SenkoActionButton(stringResource(R.string.integrations_chat_refresh), Icons.Outlined.Sync,
                        { refresh() }, kind = SenkoActionKind.Secondary, enabled = state.working == null, loading = state.refreshing)
                }
                if (showConnections && visible.isNotEmpty()) {
                    Text(stringResource(R.string.integrations_manual), style = MaterialTheme.typography.titleMedium)
                }
                if (matches.isEmpty() && visible.isEmpty() && integrations.isNotEmpty() && !loadingFirst) Text(stringResource(R.string.integrations_no_matches))
                visible.forEach { integration ->
                    val key = remember(revision, integration) { integration.effectiveKey(integration.credentialKeys.mapNotNull { key -> environment.getValue(key)?.let { key to it } }.toMap()) }
                    Row(Modifier.fillMaxWidth().senkoCard(large = true)
                        .clickable { selected = integration }.padding(SenkoSpace.s16),
                        verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(16.dp)) {
                        IntegrationIcon(integration.id)
                        Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(6.dp)) {
                            Text(integration.name, style = MaterialTheme.typography.titleMedium, fontWeight = FontWeight.SemiBold)
                            Text(integration.summary, style = MaterialTheme.typography.bodyMedium, color = MaterialTheme.colorScheme.onSurfaceVariant)
                            Text(if (key == null) stringResource(R.string.integrations_connect_account) else stringResource(R.string.integrations_token_saved), style = MaterialTheme.typography.labelMedium, color = MaterialTheme.colorScheme.primary)
                        }
                        Icon(Icons.AutoMirrored.Filled.KeyboardArrowRight, null)
                    }
                    if (integration.id == "github" && com.usesenko.app.code.core.CodeFeature.isEnabled) {
                        // Code's scopes notice (Code on only): the saved classic token lacks a scope Code needs. The token is
                        // read only with Code on, off the main thread, and only its digest is kept.
                        val fingerprint by androidx.compose.runtime.produceState<String?>(null, revision, key) {
                            value = com.usesenko.app.code.git.codeGitHubTokenFingerprint { key?.let(environment::getValue) }
                        }
                        com.usesenko.app.code.git.CodeGitHubIntegrationNotice(fingerprint)
                    }
                }
                if (integrations.isEmpty() || visible.isNotEmpty()) {
                    Text(if (integrations.isEmpty()) stringResource(R.string.integrations_load_failed)
                        else stringResource(R.string.integrations_footer),
                        style = MaterialTheme.typography.bodyMedium, color = MaterialTheme.colorScheme.onSurfaceVariant)
                }
            }
        }
    }
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun IntegrationDetailScreen(
    integration: ServiceIntegration, environment: EnvVarRepository, skills: SkillRepository,
    onBack: () -> Unit, onEnvironmentClick: () -> Unit,
) {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    val revision by environment.revision.collectAsState()
    val installedSkills by skills.skills.collectAsState()
    val activeKey = remember(revision) { integration.effectiveKey(integration.credentialKeys.mapNotNull { key -> environment.getValue(key)?.let { key to it } }.toMap()) }
    val savedToken = remember(revision) { activeKey?.let(environment::getValue) }
    val savedServer = remember(revision) { integration.serverURLKey?.let(environment::getValue).orEmpty() }
    val fingerprint = remember(savedToken, savedServer) { savedToken?.let { tokenFingerprint(it + "\n" + savedServer) } }
    var server by remember { mutableStateOf(savedServer) }
    var allowHTTP by remember { mutableStateOf(false) }
    var checkedFingerprint by remember { mutableStateOf<String?>(null) }
    var account by remember { mutableStateOf<String?>(null) }
    var token by remember { mutableStateOf("") } // Never save credentials in instance state.
    var busy by remember { mutableStateOf(false) }
    var error by remember { mutableStateOf<String?>(null) }
    var enableSkillOnConnect by remember { mutableStateOf(true) }
    var advanced by remember { mutableStateOf(false) }
    var showAccess by remember { mutableStateOf(false) }
    var confirmDisconnect by remember { mutableStateOf(false) }
    val skill = installedSkills.firstOrNull { it.id == integration.skillID }
    val entries = environment.entries.collectAsState().value.filter { it.key in integration.environmentKeys }

    fun enableSkill() {
        if (skills.skills.value.none { it.id == integration.skillID }) {
            val content = context.assets.open("integrations/${integration.skillPath}").bufferedReader().use { it.readText() }
            check(skills.importFromContent(content) != null) { context.getString(R.string.integrations_error_skill_load) }
        }
        skills.setEnabled(integration.skillID, true)
    }

    fun checkConnection(replacing: Boolean) {
        val baseline = fingerprint
        val candidate = if (replacing) token else savedToken.orEmpty()
        val candidateServer = if (replacing) server else savedServer
        val previousServer = savedServer
        busy = true; error = null
        scope.launch {
            try {
                val clean = ServiceIntegration.cleanToken(candidate)
                val normalizedServer = if (integration.serverURLKey == null) "" else IntegrationConnectionClient.serverURL(candidateServer, allowHTTP)
                val login = IntegrationConnectionClient().check(integration, clean, normalizedServer, allowHTTP)
                val currentKey = integration.effectiveKey(integration.credentialKeys.mapNotNull { key -> environment.getValue(key)?.let { key to it } }.toMap())
                val currentServer = integration.serverURLKey?.let(environment::getValue).orEmpty()
                val currentFingerprint = currentKey?.let(environment::getValue)?.let { tokenFingerprint(it + "\n" + currentServer) }
                check(currentFingerprint == baseline && currentServer == previousServer) { context.getString(R.string.integrations_error_env_changed) }
                if (replacing) {
                    val key = currentKey ?: integration.credentialKeys.first()
                    val matching = environment.entries.value.filter { it.key == key }
                    check(matching.size <= 1) { context.getString(R.string.integrations_error_duplicate_vars) }
                    val values = mutableMapOf(key to clean)
                    integration.serverURLKey?.let { values[it] = normalizedServer }
                    saveIntegrationEnvironment(context, environment, values, integration.name)
                    if (integration.serverURLKey != null) server = normalizedServer
                    token = ""
                }
                account = login; checkedFingerprint = tokenFingerprint(clean + "\n" + normalizedServer)
                if (replacing && baseline == null && enableSkillOnConnect) enableSkill()
            } catch (cancelled: CancellationException) { throw cancelled }
            catch (failure: Exception) { error = failure.message ?: context.getString(R.string.integrations_error_connect) }
            finally { busy = false }
        }
    }

    if (confirmDisconnect) {
        SenkoDialog(
            title = stringResource(R.string.integrations_disconnect_title, integration.name),
            text = stringResource(R.string.integrations_disconnect_message, entries.joinToString { it.key }, integration.name),
            actions = listOf(
                SenkoDialogAction(stringResource(R.string.common_cancel), Icons.Outlined.Close, onClick = { confirmDisconnect = false }),
                SenkoDialogAction(stringResource(R.string.integrations_remove_tokens), Icons.Outlined.LinkOff, SenkoActionKind.Destructive, onClick = {
                    entries.forEach { environment.delete(it.id) }
                    skills.setEnabled(integration.skillID, false)
                    token = ""; server = ""; account = null; checkedFingerprint = null; confirmDisconnect = false
                    error = if (environment.entries.value.any { it.key in integration.environmentKeys }) context.getString(R.string.integrations_error_remove_vars) else null
                }),
            ),
            onDismiss = { confirmDisconnect = false },
        )
    }

    Scaffold(topBar = {
        SenkoNavigationBar(title = {
            Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(SenkoSpace.s8)) {
                IntegrationIcon(integration.id)
                Text(integration.name)
            }
        }, navigationIcon = {
            SenkoCircleButton(Icons.AutoMirrored.Filled.ArrowBack, stringResource(R.string.common_back), onBack)
        })
    }) { padding ->
        Column(Modifier.fillMaxSize().padding(padding).verticalScroll(rememberScrollState()).imePadding(), horizontalAlignment = Alignment.CenterHorizontally) {
            Column(Modifier.widthIn(max = 600.dp).fillMaxWidth().padding(20.dp), verticalArrangement = Arrangement.spacedBy(20.dp)) {
                Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    Text(if (account != null && checkedFingerprint == fingerprint) stringResource(R.string.integrations_connected_as, account.orEmpty())
                        else if (savedToken == null) stringResource(R.string.integrations_connect_your_account) else stringResource(R.string.integrations_token_saved),
                        style = MaterialTheme.typography.titleLarge, fontWeight = FontWeight.SemiBold)
                    Text(integration.summary, color = MaterialTheme.colorScheme.onSurfaceVariant)
                    if (savedToken != null) SenkoActionButton(stringResource(R.string.integrations_check_saved), Icons.Outlined.Sync, { checkConnection(false) },
                        kind = SenkoActionKind.Secondary, enabled = !busy)
                }
                Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
                    Text(if (savedToken == null) stringResource(R.string.integrations_access_token) else stringResource(R.string.integrations_replace_token), style = MaterialTheme.typography.titleSmall)
                    if (integration.serverURLKey != null) {
                        SenkoField(label = stringResource(R.string.integrations_server_address), value = server, onValueChange = { server = it },
                            modifier = Modifier.fillMaxWidth(),
                            enabled = !busy, textStyle = SenkoType.body.leftToRight(), keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Uri, autoCorrectEnabled = false))
                        Text(stringResource(R.string.integrations_server_help),
                            style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
                        if (server.startsWith("http:", true) || savedServer.startsWith("http:", true)) {
                            Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                                Text(stringResource(R.string.integrations_allow_http), Modifier.weight(1f))
                                Switch(checked = allowHTTP, onCheckedChange = { allowHTTP = it }, enabled = !busy)
                            }
                            Text(stringResource(R.string.integrations_http_warning),
                                style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
                        }
                    }
                    SenkoField(label = if (savedToken == null) stringResource(R.string.integrations_paste_token) else stringResource(R.string.integrations_paste_new_token),
                        value = token, onValueChange = { token = it },
                        modifier = Modifier.fillMaxWidth(), enabled = !busy, visualTransformation = PasswordVisualTransformation(),
                        keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Password, autoCorrectEnabled = false))
                    SenkoActionButton(
                        if (integration.id == "home_assistant") stringResource(R.string.integrations_how_to_create_token) else stringResource(R.string.integrations_create_token_on, integration.name),
                        Icons.AutoMirrored.Outlined.OpenInNew, { openExternalUrl(context, integration.tokenURL) }, kind = SenkoActionKind.Secondary,
                    )
                    // The gap is inside the reveal, so it opens and closes with the text.
                    Column {
                        SenkoActionButton(
                            if (showAccess) stringResource(R.string.integrations_hide_access_guidance) else stringResource(R.string.integrations_choose_access),
                            if (showAccess) Icons.Outlined.ExpandLess else Icons.Outlined.ExpandMore, { showAccess = !showAccess }, kind = SenkoActionKind.Secondary,
                            modifier = Modifier.senkoDisclosure(showAccess) { showAccess = !showAccess },
                        )
                        SenkoReveal(showAccess) {
                            Text(integration.permissionsHelp, style = MaterialTheme.typography.bodyMedium, color = MaterialTheme.colorScheme.onSurfaceVariant,
                                modifier = Modifier.padding(top = SenkoSpace.s12))
                        }
                    }
                    if (savedToken == null) Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                        Text(stringResource(R.string.integrations_enable_skill, integration.name), Modifier.weight(1f))
                        Switch(checked = enableSkillOnConnect, onCheckedChange = { enableSkillOnConnect = it }, enabled = !busy)
                    }
                    SenkoActionButton(
                        if (savedToken == null) stringResource(R.string.integrations_connect_named, integration.name) else stringResource(R.string.integrations_verify_replace),
                        Icons.Outlined.Link, { checkConnection(true) }, enabled = !busy && token.isNotBlank(), loading = busy, fillWidth = true,
                        modifier = Modifier.fillMaxWidth(),
                    )
                    Text(stringResource(R.string.integrations_token_note, integration.name),
                        style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
                }
                error?.let { Text(it, color = MaterialTheme.colorScheme.error, style = MaterialTheme.typography.bodyMedium) }
                if (savedToken != null || skill != null) {
                    HorizontalDivider()
                    Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
                        Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                            Text(stringResource(R.string.integrations_skill_named, integration.name), Modifier.weight(1f))
                            Switch(checked = skill?.isEnabled == true, enabled = !busy && (savedToken != null || skill?.isEnabled == true), onCheckedChange = { enabled ->
                                try { if (enabled) enableSkill() else skills.setEnabled(integration.skillID, false) }
                                catch (_: Exception) { error = context.getString(R.string.integrations_error_enable_skill) }
                            })
                        }
                        Text(stringResource(R.string.integrations_skill_desc, integration.name), style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
                    }
                }
                HorizontalDivider()
                Column {
                    SenkoActionButton(
                        if (advanced) stringResource(R.string.integrations_hide_advanced) else stringResource(R.string.settings_advanced),
                        if (advanced) Icons.Outlined.ExpandLess else Icons.Outlined.ExpandMore, { advanced = !advanced }, kind = SenkoActionKind.Secondary,
                        modifier = Modifier.senkoDisclosure(advanced) { advanced = !advanced },
                    )
                    SenkoReveal(advanced) {
                        Column(Modifier.padding(top = SenkoSpace.s20), verticalArrangement = Arrangement.spacedBy(SenkoSpace.s20)) {
                            activeKey?.let { Text(stringResource(R.string.integrations_env_var_label, it), style = MaterialTheme.typography.bodyMedium) }
                            SenkoActionButton(stringResource(R.string.settings_env_vars), Icons.Outlined.Terminal, onEnvironmentClick, kind = SenkoActionKind.Secondary, enabled = !busy)
                            Text(stringResource(R.string.integrations_env_vars_note), style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
                        }
                    }
                }
                if (entries.isNotEmpty()) {
                    SenkoActionButton(stringResource(R.string.integrations_disconnect_named, integration.name), Icons.Outlined.LinkOff, { confirmDisconnect = true },
                        kind = SenkoActionKind.Destructive, enabled = !busy)
                    SenkoActionButton(
                        if (integration.id == "home_assistant") stringResource(R.string.integrations_token_guide) else stringResource(R.string.integrations_manage_tokens_on, integration.name),
                        Icons.AutoMirrored.Outlined.OpenInNew, { openExternalUrl(context, integration.manageURL) }, kind = SenkoActionKind.Secondary,
                    )
                }
            }
        }
    }
}

private fun tokenFingerprint(token: String): String =
    MessageDigest.getInstance("SHA-256").digest(token.toByteArray()).joinToString("") { "%02x".format(it) }

private fun saveIntegrationEnvironment(context: android.content.Context, environment: EnvVarRepository, values: Map<String, String>, name: String) {
    val originals = values.keys.associateWith { environment.getValue(it) }
    val entries = environment.entries.value.filter { it.key in values.keys }
    check(values.keys.all { key -> entries.count { it.key == key } <= 1 }) { context.getString(R.string.integrations_error_resolve_duplicates) }
    try {
        values.forEach { (key, value) ->
            val entry = entries.firstOrNull { it.key == key }
            val saved = if (entry == null) environment.add(key, value, "$name · ${context.getString(R.string.settings_integrations)}")
                else environment.update(entry.id, key, value, entry.note)
            check(saved && environment.getValue(key) == value) { context.getString(R.string.integrations_error_save) }
        }
    } catch (error: Exception) {
        values.keys.forEach { key ->
            environment.entries.value.firstOrNull { it.key == key }?.let { entry ->
                val original = originals[key]
                if (original == null) environment.delete(entry.id)
                else environment.update(entry.id, key, original, entry.note)
            }
        }
        throw error
    }
}
