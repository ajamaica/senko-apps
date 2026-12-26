package com.usesenko.app.main

import android.content.ActivityNotFoundException
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.provider.AlarmClock
import androidx.navigation.NavController
import androidx.navigation.NavOptionsBuilder
import com.usesenko.app.deeplink.DeepLinkAction
import com.usesenko.app.deeplink.DeepLinkCoordinator
import com.usesenko.app.deeplink.DeepLinkHandler
import com.usesenko.app.logging.AppLogger
import com.usesenko.app.managed.SenkoAuthCallback
import com.usesenko.app.scheduled.ScheduledRepeatMode
import com.usesenko.app.scheduled.ScheduledTask
import com.usesenko.app.suggestions.SessionSource
import com.usesenko.app.suggestions.SuggestionRoute
import com.usesenko.app.suggestions.SuggestionTap
import com.usesenko.app.ui.navigation.Routes
import com.usesenko.app.ui.scheduled.TaskEditorPrefill
import com.usesenko.app.webhooks.WebhookNotices
import com.usesenko.app.webhooks.WebhookRoute
import com.usesenko.app.webhooks.WebhookTap
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.launch

/** How a link's destination joins the back stack. */
internal enum class LinkStack {
    PUSH,
    SINGLE_TOP,

    /** One copy of a saved chat above Home, so a notification tap cannot stack a duplicate. */
    SAVED_CHAT,

    /** A fresh draft directly above Home. */
    DRAFT,

    /** Home itself, with whatever was above it removed. */
    HOME,
}

internal object MainDeepLinks {
    /** [trusted]: the intent carried a voice ticket (VoiceStart); without it a voice link only offers voice. */
    fun handle(uri: Uri?, nav: NavController?, context: Context, scope: CoroutineScope, trusted: Boolean = false) {
        if (uri?.scheme == "senko" && uri.host == "auth" && uri.path == "/callback") {
            SenkoAuthCallback.pending?.complete(uri)
            return
        }
        val action = com.usesenko.app.system.VoiceStart.gate(DeepLinkHandler.parse(uri), trusted)
        if (nav == null) return
        val open: (String, LinkStack) -> Unit = { route, stack -> nav.navigate(route) { place(stack) } }
        if (action is DeepLinkAction.Suggestion) {
            // Resolving reads storage, so it waits off the main thread; the navigation happens back on it.
            scope.launch { followSuggestion(SuggestionTap.resolve(context, action), open) }
            return
        }
        if (action is DeepLinkAction.Webhook) {
            // A link from anywhere, so never trusted: only an event this phone was pushed runs.
            scope.launch { followWebhook(WebhookTap.resolve(context, action.webhookId, action.eventId, trusted = false), open) }
            return
        }
        follow(action, open = open, showAlarms = { showAlarms(context) },
            joinGroupChat = { com.usesenko.app.peoplechat.PeopleChatStore.get(context).openInvite(it) })
    }

    /** What to pass to `AppNavigation`: a fresh launch's link, else the chat that was on screen. */
    fun launchAction(freshLaunch: DeepLinkAction?, restoredChatSessionId: String?): DeepLinkAction =
        freshLaunch?.takeUnless { it == DeepLinkAction.Unknown }
            ?: restoredChatSessionId?.let(DeepLinkAction::OpenSession)
            ?: DeepLinkAction.Unknown

    /** [suggestion] records the tap and says where a suggestion notification leads; a link without it opens Home. */
    fun follow(
        action: DeepLinkAction,
        open: (String, LinkStack) -> Unit,
        showAlarms: () -> Unit,
        suggestion: (DeepLinkAction.Suggestion) -> SuggestionRoute = { SuggestionRoute.Home },
        joinGroupChat: (String) -> Unit = {},
        webhook: (DeepLinkAction.Webhook) -> WebhookRoute = { WebhookRoute.Ignore },
    ) {
        when (action) {
            is DeepLinkAction.Suggestion -> followSuggestion(suggestion(action), open)
            is DeepLinkAction.Webhook -> followWebhook(webhook(action), open)
            is DeepLinkAction.OpenTerminal -> {
                com.usesenko.app.sandbox.TerminalStartFolder.pending = action.directory
                open(Routes.terminal(action.initCommand), LinkStack.PUSH)
            }
            is DeepLinkAction.OpenSession ->
                open(Routes.chat(action.sessionId), LinkStack.SAVED_CHAT)
            is DeepLinkAction.CreateEnvironmentVariable -> {
                DeepLinkCoordinator.setPendingEnvVarCreate(action.key, action.value, action.note)
                open(Routes.ENV_VARS, LinkStack.PUSH)
            }
            is DeepLinkAction.OpenSettingsScreen -> open(action.route, LinkStack.PUSH)
            DeepLinkAction.OpenPermissionSettings -> open(Routes.PERMISSIONS, LinkStack.PUSH)
            is DeepLinkAction.OpenArtifact -> {
                DeepLinkCoordinator.openArtifact(action.id)
                open(Routes.SESSION_LIST, LinkStack.SINGLE_TOP)
            }
            is DeepLinkAction.OpenHtmlPreview -> {
                DeepLinkCoordinator.setPendingHtmlPreview(action.sessionId, action.resourcePath, action.title)
                open(Routes.chat(action.sessionId), LinkStack.SAVED_CHAT)
            }
            DeepLinkAction.NewChat,
            DeepLinkAction.NewVoiceChat,
            DeepLinkAction.NewCameraChat,
            is DeepLinkAction.NewTaskChat,
            is DeepLinkAction.NewPromptChat,
            -> open(draftRoute(action), LinkStack.DRAFT)
            DeepLinkAction.OpenAlarmList -> showAlarms()
            // The join sheet shows over whatever is on screen: no route changes.
            is DeepLinkAction.JoinGroupChat -> joinGroupChat(action.code)
            DeepLinkAction.OpenShare, DeepLinkAction.Unknown -> Unit
        }
    }

