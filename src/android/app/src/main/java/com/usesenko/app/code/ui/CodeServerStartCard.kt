package com.usesenko.app.code.ui

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.CheckCircle
import androidx.compose.material.icons.outlined.ExpandLess
import androidx.compose.material.icons.outlined.ExpandMore
import androidx.compose.material.icons.outlined.History
import androidx.compose.material.icons.outlined.Info
import androidx.compose.material.icons.outlined.Dns
import androidx.compose.material.icons.outlined.SwipeVertical
import androidx.compose.material.icons.outlined.Update
import androidx.compose.material.icons.outlined.Visibility
import androidx.compose.material.icons.outlined.VisibilityOff
import androidx.compose.material.icons.outlined.WarningAmber
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.layout.onGloballyPositioned
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.dp
import com.usesenko.app.R
import com.usesenko.app.ui.theme.SenkoIconSize
import com.usesenko.app.ui.theme.SenkoSpace
import com.usesenko.app.ui.theme.SenkoRadius
import com.usesenko.app.ui.theme.SenkoControl
import com.usesenko.app.ui.theme.SenkoBorder
import com.usesenko.app.ui.components.SenkoSpinner
import com.usesenko.app.ui.components.SenkoChip
import com.usesenko.app.code.core.CodeLanguageService
import com.usesenko.app.code.core.CodeServerPlanOutcome
import com.usesenko.app.code.core.CodeServerPlanned
import com.usesenko.app.code.core.CodeServerRefusal
import com.usesenko.app.code.core.CodeServerStartOutcome
import com.usesenko.app.code.run.BuildMachine
import com.usesenko.app.code.run.CodeHostKeyQuestion
import com.usesenko.app.code.senko.CodeActionCards
import com.usesenko.app.code.senko.cards.CodeCardButtonRow
import com.usesenko.app.code.senko.cards.CodeLeftToRight
import com.usesenko.app.code.senko.cards.CodeVisibleText
import com.usesenko.app.code.senko.cards.codeCardSurface
import com.usesenko.app.code.senko.cards.edgesOnScreen
import java.util.UUID
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch

/**
 * The one way a language server starts on a build machine: a card the host builds from what the machine answered
 * (`SE_LSP_PLAN`) and the person's own tap on its button. The server sheet shows it, and a conversation's start card is
 * this same component (Phase 4's card contract, CodeActionCards):
 * - Host-minted [id] per card; the model never names one.
 * - Planned only when the person opens the card ([open], once per card, single-flight): planning connects to the machine
 *   with the device key and runs the person's login shell there.
 * - The button acts once (single-flight per card) and only when: the card is [Phase.Ready]; the tap carries the [version]
 *   that was drawn; the whole command has been on screen, top first ([commandVisibility]); that version has been laid
 *   out for at least [armDelayMs] (re-armed after every change of what it shows); the machine is exactly as it was.
 * - Bound by value: the plan the card showed is the plan `SE_LSP_START` gets. `stale` (the plan no longer matches what
 *   would run) plans again and shows the card again with a "this changed" notice; it never starts on its own.
 * - A card from before a recreation or a process death ([restored]) is inert until Check again plans it anew (the
 *   person's tap). Its plan is never saved anywhere.
 * The plan (machine address, mirror, program, command, `PATH`) is for the person only: shown here as exact text, never
 * logged, never given to Senko. Main thread. iOS twin: Code/UI/CodeServerStartCard.swift.
 */
