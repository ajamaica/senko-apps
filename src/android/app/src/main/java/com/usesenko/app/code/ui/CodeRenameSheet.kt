package com.usesenko.app.code.ui

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.Close
import androidx.compose.material.icons.outlined.Edit
import androidx.compose.material.icons.outlined.Refresh
import androidx.compose.material.icons.outlined.Visibility
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.HorizontalDivider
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
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.testTagsAsResourceId
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.input.KeyboardCapitalization
import androidx.compose.ui.text.style.TextDirection
import androidx.compose.ui.unit.dp
import com.usesenko.app.R
import com.usesenko.app.ui.components.SenkoField
import com.usesenko.app.code.core.CodeCommandID
import com.usesenko.app.code.core.CodeEditRefusal
import com.usesenko.app.code.core.CodeHeldEdit
import com.usesenko.app.code.core.CodeLanguageService
import com.usesenko.app.code.core.CodeLspAnswer
import com.usesenko.app.code.core.CodeLspKind
import com.usesenko.app.code.core.CodeLspRange
import com.usesenko.app.code.core.CodePos
import com.usesenko.app.code.core.CodePrepareRename
import com.usesenko.app.code.core.CodeTab
import com.usesenko.app.code.core.CodeUntrustedText
import com.usesenko.app.code.core.refusal
import com.usesenko.app.code.senko.cards.CodeLeftToRight
import com.usesenko.app.ui.components.SenkoCloseButton
import kotlinx.coroutines.launch

/**
 * Rename (Phase 5 Task 8c): F2, the selection menu, the palette. The sheet shows the current name, read from the buffer
 * (never from the server), and a field for the new name (the person's text). Preview asks the server for the rename at the
 * revision and caret the sheet opened on and shows the engine's preview of it whole; Rename applies exactly that preview by
 * its handle, once, only after the person has seen the list's end and a second has passed ([CodeEditPreviewGate]). Every
 * refusal says why; Try again asks anew. A server's placeholder is shown as plain text only. iOS twin: CodeRenameModel.
 */
