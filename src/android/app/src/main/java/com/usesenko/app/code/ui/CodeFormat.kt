package com.usesenko.app.code.ui

import com.usesenko.app.R
import com.usesenko.app.code.core.CodeCommandID
import com.usesenko.app.code.core.CodeEditRefusal
import com.usesenko.app.code.core.CodeHeldEdit
import com.usesenko.app.code.core.CodeIndent
import com.usesenko.app.code.core.CodeLspAnswer
import com.usesenko.app.code.core.CodeLspKind
import com.usesenko.app.code.core.refusal
import kotlinx.coroutines.launch
import kotlinx.serialization.json.JsonNull

/**
 * Format document (Alt+Shift+F, the selection menu, the palette), Phase 5 Task 9c: the one server edit applied without a
 * preview sheet, because it touches only the file in front of the person and is one undo step. The request carries the
 * file's own tab size and spaces; the answer goes through the same engine path as every other edit (preview by handle,
 * then apply by the preview's handle), and only if the preview covers exactly this one file, edited in place, with no
 * create, no rename and nothing unlisted, and the file is still the one in front of the person at the asked revision;
 * anything else is refused with a notice and nothing changes. Format on save is not built. iOS twin: Code/UI/CodeFormat.swift.
 */
fun CodeWorkspaceModel.formatDocument() {
    if (formatting) return
    keepEditorState()
    val (tab, service, _) = requireServer(CodeCommandID.FORMAT_DOCUMENT) ?: return
    val head = tab.selections.firstOrNull()?.head ?: return
    dismissPopups()
    dismissIntelligenceNotice()
    formatting = true
    val (tabSize, spaces) = CodeIndent.settings(tab.language)
    val id = tab.id
    val revision = tab.revision
    val path = tab.path
    scope.launch {
        try {
            val answer = service.request(tab.buffer, revision, head, CodeLspKind.Format(tabSize, spaces))
            if (closed) return@launch
            // Only for the tab and revision it was asked at: a moved buffer drops it quietly.
            val now = tabs.firstOrNull { it.id == id } ?: return@launch
            if (now.revision != revision) return@launch
            val handle = when {
                answer is CodeLspAnswer.Result && !answer.stale && answer.revision == revision -> {
                    if (answer.json is JsonNull) return@launch formatNotice(CodeSentence(R.string.code_format_nothing))
                    when (val held = CodeHeldEdit.of(answer.json)) {
                        is CodeHeldEdit.Edit -> held.handle
                        is CodeHeldEdit.Unavailable -> return@launch formatNotice(CodeEditRefusal(held.code).message())
                        null -> return@launch formatNotice(CodeEditRefusal("badEdit").message())
                    }
                }
                answer is CodeLspAnswer.Result || answer is CodeLspAnswer.NotCurrent -> return@launch
                else -> {
                    requestProblem(CodeCommandID.FORMAT_DOCUMENT, answer, now)?.let { intelligenceNotice = it }
                    return@launch
                }
            }
            val previewed = previewServerEdit(handle)
            val preview = previewed.getOrNull()
            if (preview == null) {
                val refusal = previewed.refusal ?: CodeEditRefusal("failed")
                if (refusal != CodeEditRefusal.CLOSED) formatNotice(refusal.message(closedPaths(refusal.paths)))
                return@launch
            }
            // Exactly this file, edited in place, everything listed: anything else is not a format.
            if (!preview.isOnlyEdits(path)) return@launch formatNotice(CodeSentence(R.string.code_format_beyond))
            // Only the file in front of the person, still at the asked revision: a tab left meanwhile is not reformatted.
            if (activeTab != id || peekShown || tabs.firstOrNull { it.id == id }?.revision != revision) return@launch
            val applied = applyServerEdit(preview)
            val refusal = applied.refusal
            if (applied.isFailure && refusal != null && refusal != CodeEditRefusal.CLOSED) formatNotice(refusal.message(closedPaths(refusal.paths)))
        } finally {
            formatting = false
        }
    }
}

private fun CodeWorkspaceModel.formatNotice(message: CodeSentence) {
    intelligenceNotice = CodeIntelligenceNotice(CodeCommandID.FORMAT_DOCUMENT, message, offersServer = false)
}
