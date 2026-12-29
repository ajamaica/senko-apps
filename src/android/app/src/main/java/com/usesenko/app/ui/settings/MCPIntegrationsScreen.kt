package com.usesenko.app.ui.settings

import com.usesenko.app.ui.components.senkoDisclosure
import com.usesenko.app.ui.settings.kit.SettingsMetrics
import com.usesenko.app.ui.theme.SenkoIconSize
import com.usesenko.app.ui.settings.kit.SettingsReveal
import com.usesenko.app.ui.components.SenkoDisclosureChevron
import android.content.Context
import android.content.Intent
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.outlined.Logout
import androidx.compose.material.icons.outlined.Add
import androidx.compose.material.icons.outlined.Check
import androidx.compose.material.icons.outlined.Close
import androidx.compose.material.icons.outlined.ContentCopy
import androidx.compose.material.icons.outlined.Delete
import androidx.compose.material.icons.outlined.Extension
import androidx.compose.material.icons.outlined.Key
import androidx.compose.material.icons.outlined.Language
import androidx.compose.material.icons.outlined.Lock
import androidx.compose.material.icons.outlined.Share
import androidx.compose.material.icons.outlined.Terminal
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.ModalBottomSheet
import androidx.compose.material3.SheetValue
import androidx.compose.material3.Text
import androidx.compose.material3.rememberModalBottomSheetState
import com.usesenko.app.ui.components.SenkoCircleButton
import com.usesenko.app.ui.components.SenkoCloseButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.MutableState
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.input.PasswordVisualTransformation
import androidx.compose.ui.unit.dp
import androidx.core.content.FileProvider
import com.usesenko.app.R
import com.usesenko.app.data.repository.EnvVarRepository
import com.usesenko.app.data.repository.MCPRepository
import com.usesenko.app.mcp.oauth.MCPOAuthConfig
import com.usesenko.app.mcp.oauth.MCPOAuthController
import com.usesenko.app.mcp.oauth.MCPOAuthStore
import com.usesenko.app.ui.settings.kit.DestructiveRow
import com.usesenko.app.ui.settings.kit.RowSwitch
import com.usesenko.app.ui.settings.kit.SecretFieldRow
import com.usesenko.app.ui.settings.kit.SettingsBlock
import com.usesenko.app.ui.components.SenkoSectionEmpty
import com.usesenko.app.ui.settings.kit.SettingsGroup
import com.usesenko.app.ui.settings.kit.SettingsItem
import com.usesenko.app.ui.settings.kit.SettingsPage
import com.usesenko.app.ui.settings.kit.TextFieldRow
import com.usesenko.app.ui.settings.kit.copySensitive
import com.usesenko.app.ui.settings.kit.settingsGutter
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.launch
import com.usesenko.app.ui.components.SenkoDialog
import com.usesenko.app.ui.components.SenkoDialogAction
import com.usesenko.app.ui.components.SenkoActionKind
import com.usesenko.app.ui.components.SenkoSegmented
import com.usesenko.app.ui.components.SenkoPassingNoteHost
import com.usesenko.app.ui.components.rememberSenkoPassingNoteState
import com.usesenko.app.ui.settings.kit.LocalSettingsNotes
import com.usesenko.app.ui.theme.SenkoSpace
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.foundation.layout.Box
import androidx.compose.material.icons.outlined.ErrorOutline
import com.usesenko.app.ui.components.SenkoActionButton

/** Transports in the form's segmented control. HTTP and SSE both persist as a url-only entry. */
private const val TRANSPORT_HTTP = 0
private const val TRANSPORT_SSE = 1
private const val TRANSPORT_STDIO = 2