class CodeServerStartCard(
    internal val service: CodeLanguageService,
    purpose: Purpose,
    val server: String,
    /** The server's product name (not translated). */
    val serverName: String,
    machine: BuildMachine,
    /** The language whose server this is (the machine chosen for it is used when the card becomes a plain start). */
    val language: String? = null,
    /** Host-minted, never the model's. */
    val id: String = UUID.randomUUID().toString().lowercase(),
    restored: Boolean = false,
    /** A monotonic clock in ms, and the wait after layout: the arm gate's knobs (fixed outside tests). */
    internal val now: () -> Long = { System.nanoTime() / 1_000_000 },
    internal val armDelayMs: Long = CodeActionCards.REARM_MILLIS,
) {
    sealed interface Purpose {
        data object Start : Purpose
        data class SyncRestart(val client: Long) : Purpose
    }

    sealed interface Phase {
        /** Made, not opened yet: nothing asked of the machine. */
        data object Idle : Phase
        data object Planning : Phase
        /** The plan is shown; the button waits for its gates. */
        data object Ready : Phase
        /** The person's tap is being carried out. */
        data object Starting : Phase
        data class Started(val client: Long) : Phase
        data class Refused(val refusal: CodeServerRefusal) : Phase
        /** From before a recreation or a process death: nothing acts until Check again. */
        data object Restored : Phase
        /** Cancel: nothing happens. */
        data object Declined : Phase
    }

    var purpose by mutableStateOf(purpose)
        private set
    /** The machine as it was when the card was made (or re-made after a stale Sync and restart). */
    var machine by mutableStateOf(machine)
        private set
    var phase by mutableStateOf<Phase>(if (restored) Phase.Restored else Phase.Idle)
        private set
    var planned by mutableStateOf<CodeServerPlanned?>(null)
        private set
    /** Goes up with each plan shown: a tap carries the version it was drawn from. */
    var version by mutableIntStateOf(0)
        private set
    /** What it shows changed under the person (a stale start, Check again): it says so, and is read again. */
    var changed by mutableStateOf(false)
        private set
    /** The command's top, then its end, have been on screen for this version. */
    var readTop by mutableStateOf(false)
        private set
    var readEnd by mutableStateOf(false)
        private set

    /** The host-key question the card is refused with now (unknown or changed key), else null. */
    val hostKeyQuestion: CodeHostKeyQuestion?
        get() = when (val refusal = (phase as? Phase.Refused)?.refusal) {
            is CodeServerRefusal.HostKeyUnknown -> refusal.question
            is CodeServerRefusal.HostKeyChanged -> refusal.question
            else -> null
        }

    private var laid: Pair<Int, Long>? = null
    private var busy = false
    /** The command's markers are inside the visible part now (geometry, whatever the version). */
    private var topVisible = false
    private var endVisible = false
    private var planning = false
    var keyEpochAtPlan = 0
        private set

    // Opening (plans once)

    /** The person opened the card: the machine is asked how the server would start (`SE_LSP_PLAN`), once per card. */
    suspend fun open() {
        if (phase != Phase.Idle) return
        plan(again = false)
    }

    /** Check again (the person's tap) on a restored or refused card: planned anew, shown as a new version. */
    suspend fun checkAgain() {
        if (phase is Phase.Restored || phase is Phase.Refused) plan(again = version > 0)
    }

    private suspend fun plan(again: Boolean) {
        if (planning) return
        planning = true
        try {
            phase = Phase.Planning
            forgetMarkers()
            keyEpochAtPlan = service.keyEpoch()
            val outcome = service.plan(server, machine)
            // Cancelled while the machine was asked (final review M1): it stays cancelled.
            if (phase != Phase.Planning) return
            when (outcome) {
                is CodeServerPlanOutcome.Planned -> show(outcome.planned, changed = again)
                is CodeServerPlanOutcome.Refused -> phase = Phase.Refused(outcome.refusal)
                CodeServerPlanOutcome.Closed -> phase = Phase.Declined
            }
        } finally {
            planning = false
        }
    }

    private fun show(planned: CodeServerPlanned, changed: Boolean) {
        this.planned = planned
        version += 1
        this.changed = changed
        // Read again: only what is on screen from here on counts (a command wholly on screen now counts at once; the
        // one-second wait after layout still applies).
        readTop = topVisible
        readEnd = topVisible && endVisible
        phase = Phase.Ready
    }

    // The gates

    /** What the last plan's command reported says nothing about the next plan's command: it reports anew. */
    private fun forgetMarkers() {
        topVisible = false
        endVisible = false
    }

    /** The card view laid out [version] (the first report of a version starts its wait). */
    fun laidOut(version: Int) {
        if (laid?.first == version) return
        laid = version to now()
    }

    /** [version] has been on screen for at least [armDelayMs]. */
    fun armed(version: Int): Boolean {
        val laid = laid ?: return false
        return laid.first == version && now() - laid.second >= armDelayMs
    }

    /** The command's top or end came on screen while [version] showed: top first, then the end, counts as read. */
    fun commandSeen(top: Boolean, end: Boolean, version: Int) {
        if (version != this.version || phase != Phase.Ready) return
        if (top && !readTop) readTop = true
        if (end && readTop && !readEnd) readEnd = true
    }

    /**
     * The command's edges as they are on screen now (null: no change for it). The end counts once it is on screen at or
     * after the moment the top has been: a command that fits counts whichever edge reports first, and an end seen only
     * before the top ever was does not.
     */
    fun commandVisibility(top: Boolean? = null, end: Boolean? = null, version: Int) {
        if (end != null) endVisible = end
        if (top != null) topVisible = top
        if (version != this.version || phase != Phase.Ready) return
        if (top == true && !readTop) readTop = true
        if (readTop && endVisible && !readEnd) readEnd = true
    }

    /** The button would act for [version] now. */
    fun canStart(version: Int): Boolean =
        phase == Phase.Ready && version == this.version && readEnd && armed(version) && !busy && !service.closed

    // The person's taps

    /** Start, or Sync and restart: does exactly what the card shows, once. */
    suspend fun start(version: Int) {
        if (!canStart(version)) return
        val planned = planned ?: return
        busy = true
        try {
            phase = Phase.Starting
            // The machine changed since the card was made: nothing starts.
            if (!service.unchanged(machine)) { phase = Phase.Refused(CodeServerRefusal.MachineChanged); return }
            // A host key trusted or forgotten since the plan: what the card showed may no longer be what connects.
            if (service.keyEpoch() != keyEpochAtPlan) return replanAfterStale()
            val outcome = when (val p = purpose) {
                CodeServerStartCard.Purpose.Start -> service.start(server, machine, planned.plan, keyEpochAtPlan)
                is Purpose.SyncRestart -> service.syncRestart(p.client, server, machine, planned.plan, keyEpochAtPlan)
            }
            when (outcome) {
                is CodeServerStartOutcome.Started -> phase = Phase.Started(outcome.client)
                CodeServerStartOutcome.Stale -> {
                    // After a stale Sync and restart its old server has stopped: what is left to offer is a plain start,
                    // on the machine chosen for the language now.
                    if (purpose is Purpose.SyncRestart) {
                        purpose = Purpose.Start
                        language?.let(service::machine)?.let { machine = it }
                    }
                    replanAfterStale()
                }
                is CodeServerStartOutcome.Refused -> phase = Phase.Refused(outcome.refusal)
                CodeServerStartOutcome.Closed -> phase = Phase.Declined
            }
        } finally {
            busy = false
        }
    }

    /** The plan no longer matched: asked again, shown again (a new version, read again, re-armed); nothing starts. */
    private suspend fun replanAfterStale() {
        phase = Phase.Planning
        forgetMarkers()
        keyEpochAtPlan = service.keyEpoch()
        val outcome = service.plan(server, machine)
        if (phase != Phase.Planning) return
        when (outcome) {
            is CodeServerPlanOutcome.Planned -> show(outcome.planned, changed = true)
            is CodeServerPlanOutcome.Refused -> phase = Phase.Refused(outcome.refusal)
            CodeServerPlanOutcome.Closed -> phase = Phase.Declined
        }
    }

    /** Cancel: nothing happens (a working tap finishes first). */
    fun decline() {
        if (phase == Phase.Starting) return
        phase = Phase.Declined
    }

    override fun toString(): String = "CodeServerStartCard($id)"
}

