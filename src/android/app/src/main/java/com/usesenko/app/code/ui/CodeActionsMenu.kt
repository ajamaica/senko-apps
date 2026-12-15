package com.usesenko.app.code.ui

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.Block
import androidx.compose.material.icons.outlined.Check
import androidx.compose.material.icons.outlined.Close
import androidx.compose.material.icons.outlined.Info
import androidx.compose.material.icons.outlined.Lightbulb
import androidx.compose.material.icons.outlined.Refresh
import androidx.compose.material.icons.outlined.StarOutline
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.ModalBottomSheet
import androidx.compose.material3.Text
import androidx.compose.material3.rememberModalBottomSheetState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.SideEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.testTagsAsResourceId
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.style.TextDirection
import androidx.compose.ui.unit.dp
import com.usesenko.app.R
import com.usesenko.app.ui.theme.SenkoSpace
import com.usesenko.app.ui.components.senkoCard
import com.usesenko.app.code.core.CodeCodeAction
import com.usesenko.app.code.core.CodeCommandID
import com.usesenko.app.code.core.CodeEditRefusal
import com.usesenko.app.code.core.CodeLanguageService
import com.usesenko.app.code.core.CodeLspAnswer
import com.usesenko.app.code.core.CodeLspKind
import com.usesenko.app.code.core.CodePos
import com.usesenko.app.code.core.CodeSel
import com.usesenko.app.code.core.CodeTab
import com.usesenko.app.code.core.CodeUntrustedText
import com.usesenko.app.code.core.refusal
import com.usesenko.app.code.senko.cards.CodeVisibleText
import kotlinx.coroutines.launch
import com.usesenko.app.ui.theme.SenkoIconSize

/**
 * Code actions (Ctrl+., the lightbulb, the selection menu, the palette) and Organize imports (Alt+Shift+O, the palette),
 * Phase 5 Task 9c: the server's actions at the selection (or the lightbulb's line), listed with the ones Code can't run
 * disabled and their reason in plain words (an action that would only run a server command is one: Code never runs those,
 * there is no "run anyway"). Choosing one previews its edit whole and applies it through the same gate as rename. Results
 * are used only for the tab and revision they were asked at. iOS twin: Code/UI/CodeActionsMenu.swift.
 */