class CodeRenameModel(
    private val workspace: CodeWorkspaceModel,
    private val service: CodeLanguageService,
    tab: CodeTab,
    pos: CodePos,
    val gate: CodeEditPreviewGate = CodeEditPreviewGate(),
) {
    sealed interface Phase {
        data object Asking : Phase
        data object Input : Phase
        data object Requesting : Phase
        data object Preview : Phase
        /** Said plainly; [retry]: Try again can help. */
        class Refused(val message: CodeSentence, val code: String, val retry: Boolean) : Phase
        data object Done : Phase
    }

    val tab: Long = tab.id
    val buffer: Long = tab.buffer
    var revision: Long = tab.revision
        private set
    var pos: CodePos = pos
        private set
    /** The name as the buffer has it (never the server's text). */
    var currentName by mutableStateOf("")
        private set
    /** The server's suggestion, plain (shown, never used by itself). */
    var placeholder by mutableStateOf<String?>(null)
        private set
    var phase by mutableStateOf<Phase>(Phase.Asking)
        private set
    /** The escapes' colour in the preview: the theme's primary, set by the sheet before it shows anything (unset, the text's own). */
    var escapes: Color = Color.Unspecified

    private var name by mutableStateOf("")

    /** The new name; another name than the previewed one drops the preview (a preview is for the name it was asked with). */
    var newName: String
        get() = name
        set(value) {
            if (value == name) return
            name = value
            if (phase == Phase.Preview || phase is Phase.Refused) {
                gate.clear()
                phase = Phase.Input
            }
        }

    /** The name can go to the server: not empty, not the current one. */
    val canPreview: Boolean get() = phase == Phase.Input && newName.isNotBlank() && newName != currentName

    /** The sheet opened: `prepareRename` gives the range (the name is read from the buffer there) and maybe a placeholder. */
    suspend fun prepare() {
        phase = Phase.Asking
        val answer = service.request(buffer, revision, pos, CodeLspKind.PrepareRename)
        if (workspace.closed) return
        if (workspace.tabs.firstOrNull { it.id == tab }?.revision != revision) return refuse(CodeSentence(R.string.code_rename_changed), "stale", true)
        var found: String? = null
        when {
            answer is CodeLspAnswer.Result && !answer.stale && answer.revision == revision -> when (val prepared = CodePrepareRename.of(answer.json)) {
                CodePrepareRename.Empty -> return refuse(CodeSentence(R.string.code_rename_nothing), "nothing", false)
                is CodePrepareRename.Range -> {
                    found = workspace.bufferText(tab, prepared.range)
                    placeholder = prepared.placeholder?.let { CodeUntrustedText.shown(it, CodeUntrustedText.ITEM_BYTES) }
                }
                CodePrepareRename.DefaultBehavior, null -> Unit
            }
            answer is CodeLspAnswer.Result || answer is CodeLspAnswer.NotCurrent -> return refuse(CodeSentence(R.string.code_rename_changed), "stale", true)
            // A server without prepareRename (or one that didn't answer it): the identifier at the caret.
            else -> Unit
        }
        val current = found ?: workspace.identifier(tab, pos)
        if (current.isNullOrEmpty()) return refuse(CodeSentence(R.string.code_rename_put_caret), "nothing", false)
        currentName = current
        if (name.isEmpty()) name = current
        phase = Phase.Input
    }

    /** Preview: the server's rename to [newName] at the sheet's revision and caret, then the engine's preview of it. */
    suspend fun requestPreview() {
        if (!canPreview) return
        val asked = newName
        phase = Phase.Requesting
        gate.clear()
        val answer = service.request(buffer, revision, pos, CodeLspKind.Rename(asked))
        if (workspace.closed || phase != Phase.Requesting || newName != asked) return
        when {
            answer is CodeLspAnswer.Result && !answer.stale && answer.revision == revision -> {
                if (answer.json is kotlinx.serialization.json.JsonNull) return refuse(CodeSentence(R.string.code_rename_none_found), "nothing", false)
                when (val held = CodeHeldEdit.of(answer.json)) {
                    is CodeHeldEdit.Edit -> {
                        val preview = workspace.previewServerEdit(held.handle)
                        val read = preview.getOrNull()
                        if (read == null) {
                            val refusal = preview.refusal ?: CodeEditRefusal("failed")
                            if (refusal == CodeEditRefusal.CLOSED) return
                            return refuse(refusal.message(workspace.closedPaths(refusal.paths)), refusal.code, CodeEditRefusal.retries(refusal.code))
                        }
                        if (phase != Phase.Requesting || !gate.show(read, escapes) || phase != Phase.Requesting || newName != asked) return
                        phase = Phase.Preview
                    }
                    is CodeHeldEdit.Unavailable -> refuse(CodeEditRefusal(held.code).message(), held.code, false)
                    null -> refuse(CodeEditRefusal("badEdit").message(), "badEdit", false)
                }
            }
            answer is CodeLspAnswer.Result || answer is CodeLspAnswer.NotCurrent -> refuse(CodeSentence(R.string.code_rename_changed), "stale", true)
            answer == CodeLspAnswer.Refused("noServer") && !service.serving(workspace.tabs.firstOrNull { it.id == tab }?.language ?: "") ->
                refuse(CodeEditRefusal("noServer").message(), "noServer", false)
            else -> refuse(CodeSentence(R.string.code_nav_no_answer), "failed", true)
        }
    }

    /**
     * The person's tap on Rename: applied on the workspace's scope, never the sheet's, so closing the sheet (Cancel, ✕, a
     * swipe, Back) while the engine applies never loses the answer: the workspace always takes it (`absorbApplied`).
     */
    fun applyTapped(version: Int) {
        workspace.scope.launch { apply(version) }
    }

    /** Rename: the preview shown, applied once by its handle. */
    suspend fun apply(version: Int) {
        if (phase != Phase.Preview) return
        val preview = gate.preview ?: return
        val applied = gate.apply(version) { workspace.applyServerEdit(preview, CodeCommandID.RENAME) { workspace.renaming === this } }
        if (applied) { phase = Phase.Done; return }
        (gate.phase as? CodeEditPreviewGate.Phase.Refused)?.refusal?.let { refusal ->
            refuse(refusal.message(workspace.closedPaths(refusal.paths)), refusal.code, CodeEditRefusal.retries(refusal.code))
        }
    }

    /** Try again: the sheet takes the tab's revision (and the caret, if it moved) now and asks anew. */
    suspend fun tryAgain() {
        val now = workspace.tabs.firstOrNull { it.id == tab } ?: return
        revision = now.revision
        now.selections.firstOrNull()?.head?.let { pos = it }
        prepare()
        if (phase == Phase.Input && canPreview) requestPreview()
    }

    private fun refuse(message: CodeSentence, code: String, retry: Boolean) {
        gate.shownOther()
        phase = Phase.Refused(message, code, retry)
    }

    override fun toString(): String = "CodeRenameModel($phase)"
}

