package com.usesenko.app.deeplink

import android.net.Uri
import com.usesenko.app.suggestions.SuggestionKind
import com.usesenko.app.ui.navigation.Routes
import com.usesenko.app.webhooks.WebhookBackend

sealed class DeepLinkAction {
    data class OpenArtifact(val id: String?) : DeepLinkAction()
    data object OpenShare : DeepLinkAction()
    data object OpenAlarmList : DeepLinkAction()
    /** [directory]: a Code project's folder in the environment, where the shell starts (Code's own Open Terminal). */
    data class OpenTerminal(val initCommand: String?, val directory: String? = null) : DeepLinkAction()
    data class CreateEnvironmentVariable(val key: String, val value: String, val note: String) : DeepLinkAction()
    data object OpenPermissionSettings : DeepLinkAction()
    data class OpenSession(val sessionId: String) : DeepLinkAction()
    data class NewTaskChat(val taskId: String) : DeepLinkAction()
    data class NewPromptChat(val text: String) : DeepLinkAction()
    /** A tap on a suggestion notification; [at] is the suggestion's fire time in epoch milliseconds. */
    data class Suggestion(val kind: String, val taskId: String?, val sessionId: String?, val at: Long) : DeepLinkAction()
    /** A tap on a webhook event notification. */
    data class Webhook(val webhookId: String, val eventId: String) : DeepLinkAction()
    data object NewChat : DeepLinkAction()
    data object NewVoiceChat : DeepLinkAction()
    data object NewCameraChat : DeepLinkAction()
    data class OpenSettingsScreen(val route: String) : DeepLinkAction()
    data class OpenHtmlPreview(val sessionId: String, val resourcePath: String, val title: String) : DeepLinkAction()
    /** An invitation to a group chat (`senko://group/<code>`). */
    data class JoinGroupChat(val code: String) : DeepLinkAction()
    data object Unknown : DeepLinkAction()
}

object DeepLinkHandler {
    const val MAX_PROMPT_CHARS = 2000

    fun parse(uri: Uri?): DeepLinkAction {
        if (uri == null || uri.scheme != "senko") return DeepLinkAction.Unknown
        val path = uri.path.orEmpty()
        val pieces = path.split('/').filter(String::isNotEmpty)
        return when (uri.host) {
            "artifacts" -> DeepLinkAction.OpenArtifact(uri.getQueryParameter("id"))
            "share" -> DeepLinkAction.OpenShare
            "group" -> com.usesenko.app.peoplechat.PeopleChatInviteCode.find(pieces.singleOrNull().orEmpty())
                ?.let(DeepLinkAction::JoinGroupChat) ?: DeepLinkAction.Unknown
            "views" -> if (path == "/alarm") DeepLinkAction.OpenAlarmList else DeepLinkAction.Unknown
            // Only a folder of Code's library is a start folder (it is only ever a `cd`); anything else is dropped.
            "open_terminal" -> DeepLinkAction.OpenTerminal(terminalPrefill(uri.getQueryParameter("init_command")),
                uri.getQueryParameter("directory")?.takeIf { com.usesenko.app.sandbox.SandboxKernel.codeRunRoot(it) })
            "session" -> when (pieces.size) {
                0 -> DeepLinkAction.Unknown
                1 -> DeepLinkAction.OpenSession(pieces.first())
                else -> DeepLinkAction.OpenHtmlPreview(pieces.first(), pieces.drop(1).joinToString("/", "/"), uri.getQueryParameter("title").orEmpty())
            }
            "action" -> when (path) {
                "/new_chat" -> DeepLinkAction.NewChat
                "/voice_chat" -> DeepLinkAction.NewVoiceChat
                "/camera_chat" -> DeepLinkAction.NewCameraChat
                "/prompt" -> parsePrompt(uri.getQueryParameter("text"))
                "/suggestion" -> parseSuggestion(
                    listOf("kind", "task", "session", "at").associateWith { uri.getQueryParameter(it) },
                )
                "/webhook" -> parseWebhook(uri.getQueryParameter("hook"), uri.getQueryParameter("event"))
                // Pinned Home tasks published by AppShortcuts; an id that is no longer a task opens nothing.
                "/task" -> uri.getQueryParameter("id")
                    ?.takeIf { id -> com.usesenko.app.ui.sessions.homeTasks.any { it.id == id } }
                    ?.let(DeepLinkAction::NewTaskChat) ?: DeepLinkAction.Unknown
                else -> DeepLinkAction.Unknown
            }
            "settings" -> settings(uri, pieces)
            else -> DeepLinkAction.Unknown
        }
    }

