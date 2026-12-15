package com.usesenko.app.debug

import android.content.Context
import androidx.lifecycle.ViewModelProvider
import com.usesenko.app.SenkoApp
import com.usesenko.app.data.model.ThinkingLevel
import com.usesenko.app.ui.chat.ChatViewModel
import com.usesenko.app.ui.chat.ChatViewModelStore
import com.usesenko.app.ui.chat.InputAttachment
import com.usesenko.app.ui.chat.assistantMessageIdForToolBlock
import com.usesenko.app.ui.chat.addAttachment
import com.usesenko.app.ui.chat.cancelStream
import com.usesenko.app.ui.chat.compactBefore
import com.usesenko.app.ui.chat.rerunFromToolBlock
import com.usesenko.app.ui.chat.retryFromMessage
import com.usesenko.app.ui.chat.revertCompact
import com.usesenko.app.ui.chat.runCompactNow
import com.usesenko.app.ui.chat.selectEntry
import com.usesenko.app.ui.chat.sendMessage
import com.usesenko.app.ui.chat.setThinkingLevel
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.withContext
import kotlinx.coroutines.withTimeoutOrNull
import org.json.JSONArray
import org.json.JSONObject

/** Runs the same session-owned view models used by the UI and scheduled tasks. */
internal object HeadlessChatRunner {
    data class PromptResult(
        val status: String,
        val responseText: String?,
        val timedOut: Boolean,
        val deletedMessageCount: Int,
        val retriedMessageId: String?,
    )
    data class CompactResult(val status: String, val summary: String?, val timedOut: Boolean, val error: String?)

    private fun app(context: Context) = context.applicationContext as SenkoApp

    internal fun viewModel(context: Context, sessionId: String): ChatViewModel {
        val app = app(context)
        val factory = ChatViewModel.factory(sessionId, app.chatRepository, app.providerRepository, app,
            app.memoryRepository, app.skillRepository, app.mcpRepository)
        return ViewModelProvider(ChatViewModelStore.ownerFor(sessionId), factory)[ChatViewModel::class.java]
    }

    suspend fun ensureSession(context: Context, modelId: String? = null): String {
        val app = app(context)
        val chosen = modelId ?: app.providerRepository.config.value.modelEntries.firstOrNull()?.model?.id ?: "unknown"
        val session = app.chatRepository.createSession(chosen)
        app.chatRepository.dao.updateSource(session.id, "debug")
        return session.id
    }

    suspend fun applyModelOverride(context: Context, sessionId: String, modelEntryId: String?, modelGroupId: String?): String? {
        if (modelEntryId != null && modelGroupId != null) throw RPCException(-32602, "modelEntryId and modelGroupId are mutually exclusive")
        val app = app(context)
        val config = app.providerRepository.config.value
        if (modelEntryId != null) {
            val entry = config.modelEntries.firstOrNull { it.id == modelEntryId }
                ?: throw RPCException(-32602, "Entry not found: $modelEntryId")
            val provider = app.providerRepository.instance(entry.providerInstanceId)
                ?: throw RPCException(-32602, "Provider instance for entry not found")
            if (!provider.isEnabled) throw RPCException(-32602, "Provider instance is disabled")
            val binding = "{\"type\":\"entry\",\"entryId\":" + JSONObject.quote(entry.id) + "}"
            app.chatRepository.updateSessionBinding(sessionId, binding, entry.model.id)
            return entry.model.displayName
        }
        val selectedGroupId = modelGroupId ?: config.defaultPrimaryGroupId
        if (selectedGroupId != null) {
            val group = config.modelGroups.firstOrNull { it.id == selectedGroupId }
                ?: if (modelGroupId == null) return null else throw RPCException(-32602, "Group not found: $selectedGroupId")
            val entry = app.providerRepository.availableMemberEntries(group).firstOrNull()

            val binding = "{\"type\":\"group\",\"groupId\":" + JSONObject.quote(group.id) + "}"
            app.chatRepository.updateSessionBinding(sessionId, binding, entry?.model?.id ?: "")
            return group.name
        }
        return null
    }

    private suspend fun response(context: Context, sessionId: String): String? {
        val message = app(context).chatRepository.dao.loadMessages(sessionId).lastOrNull { it.role == "assistant" } ?: return null
        val parts = runCatching { JSONArray(message.partsJson) }.getOrNull() ?: return null
        val texts = (0 until parts.length()).mapNotNull { index ->
            parts.optJSONObject(index)?.takeIf { it.optString("type") == "text" }?.optString("value", "")?.takeIf { it.isNotEmpty() }
        }
        return texts.joinToString("").ifEmpty { null }
    }

    private suspend fun awaitInitialization(vm: ChatViewModel): Boolean =
        withTimeoutOrNull(5_000) { vm.activeEntryId.first { it != null }; true } ?: false

    private const val INITIALIZATION_ERROR = "no_provider_resolved_in_5s"

    private suspend fun finish(context: Context, sessionId: String, vm: ChatViewModel, wait: Boolean, timeoutMs: Long, initial: String): PromptResult {
        if (!wait) return PromptResult(initial, null, false, 0, null)
        val complete = withTimeoutOrNull(timeoutMs) { vm.isStreaming.first { !it }; true } ?: false
        return PromptResult(if (complete) "Completed" else "Timeout", response(context, sessionId), !complete, 0, null)
    }

