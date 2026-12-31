package com.usesenko.app.ui.chat

import android.util.Log
import androidx.lifecycle.viewModelScope
import com.usesenko.app.R
import com.usesenko.app.data.model.ThinkingLevel
import com.usesenko.app.offload.OffloadPermissionManager
import com.usesenko.app.sandbox.NativeOffloadServer
import com.usesenko.app.ui.chat.ChatViewModel.Companion.TAG
import com.usesenko.app.ui.chat.blocks.RichBlockActionPerformer
import com.usesenko.app.ui.chat.blocks.RichBlockActionRequest
import com.usesenko.app.ui.chat.blocks.RichBlockActionResult
import com.usesenko.app.ui.chat.blocks.RichBlockPermissions
import com.usesenko.app.ui.chat.engine.send.SlashInput
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

// What the "/" menu's rows do, the thinking-level picker, the system notice
// rows, and the bridge between a rich card's buttons and the chat.

// ── Slash commands ──────────────────────────────────────────────────────

/**
 * Runs [cmd] from the slash menu and returns the composer's new text. A
 * skill row only fills the composer; an action row runs and gives back the
 * text the menu saved. [currentInput] is not read.
 */
fun ChatViewModel.executeSlashCommand(cmd: SlashCommand, currentInput: String = ""): String {
    val saved = savedInputBeforeSlash
    savedInputBeforeSlash = null
    _showSlashMenu.value = false
    _slashMenuSelectedIndex.value = -1

    if (cmd.isSkill) {
        val fill = SlashInput.skillFill(cmd.title)
        if (saved == null) return fill
        _pendingCaret.value = fill.length
        return fill + saved
    }

    when (cmd.id) {
        "clear" -> _clearChatConfirmRequested.value = true
        "compact" -> compactAll()
        "memory" -> toggleMemoryWrites()
        "thinking" -> toggleThinking()
        else -> Log.i(TAG, "slash: nothing to run for '${cmd.id}'")
    }
    if (saved == null) return ""
    _pendingCaret.value = saved.length
    return saved
}

/** Runs [text] as a built-in command when it is exactly `/<title>`. True when it ran. */
fun ChatViewModel.tryExecuteInputAsSlashCommand(text: String): Boolean {
    val cmd = SlashInput.commandFor(text, availableSlashCommands) ?: return false
    executeSlashCommand(cmd)
    return true
}

/** Sets the thinking level, no higher than the model allows, and saves it on the session. */
fun ChatViewModel.setThinkingLevel(level: ThinkingLevel) {
    if (!currentModelSupportsReasoning) return
    val next = SlashInput.capped(level, currentModelMaxThinkingLevel)
    if (next == _thinkingLevel.value) return
    _thinkingLevel.value = next
    saveThinkingOverride(next)
}

private fun ChatViewModel.toggleMemoryWrites() {
    val enabled = !_memoryEnabled.value
    _memoryEnabled.value = enabled
    val notice = if (enabled) R.string.chat_slash_memory_writes_enabled else R.string.chat_slash_memory_writes_disabled
    appendSystemInfo(context.getString(notice), iconKind = "memory")
    viewModelScope.launch {
        val sid = ensureSession()
        chatRepository.dao.updateMemoryEnabled(sid, if (enabled) 1 else 0)
    }
}

private fun ChatViewModel.toggleThinking() {
    if (!currentModelSupportsReasoning) {
        appendSystemInfo(context.getString(R.string.chat_slash_thinking_unsupported), iconKind = "thinking")
        return
    }
    val next = SlashInput.toggled(_thinkingLevel.value)
    _thinkingLevel.value = next
    saveThinkingOverride(next)
    appendSystemInfo(
        context.getString(R.string.chat_slash_thinking_set, next.localizedName(context).lowercase()),
        iconKind = "thinking",
    )
}

private fun ChatViewModel.saveThinkingOverride(level: ThinkingLevel) {
    viewModelScope.launch {
        val sid = ensureSession()
        chatRepository.dao.updateThinkingOverride(sid, level.name)
    }
}

// ── System notices ──────────────────────────────────────────────────────

/**
 * Adds a notice row (not stored): one info block holding [text], drawn with
 * the [iconKind] icon; [payload] is extra detail the row can show.
 */
internal fun ChatViewModel.appendSystemInfo(text: String, iconKind: String, payload: String? = null) {
    val rowId = "sysinfo_${System.currentTimeMillis()}"
    val block = AssistantBlock(
        id = "sysinfo_${System.currentTimeMillis()}",
        kind = "info",
        content = text,
        toolName = iconKind,
        toolArgs = payload ?: "",
    )
    _messages.update { it + ChatMessage(id = rowId, role = "system", content = "", toolBlocks = listOf(block)) }
}

// ── Card actions ────────────────────────────────────────────────────────

/** True for a message that was loaded from the store when the chat opened. */
fun ChatViewModel.isHistoryMessage(messageId: String): Boolean = messageId in historicalMessageIds

/**
 * Performs a rich card's action in this chat. [openUrl] is the conversation's link handler and [openInBrowser] shows a
 * page in its Senko browser; both are null while the chat isn't on screen.
 */
suspend fun ChatViewModel.performRichBlockAction(
    request: RichBlockActionRequest,
    openUrl: ((String) -> Unit)?,
    openInBrowser: ((String) -> Unit)? = null,
): RichBlockActionResult {
    val performer = RichBlockActionPerformer(
        isStreaming = {
            _isStreaming.value || _editingMessageId.value != null || _isCompacting.value ||
                _showCompactBeforeSendPrompt.value || _attachments.value.isNotEmpty()
        },
        ownsMessage = { id -> _messages.value.any { it.id == id } },
        isLiveMessage = { id -> !isHistoryMessage(id) },
        sendPrompt = ::sendFromCard,
        openUrl = { url ->
            if (openUrl == null) {
                false
            } else {
                openUrl(url)
                true
            }
        },
        openInBrowser = { url ->
            if (openInBrowser == null) {
                false
            } else {
                openInBrowser(url)
                true
            }
        },
        isRegisteredOffload = NativeOffloadServer::isRegistered,
        checkPermission = { command ->
            RichBlockPermissions.check(command) { tool, title ->
                OffloadPermissionManager.checkPermission(tool, title, currentSessionId)
            }
        },
        execute = { argv ->
            val result = withContext(Dispatchers.IO) { NativeOffloadServer.dispatchInProcess(context, argv, currentSessionId) }
            result.exitCode to result.output
        },
        recordNote = { note -> pendingCardActionNotes += note },
    )
    return performer.perform(request)
}

/** A card's prompt goes out like a typed one, but the user's draft stays in the composer. */
private fun ChatViewModel.sendFromCard(text: String) {
    val draft = _inputText.value
    sendParkedForContext = false
    sendPersonMessage(text)
    if (!sendParkedForContext && _inputText.value != draft) _inputText.value = draft
}