/** Unsaved values, with persistence and OAuth delegated to their existing owners. */
internal data class MCPDraft(
    val original: MCPRepository.MCPServerConfig? = null,
    val name: String = "",
    val transport: Int = TRANSPORT_HTTP,
    val note: String = "",
    val url: String = "",
    val headers: String = "",
    val command: String = "",
    val args: String = "",
    val env: String = "",
    val startupTimeout: String = "",
    val oauthClientId: String = "",
    val oauthClientSecret: String = "",
    val oauthAuthEndpoint: String = "",
    val oauthTokenEndpoint: String = "",
    val oauthScopes: String = "",
) {
    companion object {
        fun from(server: MCPRepository.MCPServerConfig?, storedSecret: String) = MCPDraft(
            original = server,
            name = server?.id ?: "",
            transport = if (server?.isStdio == true) TRANSPORT_STDIO else TRANSPORT_HTTP,
            note = server?.note ?: "",
            url = server?.url ?: "",
            headers = mapToLines(server?.headers, ": "),
            command = server?.command ?: "",
            args = server?.args?.joinToString(" ") ?: "",
            env = mapToLines(server?.env, "="),
            startupTimeout = server?.startupTimeoutSeconds?.toString() ?: "",
            oauthClientId = server?.oauth?.clientId ?: "",
            oauthClientSecret = storedSecret,
            oauthAuthEndpoint = server?.oauth?.authorizationEndpoint ?: "",
            oauthTokenEndpoint = server?.oauth?.tokenEndpoint ?: "",
            oauthScopes = server?.oauth?.scopes ?: "",
        )
    }

    fun validationError(taken: (String) -> Boolean = { false }): Int? = problem(taken)?.message

    /**
     * What keeps the form from being saved, or null. A new service may not take a name already there ([taken]) or
     * one with a line break; a header or environment line without its separator is named by its number rather than
     * dropped on Save; a start timeout must be a whole, positive number of seconds.
     */
    fun problem(taken: (String) -> Boolean = { false }): MCPFormProblem? {
        val stdio = transport == TRANSPORT_STDIO
        val id = name.trim()
        return when {
            name.isBlank() -> MCPFormProblem(R.string.mcp_form_error_no_name)
            original == null && id.any { it.isISOControl() } -> MCPFormProblem(R.string.mcp_form_error_name_one_line)
            original == null && taken(id) -> MCPFormProblem(R.string.mcp_form_error_name_taken)
            (if (stdio) command else url).isBlank() -> MCPFormProblem(R.string.mcp_form_error_no_transport)
            !stdio -> lineWithoutSeparator(headers, ':')?.let { MCPFormProblem(R.string.mcp_form_error_header_line, it) }
            else -> lineWithoutSeparator(env, '=')?.let { MCPFormProblem(R.string.mcp_form_error_env_line, it) }
                ?: MCPFormProblem(R.string.mcp_form_error_timeout).takeIf {
                    startupTimeout.isNotBlank() && (startupTimeout.trim().toIntOrNull() ?: 0) <= 0
                }
        }
    }

    fun config(now: () -> Long = System::currentTimeMillis): MCPRepository.MCPServerConfig {
        val stdio = transport == TRANSPORT_STDIO
        // Only the selected transport's fields reach the result; the client secret never does.
        val oauth = if (stdio) {
            null
        } else {
            MCPOAuthConfig(
                clientId = oauthClientId.trim(),
                authorizationEndpoint = oauthAuthEndpoint.trim(),
                tokenEndpoint = oauthTokenEndpoint.trim(),
                scopes = oauthScopes.trim().ifBlank { null },
            ).takeIf { it.isConfigured }
        }
        return MCPRepository.MCPServerConfig(
            id = original?.id ?: name.trim(),
            note = note.trim().ifBlank { null },
            enabled = original?.enabled ?: true,
            url = if (stdio) null else url.trim().ifEmpty { null },
            headers = if (stdio) emptyMap() else parseKeyValueLines(headers, ':'),
            command = if (stdio) command.trim() else null,
            args = if (stdio) args.trim().split(Regex("\\s+")).filter { it.isNotEmpty() } else emptyList(),
            env = if (stdio) parseKeyValueLines(env, '=') else emptyMap(),
            startupTimeoutSeconds = if (stdio) startupTimeout.trim().toIntOrNull() else null,
            oauth = oauth,
            createdAt = original?.createdAt ?: now(),
        )
    }

    fun save(
        config: MCPRepository.MCPServerConfig,
        secret: (String, String?) -> Unit,
        add: (MCPRepository.MCPServerConfig) -> Boolean,
        update: (MCPRepository.MCPServerConfig) -> Boolean,
    ): Boolean {
        if (transport != TRANSPORT_STDIO) {
            secret(config.id, if (config.oauth != null) oauthClientSecret.trim().ifBlank { null } else null)
        }
        return if (original == null) add(config) else update(config)
    }

    suspend fun authorize(
        config: MCPRepository.MCPServerConfig,
        secret: (String, String?) -> Unit,
        authorize: suspend (String, String?, MCPOAuthConfig) -> MCPOAuthController.Result,
    ): MCPOAuthController.Result {
        val oauth = requireNotNull(config.oauth)
        secret(config.id, oauthClientSecret.trim().ifBlank { null })
        return authorize(config.id, config.url, oauth)
    }
}

/**
 * Connected services (MCP servers): one row per user server with an enable
 * switch; tapping a row edits it. Add (top bar) opens a sheet with a form and
 * a JSON import. Senko-managed servers are hidden.
 *
 * @param envVarRepository App env vars for the "insert variable" pickers
 *   (`$$VAR` references resolve at runtime). Null hides the pickers.
 */