class CodeActionsModel(
    private val workspace: CodeWorkspaceModel,
    private val service: CodeLanguageService,
    tab: CodeTab,
    val organize: Boolean,
    /** The range asked for: the selection, or the lightbulb's line (the same range its own ask used). */
    range: CodeSel,
    /** [range] is the lightbulb's line (Try again asks that line again, not the selection). */
    private val lineOnly: Boolean = false,
    val gate: CodeEditPreviewGate = CodeEditPreviewGate(),
) {
    sealed interface Phase {
        data object Loading : Phase
        class List(val actions: kotlin.collections.List<CodeCodeAction>) : Phase
        /** Resolving or previewing the chosen action. */
        class Working(val action: CodeCodeAction) : Phase
        class Preview(val action: CodeCodeAction) : Phase
        class Refused(val message: CodeSentence, val code: String, val retry: Boolean) : Phase
        data object Done : Phase
    }

    val tab: Long = tab.id
    val buffer: Long = tab.buffer
    var revision: Long = tab.revision
        private set
    var range: CodeSel = range
        private set
    var phase by mutableStateOf<Phase>(Phase.Loading)
        private set
    /** The escapes' colour: the theme's primary, set by the sheet before it shows anything (unset, the text's own). */
    var escapes: Color = Color.Unspecified
    private val serverName = service.row(tab.language)?.let { CodeVisibleText.plain(it.displayName) } ?: ""

    val command: CodeCommandID get() = if (organize) CodeCommandID.ORGANIZE_IMPORTS else CodeCommandID.CODE_ACTIONS

    /** Asks the server for its actions at the range (or, for Organize imports, the file's). */
    suspend fun load() {
        phase = Phase.Loading
        gate.clear()
        val kind = if (organize) CodeLspKind.OrganizeImports else CodeLspKind.CodeActions(range.end)
        val answer = service.request(buffer, revision, range.start, kind)
        if (workspace.closed) return
        when {
            answer is CodeLspAnswer.Result && !answer.stale && answer.revision == revision -> {
                if (workspace.tabs.firstOrNull { it.id == tab }?.revision != revision) return changed()
                val actions = CodeCodeAction.list(answer.json) ?: return refuse(CodeEditRefusal("badEdit").message(), "badEdit", false)
                phase = Phase.List(CodeCodeAction.ordered(actions))
            }
            answer is CodeLspAnswer.Result || answer is CodeLspAnswer.NotCurrent -> changed()
            answer == CodeLspAnswer.Refused("noServer") && service.serving(language()) ->
                refuse(CodeSentence(R.string.code_nav_not_supported, serverName), "notSupported", false)
            answer == CodeLspAnswer.Refused("noServer") -> refuse(CodeEditRefusal("noServer").message(), "noServer", false)
            else -> refuse(CodeSentence(R.string.code_nav_no_answer), "failed", true)
        }
    }

    private fun language() = workspace.tabs.firstOrNull { it.id == tab }?.language ?: ""

    /** The person chose [action]: resolved first if the server resolves actions, then its edit previewed whole. */
    suspend fun choose(action: CodeCodeAction) {
        if (!action.choosable || phase !is Phase.List) return
        val working = Phase.Working(action)
        phase = working
        var chosen = action
        val handle = chosen.action
        if (chosen.edit == null && handle != null) {
            val answer = service.request(buffer, revision, range.start, CodeLspKind.CodeActionResolve(handle))
            if (workspace.closed || phase !== working) return
            chosen = when {
                answer is CodeLspAnswer.Result && !answer.stale && answer.revision == revision ->
                    CodeCodeAction.of(answer.json) ?: return refuse(codeActionReason("noEdit"), "noEdit", false)
                answer is CodeLspAnswer.Result || answer is CodeLspAnswer.NotCurrent -> return changed()
                else -> return refuse(CodeSentence(R.string.code_nav_no_answer), "failed", true)
            }
        }
        val edit = chosen.edit
        if (edit == null || chosen.unavailable != null || chosen.disabled != null) {
            // A resolved action that only runs a command (or offers nothing) is refused with its reason: never run.
            return refuse(chosen.reason() ?: codeActionReason("noEdit"), chosen.unavailable ?: "noEdit", false)
        }
        val preview = workspace.previewServerEdit(edit)
        val read = preview.getOrNull()
        if (read == null) {
            val refusal = preview.refusal ?: CodeEditRefusal("failed")
            if (refusal == CodeEditRefusal.CLOSED) return
            return refuse(refusal.message(workspace.closedPaths(refusal.paths)), refusal.code, CodeEditRefusal.retries(refusal.code))
        }
        if (phase !== working || !gate.show(read, escapes) || phase !== working) return
        phase = Phase.Preview(chosen)
    }

    /** The person's tap on Apply: on the workspace's scope (a closed sheet never loses the engine's answer). */
    fun applyTapped(version: Int) {
        workspace.scope.launch { apply(version) }
    }

    /** Apply: the preview shown, once, by its handle. */
    suspend fun apply(version: Int) {
        if (phase !is Phase.Preview) return
        val preview = gate.preview ?: return
        if (gate.apply(version) { workspace.applyServerEdit(preview, CodeCommandID.CODE_ACTIONS) { workspace.codeActions === this } }) { phase = Phase.Done; return }
        (gate.phase as? CodeEditPreviewGate.Phase.Refused)?.refusal?.let { refusal ->
            refuse(refusal.message(workspace.closedPaths(refusal.paths)), refusal.code, CodeEditRefusal.retries(refusal.code))
        }
    }

    /** Try again: the actions asked anew at the tab's revision and selection (or the same line) now. */
    suspend fun tryAgain() {
        val now = workspace.tabs.firstOrNull { it.id == tab } ?: return
        revision = now.revision
        if (!lineOnly) now.selections.firstOrNull()?.let { range = it }
        load()
    }

    private fun changed() = refuse(CodeSentence(R.string.code_actions_changed), "stale", true)

    private fun refuse(message: CodeSentence, code: String, retry: Boolean) {
        gate.shownOther()
        phase = Phase.Refused(message, code, retry)
    }

    override fun toString(): String = "CodeActionsModel($phase)"
}