/** F2, the selection menu, the palette: the rename sheet for the name at the caret (a running server only). */
fun CodeWorkspaceModel.startRename() {
    keepEditorState()
    val (tab, service, _) = requireServer(CodeCommandID.RENAME) ?: return
    val head = tab.selections.firstOrNull()?.head ?: return
    dismissPopups()
    dismissIntelligenceNotice()
    val model = CodeRenameModel(this, service, tab, head)
    renaming = model
    scope.launch { model.prepare() }
}

/** The text of [range] in the tab's buffer (one line only), or null. */
internal fun CodeWorkspaceModel.bufferText(tab: Long, range: CodeLspRange): String? {
    if (range.start.line != range.end.line) return null
    val line = caches[tab]?.wholeText(range.start.line) ?: return null
    val start = range.start.col
    val end = range.end.col
    if (start >= end || end > line.length) return null
    return line.substring(start, end)
}

/** The identifier (letters, digits, `_`) the caret is in or next to, from the buffer. */
internal fun CodeWorkspaceModel.identifier(tab: Long, pos: CodePos): String? {
    val line = caches[tab]?.wholeText(pos.line) ?: return null
    fun word(c: Char) = c == '_' || Character.isLetterOrDigit(c)
    var start = pos.col.coerceIn(0, line.length)
    var end = start
    while (start > 0 && word(line[start - 1])) start -= 1
    while (end < line.length && word(line[end])) end += 1
    return if (start < end) line.substring(start, end) else null
}