/**
 * The start card as drawn: the whole command first (exact text, never cut, hidden characters as escapes, left to right),
 * then who and where, a plain warning, What can run, then Cancel and the action. The plan's text is the machine's: never
 * a link or markup. [checkKey] opens Phase 4's host-key sheet for a refusal about the machine's key.
 */
@Composable
fun CodeServerStartCardView(card: CodeServerStartCard, transcript: Boolean = false, checkKey: (CodeHostKeyQuestion) -> Unit = {}) {
    // Opening the card plans it (once; a restored card stays inert): on the service's tap scope, so a sheet closing
    // mid-plan never leaves the card half-planned. In a conversation (Phase 5 Task 10, raised by a tool's needsServer)
    // nothing is planned when it appears: only the person's Show how it would start plans it.
    if (!transcript) LaunchedEffect(card) { card.service.taps.launch { card.open() } }
    val ready = card.phase == CodeServerStartCard.Phase.Ready
    Column(Modifier.codeCardSurface(accent = ready).testTag("code.server.card"),
        verticalArrangement = Arrangement.spacedBy(10.dp)) {
        Row(verticalAlignment = Alignment.Top) {
            Icon(Icons.Outlined.Dns, null, Modifier.size(SenkoIconSize.control).padding(top = 2.dp), tint = MaterialTheme.colorScheme.primary)
            Spacer(Modifier.width(8.dp))
            val machine = CodeVisibleText.plain(card.machine.name)
            Text(stringResource(if (card.purpose is CodeServerStartCard.Purpose.Start) R.string.code_server_card_start_title
                else R.string.code_server_card_sync_title, card.serverName, machine),
                Modifier.semantics { heading() }.testTag("code.server.card.title"), style = MaterialTheme.typography.titleSmall,
                color = MaterialTheme.colorScheme.onSurface)
        }
        if (transcript && card.phase == CodeServerStartCard.Phase.Idle) CodeCardButtonRow {
            CodeServerButton(CodeServerAction.CANCEL) { card.decline() }
            CodeServerButton(CodeServerAction.REVIEW, primary = true) { card.service.taps.launch { card.open() } }
        } else when (val phase = card.phase) {
            CodeServerStartCard.Phase.Idle, CodeServerStartCard.Phase.Planning -> {
                Row(Modifier.testTag("code.server.card.planning"), verticalAlignment = Alignment.CenterVertically) {
                    SenkoSpinner(size = SenkoControl.Spinner.small)
                    Spacer(Modifier.width(SenkoSpace.s8))
                    Text(stringResource(R.string.code_server_card_planning, CodeVisibleText.plain(card.machine.name)),
                        style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
                }
                CodeCardButtonRow { CodeServerButton(CodeServerAction.CANCEL) { card.decline() } }
            }
            CodeServerStartCard.Phase.Ready -> card.planned?.let { ReadyContent(card, it) }
            CodeServerStartCard.Phase.Starting -> Row(Modifier.testTag("code.server.card.starting"), verticalAlignment = Alignment.CenterVertically) {
                SenkoSpinner(size = SenkoControl.Spinner.small)
                Spacer(Modifier.width(SenkoSpace.s8))
                Text(stringResource(R.string.code_server_card_starting), style = MaterialTheme.typography.bodySmall,
                    color = MaterialTheme.colorScheme.onSurfaceVariant)
            }
            is CodeServerStartCard.Phase.Started -> StateLine(stringResource(R.string.code_server_card_started), "code.server.card.started", started = true)
            is CodeServerStartCard.Phase.Refused -> Refused(card, phase.refusal, checkKey)
            CodeServerStartCard.Phase.Restored -> {
                StateLine(stringResource(R.string.code_action_restored), "code.server.card.restored", started = false)
                CodeCardButtonRow {
                    CodeServerButton(CodeServerAction.CANCEL) { card.decline() }
                    CodeServerButton(CodeServerAction.CHECK_AGAIN, primary = true) { card.service.taps.launch { card.checkAgain() } }
                }
            }
            CodeServerStartCard.Phase.Declined -> Unit
        }
    }
}

@Composable
private fun ReadyContent(card: CodeServerStartCard, planned: CodeServerPlanned) {
    val version = card.version
    // Re-armed for each version: the button turns on only [armDelayMs] after this content was first laid out.
    var armTick by remember { mutableIntStateOf(0) }
    LaunchedEffect(version) {
        card.laidOut(version)
        delay(card.armDelayMs + 50)
        armTick += 1
    }
    var showPath by remember(version) { mutableStateOf(false) }
    var whatCanRun by remember(version) { mutableStateOf(false) }
    if (card.changed) {
        Row(Modifier.fillMaxWidth().background(MaterialTheme.colorScheme.primary.copy(alpha = 0.10f), RoundedCornerShape(SenkoRadius.sm)).padding(SenkoSpace.s8)
            .semantics(mergeDescendants = true) {}.testTag("code.server.card.changed"), verticalAlignment = Alignment.Top) {
            Icon(Icons.Outlined.Update, null, Modifier.size(SenkoIconSize.inline).padding(top = 1.dp), tint = MaterialTheme.colorScheme.primary)
            Spacer(Modifier.width(6.dp))
            Text(stringResource(R.string.code_server_card_changed), style = MaterialTheme.typography.bodySmall,
                color = MaterialTheme.colorScheme.onSurface)
        }
    }
    // While the button is off: the hint, above the command, where the person starts reading.
    if (!card.readEnd) {
        Row(Modifier.testTag("code.server.card.more"), verticalAlignment = Alignment.CenterVertically) {
            Icon(Icons.Outlined.SwipeVertical, null, Modifier.size(SenkoIconSize.inline), tint = MaterialTheme.colorScheme.primary)
            Spacer(Modifier.width(6.dp))
            Text(stringResource(R.string.code_action_scroll_hint), style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurface)
        }
    }
    // The command first: it is what runs, and what must be read to the end.
    Column(Modifier.fillMaxWidth().background(MaterialTheme.colorScheme.surfaceContainerHigh, RoundedCornerShape(SenkoRadius.sm)).padding(SenkoSpace.s10),
        verticalArrangement = Arrangement.spacedBy(SenkoSpace.s6)) {
        Label(stringResource(R.string.code_run_command))
        CodeServerExactText(planned.plan.command, "code.server.card.command",
            Modifier.onGloballyPositioned { c ->
                val (top, end) = edgesOnScreen(c) ?: (false to false)
                card.commandVisibility(top = top, end = end, version = version)
            })
        Label(stringResource(R.string.code_machines_machine))
        Text(CodeVisibleText.plain(planned.plan.machineName), Modifier.testTag("code.server.card.machine"),
            style = MaterialTheme.typography.bodyMedium, color = MaterialTheme.colorScheme.onSurface)
        CodeServerExactText(planned.plan.destination, "code.server.card.destination")
        Label(stringResource(R.string.code_server_card_folder))
        CodeServerExactText(planned.plan.mirror, "code.server.card.mirror")
        Label(stringResource(R.string.code_server_card_program))
        CodeServerExactText(planned.plan.program, "code.server.card.program")
    }
    Text(CodeServerMessages.warning(card.purpose, card.serverName, card.machine.name), Modifier.testTag("code.server.card.warning"),
        style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurface)
    // A disclosure: an action chip with the ▾ or ▴ of its state.
    SenkoChip(stringResource(R.string.code_server_card_what_can_run), Icons.Outlined.Info, selected = null, onClick = { whatCanRun = !whatCanRun },
        modifier = Modifier.testTag("code.server.card.whatCanRun"), trailing = if (whatCanRun) Icons.Outlined.ExpandLess else Icons.Outlined.ExpandMore)
    if (whatCanRun) {
        Column(Modifier.testTag("code.server.card.whatCanRun.list"), verticalArrangement = Arrangement.spacedBy(6.dp)) {
            for (line in CodeServerMessages.facts(planned.facts, planned.restartLimit)) {
                Text("•  $line", style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurface) // l10n-ok: a bullet and a localized line
            }
            SenkoChip(stringResource(if (showPath) R.string.code_server_card_hide_path else R.string.code_server_card_show_path),
                if (showPath) Icons.Outlined.VisibilityOff else Icons.Outlined.Visibility, selected = null, onClick = { showPath = !showPath },
                modifier = Modifier.testTag("code.server.card.showPath"))
            if (showPath) CodeServerExactText(planned.plan.searchPath, "code.server.card.path")
        }
    }
    val enabled = run { armTick; card.canStart(version) }
    CodeCardButtonRow {
        CodeServerButton(CodeServerAction.CANCEL) { card.decline() }
        CodeServerButton(if (card.purpose is CodeServerStartCard.Purpose.Start) CodeServerAction.START else CodeServerAction.SYNC_RESTART,
            primary = true, enabled = enabled) { card.service.taps.launch { card.start(version) } }
    }
}

@Composable
private fun Refused(card: CodeServerStartCard, refusal: CodeServerRefusal, checkKey: (CodeHostKeyQuestion) -> Unit) {
    Row(Modifier.semantics(mergeDescendants = true) {}.testTag("code.server.card.refused.${refusal.code}"), verticalAlignment = Alignment.Top) {
        Icon(Icons.Outlined.WarningAmber, null, Modifier.size(SenkoIconSize.inline).padding(top = 1.dp), tint = MaterialTheme.colorScheme.primary)
        Spacer(Modifier.width(6.dp))
        Text(CodeServerMessages.refusal(refusal, card.server, card.serverName, card.machine.name), style = MaterialTheme.typography.bodySmall,
            color = MaterialTheme.colorScheme.onSurface)
    }
    CodeCardButtonRow {
        CodeServerButton(CodeServerAction.CANCEL) { card.decline() }
        val question = when (refusal) {
            is CodeServerRefusal.HostKeyUnknown -> refusal.question
            is CodeServerRefusal.HostKeyChanged -> refusal.question
            else -> null
        }
        when {
            // A key refusal: ask the machine again (after the key was checked elsewhere, or trusted here), or check the key.
            question != null -> {
                CodeServerButton(CodeServerAction.CHECK_AGAIN) { card.service.taps.launch { card.checkAgain() } }
                CodeServerButton(CodeServerAction.CHECK_KEY, primary = true) { checkKey(question) }
            }
            refusal == CodeServerRefusal.MachineChanged -> Unit
            else -> CodeServerButton(CodeServerAction.CHECK_AGAIN, primary = true) { card.service.taps.launch { card.checkAgain() } }
        }
    }
}

@Composable
private fun Label(text: String) {
    Text(text, style = MaterialTheme.typography.labelMedium, color = MaterialTheme.colorScheme.onSurfaceVariant)
}

@Composable
private fun StateLine(text: String, tag: String, started: Boolean) {
    Row(Modifier.semantics(mergeDescendants = true) {}.testTag(tag), verticalAlignment = Alignment.CenterVertically) {
        Icon(if (started) Icons.Outlined.CheckCircle else Icons.Outlined.History, null, Modifier.size(SenkoIconSize.inline),
            tint = MaterialTheme.colorScheme.onSurfaceVariant)
        Spacer(Modifier.width(6.dp))
        Text(text, style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
    }
}

/**
 * The machine's text exactly: every character shown (hidden, bidi and control characters as escapes in ember, never
 * interpreted), monospace, left to right, wrapped and never cut, selectable for copying only. Nothing in it acts.
 */
@Composable
internal fun CodeServerExactText(value: String, tag: String, modifier: Modifier = Modifier) {
    CodeLeftToRight {
        androidx.compose.foundation.text.selection.SelectionContainer {
            Text(CodeVisibleText.annotated(value, MaterialTheme.colorScheme.primary),
                modifier.fillMaxWidth()
                    .background(MaterialTheme.colorScheme.background, RoundedCornerShape(SenkoRadius.sm))
                    .border(SenkoBorder.regular, MaterialTheme.colorScheme.outlineVariant, RoundedCornerShape(SenkoRadius.sm))
                    .padding(SenkoSpace.s8).testTag(tag),
                style = MaterialTheme.typography.bodySmall.copy(fontFamily = androidx.compose.ui.text.font.FontFamily.Monospace,
                    textDirection = androidx.compose.ui.text.style.TextDirection.Ltr,
                    hyphens = androidx.compose.ui.text.style.Hyphens.None),
                color = MaterialTheme.colorScheme.onSurface, softWrap = true)
        }
    }
}