    /** The command a `senko://open_terminal` link types: cut, collapsed and capped as a link's, never entered (TerminalInput). */
    internal fun terminalPrefill(raw: String?): String? = com.usesenko.app.sandbox.sessions.TerminalInput.linkPrefill(raw)

    internal fun parsePrompt(text: String?): DeepLinkAction {
        val draft = text?.trim() ?: return DeepLinkAction.Unknown
        return if (draft.isNotEmpty() && draft.length <= MAX_PROMPT_CHARS) DeepLinkAction.NewPromptChat(draft) else DeepLinkAction.Unknown
    }

    /** `senko://action/suggestion` parameters; an unknown kind or a missing or malformed time is not a suggestion. */
    internal fun parseSuggestion(params: Map<String, String?>): DeepLinkAction {
        val kind = SuggestionKind.fromRaw(params["kind"])?.raw ?: return DeepLinkAction.Unknown
        val at = params["at"]?.toLongOrNull() ?: return DeepLinkAction.Unknown
        return DeepLinkAction.Suggestion(
            kind,
            taskId = params["task"]?.takeIf(String::isNotEmpty),
            sessionId = params["session"]?.takeIf(String::isNotEmpty),
            at = at,
        )
    }

    /** `senko://action/webhook` parameters; both ids must have the server's shape. */
    internal fun parseWebhook(hook: String?, event: String?): DeepLinkAction {
        if (hook == null || event == null || !WebhookBackend.isId(hook) || !WebhookBackend.isId(event)) return DeepLinkAction.Unknown
        return DeepLinkAction.Webhook(hook, event)
    }

    private fun settings(uri: Uri, parts: List<String>): DeepLinkAction {
        val section = parts.firstOrNull()
        if (section == "permissions") return DeepLinkAction.OpenPermissionSettings
        if (section == "environments") {
            val key = uri.getQueryParameter("create_key")
            if (!key.isNullOrEmpty()) return DeepLinkAction.CreateEnvironmentVariable(key, uri.getQueryParameter("create_value").orEmpty(), uri.getQueryParameter("create_note").orEmpty())
        }
        val route = when (section) {
            "providers" -> parts.getOrNull(1)?.let(Routes::providerDetail) ?: Routes.PROVIDER_LIST
            "model-groups" -> parts.getOrNull(1)?.let(Routes::modelGroupDetail) ?: Routes.MODEL_GROUPS
            "usage", "usage-stats" -> Routes.USAGE_STATS
            "scheduled-tasks" -> Routes.SCHEDULED_TASKS
            "skills" -> Routes.SKILLS
            "memory" -> Routes.MEMORY
            "storage" -> Routes.STORAGE
            "mount-external", "mounts" -> Routes.MOUNTED_FOLDERS
            "shared-folders", "shared_folders" -> Routes.SHARED_FOLDERS
            "logs" -> {
                DeepLinkCoordinator.setPendingLogsTab(uri.getQueryParameter("tab"))
                Routes.LOGS
            }
            "appearance" -> Routes.APPEARANCE
            "background" -> Routes.BACKGROUND
            "about" -> Routes.ABOUT
            "rootfs", "mirrors" -> Routes.ROOTFS_MANAGEMENT
            "environments" -> Routes.ENV_VARS
            "integrations" -> Routes.INTEGRATIONS
            // Settings › Build machines (senko-machines sends the person here to check a host key); Settings itself without Code.
            "build-machines", "build_machines" -> if (com.usesenko.app.code.core.CodeFeature.isEnabled) Routes.BUILD_MACHINES else Routes.SETTINGS
            else -> Routes.SETTINGS
        }
        return DeepLinkAction.OpenSettingsScreen(route)
    }
}