    suspend fun prompt(context: Context, sessionId: String, text: String, attachments: List<InputAttachment> = emptyList(),
        thinkingLevel: ThinkingLevel? = null, wait: Boolean, timeoutMs: Long): PromptResult {
        val vm = withContext(Dispatchers.Main) { viewModel(context, sessionId) }
        if (!awaitInitialization(vm)) return PromptResult("Error", INITIALIZATION_ERROR, false, 0, null)
        withContext(Dispatchers.Main) {
            thinkingLevel?.let { vm.setThinkingLevel(it) }
            attachments.forEach { vm.addAttachment(it) }
            vm.sendMessage(text)
        }
        return finish(context, sessionId, vm, wait, timeoutMs, "Running")
    }

    suspend fun retry(context: Context, sessionId: String, messageId: String?, wait: Boolean, timeoutMs: Long): PromptResult {
        val messages = app(context).chatRepository.dao.loadMessages(sessionId)
        val target = if (messageId != null) messages.firstOrNull { it.id == messageId }
            ?: throw RPCException(-32602, "Message not found in session")
        else messages.lastOrNull { it.role == "user" } ?: throw RPCException(-32602, "Session has no user messages")
        if (target.role != "user") throw RPCException(-32602, "Target is not a user message")
        val deleted = messages.size - messages.indexOf(target) - 1
        val vm = withContext(Dispatchers.Main) { viewModel(context, sessionId) }
        if (!awaitInitialization(vm)) return PromptResult("Error", INITIALIZATION_ERROR, false, deleted, target.id)
        withContext(Dispatchers.Main) { vm.retryFromMessage(target.id) }
        return finish(context, sessionId, vm, wait, timeoutMs, "Retrying").copy(deletedMessageCount = deleted, retriedMessageId = target.id)
    }

    suspend fun rerunFromToolBlock(context: Context, sessionId: String, assistantMessageId: String, blockId: String,
        wait: Boolean, timeoutMs: Long): PromptResult {
        val beforeCount = app(context).chatRepository.dao.messageCountForSession(sessionId)
        val vm = withContext(Dispatchers.Main) { viewModel(context, sessionId) }
        if (!awaitInitialization(vm)) return PromptResult("Error", INITIALIZATION_ERROR, false, 0, assistantMessageId)
        val accepted = withContext(Dispatchers.Main) {
            vm.rerunFromToolBlock(vm.assistantMessageIdForToolBlock(blockId) ?: assistantMessageId, blockId)
        }
        if (!accepted) return PromptResult("Error", "rerun_rejected (streaming / not_found / not_tool_block)", false,
            0, assistantMessageId)
        val result = finish(context, sessionId, vm, wait, timeoutMs, "Rerunning")
        val deleted = if (wait) (beforeCount - app(context).chatRepository.dao.messageCountForSession(sessionId)).coerceAtLeast(0) else 0
        return result.copy(deletedMessageCount = deleted, retriedMessageId = assistantMessageId)
    }

    suspend fun compact(context: Context, sessionId: String, wait: Boolean, timeoutMs: Long,
        messageId: String? = null, includesBoundary: Boolean = true): CompactResult {
        val vm = withContext(Dispatchers.Main) { viewModel(context, sessionId) }
        if (!awaitInitialization(vm)) return CompactResult("Error", null, false, INITIALIZATION_ERROR)
        val rejection = withContext(Dispatchers.Main) {
            val rejection = when {
                vm.isStreaming.value -> "stream_in_progress"
                vm.isCompacting.value -> "compact_already_in_progress"
                else -> null
            }
            if (rejection == null) {
                if (messageId == null) vm.runCompactNow() else vm.compactBefore(messageId, includesBoundary)
            }
            rejection
        }
        if (rejection != null) return CompactResult("Error", null, false, rejection)
        if (!wait) return CompactResult("Running", null, false, null)
        // A UI action may enqueue its compaction job rather than start it inline.
        val started = withTimeoutOrNull(2_000) { vm.isCompacting.first { it }; true } ?: false
        if (!started) return CompactResult("NoOp", vm.compactSummary.value, false, "compact_skipped_no_change")
        val complete = withTimeoutOrNull(timeoutMs) { vm.isCompacting.first { !it }; true } ?: false
        return CompactResult(if (complete) "Completed" else "Timeout", vm.compactSummary.value, !complete, null)
    }

    suspend fun revertCompact(context: Context, sessionId: String) = withContext(Dispatchers.Main) {
        viewModel(context, sessionId).revertCompact()
    }

    suspend fun cancel(context: Context, sessionId: String): Boolean = withContext(Dispatchers.Main) {
        val vm = viewModel(context, sessionId)
        vm.isStreaming.value.also { if (it) vm.cancelStream() }
    }

    suspend fun selectModel(context: Context, sessionId: String, entryId: String): Pair<String, String> = withContext(Dispatchers.Main) {
        val vm = viewModel(context, sessionId)
        vm.selectEntry(entryId)
        vm.modelName.value to vm.thinkingLevel.value.name
    }

    // Lifetime is owned by ChatViewModelStore, shared with UI and scheduled callers.
    fun forget(sessionId: String) = Unit
}