/**
 * Ctrl+., the selection menu, the palette ([range] null: the selection) and the lightbulb ([range]: its line, exactly as
 * its own ask): the server's actions there. Organize imports: the same list for `source.organizeImports`.
 */
fun CodeWorkspaceModel.startCodeActions(organize: Boolean = false, range: CodeSel? = null) {
    keepEditorState()
    val (tab, service, _) = requireServer(if (organize) CodeCommandID.ORGANIZE_IMPORTS else CodeCommandID.CODE_ACTIONS) ?: return
    dismissPopups()
    dismissIntelligenceNotice()
    val selection = range ?: tab.selections.firstOrNull() ?: CodeSel.caret(CodePos(0, 0))
    val model = CodeActionsModel(this, service, tab, organize, CodeSel(selection.start, selection.end), lineOnly = range != null)
    codeActions = model
    scope.launch { model.load() }
}

/** The code actions sheet: the list, then the chosen action's preview with Apply. `code.actions`. */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun CodeActionsSheet(actions: CodeActionsModel, onDismiss: () -> Unit) {
    val scope = rememberCoroutineScope()
    val context = LocalContext.current
    val primary = MaterialTheme.colorScheme.primary
    SideEffect { actions.escapes = primary }
    val list = rememberLazyListState()
    var armTick by remember { mutableIntStateOf(0) }
    LaunchedEffect(actions.phase) { if (actions.phase == CodeActionsModel.Phase.Done) onDismiss() }
    CodeEditPreviewWatch(actions.gate, list) { armTick += 1 }
    ModalBottomSheet(onDismissRequest = onDismiss, sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true),
        containerColor = MaterialTheme.colorScheme.background) {
        Column(Modifier.fillMaxWidth().semantics { testTagsAsResourceId = true }.testTag("code.actions")) {
            CodeSheetHeader(stringResource(CodeKeys.title(actions.command)), "code.actions.close", onDismiss)
            val phase = actions.phase
            LazyColumn(Modifier.weight(1f, fill = false).fillMaxWidth(), state = list) {
                when (phase) {
                    CodeActionsModel.Phase.Loading -> item { CodeEditProgress(stringResource(R.string.code_edit_asking), "code.actions.loading") }
                    is CodeActionsModel.Phase.List -> if (phase.actions.isEmpty()) item {
                        CodeEditNote(stringResource(R.string.code_actions_none), Icons.Outlined.Info, "code.actions.empty", quiet = true)
                    } else items(phase.actions.size) { index ->
                        ActionRow(phase.actions[index], index) { scope.launch { actions.choose(phase.actions[index]) } }
                    }
                    is CodeActionsModel.Phase.Working -> {
                        item { ChosenTitle(phase.action) }
                        item { CodeEditProgress(stringResource(R.string.code_edit_asking), "code.actions.working") }
                    }
                    is CodeActionsModel.Phase.Preview -> {
                        item { ChosenTitle(phase.action) }
                        if (phase.action.commandSkipped) item {
                            CodeEditNote(stringResource(R.string.code_actions_skipped), Icons.Outlined.Info, "code.actions.commandSkipped", quiet = true)
                        }
                        val preview = actions.gate.preview
                        if (preview != null) codeEditPreviewItems(actions.gate, preview, armTick)
                        else if (actions.gate.phase == CodeEditPreviewGate.Phase.Applying) item {
                            CodeEditProgress(stringResource(R.string.code_edit_applying), "code.actions.applying")
                        }
                    }
                    is CodeActionsModel.Phase.Refused -> item { CodeEditRefusalView(phase.message.resolve(context), phase.code) }
                    CodeActionsModel.Phase.Done -> Unit
                }
            }
            CodeEditHoldLine(actions.gate, armTick)
            HorizontalDivider(color = MaterialTheme.colorScheme.outlineVariant)
            Row(Modifier.fillMaxWidth().navigationBarsPadding().padding(horizontal = 16.dp, vertical = 10.dp),
                horizontalArrangement = Arrangement.spacedBy(10.dp, Alignment.End)) {
                @Suppress("UNUSED_EXPRESSION") armTick
                CodeEditButton(R.string.code_cancel, Icons.Outlined.Close, "code.actions.cancel", onClick = onDismiss)
                when (phase) {
                    is CodeActionsModel.Phase.Preview -> {
                        val version = actions.gate.version
                        CodeEditButton(R.string.code_git_apply, Icons.Outlined.Check, "code.actions.apply", primary = true,
                            enabled = actions.gate.canApply(version)) { actions.applyTapped(version) }
                    }
                    is CodeActionsModel.Phase.Refused -> if (phase.retry) {
                        CodeEditButton(R.string.code_try_again, Icons.Outlined.Refresh, "code.actions.tryAgain", primary = true) {
                            scope.launch { actions.tryAgain() }
                        }
                    }
                    else -> Unit
                }
            }
        }
    }
}