@Composable
fun MCPIntegrationsScreen(
    mcpRepository: MCPRepository,
    onBack: () -> Unit,
    envVarRepository: EnvVarRepository? = null,
) {
    val allServers by mcpRepository.servers.collectAsState()
    val awaitingApproval by mcpRepository.pendingApproval.collectAsState()
    val pendingEntries by mcpRepository.pendingEntries.collectAsState()
    // What a restore brought in shows here too, off, until the user turns it on (it is not in servers.json yet).
    val servers = MCPRepository.shown(allServers.filterNot { it.isSenkoManaged }, pendingEntries)

    // servers.json is only read at launch; re-read on entry so servers the
    // agent added through senko-mcp-cli show without a restart.
    LaunchedEffect(Unit) { mcpRepository.reloadFromDisk() }

    var presentation by remember { mutableStateOf<MCPPresentation?>(null) }
    val context = LocalContext.current
    val notes = rememberSenkoPassingNoteState()

    SettingsPage(
        title = stringResource(R.string.mcp_title),
        onBack = onBack,
        notes = notes,
        actions = {
            SenkoCircleButton(Icons.Outlined.Add, stringResource(R.string.mcp_add), { presentation = MCPPresentation.Form(null) })
        },
    ) {
        if (servers.isEmpty()) {
            SettingsGroup {
                SenkoSectionEmpty(
                    title = stringResource(R.string.mcp_empty_title),
                    message = stringResource(R.string.mcp_empty_action),
                    icon = Icons.Outlined.Extension,
                )
            }
        } else {
            SettingsGroup(
                header = stringResource(R.string.mcp_section_servers),
                footer = stringResource(R.string.mcp_section_footer),
            ) {
                servers.forEach { server ->
                    SettingsItem(
                        userContent = true,
                        title = server.id,
                        subtitle = serviceRowSummary(server).takeIf { it.isNotBlank() },
                        icon = if (server.isStdio) Icons.Outlined.Terminal else Icons.Outlined.Language,
                        onClick = { presentation = MCPPresentation.Form(server) },
                        showChevron = true,
                        trailing = {
                            RowSwitch(
                                // A service a restore brought in shows off until the user turns it on here.
                                checked = MCPRepository.switchOn(server, awaitingApproval),
                                onCheckedChange = { on ->
                                    // Turning on a service a restore brought in first shows it in full; the review turns it on.
                                    if (on && server.id in awaitingApproval) presentation = MCPPresentation.Review(server)
                                    else mcpRepository.setEnabled(server.id, on)
                                },
                            )
                        },
                    )
                }
            }
        }
    }

    when (val destination = presentation) {
        is MCPPresentation.Form -> MCPServerSheet(
            mcpRepository = mcpRepository,
            envVarRepository = envVarRepository,
            editServer = destination.server,
            resume = destination.draft,
            onDismiss = { presentation = null },
            onRequestDelete = { draft -> destination.server?.let { presentation = MCPPresentation.Delete(it, draft) } },
        )
        is MCPPresentation.Delete -> SenkoDialog(
            title = stringResource(R.string.mcp_delete_title, destination.server.id),
            text = stringResource(R.string.mcp_delete_message),
            // Not deleting returns to the form, with what was typed in it before Delete.
            actions = listOf(
                SenkoDialogAction(stringResource(R.string.cancel), Icons.Outlined.Close, onClick = { presentation = MCPPresentation.Form(destination.server, destination.draft) }),
                SenkoDialogAction(stringResource(R.string.delete), Icons.Outlined.Check, SenkoActionKind.Destructive, onClick = {
                    // A deleted service leaves no client secret and no tokens in the encrypted store.
                    val deleted = deleteServiceWithCredentials(destination.server.id, mcpRepository::delete) { MCPOAuthStore.purge(context, it) }
                    // Refused when servers.json could not be read: the service stays, and the user is told.
                    if (!deleted) notes.show(context.getString(R.string.mcp_save_failed), Icons.Outlined.ErrorOutline)
                    presentation = null
                }),
            ),
            onDismiss = { presentation = MCPPresentation.Form(destination.server, destination.draft) },
        )
        is MCPPresentation.Review -> RestoredServiceReview(
            server = destination.server,
            mcpRepository = mcpRepository,
            onApproved = { mcpRepository.setEnabled(destination.server.id, true); presentation = null },
            onDismiss = { presentation = null },
        )
        null -> Unit
    }
}

private sealed interface MCPPresentation {
    data class Review(val server: MCPRepository.MCPServerConfig) : MCPPresentation
    /** The sheet on [server] (null: a new one); [draft] is what was typed before it was left for a question. */
    data class Form(val server: MCPRepository.MCPServerConfig?, val draft: MCPDraft? = null) : MCPPresentation
    data class Delete(val server: MCPRepository.MCPServerConfig, val draft: MCPDraft) : MCPPresentation
}

private enum class MCPFieldAction { Environment, Header, Url, ClearEnvironment }

// ─── Add / edit sheet ──────────────────────────────────────────────────────────

