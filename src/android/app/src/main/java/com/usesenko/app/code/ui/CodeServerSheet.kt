package com.usesenko.app.code.ui

import android.content.ClipData
import android.content.ClipboardManager
import android.content.Context
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.outlined.FormatListBulleted
import androidx.compose.material.icons.outlined.Check
import androidx.compose.material.icons.outlined.CheckCircle
import androidx.compose.material.icons.outlined.Close
import androidx.compose.material.icons.outlined.ContentCopy
import androidx.compose.material.icons.outlined.Description
import androidx.compose.material.icons.outlined.HourglassEmpty
import androidx.compose.material.icons.outlined.Key
import androidx.compose.material.icons.outlined.PauseCircle
import androidx.compose.material.icons.outlined.PhoneAndroid
import androidx.compose.material.icons.outlined.PlayArrow
import androidx.compose.material.icons.outlined.Refresh
import androidx.compose.material.icons.outlined.StopCircle
import androidx.compose.material.icons.outlined.Sync
import androidx.compose.material.icons.outlined.Visibility
import androidx.compose.material.icons.outlined.CloudOff
import androidx.compose.material.icons.outlined.PowerSettingsNew
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.ModalBottomSheet
import androidx.compose.material3.Text
import androidx.compose.material3.rememberModalBottomSheetState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.key
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.layout.onGloballyPositioned
import androidx.compose.ui.layout.positionInParent
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.testTagsAsResourceId
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import com.usesenko.app.R
import com.usesenko.app.ui.components.SenkoChip
import com.usesenko.app.ui.components.SenkoConfirmationState
import com.usesenko.app.ui.components.rememberSenkoConfirmation
import com.usesenko.app.ui.theme.SenkoSpace
import com.usesenko.app.ui.theme.SenkoRadius
import com.usesenko.app.ui.theme.SenkoIconSize
import com.usesenko.app.ui.components.SenkoChoiceRow
import com.usesenko.app.ui.components.SenkoActionKind
import com.usesenko.app.ui.components.SenkoActionButton
import com.usesenko.app.code.core.CodeLanguageService
import com.usesenko.app.code.core.CodeLspState
import com.usesenko.app.code.core.CodeServerStatus
import com.usesenko.app.code.run.BuildMachineStore
import com.usesenko.app.code.run.CodeBuildMachineEngine
import com.usesenko.app.code.run.CodeHostKeyQuestion
import com.usesenko.app.code.run.BuildMachineHostKey
import com.usesenko.app.code.run.CodeHostKeySheet
import com.usesenko.app.code.run.CodeHostKeySubject
import com.usesenko.app.code.senko.cards.CodeCardButtonRow
import com.usesenko.app.code.senko.cards.CodeVisibleText
import com.usesenko.app.ui.components.SenkoCloseButton
import kotlinx.coroutines.launch

/**
 * The status line's language-server chip (`code.status.server`): the server, the machine and its state for the active
 * file's language, with an icon per state; "No language server" for a language without one. A tap opens the server sheet;
 * nothing else happens. iOS twin: CodeServerStatusChip in Code/UI/CodeServerSheet.swift.
 */
@Composable
// style: exception (Style composition: composes SenkoChip's status form with the server's state, icon and spoken label; draws no control look of its own)
fun CodeServerStatusChip(status: CodeServerStatus, onOpen: () -> Unit, compact: Boolean = false) {
    val context = LocalContext.current
    val chip = CodeServerMessages.chip(status)
    val text = CodeServerMessages.chipText(chip, context)
    val description = stringResource(R.string.code_server_chip_a11y, text)
    // The chip's status form (30 dp, the status line's height; it opens the sheet, no state of its own). On a narrow line
    // the chip is its icon alone (its words stay the spoken label): never a word cut short.
    SenkoChip(text, chipIcon(chip.icon), selected = null, onClick = onOpen,
        modifier = Modifier.semantics(mergeDescendants = true) { contentDescription = description }.testTag("code.status.server"),
        showsLabel = !compact, status = true)
}

