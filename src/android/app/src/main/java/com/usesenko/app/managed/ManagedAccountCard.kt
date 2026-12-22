package com.usesenko.app.managed

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.outlined.Logout
import androidx.compose.material.icons.outlined.Close
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.*
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.res.vectorResource
import com.usesenko.app.data.model.ModelGroup
import com.usesenko.app.data.model.LLMModel
import com.usesenko.app.data.model.ProviderCredential
import com.usesenko.app.data.model.ProviderInstance
import com.usesenko.app.data.model.ProviderType
import com.usesenko.app.data.repository.ProviderRepository
import com.usesenko.app.ui.components.SenkoActionButton
import com.usesenko.app.ui.components.SenkoActionKind
import com.usesenko.app.ui.components.SenkoActionSize
import com.usesenko.app.ui.components.SenkoDialog
import com.usesenko.app.ui.components.SenkoDialogAction
import com.usesenko.app.ui.components.senkoCard
import com.usesenko.app.ui.theme.SenkoSpace
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.launch

/** Guest setup happens once automatically; errors and removed sessions need an explicit retry. */
@Composable
fun ManagedAccountCard(repository: ProviderRepository, onReady: () -> Unit = {}, settingsMode: Boolean = false) {
    val context = LocalContext.current
    val client = remember { SenkoApiClient.get(context) }
    var config by remember { mutableStateOf<SenkoAuthConfig?>(null) }
    var hasSession by remember { mutableStateOf(client.signedIn) }
    var busy by remember { mutableStateOf(false) }
    var message by remember { mutableStateOf<String?>(null) }
    val scope = rememberCoroutineScope()
    val providerConfig by repository.config.collectAsState()
    val senkoSelected = providerConfig.defaultPrimaryGroupId == "senko-managed-default"
    var confirmDisconnect by remember { mutableStateOf(false) }
    val currentOnReady by rememberUpdatedState(onReady)
    suspend fun connect(manual: Boolean) {
        busy = true
        message = null
        try {
            val discovered = client.authConfig()
            config = discovered
            if (!discovered.isUsable()) return
            if (discovered.mode == "guest") client.ensureGuestSession(manualRetry = manual)
            else if (!client.signedIn) {
                if (!manual) return
                client.signIn(context)
            }
            val bootstrap = client.bootstrap()
            installManagedModels(repository, bootstrap)
            if (manual && settingsMode) {
                val entry = repository.entriesFor(SenkoApiClient.INSTANCE_ID).first { it.model.id == bootstrap.defaultModel }
                val group = com.usesenko.app.data.model.ModelGroup(id = "senko-managed-default", name = "Senko", memberEntryIds = mutableListOf(entry.id))
                if (repository.group(group.id) == null) repository.addGroup(group) else repository.updateGroup(group)
                repository.defaultPrimaryGroupId = group.id
            }
            message = if (settingsMode) null else context.getString(com.usesenko.app.R.string.senko_ready)
            currentOnReady()
        } catch (e: kotlinx.coroutines.TimeoutCancellationException) {
            message = context.getString(com.usesenko.app.R.string.setup_timed_out)
        } catch (e: CancellationException) { throw e }
        catch (e: Exception) {
            message = if (e is SenkoApiException) e.message else context.getString(com.usesenko.app.R.string.senko_connect_failed)
        } finally { busy = false; hasSession = client.signedIn }
    }
    LaunchedEffect(client) { connect(manual = false) }
    if (!client.configured || (config?.enabled == false && !hasSession)) return
    val guest = config?.mode != "oidc"
    Column(Modifier.fillMaxWidth().padding(SenkoSpace.s16).senkoCard(large = true).padding(SenkoSpace.s16),
        verticalArrangement = Arrangement.spacedBy(SenkoSpace.s12)) {
        Text(if (settingsMode) stringResource(com.usesenko.app.R.string.your_connection) else if (guest) "Senko" else stringResource(com.usesenko.app.R.string.senko_account), style = if (settingsMode) MaterialTheme.typography.titleMedium else MaterialTheme.typography.titleLarge)
        Text(if (settingsMode) {
            if (hasSession && senkoSelected) stringResource(com.usesenko.app.R.string.senko_default_new_chats)
            else if (hasSession) stringResource(com.usesenko.app.R.string.connected_device)
            else stringResource(com.usesenko.app.R.string.get_started_no_key)
        } else if (guest) stringResource(com.usesenko.app.R.string.ai_access_automatic) else stringResource(com.usesenko.app.R.string.sign_in_senko_body))
        message?.let { Text(it, modifier = Modifier.padding(vertical = SenkoSpace.s8)) }
        // Once Senko is in use the line above says so; a disabled "Using Senko" button read poorly.
        if (!(settingsMode && hasSession && senkoSelected && message == null)) {
            SenkoActionButton(
                if (busy) stringResource(com.usesenko.app.R.string.connecting) else if (message != null && (settingsMode || !hasSession)) stringResource(com.usesenko.app.R.string.retry_connection)
                    else if (settingsMode && hasSession && senkoSelected) stringResource(com.usesenko.app.R.string.using_senko)
                    else if (settingsMode) stringResource(com.usesenko.app.R.string.use_senko)
                    else if (guest || hasSession) stringResource(com.usesenko.app.R.string.continue_senko) else stringResource(com.usesenko.app.R.string.sign_in_senko),
                ImageVector.vectorResource(com.usesenko.app.R.drawable.senko_mark), { scope.launch { connect(manual = true) } },
                enabled = !busy, fillWidth = true, modifier = Modifier.fillMaxWidth(),
            )
        }
        if (hasSession && !settingsMode) SenkoActionButton(
            if (guest) stringResource(com.usesenko.app.R.string.disconnect_senko) else stringResource(com.usesenko.app.R.string.sign_out),
            Icons.AutoMirrored.Outlined.Logout, { confirmDisconnect = true }, kind = SenkoActionKind.Secondary,
            size = SenkoActionSize.Compact, enabled = !busy,
        )
    }
    if (confirmDisconnect) SenkoDialog(
        title = stringResource(com.usesenko.app.R.string.disconnect_senko_title),
        text = stringResource(com.usesenko.app.R.string.disconnect_senko_body),
        actions = listOf(
            SenkoDialogAction(stringResource(com.usesenko.app.R.string.cancel), Icons.Outlined.Close) { confirmDisconnect = false },
            SenkoDialogAction(stringResource(com.usesenko.app.R.string.disconnect), Icons.AutoMirrored.Outlined.Logout, SenkoActionKind.Primary) {
                confirmDisconnect = false
                scope.launch {
                    busy = true
                    try {
                        client.signOut()
                        message = context.getString(com.usesenko.app.R.string.device_access_removed)
                        repository.instance(SenkoApiClient.INSTANCE_ID)?.let { repository.updateInstance(it.copy(isEnabled = false)) }
                    } catch (e: CancellationException) { throw e }
                    catch (_: Exception) { message = context.getString(com.usesenko.app.R.string.device_access_remove_failed) }
                    finally { busy = false; hasSession = client.signedIn }
                }
            },
        ),
        onDismiss = { confirmDisconnect = false },
    )

}