/**
 * Add or edit a server. Adding offers Details and Import JSON tabs; editing
 * shows the pre-filled form only, with Delete ([onRequestDelete], handed what
 * was typed). Both tabs keep their text while the other is shown; leaving a
 * sheet that holds unsaved text in any way asks first.
 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun MCPServerSheet(
    mcpRepository: MCPRepository,
    envVarRepository: EnvVarRepository?,
    editServer: MCPRepository.MCPServerConfig?,
    resume: MCPDraft?,
    onDismiss: () -> Unit,
    onRequestDelete: (MCPDraft) -> Unit,
) {
    val context = LocalContext.current
    var tab by remember { mutableIntStateOf(0) }
    val editing = editServer != null
    val initial = remember {
        MCPDraft.from(editServer, editServer?.id?.let { MCPOAuthStore.clientSecret(context, it) } ?: "")
    }
    val draft = remember { mutableStateOf(resume ?: initial) }
    val importText = remember { mutableStateOf("") }
    var askingDiscard by remember { mutableStateOf(false) }
    val unchanged by rememberUpdatedState(draft.value == initial && importText.value.isBlank())
    // A swipe down or a tap outside a sheet with unsaved text asks instead of closing it.
    val sheetState = rememberModalBottomSheetState(
        skipPartiallyExpanded = true,
        confirmValueChange = { target ->
            (target != SheetValue.Hidden || unchanged).also { closes -> if (!closes) askingDiscard = true }
        },
    )
    val leave: () -> Unit = { if (unchanged) onDismiss() else askingDiscard = true }
    // "Authorize" stores a secret, and perhaps tokens, before the service exists; leaving the sheet unsaved removes them.
    val unsaved = remember {
        val store = context.applicationContext
        UnsavedServiceCredentials(
            isSaved = { name -> mcpRepository.servers.value.any { it.id == name } },
            purge = { name -> MCPOAuthStore.purge(store, name) },
        )
    }
    DisposableEffect(unsaved) { onDispose { unsaved.discard() } }
    // Held by the sheet, so a trip to the import tab keeps it; a new service never takes it from its typed name.
    val signIn = remember {
        FormSignIn(editServer?.id, editServer?.id?.let { MCPOAuthStore.isAuthorized(context, it) } ?: false)
    }

    // Notes from the form ("Signed in", "Copied") show on the sheet, which covers the page.
    val sheetNotes = rememberSenkoPassingNoteState()
    ModalBottomSheet(onDismissRequest = leave, sheetState = sheetState) {
      CompositionLocalProvider(LocalSettingsNotes provides sheetNotes) {
       Box {
        // The keyboard inset sits after the scroll, so the column can scroll every field above the keyboard.
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .verticalScroll(rememberScrollState())
                .padding(bottom = 32.dp)
                .imePadding()
                .navigationBarsPadding(),
        ) {
            Row(
                modifier = Modifier.settingsGutter().fillMaxWidth().padding(vertical = 8.dp),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                Text(
                    text = stringResource(if (editing) R.string.mcp_edit else R.string.mcp_add),
                    style = MaterialTheme.typography.titleMedium,
                    modifier = Modifier.weight(1f),
                )
                SenkoCloseButton(onClick = leave)
            }

            if (!editing) {
                SenkoSegmented(
                    options = listOf(stringResource(R.string.mcp_tab_form), stringResource(R.string.mcp_tab_import)).withIndex().map { (index, label) -> index to label },
                    selection = tab,
                    onSelect = { tab = it },
                    modifier = Modifier.settingsGutter().padding(top = SenkoSpace.s8),
                )
            }

            if (editing || tab == 0) {
                MCPFormTab(
                    mcpRepository = mcpRepository,
                    envVarRepository = envVarRepository,
                    editServer = editServer,
                    draftState = draft,
                    unsaved = unsaved,
                    signIn = signIn,
                    onCancel = leave,
                    onDone = onDismiss,
                    onRequestDelete = { onRequestDelete(draft.value) },
                )
            } else {
                MCPImportContent(
                    textState = importText,
                    preview = mcpRepository::previewImport,
                    commit = mcpRepository::importJSON,
                    onCancel = leave,
                    onDone = onDismiss,
                )
            }
        }
        SenkoPassingNoteHost(sheetNotes, Modifier.align(Alignment.BottomCenter).padding(bottom = SenkoSpace.s24))
       }
      }
    }

    if (askingDiscard) {
        SenkoDialog(
            title = stringResource(R.string.mcp_discard_title),
            text = stringResource(R.string.mcp_discard_body),
            actions = listOf(
                SenkoDialogAction(stringResource(R.string.mcp_discard_cancel), Icons.Outlined.Close, onClick = { askingDiscard = false }),
                SenkoDialogAction(stringResource(R.string.mcp_discard_confirm), Icons.Outlined.Delete, SenkoActionKind.Destructive, onClick = {
                    askingDiscard = false
                    onDismiss()
                }),
            ),
            onDismiss = { askingDiscard = false },
        )
    }
}

/** The server form: transport, name, transport fields, OAuth, note, export and save. */
@Composable
private fun MCPFormTab(
    mcpRepository: MCPRepository,
    envVarRepository: EnvVarRepository?,
    editServer: MCPRepository.MCPServerConfig?,
    draftState: MutableState<MCPDraft>,
    unsaved: UnsavedServiceCredentials,
    signIn: FormSignIn,
    onCancel: () -> Unit,
    onDone: () -> Unit,
    onRequestDelete: () -> Unit,
) {
    val context = LocalContext.current
    val notes = LocalSettingsNotes.current
    val isEdit = editServer != null

    val appEnvEntries by (
        envVarRepository?.entries?.collectAsState()
            ?: remember { mutableStateOf(emptyList<EnvVarRepository.EnvVarEntry>()) }
        )
    val appEnvKeys = remember(appEnvEntries) { appEnvEntries.map { it.key } }
    var fieldAction by remember { mutableStateOf<MCPFieldAction?>(null) }
    // Held by the sheet, so it outlives a switch to the import tab and a Delete question that is not confirmed.
    var draft by draftState
    var errorText by remember { mutableStateOf<String?>(null) }
    val oauthScope = rememberCoroutineScope()
    var oauthExpanded by remember(editServer) { mutableStateOf(editServer?.oauth != null || draft.oauthClientId.isNotBlank()) }
    val oauthAuthorized = signIn.isAuthorized(draft.name)
    var oauthBusy by remember { mutableStateOf(false) }

    // A new service may not take the name of one already there, also one a restore brought in that waits.
    val taken = { name: String -> mcpRepository.servers.value.any { it.id == name } || name in mcpRepository.pendingEntries.value }

    fun currentConfig(): MCPRepository.MCPServerConfig? {
        draft.problem(taken)?.let {
            errorText = it.text(context)
            return null
        }
        return draft.config()
    }

    fun authorize() {
        if (oauthBusy) return
        val snapshot = draft
        val validation = snapshot.problem(taken)
        if (validation != null) {
            errorText = validation.text(context)
            return
        }
        val config = snapshot.config()
        if (config.oauth == null) {
            errorText = context.getString(R.string.mcp_form_oauth_incomplete)
            return
        }
        errorText = null
        oauthBusy = true
        oauthScope.launch {
            try {
                when (val result = snapshot.authorize(
                    config = config,
                    secret = unsaved.tracking { id, value -> MCPOAuthStore.setClientSecret(context, id, value) },
                    authorize = MCPOAuthController(context)::authorize,
                )) {
                    MCPOAuthController.Result.Success -> {
                        signIn.authorized(config.id)
                        notes.show(context.getString(R.string.mcp_form_oauth_authorized), Icons.Outlined.Check)
                    }
                    MCPOAuthController.Result.Cancelled -> Unit
                    is MCPOAuthController.Result.Failed -> errorText = result.message
                }
            } catch (cancelled: CancellationException) {
                throw cancelled
            } catch (error: Exception) {
                errorText = error.localizedMessage?.takeIf { it.isNotBlank() }
                    ?: context.getString(R.string.mcp_auth_failed)
            } finally {
                oauthBusy = false
                // Also on cancellation: a token exchange can finish just after the form was left and purged.
                unsaved.signInEnded(config.id)
            }
        }
    }

    SenkoSegmented(
        options = listOf(
            stringResource(R.string.mcp_transport_http),
            stringResource(R.string.mcp_transport_sse),
            stringResource(R.string.mcp_transport_stdio),
        ).withIndex().map { (index, label) -> index to label },
        selection = draft.transport,
        onSelect = { draft = draft.copy(transport = it); errorText = null },
        modifier = Modifier.settingsGutter().padding(top = SenkoSpace.s8),
    )

    SettingsGroup {
        // The id is the key; renaming would orphan the server, so it's locked when editing.
        TextFieldRow(
            value = draft.name,
            onValueChange = { draft = draft.copy(name = it); errorText = null },
            label = stringResource(R.string.mcp_form_name),
            placeholder = stringResource(R.string.mcp_form_name_placeholder),
            enabled = !isEdit,
        )
    }

    if (draft.transport != TRANSPORT_STDIO) {
        // The URL and header pickers append a `$$KEY` value reference.
        SettingsGroup {
            TextFieldRow(
                value = draft.url,
                onValueChange = { draft = draft.copy(url = it); errorText = null },
                label = stringResource(R.string.mcp_form_url),
                placeholder = stringResource(R.string.mcp_form_url_placeholder),
            )
            if (envVarRepository != null) InsertVariableRow { fieldAction = MCPFieldAction.Url }
        }
        SettingsGroup {
            // Header values are credentials as often as not: masked until the eye is tapped.
            SecretFieldRow(
                value = draft.headers,
                onValueChange = { draft = draft.copy(headers = it); errorText = null },
                label = stringResource(R.string.mcp_form_headers),
                placeholder = stringResource(R.string.mcp_form_headers_placeholder),
                singleLine = false,
                maxLines = 4,
                identity = editServer?.id,
                showLabel = stringResource(R.string.env_var_show_value),
                hideLabel = stringResource(R.string.env_var_hide_value),
            )
            if (envVarRepository != null) InsertVariableRow { fieldAction = MCPFieldAction.Header }
        }
        SettingsGroup {
            SettingsItem(
                title = stringResource(R.string.mcp_form_oauth_section),
                icon = Icons.Outlined.Lock,
                onClick = { oauthExpanded = !oauthExpanded },
                modifier = Modifier.senkoDisclosure(oauthExpanded) { oauthExpanded = !oauthExpanded },
                onClickLabel = stringResource(if (oauthExpanded) R.string.hide else R.string.show),
                trailing = {
                    Row(verticalAlignment = Alignment.CenterVertically) {
                        if (oauthAuthorized) {
                            Text(
                                text = stringResource(R.string.mcp_form_oauth_authorized),
                                style = MaterialTheme.typography.bodySmall,
                                color = MaterialTheme.colorScheme.primary,
                            )
                            Spacer(Modifier.width(8.dp))
                        }
                        SenkoDisclosureChevron(oauthExpanded, size = SenkoIconSize.large)
                    }
                },
            )
            SettingsReveal(oauthExpanded, dividerStart = SettingsMetrics.RowHorizontalPadding) {
                TextFieldRow(
                    value = draft.oauthClientId,
                    onValueChange = { draft = draft.copy(oauthClientId = it) },
                    label = stringResource(R.string.mcp_form_oauth_client_id),
                    placeholder = stringResource(R.string.mcp_form_oauth_client_id_placeholder),
                )
                TextFieldRow(
                    value = draft.oauthClientSecret,
                    onValueChange = { draft = draft.copy(oauthClientSecret = it) },
                    label = stringResource(R.string.mcp_form_oauth_client_secret),
                    placeholder = stringResource(R.string.mcp_form_oauth_client_secret_placeholder),
                    keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Password),
                    visualTransformation = PasswordVisualTransformation(),
                )
                TextFieldRow(
                    value = draft.oauthAuthEndpoint,
                    onValueChange = { draft = draft.copy(oauthAuthEndpoint = it) },
                    label = stringResource(R.string.mcp_form_oauth_auth_endpoint),
                    placeholder = stringResource(R.string.mcp_form_oauth_auth_endpoint_placeholder),
                )
                TextFieldRow(
                    value = draft.oauthTokenEndpoint,
                    onValueChange = { draft = draft.copy(oauthTokenEndpoint = it) },
                    label = stringResource(R.string.mcp_form_oauth_token_endpoint),
                    placeholder = stringResource(R.string.mcp_form_oauth_token_endpoint_placeholder),
                )
                TextFieldRow(
                    value = draft.oauthScopes,
                    onValueChange = { draft = draft.copy(oauthScopes = it) },
                    label = stringResource(R.string.mcp_form_oauth_scopes),
                    placeholder = stringResource(R.string.mcp_form_oauth_scopes_placeholder),
                )
                SettingsBlock {
                    Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                        if (oauthAuthorized) {
                            SenkoActionButton(stringResource(R.string.mcp_form_oauth_sign_out), Icons.AutoMirrored.Outlined.Logout, onClick = {
                                    // Only the sign-in this form owns: never a saved service's under a typed name.
                                    signIn.signOutTarget(draft.name)?.let { sid ->
                                        MCPOAuthStore.signOut(context, sid)
                                        signIn.signedOut()
                                    }
                                }, kind = SenkoActionKind.Destructive, enabled = !oauthBusy)
                        }
                        Spacer(Modifier.weight(1f))
                        SenkoActionButton(stringResource(
                                    if (oauthAuthorized) R.string.mcp_form_oauth_reauthorize else R.string.mcp_form_oauth_authorize,
                                ), Icons.Outlined.Key, onClick = ::authorize, kind = SenkoActionKind.Secondary, enabled = !oauthBusy)
                    }
                }
            }
        }
    } else {
        SettingsGroup {
            TextFieldRow(
                value = draft.command,
                onValueChange = { draft = draft.copy(command = it); errorText = null },
                label = stringResource(R.string.mcp_form_command),
                placeholder = stringResource(R.string.mcp_form_command_placeholder),
                monospace = true,
            )
            TextFieldRow(
                value = draft.args,
                onValueChange = { draft = draft.copy(args = it) },
                label = stringResource(R.string.mcp_form_args),
                placeholder = stringResource(R.string.mcp_form_args_placeholder),
                monospace = true,
            )
        }
        SettingsGroup {
            SecretFieldRow(
                value = draft.env,
                onValueChange = { draft = draft.copy(env = it); errorText = null },
                label = stringResource(R.string.mcp_form_env),
                placeholder = stringResource(R.string.mcp_form_env_placeholder),
                singleLine = false,
                maxLines = 4,
                identity = editServer?.id,
                showLabel = stringResource(R.string.env_var_show_value),
                hideLabel = stringResource(R.string.env_var_hide_value),
            )
            // The env picker appends a whole `KEY=$$KEY` line.
            if (envVarRepository != null) InsertVariableRow { fieldAction = MCPFieldAction.Environment }
            // Clearing a non-empty field asks first; disabled while blank.
            DestructiveRow(
                title = stringResource(R.string.mcp_form_env_clear),
                icon = Icons.Outlined.Delete,
                enabled = draft.env.isNotBlank(),
                onClick = { fieldAction = MCPFieldAction.ClearEnvironment },
            )
        }
        SettingsGroup {
            TextFieldRow(
                value = draft.startupTimeout,
                onValueChange = { draft = draft.copy(startupTimeout = it.filter { c -> c.isDigit() }); errorText = null },
                label = stringResource(R.string.mcp_form_startup_timeout),
                placeholder = stringResource(R.string.mcp_form_startup_timeout_placeholder),
                keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Number),
            )
        }
    }

    SettingsGroup {
        TextFieldRow(
            value = draft.note,
            onValueChange = { draft = draft.copy(note = it) },
            label = stringResource(R.string.mcp_form_note),
            placeholder = stringResource(R.string.mcp_form_note_placeholder),
            singleLine = false,
            maxLines = 3,
        )
    }

    errorText?.let { FormError(it) }

    // Export the current form as standard mcpServers JSON.
    SettingsGroup {
        SettingsItem(
            title = stringResource(R.string.mcp_export_copy),
            icon = Icons.Outlined.ContentCopy,
            onClick = {
                val server = currentConfig() ?: return@SettingsItem
                // The JSON holds the header or environment values, so the system is told not to preview it.
                context.copySensitive(mcpRepository.exportServerJSON(server))
                notes.show(context.getString(R.string.mcp_export_copied), Icons.Outlined.ContentCopy)
            },
        )
        SettingsItem(
            title = stringResource(R.string.mcp_export_share),
            icon = Icons.Outlined.Share,
            onClick = {
                val server = currentConfig() ?: return@SettingsItem
                shareMcpServerJson(context, server.id, mcpRepository.exportServerJSON(server))
            },
        )
    }

    if (isEdit) {
        SettingsGroup {
            DestructiveRow(
                title = stringResource(R.string.delete),
                icon = Icons.Outlined.Delete,
                onClick = onRequestDelete,
            )
        }
    }

    SheetActions(
        onCancel = onCancel,
        confirmLabel = stringResource(R.string.mcp_form_save),
        onConfirm = {
            val server = currentConfig() ?: return@SheetActions
            val saved = draft.save(
                config = server,
                secret = { id, value -> MCPOAuthStore.setClientSecret(context, id, value) },
                add = mcpRepository::add,
                update = mcpRepository::update,
            )
            if (saved) {
                unsaved.saved(server.id)
                onDone()
            } else {
                errorText = context.getString(R.string.mcp_save_failed)
            }
        },
    )

    when (val action = fieldAction) {
        MCPFieldAction.ClearEnvironment -> SenkoDialog(
            title = stringResource(R.string.mcp_form_env_clear_confirm_title),
            text = stringResource(R.string.mcp_form_env_clear_confirm_message),
            actions = listOf(
                SenkoDialogAction(stringResource(R.string.cancel), Icons.Outlined.Close, onClick = { fieldAction = null }),
                SenkoDialogAction(stringResource(R.string.delete), Icons.Outlined.Check, SenkoActionKind.Destructive, onClick = {
                    draft = draft.copy(env = "")
                    fieldAction = null
                }),
            ),
            onDismiss = { fieldAction = null },
        )
        MCPFieldAction.Environment, MCPFieldAction.Header, MCPFieldAction.Url -> MCPEnvVarPickerSheet(
            keys = appEnvKeys,
            onPick = { key ->
                val reference = "$\$$key"
                draft = when (action) {
                    MCPFieldAction.Environment -> {
                        val line = "$key=$reference"
                        draft.copy(env = if (draft.env.isBlank()) line else draft.env.trimEnd('\n') + "\n" + line)
                    }
                    MCPFieldAction.Header -> draft.copy(headers = draft.headers +
                        (if (draft.headers.isEmpty() || draft.headers.last().isWhitespace()) "" else " ") + reference)
                    MCPFieldAction.Url -> {
                        errorText = null
                        draft.copy(url = draft.url + reference)
                    }
                    else -> draft
                }
                fieldAction = null
            },
            onDismiss = { fieldAction = null },
        )
        null -> Unit
    }
}