private fun chipIcon(icon: CodeServerChip.Icon): ImageVector = when (icon) {
    CodeServerChip.Icon.NONE -> Icons.Outlined.CloudOff
    CodeServerChip.Icon.NOT_SET_UP -> Icons.Outlined.PowerSettingsNew
    CodeServerChip.Icon.NOT_STARTED -> Icons.Outlined.PauseCircle
    CodeServerChip.Icon.STARTING -> Icons.Outlined.Sync
    CodeServerChip.Icon.READY -> Icons.Outlined.CheckCircle
    CodeServerChip.Icon.INDEXING -> Icons.Outlined.HourglassEmpty
    CodeServerChip.Icon.STOPPED -> Icons.Outlined.StopCircle
}

/** The language-server screens' buttons: icon, label and test tag in one place (no text-only button). */
enum class CodeServerAction(val tag: String, val label: Int, val icon: ImageVector) {
    START("code.server.card.start", R.string.code_server_start, Icons.Outlined.PlayArrow),
    SYNC_RESTART("code.server.card.syncRestart", R.string.code_server_sync_restart, Icons.Outlined.Sync),
    CANCEL("code.server.card.cancel", R.string.code_cancel, Icons.Outlined.Close),
    CHECK_AGAIN("code.server.card.checkAgain", R.string.code_action_check_again, Icons.Outlined.Refresh),
    CHECK_KEY("code.server.card.checkKey", R.string.code_server_check_key, Icons.Outlined.Key),
    STOP("code.server.stop", R.string.code_run_stop, Icons.Outlined.StopCircle),
    RESTART("code.server.restart", R.string.code_server_restart, Icons.Outlined.Sync),
    SHOW_LOG("code.server.log", R.string.code_server_show_log, Icons.Outlined.Description),
    COPY_LOG("code.server.log.copy", R.string.code_server_copy_log, Icons.Outlined.ContentCopy),
    SET_UP("code.server.setUp", R.string.code_server_set_up, Icons.Outlined.PlayArrow),
    START_AGAIN("code.server.startAgain", R.string.code_server_start_again, Icons.Outlined.PlayArrow),
    OUTLINE("code.server.outline", R.string.code_outline_title, Icons.AutoMirrored.Outlined.FormatListBulleted),
    DONE("code.server.done", R.string.code_server_done, Icons.Outlined.Check),
    /** A conversation's start card (Phase 5 Task 10): the person asks the machine how the server would start. */
    REVIEW("code.server.card.review", R.string.code_server_review, Icons.Outlined.Visibility),
}

/** A language-server button in the cards' style: icon and label, at least 48 dp high. */
@Composable
// style: exception (Style composition: composes SenkoActionButton with the action's icon, label and tag; draws no control look of its own)
fun CodeServerButton(
    action: CodeServerAction,
    primary: Boolean = false,
    enabled: Boolean = true,
    confirmation: SenkoConfirmationState? = null,
    onClick: () -> Unit,
) {
    SenkoActionButton(stringResource(action.label), action.icon, onClick, kind = if (primary) SenkoActionKind.Primary else SenkoActionKind.Secondary,
        enabled = enabled, singleLine = true, modifier = Modifier.testTag(action.tag), confirmation = confirmation)
}

/**
 * What survives a recreation or a process death of a start card that was on the sheet: which card it was, never its plan.
 * It comes back inert ([CodeServerStartCard.Phase.Restored]): only Check again plans it anew.
 */
private fun cardKey(card: CodeServerStartCard?): List<String>? = card?.let {
    listOf((it.purpose as? CodeServerStartCard.Purpose.SyncRestart)?.client?.toString() ?: "", it.server, it.machine.id.toString(),
        it.language ?: "", it.id)
}

