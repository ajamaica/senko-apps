package com.usesenko.app.suggestions

import com.usesenko.app.deeplink.DeepLinkAction
import com.usesenko.app.ui.sessions.HomeTask
import java.time.ZoneId

/** What following a suggestion notification's link should do. */
sealed class SuggestionRoute {
    data class SendNewChat(val prompt: String) : SuggestionRoute()
    data class DraftNewChat(val prompt: String) : SuggestionRoute()
    data class OpenSession(val id: String) : SuggestionRoute()
    data class RoutineEditor(val label: String, val prompt: String, val hour: Int, val minute: Int) : SuggestionRoute()
    data object Home : SuggestionRoute()
}

object SuggestionRouter {
    /**
     * A task or chat that is gone routes [SuggestionRoute.Home]. [usual] is the task's usual time of
     * day (hour, minute) for a routine; null means 09:00. [label] names a task for the routine editor.
     * [zone] dates the brief's prompt.
     */
    internal fun route(
        action: DeepLinkAction.Suggestion,
        task: (String) -> HomeTask?,
        sessionExists: (String) -> Boolean,
        usual: Pair<Int, Int>?,
        label: (HomeTask) -> String,
        zone: ZoneId = ZoneId.systemDefault(),
        followUpPrompt: (String) -> String? = { null },
    ): SuggestionRoute {
        val kind = SuggestionKind.fromRaw(action.kind) ?: return SuggestionRoute.Home
        return when (kind) {
            SuggestionKind.TOMORROW_BRIEF -> SuggestionRoute.SendNewChat(SuggestionCopy.briefPrompt(action.at, zone))
            // A draft, never sent: the person reads what Senko would do first.
            SuggestionKind.FOLLOW_UP -> action.taskId?.let(followUpPrompt)?.let { SuggestionRoute.DraftNewChat(it) } ?: SuggestionRoute.Home
            SuggestionKind.TRY_THIS -> {
                val found = action.taskId?.let(task) ?: return SuggestionRoute.Home
                SuggestionRoute.DraftNewChat(found.prompt)
            }
            SuggestionKind.PICK_UP -> {
                val id = action.sessionId?.takeIf(sessionExists) ?: return SuggestionRoute.Home
                SuggestionRoute.OpenSession(id)
            }
            SuggestionKind.MAKE_ROUTINE -> {
                val found = action.taskId?.let(task) ?: return SuggestionRoute.Home
                SuggestionRoute.RoutineEditor(label(found), found.prompt, usual?.first ?: 9, usual?.second ?: 0)
            }
        }
    }
}