/** Paste an mcpServers JSON config; shows how many servers it found. */
@Composable
internal fun MCPImportTab(
    preview: (String) -> Int,
    commit: (String) -> List<MCPRepository.MCPServerConfig>,
    onDone: () -> Unit,
) {
    MCPImportContent(remember { mutableStateOf("") }, preview, commit, onCancel = onDone, onDone = onDone)
}

/** The import tab on text the sheet holds ([textState]), so it outlives a switch to the form. */
@Composable
private fun MCPImportContent(
    textState: MutableState<String>,
    preview: (String) -> Int,
    commit: (String) -> List<MCPRepository.MCPServerConfig>,
    onCancel: () -> Unit,
    onDone: () -> Unit,
) {
    val context = LocalContext.current
    var text by textState
    var errorText by remember { mutableStateOf<String?>(null) }
    // Counted once per text; blank text is never handed to the parser.
    val previewCount = remember(text) { if (text.isBlank()) 0 else preview(text) }

    SettingsGroup(
        footer = if (text.isNotBlank()) stringResource(R.string.mcp_import_found, previewCount) else null,
    ) {
        SettingsBlock { Text(stringResource(R.string.mcp_import_instruction), style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant) }
        TextFieldRow(
            value = text,
            onValueChange = { text = it; errorText = null },
            label = stringResource(R.string.mcp_tab_import),
            placeholder = stringResource(R.string.mcp_import_placeholder),
            singleLine = false,
            monospace = true,
            modifier = Modifier.heightIn(min = 200.dp),
        )
    }
    errorText?.let { FormError(it) }
    SheetActions(
        onCancel = onCancel,
        confirmLabel = stringResource(R.string.mcp_import_submit),
        confirmEnabled = previewCount > 0,
        onConfirm = {
            val imported = commit(text)
            if (imported.isEmpty()) errorText = context.getString(R.string.mcp_import_none) else onDone()
        },
    )
}