private fun restoredCard(service: CodeLanguageService, key: List<String>): CodeServerStartCard? {
    if (key.size != 5 || service.closed) return null
    val row = service.rows.firstOrNull { it.server == key[1] } ?: return null
    val machine = service.machines.firstOrNull { it.id.toString() == key[2] } ?: return null
    val purpose = key[0].toLongOrNull()?.let { CodeServerStartCard.Purpose.SyncRestart(it) } ?: CodeServerStartCard.Purpose.Start
    return service.restoredCard(purpose, row, machine, key[3].ifEmpty { null })
}

/**
 * The language-server sheet (`code.server.*`), opened only by the person's tap on the chip or the palette row:
 * - which build machine runs this language's server (app data; choosing one starts nothing);
 * - the server's state, with Stop, Sync and restart… and Show log;
 * - Start on this machine… (or Start again…), which shows the start card ([CodeServerStartCard]): only then is the machine
 *   asked how the server would start, and only the card's own button starts it;
 * - the log, on request, as the server's plain text with Copy;
 * - the device's fallback: word completion and the outline work without a server.
 * iOS twin: Code/UI/CodeServerSheet.swift.
 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun CodeServerSheet(service: CodeLanguageService, language: String, onOutline: () -> Unit, onDismiss: () -> Unit) {
    val context = LocalContext.current
    var card by remember { mutableStateOf<CodeServerStartCard?>(null) }
    // Only which card was up survives a recreation (never its plan): it comes back inert.
    var savedCard by rememberSaveable { mutableStateOf<List<String>?>(null) }
    LaunchedEffect(Unit) { if (card == null) savedCard?.let { key -> card = restoredCard(service, key) } }
    LaunchedEffect(card) { savedCard = cardKey(card) }
    LaunchedEffect(card?.phase) {
        // A started card's work is done (the state line follows the server); a declined one just goes.
        val phase = card?.phase
        if (phase is CodeServerStartCard.Phase.Started || phase == CodeServerStartCard.Phase.Declined) card = null
    }
    var log by remember { mutableStateOf<String?>(null) }
    var hostKey by remember { mutableStateOf<CodeHostKeyQuestion?>(null) }
    val scroll = rememberScrollState()
    // A new card comes to the top of the sheet.
    // Measured on the card's own layout (per card id), so the scroll waits for a real position; once per card.
    var cardTop by remember { mutableStateOf<Pair<String, Int>?>(null) }
    var scrolledFor by remember { mutableStateOf<String?>(null) }
    LaunchedEffect(cardTop) {
        val (id, top) = cardTop ?: return@LaunchedEffect
        if (card?.id == id && scrolledFor != id) {
            scrolledFor = id
            scroll.animateScrollTo(top)
        }
    }
    val row = service.row(language)
    val languageName = languageName(language) ?: stringResource(R.string.code_editor_plain_text)

    ModalBottomSheet(onDismissRequest = onDismiss, sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true),
        containerColor = MaterialTheme.colorScheme.background) {
        Column(Modifier.fillMaxSize().semantics { testTagsAsResourceId = true }.testTag("code.server.sheet").navigationBarsPadding()) {
            Row(Modifier.fillMaxWidth().padding(start = 20.dp, end = 8.dp), verticalAlignment = Alignment.CenterVertically) {
                Text(stringResource(R.string.code_server_title), Modifier.weight(1f).semantics { heading() }, style = MaterialTheme.typography.titleLarge)
                SenkoCloseButton(onDismiss, Modifier.testTag("code.server.close"))
            }
            Column(Modifier.weight(1f).verticalScroll(scroll).padding(horizontal = 20.dp, vertical = 8.dp),
                verticalArrangement = Arrangement.spacedBy(16.dp)) {
                if (row != null) {
                    Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
                        Text(row.displayName, Modifier.testTag("code.server.name"), style = MaterialTheme.typography.titleMedium)
                        Text(stringResource(R.string.code_server_for_files, languageName), style = MaterialTheme.typography.bodySmall,
                            color = MaterialTheme.colorScheme.onSurfaceVariant)
                    }
                    Machines(service, language, row.displayName) { machine ->
                        // A card for the old machine goes; the new choice starts nothing.
                        if (card?.phase != CodeServerStartCard.Phase.Starting) card = null
                        service.choose(machine, language)
                    }
                    State(service, language, row.server, card,
                        onCard = { card = it }, onLog = { client -> service.taps.launch { log = service.log(client) ?: "" } })
                    card?.let { current ->
                        Column(Modifier.onGloballyPositioned { c -> cardTop = current.id to c.positionInParent().y.toInt() }) {
                            androidx.compose.runtime.key(current.id) {
                                CodeServerStartCardView(current) { question -> hostKey = question }
                            }
                        }
                    }
                    log?.let { LogView(it, context) }
                } else {
                    Text(stringResource(R.string.code_server_none_for, languageName), Modifier.testTag("code.server.none"),
                        style = MaterialTheme.typography.titleMedium)
                }
                Fallback { onDismiss(); onOutline() }
            }
            Row(Modifier.fillMaxWidth().padding(horizontal = 20.dp, vertical = 8.dp)) {
                CodeServerButton(CodeServerAction.DONE, onClick = onDismiss)
            }
        }
    }
    hostKey?.let { question -> CodeServerHostKeyCheck(question, card, service) { hostKey = null } }
}

/** What a person's Trust or Forget on a start card's host-key sheet comes to. */
sealed interface CodeServerKeyDecision {
    /** Pin exactly this key (host, port and fingerprint as shown). */
    data class Trust(val key: BuildMachineHostKey) : CodeServerKeyDecision
    /** Forget exactly this host and port's saved key. */
    data class Forget(val host: String, val port: Int) : CodeServerKeyDecision
    /** The question shown is no longer the one asked: nothing is pinned or forgotten. */
    data object Stale : CodeServerKeyDecision
}

