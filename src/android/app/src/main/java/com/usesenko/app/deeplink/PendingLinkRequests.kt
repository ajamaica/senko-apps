package com.usesenko.app.deeplink

import com.usesenko.app.ui.chat.ChatViewModelStore
import com.usesenko.app.ui.chat.InputAttachment
import com.usesenko.app.ui.navigation.Routes
import com.usesenko.app.ui.sessions.homeTasks
import java.util.UUID
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow

/** Requests waiting for their destination screen, independent of navigation. */
object DeepLinkCoordinator {
    data class EnvVarCreate(val key: String, val value: String, val note: String)
    data class HtmlPreview(val sessionId: String, val resourcePath: String, val title: String)
    enum class ChatAction { START_VOICE, OPEN_CAMERA }
    data class PendingChatAction(val action: ChatAction, val sessionId: String)

    private val artifacts = MutableStateFlow<Pair<String?, String>?>(null)
    private val environment = MutableStateFlow<EnvVarCreate?>(null)
    private val logs = MutableStateFlow<String?>(null)
    private val previews = MutableStateFlow<HtmlPreview?>(null)
    private val actions = MutableStateFlow<PendingChatAction?>(null)

    val pendingArtifact: StateFlow<Pair<String?, String>?> = artifacts.asStateFlow()
    val pendingEnvVarCreate: StateFlow<EnvVarCreate?> = environment.asStateFlow()
    val pendingLogsTab: StateFlow<String?> = logs.asStateFlow()
    val pendingHtmlPreview: StateFlow<HtmlPreview?> = previews.asStateFlow()
    val pendingChatAction: StateFlow<PendingChatAction?> = actions.asStateFlow()

    fun openArtifact(id: String?) {
        artifacts.value = Pair(id, UUID.randomUUID().toString())
    }

    fun consumeArtifact() {
        artifacts.value = null
    }

    fun setPendingEnvVarCreate(key: String, value: String, note: String = "") {
        environment.value = EnvVarCreate(key, value, note)
    }

    fun setPendingLogsTab(tab: String?) {
        logs.value = tab
    }

    fun setPendingHtmlPreview(sessionId: String, resourcePath: String, title: String) {
        previews.value = HtmlPreview(sessionId, resourcePath, title)
    }

    fun setPendingChatAction(action: ChatAction, sessionId: String) {
        // Voice and camera must not start behind the lock screen.
        com.usesenko.app.security.AppLock.whenUnlocked { actions.value = PendingChatAction(action, sessionId) }
    }

    fun consumePendingEnvVarCreate(): EnvVarCreate? = take(environment)
    fun consumePendingLogsTab(): String? = take(logs)
    fun consumePendingHtmlPreview(): HtmlPreview? = take(previews)
    fun consumePendingChatAction(): PendingChatAction? = take(actions)

    fun taskDraftRoute(taskId: String): String = draft(homeTasks.firstOrNull { it.id == taskId }?.prompt)
    /** With [sendOnArrival] the chat sends [text] as soon as it can, and [source] tags the chat it starts. */
    fun promptDraftRoute(
        text: String,
        sendOnArrival: Boolean = false,
        source: String? = null,
        fromOutside: Boolean = false,
        attachments: List<InputAttachment> = emptyList(),
        sourceNote: String? = null,
        webhookEventId: String? = null,
        webhookTaskId: String? = null,
    ): String = draft(text, sendOnArrival, source, fromOutside, attachments, sourceNote, webhookEventId, webhookTaskId)

    private fun draft(
        text: String?,
        sendOnArrival: Boolean = false,
        source: String? = null,
        fromOutside: Boolean = false,
        attachments: List<InputAttachment> = emptyList(),
        sourceNote: String? = null,
        webhookEventId: String? = null,
        webhookTaskId: String? = null,
    ): String {
        val destination = "__new__" + UUID.randomUUID()
        if (text != null) {
            ChatViewModelStore.stashPendingTransfer(
                ChatViewModelStore.PendingTransfer(
                    inputText = text,
                    attachments = attachments,
                    targetId = destination,
                    sendOnArrival = sendOnArrival,
                    source = source,
                    fromOutside = fromOutside,
                    sourceNote = sourceNote,
                    webhookEventId = webhookEventId,
                    webhookTaskId = webhookTaskId,
                ),
            )
        }
        return Routes.chat(destination)
    }

    private fun <T> take(slot: MutableStateFlow<T?>): T? {
        val pending = slot.value
        slot.value = null
        return pending
    }
}