/** App environment variable keys; picking one hands it to [onPick]. */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun MCPEnvVarPickerSheet(
    keys: List<String>,
    onPick: (String) -> Unit,
    onDismiss: () -> Unit,
) {
    ModalBottomSheet(onDismissRequest = onDismiss) {
        Column(Modifier.fillMaxWidth().padding(bottom = 32.dp)) {
            Text(
                stringResource(R.string.mcp_env_picker_title),
                style = MaterialTheme.typography.titleMedium,
                modifier = Modifier.settingsGutter().padding(vertical = 8.dp),
            )
            SettingsGroup {
                if (keys.isEmpty()) {
                    SenkoSectionEmpty(title = stringResource(R.string.mcp_env_picker_empty), icon = Icons.Outlined.Key)
                } else {
                    keys.forEach { key -> SettingsItem(userContent = true, title = "$\$$key", onClick = { onPick(key) }) }
                }
            }
        }
    }
}

// ─── Pieces ────────────────────────────────────────────────────────────────────

/** Opens the App variable picker for the field above. */
@Composable
private fun InsertVariableRow(onClick: () -> Unit) {
    SettingsItem(
        title = stringResource(R.string.mcp_form_env_insert_app_var),
        icon = Icons.Outlined.Key,
        onClick = onClick,
        showChevron = true,
    )
}