/** The rule behind a start card's host-key sheet (the server sheet's and a conversation's alike). */
object CodeServerHostKeys {
    /**
     * [shown]: the question the sheet showed and handed back (by value); [open]: the one the sheet was opened for; [card]:
     * the card it came from. Acts only while all three agree.
     */
    fun decide(shown: CodeHostKeyQuestion, open: CodeHostKeyQuestion?, card: CodeServerStartCard?): CodeServerKeyDecision {
        // By value: the sheet's question, the one handed back, and the card's refusal now must be the same question.
        if (shown != open || card == null || card.hostKeyQuestion != shown) return CodeServerKeyDecision.Stale
        return when (shown) {
            is CodeHostKeyQuestion.Unknown -> CodeServerKeyDecision.Trust(shown.key)
            is CodeHostKeyQuestion.Changed -> CodeServerKeyDecision.Forget(shown.host, shown.port)
        }
    }
}

/** Where a start card's Trust and Forget go: the build machines' pins (tests give their own). */
class CodeServerKeyActions(val trust: suspend (BuildMachineHostKey) -> Unit, val forget: suspend (host: String, port: Int) -> Unit) {
    companion object {
        fun app(context: android.content.Context): CodeServerKeyActions {
            val engine = { CodeBuildMachineEngine({ com.usesenko.app.code.core.CodeCoordinator.prepareEngine(context) }) }
            return CodeServerKeyActions(
                trust = { key -> runCatching { engine().trust(key) } },
                forget = { host, port -> runCatching { engine().forget(host, port) } },
            )
        }
    }
}

/**
 * Phase 4's host-key sheet for a start card's key refusal (the server sheet's card and a conversation's alike): the
 * person compares the exact fingerprint and taps. Trust pins exactly the key shown, Forget forgets exactly the shown
 * machine's key, and only while the shown question is still the one the card was refused with
 * ([CodeServerHostKeys.decide]); otherwise nothing is pinned and the sheet closes onto the card as it is now. Nothing
 * here plans or connects: after a Trust the card's Check again (the person's tap) asks the machine anew.
 */