/** The rename sheet: the names, the field, the preview (one lazy list), and Cancel + Preview / Rename / Try again. `code.rename`. */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun CodeRenameSheet(rename: CodeRenameModel, onDismiss: () -> Unit) {
    val scope = rememberCoroutineScope()
    val context = LocalContext.current
    val primary = MaterialTheme.colorScheme.primary
    SideEffect { rename.escapes = primary }
    val list = rememberLazyListState()
    var armTick by remember { mutableIntStateOf(0) }
    LaunchedEffect(rename.phase) { if (rename.phase == CodeRenameModel.Phase.Done) onDismiss() }
    CodeEditPreviewWatch(rename.gate, list) { armTick += 1 }
    ModalBottomSheet(onDismissRequest = onDismiss, sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true),
        containerColor = MaterialTheme.colorScheme.background) {
        Column(Modifier.fillMaxWidth().imePadding().semantics { testTagsAsResourceId = true }.testTag("code.rename")) {
            CodeSheetHeader(stringResource(R.string.code_rename_title), "code.rename.close", onDismiss)
            val phase = rename.phase
            LazyColumn(Modifier.weight(1f, fill = false).fillMaxWidth(), state = list) {
                if (phase == CodeRenameModel.Phase.Asking) {
                    item { CodeEditProgress(stringResource(R.string.code_edit_asking), "code.rename.asking") }
                } else if (rename.currentName.isNotEmpty()) {
                    item {
                        Column(Modifier.fillMaxWidth().padding(horizontal = 20.dp, vertical = 4.dp), verticalArrangement = Arrangement.spacedBy(6.dp)) {
                            Label(stringResource(R.string.code_rename_current))
                            CodeServerExactText(rename.currentName, "code.rename.current")
                            val placeholder = rename.placeholder
                            if (placeholder != null && placeholder != rename.currentName) {
                                Label(stringResource(R.string.code_rename_suggests))
                                Text(placeholder, Modifier.testTag("code.rename.placeholder"),
                                    style = MaterialTheme.typography.bodySmall.copy(fontFamily = FontFamily.Monospace, textDirection = TextDirection.Ltr),
                                    color = MaterialTheme.colorScheme.onSurfaceVariant)
                            }
                            Label(stringResource(R.string.code_rename_new))
                            CodeLeftToRight {
                                SenkoField(stringResource(R.string.code_rename_new), rename.newName, { rename.newName = it }, showsLabel = false,
                                    testTag = "code.rename.field", singleLine = true,
                                    textStyle = MaterialTheme.typography.bodyLarge.copy(fontFamily = FontFamily.Monospace, textDirection = TextDirection.Ltr),
                                    enabled = phase != CodeRenameModel.Phase.Requesting && rename.gate.phase != CodeEditPreviewGate.Phase.Applying,
                                    keyboardOptions = KeyboardOptions(capitalization = KeyboardCapitalization.None, autoCorrectEnabled = false,
                                        imeAction = ImeAction.Go),
                                    keyboardActions = KeyboardActions(onGo = { scope.launch { rename.requestPreview() } }))
                            }
                        }
                    }
                }
                when (phase) {
                    CodeRenameModel.Phase.Requesting -> item { CodeEditProgress(stringResource(R.string.code_edit_asking), "code.rename.requesting") }
                    CodeRenameModel.Phase.Preview -> {
                        val preview = rename.gate.preview
                        if (preview != null) codeEditPreviewItems(rename.gate, preview, armTick)
                        else if (rename.gate.phase == CodeEditPreviewGate.Phase.Applying) item {
                            CodeEditProgress(stringResource(R.string.code_rename_renaming), "code.rename.applying")
                        }
                    }
                    is CodeRenameModel.Phase.Refused -> item { CodeEditRefusalView(phase.message.resolve(context), phase.code) }
                    else -> Unit
                }
            }
            CodeEditHoldLine(rename.gate, armTick)
            HorizontalDivider(color = MaterialTheme.colorScheme.outlineVariant)
            Row(Modifier.fillMaxWidth().navigationBarsPadding().padding(horizontal = 16.dp, vertical = 10.dp),
                horizontalArrangement = Arrangement.spacedBy(10.dp, Alignment.End)) {
                @Suppress("UNUSED_EXPRESSION") armTick
                CodeEditButton(R.string.code_cancel, Icons.Outlined.Close, "code.rename.cancel", onClick = onDismiss)
                when (phase) {
                    CodeRenameModel.Phase.Input, CodeRenameModel.Phase.Requesting ->
                        CodeEditButton(R.string.code_edit_preview, Icons.Outlined.Visibility, "code.rename.preview", primary = true, enabled = rename.canPreview) {
                            scope.launch { rename.requestPreview() }
                        }
                    CodeRenameModel.Phase.Preview -> {
                        val version = rename.gate.version
                        CodeEditButton(R.string.code_rename, Icons.Outlined.Edit, "code.rename.apply", primary = true,
                            enabled = rename.gate.canApply(version)) { rename.applyTapped(version) }
                    }
                    is CodeRenameModel.Phase.Refused -> if (phase.retry) {
                        CodeEditButton(R.string.code_try_again, Icons.Outlined.Refresh, "code.rename.tryAgain", primary = true) {
                            scope.launch { rename.tryAgain() }
                        }
                    }
                    else -> Unit
                }
            }
        }
    }
}

@Composable
private fun Label(text: String) {
    Text(text, style = MaterialTheme.typography.labelMedium, color = MaterialTheme.colorScheme.onSurfaceVariant)
}

/** A sheet's title and ✕ (the shared close button, with its description). */
@Composable
fun CodeSheetHeader(title: String, closeTag: String, onClose: () -> Unit) {
    Row(Modifier.fillMaxWidth().padding(start = 20.dp, end = 8.dp), verticalAlignment = Alignment.CenterVertically) {
        Text(title, Modifier.weight(1f), style = MaterialTheme.typography.titleLarge)
        SenkoCloseButton(onClose, Modifier.testTag(closeTag))
    }
}