@Composable
private fun FormError(text: String) {
    Text(
        text = text,
        color = MaterialTheme.colorScheme.error,
        style = MaterialTheme.typography.bodySmall,
        modifier = Modifier.settingsGutter().padding(top = 12.dp, start = 4.dp),
    )
}

/** Cancel and the primary action at the foot of the sheet. */
@Composable
private fun SheetActions(
    onCancel: () -> Unit,
    confirmLabel: String,
    onConfirm: () -> Unit,
    confirmEnabled: Boolean = true,
) {
    Row(
        modifier = Modifier.settingsGutter().fillMaxWidth().padding(top = 16.dp),
        horizontalArrangement = Arrangement.spacedBy(8.dp, Alignment.End),
    ) {
        SenkoActionButton(stringResource(R.string.cancel), Icons.Outlined.Close, onClick = onCancel, kind = SenkoActionKind.Secondary)
        SenkoActionButton(confirmLabel, Icons.Outlined.Check, onClick = onConfirm, enabled = confirmEnabled)
    }
}

// ─── Helpers ───────────────────────────────────────────────────────────────────

/**
 * Shares one server's mcpServers JSON with ACTION_SEND: staged by
 * [SharedSecretFiles] (which first removes the files of earlier shares) and
 * exposed through the app FileProvider, readable by the chosen target only.
 */