@Composable
internal fun CodeServerHostKeyCheck(question: CodeHostKeyQuestion, card: CodeServerStartCard?, service: CodeLanguageService,
                                    keys: CodeServerKeyActions? = null, close: () -> Unit) {
    val context = androidx.compose.ui.platform.LocalContext.current
    val actions = remember(keys, context) { keys ?: CodeServerKeyActions.app(context) }
    val act: (CodeHostKeyQuestion) -> Unit = { shown ->
        val decision = CodeServerHostKeys.decide(shown, question, card)
        close()
        when (decision) {
            // The epoch moves before the write and again after it, so no plan made while the pin was written carries it
            // (final review M10; the engine checks the pin itself at connect either way).
            is CodeServerKeyDecision.Trust -> service.taps.launch {
                BuildMachineStore.hostKeysChanged()
                actions.trust(decision.key)
                BuildMachineStore.hostKeysChanged()
            }
            is CodeServerKeyDecision.Forget -> service.taps.launch {
                BuildMachineStore.hostKeysChanged()
                actions.forget(decision.host, decision.port)
                BuildMachineStore.hostKeysChanged()
            }
            CodeServerKeyDecision.Stale -> Unit
        }
    }
    CodeHostKeySheet(question, CodeHostKeySubject.MACHINE, onTrust = act, onForget = act, onDismiss = close)
}

@Composable
private fun Machines(service: CodeLanguageService, language: String, serverName: String, pick: (java.util.UUID?) -> Unit) {
    Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
        Text(stringResource(R.string.code_server_runs_on), style = MaterialTheme.typography.labelLarge, color = MaterialTheme.colorScheme.onSurfaceVariant)
        val list = service.machines
        if (list.isEmpty()) {
            Text(stringResource(R.string.code_server_no_machines, serverName), Modifier.testTag("code.server.noMachines"),
                style = MaterialTheme.typography.bodyMedium)
            return@Column
        }
        val chosen = service.machine(language)?.id
        list.forEachIndexed { index, machine ->
            Choice(CodeVisibleText.plain(machine.name), CodeVisibleText.plain(machine.address), chosen == machine.id, "code.server.machine.$index") {
                if (chosen != machine.id) pick(machine.id)
            }
        }
        Choice(stringResource(R.string.code_server_machine_none), null, chosen == null, "code.server.machine.none") {
            if (chosen != null || service.hosts[language] != null) pick(null)
        }
        Text(stringResource(R.string.code_server_choose_note), style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
    }
}

/** A machine to run the server on, or none: the Style pick-one row (its trailing ember check); the address is the machine's own text. */
@Composable
private fun Choice(title: String, detail: String?, chosen: Boolean, tag: String, onClick: () -> Unit) {
    SenkoChoiceRow(title, chosen, onClick, Modifier.testTag(tag), subtitle = detail, userContent = detail != null)
}

