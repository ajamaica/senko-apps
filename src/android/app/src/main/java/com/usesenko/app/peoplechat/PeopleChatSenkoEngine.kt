package com.usesenko.app.peoplechat

import com.usesenko.app.ui.sandbox.PreviewTransfer
import com.usesenko.app.ui.chat.text.MarkdownMedia
import com.usesenko.app.sandbox.SandboxKernel
import java.io.File
import androidx.lifecycle.ViewModelProvider
import androidx.lifecycle.ViewModelStore
import com.usesenko.app.R
import com.usesenko.app.SenkoApp
import com.usesenko.app.browser.BrowserConfirmationAnswer
import com.usesenko.app.data.model.AgentToolDefinition
import com.usesenko.app.managed.SenkoAllowanceNotice
import com.usesenko.app.managed.SenkoApiClient
import com.usesenko.app.offload.OffloadPermissionManager
import com.usesenko.app.ui.chat.ChatMessage
import com.usesenko.app.ui.chat.ChatViewModel
import com.usesenko.app.ui.chat.blocks.RichBlockRegistry
import com.usesenko.app.ui.chat.attach
import com.usesenko.app.ui.chat.cancelStream
import com.usesenko.app.ui.chat.detach
import com.usesenko.app.ui.chat.selectGroup
import com.usesenko.app.ui.chat.sendMessage
import com.usesenko.app.ui.editor.host.ChatEditorHost
import com.usesenko.app.ui.editor.host.DocumentRef
import com.usesenko.app.ui.editor.host.EditorHostToolResult
import com.usesenko.app.ui.editor.host.EditorMessageOutcome
import java.util.UUID
import kotlinx.coroutines.CoroutineStart
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.NonCancellable
import kotlinx.coroutines.TimeoutCancellationException
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import kotlinx.coroutines.withTimeout

/**
 * A `@senko` request run by the app's own chat engine, on this phone: Senko's own model only, the person's tools with
 * a question before every use, and nothing of the run kept in their chats. iOS twin: PeopleChatSenkoEngine.swift.
 */
internal class PeopleChatSenkoEngine(private val app: SenkoApp) : PeopleChatSenkoRunner {
    override val couldNotFinish: String get() = app.getString(R.string.people_chat_senko_failed)

    override suspend fun answer(
        request: String, context: String, progress: (ChatMessage) -> Unit,
    ): PeopleChatSenkoOutcome = withContext(Dispatchers.Main.immediate) {
        if (!SenkoApiClient.get(app).signedIn) return@withContext PeopleChatSenkoOutcome.Unavailable
        val store = ViewModelStore()
        // The chat holds its host weakly: this keeps it for the run.
        val host = Host(context)
        // No memory repository: the answer goes to other people, so what Senko remembers about this person stays out.
        val chat = ViewModelProvider(store, ChatViewModel.factory(
            sessionId = "__new__${UUID.randomUUID()}",
            chatRepository = app.chatRepository,
            providerRepository = app.providerRepository,
            appContext = app,
            memoryRepository = null,
            skillRepository = app.skillRepository,
            mcpRepository = app.mcpRepository,
        ))[ChatViewModel::class.java]
        try {
            withTimeout(LOAD_TIMEOUT_MS) { chat.sessionLoaded.first { it } }
            chat._memoryEnabled.value = false
            // A title would be asked of the person's own small model, for a chat that is deleted when the run ends.
            chat.titleGenerationAttempts = chat.TITLE_MAX_ATTEMPTS
            // Embedded: no foreground service and no notification for this run.
            chat.attach(host)
            chat.selectGroup(MANAGED_GROUP)
            val entry = chat.activeEntryId.value?.let { id -> app.providerRepository.config.value.modelEntries.find { it.id == id } }
            if (entry?.providerInstanceId != SenkoApiClient.INSTANCE_ID || chat.currentProvider == null) {
                return@withContext PeopleChatSenkoOutcome.Unavailable
            }
            chat.toolApproval = { name, args -> allow(name, args) }
            var allowanceReached = false
            coroutineScope {
                val watch = launch(start = CoroutineStart.UNDISPATCHED) { SenkoAllowanceNotice.events.collect { allowanceReached = true } }
                chat.sendMessage(request)
                // What Senko does on the way, for this person only.
                val steps = launch { chat.messages.collect { all -> all.lastOrNull { it.role == "assistant" }?.let(progress) } }
                if (chat.isStreaming.value) chat.isStreaming.first { !it }
                delay(ALLOWANCE_SETTLE_MS)
                steps.cancel()
                watch.cancel()
            }
            if (allowanceReached) return@withContext PeopleChatSenkoOutcome.Allowance
            val reply = chat.messages.value.lastOrNull { it.role == "assistant" }
            if (reply == null || reply.error != null || chat.error.value != null) return@withContext PeopleChatSenkoOutcome.Failed
            // Before the run's chat is deleted: the answer's pictures and files are copied aside, if the person agrees.
            val shared = share(reply.content, chat.realSessionId)
            val words = PeopleChatSenko.withoutReferences(reply.content, shared.keys)
            val text = PeopleChatSenko.shareable(words, RichBlockRegistry.languages).trim()
                // Only files: the message still needs words.
                .ifEmpty { shared.values.joinToString(", ") { it.name } }
            if (text.isEmpty()) PeopleChatSenkoOutcome.Failed else PeopleChatSenkoOutcome.Answer(text, shared.values.toList())
        } catch (late: TimeoutCancellationException) {
            PeopleChatSenkoOutcome.Failed
        } finally {
            // The run leaves no chat behind in the person's History, also when it was stopped.
            withContext(NonCancellable) {
                chat.cancelStream()
                chat.toolApproval = null
                chat.detach()
                val session = chat.realSessionId
                store.clear()
                if (session.isNotEmpty()) app.chatRepository.deleteSession(session)
            }
        }
    }