private fun shareMcpServerJson(context: Context, serverId: String, json: String) {
    val file = SharedSecretFiles.stage(context.cacheDir, SharedSecretFiles.Kind.Service, SharedSecretFiles.serviceFileName(serverId), json) ?: return
    val uri = runCatching {
        FileProvider.getUriForFile(context, "${context.packageName}.fileprovider", file)
    }.getOrNull() ?: return

    val sendIntent = Intent(Intent.ACTION_SEND).apply {
        type = "application/json"
        putExtra(Intent.EXTRA_STREAM, uri)
        putExtra(Intent.EXTRA_SUBJECT, file.name)
        addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
    }
    val chooser = Intent.createChooser(sendIntent, context.getString(R.string.mcp_export_chooser)).apply {
        addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
    }
    context.startActivity(chooser)
}

/**
 * What a service's row shows under its name: the service's own redacted summary (the address with its user-info and
 * query values masked, or the command line with secret-looking values masked). The form shows the text as stored.
 */
/** The row's command line or address, redacted, with anything outside printable ASCII shown by its code ([MCPRepository.visible]). */
internal fun serviceRowSummary(server: MCPRepository.MCPServerConfig): String = MCPRepository.visibleSummary(server)

/** Map → "Key<joiner>Value" lines for pre-filling the form. Inverse of [parseKeyValueLines]. */
internal fun mapToLines(map: Map<String, String>?, joiner: String): String {
    if (map.isNullOrEmpty()) return ""
    return map.entries.joinToString("\n") { (key, value) -> "$key$joiner$value" }
}

/** A form's problem: its message and, for a line of headers or environment, that line's number (from 1). */
internal data class MCPFormProblem(val message: Int, val line: Int? = null) {
    fun text(context: Context): String = if (line == null) context.getString(message) else context.getString(message, line)
}

/** The number (from 1) of the first non-blank line with no key before [sep], which [parseKeyValueLines] would skip. */
private fun lineWithoutSeparator(text: String, sep: Char): Int? = text.lines().withIndex().firstOrNull { (_, raw) ->
    val line = raw.trim()
    line.isNotEmpty() && line.indexOf(sep).let { it <= 0 || line.substring(0, it).isBlank() }
}?.let { it.index + 1 }

/** "Key<sep> Value" lines → map; lines without the separator are skipped. Headers use `:`, env `=`. */
internal fun parseKeyValueLines(text: String, sep: Char): Map<String, String> {
    val entries = LinkedHashMap<String, String>()
    for (rawLine in text.lines()) {
        val line = rawLine.trim()
        val separator = line.indexOf(sep)
        if (separator <= 0) continue
        val key = line.substring(0, separator).trim()
        if (key.isNotEmpty()) entries[key] = line.substring(separator + 1).trim()
    }
    return entries
}