/** A row: choosable ones tap to preview; the others dimmed with their reason (never runnable). */
@Composable
private fun ActionRow(action: CodeCodeAction, index: Int, onChoose: () -> Unit) {
    val context = LocalContext.current
    val secondary = MaterialTheme.colorScheme.onSurfaceVariant
    Row(Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 4.dp).heightIn(min = 48.dp)
        .senkoCard()
        .clickable(enabled = action.choosable, role = Role.Button, onClick = onChoose)
        .padding(SenkoSpace.s10).semantics(mergeDescendants = true) {}.testTag("code.actions.row.$index"),
        horizontalArrangement = Arrangement.spacedBy(10.dp), verticalAlignment = Alignment.Top) {
        Icon(when {
            !action.choosable -> Icons.Outlined.Block
            action.isPreferred -> Icons.Outlined.StarOutline
            else -> Icons.Outlined.Lightbulb
        }, null, Modifier.size(SenkoIconSize.control), tint = if (action.choosable) MaterialTheme.colorScheme.primary else secondary)
        Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(3.dp)) {
            Text(CodeUntrustedText.shown(action.title, CodeUntrustedText.ITEM_BYTES), style = MaterialTheme.typography.titleSmall,
                color = if (action.choosable) MaterialTheme.colorScheme.onSurface else secondary)
            action.kind?.takeIf { it.isNotEmpty() }?.let { kind ->
                Text(CodeUntrustedText.shown(kind, CodeUntrustedText.SOURCE_BYTES),
                    style = MaterialTheme.typography.labelSmall.copy(fontFamily = FontFamily.Monospace, textDirection = TextDirection.Ltr), color = secondary)
            }
            val reason = action.reason()
            if (reason != null) Text(reason.resolve(context), Modifier.testTag("code.actions.reason.$index"), style = MaterialTheme.typography.bodySmall,
                color = secondary)
            else if (action.commandSkipped) Text(context.getString(R.string.code_actions_skipped), style = MaterialTheme.typography.bodySmall, color = secondary)
        }
    }
}

@Composable
private fun ChosenTitle(action: CodeCodeAction) {
    Row(Modifier.fillMaxWidth().padding(horizontal = 20.dp, vertical = 6.dp).testTag("code.actions.chosen"),
        horizontalArrangement = Arrangement.spacedBy(8.dp), verticalAlignment = Alignment.CenterVertically) {
        Icon(Icons.Outlined.Lightbulb, null, Modifier.size(SenkoIconSize.control), tint = MaterialTheme.colorScheme.primary)
        Text(CodeUntrustedText.shown(action.title, CodeUntrustedText.ITEM_BYTES), style = MaterialTheme.typography.titleMedium)
    }
}