internal fun installManagedModels(repository: ProviderRepository, bootstrap: SenkoBootstrap) {
    val id = SenkoApiClient.INSTANCE_ID
    val existing = repository.instance(id)
    if (existing == null) repository.addInstance(ProviderInstance(
        id = id, label = "Senko", providerType = ProviderType.openAI,
        credentialType = ProviderCredential.apiKey,
        // Public metadata only; ProviderFactory uses the pinned build URL.
        customBaseURL = com.usesenko.app.BuildConfig.SENKO_API_BASE_URL,
    )) else repository.updateInstance(existing.copy(isEnabled = true))
    val models = bootstrap.models.map {
        LLMModel(id = it.id, displayName = it.name, provider = "openAI",
            inputModalities = if (bootstrap.capabilities["vision"] == true) listOf("text", "image") else null,
            contextWindow = it.contextWindow, maxOutputTokens = minOf(it.maxOutputTokens, bootstrap.limits.maxOutputTokens),
            supportsReasoning = false)
    }.toMutableList()
    bootstrap.media?.image?.let { models.add(LLMModel(id = it.id, displayName = it.name, provider = "openAI", inputModalities = listOf("text", "image"), outputModalities = listOf("image"))) }
    bootstrap.media?.voice?.let { models.add(LLMModel(id = it.id, displayName = it.name, provider = "openAI", inputModalities = listOf("text"), outputModalities = listOf("audio"))) }
    repository.replaceEntries(id, models)
    val chatGroup = ModelGroup(id = "senko-managed-default", name = "Senko", memberEntryIds = mutableListOf("$id/${bootstrap.defaultModel}"))
    if (repository.group(chatGroup.id) == null) repository.addGroup(chatGroup) else repository.updateGroup(chatGroup)
    if (repository.defaultPrimaryGroupId == null) repository.defaultPrimaryGroupId = chatGroup.id
    if (repository.config.value.agentLoopModelEntryIds.isEmpty() && repository.config.value.agentLoopGroupIds.isEmpty()) {
        repository.setAgentLoopGroupIds(listOf(chatGroup.id))
    }
    for ((role, model) in listOf("images" to bootstrap.media?.image, "voice" to bootstrap.media?.voice)) {
        val groupId = "senko-managed-$role"
        if (model == null) {
            if (repository.group(groupId) != null) repository.removeGroup(groupId)
            continue
        }
        val isNew = repository.group(groupId) == null
        val group = ModelGroup(id = groupId, name = model.name, memberEntryIds = mutableListOf("$id/${model.id}"))
        if (isNew) repository.addGroup(group) else repository.updateGroup(group)
    }
    // Retain the user's existing model groups; initialize the first-run default only.
    if (repository.config.value.agentLoopModelEntryIds.isEmpty() && repository.config.value.agentLoopGroupIds.isEmpty()) {
        repository.entriesFor(id).firstOrNull { it.model.id == bootstrap.defaultModel }?.let {
            repository.setAgentLoopEntryIds(listOf(it.id))
        }
    }
}