    /** A suggestion whose target is gone opens Home and sends nothing. */
    internal fun followSuggestion(route: SuggestionRoute, open: (String, LinkStack) -> Unit) {
        when (route) {
            is SuggestionRoute.SendNewChat -> open(sendingDraftRoute(route.prompt, send = true), LinkStack.DRAFT)
            is SuggestionRoute.DraftNewChat -> open(sendingDraftRoute(route.prompt, send = false), LinkStack.DRAFT)
            is SuggestionRoute.OpenSession -> open(Routes.chat(route.id), LinkStack.SAVED_CHAT)
            is SuggestionRoute.RoutineEditor -> {
                TaskEditorPrefill.pending = routineTask(route)
                open(Routes.scheduledTaskEdit(), LinkStack.PUSH)
            }
            SuggestionRoute.Home -> open(Routes.SESSION_LIST, LinkStack.HOME)
        }
    }

    /** Inline, so the cold start's suspending navigation can be [open]. */
    internal inline fun followWebhook(route: WebhookRoute, open: (String, LinkStack) -> Unit) {
        when (route) {
            is WebhookRoute.Session -> open(Routes.chat(route.sessionId), LinkStack.SAVED_CHAT)
            is WebhookRoute.Draft -> open(route.route, LinkStack.DRAFT)
            is WebhookRoute.Notice -> {
                WebhookNotices.show(route.kind)
                open(Routes.SCHEDULED_TASKS, LinkStack.SINGLE_TOP)
            }
            WebhookRoute.Ignore -> Unit
        }
    }

    /** A new chat tagged as started by a suggestion, sending [prompt] at once when [send]. */
    internal fun sendingDraftRoute(prompt: String, send: Boolean): String =
        DeepLinkCoordinator.promptDraftRoute(prompt, sendOnArrival = send, source = SessionSource.NUDGE)

    internal fun routineTask(route: SuggestionRoute.RoutineEditor) = ScheduledTask(
        label = route.label, timeOfDayHour = route.hour, timeOfDayMinute = route.minute,
        repeatMode = ScheduledRepeatMode.DAILY, prompt = route.prompt,
    )

    private fun draftRoute(action: DeepLinkAction): String {
        val draftId = "__new__${java.util.UUID.randomUUID()}"
        when (action) {
            DeepLinkAction.NewVoiceChat ->
                DeepLinkCoordinator.setPendingChatAction(DeepLinkCoordinator.ChatAction.START_VOICE, draftId)
            DeepLinkAction.NewCameraChat ->
                DeepLinkCoordinator.setPendingChatAction(DeepLinkCoordinator.ChatAction.OPEN_CAMERA, draftId)
            else -> Unit
        }
        return when (action) {
            is DeepLinkAction.NewTaskChat -> DeepLinkCoordinator.taskDraftRoute(action.taskId)
            is DeepLinkAction.NewPromptChat -> DeepLinkCoordinator.promptDraftRoute(action.text, fromOutside = true)
            else -> Routes.chat(draftId)
        }
    }

    private fun NavOptionsBuilder.place(stack: LinkStack) {
        when (stack) {
            LinkStack.PUSH -> Unit
            LinkStack.SINGLE_TOP -> launchSingleTop = true
            LinkStack.SAVED_CHAT -> {
                popUpTo(Routes.SESSION_LIST) { saveState = true }
                launchSingleTop = true
                restoreState = true
            }
            LinkStack.DRAFT, LinkStack.HOME -> {
                popUpTo(Routes.SESSION_LIST)
                launchSingleTop = true
            }
        }
    }

    private fun showAlarms(context: Context) {
        try {
            context.startActivity(Intent(AlarmClock.ACTION_SHOW_ALARMS).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
        } catch (_: ActivityNotFoundException) {
            AppLogger.warning("MainDeepLinks", "no Clock app handles the alarm list")
        }
    }
}