    /**
     * The pictures and files the answer points at, by the address it used: found on this phone, shown to the person
     * by name, and copied aside only when they agree. A file that is missing, empty or too large is left out.
     */
    private suspend fun share(answer: String, session: String): Map<String, PeopleChatSenkoFile> {
        val found = withContext(Dispatchers.IO) {
            PeopleChatSenko.references(answer).mapNotNull { reference ->
                val path = runCatching { MarkdownMedia.senkoPath(reference.url) }.getOrNull() ?: return@mapNotNull null
                val file = SandboxKernel.resolveHostFileWithoutLinks(session.ifEmpty { null }, MarkdownMedia.sandboxPath(path), app)
                    ?.takeIf { it.isFile && it.length() in 1..PeopleChatSenko.MAX_FILE_BYTES } ?: return@mapNotNull null
                reference.url to file
            }.take(PeopleChatSenko.MAX_FILES)
        }
        if (found.isEmpty()) return emptyMap()
        val card = OffloadPermissionManager.ActionConfirmation(
            title = app.getString(R.string.people_chat_senko_share_title),
            app = app.getString(R.string.people_chat_title_fallback),
            subject = found.joinToString(", ") { it.second.name },
            detail = app.getString(R.string.people_chat_senko_share_detail),
        )
        if (OffloadPermissionManager.confirmAnswer(card) != BrowserConfirmationAnswer.ALLOWED) return emptyMap()
        return withContext(Dispatchers.IO) {
            val outbox = File(app.cacheDir, "people-chat-outbox/${UUID.randomUUID()}")
            found.mapIndexedNotNull { at, (url, file) ->
                runCatching {
                    val copy = File(outbox, "$at/${file.name}").also { it.parentFile?.mkdirs() }
                    file.copyTo(copy, overwrite = true)
                    url to PeopleChatSenkoFile(file.name, PreviewTransfer.mime(file), copy)
                }.getOrNull()
            }.toMap()
        }
    }

    /** Asks before one tool call. Saved choices do not count here. */
    private suspend fun allow(tool: String, argsJson: String): Boolean {
        if (PeopleChatSenko.runsAnotherModel(tool, argsJson)) return false
        val subject = when (PeopleChatSenko.action(tool)) {
            PeopleChatSenko.Action.Command -> app.getString(R.string.people_chat_senko_tool_command)
            PeopleChatSenko.Action.Read -> app.getString(R.string.people_chat_senko_tool_read)
            PeopleChatSenko.Action.Change -> app.getString(R.string.people_chat_senko_tool_change)
            PeopleChatSenko.Action.Browser -> app.getString(R.string.people_chat_senko_tool_browser)
            PeopleChatSenko.Action.Picture -> app.getString(R.string.people_chat_senko_tool_picture)
            PeopleChatSenko.Action.Memory -> app.getString(R.string.people_chat_senko_tool_memory)
            PeopleChatSenko.Action.Other -> tool
        }
        val card = OffloadPermissionManager.ActionConfirmation(
            title = app.getString(R.string.people_chat_senko_allow_title),
            app = app.getString(R.string.people_chat_title_fallback),
            subject = subject,
            detail = app.getString(R.string.people_chat_senko_allow_detail),
            code = PeopleChatSenko.detail(tool, argsJson),
        )
        return OffloadPermissionManager.confirmAnswer(card) == BrowserConfirmationAnswer.ALLOWED
    }

    /** The engine's side of the run: no tools of its own, the group's recent messages with every request. */
    private class Host(private val context: String) : ChatEditorHost {
        override val documentRef = DocumentRef("group-chat", UUID.randomUUID().toString(), "Group chat")
        override val tools: List<AgentToolDefinition> = emptyList()
        override val promptSection: String = PeopleChatSenko.PROMPT_SECTION
        override suspend fun contextNote(): String = PeopleChatSenko.contextNote(context)
        override suspend fun handle(name: String, argumentsJson: String) = EditorHostToolResult("Unknown tool.", success = false)
        override fun beginMessage() = Unit
        override fun endMessage(outcome: EditorMessageOutcome) = Unit
    }

    private companion object {
        const val MANAGED_GROUP = "senko-managed-default"
        const val LOAD_TIMEOUT_MS = 30_000L
        const val ALLOWANCE_SETTLE_MS = 150L
    }
}