@Composable
private fun State(service: CodeLanguageService, language: String, server: String, card: CodeServerStartCard?,
                  onCard: (CodeServerStartCard?) -> Unit, onLog: (Long) -> Unit) {
    val context = LocalContext.current
    val status = service.status(language)
    val chip = CodeServerMessages.chip(status)
    Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
        Row(Modifier.semantics(mergeDescendants = true) {}.testTag("code.server.state"), verticalAlignment = Alignment.CenterVertically) {
            Icon(chipIcon(chip.icon), null, Modifier.size(SenkoIconSize.control))
            Spacer(Modifier.width(6.dp))
            Text(CodeServerMessages.chipText(chip, context), style = MaterialTheme.typography.titleSmall)
        }
        if (status is CodeServerStatus.Stopped) {
            Text(CodeServerMessages.stopped(status.stop, status.host, status.machine).resolve(context), Modifier.testTag("code.server.stopReason"),
                style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
        }
        if (status is CodeServerStatus.Running) {
            val state = status.state
            if (state is CodeLspState.Indexing && state.title.isNotEmpty()) {
                // The server's own words: plain, hidden characters shown.
                Text(CodeVisibleText.plain(state.title), style = MaterialTheme.typography.bodySmall,
                    color = MaterialTheme.colorScheme.onSurfaceVariant, maxLines = 2, overflow = TextOverflow.Ellipsis)
            }
        }
        Text(stringResource(R.string.code_server_sync_note), style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
        val client = service.client(server)
        CodeCardButtonRow {
            when (status) {
                is CodeServerStatus.Running -> if (client != null) {
                    CodeServerButton(CodeServerAction.STOP) { service.stop(client.id); onCard(null) }
                    if (card == null) CodeServerButton(CodeServerAction.RESTART) { onCard(service.restartCard(language)) }
                    CodeServerButton(CodeServerAction.SHOW_LOG) { onLog(client.id) }
                }
                is CodeServerStatus.Stopped -> {
                    if (card == null && service.machine(language) != null) {
                        CodeServerButton(CodeServerAction.START_AGAIN, primary = true) { onCard(service.startCard(language)) }
                    }
                    if (client != null) CodeServerButton(CodeServerAction.SHOW_LOG) { onLog(client.id) }
                }
                is CodeServerStatus.NotStarted -> if (card == null) {
                    CodeServerButton(CodeServerAction.SET_UP, primary = true) { onCard(service.startCard(language)) }
                }
                is CodeServerStatus.NotSetUp, CodeServerStatus.NoServer -> Unit
            }
        }
    }
}

@Composable
internal fun LogView(text: String, context: Context) {
    Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
        Text(stringResource(R.string.code_server_log_title), style = MaterialTheme.typography.labelLarge, color = MaterialTheme.colorScheme.onSurfaceVariant)
        Text(stringResource(R.string.code_server_log_note), style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
        if (text.isEmpty()) {
            Text(stringResource(R.string.code_server_log_empty), Modifier.testTag("code.server.log.empty"), style = MaterialTheme.typography.bodyMedium)
        } else {
            CodeServerExactText(text, "code.server.log.text")
        }
        CodeCardButtonRow {
            // Copy only: the text is never opened, followed or handed on.
            val copied = key(text) { rememberSenkoConfirmation(stringResource(R.string.image_copied_toast)) }
            CodeServerButton(CodeServerAction.COPY_LOG, enabled = text.isNotEmpty(), confirmation = copied) {
                val clipboard = context.getSystemService(Context.CLIPBOARD_SERVICE) as? ClipboardManager
                if (clipboard != null) {
                    clipboard.setPrimaryClip(ClipData.newPlainText("log", text)) // l10n-ok: a clip label no one sees
                    copied.confirm()
                }
            }
        }
    }
}

@Composable
private fun Fallback(onOutline: () -> Unit) {
    Column(Modifier.fillMaxWidth().background(MaterialTheme.colorScheme.surfaceContainer, RoundedCornerShape(SenkoRadius.md)).padding(SenkoSpace.s12),
        verticalArrangement = Arrangement.spacedBy(SenkoSpace.s8)) {
        Row(Modifier.semantics(mergeDescendants = true) {}.testTag("code.server.fallback"), verticalAlignment = Alignment.Top) {
            Icon(Icons.Outlined.PhoneAndroid, null, Modifier.size(SenkoIconSize.control))
            Spacer(Modifier.width(8.dp))
            Text(stringResource(R.string.code_server_fallback), style = MaterialTheme.typography.bodySmall)
        }
        CodeCardButtonRow { CodeServerButton(CodeServerAction.OUTLINE, onClick = onOutline) }
    }
}
